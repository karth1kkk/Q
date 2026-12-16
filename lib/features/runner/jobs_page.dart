import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/location_service.dart';
import '../../core/role_cache.dart';

class RunnerJobsPage extends StatefulWidget {
  const RunnerJobsPage({super.key});

  @override
  State<RunnerJobsPage> createState() => _RunnerJobsPageState();
}

class _RunnerJobsPageState extends State<RunnerJobsPage> {
  Future<_RunnerJobsData>? _jobsFuture;
  bool _accepting = false;

  @override
  void initState() {
    super.initState();
    LocationService.start();
    _loadJobs();
  }

  @override
  void dispose() {
    LocationService.stop();
    super.dispose();
  }

  void _loadJobs() {
    setState(() {
      _jobsFuture = _fetchJobs();
    });
  }

  Future<_RunnerJobsData> _fetchJobs() async {
    final client = Supabase.instance.client;
    final uid = client.auth.currentUser!.id;
    final available = await client
        .from('jobs')
        .select('*, bookings(restaurant_id, restaurants(name, lat, lng, address))')
        .eq('status', 'available')
        .order('id');
    final active = await client
        .from('jobs')
        .select('*, bookings(restaurant_id, restaurants(name, lat, lng, address))')
        .eq('runner_id', uid)
        .neq('status', 'completed')
        .neq('status', 'cancelled')
        .order('accepted_at', ascending: false);
    return _RunnerJobsData(
      available: List<Map<String, dynamic>>.from(available),
      active: List<Map<String, dynamic>>.from(active),
    );
  }

  Future<void> _acceptJob(Map<String, dynamic> job) async {
    final booking = job['bookings'] as Map<String, dynamic>?;
    final restaurant = booking?['restaurants'] as Map<String, dynamic>?;
    final name = restaurant?['name'] as String? ?? 'restaurant';

    setState(() => _accepting = true);
    try {
      final pos = await LocationService.getCurrent();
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
    } on PostgrestException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: Colors.red.shade700),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _accepting = false);
    }
  }

  Future<void> _signOut() async {
    LocationService.stop();
    RoleCache.clear();
    await Supabase.instance.client.auth.signOut();
  }

  String _restaurantName(Map<String, dynamic> job) {
    final booking = job['bookings'] as Map<String, dynamic>?;
    final restaurant = booking?['restaurants'] as Map<String, dynamic>?;
    return restaurant?['name'] as String? ?? 'Unknown';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Jobs'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _loadJobs),
          IconButton(icon: const Icon(Icons.logout), onPressed: _signOut),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async => _loadJobs(),
        child: FutureBuilder<_RunnerJobsData>(
          future: _jobsFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(child: Text('Error: ${snapshot.error}'));
            }

            final data = snapshot.data ?? const _RunnerJobsData(available: [], active: []);
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (data.active.isNotEmpty) ...[
                  const Text('Active job', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  const SizedBox(height: 8),
                  ...data.active.map((job) {
                    return Card(
                      child: ListTile(
                        title: Text(_restaurantName(job)),
                        subtitle: Text('Status: ${job['status']}'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.go('/runner/active/${job['id']}'),
                      ),
                    );
                  }),
                  const SizedBox(height: 24),
                ],
                const Text('Available jobs', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                const SizedBox(height: 8),
                if (data.available.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: Text('No available jobs right now.')),
                  )
                else
                  ...data.available.map((job) {
                    final payout = (job['payout_amount'] as num?) ?? 10;
                    return Card(
                      child: ListTile(
                        leading: const CircleAvatar(child: Icon(Icons.work_outline)),
                        title: Text(_restaurantName(job)),
                        subtitle: Text('Payout: RM${payout.toStringAsFixed(2)}'),
                        trailing: FilledButton(
                          onPressed: _accepting ? null : () => _acceptJob(job),
                          child: const Text('Accept'),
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

class _RunnerJobsData {
  final List<Map<String, dynamic>> available;
  final List<Map<String, dynamic>> active;
  const _RunnerJobsData({required this.available, required this.active});
}
