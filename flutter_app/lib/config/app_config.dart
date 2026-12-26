/// Central configuration for EarnZI.
/// Values can be injected securely at build time via GitHub Actions (--dart-define)
/// OR pasted directly here for quick testing.
class AppConfig {
  static const String appName = 'EarnZI';
  static const String appTagline = 'Earn Easy with EarnZI';
  static const String appVersion = '1.0.13';
  static const String passwordResetRedirectUrl =
      'https://earnzi.pages.dev/reset-password/';
  static const String oauthWebRedirectUrl = 'https://earnzi.pages.dev/app/';
  static const String oauthMobileRedirectUrl =
      'com.earnzi.earnzi://login-callback/';

  // Supabase (Region: Southeast Asia - Singapore)
  static const String supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://tfkxpwebcsdmwairlqzr.supabase.co',
  );
  static const String supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue:
        'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRma3hwd2ViY3NkbXdhaXJscXpyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTc4NDMwODgsImV4cCI6MjExMzQxOTA4OH0.cdZH0LJ5EGe7m1rNH-una1xtH6yiMMn4BefX5--hlFc',
  );

  // Cloudflare R2 Storage Worker URL
  static const String r2WorkerUrl = String.fromEnvironment(
    'R2_WORKER_URL',
    defaultValue: 'https://earnzi-r2-worker.senukaoshada777.workers.dev',
  );

  static bool get isSupabaseConfigured =>
      supabaseUrl.startsWith('https://') &&
      supabaseAnonKey.length > 20 &&
      !supabaseUrl.contains('YOUR_PROJECT_ID');

  static bool get isR2Configured =>
      r2WorkerUrl.startsWith('https://') &&
      !r2WorkerUrl.contains('YOUR_WORKER');
}
