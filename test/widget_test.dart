import 'package:flutter_test/flutter_test.dart';
import 'package:q/core/role_cache.dart';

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
}
