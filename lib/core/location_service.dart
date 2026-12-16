// lib/core/location_service.dart
import 'dart:async';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'test_location.dart';

class LocationService {
  static Timer? _timer;
  static bool _running = false;

  /// Start pushing location every 30 seconds to Supabase.
  static Future<void> start() async {
    if (_running) return;
    _running = true;

    if (!TestLocation.enabled) {
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        await Geolocator.requestPermission();
      }
    }

    _push(); // immediate
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _push());
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    _running = false;
  }

  static Future<void> _push() async {
    try {
      final pos = await getCurrent();
      await Supabase.instance.client.rpc('update_runner_location', params: {
        'p_lat': pos.latitude,
        'p_lng': pos.longitude,
      });
    } catch (_) {
      // Silently ignore — will retry next tick
    }
  }

  static Future<Position?> lastKnown() async {
    if (TestLocation.enabled) {
      return TestLocation.position();
    }
    try {
      return await Geolocator.getLastKnownPosition();
    } catch (_) {
      return null;
    }
  }

  /// One-shot fetch for the accept and check-in flows.
  /// In test mode, [nearLat]/[nearLng] place the runner at that restaurant.
  static Future<Position> getCurrent({double? nearLat, double? nearLng}) async {
    if (TestLocation.enabled) {
      return TestLocation.position(lat: nearLat, lng: nearLng);
    }

    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw Exception('Turn on location services to continue.');
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      throw Exception('Location permission is required to accept jobs and check in.');
    }

    return Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
    );
  }
}
