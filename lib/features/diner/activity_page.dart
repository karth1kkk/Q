import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/live_updates.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

class DinerActivityPage extends StatefulWidget {
  const DinerActivityPage({super.key});

  @override
  State<DinerActivityPage> createState() => _DinerActivityPageState();
}

class _DinerActivityPageState extends State<DinerActivityPage> {
  late final LiveUpdates _live;
  _ActivityData? _data;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _reload();
    _live = LiveUpdates(onChange: _reload);
    _live.start(watchNotifications: true);
  }

  @override
  void dispose() {
    _live.stop();
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final data = await _load();
      if (mounted) {
        setState(() {
          _data = data;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<_ActivityData> _load() async {
    final uid = Supabase.instance.client.auth.currentUser!.id;
    final rows = await Supabase.instance.client
        .from('bookings')
        .select('id, status, refund_status, service_type, created_at, restaurants(name, address)')
        .eq('diner_id', uid)
        .order('created_at', ascending: false);
    final notices = await Supabase.instance.client
        .from('notifications')
        .select('id, booking_id, title, body, read_at, created_at')
        .order('created_at', ascending: false)
        .limit(20);
    return _ActivityData(
      bookings: List<Map<String, dynamic>>.from(rows),
      notifications: List<Map<String, dynamic>>.from(notices),
    );
  }

  Future<void> _openNotice(Map<String, dynamic> notice) async {
    try {
      if (notice['read_at'] == null) {
        await Supabase.instance.client.rpc('mark_notification_read', params: {
          'p_notification_id': notice['id'],
        });
      }
      final bookingId = notice['booking_id'] as String?;
      if (bookingId != null && mounted) {
        context.push('/diner/booking/$bookingId');
      }
      if (mounted) await _reload();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(e))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgGray,
      appBar: AppBar(title: const Text('Activity')),
      body: PhoneShell(
        child: RefreshIndicator(
          color: AppTheme.primaryGreen,
          onRefresh: _reload,
          child: Builder(
          builder: (context) {
            if (_error != null && _data == null) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: ErrorPanel(
                      message: userFacingError(_error!),
                      onRetry: _reload,
                    ),
                  ),
                ],
              );
            }
            if (_data == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final data = _data!;
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                if (data.notifications.isNotEmpty) ...[
                  const Text('Updates', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 12),
                  ...data.notifications.map((notice) {
                    final unread = notice['read_at'] == null;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: SurfaceCard(
                        onTap: () => _openNotice(notice),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              notice['title'] as String? ?? 'Update',
                              style: TextStyle(
                                fontWeight: unread ? FontWeight.w800 : FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              notice['body'] as String? ?? '',
                              style: const TextStyle(color: AppTheme.textGray, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 8),
                ],
                const Text('Relays', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                if (data.bookings.isEmpty)
                  const SurfaceCard(child: Text('No relays yet. Choose a restaurant to get started.')),
                ...data.bookings.map((booking) {
                  final restaurant = booking['restaurants'] as Map<String, dynamic>?;
                  final refund = booking['refund_status'] as String?;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SurfaceCard(
                      onTap: () => context.push('/diner/booking/${booking['id']}'),
                      child: Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: AppTheme.lightGreen,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.receipt_long, color: AppTheme.primaryGreen),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  restaurant?['name'] as String? ?? 'Booking',
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  [
                                    serviceLabel(booking['service_type'] as String?),
                                    prettyStatus(booking['status'] as String? ?? ''),
                                    if (refund != null && refund != 'none') prettyStatus(refund),
                                  ].join(' · '),
                                  style: const TextStyle(color: AppTheme.textGray, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right, color: AppTheme.textGray),
                        ],
                      ),
                    ),
                  );
                }),
              ],
            );
          },
        ),
        ),
      ),
    );
  }
}

class _ActivityData {
  final List<Map<String, dynamic>> bookings;
  final List<Map<String, dynamic>> notifications;
  const _ActivityData({required this.bookings, required this.notifications});
}
