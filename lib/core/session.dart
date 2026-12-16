import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_flow.dart';
import 'role_cache.dart';

class SessionController extends ChangeNotifier {
  bool ready = false;
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    Supabase.instance.client.auth.onAuthStateChange.listen((data) async {
      if (data.event == AuthChangeEvent.signedOut) {
        RoleCache.clear();
        await PendingLoginRole.clear();
        ready = true;
        notifyListeners();
        return;
      }
      await hydrateRole();
    });
  }

  Future<void> hydrateRole() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      RoleCache.clear();
      ready = true;
      notifyListeners();
      return;
    }

    try {
      await _readRole(user.id);
    } catch (_) {
      try {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await _readRole(user.id);
      } catch (_) {
        // Keep the last known role so a temporary network error does not
        // send a signed-in user back to role selection.
      }
    }

    ready = true;
    notifyListeners();
  }

  Future<void> _readRole(String userId) async {
    final row = await Supabase.instance.client
        .from('users')
        .select('role')
        .eq('id', userId)
        .maybeSingle();
    final role = row?['role'] as String?;
    if (role == null || role.isEmpty) {
      final assigned = await AuthFlow.finishAfterSignIn();
      if (assigned == null) {
        RoleCache.clear();
      }
    } else {
      RoleCache.set(role);
      await PendingLoginRole.clear();
    }
  }
}

final sessionController = SessionController();
