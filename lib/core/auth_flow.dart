import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'profile.dart';
import 'role_cache.dart';

class PendingLoginRole {
  static const _key = 'table_relay_pending_role';
  static String? _memory;

  static Future<void> save(String role) async {
    _memory = role;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, role);
  }

  static Future<String?> peek() async {
    if (_memory == 'diner' || _memory == 'runner') return _memory;
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_key);
    if (stored == 'diner' || stored == 'runner') {
      _memory = stored;
      return stored;
    }
    return null;
  }

  static Future<void> clear() async {
    _memory = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}

class AuthFlow {
  static String homeForRole(String role) {
    if (role == 'admin') return '/ops';
    if (role == 'runner') return '/runner/jobs';
    return '/diner/browse';
  }

  static String? oauthRedirectTo() {
    if (!kIsWeb) return null;
    return '${Uri.base.origin}/';
  }

  static String? callbackError() {
    if (!kIsWeb) return null;
    final params = {
      ...Uri.base.queryParameters,
      ..._fragmentParams(Uri.base.fragment),
    };
    final description = params['error_description'] ?? params['error'];
    if (description == null || description.trim().isEmpty) return null;
    return description.replaceAll('+', ' ');
  }

  static Map<String, String> _fragmentParams(String fragment) {
    if (fragment.isEmpty || !fragment.contains('=')) return const {};
    return Uri.splitQueryString(fragment);
  }

  static Future<bool> googleEnabled() async {
    final url = dotenv.env['SUPABASE_URL'];
    final key = dotenv.env['SUPABASE_ANON_KEY'];
    if (url == null || key == null || url.isEmpty || key.isEmpty) {
      return false;
    }

    try {
      final response = await http.get(
        Uri.parse('$url/auth/v1/settings'),
        headers: {
          'apikey': key,
          'Authorization': 'Bearer $key',
        },
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return false;
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return false;
      final external = decoded['external'];
      return external is Map && external['google'] == true;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> finishAfterSignIn({String? preferredRole}) async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return null;

    final existing = await Supabase.instance.client
        .from('users')
        .select('role')
        .eq('id', user.id)
        .maybeSingle();
    final existingRole = existing?['role'] as String?;
    if (existingRole != null && existingRole.isNotEmpty) {
      RoleCache.set(existingRole);
      await PendingLoginRole.clear();
      return existingRole;
    }

    final role = preferredRole ?? await PendingLoginRole.peek();
    if (role != 'diner' && role != 'runner') {
      RoleCache.clear();
      return null;
    }

    final google = googleProfileFromUser(user);
    final phone = normalizeMalaysianPhone(google.phone ?? user.phone ?? '');

    await Supabase.instance.client.from('users').upsert({
      'id': user.id,
      'email': user.email,
      'phone': phone,
      'name': google.name,
      'role': role,
    });

    if (role == 'runner') {
      await Supabase.instance.client
          .from('runner_profiles')
          .upsert({'user_id': user.id});
    }

    RoleCache.set(role!);
    await PendingLoginRole.clear();
    return role;
  }
}
