import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme.dart';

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
          .from('jobs')
          .select()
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

  Future<void> _scanHandoff() async {
    final token = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const _HandoffScannerPage()),
    );
    if (token == null) return;
    await _confirmHandoff(token);
  }

  @override
  Widget build(BuildContext context) {
    final booking = _booking;
    if (booking == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Booking')),
        body: Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!)),
      );
    }

    final restaurant = booking['restaurants'] as Map<String, dynamic>?;
    final status = booking['status'] as String? ?? '';
    final jobStatus = _job?['status'] as String?;
    final total = ((booking['convenience_fee'] as num?) ?? 0) +
        ((booking['booking_fee'] as num?) ?? 0) +
        ((booking['food_deposit'] as num?) ?? 0);

    return Scaffold(
      backgroundColor: AppTheme.bgGray,
      appBar: AppBar(title: Text(restaurant?['name'] as String? ?? 'Booking')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(restaurant?['address'] as String? ?? '', style: const TextStyle(color: AppTheme.textGray)),
          const SizedBox(height: 16),
          Text('Booking status: $status', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          if (jobStatus != null) Text('Runner status: $jobStatus'),
          const SizedBox(height: 8),
          Text('Amount: RM${total.toStringAsFixed(2)}'),
          if (jobStatus == 'ordered')
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: Text('Your table is ready. Head over now and scan the runner QR within 10 minutes.'),
            ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: Colors.red)),
          ],
          const SizedBox(height: 24),
          if (status == 'pending_payment')
            ElevatedButton(
              onPressed: _paying ? null : _pay,
              child: Text(_paying ? 'Starting payment…' : 'Pay now'),
            ),
          if (jobStatus == 'ordered') ...[
            ElevatedButton(
              onPressed: _confirming ? null : _scanHandoff,
              child: Text(_confirming ? 'Confirming…' : 'Scan handoff QR'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _handoffController,
              decoration: const InputDecoration(
                labelText: 'Or paste handoff code',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _confirming ? null : () => _confirmHandoff(_handoffController.text),
              child: const Text('Confirm with code'),
            ),
          ],
          if (status == 'completed' && _job != null)
            OutlinedButton(
              onPressed: () => context.push('/rate/${_job!['id']}'),
              child: const Text('Rate runner'),
            ),
        ],
      ),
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
