import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/location_service.dart';
import '../../core/theme.dart';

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
          .select('*, bookings(preorder_items, restaurants(name, lat, lng, address), diner_id)')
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

    return Scaffold(
      backgroundColor: AppTheme.bgGray,
      appBar: AppBar(
        title: Text(name),
        backgroundColor: Colors.white,
      ),
      body: Column(
        children: [
          SizedBox(
            height: 250,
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
              padding: const EdgeInsets.all(24),
              children: [
                const Text('Current Status', style: TextStyle(color: AppTheme.textGray)),
                const SizedBox(height: 8),
                Text(
                  status.toUpperCase(),
                  style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: AppTheme.primaryGreen),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: Colors.red)),
                ],
                const SizedBox(height: 24),
                if (status == 'accepted')
                  _actionButton('I\'m at the restaurant', () => _run(_checkIn)),
                if (status == 'checked_in')
                  _actionButton('I got a table', () => _run(_markSeated)),
                if (status == 'seated')
                  _actionButton('Upload receipt and mark ordered', () => _run(_orderWithReceipt)),
                if (status == 'ordered') ...[
                  const Text('Show this QR to the diner at handoff.'),
                  const SizedBox(height: 16),
                  Center(
                    child: QrImageView(
                      data: _job!['handoff_token'] as String,
                      size: 220,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SelectableText(
                    _job!['handoff_token'] as String,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: _acting ? null : _load,
                    child: const Text('Refresh handoff status'),
                  ),
                ],
                if (status == 'completed')
                  ElevatedButton(
                    onPressed: () => context.go('/rate/${widget.jobId}'),
                    child: const Text('Rate diner'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionButton(String label, VoidCallback onPressed) {
    return ElevatedButton(
      onPressed: _acting ? null : onPressed,
      style: ElevatedButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      child: _acting
          ? const CircularProgressIndicator(color: Colors.white)
          : Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
    );
  }
}
