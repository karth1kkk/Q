import 'package:flutter_dotenv/flutter_dotenv.dart';

// Don't use top-level getters, change to methods
String getSupabaseUrl() {
  return dotenv.env['SUPABASE_URL'] ?? 'http://127.0.0.1:54321';
}

String getSupabaseAnonKey() {
  return dotenv.env['SUPABASE_ANON_KEY'] ?? '';
}