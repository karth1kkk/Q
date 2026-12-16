import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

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
  Timer? _poll;
  final _handoffController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _load());
    WidgetsBinding.instance.addPostFrameCallback((_) => _confirmCheckoutReturn());
  }

  @override
  void dispose() {
    _poll?.cancel();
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
        },
      );
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _load() async {
    try {
      final booking = await Supabase.instance.client
          .from('bookings')
          .select('*, restaurants(name, address)')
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
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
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
          merchantDisplayName: 'Table Relay',
        ),
      );
      await Stripe.instance.presentPaymentSheet();
      await Supabase.instance.client.functions.invoke(
        'confirm-payment',
        body: {
          'bookingId': widget.bookingId,
          'paymentIntentId': paymentIntentId,
        },
      );
      await _load();
    } catch (e) {
      setState(() => _error = '$e');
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
    } on PostgrestException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = '$e');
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
    } on PostgrestException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = '$e');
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
      setState(() => _error = '$e');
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
    } on PostgrestException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = '$e');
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

  int _stepIndex(String bookingStatus, String? jobStatus) {
    if (bookingStatus == 'completed' || jobStatus == 'completed') return 5;
    if (jobStatus == 'ordered' ||
        jobStatus == 'ready_for_handoff' ||
        bookingStatus == 'ready_for_handoff' ||
        bookingStatus == 'runner_seated' ||
        bookingStatus == 'handoff_pending') {
      return 4;
    }
    if (jobStatus == 'seated' ||
        jobStatus == 'restaurant_acknowledged' ||
        jobStatus == 'checked_in' ||
        bookingStatus == 'runner_checked_in' ||
        bookingStatus == 'restaurant_acknowledged') {
      return 3;
    }
    if (jobStatus == 'accepted' || bookingStatus == 'runner_assigned') return 2;
    if (bookingStatus == 'matching' || bookingStatus == 'paid' || bookingStatus == 'awaiting_restaurant') {
      return 1;
    }
    return 0;
  }

  String _headline(int step, String serviceType, String bookingStatus) {
    if (bookingStatus == 'awaiting_restaurant') {
      return 'Waiting for the restaurant to confirm';
    }
    if (bookingStatus == 'cancelled') return 'This booking was cancelled';
    if (bookingStatus == 'cannot_fulfil') return 'The restaurant could not fulfil this request';
    if (bookingStatus == 'no_show') return 'This booking was marked as a no-show';
    if (bookingStatus == 'disputed') return 'Operations is reviewing this booking';
    if (bookingStatus == 'expired') return 'This booking expired';
    switch (step) {
      case 0:
        return 'Complete payment to start this relay';
      case 1:
        return 'Looking for a nearby runner';
      case 2:
        return 'Your runner is heading to the restaurant';
      case 3:
        return serviceType == 'preorder_relay'
            ? 'The restaurant is preparing your order'
            : 'The runner is coordinating with restaurant staff';
      case 4:
        return 'The restaurant is ready. Head over now';
      default:
        return 'Relay complete';
    }
  }

  @override
  Widget build(BuildContext context) {
    final booking = _booking;
    if (booking == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Relay')),
        body: Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!)),
      );
    }

    final restaurant = booking['restaurants'] as Map<String, dynamic>?;
    final status = booking['status'] as String? ?? '';
    final jobStatus = _job?['status'] as String?;
    final serviceType = booking['service_type'] as String? ?? 'queue_relay';
    final total = ((booking['convenience_fee'] as num?) ?? 0) +
        ((booking['booking_fee'] as num?) ?? 0) +
        ((booking['food_deposit'] as num?) ?? 0);
    final step = _stepIndex(status, jobStatus);
    final readyForHandoff = jobStatus == 'ordered' || jobStatus == 'ready_for_handoff';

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
            SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  StatusPill(label: prettyStatus(jobStatus ?? status)),
                  const SizedBox(height: 10),
                  Text(
                    _headline(step, serviceType, status),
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
                  _TimelineStep(title: 'Payment', subtitle: 'Pay the quoted service fee and any food total', done: step > 0, current: step == 0),
                  _TimelineStep(title: 'Matching', subtitle: 'A nearby runner accepts the request', done: step > 1, current: step == 1),
                  _TimelineStep(title: 'On the way', subtitle: 'Runner heads to the restaurant', done: step > 2, current: step == 2),
                  _TimelineStep(
                    title: serviceType == 'preorder_relay' ? 'Order coordination' : 'Queue coordination',
                    subtitle: 'Staff acknowledgement follows the restaurant procedure',
                    done: step > 3,
                    current: step == 3,
                  ),
                  _TimelineStep(title: 'Handoff', subtitle: 'Scan the runner QR at the restaurant', done: step > 4, current: step == 4),
                  _TimelineStep(title: 'Complete', subtitle: 'Relay finished', done: step >= 5, current: step == 5, last: true),
                ],
              ),
            ),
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
                      const Expanded(child: Text('Total', style: TextStyle(fontWeight: FontWeight.w800))),
                      Text('RM${total.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w800)),
                    ],
                  ),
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
                  child: Text(_paying ? 'Starting payment…' : 'Pay RM${total.toStringAsFixed(2)}'),
                ),
              ),
            )
          : null,
    );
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
          Text('RM${value.toStringAsFixed(2)}'),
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
