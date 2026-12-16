import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme.dart';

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

  Future<void> _book() async {
    final selected = _qty.entries
        .where((e) => e.value > 0)
        .map((e) => {'menu_item_id': e.key, 'qty': e.value})
        .toList();
    if (selected.isEmpty) {
      setState(() => _error = 'Select at least one menu item to pre-order.');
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
    return Scaffold(
      backgroundColor: AppTheme.bgGray,
      appBar: AppBar(title: Text(restaurant['name'] as String? ?? 'Restaurant')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(restaurant['address'] as String? ?? '', style: const TextStyle(color: AppTheme.textGray)),
          const SizedBox(height: 8),
          Text('Typical queue: ${restaurant['avg_queue_minutes'] ?? 0} min'),
          const SizedBox(height: 24),
          const Text('Party size', style: TextStyle(fontWeight: FontWeight.bold)),
          Row(
            children: [
              IconButton(
                onPressed: _partySize > 1 ? () => setState(() => _partySize--) : null,
                icon: const Icon(Icons.remove_circle_outline),
              ),
              Text('$_partySize', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              IconButton(
                onPressed: () => setState(() => _partySize++),
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text('Pre-order', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          const SizedBox(height: 8),
          ..._menu.map((item) {
            final id = item['id'] as String;
            final qty = _qty[id] ?? 0;
            return Card(
              child: ListTile(
                title: Text(item['name'] as String),
                subtitle: Text('RM${(item['price'] as num).toStringAsFixed(2)}'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      onPressed: qty > 0 ? () => setState(() => _qty[id] = qty - 1) : null,
                      icon: const Icon(Icons.remove),
                    ),
                    Text('$qty'),
                    IconButton(
                      onPressed: () => setState(() => _qty[id] = qty + 1),
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
              ),
            );
          }),
          const SizedBox(height: 16),
          Text('Food deposit: RM${_foodTotal.toStringAsFixed(2)}'),
          const Text('Convenience fee: RM12.00'),
          const Text('Booking fee: RM2.00'),
          Text(
            'Total due now: RM${(_foodTotal + 14).toStringAsFixed(2)}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: Colors.red)),
          ],
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: _submitting ? null : _book,
            child: _submitting
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('Create booking'),
          ),
        ],
      ),
    );
  }
}
