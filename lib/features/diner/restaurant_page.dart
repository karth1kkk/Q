import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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
  bool _loading = true;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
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
      setState(() {
        _restaurant = restaurant;
        _menu = List<Map<String, dynamic>>.from(menu);
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _error = '$e';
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
    if (selected.isEmpty) {
      setState(() => _error = 'Add at least one item to pre-order.');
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
      });
      if (!mounted) return;
      context.go('/diner/booking/${result['booking_id']}');
    } on PostgrestException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = '$e');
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
      return Scaffold(body: Center(child: Text(_error ?? 'Restaurant not found')));
    }

    final restaurant = _restaurant!;
    final queue = restaurant['avg_queue_minutes'] ?? 0;
    final total = _foodTotal + 14;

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
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        StatusPill(label: 'Skip $queue min queue'),
                        const SizedBox(width: 8),
                        const StatusPill(
                          label: 'Pre-order',
                          color: AppTheme.textDark,
                          background: AppTheme.bgGray,
                        ),
                      ],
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
                      _QtyButton(icon: Icons.add, onTap: () => setState(() => _partySize++)),
                    ],
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: Text(
                  'Pre-order for the table',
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
                                'RM${(item['price'] as num).toStringAsFixed(2)}',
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
                          _itemCount == 0 ? 'Add items to continue' : '$_itemCount item${_itemCount == 1 ? '' : 's'}',
                          style: const TextStyle(color: AppTheme.textGray, fontSize: 12),
                        ),
                        Text(
                          'RM${total.toStringAsFixed(2)}',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 160,
                    child: ElevatedButton(
                      onPressed: _submitting ? null : _book,
                      child: Text(_submitting ? 'Booking…' : 'Book runner'),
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
