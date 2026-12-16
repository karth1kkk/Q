import 'package:flutter_test/flutter_test.dart';
import 'package:q/core/errors.dart';
import 'package:q/core/ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('maps network failures to a retryable message', () {
    expect(
      userFacingError(Exception('SocketException: Failed host lookup')),
      'Network unavailable. Check your connection and try again.',
    );
  });

  test('hides permission and missing-row internals', () {
    expect(
      userFacingError(
        const PostgrestException(message: 'permission denied for table jobs', code: '42501'),
      ),
      'You do not have permission to do that.',
    );
    expect(
      userFacingError(
        const PostgrestException(message: 'JSON object requested, multiple (or no) rows returned', code: 'PGRST116'),
      ),
      'That record could not be found.',
    );
  });

  test('keeps backend rule messages that a diner can act on', () {
    expect(
      userFacingError(
        const PostgrestException(message: 'Restaurant is not accepting requests right now'),
      ),
      'Restaurant is not accepting requests right now',
    );
  });

  test('maps expired sign-in codes', () {
    expect(
      userFacingError(const AuthException('Token has expired or is invalid')),
      'That code is invalid or has expired. Request a new one.',
    );
  });

  test('reads function error payloads', () {
    expect(
      userFacingError(
        const FunctionException(
          status: 403,
          details: {'error': 'Forbidden'},
        ),
      ),
      'Forbidden',
    );
  });

  test('formats money and service labels', () {
    expect(money(14), 'RM14.00');
    expect(serviceLabel('preorder_relay'), 'Pre-order Relay');
    expect(prettyStatus('awaiting_restaurant'), 'Waiting for restaurant');
    expect(kServiceFee, 14);
  });
}
