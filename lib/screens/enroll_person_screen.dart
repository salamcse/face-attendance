import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/person.dart';
import '../services/database_service.dart';
import '../services/face_recognition_service.dart';

class _CapturedSample {
  final Uint8List bytes;
  final String? thumbnailBase64;
  final List<double> embedding;

  const _CapturedSample({
    required this.bytes,
    required this.thumbnailBase64,
    required this.embedding,
  });
}

class EnrollPersonScreen extends StatefulWidget {
  const EnrollPersonScreen({super.key});

  @override
  State<EnrollPersonScreen> createState() => _EnrollPersonScreenState();
}

class _EnrollPersonScreenState extends State<EnrollPersonScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _employeeIdController = TextEditingController();
  final _departmentController = TextEditingController();
  final _picker = ImagePicker();

  final List<_CapturedSample> _samples = [];
  bool _isAnalyzing = false;
  bool _isSaving = false;
  String? _statusMessage;
  bool _statusIsError = false;

  bool _checkingDeviceLock = true;
  ({int personId, String name})? _deviceEnrollment;

  @override
  void initState() {
    super.initState();
    _loadDeviceEnrollment();
  }

  Future<void> _loadDeviceEnrollment() async {
    final enrollment = await DatabaseService.instance.getDeviceEnrollment();
    if (!mounted) return;
    setState(() {
      _deviceEnrollment = enrollment;
      _checkingDeviceLock = false;
    });
  }

  Future<void> _resetDeviceEnrollment() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset Device Enrollment?'),
        content: Text(
          'This phone is currently locked to "${_deviceEnrollment?.name}". '
          'Resetting will allow enrolling a different person on this device. '
          'The existing person record is not deleted from the system.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await DatabaseService.instance.clearDeviceEnrollment();
    if (!mounted) return;
    setState(() => _deviceEnrollment = null);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _employeeIdController.dispose();
    _departmentController.dispose();
    super.dispose();
  }

  Future<void> _captureFromLiveCamera() async {
    if (!kIsWeb) {
      final permission = await Permission.camera.request();
      if (!permission.isGranted) {
        _setStatus(
          'Camera permission denied. Enable camera access in Settings or upload a photo.',
          isError: true,
        );
        return;
      }
    }

    if (!mounted) return;
    final capturedBytes = await Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(builder: (_) => const _CameraCapturePage()),
    );
    if (capturedBytes != null) {
      await _processSampleBytes(capturedBytes);
    }
  }

  Future<void> _pickFromGallery() async {
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1200,
      imageQuality: 90,
    );
    if (picked == null) return;
    final bytes = await picked.readAsBytes();
    await _processSampleBytes(bytes);
  }

  Future<void> _processSampleBytes(Uint8List bytes) async {
    setState(() {
      _isAnalyzing = true;
      _statusMessage = 'Analyzing face...';
      _statusIsError = false;
    });

    final result =
        await FaceRecognitionService.instance.extractEmbeddingFromBytes(bytes);

    if (!mounted) return;
    if (!result.success || result.embedding == null) {
      setState(() {
        _isAnalyzing = false;
        _statusMessage = result.errorMessage ?? 'Could not extract face features.';
        _statusIsError = true;
      });
      return;
    }

    setState(() {
      _samples.add(
        _CapturedSample(
          bytes: bytes,
          thumbnailBase64: result.thumbnailBase64,
          embedding: result.embedding!,
        ),
      );
      _isAnalyzing = false;
      _statusMessage =
          'Sample #${_samples.length} added successfully.${_samples.length < 3 ? ' Tip: add 2–3 angles for best accuracy.' : ''}';
      _statusIsError = false;
    });
  }

  void _setStatus(String message, {bool isError = false}) {
    setState(() {
      _statusMessage = message;
      _statusIsError = isError;
    });
  }

  Future<void> _savePerson() async {
    if (!_formKey.currentState!.validate()) return;
    if (_samples.isEmpty) {
      _setStatus('Please capture or upload at least one face photo.', isError: true);
      return;
    }

    setState(() => _isSaving = true);
    try {
      final employeeId = _employeeIdController.text.trim();
      final person = Person(
        employeeId: employeeId,
        name: _nameController.text.trim(),
        department: _departmentController.text.trim().isEmpty
            ? 'General'
            : _departmentController.text.trim(),
        photoBase64: _samples.first.thumbnailBase64,
        embeddings: _samples.map((s) => s.embedding).toList(),
        createdAt: DateTime.now(),
      );

      final personId = await DatabaseService.instance.insertPerson(person);
      await DatabaseService.instance.setDeviceEnrollment(personId, person.name);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      final isDuplicate = e.toString().contains('UNIQUE');
      _setStatus(
        isDuplicate
            ? 'An enrolled person with this Employee / Student ID already exists.'
            : 'Failed to save person: $e',
        isError: true,
      );
      setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    if (_checkingDeviceLock) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (_deviceEnrollment != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Enroll Person')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock_outline, size: 56, color: colorScheme.onSurfaceVariant),
                const SizedBox(height: 16),
                Text(
                  'This device is already enrolled',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  '"${_deviceEnrollment!.name}" is enrolled on this phone. '
                  'Each device can only enroll one person.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 24),
                OutlinedButton.icon(
                  onPressed: _resetDeviceEnrollment,
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('Reset Device Enrollment'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Enroll Person'),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'Profile Details',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _nameController,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Full Name *',
                prefixIcon: Icon(Icons.person_outline),
                border: OutlineInputBorder(),
              ),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? 'Full name is required' : null,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _employeeIdController,
              decoration: const InputDecoration(
                labelText: 'Employee / Student ID *',
                prefixIcon: Icon(Icons.badge_outlined),
                border: OutlineInputBorder(),
              ),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? 'ID is required' : null,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _departmentController,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Department / Role',
                hintText: 'e.g. Engineering, HR, Computer Science',
                prefixIcon: Icon(Icons.business_outlined),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Face Samples (${_samples.length}/5)',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                if (_isAnalyzing)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Capture with the camera or upload photos. Adding 2–3 slightly different angles improves recognition reliability.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _isAnalyzing || _samples.length >= 5
                        ? null
                        : _captureFromLiveCamera,
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: const Text('Capture Camera'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isAnalyzing || _samples.length >= 5
                        ? null
                        : _pickFromGallery,
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('Upload Photo'),
                  ),
                ),
              ],
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: _statusIsError
                      ? colorScheme.errorContainer
                      : colorScheme.primaryContainer.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      _statusIsError
                          ? Icons.error_outline
                          : Icons.check_circle_outline,
                      size: 18,
                      color: _statusIsError
                          ? colorScheme.onErrorContainer
                          : colorScheme.onPrimaryContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _statusMessage!,
                        style: TextStyle(
                          fontSize: 13,
                          color: _statusIsError
                              ? colorScheme.onErrorContainer
                              : colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            if (_samples.isEmpty)
              Container(
                height: 120,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: colorScheme.outlineVariant,
                    style: BorderStyle.solid,
                  ),
                  color: colorScheme.surfaceContainerLowest,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.face_retouching_natural,
                        size: 36,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'No face samples captured yet',
                        style: TextStyle(color: colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              )
            else
              SizedBox(
                height: 112,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _samples.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (context, index) {
                    final sample = _samples[index];
                    return Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Image.memory(
                            sample.bytes,
                            width: 96,
                            height: 112,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          top: 4,
                          right: 4,
                          child: InkWell(
                            onTap: () {
                              setState(() => _samples.removeAt(index));
                            },
                            child: Container(
                              decoration: const BoxDecoration(
                                color: Colors.black54,
                                shape: BoxShape.circle,
                              ),
                              padding: const EdgeInsets.all(4),
                              child: const Icon(
                                Icons.close,
                                size: 16,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                        if (index == 0)
                          Positioned(
                            bottom: 4,
                            left: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.primary,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'Primary',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: colorScheme.onPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            const SizedBox(height: 28),
            FilledButton.icon(
              onPressed: _isSaving || _isAnalyzing ? null : _savePerson,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              icon: _isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.person_add_alt_1),
              label: Text(_isSaving ? 'Enrolling...' : 'Save Enrollment'),
            ),
          ],
        ),
      ),
    );
  }
}

class _CameraCapturePage extends StatefulWidget {
  const _CameraCapturePage();

  @override
  State<_CameraCapturePage> createState() => _CameraCapturePageState();
}

class _CameraCapturePageState extends State<_CameraCapturePage> {
  List<CameraDescription> _cameras = [];
  CameraController? _controller;
  int _selectedIndex = 0;
  bool _isInitializing = true;
  bool _isTakingPicture = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  Future<void> _initCamera() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        setState(() {
          _error = 'No cameras found on this device.';
          _isInitializing = false;
        });
        return;
      }
      final frontIdx = _cameras.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
      );
      _selectedIndex = frontIdx >= 0 ? frontIdx : 0;
      await _startController(_cameras[_selectedIndex]);
    } catch (e) {
      setState(() {
        _error = 'Unable to start camera: $e';
        _isInitializing = false;
      });
    }
  }

  Future<void> _startController(CameraDescription camera) async {
    setState(() => _isInitializing = true);
    await _controller?.dispose();
    final controller = CameraController(
      camera,
      ResolutionPreset.medium,
      enableAudio: false,
    );
    _controller = controller;
    try {
      await controller.initialize();
      if (!mounted) return;
      setState(() => _isInitializing = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Camera initialization error: $e';
        _isInitializing = false;
      });
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2) return;
    _selectedIndex = (_selectedIndex + 1) % _cameras.length;
    await _startController(_cameras[_selectedIndex]);
  }

  Future<void> _capture() async {
    if (_controller == null || !_controller!.value.isInitialized || _isTakingPicture) {
      return;
    }
    setState(() => _isTakingPicture = true);
    try {
      final xFile = await _controller!.takePicture();
      final bytes = await xFile.readAsBytes();
      if (!mounted) return;
      Navigator.of(context).pop(bytes);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Capture failed: $e')),
      );
      setState(() => _isTakingPicture = false);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Capture Face Sample'),
        actions: [
          if (_cameras.length > 1)
            IconButton(
              onPressed: _switchCamera,
              icon: const Icon(Icons.cameraswitch_outlined),
              tooltip: 'Switch Camera',
            ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
            )
          : _isInitializing || _controller == null
              ? const Center(child: CircularProgressIndicator())
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(child: CameraPreview(_controller!)),
                    IgnorePointer(
                      child: Center(
                        child: Container(
                          width: 240,
                          height: 310,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(140),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.85),
                              width: 2.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 36,
                      left: 0,
                      right: 0,
                      child: Column(
                        children: [
                          const Text(
                            'Center your face inside the oval',
                            style: TextStyle(color: Colors.white, fontSize: 14),
                          ),
                          const SizedBox(height: 18),
                          FloatingActionButton.large(
                            onPressed: _isTakingPicture ? null : _capture,
                            child: _isTakingPicture
                                ? const CircularProgressIndicator()
                                : const Icon(Icons.camera_alt, size: 32),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
    );
  }
}
