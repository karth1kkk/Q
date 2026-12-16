import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/profile.dart';
import '../../core/session.dart';
import '../../core/test_location.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

class DinerBrowsePage extends StatefulWidget {
  const DinerBrowsePage({super.key});

  @override
  State<DinerBrowsePage> createState() => _DinerBrowsePageState();
}

class _DinerBrowsePageState extends State<DinerBrowsePage> {
  Future<List<Map<String, dynamic>>>? _future;
  String _query = '';
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    _loadRestaurants();
  }

  void _loadRestaurants() {
    setState(() {
      _future = Supabase.instance.client
          .from('restaurants')
          .select()
          .eq('is_active', true)
          .eq('accepting_requests', true)
          .order('name');
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgGray,
      body: PhoneShell(
        child: RefreshIndicator(
          onRefresh: () async => _loadRestaurants(),
          color: AppTheme.primaryGreen,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(20, 56, 20, 20),
                  decoration: const BoxDecoration(
                    color: AppTheme.primaryGreen,
                    borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.location_on, color: Colors.white, size: 18),
                          SizedBox(width: 6),
                          Text(
                            'Klang Valley',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      ListenableBuilder(
                        listenable: sessionController,
                        builder: (context, _) {
                          return Text(
                            'Hi, ${ProfileCache.displayName}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Restaurant-approved queue help and pre-order coordination.',
                        style: TextStyle(color: Colors.white),
                      ),
                      if (TestLocation.enabled) ...[
                        const SizedBox(height: 12),
                        const TestLocationBanner(
                          message: 'Test mode: you are at the same location as the runner.',
                        ),
                      ],
                      const SizedBox(height: 16),
                      TextField(
                        onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
                        decoration: InputDecoration(
                          hintText: 'Search restaurants',
                          prefixIcon: const Icon(Icons.search),
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Row(
                    children: [
                      _ServiceTile(
                        icon: Icons.groups_outlined,
                        label: 'All',
                        selected: _filter == 'all',
                        onTap: () => setState(() => _filter = 'all'),
                      ),
                      const SizedBox(width: 8),
                      _ServiceTile(
                        icon: Icons.hourglass_bottom,
                        label: 'Queue',
                        selected: _filter == 'queue_relay',
                        onTap: () => setState(() => _filter = 'queue_relay'),
                      ),
                      const SizedBox(width: 8),
                      _ServiceTile(
                        icon: Icons.restaurant_menu,
                        label: 'Pre-order',
                        selected: _filter == 'preorder_relay',
                        onTap: () => setState(() => _filter = 'preorder_relay'),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: FutureBuilder<List<Map<String, dynamic>>>(
                  future: _future,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    if (snapshot.hasError) {
                      return ErrorPanel(
                        message: userFacingError(snapshot.error!),
                        onRetry: _loadRestaurants,
                      );
                    }

                    final rows = (snapshot.data ?? []).where((r) {
                      final listed = r['queue_relay_enabled'] == true || r['preorder_enabled'] == true;
                      final consented = r['consent_signed_at'] != null || r['is_sample'] == true;
                      final name = (r['name'] as String? ?? '').toLowerCase();
                      final address = (r['address'] as String? ?? '').toLowerCase();
                      final matchesQuery = _query.isEmpty || name.contains(_query) || address.contains(_query);
                      final matchesFilter = _filter == 'all' ||
                          (_filter == 'queue_relay' && r['queue_relay_enabled'] == true) ||
                          (_filter == 'preorder_relay' && r['preorder_enabled'] == true);
                      return listed && consented && matchesQuery && matchesFilter;
                    }).toList();

                    if (rows.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(child: Text('No restaurants match that search.')),
                      );
                    }

                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Participating restaurants',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Service fee from ${money(kServiceFee)}. Sample venues are labelled and are not live partners.',
                            style: const TextStyle(color: AppTheme.textGray, fontSize: 12),
                          ),
                          const SizedBox(height: 12),
                          ...rows.map((r) {
                            final queueMinutes = (r['avg_queue_minutes'] as num?)?.toInt() ?? 0;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: _RestaurantCard(
                                id: r['id'] as String,
                                name: r['name'] as String? ?? 'Unknown',
                                address: r['address'] as String? ?? 'Address not listed',
                                queueMinutes: queueMinutes,
                                queueRelay: r['queue_relay_enabled'] == true,
                                preorderRelay: r['preorder_enabled'] == true,
                                sample: r['is_sample'] == true,
                                confirmationRequired: r['confirmation_required'] == true,
                              ),
                            );
                          }),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServiceTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ServiceTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: SurfaceCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        child: Column(
          children: [
            Icon(icon, color: selected ? AppTheme.primaryGreen : AppTheme.textGray),
            const SizedBox(height: 6),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 12,
                color: selected ? AppTheme.primaryGreen : AppTheme.textDark,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RestaurantCard extends StatelessWidget {
  final String id;
  final String name;
  final String address;
  final int queueMinutes;
  final bool queueRelay;
  final bool preorderRelay;
  final bool sample;
  final bool confirmationRequired;

  const _RestaurantCard({
    required this.id,
    required this.name,
    required this.address,
    required this.queueMinutes,
    required this.queueRelay,
    required this.preorderRelay,
    required this.sample,
    required this.confirmationRequired,
  });

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: EdgeInsets.zero,
      onTap: () => context.push('/diner/restaurant/$id'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            child: Image.network(
              'https://images.unsplash.com/photo-1555396273-367ea4eb4db5?auto=format&fit=crop&q=80&w=800',
              height: 140,
              width: double.infinity,
              fit: BoxFit.cover,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                    ),
                    if (queueRelay) StatusPill(label: '~$queueMinutes min queue'),
                  ],
                ),
                const SizedBox(height: 6),
                Text(address, style: const TextStyle(color: AppTheme.textGray, fontSize: 13)),
                const SizedBox(height: 10),
                Text(
                  [
                    if (sample) 'Sample venue',
                    if (queueRelay) 'Queue Relay',
                    if (preorderRelay) 'Pre-order Relay',
                    if (confirmationRequired) 'Needs confirmation',
                    'From ${money(kServiceFee)}',
                  ].join(' · '),
                  style: const TextStyle(color: AppTheme.textGray, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
