import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/profile.dart';
import '../../core/role_cache.dart';
import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

class PersonalDetailsPage extends StatefulWidget {
  final bool setup;

  const PersonalDetailsPage({
    super.key,
    this.setup = false,
  });

  @override
  State<PersonalDetailsPage> createState() => _PersonalDetailsPageState();
}

class _PersonalDetailsPageState extends State<PersonalDetailsPage> {
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameController.text = ProfileCache.formName;
    _phoneController.text = ProfileCache.formPhone;
    if (_nameController.text.isEmpty || _phoneController.text.isEmpty) {
      _prefillGoogleDetails();
    }
  }

  Future<void> _prefillGoogleDetails() async {
    final google = await loadGoogleProfile();
    if (!mounted) return;
    setState(() {
      if (_nameController.text.isEmpty && (google.name ?? '').isNotEmpty) {
        _nameController.text = google.name!;
      }
      if (_phoneController.text.isEmpty && (google.phone ?? '').isNotEmpty) {
        _phoneController.text = localPhoneForInput(google.phone);
      }
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  String get _homePath {
    if (RoleCache.isRunner) return '/runner/jobs';
    return '/diner/browse';
  }

  String get _accountPath {
    if (RoleCache.isRunner) return '/runner/profile';
    return '/diner/profile';
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ProfileService.save(
        name: _nameController.text,
        phone: _phoneController.text,
        phoneRequired: widget.setup,
      );
      await sessionController.refreshProfile();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Personal details saved')),
      );
      if (widget.setup) {
        context.go(_homePath);
      } else {
        context.go(_accountPath);
      }
    } catch (e) {
      setState(() => _error = userFacingError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _skip() async {
    await sessionController.skipProfileSetup();
    if (!mounted) return;
    context.go(_homePath);
  }

  @override
  Widget build(BuildContext context) {
    final email = ProfileCache.email ??
        Supabase.instance.client.auth.currentUser?.email ??
        '';

    return Scaffold(
      backgroundColor: AppTheme.bgGray,
      appBar: AppBar(
        title: Text(widget.setup ? 'Complete your profile' : 'Personal details'),
        automaticallyImplyLeading: false,
        leading: widget.setup
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go(_accountPath);
                  }
                },
              ),
      ),
      body: PhoneShell(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            Text(
              widget.setup
                  ? (ProfileCache.googleLinked
                      ? 'Your Google name is filled in. Add your mobile number so runners and restaurants can reach you.'
                      : 'Add the name and mobile number runners and restaurants can use for your relays.')
                  : 'Update the name and mobile number used for your relays.',
              style: const TextStyle(color: AppTheme.textGray, height: 1.4),
            ),
            const SizedBox(height: 20),
            SurfaceCard(
              child: Column(
                children: [
                  TextField(
                    controller: _nameController,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.name],
                    enabled: !_saving,
                    decoration: const InputDecoration(
                      labelText: 'Full name',
                      hintText: 'As you want it shown in the app',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _phoneController,
                    keyboardType: TextInputType.phone,
                    textInputAction: TextInputAction.done,
                    autofillHints: const [AutofillHints.telephoneNumber],
                    enabled: !_saving,
                    decoration: const InputDecoration(
                      labelText: 'Mobile number',
                      hintText: '0123456789',
                      helperText: 'Malaysian mobile, for example 012-345 6789',
                      prefixIcon: Icon(Icons.phone_outlined),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.bgGray,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.line),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.email_outlined, color: AppTheme.textGray),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Email',
                                style: TextStyle(color: AppTheme.textGray, fontSize: 12),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                email.isEmpty ? 'No email on this account' : email,
                                style: const TextStyle(
                                  color: AppTheme.textDark,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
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
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save details'),
            ),
            if (widget.setup) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: _saving ? null : _skip,
                child: const Text('Skip for now'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
