// lib/features/auth/login_page.dart
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/role_cache.dart';
import '../../core/session.dart';
import '../../core/theme.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _emailController = TextEditingController();
  final _otpController = TextEditingController();

  String _selectedRole = 'diner'; // 'diner' or 'runner'
  bool _codeSent = false;
  bool _loading = false;
  String? _error;

  // ─── SEND OTP ────────────────────────────────────────────
  Future<void> _sendOtp() async {
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Please enter a valid email address');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      await Supabase.instance.client.auth.signInWithOtp(
        email: email,
        shouldCreateUser: true, // Allow new users to sign up
      );
      setState(() => _codeSent = true);
    } on AuthException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = 'Error: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ─── VERIFY OTP ──────────────────────────────────────────
  Future<void> _verifyOtp() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final response = await Supabase.instance.client.auth.verifyOTP(
        email: _emailController.text.trim(),
        token: _otpController.text.trim(),
        type: OtpType.email,
      );

      if (response.session == null) {
        setState(() => _error = 'Invalid code');
        return;
      }

      final userId = response.session!.user.id;

      // 1. Check if user exists
      final existing = await Supabase.instance.client
          .from('users')
          .select('role')
          .eq('id', userId)
          .maybeSingle();

      final existingRole = existing?['role'] as String?;

      if (existingRole != null) {
        // RETURNING USER
        RoleCache.set(existingRole);
        await sessionController.hydrateRole();
        if (!mounted) return;
        context.go(existingRole == 'runner' ? '/runner/jobs' : '/diner/browse');
        return;
      }

      // NEW USER
      // 2. Insert role into DB
      await Supabase.instance.client.from('users').upsert({
        'id': userId,
        'email': response.session!.user.email,
        'role': _selectedRole,
      });

      if (_selectedRole == 'runner') {
        await Supabase.instance.client
            .from('runner_profiles')
            .upsert({'user_id': userId});
      }

      // 3. Set cache AFTER DB insert is successful
      RoleCache.set(_selectedRole);
      await sessionController.hydrateRole();

      if (!mounted) return;
      // 4. Navigate
      context.go(_selectedRole == 'runner' ? '/runner/jobs' : '/diner/browse');

    } on AuthException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = 'Error: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  // ─── BUILD ───────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Logo / Header
                  const Icon(Icons.restaurant_menu,
                      size: 64, color: AppTheme.primaryGreen),
                  const SizedBox(height: 16),
                  Text(
                    'Table Relay',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textDark,
                        ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _codeSent
                        ? 'Enter the code sent to\n${_emailController.text}'
                        : 'Skip the queue. Or get paid to wait in one.',
                    style: const TextStyle(color: AppTheme.textGray),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 32),

                  if (!_codeSent) ...[
                    // Role Selector
                    const Text('I am a…',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _RoleTile(
                            label: 'Diner',
                            icon: Icons.restaurant,
                            selected: _selectedRole == 'diner',
                            onTap: _loading
                                ? null
                                : () => setState(() => _selectedRole = 'diner'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _RoleTile(
                            label: 'Runner',
                            icon: Icons.directions_run,
                            selected: _selectedRole == 'runner',
                            onTap: _loading
                                ? null
                                : () => setState(() => _selectedRole = 'runner'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),

                    // Email Input
                    TextField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      enabled: !_loading,
                      decoration: InputDecoration(
                        labelText: 'Email address',
                        hintText: 'you@example.com',
                        prefixIcon: const Icon(Icons.email_outlined),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        filled: true,
                        fillColor: AppTheme.bgGray,
                      ),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _loading ? null : _sendOtp,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryGreen,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: _loading
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : Text(
                              _selectedRole == 'runner'
                                  ? 'Continue as Runner'
                                  : 'Continue as Diner',
                              style: const TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.bold),
                            ),
                    ),
                  ] else ...[
                    // OTP Input
                    TextField(
                      controller: _otpController,
                      keyboardType: TextInputType.number,
                      enabled: !_loading,
                      autofocus: true,
                      maxLength: 6,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 24, letterSpacing: 12, fontWeight: FontWeight.bold),
                      decoration: InputDecoration(
                        labelText: '6-digit code',
                        hintText: '123456',
                        counterText: '',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        filled: true,
                        fillColor: AppTheme.bgGray,
                      ),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _loading ? null : _verifyOtp,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryGreen,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: _loading
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : const Text('Verify & Continue',
                              style: TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: _loading
                          ? null
                          : () => setState(() {
                                _codeSent = false;
                                _otpController.clear();
                                _error = null;
                              }),
                      icon: const Icon(Icons.arrow_back, size: 18),
                      label: const Text('Change email'),
                    ),
                  ],

                  // Error Message
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _error!,
                        style: TextStyle(color: Colors.red.shade700),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─── ROLE TILE WIDGET ────────────────────────────────────
class _RoleTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  const _RoleTile({
    required this.label,
    required this.icon,
    required this.selected,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppTheme.lightGreen : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected ? AppTheme.primaryGreen : Colors.grey.shade300,
          width: selected ? 2 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
          child: Column(
            children: [
              Icon(
                icon,
                size: 32,
                color: selected ? AppTheme.primaryGreen : AppTheme.textGray,
              ),
              const SizedBox(height: 8),
              Text(
                label,
                style: TextStyle(
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  color: selected ? AppTheme.primaryGreen : AppTheme.textDark,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}