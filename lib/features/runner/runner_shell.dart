import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/role_cache.dart';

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
        onDestinationSelected: (i) {
          if (i == 0) context.go('/runner/jobs');
          if (i == 1) context.go('/runner/profile');
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.work), label: 'Jobs'),
          NavigationDestination(icon: Icon(Icons.account_circle), label: 'Profile'),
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
        'deposit_status': _depositStatus == 'none' ? 'held' : _depositStatus,
        'deposit_amount': 50,
      });
      await _load();
      setState(() => _message = 'Onboarding details saved. Deposit is recorded as held for MVP.');
    } catch (e) {
      setState(() => _message = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Runner Profile')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(_verified ? 'IC verified' : 'IC pending verification'),
          const SizedBox(height: 8),
          Text('Deposit status: $_depositStatus'),
          const SizedBox(height: 16),
          TextField(
            controller: _icController,
            decoration: const InputDecoration(
              labelText: 'IC number',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _saving ? null : _saveOnboarding,
            child: Text(_saving ? 'Saving…' : 'Save onboarding + RM50 deposit'),
          ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(_message!),
          ],
          const SizedBox(height: 32),
          FilledButton(
            onPressed: () async {
              RoleCache.clear();
              await Supabase.instance.client.auth.signOut();
            },
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
  }
}
