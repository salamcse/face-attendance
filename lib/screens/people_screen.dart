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
  bool _isLoading = true;
  bool _isDeviceEnrolled = false;
  String? _deviceEnrollmentName;

  @override
  void initState() {
    super.initState();
    _loadPeople();
  }

  /// This device only ever shows the single person enrolled on it (if any) —
  /// not the whole company roster from the shared backend.
  Future<void> _loadPeople() async {
    setState(() => _isLoading = true);
    final enrollment = await DatabaseService.instance.getDeviceEnrollment();
    final people = enrollment == null
        ? <Person>[]
        : (await DatabaseService.instance.getAllPeople())
            .where((p) => p.id == enrollment.personId)
            .toList();
    if (!mounted) return;
    setState(() {
      _people = people;
      _isDeviceEnrolled = enrollment != null;
      _deviceEnrollmentName = enrollment?.name;
      _isLoading = false;
    });
  }

  Future<void> _openEnrollScreen() async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const EnrollPersonScreen()),
    );
    if (added == true) {
      await _loadPeople();
      widget.onPeopleChanged();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Person enrolled successfully.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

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
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _people.isEmpty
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
                                'No people enrolled yet',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Tap "Enroll" to register a person using the camera or a photo.',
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
                          itemCount: _people.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final person = _people[index];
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
