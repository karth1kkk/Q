import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/role_cache.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

class RatingPage extends StatefulWidget {
  final String jobId;
  const RatingPage({super.key, required this.jobId});

  @override
  State<RatingPage> createState() => _RatingPageState();
}

class _RatingPageState extends State<RatingPage> {
  int _score = 5;
  final _comment = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final job = await Supabase.instance.client
          .from('jobs_client')
          .select('runner_id, bookings(diner_id)')
          .eq('id', widget.jobId)
          .single();
      final booking = job['bookings'] as Map<String, dynamic>;
      final fromId = Supabase.instance.client.auth.currentUser!.id;
      final toId = RoleCache.isDiner ? job['runner_id'] as String : booking['diner_id'] as String;

      await Supabase.instance.client.from('ratings').insert({
        'job_id': widget.jobId,
        'from_user_id': fromId,
        'to_user_id': toId,
        'score': _score,
        'comment': _comment.text.trim(),
      });
      if (!mounted) return;
      context.go(RoleCache.isRunner ? '/runner/jobs' : '/diner/browse');
    } catch (e) {
      setState(() => _error = userFacingError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgGray,
      appBar: AppBar(title: const Text('Rate this relay')),
      body: PhoneShell(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SurfaceCard(
                child: Column(
                  children: [
                    const Text(
                      'How did the handoff go?',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(5, (i) {
                        final value = i + 1;
                        return IconButton(
                          onPressed: () => setState(() => _score = value),
                          icon: Icon(
                            value <= _score ? Icons.star : Icons.star_border,
                            color: AppTheme.warning,
                            size: 36,
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _comment,
                      decoration: const InputDecoration(labelText: 'Comment (optional)'),
                      maxLines: 3,
                    ),
                  ],
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: Colors.red)),
              ],
              const Spacer(),
              ElevatedButton(
                onPressed: _saving ? null : _submit,
                child: Text(_saving ? 'Saving…' : 'Submit rating'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
