class AppConfig {
  static const appName = 'Telesia';
  /// Shown in Settings; keep in step with pubspec.yaml (test/version_sync_test.dart guards this).
  static const version = '1.13.157';
  /// Public files the app can always reach without any backend: the skill catalog, and the update manifest.
  static const publicBase = 'https://pub-31f968bd956346739e17847989d79da2.r2.dev';
  static const supportEmail = 'contact@telesia.site';
  static const privacyUrl = 'https://telesia.site/telesiagent/privacypolicy';
  static const termsUrl = 'https://telesia.site/telesiaagent/termsofuse';

  /// Telesia Cloud is optional. An open-source build leaves these empty and runs fully on the phone with the
  /// user's own model keys (Settings > Models); nothing here costs the maintainer anything.
  /// Builders who run their own Supabase can pass them in:
  ///   flutter build apk --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const edgeRegion = String.fromEnvironment('SUPABASE_REGION', defaultValue: 'eu-central-1');

  /// True only when this build has its own backend. Without it the app is anonymous and local: no account, no
  /// database, no hosted pages — the user opens it and configures their own models.
  static const bool hasBackend = supabaseUrl != '' && supabaseAnonKey != '';
}