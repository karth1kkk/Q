import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/profile.dart';
import '../../core/role_cache.dart';
import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

class RoleSelectPage extends StatefulWidget {
  const RoleSelectPage({super.key});

  @override
  State<RoleSelectPage> createState() => _RoleSelectPageState();
}

class _RoleSelectPageState extends State<RoleSelectPage> {
  bool _saving = false;

  Future<void> _pickRole(String role) async {
    setState(() => _saving = true);
    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) throw Exception('Not logged in');

      final google = googleProfileFromUser(user);
      await Supabase.instance.client.from('users').upsert({
        'id': user.id,
        'email': user.email,
        'phone': normalizeMalaysianPhone(google.phone ?? user.phone ?? ''),
        'name': google.name,
        'role': role,
      });

      if (role == 'runner') {
        await Supabase.instance.client
            .from('runner_profiles')
            .upsert({'user_id': user.id});
      }

      RoleCache.set(role);
      await sessionController.hydrateRole();

      if (!mounted) return;
      context.go(role == 'runner' ? '/runner/jobs' : '/diner/browse');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: PhoneShell(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 72, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'How will you use Q:Table Relay?',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              const Text(
                'Book dining convenience, or help as a runner.',
                style: TextStyle(color: AppTheme.textGray),
              ),
              const SizedBox(height: 32),
              _RoleCard(
                title: 'I want dining convenience',
                subtitle: 'Use Queue Relay or Pre-order Relay',
                icon: Icons.restaurant,
                onTap: _saving ? null : () => _pickRole('diner'),
              ),
              const SizedBox(height: 12),
              _RoleCard(
                title: 'I want to work as a runner',
                subtitle: 'Coordinate restaurant-approved jobs for the quoted payout',
                icon: Icons.directions_run,
                onTap: _saving ? null : () => _pickRole('runner'),
              ),
              if (_saving) ...[
                const SizedBox(height: 24),
                const Center(child: CircularProgressIndicator()),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback? onTap;

  const _RoleCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      onTap: onTap,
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
                const SizedBox(height: 4),
                Text(subtitle, style: const TextStyle(color: AppTheme.textGray, fontSize: 13)),
              ],
            ),
          ),
          const Icon(Icons.chevron_right, color: AppTheme.textGray),
        ],
      ),
    );
  }
}
