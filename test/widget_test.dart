import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:q/core/role_cache.dart';
import 'package:q/core/ui.dart';

void main() {
  tearDown(RoleCache.clear);

  test('RoleCache stores and clears the active role', () {
    expect(RoleCache.role, isNull);

    RoleCache.set('diner');
    expect(RoleCache.role, 'diner');
    expect(RoleCache.isDiner, isTrue);
    expect(RoleCache.isRunner, isFalse);

    RoleCache.set('runner');
    expect(RoleCache.isRunner, isTrue);

    RoleCache.clear();
    expect(RoleCache.role, isNull);
  });

  testWidgets('ErrorPanel shows a retry action', (tester) async {
    var retried = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ErrorPanel(
            message: 'Network unavailable. Check your connection and try again.',
            onRetry: () => retried = true,
          ),
        ),
      ),
    );

    expect(find.text('Network unavailable. Check your connection and try again.'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    expect(retried, isTrue);
  });
}
