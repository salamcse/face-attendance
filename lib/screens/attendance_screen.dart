import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/attendance_record.dart';
import '../services/database_service.dart';

class AttendanceScreen extends StatefulWidget {
  final int refreshTrigger;

  const AttendanceScreen({super.key, required this.refreshTrigger});

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  // Attendance Logs always shows today's records only — no date navigation.
  DateTime get _selectedDate => DateTime.now();
  String _search = '';
  bool _isLoading = true;
  String? _mysqlApiUrl;

  AttendanceSummary _summary = const AttendanceSummary(
    totalEnrolled: 0,
    presentToday: 0,
    checkedOutToday: 0,
  );
  List<AttendanceRecord> _records = [];
  List<DailyPersonAttendance> _dailyList = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void didUpdateWidget(covariant AttendanceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTrigger != widget.refreshTrigger) {
      _loadData();
    }
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final apiUrl = await DatabaseService.instance.getMysqlApiUrl();
    final summary = await DatabaseService.instance.getSummaryForDate(_selectedDate);
    final records = await DatabaseService.instance.getAttendanceRecords(
      date: _selectedDate,
      searchQuery: _search,
    );
    if (!mounted) return;
    setState(() {
      _mysqlApiUrl = apiUrl;
      _summary = summary;
      _records = records;
      _dailyList = DatabaseService.groupRecordsByPerson(records);
      _isLoading = false;
    });
  }

  Future<void> _openMysqlSettings() async {
    final controller = TextEditingController(text: _mysqlApiUrl ?? '');
    String? testStatus;
    bool testing = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('MySQL Backend Settings'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Enter your MySQL REST API URL (from backend/server.js). Leave blank to use local on-device storage.',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                decoration: const InputDecoration(
                  labelText: 'MySQL API URL',
                  hintText: 'http://192.168.1.10:3000',
                  border: OutlineInputBorder(),
                ),
              ),
              if (testStatus != null) ...[
                const SizedBox(height: 10),
                Text(
                  testStatus!,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: testStatus!.startsWith('Connected')
                        ? Colors.green.shade700
                        : Theme.of(ctx).colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: testing
                  ? null
                  : () async {
                      final url = controller.text.trim();
                      if (url.isEmpty) {
                        setDialogState(
                          () => testStatus = 'Enter a URL to test connection.',
                        );
                        return;
                      }
                      setDialogState(() {
                        testing = true;
                        testStatus = 'Testing...';
                      });
                      final ok =
                          await DatabaseService.instance.testMysqlConnection(url);
                      setDialogState(() {
                        testing = false;
                        testStatus = ok
                            ? 'Connected to MySQL backend!'
                            : 'Could not reach MySQL backend.';
                      });
                    },
              child: const Text('Test'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                await DatabaseService.instance.setMysqlApiUrl(controller.text);
                if (!ctx.mounted) return;
                Navigator.of(ctx).pop();
                await _loadData();
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _exportCsv() async {
    if (_records.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No attendance records to export for this date.')),
      );
      return;
    }

    final csv = DatabaseService.instance.buildCsv(_records);
    await Clipboard.setData(ClipboardData(text: csv));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Attendance CSV copied to clipboard.'),
        duration: Duration(seconds: 3),
      ),
    );
  }

  Future<void> _deleteEntry(DailyPersonAttendance item) async {
    if (item.checkIn?.id != null) {
      await DatabaseService.instance.deleteAttendanceRecord(item.checkIn!.id!);
    }
    if (item.checkOut?.id != null) {
      await DatabaseService.instance.deleteAttendanceRecord(item.checkOut!.id!);
    }
    await _loadData();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final dateLabel = 'Today, ${DateFormat.yMMMEd().format(_selectedDate)}';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Attendance Logs'),
        actions: [
          IconButton(
            onPressed: _openMysqlSettings,
            icon: Icon(
              _mysqlApiUrl != null ? Icons.cloud_done_outlined : Icons.storage_outlined,
            ),
            tooltip: _mysqlApiUrl != null
                ? 'MySQL Connected'
                : 'Configure MySQL Database',
          ),
          IconButton(
            onPressed: _exportCsv,
            icon: const Icon(Icons.download_outlined),
            tooltip: 'Copy CSV',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadData,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Row(
              children: [
                const Icon(Icons.calendar_today_outlined, size: 18),
                const SizedBox(width: 8),
                Text(
                  dateLabel,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _StatCard(
                    label: 'Enrolled',
                    value: '${_summary.totalEnrolled}',
                    icon: Icons.people_outline,
                    color: colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _StatCard(
                    label: 'Checked In',
                    value: '${_summary.presentToday}',
                    icon: Icons.login,
                    color: Colors.green.shade700,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _StatCard(
                    label: 'Checked Out',
                    value: '${_summary.checkedOutToday}',
                    icon: Icons.logout,
                    color: Colors.orange.shade800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              onChanged: (v) {
                _search = v;
                _loadData();
              },
              decoration: InputDecoration(
                hintText: 'Filter logs by name, ID, or department...',
                prefixIcon: const Icon(Icons.search),
                filled: true,
                fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 0),
              ),
            ),
            const SizedBox(height: 16),
            if (_isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_dailyList.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Column(
                  children: [
                    Icon(
                      Icons.event_note_outlined,
                      size: 56,
                      color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'No attendance records for this date',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Match a face in the Scan tab to record Check In and Final Check Out.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              )
            else
              ..._dailyList.map((item) {
                final photoBytes =
                    item.photoBase64 != null && item.photoBase64!.isNotEmpty
                        ? base64Decode(item.photoBase64!)
                        : null;
                final timeFmt = DateFormat.jm();

                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    elevation: 0,
                    color: colorScheme.surfaceContainerLow,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: colorScheme.outlineVariant.withValues(alpha: 0.6),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              CircleAvatar(
                                backgroundColor: colorScheme.primaryContainer,
                                backgroundImage: photoBytes != null
                                    ? MemoryImage(photoBytes)
                                    : null,
                                child: photoBytes != null
                                    ? null
                                    : Text(
                                        item.personName.isNotEmpty
                                            ? item.personName[0].toUpperCase()
                                            : '?',
                                      ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.personName,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 15,
                                      ),
                                    ),
                                    Text(
                                      '${item.employeeId} • ${item.department}',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                onPressed: () => _deleteEntry(item),
                                icon: Icon(
                                  Icons.delete_outline,
                                  size: 20,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                tooltip: 'Delete',
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: _TimeBadge(
                                  label: 'Check In',
                                  time: item.checkIn != null
                                      ? timeFmt.format(item.checkIn!.timestamp)
                                      : '--',
                                  active: item.checkIn != null,
                                  color: Colors.green.shade700,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _TimeBadge(
                                  label: 'Final Check Out',
                                  time: item.checkOut != null
                                      ? timeFmt.format(item.checkOut!.timestamp)
                                      : 'Pending',
                                  active: item.checkOut != null,
                                  color: Colors.orange.shade800,
                                ),
                              ),
                            ],
                          ),
                          if ((item.checkOut?.address ?? item.checkIn?.address) !=
                              null) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Icon(
                                  Icons.location_on_outlined,
                                  size: 14,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    (item.checkOut?.address ??
                                        item.checkIn?.address)!,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

class _TimeBadge extends StatelessWidget {
  final String label;
  final String time;
  final bool active;
  final Color color;

  const _TimeBadge({
    required this.label,
    required this.time,
    required this.active,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: active
            ? color.withValues(alpha: 0.12)
            : colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: active
              ? color.withValues(alpha: 0.4)
              : colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: active ? color : colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            time,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: active ? color : colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(height: 8),
          Text(
            value,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
          ),
        ],
      ),
    );
  }
}
