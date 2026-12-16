import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/profile.dart';
import '../../core/role_cache.dart';
import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

class AccountPage extends StatefulWidget {
  const AccountPage({super.key});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final _icController = TextEditingController();
  String _depositStatus = 'none';
  bool _verified = false;
  bool _saving = false;
  String? _message;

  bool get _isRunner => RoleCache.isRunner;

  @override
  void initState() {
    super.initState();
    sessionController.addListener(_onSession);
    if (_isRunner) _loadRunner();
  }

  @override
  void dispose() {
    sessionController.removeListener(_onSession);
    _icController.dispose();
    super.dispose();
  }

  void _onSession() {
    if (mounted) setState(() {});
  }

  Future<void> _loadRunner() async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;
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
      await _loadRunner();
      setState(() => _message = 'Onboarding details saved. The RM50 deposit is not collected yet.');
    } catch (e) {
      setState(() => _message = userFacingError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _signOut() async {
    RoleCache.clear();
    ProfileCache.clear();
    await Supabase.instance.client.auth.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final email = ProfileCache.email ??
        Supabase.instance.client.auth.currentUser?.email ??
        '';
    final detailsPath =
        _isRunner ? '/runner/profile/details' : '/diner/profile/details';

    return Scaffold(
      backgroundColor: AppTheme.bgGray,
      body: PhoneShell(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            Material(
              color: AppTheme.primaryGreen,
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
              child: InkWell(
                onTap: () => context.push(detailsPath),
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 56, 20, 24),
                  child: Column(
                    children: [
                      CircleAvatar(
                        radius: 36,
                        backgroundColor: Colors.white,
                        child: Text(
                          ProfileCache.initials,
                          style: const TextStyle(
                            color: AppTheme.primaryGreen,
                            fontWeight: FontWeight.w800,
                            fontSize: 22,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        ProfileCache.hasName
                            ? ProfileCache.displayName
                            : 'Add your name',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _isRunner
                            ? (_verified ? 'Runner · IC verified' : 'Runner · IC pending')
                            : 'Diner · Queue Relay and Pre-order Relay',
                        style: const TextStyle(color: Colors.white),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        ProfileCache.hasPhone
                            ? formatPhone(ProfileCache.phone)
                            : 'Add mobile number',
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                      ),
                      if (email.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          email,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70, fontSize: 13),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text(
                          'Edit profile',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Column(
                children: [
                  if (!ProfileCache.isComplete)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: SurfaceCard(
                        onTap: () => context.push(detailsPath),
                        child: const Row(
                          children: [
                            Icon(Icons.info_outline, color: AppTheme.primaryGreen),
                            SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Complete your profile so relays can reach you.',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                            Icon(Icons.chevron_right, color: AppTheme.textGray),
                          ],
                        ),
                      ),
                    ),
                  SurfaceCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        _AccountRow(
                          icon: Icons.badge_outlined,
                          title: 'Personal details',
                          subtitle: ProfileCache.hasName
                              ? '${ProfileCache.displayName} · ${formatPhone(ProfileCache.phone)}'
                              : 'Name, mobile number, and email',
                          onTap: () => context.push(detailsPath),
                        ),
                        const Divider(height: 1, color: AppTheme.line),
                        _AccountRow(
                          icon: _isRunner ? Icons.work_outline : Icons.receipt_long_outlined,
                          title: _isRunner ? 'My jobs' : 'My relays',
                          subtitle: _isRunner
                              ? 'Accepted and active restaurant jobs'
                              : 'Queue Relay and Pre-order Relay history',
                          onTap: () => context.go(
                            _isRunner ? '/runner/jobs' : '/diner/activity',
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_isRunner) ...[
                    const SizedBox(height: 16),
                    SurfaceCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Runner onboarding',
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                          ),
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
                  ],
                  const SizedBox(height: 24),
                  OutlinedButton(
                    onPressed: _signOut,
                    child: const Text('Sign out'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _AccountRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: AppTheme.lightGreen,
              child: Icon(icon, color: AppTheme.primaryGreen),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(color: AppTheme.textGray, fontSize: 13),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: AppTheme.textGray),
          ],
        ),
      ),
    );
  }
}
