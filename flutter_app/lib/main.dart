import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'config/app_config.dart';
import 'models/user_profile.dart';
import 'screens/auth/auth_screen.dart';
import 'screens/employer/employer_shell.dart';
import 'screens/worker/worker_shell.dart';
import 'services/notification_service.dart';
import 'services/supabase_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (AppConfig.isSupabaseConfigured) {
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      anonKey: AppConfig.supabaseAnonKey,
    );
  }

  runApp(const EarnziApp());
}

class EarnziApp extends StatelessWidget {
  const EarnziApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: const _RootGate(),
    );
  }
}

class _RootGate extends StatefulWidget {
  const _RootGate();

  @override
  State<_RootGate> createState() => _RootGateState();
}

class _RootGateState extends State<_RootGate> {
  UserProfile? _profile;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    try {
      final profile = await EarnziService.instance.getCurrentProfile();
      if (profile != null) {
        await NotificationService.instance.initialize();
      }
      if (mounted) {
        setState(() {
          _profile = profile;
          _loading = false;
        });
        _checkApkUpdate();
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _checkApkUpdate() async {
    try {
      final cfg = await EarnziService.instance.fetchAppConfig();
      final latest = cfg['latest_android_version'] ?? AppConfig.appVersion;
      final url = cfg['apk_download_url'] ?? '';
      if (latest != AppConfig.appVersion && url.isNotEmpty && mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('New EarnZI Update Available'),
            content: Text(
              'EarnZI v$latest is now ready with new features & improvements.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Later'),
              ),
              ElevatedButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  final uri = Uri.parse(url);
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
                child: const Text('Download Update'),
              ),
            ],
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _refreshProfile() async {
    final updated = await EarnziService.instance.getCurrentProfile();
    if (mounted) setState(() => _profile = updated);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: AppColors.surface,
        body: Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
      );
    }

    if (_profile == null) {
      return AuthScreen(
        onAuthenticated: (profile) {
          setState(() => _profile = profile);
          NotificationService.instance.initialize();
        },
      );
    }

    final isDemo = !AppConfig.isSupabaseConfigured;
    VoidCallback? demoSwitch;
    if (isDemo) {
      demoSwitch = () {
        final nextRole = _profile!.isEmployer ? 'worker' : 'employer';
        EarnziService.instance.switchDemoRole(nextRole);
        _refreshProfile();
      };
    }

    if (_profile!.isEmployer) {
      return EmployerShell(
        profile: _profile!,
        onProfileChanged: _refreshProfile,
        onSignOut: () => setState(() => _profile = null),
        onSwitchDemoRole: demoSwitch,
      );
    }

    return WorkerShell(
      profile: _profile!,
      onProfileChanged: _refreshProfile,
      onSignOut: () => setState(() => _profile = null),
      onSwitchDemoRole: demoSwitch,
    );
  }
}
