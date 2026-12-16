import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../account/account_page.dart';

class RunnerShell extends StatelessWidget {
  final Widget child;
  const RunnerShell({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final location = GoRouterState.of(context).uri.toString();
    final index = location.contains('profile') ? 1 : 0;

    return Scaffold(
      body: child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        backgroundColor: Colors.white,
        indicatorColor: AppTheme.lightGreen,
        onDestinationSelected: (i) {
          if (i == 0) context.go('/runner/jobs');
          if (i == 1) context.go('/runner/profile');
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.work_outline),
            selectedIcon: Icon(Icons.work),
            label: 'Jobs',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Account',
          ),
        ],
      ),
    );
  }
}

class RunnerProfilePage extends StatelessWidget {
  const RunnerProfilePage({super.key});

  @override
  Widget build(BuildContext context) => const AccountPage();
}
