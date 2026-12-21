import 'dart:async';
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
  StreamSubscription<AuthState>? _authSub;

  @override
  void initState() {
    super.initState();
    _bootstrap();
    _listenAuthEvents();
  }

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }

  void _listenAuthEvents() {
    if (!AppConfig.isSupabaseConfigured) return;
    try {
      _authSub = Supabase.instance.client.auth.onAuthStateChange.listen((data) {
        if (data.event == AuthChangeEvent.passwordRecovery && mounted) {
          _showSetNewPasswordDialog();
        }
      });
    } catch (_) {}
  }

  Future<void> _showSetNewPasswordDialog() async {
    final newPassCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    bool obscure = true;
    bool saving = false;
    String? errMsg;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> save() async {
            final pw = newPassCtrl.text;
            final cf = confirmCtrl.text;
            if (pw.length < 6) {
              setDialogState(
                () => errMsg = 'Password must be at least 6 characters.',
              );
              return;
            }
            if (pw != cf) {
              setDialogState(() => errMsg = 'Passwords do not match.');
              return;
            }
            setDialogState(() {
              saving = true;
              errMsg = null;
            });
            try {
              await EarnziService.instance.updatePassword(pw);
              if (ctx.mounted) Navigator.pop(ctx);
              await _refreshProfile();
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Password updated successfully!'),
                    backgroundColor: Color(0xFF16A34A),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
            } catch (e) {
              if (ctx.mounted) {
                setDialogState(() {
                  saving = false;
                  errMsg = e.toString().replaceFirst('Exception: ', '');
                });
              }
            }
          }

          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            title: const Row(
              children: [
                Icon(Icons.lock_reset_rounded, color: AppColors.primary),
                SizedBox(width: 8),
                Text(
                  'Set New Password',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: newPassCtrl,
                  obscureText: obscure,
                  decoration: InputDecoration(
                    labelText: 'New Password',
                    prefixIcon: const Icon(Icons.lock_outline_rounded),
                    suffixIcon: IconButton(
                      icon: Icon(
                        obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () =>
                          setDialogState(() => obscure = !obscure),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmCtrl,
                  obscureText: obscure,
                  decoration: const InputDecoration(
                    labelText: 'Confirm New Password',
                    prefixIcon: Icon(Icons.lock_outline_rounded),
                  ),
                ),
                if (errMsg != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    errMsg!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.danger,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: saving ? null : save,
                child: saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Update Password'),
              ),
            ],
          );
        },
      ),
    );

    Future<void>.delayed(const Duration(milliseconds: 350), () {
      newPassCtrl.dispose();
      confirmCtrl.dispose();
    });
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
