import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../account/account_page.dart';

class DinerShell extends StatelessWidget {
  final Widget child;
  const DinerShell({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final location = GoRouterState.of(context).uri.toString();
    final index = location.contains('activity')
        ? 1
        : location.contains('profile')
            ? 2
            : 0;

    return Scaffold(
      body: child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        backgroundColor: Colors.white,
        indicatorColor: AppTheme.lightGreen,
        onDestinationSelected: (i) {
          if (i == 0) context.go('/diner/browse');
          if (i == 1) context.go('/diner/activity');
          if (i == 2) context.go('/diner/profile');
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Activity'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Account'),
        ],
      ),
    );
  }
}

class DinerProfilePage extends StatelessWidget {
  const DinerProfilePage({super.key});

  @override
  Widget build(BuildContext context) => const AccountPage();
}
