import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/role_cache.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

class OpsPage extends StatefulWidget {
  const OpsPage({super.key});

  @override
  State<OpsPage> createState() => _OpsPageState();
}

class _OpsPageState extends State<OpsPage> {
  late Future<_OpsData> _future;
  String? _error;
  bool _acting = false;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_OpsData> _load() async {
    final client = Supabase.instance.client;
    final awaiting = await client
        .from('bookings')
        .select('id, status, service_type, party_size, refund_status, restaurants(name, address, is_sample)')
        .eq('status', 'awaiting_restaurant')
        .order('created_at');
    final refunds = await client
        .from('bookings')
        .select('id, status, refund_status, restaurants(name)')
        .eq('refund_status', 'pending')
        .order('created_at');
    final disputes = await client
        .from('disputes')
        .select('id, booking_id, reason, status, created_at')
        .eq('status', 'open')
        .order('created_at');
    return _OpsData(
      awaiting: List<Map<String, dynamic>>.from(awaiting),
      refunds: List<Map<String, dynamic>>.from(refunds),
      disputes: List<Map<String, dynamic>>.from(disputes),
    );
  }

  Future<void> _refresh() async {
    setState(() {
      _future = _load();
      _error = null;
    });
  }

  Future<void> _confirm(String bookingId, String outcome) async {
    setState(() => _acting = true);
    try {
      final result = await Supabase.instance.client.rpc('confirm_restaurant_booking', params: {
        'p_booking_id': bookingId,
        'p_outcome': outcome,
        'p_notes': outcome == 'confirmed' ? 'Restaurant confirmed by operations' : 'Restaurant could not fulfil',
      });
      if (result['refund_status'] == 'pending') {
        await Supabase.instance.client.functions.invoke('refund-payment', body: {'bookingId': bookingId});
      }
      await _refresh();
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _refund(String bookingId) async {
    setState(() => _acting = true);
    try {
      await Supabase.instance.client.functions.invoke('refund-payment', body: {'bookingId': bookingId});
      await _refresh();
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _resolve(String disputeId, String outcome) async {
    setState(() => _acting = true);
    try {
      await Supabase.instance.client.rpc('resolve_dispute', params: {
        'p_dispute_id': disputeId,
        'p_outcome': outcome,
        'p_notes': 'Resolved by operations',
      });
      await _refresh();
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgGray,
      appBar: AppBar(
        title: const Text('Operations'),
        actions: [
          IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh)),
          IconButton(
            onPressed: () async {
              RoleCache.clear();
              await Supabase.instance.client.auth.signOut();
              if (context.mounted) context.go('/login');
            },
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: PhoneShell(
        child: FutureBuilder<_OpsData>(
          future: _future,
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final data = snapshot.data!;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
                const Text('Awaiting restaurant confirmation', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                const SizedBox(height: 12),
                if (data.awaiting.isEmpty) const SurfaceCard(child: Text('No bookings waiting for confirmation.')),
                ...data.awaiting.map((booking) {
                  final restaurant = booking['restaurants'] as Map<String, dynamic>?;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SurfaceCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(restaurant?['name'] as String? ?? 'Restaurant', style: const TextStyle(fontWeight: FontWeight.w800)),
                          Text('${booking['service_type']} · party of ${booking['party_size']}'),
                          if (restaurant?['is_sample'] == true)
                            const Text('Sample venue', style: TextStyle(color: AppTheme.textGray)),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton(
                                  onPressed: _acting ? null : () => _confirm(booking['id'] as String, 'confirmed'),
                                  child: const Text('Confirm'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: _acting ? null : () => _confirm(booking['id'] as String, 'cannot_fulfil'),
                                  child: const Text('Cannot fulfil'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 20),
                const Text('Pending refunds', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                const SizedBox(height: 12),
                if (data.refunds.isEmpty) const SurfaceCard(child: Text('No pending refunds.')),
                ...data.refunds.map((booking) {
                  final restaurant = booking['restaurants'] as Map<String, dynamic>?;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SurfaceCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(restaurant?['name'] as String? ?? 'Booking', style: const TextStyle(fontWeight: FontWeight.w800)),
                          Text('Status: ${prettyStatus(booking['status'] as String? ?? '')}'),
                          const SizedBox(height: 12),
                          ElevatedButton(
                            onPressed: _acting ? null : () => _refund(booking['id'] as String),
                            child: const Text('Process refund'),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 20),
                const Text('Open disputes', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                const SizedBox(height: 12),
                if (data.disputes.isEmpty) const SurfaceCard(child: Text('No open disputes.')),
                ...data.disputes.map((dispute) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SurfaceCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(dispute['reason'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: _acting ? null : () => _resolve(dispute['id'] as String, 'resolved_diner'),
                                  child: const Text('Refund diner'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: ElevatedButton(
                                  onPressed: _acting ? null : () => _resolve(dispute['id'] as String, 'resolved_runner'),
                                  child: const Text('Uphold runner'),
                                ),
                              ),
                            ],
                          ),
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
    );
  }
}

class _OpsData {
  final List<Map<String, dynamic>> awaiting;
  final List<Map<String, dynamic>> refunds;
  final List<Map<String, dynamic>> disputes;
  const _OpsData({required this.awaiting, required this.refunds, required this.disputes});
}
