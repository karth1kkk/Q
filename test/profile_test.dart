import 'package:flutter_test/flutter_test.dart';
import 'package:q/core/profile.dart';

void main() {
  tearDown(ProfileCache.clear);

  test('normalizes Malaysian mobile numbers', () {
    expect(normalizeMalaysianPhone('012-345 6789'), '+60123456789');
    expect(normalizeMalaysianPhone('+60 12 345 6789'), '+60123456789');
    expect(normalizeMalaysianPhone('12345'), isNull);
  });

  test('validates name and optional phone', () {
    expect(validateDisplayName('A'), isNotNull);
    expect(validateDisplayName('Aina Rahman'), isNull);
    expect(validatePhone(''), isNull);
    expect(validatePhone('', required: true), isNotNull);
    expect(validatePhone('0123456789'), isNull);
  });

  test('uses the saved name for greetings and initials', () {
    ProfileCache.set(name: 'Aina Rahman', phone: '+60123456789', email: 'aina@example.com');
    expect(ProfileCache.displayName, 'Aina Rahman');
    expect(ProfileCache.initials, 'AR');
    expect(ProfileCache.isComplete, isTrue);
    expect(ProfileCache.needsSetup, isFalse);
  });

  test('falls back to the Google name before a profile is saved', () {
    ProfileCache.set(
      name: '',
      email: 'aina@example.com',
      suggestedName: 'Aina Rahman',
    );
    expect(ProfileCache.displayName, 'Aina Rahman');
    expect(ProfileCache.formName, 'Aina Rahman');
    expect(ProfileCache.needsSetup, isTrue);
  });

  test('formats Malaysian numbers for display and editing', () {
    expect(formatPhone('+60123456789'), '012-345 6789');
    expect(localPhoneForInput('+60123456789'), '0123456789');
    expect(formatPhone(null), 'Add mobile number');
  });

  test('reads Google name and phone from account metadata', () {
    final profile = googleProfileFromMaps(
      linked: true,
      metadata: {
        'full_name': 'Aina Rahman',
        'phone_number': '+60 12-345 6789',
      },
    );
    expect(profile.name, 'Aina Rahman');
    expect(normalizeMalaysianPhone(profile.phone!), '+60123456789');
  });

  test('asks Google users to finish setup until a phone is saved', () {
    ProfileCache.set(
      name: 'Aina Rahman',
      googleLinked: true,
    );
    expect(ProfileCache.needsSetup, isTrue);
    ProfileCache.set(
      name: 'Aina Rahman',
      phone: '+60123456789',
      googleLinked: true,
    );
    expect(ProfileCache.needsSetup, isFalse);
  });
}
