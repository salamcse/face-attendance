import 'package:material_ui/material_ui.dart';

import 'attendance_screen.dart';
import 'click_screen.dart';
import 'people_screen.dart';
import 'scanner_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _currentIndex = 0;
  int _refreshTrigger = 0;

  void _bumpRefresh() {
    setState(() => _refreshTrigger++);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: [
          ScannerScreen(
            isActive: _currentIndex == 0,
            refreshTrigger: _refreshTrigger,
            onAttendanceRecorded: _bumpRefresh,
          ),
          ClickScreen(
            isActive: _currentIndex == 1,
            refreshTrigger: _refreshTrigger,
            onAttendanceRecorded: _bumpRefresh,
          ),
          PeopleScreen(
            onPeopleChanged: _bumpRefresh,
          ),
          AttendanceScreen(
            refreshTrigger: _refreshTrigger,
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (idx) => setState(() => _currentIndex = idx),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.face_outlined),
            selectedIcon: Icon(Icons.face),
            label: 'Scan',
          ),
          NavigationDestination(
            icon: Icon(Icons.touch_app_outlined),
            selectedIcon: Icon(Icons.touch_app),
            label: 'Click',
          ),
          NavigationDestination(
            icon: Icon(Icons.people_outline),
            selectedIcon: Icon(Icons.people),
            label: 'People',
          ),
          NavigationDestination(
            icon: Icon(Icons.fact_check_outlined),
            selectedIcon: Icon(Icons.fact_check),
            label: 'Attendance',
          ),
        ],
      ),
    );
  }
}
