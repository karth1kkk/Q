import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

/// Keeps diner and runner screens current. Bookings use realtime when the
/// publication is available, and a short poll covers job-list changes that
/// cannot be broadcast without exposing handoff tokens.
class LiveUpdates {
  LiveUpdates({
    required this.onChange,
    this.interval = const Duration(seconds: 4),
  });

  final void Function() onChange;
  final Duration interval;

  Timer? _timer;
  RealtimeChannel? _channel;
  bool _started = false;

  void start({String? bookingId, bool watchNotifications = false}) {
    if (_started) return;
    _started = true;
    _timer = Timer.periodic(interval, (_) => onChange());

    final client = Supabase.instance.client;
    final channel = client.channel(
      'live-${bookingId ?? 'list'}-${identityHashCode(this)}',
    );

    channel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'bookings',
      filter: bookingId == null
          ? null
          : PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'id',
              value: bookingId,
            ),
      callback: (_) => onChange(),
    );

    if (watchNotifications) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'notifications',
        callback: (_) => onChange(),
      );
    }

    channel.subscribe();
    _channel = channel;
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    final channel = _channel;
    _channel = null;
    _started = false;
    if (channel != null) {
      await Supabase.instance.client.removeChannel(channel);
    }
  }
}
