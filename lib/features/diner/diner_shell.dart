import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/role_cache.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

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
  Widget build(BuildContext context) {
    final email = Supabase.instance.client.auth.currentUser?.email ?? 'Diner';
    return Scaffold(
      backgroundColor: AppTheme.bgGray,
      appBar: AppBar(title: const Text('Account')),
      body: PhoneShell(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SurfaceCard(
              child: Row(
                children: [
                  const CircleAvatar(
                    radius: 28,
                    backgroundColor: AppTheme.lightGreen,
                    child: Icon(Icons.person, color: AppTheme.primaryGreen),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(email, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                        const Text('Diner · Queue Relay and Pre-order Relay', style: TextStyle(color: AppTheme.textGray)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SurfaceCard(
              onTap: () => context.go('/diner/activity'),
              child: const Row(
                children: [
                  Icon(Icons.receipt_long, color: AppTheme.primaryGreen),
                  SizedBox(width: 12),
                  Expanded(child: Text('My relays', style: TextStyle(fontWeight: FontWeight.w700))),
                  Icon(Icons.chevron_right, color: AppTheme.textGray),
                ],
              ),
            ),
            const SizedBox(height: 24),
            OutlinedButton(
              onPressed: () async {
                RoleCache.clear();
                await Supabase.instance.client.auth.signOut();
              },
              child: const Text('Sign out'),
            ),
          ],
        ),
      ),
    );
  }
}
