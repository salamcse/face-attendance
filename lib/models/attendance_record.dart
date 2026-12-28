import 'dart:convert';
import 'dart:typed_data';

enum AttendanceType {
  checkIn('check_in', 'Check In'),
  checkOut('check_out', 'Final Check Out');

  final String value;
  final String label;

  const AttendanceType(this.value, this.label);

  static AttendanceType fromValue(String value) {
    return AttendanceType.values.firstWhere(
      (e) => e.value == value,
      orElse: () => AttendanceType.checkIn,
    );
  }
}

class AttendanceRecord {
  final int? id;
  final int personId;
  final String personName;
  final String employeeId;
  final String department;
  final AttendanceType type;
  final double confidence;
  final DateTime timestamp;
  final String? photoBase64;
  final double? latitude;
  final double? longitude;
  final double? distanceMeters;
  final String? ipAddress;
  final String? address;

  const AttendanceRecord({
    this.id,
    required this.personId,
    required this.personName,
    required this.employeeId,
    required this.department,
    required this.type,
    required this.confidence,
    required this.timestamp,
    this.photoBase64,
    this.latitude,
    this.longitude,
    this.distanceMeters,
    this.ipAddress,
    this.address,
  });

  Uint8List? get photoBytes =>
      photoBase64 == null || photoBase64!.isEmpty ? null : base64Decode(photoBase64!);

  Map<String, Object?> toMap() {
    return {
      if (id != null) 'id': id,
      'person_id': personId,
      'person_name': personName,
      'employee_id': employeeId,
      'department': department,
      'type': type.value,
      'confidence': confidence,
      'timestamp': timestamp.toIso8601String(),
      'photo_base64': photoBase64,
      'latitude': latitude,
      'longitude': longitude,
      'distance_meters': distanceMeters,
      'ip_address': ipAddress,
      'address': address,
    };
  }

  factory AttendanceRecord.fromMap(Map<String, Object?> map) {
    return AttendanceRecord(
      id: map['id'] as int?,
      personId: map['person_id'] as int,
      personName: map['person_name'] as String,
      employeeId: map['employee_id'] as String,
      department: map['department'] as String,
      type: AttendanceType.fromValue(map['type'] as String),
      confidence: (map['confidence'] as num).toDouble(),
      timestamp: DateTime.parse(map['timestamp'] as String),
      photoBase64: map['photo_base64'] as String?,
      latitude: (map['latitude'] as num?)?.toDouble(),
      longitude: (map['longitude'] as num?)?.toDouble(),
      distanceMeters: (map['distance_meters'] as num?)?.toDouble(),
      ipAddress: map['ip_address'] as String?,
      address: map['address'] as String?,
    );
  }
}

class AttendanceSummary {
  final int totalEnrolled;
  final int presentToday;
  final int checkedOutToday;

  const AttendanceSummary({
    required this.totalEnrolled,
    required this.presentToday,
    required this.checkedOutToday,
  });

  double get attendanceRate =>
      totalEnrolled == 0 ? 0.0 : (presentToday / totalEnrolled) * 100.0;
}
