import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/test_location.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

class RestaurantPage extends StatefulWidget {
  final String restaurantId;
  const RestaurantPage({super.key, required this.restaurantId});

  @override
  State<RestaurantPage> createState() => _RestaurantPageState();
}

class _RestaurantPageState extends State<RestaurantPage> {
  Map<String, dynamic>? _restaurant;
  List<Map<String, dynamic>> _menu = [];
  final Map<String, int> _qty = {};
  int _partySize = 2;
  String _serviceType = 'queue_relay';
  bool _loading = true;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool get _queueEnabled => _restaurant?['queue_relay_enabled'] == true;
  bool get _preorderEnabled => _restaurant?['preorder_enabled'] == true;
  bool get _accepting => _restaurant?['accepting_requests'] == true;
  int get _maxParty => (_restaurant?['max_party_size'] as num?)?.toInt() ?? 8;

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final restaurant = await Supabase.instance.client
          .from('restaurants')
          .select()
          .eq('id', widget.restaurantId)
          .single();
      final menu = await Supabase.instance.client
          .from('menu_items')
          .select()
          .eq('restaurant_id', widget.restaurantId)
          .eq('is_available', true)
          .order('name');
      final queueEnabled = restaurant['queue_relay_enabled'] == true;
      setState(() {
        _restaurant = restaurant;
        _menu = List<Map<String, dynamic>>.from(menu);
        _serviceType = queueEnabled ? 'queue_relay' : 'preorder_relay';
        _partySize = _partySize.clamp(1, (restaurant['max_party_size'] as num?)?.toInt() ?? 8);
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _error = userFacingError(e);
        _loading = false;
      });
    }
  }

  num get _foodTotal {
    num total = 0;
    for (final item in _menu) {
      final qty = _qty[item['id']] ?? 0;
      total += (item['price'] as num) * qty;
    }
    return total;
  }

  int get _itemCount => _qty.values.fold(0, (sum, qty) => sum + qty);

  Future<void> _book() async {
    final selected = _qty.entries
        .where((e) => e.value > 0)
        .map((e) => {'menu_item_id': e.key, 'qty': e.value})
        .toList();
    if (_serviceType == 'preorder_relay' && selected.isEmpty) {
      setState(() => _error = 'Add at least one item to pre-order.');
      return;
    }
    if (!_accepting) {
      setState(() => _error = 'This restaurant is not accepting requests right now.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final now = DateTime.now().toUtc();
      final result = await Supabase.instance.client.rpc('create_booking', params: {
        'p_restaurant_id': widget.restaurantId,
        'p_party_size': _partySize,
        'p_preorder_items': selected,
        'p_slot_start': now.toIso8601String(),
        'p_slot_end': now.add(const Duration(hours: 1)).toIso8601String(),
        'p_service_type': _serviceType,
      });
      if (!mounted) return;
      context.go('/diner/booking/${result['booking_id']}');
    } catch (e) {
      setState(() => _error = userFacingError(e));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_restaurant == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: ErrorPanel(
            message: _error ?? 'Restaurant not found',
            onRetry: _load,
          ),
        ),
      );
    }

    final restaurant = _restaurant!;
    final queue = restaurant['avg_queue_minutes'] ?? 0;
    final total = _foodTotal + kServiceFee;
    final procedure = restaurant['handoff_procedure'] as String? ??
        'Arrive when notified and follow the restaurant handoff procedure.';
    final sample = restaurant['is_sample'] == true;

    return Scaffold(
      backgroundColor: AppTheme.bgGray,
      body: PhoneShell(
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              pinned: true,
              expandedHeight: 220,
              backgroundColor: Colors.white,
              flexibleSpace: FlexibleSpaceBar(
                background: Image.network(
                  'https://images.unsplash.com/photo-1555396273-367ea4eb4db5?auto=format&fit=crop&q=80&w=1000',
                  fit: BoxFit.cover,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      restaurant['name'] as String? ?? 'Restaurant',
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      restaurant['address'] as String? ?? '',
                      style: const TextStyle(color: AppTheme.textGray),
                    ),
                    if (TestLocation.enabled) ...[
                      const SizedBox(height: 12),
                      TestLocationBanner(
                        message: 'Test mode: you and the runner are at ${restaurant['name'] ?? 'this restaurant'}.',
                      ),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (sample) const StatusPill(label: 'Sample venue'),
                        if (restaurant['confirmation_required'] == true)
                          const StatusPill(
                            label: 'Needs restaurant confirmation',
                            color: AppTheme.textDark,
                            background: AppTheme.bgGray,
                          ),
                        if (_queueEnabled) StatusPill(label: 'Queue Relay · ~$queue min'),
                        if (_preorderEnabled)
                          const StatusPill(
                            label: 'Pre-order Relay',
                            color: AppTheme.textDark,
                            background: AppTheme.bgGray,
                          ),
                        if (!_accepting)
                          const StatusPill(
                            label: 'Paused',
                            color: AppTheme.textDark,
                            background: AppTheme.bgGray,
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text('Handoff procedure', style: TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(procedure, style: const TextStyle(color: AppTheme.textGray, height: 1.4)),
                    if (restaurant['confirmation_required'] == true) ...[
                      const SizedBox(height: 8),
                      Text(
                        TestLocation.skipRestaurantConfirmation
                            ? 'Local testing will skip restaurant confirmation after payment.'
                            : 'Operations will confirm this request with the restaurant before a runner is sent.',
                        style: const TextStyle(color: AppTheme.textGray, height: 1.4),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (_queueEnabled || _preorderEnabled)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Column(
                    children: [
                      if (_queueEnabled)
                        _ServiceChoice(
                          label: 'Queue Relay',
                          subtitle: 'Restaurant-approved queue assistance. Food is optional.',
                          selected: _serviceType == 'queue_relay',
                          onTap: () => setState(() => _serviceType = 'queue_relay'),
                        ),
                      if (_queueEnabled && _preorderEnabled) const SizedBox(height: 12),
                      if (_preorderEnabled)
                        _ServiceChoice(
                          label: 'Pre-order Relay',
                          subtitle: 'Choose menu items first. A runner coordinates only if this venue needs it.',
                          selected: _serviceType == 'preorder_relay',
                          onTap: () => setState(() => _serviceType = 'preorder_relay'),
                        ),
                    ],
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: SurfaceCard(
                  child: Row(
                    children: [
                      const Icon(Icons.groups_2_outlined, color: AppTheme.primaryGreen),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text('Party size', style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                      _QtyButton(
                        icon: Icons.remove,
                        onTap: _partySize > 1 ? () => setState(() => _partySize--) : null,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          '$_partySize',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                        ),
                      ),
                      _QtyButton(
                        icon: Icons.add,
                        onTap: _partySize < _maxParty ? () => setState(() => _partySize++) : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: SurfaceCard(
                  child: Column(
                    children: [
                      _FeeLine(label: 'Convenience fee', value: kConvenienceFee),
                      _FeeLine(label: 'Booking fee', value: kBookingFee),
                      _FeeLine(label: 'Food total', value: _foodTotal),
                      const Divider(height: 20),
                      Row(
                        children: [
                          const Expanded(child: Text('Quoted total', style: TextStyle(fontWeight: FontWeight.w800))),
                          Text(money(total), style: const TextStyle(fontWeight: FontWeight.w800)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'You pay this quoted amount before matching starts. Food is included only if you add items.',
                        style: TextStyle(color: AppTheme.textGray, fontSize: 12, height: 1.4),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_preorderEnabled) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                  child: Text(
                    _serviceType == 'queue_relay' ? 'Optional pre-order' : 'Pre-order items',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
              SliverList.builder(
                itemCount: _menu.length,
                itemBuilder: (context, index) {
                  final item = _menu[index];
                  final id = item['id'] as String;
                  final qty = _qty[id] ?? 0;
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: SurfaceCard(
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(item['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                                const SizedBox(height: 4),
                                Text(
                                  money(item['price'] as num),
                                  style: const TextStyle(color: AppTheme.textGray),
                                ),
                              ],
                            ),
                          ),
                          _QtyButton(
                            icon: Icons.remove,
                            onTap: qty > 0 ? () => setState(() => _qty[id] = qty - 1) : null,
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Text('$qty', style: const TextStyle(fontWeight: FontWeight.w800)),
                          ),
                          _QtyButton(icon: Icons.add, onTap: () => setState(() => _qty[id] = qty + 1)),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 120)),
          ],
        ),
      ),
      bottomNavigationBar: PhoneShell(
        expand: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          decoration: const BoxDecoration(
            color: Colors.white,
            boxShadow: [BoxShadow(color: Color(0x14000000), blurRadius: 12, offset: Offset(0, -2))],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(_error!, style: const TextStyle(color: Colors.red)),
                ),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _serviceType == 'preorder_relay' && _itemCount == 0
                              ? 'Add items to continue'
                              : 'Service fee ${money(kServiceFee)} + food',
                          style: const TextStyle(color: AppTheme.textGray, fontSize: 12),
                        ),
                        Text(
                          money(total),
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 160,
                    child: ElevatedButton(
                      onPressed: _submitting || !_accepting ? null : _book,
                      child: Text(_submitting ? 'Booking…' : 'Continue'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServiceChoice extends StatelessWidget {
  final String label;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  const _ServiceChoice({
    required this.label,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      onTap: onTap,
      child: Row(
        children: [
          Icon(
            selected ? Icons.radio_button_checked : Icons.radio_button_off,
            color: selected ? AppTheme.primaryGreen : AppTheme.textGray,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: selected ? AppTheme.primaryGreen : AppTheme.textDark,
                  ),
                ),
                const SizedBox(height: 4),
                Text(subtitle, style: const TextStyle(color: AppTheme.textGray, fontSize: 12, height: 1.3)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FeeLine extends StatelessWidget {
  final String label;
  final num value;
  const _FeeLine({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(color: AppTheme.textGray))),
          Text(money(value)),
        ],
      ),
    );
  }
}

class _QtyButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  const _QtyButton({required this.icon, this.onTap});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      tooltip: icon == Icons.add ? 'Increase quantity' : 'Decrease quantity',
      style: IconButton.styleFrom(
        backgroundColor: onTap == null ? AppTheme.bgGray : AppTheme.lightGreen,
        foregroundColor: onTap == null ? AppTheme.textGray : AppTheme.primaryGreen,
        minimumSize: const Size(32, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon, size: 18),
    );
  }
}
