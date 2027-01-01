import 'dart:typed_data';

import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';

import '../models/attendance_record.dart';
import '../models/person.dart';
import 'database_service.dart';
import 'face_recognition_service.dart';

class AttendanceOutcome {
  final bool success;
  final String title;
  final String subtitle;
  final Uint8List? photoBytes;

  const AttendanceOutcome({
    required this.success,
    required this.title,
    required this.subtitle,
    this.photoBytes,
  });
}

/// Shared face-match + geofence + record pipeline used by both the
/// auto/manual camera scan (Scan tab) and the button-driven flow (Click tab)
/// — either path can independently record a person's attendance.
class AttendanceEngine {
  AttendanceEngine._();
  static final AttendanceEngine instance = AttendanceEngine._();

  final Map<int, DateTime> _recentPunchCooldown = {};
  static const Duration cooldownDuration = Duration(seconds: 15);

  Future<AttendanceOutcome> recognizeAndRecord(
    Uint8List imageBytes, {
    required List<Person> enrolledPeople,
    AttendanceType? forcedType,
  }) async {
    final extraction =
        await FaceRecognitionService.instance.extractEmbeddingFromBytes(imageBytes);

    if (!extraction.success || extraction.embedding == null) {
      return AttendanceOutcome(
        success: false,
        title: 'Face Not Detected',
        subtitle: extraction.errorMessage ?? 'Align your face clearly inside the frame.',
      );
    }

    final match = FaceRecognitionService.instance.findBestMatch(
      extraction.embedding!,
      enrolledPeople,
    );

    if (!match.isMatch || match.person == null) {
      return AttendanceOutcome(
        success: false,
        title: 'Unrecognized Face',
        subtitle:
            'No match found (best similarity ${(match.similarity * 100).toStringAsFixed(0)}%).',
      );
    }

    return _completeRecording(
      match.person!,
      confidence: match.similarity,
      forcedType: forcedType,
      matchLabel: '${(match.similarity * 100).toStringAsFixed(1)}% match • ',
    );
  }

  /// Records attendance for [person] without any face verification — used by
  /// the Click tab's button-driven flow, which trusts the device's own
  /// enrollment lock to already identify who is tapping the button.
  Future<AttendanceOutcome> recordForPerson(
    Person person, {
    AttendanceType? forcedType,
  }) {
    return _completeRecording(
      person,
      confidence: 1.0,
      forcedType: forcedType,
      matchLabel: '',
    );
  }

  Future<AttendanceOutcome> _completeRecording(
    Person person, {
    required double confidence,
    required AttendanceType? forcedType,
    required String matchLabel,
  }) async {
    final personId = person.id!;
    final now = DateTime.now();

    await DatabaseService.instance.setLastScannedPerson(personId);

    final lastPunch = _recentPunchCooldown[personId];
    if (lastPunch != null && now.difference(lastPunch) < cooldownDuration) {
      final remaining = cooldownDuration.inSeconds - now.difference(lastPunch).inSeconds;
      return AttendanceOutcome(
        success: true,
        title: 'Already Recorded: ${person.name}',
        subtitle: 'Please wait ${remaining}s before scanning again.',
        photoBytes: person.photoBytes,
      );
    }

    final position = await _getCurrentPosition();
    if (position == null) {
      return AttendanceOutcome(
        success: false,
        title: 'Location Required: ${person.name}',
        subtitle: 'Enable location services to record attendance.',
        photoBytes: person.photoBytes,
      );
    }

    final geofence = await DatabaseService.instance.getGeofenceConfig();
    final distanceMeters = Geolocator.distanceBetween(
      geofence.latitude,
      geofence.longitude,
      position.latitude,
      position.longitude,
    );

    if (distanceMeters > geofence.radiusMeters) {
      return AttendanceOutcome(
        success: false,
        title: 'Outside Allowed Location: ${person.name}',
        subtitle:
            'You are ${distanceMeters.toStringAsFixed(0)}m away from the office. '
            'Must be within ${geofence.radiusMeters.toStringAsFixed(0)}m to record attendance.',
        photoBytes: person.photoBytes,
      );
    }

    final address = await _resolveAddress(position);

    final result = await DatabaseService.instance.recordDailyAttendance(
      person: person,
      confidence: confidence,
      timestamp: now,
      forcedType: forcedType,
      latitude: position.latitude,
      longitude: position.longitude,
      distanceMeters: distanceMeters,
      address: address,
    );

    _recentPunchCooldown[personId] = now;

    final actionLabel = result.updatedExistingCheckout
        ? 'Final Check Out Updated'
        : result.record.type.label;

    return AttendanceOutcome(
      success: true,
      title: '$actionLabel: ${person.name}',
      subtitle:
          '${person.employeeId} • $matchLabel'
          '${DateFormat.jm().format(now)} • ${distanceMeters.toStringAsFixed(0)}m from office',
      photoBytes: person.photoBytes,
    );
  }

  Future<Position?> _getCurrentPosition() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }

      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 5),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  Future<String?> _resolveAddress(Position position) async {
    try {
      final placemarks = await Geocoding().placemarkFromCoordinates(
        position.latitude,
        position.longitude,
      );
      if (placemarks.isEmpty) return null;
      final p = placemarks.first;
      final parts = [p.street, p.subLocality, p.locality, p.administrativeArea]
          .where((v) => v != null && v.trim().isNotEmpty)
          .toList();
      return parts.isEmpty ? null : parts.join(', ');
    } catch (_) {
      return null;
    }
  }

  /// Whether [personId] has a Check In today, the check-in time, and their
  /// last Check Out time (if any) — drives the Day Start / Day End button
  /// state plus the Total / Running hour display.
  Future<({bool hasCheckedInToday, DateTime? checkInTime, DateTime? lastCheckOutTime})>
      todayStatus(int personId) async {
    final records = await DatabaseService.instance.getAttendanceRecords(date: DateTime.now());
    final mine = records.where((r) => r.personId == personId).toList();
    final checkIns = mine.where((r) => r.type == AttendanceType.checkIn).toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final checkOuts = mine.where((r) => r.type == AttendanceType.checkOut).toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return (
      hasCheckedInToday: checkIns.isNotEmpty,
      checkInTime: checkIns.isNotEmpty ? checkIns.first.timestamp : null,
      lastCheckOutTime: checkOuts.isNotEmpty ? checkOuts.first.timestamp : null,
    );
  }
}
