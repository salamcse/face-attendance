import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/person.dart';
import '../services/database_service.dart';
import 'enroll_person_screen.dart';

class PeopleScreen extends StatefulWidget {
  final VoidCallback onPeopleChanged;

  const PeopleScreen({super.key, required this.onPeopleChanged});

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> {
  List<Person> _people = [];
  String _search = '';
  bool _isLoading = true;
  bool _isDeviceEnrolled = false;
  String? _deviceEnrollmentName;

  @override
  void initState() {
    super.initState();
    _loadPeople();
    _loadDeviceEnrollmentStatus();
  }

  Future<void> _loadPeople() async {
    setState(() => _isLoading = true);
    final people = await DatabaseService.instance.getAllPeople();
    if (!mounted) return;
    setState(() {
      _people = people;
      _isLoading = false;
    });
  }

  Future<void> _loadDeviceEnrollmentStatus() async {
    final enrollment = await DatabaseService.instance.getDeviceEnrollment();
    if (!mounted) return;
    setState(() {
      _isDeviceEnrolled = enrollment != null;
      _deviceEnrollmentName = enrollment?.name;
    });
  }

  Future<void> _resetDeviceEnrollment() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset Device Enrollment?'),
        content: Text(
          'This phone is currently locked to "$_deviceEnrollmentName". '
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
    await _loadDeviceEnrollmentStatus();
  }

  Future<void> _openEnrollScreen() async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const EnrollPersonScreen()),
    );
    await _loadDeviceEnrollmentStatus();
    if (added == true) {
      await _loadPeople();
      widget.onPeopleChanged();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Person enrolled successfully.')),
      );
    }
  }

  Future<void> _confirmDelete(Person person) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Enrolled Person'),
        content: Text(
          'Delete ${person.name} (${person.employeeId}) and their attendance history?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true && person.id != null) {
      await DatabaseService.instance.deletePerson(person.id!);
      await _loadPeople();
      widget.onPeopleChanged();
    }
  }

  List<Person> get _filteredPeople {
    if (_search.trim().isEmpty) return _people;
    final q = _search.trim().toLowerCase();
    return _people.where((p) {
      return p.name.toLowerCase().contains(q) ||
          p.employeeId.toLowerCase().contains(q) ||
          p.department.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final filtered = _filteredPeople;

    return Scaffold(
      appBar: AppBar(
        title: Text('Enrolled People (${_people.length})'),
      ),
      floatingActionButton: _isDeviceEnrolled
          ? null
          : FloatingActionButton.extended(
              onPressed: _openEnrollScreen,
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('Enroll'),
            ),
      body: Column(
        children: [
          if (_isDeviceEnrolled)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.secondaryContainer.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(Icons.lock_outline, size: 20, color: colorScheme.onSecondaryContainer),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Device locked to "$_deviceEnrollmentName"',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: colorScheme.onSecondaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _resetDeviceEnrollment,
                      child: const Text('Reset'),
                    ),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: TextField(
              onChanged: (v) => setState(() => _search = v),
              decoration: InputDecoration(
                hintText: 'Search by name, ID, or department...',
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
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(32),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.people_outline,
                                size: 64,
                                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _people.isEmpty
                                    ? 'No people enrolled yet'
                                    : 'No matching people found',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _people.isEmpty
                                    ? 'Tap "Enroll" to register a person using the camera or a photo.'
                                    : 'Try adjusting your search query.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: colorScheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _loadPeople,
                        child: ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final person = filtered[index];
                            final photoBytes = person.photoBytes;

                            return Card(
                              elevation: 0,
                              color: colorScheme.surfaceContainerLow,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: BorderSide(
                                  color: colorScheme.outlineVariant.withValues(alpha: 0.6),
                                ),
                              ),
                              child: ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                leading: CircleAvatar(
                                  radius: 26,
                                  backgroundColor: colorScheme.primaryContainer,
                                  backgroundImage: photoBytes != null
                                      ? MemoryImage(photoBytes)
                                      : null,
                                  child: photoBytes != null
                                      ? null
                                      : Text(
                                          person.name.isNotEmpty
                                              ? person.name[0].toUpperCase()
                                              : '?',
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: colorScheme.onPrimaryContainer,
                                          ),
                                        ),
                                ),
                                title: Text(
                                  person.name,
                                  style: const TextStyle(fontWeight: FontWeight.w600),
                                ),
                                subtitle: Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('${person.employeeId} • ${person.department}'),
                                      const SizedBox(height: 4),
                                      Text(
                                        '${person.embeddings.length} face sample${person.embeddings.length == 1 ? '' : 's'} • Enrolled ${DateFormat.yMMMd().format(person.createdAt)}',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                trailing: IconButton(
                                  icon: Icon(
                                    Icons.delete_outline,
                                    color: colorScheme.error,
                                  ),
                                  onPressed: () => _confirmDelete(person),
                                  tooltip: 'Delete',
                                ),
                              ),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}
