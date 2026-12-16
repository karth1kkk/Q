import 'package:flutter_test/flutter_test.dart';
import 'package:q/core/test_location.dart';

void main() {
  test('enables the shared test location toggle from env values', () {
    expect(TestLocation.isEnabledValue('true'), isTrue);
    expect(TestLocation.isEnabledValue('TRUE'), isTrue);
    expect(TestLocation.isEnabledValue('1'), isTrue);
    expect(TestLocation.isEnabledValue('yes'), isTrue);
    expect(TestLocation.isEnabledValue('false'), isFalse);
    expect(TestLocation.isEnabledValue(null), isFalse);
  });

  test('builds a shared diner and runner test position', () {
    final position = TestLocation.position(lat: 3.1320, lng: 101.6220);
    expect(position.latitude, 3.1320);
    expect(position.longitude, 101.6220);
  });

  test('uses the same env parser for the restaurant confirmation skip', () {
    expect(TestLocation.isEnabledValue('true'), isTrue);
    expect(TestLocation.isEnabledValue('false'), isFalse);
  });
}
