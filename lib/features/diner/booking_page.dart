import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/errors.dart';
import '../../core/live_updates.dart';
import '../../core/test_location.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

class BookingPage extends StatefulWidget {
  final String bookingId;
  const BookingPage({super.key, required this.bookingId});

  @override
  State<BookingPage> createState() => _BookingPageState();
}

class _BookingPageState extends State<BookingPage> {
  Map<String, dynamic>? _booking;
  Map<String, dynamic>? _job;
  String? _error;
  bool _paying = false;
  bool _confirming = false;
  bool _acting = false;
  bool _skippingConfirmation = false;
  late final LiveUpdates _live;
  final _handoffController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _live = LiveUpdates(onChange: _load);
    _load();
    _live.start(bookingId: widget.bookingId, watchNotifications: true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _confirmCheckoutReturn());
  }

  @override
  void dispose() {
    _live.stop();
    _handoffController.dispose();
    super.dispose();
  }

  String? _checkoutSessionId() {
    final fragment = Uri.base.fragment;
    final queryIndex = fragment.indexOf('?');
    if (queryIndex == -1) {
      return Uri.base.queryParameters['session_id'];
    }
    return Uri.splitQueryString(fragment.substring(queryIndex + 1))['session_id'];
  }

  Future<void> _confirmCheckoutReturn() async {
    final sessionId = _checkoutSessionId();
    if (sessionId == null || sessionId.isEmpty) return;
    try {
      await Supabase.instance.client.functions.invoke(
        'confirm-payment',
        body: {
          'bookingId': widget.bookingId,
          'sessionId': sessionId,
          'skipRestaurantConfirmation': TestLocation.skipRestaurantConfirmation,
        },
      );
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = userFacingError(e));
    }
  }

  Future<void> _load() async {
    try {
      final booking = await Supabase.instance.client
          .from('bookings')
          .select('*, restaurants(name, address, handoff_procedure, confirmation_required, avg_queue_minutes)')
          .eq('id', widget.bookingId)
          .single();
      final jobs = await Supabase.instance.client
          .from('jobs_client')
          .select(
            'id, booking_id, runner_id, status, payout_amount, quoted_payout, ordered_at, receipt_photo_url, service_type',
          )
          .eq('booking_id', widget.bookingId)
          .limit(1);
      if (!mounted) return;
      setState(() {
        _booking = booking;
        _job = jobs.isEmpty ? null : Map<String, dynamic>.from(jobs.first);
      });
      await _maybeSkipRestaurantConfirmation(booking);
    } catch (e) {
      if (mounted) setState(() => _error = userFacingError(e));
    }
  }

  Future<void> _maybeSkipRestaurantConfirmation(Map<String, dynamic> booking) async {
    if (!TestLocation.skipRestaurantConfirmation) return;
    if (booking['status'] != 'awaiting_restaurant') return;
    if (_skippingConfirmation) return;
    _skippingConfirmation = true;
    try {
      await Supabase.instance.client.functions.invoke(
        'skip-restaurant-confirmation',
        body: {'bookingId': widget.bookingId},
      );
      if (!mounted) return;
      final refreshed = await Supabase.instance.client
          .from('bookings')
          .select('*, restaurants(name, address, handoff_procedure, confirmation_required, avg_queue_minutes)')
          .eq('id', widget.bookingId)
          .single();
      final jobs = await Supabase.instance.client
          .from('jobs_client')
          .select(
            'id, booking_id, runner_id, status, payout_amount, quoted_payout, ordered_at, receipt_photo_url, service_type',
          )
          .eq('booking_id', widget.bookingId)
          .limit(1);
      if (!mounted) return;
      setState(() {
        _booking = refreshed;
        _job = jobs.isEmpty ? null : Map<String, dynamic>.from(jobs.first);
      });
    } catch (e) {
      if (mounted) setState(() => _error = userFacingError(e));
    } finally {
      _skippingConfirmation = false;
    }
  }

  Future<void> _pay() async {
    setState(() {
      _paying = true;
      _error = null;
    });
    try {
      if (kIsWeb) {
        final origin = Uri.base.origin;
        final response = await Supabase.instance.client.functions.invoke(
          'create-payment',
          body: {
            'bookingId': widget.bookingId,
            'checkout': true,
            'successUrl':
                '$origin/#/diner/booking/${widget.bookingId}?session_id={CHECKOUT_SESSION_ID}',
            'cancelUrl': '$origin/#/diner/booking/${widget.bookingId}',
          },
        );
        final data = Map<String, dynamic>.from(response.data as Map);
        final checkoutUrl = data['checkoutUrl'] as String?;
        if (checkoutUrl == null) {
          throw Exception(data['error'] ?? 'Checkout could not be started');
        }
        final launched = await launchUrl(
          Uri.parse(checkoutUrl),
          webOnlyWindowName: '_self',
        );
        if (!launched) {
          throw Exception('Could not open Stripe Checkout');
        }
        return;
      }

      final response = await Supabase.instance.client.functions.invoke(
        'create-payment',
        body: {'bookingId': widget.bookingId},
      );
      final data = Map<String, dynamic>.from(response.data as Map);
      final secret = data['clientSecret'] as String?;
      final paymentIntentId = data['paymentIntentId'] as String?;
      if (secret == null || paymentIntentId == null) {
        throw Exception(data['error'] ?? 'Payment could not be started');
      }

      await Stripe.instance.initPaymentSheet(
        paymentSheetParameters: SetupPaymentSheetParameters(
          paymentIntentClientSecret: secret,
          merchantDisplayName: 'Q:Table Relay',
        ),
      );
      await Stripe.instance.presentPaymentSheet();
      await Supabase.instance.client.functions.invoke(
        'confirm-payment',
        body: {
          'bookingId': widget.bookingId,
          'paymentIntentId': paymentIntentId,
          'skipRestaurantConfirmation': TestLocation.skipRestaurantConfirmation,
        },
      );
      await _load();
    } catch (e) {
      setState(() => _error = userFacingError(e));
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  Future<void> _confirmHandoff(String token) async {
    if (_job == null || token.trim().isEmpty) return;
    setState(() => _confirming = true);
    try {
      final result = await Supabase.instance.client.rpc('confirm_handoff', params: {
        'p_job_id': _job!['id'],
        'p_token': token.trim(),
      });
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      final jobId = _job!['id'] as String;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Handoff confirmed. Late minutes: ${result['minutes_late']}')),
      );
      context.push('/rate/$jobId');
    } catch (e) {
      setState(() => _error = userFacingError(e));
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
  }

  bool _canCancel(String status) {
    return !{
      'completed',
      'cancelled',
      'cannot_fulfil',
      'no_show',
      'disputed',
      'expired',
      'ready_for_handoff',
      'handoff_pending',
      'runner_seated',
    }.contains(status);
  }

  bool _canDispute(String status) {
    return !{'pending_payment', 'cancelled', 'expired', 'disputed'}.contains(status);
  }

  Future<void> _maybeRefund(String? refundStatus) async {
    if (refundStatus != 'pending') return;
    await Supabase.instance.client.functions.invoke(
      'refund-payment',
      body: {'bookingId': widget.bookingId},
    );
  }

  Future<void> _cancelBooking() async {
    setState(() {
      _acting = true;
      _error = null;
    });
    try {
      final result = await Supabase.instance.client.rpc('cancel_booking', params: {
        'p_booking_id': widget.bookingId,
        'p_reason': 'diner_cancelled',
      });
      await _maybeRefund(result['refund_status'] as String?);
      await _load();
    } catch (e) {
      setState(() => _error = userFacingError(e));
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _requestRefund() async {
    setState(() {
      _acting = true;
      _error = null;
    });
    try {
      await _maybeRefund(_booking?['refund_status'] as String?);
      await _load();
    } catch (e) {
      setState(() => _error = userFacingError(e));
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _openDispute() async {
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
    setState(() {
      _acting = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.rpc('open_dispute', params: {
        'p_booking_id': widget.bookingId,
        'p_reason': reason,
      });
      await _load();
    } catch (e) {
      setState(() => _error = userFacingError(e));
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _scanHandoff() async {
    final token = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const _HandoffScannerPage()),
    );
    if (token == null) return;
    await _confirmHandoff(token);
  }

  bool _needsConfirmation(Map<String, dynamic> booking) {
    final restaurant = booking['restaurants'] as Map<String, dynamic>?;
    return restaurant?['confirmation_required'] == true ||
        booking['status'] == 'awaiting_restaurant' ||
        booking['restaurant_confirmed_at'] != null;
  }

  List<_RelayStep> _steps(Map<String, dynamic> booking, String? jobStatus) {
    final status = booking['status'] as String? ?? '';
    final serviceType = booking['service_type'] as String? ?? 'queue_relay';
    final confirm = _needsConfirmation(booking);
    final closed = {'cancelled', 'cannot_fulfil', 'no_show', 'disputed', 'expired'}.contains(status);

    int current;
    if (status == 'completed' || jobStatus == 'completed') {
      current = confirm ? 6 : 5;
    } else if (jobStatus == 'ordered' ||
        jobStatus == 'ready_for_handoff' ||
        status == 'ready_for_handoff' ||
        status == 'handoff_pending') {
      current = confirm ? 5 : 4;
    } else if (jobStatus == 'seated' ||
        jobStatus == 'restaurant_acknowledged' ||
        jobStatus == 'checked_in' ||
        status == 'runner_checked_in' ||
        status == 'restaurant_acknowledged' ||
        status == 'runner_seated') {
      current = confirm ? 4 : 3;
    } else if (jobStatus == 'accepted' || status == 'runner_assigned') {
      current = confirm ? 3 : 2;
    } else if (status == 'matching' || status == 'paid') {
      current = confirm ? 2 : 1;
    } else if (status == 'awaiting_restaurant') {
      current = 1;
    } else {
      current = 0;
    }

    final steps = <_RelayStep>[
      const _RelayStep('Payment', 'Pay the quoted service fee and any food total'),
      if (confirm) const _RelayStep('Restaurant confirmation', 'Operations confirms the venue can take this request'),
      const _RelayStep('Matching', 'A nearby runner accepts the request'),
      const _RelayStep('On the way', 'The runner heads to the restaurant'),
      _RelayStep(
        serviceType == 'preorder_relay' ? 'Order coordination' : 'Queue coordination',
        'Staff acknowledgement follows the restaurant procedure',
      ),
      const _RelayStep('Handoff', 'Meet at the restaurant and scan the runner QR'),
      const _RelayStep('Complete', 'Relay finished'),
    ];

    return [
      for (var i = 0; i < steps.length; i++)
        steps[i].copyWith(
          done: !closed && current > i,
          current: !closed && current == i,
        ),
    ];
  }

  String _headline(Map<String, dynamic> booking, String? jobStatus) {
    final bookingStatus = booking['status'] as String? ?? '';
    final serviceType = booking['service_type'] as String? ?? 'queue_relay';
    if (bookingStatus == 'awaiting_restaurant') {
      return 'Waiting for the restaurant to confirm';
    }
    if (bookingStatus == 'cancelled') return 'This booking was cancelled';
    if (bookingStatus == 'cannot_fulfil') return 'The restaurant could not fulfil this request';
    if (bookingStatus == 'no_show') return 'This booking was marked as a no-show';
    if (bookingStatus == 'disputed') return 'Operations is reviewing this booking';
    if (bookingStatus == 'expired') return 'This booking expired';
    if (bookingStatus == 'completed' || jobStatus == 'completed') return 'Relay complete';
    if (jobStatus == 'ordered' || jobStatus == 'ready_for_handoff' || bookingStatus == 'ready_for_handoff') {
      return 'The restaurant is ready. Head over now';
    }
    if (jobStatus == 'checked_in' ||
        jobStatus == 'seated' ||
        jobStatus == 'restaurant_acknowledged' ||
        bookingStatus == 'runner_checked_in') {
      return serviceType == 'preorder_relay'
          ? 'The restaurant is preparing your order'
          : 'The runner is coordinating with restaurant staff';
    }
    if (jobStatus == 'accepted' || bookingStatus == 'runner_assigned') {
      return 'Your runner is heading to the restaurant';
    }
    if (bookingStatus == 'matching' || bookingStatus == 'paid') {
      return 'Looking for a nearby runner';
    }
    return 'Complete payment to start this relay';
  }

  @override
  Widget build(BuildContext context) {
    final booking = _booking;
    if (booking == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Relay')),
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator()
              : ErrorPanel(message: _error!, onRetry: _load),
        ),
      );
    }

    final restaurant = booking['restaurants'] as Map<String, dynamic>?;
    final status = booking['status'] as String? ?? '';
    final jobStatus = _job?['status'] as String?;
    final serviceType = booking['service_type'] as String? ?? 'queue_relay';
    final total = ((booking['convenience_fee'] as num?) ?? 0) +
        ((booking['booking_fee'] as num?) ?? 0) +
        ((booking['food_deposit'] as num?) ?? 0);
    final steps = _steps(booking, jobStatus);
    final readyForHandoff = jobStatus == 'ordered' || jobStatus == 'ready_for_handoff';
    final procedure = restaurant?['handoff_procedure'] as String? ??
        'Arrive when notified and follow the restaurant handoff procedure.';
    final paid = status != 'pending_payment';

    return Scaffold(
      backgroundColor: AppTheme.bgGray,
      appBar: AppBar(
        title: const Text('Your relay'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => context.go('/diner/activity'),
        ),
      ),
      body: PhoneShell(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (TestLocation.enabled) ...[
              TestLocationBanner(
                message: 'Test mode: you and the runner are at ${restaurant?['name'] ?? 'this restaurant'}.',
              ),
              const SizedBox(height: 12),
            ],
            if (TestLocation.skipRestaurantConfirmation) ...[
              const TestLocationBanner(
                message: 'Test mode: restaurant confirmation is skipped after payment.',
              ),
              const SizedBox(height: 12),
            ],
            SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      StatusPill(label: prettyStatus(jobStatus ?? status)),
                      StatusPill(
                        label: serviceLabel(serviceType),
                        color: AppTheme.textDark,
                        background: AppTheme.bgGray,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _headline(booking, jobStatus),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    restaurant?['name'] as String? ?? 'Booking',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    restaurant?['address'] as String? ?? '',
                    style: const TextStyle(color: AppTheme.textGray),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SurfaceCard(
              child: Column(
                children: [
                  for (var i = 0; i < steps.length; i++)
                    _TimelineStep(
                      title: steps[i].title,
                      subtitle: steps[i].subtitle,
                      done: steps[i].done,
                      current: steps[i].current,
                      last: i == steps.length - 1,
                    ),
                ],
              ),
            ),
            if (paid) ...[
              const SizedBox(height: 12),
              SurfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Arrival and handoff', style: TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    Text(procedure, style: const TextStyle(color: AppTheme.textGray, height: 1.4)),
                    const SizedBox(height: 8),
                    const Text(
                      'Stay reachable. Head to the restaurant when this page says it is ready. Scan the runner QR at handoff. Q:Table Relay does not promise a table unless the venue procedure says so.',
                      style: TextStyle(color: AppTheme.textGray, height: 1.4),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            SurfaceCard(
              child: Column(
                children: [
                  _FeeRow(label: 'Food total', value: (booking['food_deposit'] as num?) ?? 0),
                  _FeeRow(label: 'Convenience fee', value: (booking['convenience_fee'] as num?) ?? 0),
                  _FeeRow(label: 'Booking fee', value: (booking['booking_fee'] as num?) ?? 0),
                  const Divider(height: 20),
                  Row(
                    children: [
                      const Expanded(child: Text('Quoted total', style: TextStyle(fontWeight: FontWeight.w800))),
                      Text(money(total), style: const TextStyle(fontWeight: FontWeight.w800)),
                    ],
                  ),
                  if ((booking['refund_status'] as String?) != null &&
                      booking['refund_status'] != 'none') ...[
                    const SizedBox(height: 8),
                    Text(
                      prettyStatus(booking['refund_status'] as String),
                      style: const TextStyle(color: AppTheme.textGray),
                    ),
                  ],
                ],
              ),
            ),
            if (readyForHandoff) ...[
              const SizedBox(height: 12),
              SurfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Scan the runner QR at the restaurant. The code expires after 45 minutes.',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: _confirming ? null : _scanHandoff,
                      child: Text(_confirming ? 'Confirming…' : 'Scan handoff QR'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _handoffController,
                      decoration: const InputDecoration(labelText: 'Or paste handoff code'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: _confirming ? null : () => _confirmHandoff(_handoffController.text),
                      child: const Text('Confirm with code'),
                    ),
                  ],
                ),
              ),
            ],
            if (status == 'completed' && _job != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => context.push('/rate/${_job!['id']}'),
                child: const Text('Rate runner'),
              ),
            ],
            if (_canCancel(status)) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _acting ? null : _cancelBooking,
                child: Text(_acting ? 'Updating…' : 'Cancel booking'),
              ),
            ],
            if (_canDispute(status) && status != 'pending_payment') ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _acting ? null : _openDispute,
                child: const Text('Open a dispute'),
              ),
            ],
            if ((booking['refund_status'] as String?) == 'pending') ...[
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _acting ? null : _requestRefund,
                child: const Text('Process refund'),
              ),
            ],
            if ((booking['refund_status'] as String?) == 'refunded') ...[
              const SizedBox(height: 12),
              const Text('Refund recorded.', style: TextStyle(color: AppTheme.textGray)),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 80),
          ],
        ),
      ),
      bottomNavigationBar: status == 'pending_payment'
          ? PhoneShell(
              expand: false,
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                child: ElevatedButton(
                  onPressed: _paying ? null : _pay,
                  child: Text(_paying ? 'Starting payment…' : 'Pay ${money(total)}'),
                ),
              ),
            )
          : null,
    );
  }
}

class _RelayStep {
  final String title;
  final String subtitle;
  final bool done;
  final bool current;
  const _RelayStep(this.title, this.subtitle, {this.done = false, this.current = false});

  _RelayStep copyWith({bool? done, bool? current}) {
    return _RelayStep(title, subtitle, done: done ?? this.done, current: current ?? this.current);
  }
}

class _FeeRow extends StatelessWidget {
  final String label;
  final num value;
  const _FeeRow({required this.label, required this.value});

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

class _TimelineStep extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool done;
  final bool current;
  final bool last;

  const _TimelineStep({
    required this.title,
    required this.subtitle,
    required this.done,
    required this.current,
    this.last = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = done || current ? AppTheme.primaryGreen : AppTheme.line;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                color: done ? AppTheme.primaryGreen : Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: color, width: 2),
              ),
              child: done
                  ? const Icon(Icons.check, size: 12, color: Colors.white)
                  : null,
            ),
            if (!last)
              Container(width: 2, height: 36, color: done ? AppTheme.primaryGreen : AppTheme.line),
          ],
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(bottom: last ? 0 : 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: current ? AppTheme.primaryGreen : AppTheme.textDark,
                  ),
                ),
                Text(subtitle, style: const TextStyle(color: AppTheme.textGray, fontSize: 12)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _HandoffScannerPage extends StatelessWidget {
  const _HandoffScannerPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan runner QR')),
      body: MobileScanner(
        onDetect: (capture) {
          if (capture.barcodes.isEmpty) return;
          final value = capture.barcodes.first.rawValue;
          if (value != null && value.isNotEmpty) {
            Navigator.of(context).pop(value);
          }
        },
      ),
    );
  }
}
