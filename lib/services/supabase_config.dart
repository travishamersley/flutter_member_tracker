class SupabaseConfig {
  static const String defaultUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: '',
  );
  static const String defaultAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: '',
  );

  final String url;
  final String anonKey;

  const SupabaseConfig({
    this.url = defaultUrl,
    this.anonKey = defaultAnonKey,
  });

  bool get isConfigured => url.trim().isNotEmpty && anonKey.trim().isNotEmpty;
}
