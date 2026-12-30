import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/person.dart';
import '../services/database_service.dart';
import '../services/face_recognition_service.dart';

class ScannerScreen extends StatefulWidget {
  final bool isActive;
  final int refreshTrigger;
  final VoidCallback onAttendanceRecorded;

  const ScannerScreen({
    super.key,
    required this.isActive,
    required this.refreshTrigger,
    required this.onAttendanceRecorded,
  });

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  final _picker = ImagePicker();
  List<CameraDescription> _cameras = [];
  CameraController? _controller;
  int _selectedCameraIndex = 0;

  List<Person> _enrolledPeople = [];
  bool _autoScanEnabled = true;
  Timer? _autoScanTimer;

  bool _isInitializingCamera = true;
  bool _isScanning = false;
  String? _cameraError;

  String? _feedbackTitle;
  String? _feedbackSubtitle;
  bool _feedbackSuccess = false;
  Uint8List? _matchedPhotoBytes;

  final Map<int, DateTime> _recentPunchCooldown = {};
  static const Duration _cooldownDuration = Duration(seconds: 15);

  @override
  void initState() {
    super.initState();
    _loadPeople();
    if (widget.isActive) {
      _initCamera();
    }
  }

  @override
  void didUpdateWidget(covariant ScannerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTrigger != widget.refreshTrigger) {
      _loadPeople();
    }
    if (oldWidget.isActive != widget.isActive) {
      if (widget.isActive) {
        _loadPeople();
        _initCamera();
      } else {
        _releaseCamera();
      }
    }
  }

  Future<void> _releaseCamera() async {
    _autoScanTimer?.cancel();
    final ctrl = _controller;
    _controller = null;
    if (mounted) {
      setState(() {
        _autoScanEnabled = false;
        _isInitializingCamera = true;
      });
    }
    await ctrl?.dispose();
  }

  // Only ever match against the single person enrolled on this device — not
  // the whole company roster from the shared backend.
  Future<void> _loadPeople() async {
    final enrollment = await DatabaseService.instance.getDeviceEnrollment();
    final people = enrollment == null
        ? <Person>[]
        : (await DatabaseService.instance.getAllPeople())
            .where((p) => p.id == enrollment.personId)
            .toList();
    if (!mounted) return;
    setState(() => _enrolledPeople = people);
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

  Future<void> _initCamera() async {
    setState(() {
      _isInitializingCamera = true;
      _cameraError = null;
    });

    if (!kIsWeb) {
      final status = await Permission.camera.request();
      if (!status.isGranted) {
        if (!mounted) return;
        setState(() {
          _cameraError =
              'Camera permission is required for live scanning. You can grant permission or use "Scan Photo".';
          _isInitializingCamera = false;
        });
        return;
      }
    }

    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        if (!mounted) return;
        setState(() {
          _cameraError =
              'No camera detected on this device. Use "Scan Photo" to test recognition with an image.';
          _isInitializingCamera = false;
        });
        return;
      }

      final frontIdx = _cameras.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
      );
      _selectedCameraIndex = frontIdx >= 0 ? frontIdx : 0;
      await _startCamera(_cameras[_selectedCameraIndex]);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _cameraError = 'Camera unavailable: $e';
        _isInitializingCamera = false;
      });
    }
  }

  Future<void> _startCamera(CameraDescription description) async {
    await _controller?.dispose();
    final controller = CameraController(
      description,
      ResolutionPreset.medium,
      enableAudio: false,
    );
    _controller = controller;
    try {
      await controller.initialize();
      if (!mounted) return;
      setState(() => _isInitializingCamera = false);
      if (_autoScanEnabled) {
        _startAutoScanTimer();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _cameraError = 'Failed to initialize camera: $e';
        _isInitializingCamera = false;
      });
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2) return;
    _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
    setState(() => _isInitializingCamera = true);
    await _startCamera(_cameras[_selectedCameraIndex]);
  }

  void _startAutoScanTimer() {
    _autoScanTimer?.cancel();
    _autoScanTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted &&
          widget.isActive &&
          !_isScanning &&
          _enrolledPeople.isNotEmpty &&
          _controller?.value.isInitialized == true) {
        _scanFromCamera();
      }
    });
  }

  void _toggleAutoScan(bool value) {
    setState(() => _autoScanEnabled = value);
    _autoScanTimer?.cancel();
    if (value) {
      _startAutoScanTimer();
    }
  }

  Future<void> _scanFromCamera() async {
    if (_isScanning || _controller == null || !_controller!.value.isInitialized) {
      return;
    }
    if (_enrolledPeople.isEmpty) {
      _showFeedback(
        title: 'No Enrolled People',
        subtitle: 'Enroll at least one person in the People tab first.',
        success: false,
      );
      return;
    }

    setState(() => _isScanning = true);
    try {
      final xFile = await _controller!.takePicture();
      final bytes = await xFile.readAsBytes();
      await _recognizeAndLog(bytes);
    } catch (e) {
      _showFeedback(
        title: 'Capture Error',
        subtitle: '$e',
        success: false,
      );
    } finally {
      if (mounted) setState(() => _isScanning = false);
    }
  }

  Future<void> _scanFromPhoto() async {
    if (_isScanning) return;
    if (_enrolledPeople.isEmpty) {
      _showFeedback(
        title: 'No Enrolled People',
        subtitle: 'Enroll at least one person in the People tab first.',
        success: false,
      );
      return;
    }

    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;

    setState(() => _isScanning = true);
    try {
      final bytes = await picked.readAsBytes();
      await _recognizeAndLog(bytes);
    } finally {
      if (mounted) setState(() => _isScanning = false);
    }
  }

  Future<void> _recognizeAndLog(Uint8List imageBytes) async {
    final extraction =
        await FaceRecognitionService.instance.extractEmbeddingFromBytes(imageBytes);

    if (!extraction.success || extraction.embedding == null) {
      _showFeedback(
        title: 'Face Not Detected',
        subtitle: extraction.errorMessage ?? 'Align your face clearly inside the frame.',
        success: false,
      );
      return;
    }

    final match = FaceRecognitionService.instance.findBestMatch(
      extraction.embedding!,
      _enrolledPeople,
    );

    if (!match.isMatch || match.person == null) {
      _showFeedback(
        title: 'Unrecognized Face',
        subtitle:
            'No match found (best similarity ${(match.similarity * 100).toStringAsFixed(0)}%).',
        success: false,
      );
      return;
    }

    final person = match.person!;
    final personId = person.id!;
    final now = DateTime.now();

    await DatabaseService.instance.setLastScannedPerson(personId);

    final lastPunch = _recentPunchCooldown[personId];
    if (lastPunch != null && now.difference(lastPunch) < _cooldownDuration) {
      final remaining = _cooldownDuration.inSeconds - now.difference(lastPunch).inSeconds;
      _showFeedback(
        title: 'Already Recorded: ${person.name}',
        subtitle: 'Please wait ${remaining}s before scanning again.',
        success: true,
        photoBytes: person.photoBytes,
      );
      return;
    }

    final position = await _getCurrentPosition();

    if (position == null) {
      _showFeedback(
        title: 'Location Required: ${person.name}',
        subtitle: 'Enable location services to record attendance.',
        success: false,
        photoBytes: person.photoBytes,
      );
      return;
    }

    final geofence = await DatabaseService.instance.getGeofenceConfig();
    final distanceMeters = Geolocator.distanceBetween(
      geofence.latitude,
      geofence.longitude,
      position.latitude,
      position.longitude,
    );

    if (distanceMeters > geofence.radiusMeters) {
      _showFeedback(
        title: 'Outside Allowed Location: ${person.name}',
        subtitle:
            'You are ${distanceMeters.toStringAsFixed(0)}m away from the office. '
            'Must be within ${geofence.radiusMeters.toStringAsFixed(0)}m to record attendance.',
        success: false,
        photoBytes: person.photoBytes,
      );
      return;
    }

    final address = await _resolveAddress(position);

    final result = await DatabaseService.instance.recordDailyAttendance(
      person: person,
      confidence: match.similarity,
      timestamp: now,
      latitude: position.latitude,
      longitude: position.longitude,
      distanceMeters: distanceMeters,
      address: address,
    );

    _recentPunchCooldown[personId] = now;
    widget.onAttendanceRecorded();

    final actionLabel = result.updatedExistingCheckout
        ? 'Final Check Out Updated'
        : result.record.type.label;

    _showFeedback(
      title: '$actionLabel: ${person.name}',
      subtitle:
          '${person.employeeId} • ${(match.similarity * 100).toStringAsFixed(1)}% match • '
          '${DateFormat.jm().format(now)} • ${distanceMeters.toStringAsFixed(0)}m from office',
      success: true,
      photoBytes: person.photoBytes,
    );
  }

  void _showFeedback({
    required String title,
    required String subtitle,
    required bool success,
    Uint8List? photoBytes,
  }) {
    if (!mounted) return;
    setState(() {
      _feedbackTitle = title;
      _feedbackSubtitle = subtitle;
      _feedbackSuccess = success;
      _matchedPhotoBytes = photoBytes;
    });
  }

  @override
  void dispose() {
    _autoScanTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('HARLH FATA Scanner'),
        actions: [
          if (_cameras.length > 1)
            IconButton(
              onPressed: _switchCamera,
              icon: const Icon(Icons.cameraswitch_outlined),
              tooltip: 'Switch Camera',
            ),
          IconButton(
            onPressed: _scanFromPhoto,
            icon: const Icon(Icons.photo_outlined),
            tooltip: 'Scan from Photo',
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  color: Colors.black,
                  child: _buildCameraViewport(colorScheme),
                ),
              ),
            ),
          ),
          if (_feedbackTitle != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _feedbackSuccess
                      ? Colors.green.withValues(alpha: 0.14)
                      : colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _feedbackSuccess
                        ? Colors.green.withValues(alpha: 0.5)
                        : colorScheme.error.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    if (_matchedPhotoBytes != null)
                      CircleAvatar(
                        radius: 20,
                        backgroundImage: MemoryImage(_matchedPhotoBytes!),
                      )
                    else
                      Icon(
                        _feedbackSuccess
                            ? Icons.verified_user_outlined
                            : Icons.warning_amber_rounded,
                        color: _feedbackSuccess
                            ? Colors.green.shade700
                            : colorScheme.onErrorContainer,
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _feedbackTitle!,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: _feedbackSuccess
                                  ? Colors.green.shade900
                                  : colorScheme.onErrorContainer,
                            ),
                          ),
                          if (_feedbackSubtitle != null)
                            Text(
                              _feedbackSubtitle!,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: _feedbackSuccess
                                    ? Colors.green.shade800
                                    : colorScheme.onErrorContainer,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _isScanning
                        ? null
                        : (_controller != null && _controller!.value.isInitialized
                            ? _scanFromCamera
                            : _scanFromPhoto),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 15),
                    ),
                    icon: _isScanning
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(
                            _controller != null && _controller!.value.isInitialized
                                ? Icons.face_unlock_outlined
                                : Icons.photo_outlined,
                          ),
                    label: Text(
                      _isScanning
                          ? 'Scanning...'
                          : (_controller != null && _controller!.value.isInitialized
                              ? 'Scan Face'
                              : 'Scan Photo'),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      value: _autoScanEnabled,
                      onChanged: _controller?.value.isInitialized == true
                          ? _toggleAutoScan
                          : null,
                    ),
                    Text(
                      'Auto',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCameraViewport(ColorScheme colorScheme) {
    if (_cameraError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.videocam_off_outlined, color: Colors.white70, size: 48),
              const SizedBox(height: 12),
              Text(
                _cameraError!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                children: [
                  FilledButton.tonal(
                    onPressed: _initCamera,
                    child: const Text('Retry Camera'),
                  ),
                  FilledButton(
                    onPressed: _scanFromPhoto,
                    child: const Text('Scan Photo'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    if (_isInitializingCamera || _controller == null) {
      return const Center(child: CircularProgressIndicator());
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        Center(child: CameraPreview(_controller!)),
        IgnorePointer(
          child: Center(
            child: Container(
              width: 210,
              height: 270,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(130),
                border: Border.all(
                  color: _isScanning
                      ? colorScheme.primary
                      : Colors.white.withValues(alpha: 0.8),
                  width: 3,
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 12,
          left: 12,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '${_enrolledPeople.length} enrolled${_autoScanEnabled ? ' • Auto-scan ON' : ''}',
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ),
        ),
      ],
    );
  }
}
