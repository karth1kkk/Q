import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/role_cache.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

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

class RunnerProfilePage extends StatefulWidget {
  const RunnerProfilePage({super.key});

  @override
  State<RunnerProfilePage> createState() => _RunnerProfilePageState();
}

class _RunnerProfilePageState extends State<RunnerProfilePage> {
  final _icController = TextEditingController();
  String _depositStatus = 'none';
  bool _verified = false;
  bool _saving = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _icController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final uid = Supabase.instance.client.auth.currentUser!.id;
    final row = await Supabase.instance.client
        .from('runner_profiles')
        .select()
        .eq('user_id', uid)
        .maybeSingle();
    if (!mounted || row == null) return;
    setState(() {
      _icController.text = row['ic_number'] as String? ?? '';
      _depositStatus = row['deposit_status'] as String? ?? 'none';
      _verified = row['ic_verified'] as bool? ?? false;
    });
  }

  Future<void> _saveOnboarding() async {
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      final uid = Supabase.instance.client.auth.currentUser!.id;
      await Supabase.instance.client.from('runner_profiles').upsert({
        'user_id': uid,
        'ic_number': _icController.text.trim(),
      });
      await _load();
      setState(() => _message = 'Onboarding details saved. The RM50 deposit is not collected yet.');
    } catch (e) {
      setState(() => _message = userFacingError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = Supabase.instance.client.auth.currentUser?.email ?? 'Runner';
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
                    child: Icon(Icons.directions_run, color: AppTheme.primaryGreen),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(email, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                        Text(
                          _verified ? 'IC verified runner' : 'IC pending verification',
                          style: const TextStyle(color: AppTheme.textGray),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Onboarding', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  const SizedBox(height: 6),
                  Text(
                    _depositStatus == 'held'
                        ? 'Deposit status: recorded, not collected'
                        : 'Deposit status: not collected',
                    style: const TextStyle(color: AppTheme.textGray),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _icController,
                    decoration: const InputDecoration(labelText: 'IC number'),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: _saving ? null : _saveOnboarding,
                    child: Text(_saving ? 'Saving…' : 'Save onboarding'),
                  ),
                  if (_message != null) ...[
                    const SizedBox(height: 12),
                    Text(_message!),
                  ],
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
