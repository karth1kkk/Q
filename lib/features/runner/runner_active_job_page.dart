import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/live_updates.dart';
import '../../core/location_service.dart';
import '../../core/test_location.dart';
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
  String? _handoffToken;
  String? _error;
  bool _loading = true;
  bool _acting = false;
  late final LiveUpdates _live;

  @override
  void initState() {
    super.initState();
    _live = LiveUpdates(onChange: () => _load(silent: true));
    _load();
  }

  @override
  void dispose() {
    _live.stop();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (mounted && !silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final job = await Supabase.instance.client
          .from('jobs_client')
          .select(
            'id, booking_id, runner_id, status, payout_amount, quoted_payout, service_type, receipt_photo_url, bookings(preorder_items, party_size, service_type, restaurants(name, lat, lng, address, handoff_procedure, seating_hold_allowed, runner_can_order), diner_id)',
          )
          .eq('id', widget.jobId)
          .single();
      String? token;
      final status = job['status'] as String?;
      if (status == 'ordered' || status == 'ready_for_handoff') {
        final handoff = await Supabase.instance.client.rpc(
          'get_runner_handoff_token',
          params: {'p_job_id': widget.jobId},
        );
        token = handoff['handoff_token'] as String?;
      }
      if (!mounted) return;
      setState(() {
        _job = job;
        _handoffToken = token;
        _loading = false;
        _error = null;
      });
      final bookingId = job['booking_id'] as String?;
      if (bookingId != null) {
        _live.start(bookingId: bookingId);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = userFacingError(e);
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
    } catch (e) {
      setState(() => _error = userFacingError(e));
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _runClosing(Future<void> Function() action) async {
    setState(() {
      _acting = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      setState(() => _error = userFacingError(e));
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _checkIn() async {
    final restaurant = _restaurant;
    final pos = await LocationService.getCurrent(
      nearLat: (restaurant?['lat'] as num?)?.toDouble(),
      nearLng: (restaurant?['lng'] as num?)?.toDouble(),
    );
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
    final cameraPhoto = await picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 70,
    );
    if (cameraPhoto != null) {
      await _uploadReceipt(cameraPhoto);
      return;
    }
    final photo = await picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 70,
    );
    if (photo == null) return;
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
      case 'restaurant_acknowledged':
        return 2;
      case 'ordered':
      case 'ready_for_handoff':
        return 3;
      case 'completed':
        return 4;
      default:
        return 0;
    }
  }

  bool get _hasPreorder {
    final booking = _job?['bookings'] as Map<String, dynamic>?;
    final items = booking?['preorder_items'];
    return items is List && items.isNotEmpty;
  }

  String _cta(String status) {
    switch (status) {
      case 'accepted':
        return "I'm at the restaurant";
      case 'checked_in':
        return 'Restaurant acknowledged the request';
      case 'seated':
      case 'restaurant_acknowledged':
        return _hasPreorder ? 'Upload receipt and mark ordered' : 'Mark ready for handoff';
      default:
        return 'Continue';
    }
  }

  Future<void> _markReady() async {
    if (_hasPreorder) {
      await _orderWithReceipt();
      return;
    }
    await Supabase.instance.client.rpc('mark_food_ready', params: {
      'p_job_id': widget.jobId,
    });
  }

  Future<void> _releaseJob() async {
    await Supabase.instance.client.rpc('release_job', params: {
      'p_job_id': widget.jobId,
      'p_reason': 'runner_released',
    });
    if (mounted) context.go('/runner/jobs');
  }

  Future<void> _reportRefusal() async {
    final result = await Supabase.instance.client.rpc('report_restaurant_refusal', params: {
      'p_job_id': widget.jobId,
      'p_notes': 'Restaurant refused or could not proceed',
    });
    final bookingId = _job?['booking_id'] as String?;
    if (result['refund_status'] == 'pending' && bookingId != null) {
      await Supabase.instance.client.functions.invoke(
        'refund-payment',
        body: {'bookingId': bookingId},
      );
    }
    if (mounted) context.go('/runner/jobs');
  }

  Future<void> _markNoShow() async {
    final result = await Supabase.instance.client.rpc('mark_diner_no_show', params: {
      'p_job_id': widget.jobId,
    });
    final bookingId = _job?['booking_id'] as String?;
    if (result['refund_status'] == 'pending' && bookingId != null) {
      await Supabase.instance.client.functions.invoke(
        'refund-payment',
        body: {'bookingId': bookingId},
      );
    }
    if (mounted) context.go('/runner/jobs');
  }

  Future<void> _openDispute() async {
    final bookingId = _job?['booking_id'] as String?;
    if (bookingId == null) return;
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Open a dispute'),
        content: TextField(
          controller: controller,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'What went wrong?'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back')),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Submit'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (reason == null || reason.isEmpty) return;
    await Supabase.instance.client.rpc('open_dispute', params: {
      'p_booking_id': bookingId,
      'p_reason': reason,
    });
    if (mounted) context.go('/runner/jobs');
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_job == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: ErrorPanel(
            message: _error ?? 'Job not found',
            onRetry: _load,
          ),
        ),
      );
    }

    final restaurant = _restaurant;
    final status = _job!['status'] as String? ?? 'accepted';
    final lat = (restaurant?['lat'] as num?)?.toDouble() ?? 3.139;
    final lng = (restaurant?['lng'] as num?)?.toDouble() ?? 101.6869;
    final name = restaurant?['name'] as String? ?? 'Restaurant';
    final step = _step(status);
    final payout = (_job!['quoted_payout'] as num?) ?? (_job!['payout_amount'] as num?) ?? 10;
    final procedure = restaurant?['handoff_procedure'] as String?;
    final ready = status == 'ordered' || status == 'ready_for_handoff';
    final booking = _job!['bookings'] as Map<String, dynamic>?;
    final serviceType = (_job!['service_type'] ?? booking?['service_type'] ?? 'queue_relay') as String;
    final party = booking?['party_size'] ?? 2;
    final seatingHold = restaurant?['seating_hold_allowed'] == true;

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
            if (TestLocation.enabled)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: TestLocationBanner(
                  message: 'Test mode: check-in uses this restaurant location.',
                ),
              ),
            if (kIsWeb)
              Container(
                width: double.infinity,
                color: AppTheme.lightGreen,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Restaurant location', style: TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(restaurant?['address'] as String? ?? name),
                    const SizedBox(height: 4),
                    Text(
                      '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}',
                      style: const TextStyle(color: AppTheme.textGray, fontSize: 12),
                    ),
                  ],
                ),
              )
            else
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
                              money(payout),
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
                        const SizedBox(height: 8),
                        Text(
                          '${serviceLabel(serviceType)} · Party of $party · Quoted payout',
                          style: const TextStyle(fontSize: 13),
                        ),
                        if (procedure != null && procedure.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(procedure, style: const TextStyle(color: AppTheme.textGray, height: 1.4)),
                        ],
                        const SizedBox(height: 8),
                        Text(
                          seatingHold
                              ? 'This venue allows a seating hold under its written procedure.'
                              : 'Follow staff instructions. Do not hold a table unless the venue procedure allows it.',
                          style: const TextStyle(color: AppTheme.textGray, height: 1.4, fontSize: 12),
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
                        _JobStep(
                          title: serviceType == 'preorder_relay'
                              ? 'Confirm the pre-order with staff'
                              : 'Record restaurant acknowledgement',
                          done: step > 2,
                          current: step == 2,
                        ),
                        _JobStep(
                          title: _hasPreorder ? 'Upload receipt and show QR' : 'Ready and show QR',
                          done: step > 3,
                          current: step == 3,
                          last: true,
                        ),
                      ],
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: const TextStyle(color: Colors.red)),
                  ],
                  const SizedBox(height: 12),
                  SurfaceCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text('Job actions', style: TextStyle(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        if (status == 'accepted')
                          OutlinedButton(
                            onPressed: _acting ? null : () => _runClosing(_releaseJob),
                            child: const Text('Release job'),
                          ),
                        if (status == 'checked_in' ||
                            status == 'seated' ||
                            status == 'restaurant_acknowledged') ...[
                          OutlinedButton(
                            onPressed: _acting ? null : () => _runClosing(_reportRefusal),
                            child: const Text('Restaurant cannot proceed'),
                          ),
                        ],
                        if (ready) ...[
                          OutlinedButton(
                            onPressed: _acting ? null : () => _runClosing(_markNoShow),
                            child: const Text('Record diner no-show'),
                          ),
                        ],
                        if (!{'completed', 'cancelled', 'cannot_fulfil', 'disputed', 'expired'}.contains(status)) ...[
                          const SizedBox(height: 8),
                          OutlinedButton(
                            onPressed: _acting ? null : () => _runClosing(_openDispute),
                            child: const Text('Open a dispute'),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (ready && _handoffToken != null) ...[
                    const SizedBox(height: 12),
                    SurfaceCard(
                      child: Column(
                        children: [
                          const Text('Show this QR to the diner at the restaurant. The code expires after 45 minutes.'),
                          const SizedBox(height: 16),
                          QrImageView(
                            data: _handoffToken!,
                            size: 200,
                          ),
                          const SizedBox(height: 12),
                          SelectableText(
                            _handoffToken!,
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
          child: ready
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
                              if (status == 'seated' || status == 'restaurant_acknowledged') {
                                _run(_markReady);
                              }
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
