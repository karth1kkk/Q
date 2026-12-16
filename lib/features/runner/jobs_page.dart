import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/live_updates.dart';
import '../../core/location_service.dart';
import '../../core/test_location.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

class RunnerJobsPage extends StatefulWidget {
  const RunnerJobsPage({super.key});

  @override
  State<RunnerJobsPage> createState() => _RunnerJobsPageState();
}

class _RunnerJobsPageState extends State<RunnerJobsPage> {
  _RunnerJobsData? _jobs;
  Object? _jobsError;
  bool _accepting = false;
  Position? _position;
  late final LiveUpdates _live;

  @override
  void initState() {
    super.initState();
    LocationService.start();
    _live = LiveUpdates(onChange: _loadJobs);
    _loadJobs();
    _live.start();
  }

  @override
  void dispose() {
    _live.stop();
    LocationService.stop();
    super.dispose();
  }

  Future<void> _loadJobs() async {
    try {
      final data = await _fetchJobs();
      if (!mounted) return;
      setState(() {
        _jobs = data;
        _jobsError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _jobsError = e);
    }
  }

  Future<_RunnerJobsData> _fetchJobs() async {
    final client = Supabase.instance.client;
    final uid = client.auth.currentUser!.id;
    final available = await client
        .from('jobs_client')
        .select(
          'id, booking_id, status, payout_amount, quoted_payout, service_type, bookings(restaurant_id, party_size, service_type, restaurants(name, lat, lng, address, match_radius_m, avg_queue_minutes, handoff_procedure))',
        )
        .eq('status', 'available')
        .order('id');
    final active = await client
        .from('jobs_client')
        .select(
          'id, booking_id, status, payout_amount, quoted_payout, service_type, accepted_at, bookings(restaurant_id, party_size, service_type, restaurants(name, lat, lng, address, match_radius_m, avg_queue_minutes, handoff_procedure))',
        )
        .eq('runner_id', uid)
        .neq('status', 'completed')
        .neq('status', 'cancelled')
        .neq('status', 'cannot_fulfil')
        .neq('status', 'disputed')
        .neq('status', 'expired')
        .order('accepted_at', ascending: false);

    _position = await LocationService.lastKnown();
    final availableJobs = List<Map<String, dynamic>>.from(available);
    if (_position != null && !TestLocation.enabled) {
      availableJobs.removeWhere((job) {
        final restaurant = (job['bookings'] as Map<String, dynamic>?)?['restaurants'] as Map<String, dynamic>?;
        final lat = (restaurant?['lat'] as num?)?.toDouble();
        final lng = (restaurant?['lng'] as num?)?.toDouble();
        if (lat == null || lng == null) return false;
        final radius = (restaurant?['match_radius_m'] as num?)?.toDouble() ?? 12000;
        final distance = Geolocator.distanceBetween(_position!.latitude, _position!.longitude, lat, lng);
        return distance > radius;
      });
    }

    return _RunnerJobsData(
      available: availableJobs,
      active: List<Map<String, dynamic>>.from(active),
    );
  }

  String? _distanceLabel(Map<String, dynamic> job) {
    if (_position == null) return null;
    final restaurant = (job['bookings'] as Map<String, dynamic>?)?['restaurants'] as Map<String, dynamic>?;
    final lat = (restaurant?['lat'] as num?)?.toDouble();
    final lng = (restaurant?['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return null;
    final meters = Geolocator.distanceBetween(_position!.latitude, _position!.longitude, lat, lng);
    final km = meters / 1000;
    final minutes = (km / 18 * 60).ceil().clamp(1, 90);
    if (meters < 1000) {
      return '${meters.round()} m · ~$minutes min travel';
    }
    return '${km.toStringAsFixed(1)} km · ~$minutes min travel';
  }

  Future<void> _acceptJob(Map<String, dynamic> job) async {
    final booking = job['bookings'] as Map<String, dynamic>?;
    final restaurant = booking?['restaurants'] as Map<String, dynamic>?;
    final name = restaurant?['name'] as String? ?? 'restaurant';

    setState(() => _accepting = true);
    try {
      final pos = await LocationService.getCurrent(
        nearLat: (restaurant?['lat'] as num?)?.toDouble(),
        nearLng: (restaurant?['lng'] as num?)?.toDouble(),
      );
      final result = await Supabase.instance.client.rpc('accept_job', params: {
        'p_job_id': job['id'],
        'p_lat': pos.latitude,
        'p_lng': pos.longitude,
      });

      if (!mounted) return;
      final distance = result['distance_m'];
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Accepted $name ($distance m away)')),
      );
      context.go('/runner/active/${job['id']}');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(e)), backgroundColor: Colors.red.shade700),
      );
    } finally {
      if (mounted) setState(() => _accepting = false);
    }
  }

  String _restaurantName(Map<String, dynamic> job) {
    final booking = job['bookings'] as Map<String, dynamic>?;
    final restaurant = booking?['restaurants'] as Map<String, dynamic>?;
    return restaurant?['name'] as String? ?? 'Unknown';
  }

  String _restaurantAddress(Map<String, dynamic> job) {
    final booking = job['bookings'] as Map<String, dynamic>?;
    final restaurant = booking?['restaurants'] as Map<String, dynamic>?;
    return restaurant?['address'] as String? ?? '';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgGray,
      body: PhoneShell(
        child: RefreshIndicator(
          onRefresh: _loadJobs,
          color: AppTheme.primaryGreen,
          child: Builder(
            builder: (context) {
              final waiting = _jobs == null && _jobsError == null;
              return CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(20, 56, 20, 24),
                      decoration: const BoxDecoration(
                        color: AppTheme.primaryGreen,
                        borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  "You're online",
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 26,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              IconButton(
                                onPressed: _loadJobs,
                                icon: const Icon(Icons.refresh, color: Colors.white),
                              ),
                            ],
                          ),
                          const Text(
                            'Accept nearby restaurant-approved jobs and earn the quoted payout.',
                            style: TextStyle(color: Colors.white),
                          ),
                          if (TestLocation.enabled) ...[
                            const SizedBox(height: 12),
                            const TestLocationBanner(
                              message: 'Test mode: you are at the same location as the diner and restaurant.',
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (waiting)
                    const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
                  else if (_jobsError != null && _jobs == null)
                    SliverFillRemaining(
                      child: Center(
                        child: ErrorPanel(
                          message: userFacingError(_jobsError!),
                          onRetry: _loadJobs,
                        ),
                      ),
                    )
                  else
                    SliverToBoxAdapter(
                      child: _JobsBody(
                        data: _jobs ?? const _RunnerJobsData(available: [], active: []),
                        accepting: _accepting,
                        restaurantName: _restaurantName,
                        restaurantAddress: _restaurantAddress,
                        distanceLabel: _distanceLabel,
                        onAccept: _acceptJob,
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _JobsBody extends StatelessWidget {
  final _RunnerJobsData data;
  final bool accepting;
  final String Function(Map<String, dynamic>) restaurantName;
  final String Function(Map<String, dynamic>) restaurantAddress;
  final String? Function(Map<String, dynamic>) distanceLabel;
  final Future<void> Function(Map<String, dynamic>) onAccept;

  const _JobsBody({
    required this.data,
    required this.accepting,
    required this.restaurantName,
    required this.restaurantAddress,
    required this.distanceLabel,
    required this.onAccept,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (data.active.isNotEmpty) ...[
            const Text('Active job', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            ...data.active.map((job) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SurfaceCard(
                  onTap: () => context.go('/runner/active/${job['id']}'),
                  child: Row(
                    children: [
                      const CircleAvatar(
                        backgroundColor: AppTheme.lightGreen,
                        child: Icon(Icons.navigation, color: AppTheme.primaryGreen),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(restaurantName(job), style: const TextStyle(fontWeight: FontWeight.w800)),
                            Text(
                              prettyStatus(job['status'] as String? ?? ''),
                              style: const TextStyle(color: AppTheme.textGray, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      const StatusPill(label: 'Continue'),
                    ],
                  ),
                ),
              );
            }),
            const SizedBox(height: 12),
          ],
          const Text('Available jobs', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          if (data.available.isEmpty)
            const SurfaceCard(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: Text('No jobs nearby right now. Pull to refresh.')),
              ),
            )
          else
            ...data.available.map((job) {
              final payout = (job['quoted_payout'] as num?) ?? (job['payout_amount'] as num?) ?? 10;
              final booking = job['bookings'] as Map<String, dynamic>?;
              final party = booking?['party_size'] ?? 2;
              final service = (job['service_type'] ?? booking?['service_type'] ?? 'queue_relay') as String;
              final restaurant = booking?['restaurants'] as Map<String, dynamic>?;
              final queue = (restaurant?['avg_queue_minutes'] as num?)?.toInt();
              final procedure = restaurant?['handoff_procedure'] as String?;
              final distance = distanceLabel(job);
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              restaurantName(job),
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                            ),
                          ),
                          Text(
                            money(payout),
                            style: const TextStyle(
                              color: AppTheme.primaryGreen,
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text('Quoted payout', style: TextStyle(color: AppTheme.textGray, fontSize: 12)),
                      const SizedBox(height: 6),
                      Text(restaurantAddress(job), style: const TextStyle(color: AppTheme.textGray)),
                      const SizedBox(height: 8),
                      Text(
                        [
                          serviceLabel(service),
                          'Party of $party',
                          if (queue != null) '~$queue min typical wait',
                          ?distance,
                        ].join(' · '),
                        style: const TextStyle(fontSize: 13),
                      ),
                      if (procedure != null && procedure.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(procedure, style: const TextStyle(color: AppTheme.textGray, fontSize: 12, height: 1.35)),
                      ],
                      const SizedBox(height: 12),
                      ElevatedButton(
                        onPressed: accepting || data.active.isNotEmpty ? null : () => onAccept(job),
                        child: Text(
                          data.active.isNotEmpty
                              ? 'Finish current job first'
                              : (accepting ? 'Accepting…' : 'Accept job'),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _RunnerJobsData {
  final List<Map<String, dynamic>> available;
  final List<Map<String, dynamic>> active;
  const _RunnerJobsData({
    required this.available,
    required this.active,
  });
}
