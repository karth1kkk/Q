import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/location_service.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

class RunnerActiveJobPage extends StatefulWidget {
  final String jobId;

  const RunnerActiveJobPage({super.key, required this.jobId});

  @override
  State<RunnerActiveJobPage> createState() => _RunnerActiveJobPageState();
}

class _RunnerActiveJobPageState extends State<RunnerActiveJobPage> {
  Map<String, dynamic>? _job;
  String? _error;
  bool _loading = true;
  bool _acting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final job = await Supabase.instance.client
          .from('jobs')
          .select('*, bookings(preorder_items, party_size, restaurants(name, lat, lng, address), diner_id)')
          .eq('id', widget.jobId)
          .single();
      if (!mounted) return;
      setState(() {
        _job = job;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Map<String, dynamic>? get _restaurant {
    final booking = _job?['bookings'] as Map<String, dynamic>?;
    return booking?['restaurants'] as Map<String, dynamic>?;
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _acting = true;
      _error = null;
    });
    try {
      await action();
      await _load();
    } on PostgrestException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _checkIn() async {
    final pos = await LocationService.getCurrent();
    await Supabase.instance.client.rpc('mark_checked_in', params: {
      'p_job_id': widget.jobId,
      'p_lat': pos.latitude,
      'p_lng': pos.longitude,
    });
  }

  Future<void> _markSeated() async {
    await Supabase.instance.client.rpc('mark_seated', params: {
      'p_job_id': widget.jobId,
    });
  }

  Future<void> _orderWithReceipt() async {
    final picker = ImagePicker();
    final photo = await picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 70,
    );
    if (photo == null) {
      final cameraPhoto = await picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 70,
      );
      if (cameraPhoto == null) return;
      await _uploadReceipt(cameraPhoto);
      return;
    }
    await _uploadReceipt(photo);
  }

  Future<void> _uploadReceipt(XFile photo) async {
    final uid = Supabase.instance.client.auth.currentUser!.id;
    final path = '$uid/${widget.jobId}.jpg';
    final bytes = await photo.readAsBytes();
    await Supabase.instance.client.storage.from('receipts').uploadBinary(
          path,
          bytes,
          fileOptions: const FileOptions(upsert: true, contentType: 'image/jpeg'),
        );

    await Supabase.instance.client.rpc('mark_food_ready', params: {
      'p_job_id': widget.jobId,
      'p_receipt_photo_url': path,
    });
  }

  int _step(String status) {
    switch (status) {
      case 'checked_in':
        return 1;
      case 'seated':
        return 2;
      case 'ordered':
        return 3;
      case 'completed':
        return 4;
      default:
        return 0;
    }
  }

  String _cta(String status) {
    switch (status) {
      case 'accepted':
        return "I'm at the restaurant";
      case 'checked_in':
        return 'I got a table';
      case 'seated':
        return 'Upload receipt and mark ordered';
      default:
        return 'Continue';
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_job == null) {
      return Scaffold(body: Center(child: Text(_error ?? 'Job not found')));
    }

    final restaurant = _restaurant;
    final status = _job!['status'] as String? ?? 'accepted';
    final lat = (restaurant?['lat'] as num?)?.toDouble() ?? 3.139;
    final lng = (restaurant?['lng'] as num?)?.toDouble() ?? 101.6869;
    final name = restaurant?['name'] as String? ?? 'Restaurant';
    final step = _step(status);
    final payout = (_job!['payout_amount'] as num?) ?? 10;

    return Scaffold(
      backgroundColor: AppTheme.bgGray,
      appBar: AppBar(
        title: const Text('Active job'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/runner/jobs'),
        ),
      ),
      body: PhoneShell(
        child: Column(
          children: [
            SizedBox(
              height: 220,
              child: GoogleMap(
                initialCameraPosition: CameraPosition(target: LatLng(lat, lng), zoom: 16),
                markers: {
                  Marker(
                    markerId: const MarkerId('restaurant'),
                    position: LatLng(lat, lng),
                    infoWindow: InfoWindow(title: name),
                  ),
                },
                myLocationEnabled: true,
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  SurfaceCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                            ),
                            Text(
                              'RM${payout.toStringAsFixed(2)}',
                              style: const TextStyle(
                                color: AppTheme.primaryGreen,
                                fontWeight: FontWeight.w800,
                                fontSize: 18,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          restaurant?['address'] as String? ?? '',
                          style: const TextStyle(color: AppTheme.textGray),
                        ),
                        const SizedBox(height: 12),
                        StatusPill(label: prettyStatus(status)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  SurfaceCard(
                    child: Column(
                      children: [
                        _JobStep(title: 'Head to restaurant', done: step > 0, current: step == 0),
                        _JobStep(title: 'Check in nearby', done: step > 1, current: step == 1),
                        _JobStep(title: 'Secure the table', done: step > 2, current: step == 2),
                        _JobStep(title: 'Order and show QR', done: step > 3, current: step == 3, last: true),
                      ],
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: const TextStyle(color: Colors.red)),
                  ],
                  if (status == 'ordered') ...[
                    const SizedBox(height: 12),
                    SurfaceCard(
                      child: Column(
                        children: [
                          const Text('Show this QR to the diner at handoff.'),
                          const SizedBox(height: 16),
                          QrImageView(
                            data: _job!['handoff_token'] as String,
                            size: 200,
                          ),
                          const SizedBox(height: 12),
                          SelectableText(
                            _job!['handoff_token'] as String,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: PhoneShell(
        expand: false,
        child: Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: status == 'ordered'
              ? OutlinedButton(
                  onPressed: _acting ? null : _load,
                  child: const Text('Refresh handoff status'),
                )
              : status == 'completed'
                  ? ElevatedButton(
                      onPressed: () => context.go('/rate/${widget.jobId}'),
                      child: const Text('Rate diner'),
                    )
                  : ElevatedButton(
                      onPressed: _acting
                          ? null
                          : () {
                              if (status == 'accepted') _run(_checkIn);
                              if (status == 'checked_in') _run(_markSeated);
                              if (status == 'seated') _run(_orderWithReceipt);
                            },
                      child: Text(_acting ? 'Updating…' : _cta(status)),
                    ),
        ),
      ),
    );
  }
}

class _JobStep extends StatelessWidget {
  final String title;
  final bool done;
  final bool current;
  final bool last;

  const _JobStep({
    required this.title,
    required this.done,
    required this.current,
    this.last = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          children: [
            Icon(
              done ? Icons.check_circle : Icons.radio_button_unchecked,
              color: done || current ? AppTheme.primaryGreen : AppTheme.line,
              size: 20,
            ),
            if (!last) Container(width: 2, height: 22, color: done ? AppTheme.primaryGreen : AppTheme.line),
          ],
        ),
        const SizedBox(width: 10),
        Padding(
          padding: EdgeInsets.only(bottom: last ? 0 : 14),
          child: Text(
            title,
            style: TextStyle(
              fontWeight: current || done ? FontWeight.w800 : FontWeight.w500,
              color: current ? AppTheme.primaryGreen : AppTheme.textDark,
            ),
          ),
        ),
      ],
    );
  }
}
