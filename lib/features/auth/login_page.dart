import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/auth_flow.dart';
import '../../core/errors.dart';
import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _emailController = TextEditingController();
  final _otpController = TextEditingController();

  String _selectedRole = 'diner';
  bool _codeSent = false;
  bool _emailOpen = false;
  bool _loading = false;
  bool _googleReady = false;
  bool _checkingGoogle = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    final callbackError = AuthFlow.callbackError();
    if (callbackError != null) {
      _error = userFacingError(AuthException(callbackError));
    }
    _loadGoogleAvailability();
  }

  Future<void> _loadGoogleAvailability() async {
    final enabled = await AuthFlow.googleEnabled();
    if (!mounted) return;
    setState(() {
      _googleReady = enabled;
      _checkingGoogle = false;
    });
  }

  Future<void> _continueWithGoogle() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      if (!_googleReady) {
        setState(() {
          _error =
              'Google sign-in is not connected on this computer yet. Use email for now. After that you stay signed in.';
        });
        return;
      }

      await PendingLoginRole.save(_selectedRole);
      final launched = await Supabase.instance.client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: AuthFlow.oauthRedirectTo(),
        queryParams: const {
          'prompt': 'select_account',
        },
      );
      if (!launched && mounted) {
        setState(() => _error = 'Google sign-in could not be opened. Try again.');
      }
    } catch (e) {
      if (mounted) setState(() => _error = userFacingError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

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
      await PendingLoginRole.save(_selectedRole);
      await Supabase.instance.client.auth.signInWithOtp(
        email: email,
        shouldCreateUser: true,
      );
      setState(() => _codeSent = true);
    } catch (e) {
      setState(() => _error = userFacingError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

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

      final role = await AuthFlow.finishAfterSignIn(preferredRole: _selectedRole);
      await sessionController.hydrateRole();
      if (!mounted) return;
      if (role == null) {
        context.go('/role-select');
        return;
      }
      context.go(AuthFlow.homeForRole(role));
    } catch (e) {
      setState(() => _error = userFacingError(e));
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: PhoneShell(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
              decoration: const BoxDecoration(
                color: AppTheme.primaryGreen,
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Q:Table Relay',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Sign in once. Stay signed in on this device.',
                    style: TextStyle(color: Colors.white, fontSize: 15),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _codeSent ? 'Enter your login code' : 'Welcome',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textDark,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _codeSent
                          ? 'We sent a 6-digit code to ${_emailController.text}. Check Mailpit while testing locally.'
                          : 'Continue with Google, or use email once. You will not need to sign in again unless you sign out.',
                      style: const TextStyle(color: AppTheme.textGray),
                    ),
                    const SizedBox(height: 24),
                    if (!_codeSent) ...[
                      Row(
                        children: [
                          Expanded(
                            child: _RoleTile(
                              label: 'Diner',
                              subtitle: 'Queue or pre-order help',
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
                              subtitle: 'Approved restaurant jobs',
                              icon: Icons.directions_run,
                              selected: _selectedRole == 'runner',
                              onTap: _loading
                                  ? null
                                  : () => setState(() => _selectedRole = 'runner'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      OutlinedButton(
                        onPressed: _loading || _checkingGoogle ? null : _continueWithGoogle,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                          foregroundColor: AppTheme.textDark,
                          side: const BorderSide(color: AppTheme.line),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: _loading && !_emailOpen
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  _GoogleMark(),
                                  SizedBox(width: 10),
                                  Text('Continue with Google'),
                                ],
                              ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Google keeps you signed in the way Grab does. Use the same account next time and Q:Table Relay opens straight away.',
                        style: TextStyle(color: AppTheme.textGray, fontSize: 13),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 20),
                      if (!_emailOpen)
                        TextButton(
                          onPressed: _loading
                              ? null
                              : () => setState(() {
                                    _emailOpen = true;
                                    _error = null;
                                  }),
                          child: const Text('Use email instead'),
                        )
                      else ...[
                        TextField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          enabled: !_loading,
                          decoration: const InputDecoration(
                            labelText: 'Email address',
                            hintText: 'you@example.com',
                            prefixIcon: Icon(Icons.email_outlined),
                          ),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: _loading ? null : _sendOtp,
                          child: _loading
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  _selectedRole == 'runner'
                                      ? 'Continue as Runner'
                                      : 'Continue as Diner',
                                ),
                        ),
                      ],
                    ] else ...[
                      TextField(
                        controller: _otpController,
                        keyboardType: TextInputType.number,
                        enabled: !_loading,
                        autofocus: true,
                        maxLength: 6,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 24,
                          letterSpacing: 12,
                          fontWeight: FontWeight.bold,
                        ),
                        decoration: const InputDecoration(
                          labelText: '6-digit code',
                          counterText: '',
                        ),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: _loading ? null : _verifyOtp,
                        child: _loading
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text('Verify and continue'),
                      ),
                      TextButton(
                        onPressed: _loading
                            ? null
                            : () => setState(() {
                                  _codeSent = false;
                                  _otpController.clear();
                                  _error = null;
                                }),
                        child: const Text('Use a different email'),
                      ),
                    ],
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
          ],
        ),
      ),
    );
  }
}

class _GoogleMark extends StatelessWidget {
  const _GoogleMark();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: AppTheme.line),
      ),
      child: const Text(
        'G',
        style: TextStyle(
          fontWeight: FontWeight.w800,
          fontSize: 13,
          color: Color(0xFF4285F4),
        ),
      ),
    );
  }
}

class _RoleTile extends StatelessWidget {
  final String label;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  const _RoleTile({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.selected,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppTheme.lightGreen : AppTheme.bgGray,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? AppTheme.primaryGreen : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: selected ? AppTheme.primaryGreen : AppTheme.textGray),
              const SizedBox(height: 8),
              Text(
                label,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
              Text(subtitle, style: const TextStyle(color: AppTheme.textGray, fontSize: 12)),
            ],
          ),
        ),
      ),
    );
  }
}
