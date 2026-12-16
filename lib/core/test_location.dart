import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:geolocator/geolocator.dart';

/// Local testing helper. When TEST_SAME_LOCATION is on, diner and runner
/// GPS resolve to the same restaurant coordinates.
class TestLocation {
  static const double defaultLat = 3.1186;
  static const double defaultLng = 101.6767;

  static bool get enabled {
    final raw = dotenv.isInitialized ? dotenv.env['TEST_SAME_LOCATION'] : null;
    return isEnabledValue(raw);
  }

  static bool get skipRestaurantConfirmation {
    final raw = dotenv.isInitialized ? dotenv.env['TEST_SKIP_RESTAURANT_CONFIRMATION'] : null;
    return isEnabledValue(raw);
  }

  static bool isEnabledValue(String? raw) {
    final value = raw?.trim().toLowerCase();
    return value == 'true' || value == '1' || value == 'yes';
  }

  static double get lat =>
      double.tryParse(dotenv.isInitialized ? (dotenv.env['TEST_LAT'] ?? '') : '') ?? defaultLat;

  static double get lng =>
      double.tryParse(dotenv.isInitialized ? (dotenv.env['TEST_LNG'] ?? '') : '') ?? defaultLng;

  static Position position({double? lat, double? lng}) {
    return Position(
      latitude: lat ?? TestLocation.lat,
      longitude: lng ?? TestLocation.lng,
      timestamp: DateTime.now(),
      accuracy: 1,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }
}
