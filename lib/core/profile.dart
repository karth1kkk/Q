import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ProfileCache {
  static String? name;
  static String? phone;
  static String? email;
  static String? suggestedName;
  static String? suggestedPhone;
  static bool googleLinked = false;
  static bool skippedSetup = false;

  static bool get hasName => (name ?? '').trim().isNotEmpty;
  static bool get hasPhone => (phone ?? '').trim().isNotEmpty;
  static bool get isComplete => hasName && hasPhone;
  static bool get needsSetup =>
      !skippedSetup && (!hasName || (googleLinked && !hasPhone));

  static String get displayName {
    final trimmed = (name ?? '').trim();
    if (trimmed.isNotEmpty) return trimmed;
    final suggested = (suggestedName ?? '').trim();
    if (suggested.isNotEmpty) return suggested;
    final mail = (email ?? '').trim();
    if (mail.contains('@')) return mail.split('@').first;
    return 'there';
  }

  static String get initials {
    final parts = displayName
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'U';
    if (parts.length == 1) {
      return parts.first.substring(0, 1).toUpperCase();
    }
    return (parts.first.substring(0, 1) + parts.last.substring(0, 1)).toUpperCase();
  }

  static String get formName {
    final trimmed = (name ?? '').trim();
    if (trimmed.isNotEmpty) return trimmed;
    return (suggestedName ?? '').trim();
  }

  static String get formPhone {
    if (hasPhone) return localPhoneForInput(phone);
    return localPhoneForInput(suggestedPhone);
  }

  static void set({
    String? name,
    String? phone,
    String? email,
    String? suggestedName,
    String? suggestedPhone,
    bool? googleLinked,
  }) {
    ProfileCache.name = name;
    ProfileCache.phone = phone;
    ProfileCache.email = email;
    if (suggestedName != null) {
      ProfileCache.suggestedName = suggestedName;
    }
    if (suggestedPhone != null) {
      ProfileCache.suggestedPhone = suggestedPhone;
    }
    if (googleLinked != null) {
      ProfileCache.googleLinked = googleLinked;
    }
  }

  static void clear() {
    name = null;
    phone = null;
    email = null;
    suggestedName = null;
    suggestedPhone = null;
    googleLinked = false;
    skippedSetup = false;
  }
}

class ProfileDetails {
  final String name;
  final String? phone;
  final String? email;

  const ProfileDetails({
    required this.name,
    this.phone,
    this.email,
  });
}

String? validateDisplayName(String raw) {
  final name = raw.trim();
  if (name.length < 2) {
    return 'Enter your name, at least 2 characters.';
  }
  if (name.length > 80) {
    return 'Keep your name under 80 characters.';
  }
  return null;
}

String? normalizeMalaysianPhone(String raw) {
  final digits = raw.replaceAll(RegExp(r'\D'), '');
  if (digits.isEmpty) return null;
  if (digits.startsWith('60') && digits.length >= 11 && digits.length <= 12) {
    return '+$digits';
  }
  if (digits.startsWith('0') && digits.length >= 10 && digits.length <= 11) {
    return '+60${digits.substring(1)}';
  }
  return null;
}

String? validatePhone(String raw, {bool required = false}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return required ? 'Enter your mobile number.' : null;
  }
  if (normalizeMalaysianPhone(trimmed) == null) {
    return 'Enter a Malaysian mobile number, for example 0123456789.';
  }
  return null;
}

String localPhoneForInput(String? phone) {
  final raw = (phone ?? '').trim();
  if (raw.isEmpty) return '';
  final normalized = normalizeMalaysianPhone(raw);
  if (normalized == null) return raw;
  return '0${normalized.substring(3)}';
}

String formatPhone(String? phone) {
  final value = (phone ?? '').trim();
  if (value.isEmpty) return 'Add mobile number';
  final local = localPhoneForInput(value);
  if (local.length == 10 && local.startsWith('0')) {
    return '${local.substring(0, 3)}-${local.substring(3, 6)} ${local.substring(6)}';
  }
  if (local.length == 11 && local.startsWith('0')) {
    return '${local.substring(0, 3)}-${local.substring(3, 7)} ${local.substring(7)}';
  }
  return value;
}

class GoogleProfile {
  final bool linked;
  final String? name;
  final String? phone;

  const GoogleProfile({
    required this.linked,
    this.name,
    this.phone,
  });
}

bool isGoogleLinked([User? user]) {
  final current = user ?? Supabase.instance.client.auth.currentUser;
  if (current == null) return false;
  if (current.appMetadata['provider'] == 'google') return true;
  final providers = current.appMetadata['providers'];
  if (providers is List && providers.contains('google')) return true;
  return (current.identities ?? const <UserIdentity>[])
      .any((identity) => identity.provider == 'google');
}

String? _stringField(Map<String, dynamic>? data, List<String> keys) {
  if (data == null) return null;
  for (final key in keys) {
    final value = data[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}

GoogleProfile googleProfileFromMaps({
  required bool linked,
  Map<String, dynamic>? metadata,
  Iterable<Map<String, dynamic>?> identities = const [],
  String? authPhone,
}) {
  String? name = _stringField(metadata, const ['full_name', 'name', 'display_name']);
  String? phone = _stringField(metadata, const ['phone', 'phone_number', 'phoneNumber']);
  for (final identity in identities) {
    name ??= _stringField(identity, const ['full_name', 'name', 'display_name']);
    phone ??= _stringField(identity, const ['phone', 'phone_number', 'phoneNumber']);
  }
  phone ??= (authPhone ?? '').trim().isEmpty ? null : authPhone!.trim();
  return GoogleProfile(linked: linked, name: name, phone: phone);
}

GoogleProfile googleProfileFromUser([User? user]) {
  final current = user ?? Supabase.instance.client.auth.currentUser;
  if (current == null) {
    return const GoogleProfile(linked: false);
  }
  final googleIdentities = (current.identities ?? const <UserIdentity>[])
      .where((identity) => identity.provider == 'google')
      .map((identity) => identity.identityData);
  return googleProfileFromMaps(
    linked: isGoogleLinked(current),
    metadata: current.userMetadata,
    identities: googleIdentities,
    authPhone: current.phone,
  );
}

String? suggestedAccountName([User? user]) => googleProfileFromUser(user).name;

Future<GoogleProfile> loadGoogleProfile() async {
  var profile = googleProfileFromUser();
  if (profile.name == null || profile.phone == null || !profile.linked) {
    try {
      final response = await Supabase.instance.client.auth.getUser();
      final refreshed = googleProfileFromUser(response.user);
      profile = GoogleProfile(
        linked: profile.linked || refreshed.linked,
        name: profile.name ?? refreshed.name,
        phone: profile.phone ?? refreshed.phone,
      );
    } catch (_) {}
  }

  return profile;
}

Future<String?> loadSuggestedAccountName() async {
  final profile = await loadGoogleProfile();
  return profile.name;
}

class ProfileSkipStore {
  static String _key(String userId) => 'table_relay_profile_skip_$userId';

  static Future<bool> load(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_key(userId)) ?? false;
  }

  static Future<void> save(String userId, bool skipped) async {
    final prefs = await SharedPreferences.getInstance();
    if (skipped) {
      await prefs.setBool(_key(userId), true);
    } else {
      await prefs.remove(_key(userId));
    }
  }
}

class ProfileService {
  static Future<void> load() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      ProfileCache.clear();
      return;
    }

    final row = await Supabase.instance.client
        .from('users')
        .select('name, phone, email')
        .eq('id', user.id)
        .maybeSingle();

    final google = await loadGoogleProfile();
    var name = row?['name'] as String?;
    var phone = row?['phone'] as String?;
    final updates = <String, dynamic>{};

    if ((name ?? '').trim().isEmpty && (google.name ?? '').trim().isNotEmpty) {
      name = google.name!.trim();
      updates['name'] = name;
    }

    final googlePhone = normalizeMalaysianPhone(google.phone ?? '');
    if ((phone ?? '').trim().isEmpty && googlePhone != null) {
      phone = googlePhone;
      updates['phone'] = phone;
    }

    if (updates.isNotEmpty) {
      try {
        await Supabase.instance.client
            .from('users')
            .update(updates)
            .eq('id', user.id);
      } catch (_) {
        if (updates.containsKey('name')) name = row?['name'] as String?;
        if (updates.containsKey('phone')) phone = row?['phone'] as String?;
      }
    }

    ProfileCache.set(
      name: name,
      phone: phone,
      email: (row?['email'] as String?) ?? user.email,
      suggestedName: google.name,
      suggestedPhone: google.phone,
      googleLinked: google.linked,
    );
    ProfileCache.skippedSetup = await ProfileSkipStore.load(user.id);
  }

  static Future<void> rememberSkip() async {
    final user = Supabase.instance.client.auth.currentUser;
    ProfileCache.skippedSetup = true;
    if (user != null) {
      await ProfileSkipStore.save(user.id, true);
    }
  }

  static Future<ProfileDetails> save({
    required String name,
    required String phone,
    bool phoneRequired = false,
  }) async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      throw Exception('Sign in again to update your details.');
    }

    final nameError = validateDisplayName(name);
    if (nameError != null) throw Exception(nameError);
    final phoneError = validatePhone(phone, required: phoneRequired);
    if (phoneError != null) throw Exception(phoneError);

    final normalizedPhone = normalizeMalaysianPhone(phone);
    await Supabase.instance.client.from('users').update({
      'name': name.trim(),
      'phone': normalizedPhone,
      'email': user.email,
    }).eq('id', user.id);

    ProfileCache.set(
      name: name.trim(),
      phone: normalizedPhone,
      email: user.email,
      suggestedName: suggestedAccountName(user),
    );
    ProfileCache.skippedSetup = false;
    await ProfileSkipStore.save(user.id, false);

    return ProfileDetails(
      name: name.trim(),
      phone: normalizedPhone,
      email: user.email,
    );
  }
}
