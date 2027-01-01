import 'dart:async';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/attendance_record.dart';
import '../models/person.dart';
import '../services/attendance_engine.dart';
import '../services/database_service.dart';

/// Button-driven alternative to the Scan tab's automatic face recognition.
/// Since the device is already locked to a single enrolled person, Click
/// skips face verification entirely and records attendance directly
/// (geofence + cooldown checks still apply).
class ClickScreen extends StatefulWidget {
  final bool isActive;
  final int refreshTrigger;
  final VoidCallback onAttendanceRecorded;

  const ClickScreen({
    super.key,
    required this.isActive,
    required this.refreshTrigger,
    required this.onAttendanceRecorded,
  });

  @override
  State<ClickScreen> createState() => _ClickScreenState();
}

class _ClickScreenState extends State<ClickScreen> {
  List<Person> _enrolledPeople = [];
  bool _isLoadingStatus = true;
  bool _hasCheckedInToday = false;
  DateTime? _checkInTime;
  DateTime? _lastCheckOutTime;
  Timer? _tickTimer;

  bool _isRecording = false;

  String? _feedbackTitle;
  String? _feedbackSubtitle;
  bool _feedbackSuccess = false;
  Uint8List? _matchedPhotoBytes;

  @override
  void initState() {
    super.initState();
    _loadPeople();
  }

  @override
  void didUpdateWidget(covariant ClickScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTrigger != widget.refreshTrigger) {
      _loadPeople();
    }
    if (!oldWidget.isActive && widget.isActive) {
      _loadPeople();
    }
  }

  Future<void> _loadPeople() async {
    final enrollment = await DatabaseService.instance.getDeviceEnrollment();
    final people = enrollment == null
        ? <Person>[]
        : (await DatabaseService.instance.getAllPeople())
            .where((p) => p.id == enrollment.personId)
            .toList();
    if (!mounted) return;
    setState(() => _enrolledPeople = people);
    await _loadTodayStatus();
  }

  Future<void> _loadTodayStatus() async {
    if (_enrolledPeople.isEmpty) {
      _tickTimer?.cancel();
      if (!mounted) return;
      setState(() {
        _isLoadingStatus = false;
        _hasCheckedInToday = false;
        _checkInTime = null;
        _lastCheckOutTime = null;
      });
      return;
    }
    final status = await AttendanceEngine.instance.todayStatus(_enrolledPeople.first.id!);
    if (!mounted) return;
    setState(() {
      _isLoadingStatus = false;
      _hasCheckedInToday = status.hasCheckedInToday;
      _checkInTime = status.checkInTime;
      _lastCheckOutTime = status.lastCheckOutTime;
    });

    // Keep the Running hour ticking live while checked in today.
    _tickTimer?.cancel();
    if (_hasCheckedInToday) {
      _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    return '${h}h ${m}m ${s}s';
  }

  Future<void> _handleDayButtonPressed() async {
    if (_isRecording) return;
    if (_enrolledPeople.isEmpty) {
      _showFeedback(
        title: 'No Enrolled People',
        subtitle: 'Enroll this device in the People tab first.',
        success: false,
      );
      return;
    }

    final forcedType =
        _hasCheckedInToday ? AttendanceType.checkOut : AttendanceType.checkIn;

    setState(() => _isRecording = true);
    try {
      final outcome = await AttendanceEngine.instance.recordForPerson(
        _enrolledPeople.first,
        forcedType: forcedType,
      );

      if (outcome.success) {
        widget.onAttendanceRecorded();
        await _loadTodayStatus();
      }

      _showFeedback(
        title: outcome.title,
        subtitle: outcome.subtitle,
        success: outcome.success,
        photoBytes: outcome.photoBytes,
      );
    } finally {
      if (mounted) setState(() => _isRecording = false);
    }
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
    _tickTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Click Attendance')),
      body: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  color: colorScheme.surfaceContainerLow,
                  child: _buildStatusPanel(colorScheme),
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
            child: Column(
              children: [
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _isRecording ? null : _handleDayButtonPressed,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      backgroundColor: _hasCheckedInToday
                          ? Colors.orange.shade800
                          : Colors.green.shade700,
                    ),
                    icon: _isRecording
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(_hasCheckedInToday ? Icons.logout : Icons.login),
                    label: Text(
                      _isRecording
                          ? 'Recording...'
                          : (_hasCheckedInToday ? 'Day End' : 'Day Start'),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                    ),
                  ),
                ),
                if (_lastCheckOutTime != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Last Day End: ${DateFormat.jm().format(_lastCheckOutTime!)}',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusPanel(ColorScheme colorScheme) {
    if (_isLoadingStatus) {
      return const Center(child: CircularProgressIndicator());
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: (_hasCheckedInToday ? Colors.orange.shade800 : Colors.green.shade700)
                    .withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(
                _isRecording
                    ? Icons.hourglass_top_outlined
                    : (_hasCheckedInToday ? Icons.logout : Icons.login),
                size: 56,
                color: _hasCheckedInToday ? Colors.orange.shade800 : Colors.green.shade700,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              _isRecording
                  ? 'Recording...'
                  : (_hasCheckedInToday ? 'Ready for Day End' : 'Ready for Day Start'),
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              'Tap the button below to record your attendance.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: colorScheme.onSurfaceVariant),
            ),
            if (_hasCheckedInToday && _checkInTime != null) ...[
              const SizedBox(height: 20),
              _HourStat(
                label: 'Running',
                value: _formatDuration(DateTime.now().difference(_checkInTime!)),
                color: Colors.green.shade700,
                colorScheme: colorScheme,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HourStat extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final ColorScheme colorScheme;

  const _HourStat({
    required this.label,
    required this.value,
    required this.color,
    required this.colorScheme,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: color),
          ),
        ],
      ),
    );
  }
}
