import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

String userFacingError(Object error) {
  if (error is AuthException) {
    return _authMessage(error.message);
  }
  if (error is PostgrestException) {
    return _postgrestMessage(error);
  }
  if (error is FunctionException) {
    return _functionMessage(error);
  }

  final text = error.toString();
  if (_looksLikeNetwork(text)) {
    return 'Network unavailable. Check your connection and try again.';
  }
  if (text.startsWith('Exception: ')) {
    return _clean(text.substring('Exception: '.length));
  }
  return 'Something went wrong. Please try again.';
}

String _authMessage(String message) {
  final lower = message.toLowerCase();
  if (lower.contains('email') && (lower.contains('invalid') || lower.contains('validate'))) {
    return 'Please enter a valid email address';
  }
  if (lower.contains('otp') ||
      lower.contains('token') ||
      ((lower.contains('invalid') || lower.contains('expired')) &&
          (lower.contains('code') || lower.contains('otp') || lower.contains('token')))) {
    return 'That code is invalid or has expired. Request a new one.';
  }
  if (lower.contains('rate') || lower.contains('too many')) {
    return 'Too many attempts. Wait a moment and try again.';
  }
  if (lower.contains('provider is not enabled') ||
      lower.contains('unsupported provider')) {
    return 'Google sign-in is not connected on this computer yet. Use email for now.';
  }
  if (lower.contains('access_denied') || lower.contains('cancelled')) {
    return 'Google sign-in was cancelled. Try again when you are ready.';
  }
  if (message.trim().isEmpty) {
    return 'Sign-in failed. Please try again.';
  }
  return _clean(message);
}

String _postgrestMessage(PostgrestException error) {
  final code = error.code ?? '';
  final message = error.message;
  if (code == '42501' || message.toLowerCase().contains('permission denied')) {
    return 'You do not have permission to do that.';
  }
  if (code == 'PGRST116') {
    return 'That record could not be found.';
  }
  if (code == '23505' || message.toLowerCase().contains('duplicate')) {
    if (message.toLowerCase().contains('phone')) {
      return 'That mobile number is already used by another account.';
    }
    return 'That detail is already used by another account.';
  }
  if (code == 'PGRST301' || message.toLowerCase().contains('jwt')) {
    return 'Your session expired. Sign in again.';
  }
  if (_looksLikeNetwork(message) || _looksLikeNetwork(error.toString())) {
    return 'Network unavailable. Check your connection and try again.';
  }
  return _clean(message);
}

String _functionMessage(FunctionException error) {
  final details = error.details;
  if (details is Map && details['error'] is String) {
    return _clean(details['error'] as String);
  }
  if (details is String && details.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(details);
      if (decoded is Map && decoded['error'] is String) {
        return _clean(decoded['error'] as String);
      }
    } catch (_) {}
    if (!_looksInternal(details)) {
      return _clean(details);
    }
  }
  if (error.status == 401) {
    return 'Your session expired. Sign in again.';
  }
  if (error.status == 403) {
    return 'You do not have permission to do that.';
  }
  return 'The request could not be completed. Please try again.';
}

bool _looksLikeNetwork(String text) {
  final lower = text.toLowerCase();
  return lower.contains('socketexception') ||
      lower.contains('failed host lookup') ||
      lower.contains('clientexception') ||
      lower.contains('xmlhttprequest') ||
      lower.contains('network is unreachable') ||
      lower.contains('connection refused') ||
      lower.contains('connection reset');
}

bool _looksInternal(String text) {
  final lower = text.toLowerCase();
  return lower.contains('stack') ||
      lower.contains('postgres') ||
      lower.contains('jwt') ||
      lower.contains('stripe') && lower.contains('secret');
}

String _clean(String message) {
  final trimmed = message.trim();
  if (trimmed.isEmpty) {
    return 'Something went wrong. Please try again.';
  }
  if (trimmed.length > 180 || _looksInternal(trimmed)) {
    return 'Something went wrong. Please try again.';
  }
  return trimmed;
}
