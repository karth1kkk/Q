import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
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
  String _tab = 'queue';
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
        .select('id, status, service_type, party_size, refund_status, restaurants(name, address, is_sample), users(email)')
        .eq('status', 'awaiting_restaurant')
        .order('created_at');
    final recent = await client
        .from('bookings')
        .select('id, status, service_type, party_size, refund_status, created_at, restaurants(name), users(email)')
        .order('created_at', ascending: false)
        .limit(60);
    const closed = {'completed', 'cancelled', 'cannot_fulfil', 'no_show', 'expired'};
    final live = List<Map<String, dynamic>>.from(recent)
        .where((booking) => !closed.contains(booking['status']))
        .toList();
    final liveIds = live.map((booking) => booking['id'] as String).toList();
    final jobs = liveIds.isEmpty
        ? <Map<String, dynamic>>[]
        : List<Map<String, dynamic>>.from(
            await client
                .from('jobs_client')
                .select('id, booking_id, status, runner_id')
                .inFilter('booking_id', liveIds),
          );
    final jobsByBooking = {
      for (final job in jobs) job['booking_id'] as String: job,
    };
    for (final booking in live) {
      booking['job'] = jobsByBooking[booking['id']];
    }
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
    final restaurants = await client
        .from('restaurants')
        .select()
        .order('name');
    final runners = await client
        .from('runner_profiles')
        .select('user_id, ic_number, ic_verified, is_active, jobs_completed, rating_avg, users(email)')
        .order('user_id');
    final payouts = await client
        .from('transactions')
        .select('id, booking_id, job_id, amount, status, ledger_kind, created_at')
        .eq('type', 'runner_payout')
        .eq('status', 'pending')
        .order('created_at');
    return _OpsData(
      awaiting: List<Map<String, dynamic>>.from(awaiting),
      live: List<Map<String, dynamic>>.from(live),
      refunds: List<Map<String, dynamic>>.from(refunds),
      disputes: List<Map<String, dynamic>>.from(disputes),
      restaurants: List<Map<String, dynamic>>.from(restaurants),
      runners: List<Map<String, dynamic>>.from(runners),
      payouts: List<Map<String, dynamic>>.from(payouts),
    );
  }

  Future<void> _refresh() async {
    setState(() {
      _future = _load();
      _error = null;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _acting = true;
      _error = null;
    });
    try {
      await action();
      await _refresh();
    } catch (e) {
      setState(() => _error = userFacingError(e));
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _confirm(String bookingId, String outcome) {
    return _run(() async {
      final result = await Supabase.instance.client.rpc('confirm_restaurant_booking', params: {
        'p_booking_id': bookingId,
        'p_outcome': outcome,
        'p_notes': outcome == 'confirmed' ? 'Restaurant confirmed by operations' : 'Restaurant could not fulfil',
      });
      if (result['refund_status'] == 'pending') {
        await Supabase.instance.client.functions.invoke('refund-payment', body: {'bookingId': bookingId});
      }
    });
  }

  Future<void> _refund(String bookingId) {
    return _run(() async {
      await Supabase.instance.client.functions.invoke('refund-payment', body: {'bookingId': bookingId});
    });
  }

  Future<void> _resolve(String disputeId, String bookingId, String outcome) {
    return _run(() async {
      await Supabase.instance.client.rpc('resolve_dispute', params: {
        'p_dispute_id': disputeId,
        'p_outcome': outcome,
        'p_notes': 'Resolved by operations',
      });
      if (outcome == 'resolved_diner') {
        await Supabase.instance.client.functions.invoke('refund-payment', body: {'bookingId': bookingId});
      }
    });
  }

  Future<void> _updateRestaurant(String id, Map<String, dynamic> params) {
    return _run(() async {
      await Supabase.instance.client.rpc('admin_update_restaurant', params: {
        'p_restaurant_id': id,
        ...params,
      });
    });
  }

  Future<void> _editProcedure(Map<String, dynamic> restaurant) async {
    final controller = TextEditingController(
      text: restaurant['handoff_procedure'] as String? ?? '',
    );
    final procedure = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Handoff procedure'),
        content: TextField(
          controller: controller,
          maxLines: 5,
          decoration: const InputDecoration(
            labelText: 'Restaurant-approved steps',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back')),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (procedure == null || procedure.isEmpty) return;
    await _updateRestaurant(restaurant['id'] as String, {'p_handoff_procedure': procedure});
  }

  Future<void> _recordConsent(Map<String, dynamic> restaurant) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Record written consent?'),
        content: Text(
          'Only continue if ${restaurant['name']} has signed the written procedure. Sample venues must stay labelled until that happens.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Back')),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Consent is signed'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _updateRestaurant(restaurant['id'] as String, {'p_record_consent': true});
  }

  Future<void> _verifyRunner(String userId, bool verified) {
    return _run(() async {
      await Supabase.instance.client.rpc('admin_set_runner_verification', params: {
        'p_user_id': userId,
        'p_verified': verified,
      });
    });
  }

  Future<void> _setRunnerActive(String userId, bool active) {
    return _run(() async {
      await Supabase.instance.client.rpc('admin_set_runner_active', params: {
        'p_user_id': userId,
        'p_active': active,
      });
    });
  }

  Future<void> _reconcile(String transactionId) {
    return _run(() async {
      await Supabase.instance.client.rpc('admin_reconcile_payout', params: {
        'p_transaction_id': transactionId,
      });
    });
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
            if (snapshot.hasError) {
              return Center(
                child: ErrorPanel(
                  message: userFacingError(snapshot.error!),
                  onRetry: _refresh,
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final data = snapshot.data!;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(_error!, style: const TextStyle(color: Colors.red)),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _TabChip(label: 'Queue', selected: _tab == 'queue', onTap: () => setState(() => _tab = 'queue')),
                    _TabChip(label: 'Bookings', selected: _tab == 'bookings', onTap: () => setState(() => _tab = 'bookings')),
                    _TabChip(label: 'Restaurants', selected: _tab == 'restaurants', onTap: () => setState(() => _tab = 'restaurants')),
                    _TabChip(label: 'Runners', selected: _tab == 'runners', onTap: () => setState(() => _tab = 'runners')),
                    _TabChip(label: 'Money', selected: _tab == 'money', onTap: () => setState(() => _tab = 'money')),
                  ],
                ),
                const SizedBox(height: 16),
                if (_tab == 'queue') ..._queue(data),
                if (_tab == 'bookings') ..._bookings(data),
                if (_tab == 'restaurants') ..._restaurants(data),
                if (_tab == 'runners') ..._runners(data),
                if (_tab == 'money') ..._money(data),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _queue(_OpsData data) {
    return [
      const Text('Awaiting restaurant confirmation', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
      const SizedBox(height: 12),
      if (data.awaiting.isEmpty) const SurfaceCard(child: Text('No bookings waiting for confirmation.')),
      ...data.awaiting.map((booking) {
        final restaurant = booking['restaurants'] as Map<String, dynamic>?;
        final diner = booking['users'] as Map<String, dynamic>?;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(restaurant?['name'] as String? ?? 'Restaurant', style: const TextStyle(fontWeight: FontWeight.w800)),
                if (diner?['email'] != null)
                  Text(diner!['email'] as String, style: const TextStyle(color: AppTheme.textGray, fontSize: 12)),
                Text('${serviceLabel(booking['service_type'] as String?)} · party of ${booking['party_size']}'),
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
    ];
  }

  List<Widget> _bookings(_OpsData data) {
    return [
      const Text('Live bookings', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
      const SizedBox(height: 12),
      if (data.live.isEmpty) const SurfaceCard(child: Text('No live bookings.')),
      ...data.live.map((booking) {
        final restaurant = booking['restaurants'] as Map<String, dynamic>?;
        final diner = booking['users'] as Map<String, dynamic>?;
        final job = booking['job'] as Map<String, dynamic>?;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(restaurant?['name'] as String? ?? 'Booking', style: const TextStyle(fontWeight: FontWeight.w800)),
                if (diner?['email'] != null)
                  Text(diner!['email'] as String, style: const TextStyle(color: AppTheme.textGray, fontSize: 12)),
                Text(
                  [
                    serviceLabel(booking['service_type'] as String?),
                    prettyStatus(booking['status'] as String? ?? ''),
                    if (job != null) 'Job ${prettyStatus(job['status'] as String? ?? '')}',
                    if ((booking['refund_status'] as String?) != null && booking['refund_status'] != 'none')
                      prettyStatus(booking['refund_status'] as String),
                  ].join(' · '),
                  style: const TextStyle(color: AppTheme.textGray, fontSize: 12),
                ),
              ],
            ),
          ),
        );
      }),
    ];
  }

  List<Widget> _restaurants(_OpsData data) {
    return [
      const Text('Restaurant participation', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
      const SizedBox(height: 8),
      const Text(
        'Sample venues stay labelled as samples until written consent is recorded. Record consent only after the restaurant signs the procedure. A live pilot needs one consenting restaurant.',
        style: TextStyle(color: AppTheme.textGray, fontSize: 12),
      ),
      const SizedBox(height: 12),
      ...data.restaurants.map((restaurant) {
        final id = restaurant['id'] as String;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(restaurant['name'] as String? ?? 'Restaurant', style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(restaurant['address'] as String? ?? '', style: const TextStyle(color: AppTheme.textGray)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (restaurant['is_sample'] == true) const StatusPill(label: 'Sample venue'),
                    StatusPill(label: restaurant['accepting_requests'] == true ? 'Accepting' : 'Paused'),
                    if (restaurant['consent_signed_at'] != null) const StatusPill(label: 'Consent recorded'),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Listed as active'),
                  value: restaurant['is_active'] == true,
                  onChanged: _acting ? null : (value) => _updateRestaurant(id, {'p_is_active': value}),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Accepting requests'),
                  value: restaurant['accepting_requests'] == true,
                  onChanged: _acting
                      ? null
                      : (value) => _updateRestaurant(id, {
                            'p_accepting_requests': value,
                            if (!value) 'p_paused_reason': 'Paused by operations',
                          }),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Queue Relay'),
                  value: restaurant['queue_relay_enabled'] == true,
                  onChanged: _acting ? null : (value) => _updateRestaurant(id, {'p_queue_relay_enabled': value}),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Pre-order Relay'),
                  value: restaurant['preorder_enabled'] == true,
                  onChanged: _acting ? null : (value) => _updateRestaurant(id, {'p_preorder_enabled': value}),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Runner allowed'),
                  value: restaurant['runner_allowed'] == true,
                  onChanged: _acting ? null : (value) => _updateRestaurant(id, {'p_runner_allowed': value}),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Confirmation required'),
                  value: restaurant['confirmation_required'] == true,
                  onChanged: _acting ? null : (value) => _updateRestaurant(id, {'p_confirmation_required': value}),
                ),
                if ((restaurant['handoff_procedure'] as String?)?.isNotEmpty == true)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      restaurant['handoff_procedure'] as String,
                      style: const TextStyle(color: AppTheme.textGray, fontSize: 12),
                    ),
                  ),
                OutlinedButton(
                  onPressed: _acting ? null : () => _editProcedure(restaurant),
                  child: const Text('Edit handoff procedure'),
                ),
                if (restaurant['consent_signed_at'] == null) ...[
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: _acting ? null : () => _recordConsent(restaurant),
                    child: const Text('Record written consent'),
                  ),
                ],
              ],
            ),
          ),
        );
      }),
    ];
  }

  List<Widget> _runners(_OpsData data) {
    return [
      const Text('Runner management', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
      const SizedBox(height: 12),
      if (data.runners.isEmpty) const SurfaceCard(child: Text('No runner profiles yet.')),
      ...data.runners.map((runner) {
        final user = runner['users'] as Map<String, dynamic>?;
        final userId = runner['user_id'] as String;
        final verified = runner['ic_verified'] == true;
        final active = runner['is_active'] == true;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(user?['email'] as String? ?? userId, style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(
                  [
                    verified ? 'IC verified' : 'IC pending',
                    active ? 'Active' : 'Inactive',
                    '${runner['jobs_completed'] ?? 0} jobs',
                  ].join(' · '),
                  style: const TextStyle(color: AppTheme.textGray, fontSize: 12),
                ),
                if ((runner['ic_number'] as String?)?.isNotEmpty == true)
                  Text('IC ${runner['ic_number']}', style: const TextStyle(color: AppTheme.textGray, fontSize: 12)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: verified
                          ? OutlinedButton(
                              onPressed: _acting ? null : () => _verifyRunner(userId, false),
                              child: const Text('Unverify'),
                            )
                          : ElevatedButton(
                              onPressed: _acting ? null : () => _verifyRunner(userId, true),
                              child: const Text('Verify IC'),
                            ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _acting ? null : () => _setRunnerActive(userId, !active),
                        child: Text(active ? 'Deactivate' : 'Activate'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      }),
    ];
  }

  List<Widget> _money(_OpsData data) {
    return [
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
                        onPressed: _acting
                            ? null
                            : () => _resolve(dispute['id'] as String, dispute['booking_id'] as String, 'resolved_diner'),
                        child: const Text('Refund diner'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: _acting
                            ? null
                            : () => _resolve(dispute['id'] as String, dispute['booking_id'] as String, 'resolved_runner'),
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
      const SizedBox(height: 20),
      const Text('Payout reconciliation', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
      const SizedBox(height: 8),
      const Text(
        'Marking a payout reconciled updates the internal ledger. It does not send a bank transfer.',
        style: TextStyle(color: AppTheme.textGray, fontSize: 12),
      ),
      const SizedBox(height: 12),
      if (data.payouts.isEmpty) const SurfaceCard(child: Text('No pending runner payouts.')),
      ...data.payouts.map((payout) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(money((payout['amount'] as num?) ?? 0), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                Text(
                  '${payout['ledger_kind'] ?? 'payable'} · ${payout['status'] ?? 'pending'}',
                  style: const TextStyle(color: AppTheme.textGray, fontSize: 12),
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: _acting ? null : () => _reconcile(payout['id'] as String),
                  child: const Text('Mark reconciled'),
                ),
              ],
            ),
          ),
        );
      }),
    ];
  }
}

class _TabChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _TabChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: AppTheme.lightGreen,
      labelStyle: TextStyle(
        color: selected ? AppTheme.darkGreen : AppTheme.textDark,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _OpsData {
  final List<Map<String, dynamic>> awaiting;
  final List<Map<String, dynamic>> live;
  final List<Map<String, dynamic>> refunds;
  final List<Map<String, dynamic>> disputes;
  final List<Map<String, dynamic>> restaurants;
  final List<Map<String, dynamic>> runners;
  final List<Map<String, dynamic>> payouts;
  const _OpsData({
    required this.awaiting,
    required this.live,
    required this.refunds,
    required this.disputes,
    required this.restaurants,
    required this.runners,
    required this.payouts,
  });
}
