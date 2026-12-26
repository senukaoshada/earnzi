import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'config/app_config.dart';
import 'models/user_profile.dart';
import 'screens/auth/auth_screen.dart';
import 'screens/employer/employer_shell.dart';
import 'screens/worker/worker_onboarding_screen.dart';
import 'screens/worker/worker_shell.dart';
import 'services/apk_updater.dart';
import 'services/notification_service.dart';
import 'services/pending_shift_service.dart';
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
  bool _showAuthScreen = false;
  bool _authInitialSignUp = false;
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
        if (!mounted) return;
        if (data.event == AuthChangeEvent.passwordRecovery) {
          _showSetNewPasswordDialog();
        } else if (data.event == AuthChangeEvent.signedIn) {
          _handleOAuthOrSessionSignedIn();
        } else if (data.event == AuthChangeEvent.signedOut) {
          setState(() {
            _profile = null;
            _showAuthScreen = false;
          });
        }
      });
    } catch (_) {}
  }

  Future<void> _handleOAuthOrSessionSignedIn() async {
    var profile = await EarnziService.instance.getCurrentProfile();
    if (!mounted || profile == null) return;

    // Carry chosen role (worker vs employer) across Google OAuth sign-up redirect
    try {
      final prefs = await SharedPreferences.getInstance();
      final pendingRole = prefs.getString(AuthScreen.pendingOAuthRoleKey);
      if (pendingRole != null && pendingRole.isNotEmpty) {
        await prefs.remove(AuthScreen.pendingOAuthRoleKey);
        if (!profile.onboardingCompleted &&
            profile.role != pendingRole &&
            profile.role != 'admin') {
          await EarnziService.instance.updateProfile({
            'role': pendingRole,
            if (pendingRole == 'employer') 'onboarding_completed': true,
          });
          profile = await EarnziService.instance.getCurrentProfile() ?? profile;
        }
      }
    } catch (_) {}

    if (!mounted) return;
    NotificationService.instance.initialize();
    setState(() {
      _profile = profile;
      _showAuthScreen = false;
      _loading = false;
    });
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
    if (kIsWeb) return;
    try {
      final cfg = await EarnziService.instance.fetchAppConfig();
      final latest = cfg['latest_android_version'] ?? AppConfig.appVersion;
      final url = cfg['apk_download_url'] ?? '';
      final force = (cfg['force_update'] ?? 'false').toLowerCase() == 'true';
      if (latest != AppConfig.appVersion && url.isNotEmpty && mounted) {
        showDialog<void>(
          context: context,
          barrierDismissible: !force,
          builder: (_) => _ApkUpdateDialog(
            latestVersion: latest,
            apkUrl: url,
            forceUpdate: force,
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _refreshProfile() async {
    final updated = await EarnziService.instance.getCurrentProfile();
    if (mounted) setState(() => _profile = updated);
  }

  void _openAuth({bool signUp = false}) {
    setState(() {
      _showAuthScreen = true;
      _authInitialSignUp = signUp;
    });
  }

  void _handleAuthenticated(UserProfile profile) {
    setState(() {
      _profile = profile;
      _showAuthScreen = false;
    });
    NotificationService.instance.initialize();
  }

  void _handleSignOut() {
    PendingShiftService.instance.clear();
    setState(() {
      _profile = null;
      _showAuthScreen = false;
    });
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

    // Guest-First Experience:
    // Visitors browse shifts freely until they tap Sign In or Apply.
    if (_profile == null) {
      if (_showAuthScreen) {
        return AuthScreen(
          initialSignUp: _authInitialSignUp,
          onBrowseAsGuest: () => setState(() => _showAuthScreen = false),
          onAuthenticated: _handleAuthenticated,
        );
      }
      return WorkerShell(
        profile: null,
        onProfileChanged: _refreshProfile,
        onSignOut: _handleSignOut,
        onOpenAuth: _openAuth,
        onAuthenticated: _handleAuthenticated,
      );
    }

    // Mid-Onboarding Enforcement:
    // Signed-in workers who haven't completed Steps 2 & 3 finish setup before applying.
    if (_profile!.isWorker && !_profile!.onboardingCompleted) {
      return WorkerOnboardingScreen(
        profile: _profile!,
        onCompleted: _refreshProfile,
        onSignOut: _handleSignOut,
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
        onSignOut: _handleSignOut,
        onSwitchDemoRole: demoSwitch,
      );
    }

    return WorkerShell(
      profile: _profile!,
      onProfileChanged: _refreshProfile,
      onSignOut: _handleSignOut,
      onOpenAuth: _openAuth,
      onAuthenticated: _handleAuthenticated,
      onSwitchDemoRole: demoSwitch,
    );
  }
}

class _ApkUpdateDialog extends StatefulWidget {
  final String latestVersion;
  final String apkUrl;
  final bool forceUpdate;

  const _ApkUpdateDialog({
    required this.latestVersion,
    required this.apkUrl,
    required this.forceUpdate,
  });

  @override
  State<_ApkUpdateDialog> createState() => _ApkUpdateDialogState();
}

class _ApkUpdateDialogState extends State<_ApkUpdateDialog> {
  bool _downloading = false;
  int _received = 0;
  int _total = 0;
  String? _error;

  Future<void> _startUpdate() async {
    setState(() {
      _downloading = true;
      _received = 0;
      _total = 0;
      _error = null;
    });
    try {
      await downloadAndInstallApk(
        url: widget.apkUrl,
        onProgress: (received, total) {
          if (mounted) {
            setState(() {
              _received = received;
              _total = total;
            });
          }
        },
      );
      if (mounted) {
        setState(() => _downloading = false);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _downloading = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _openInBrowser() async {
    final uri = Uri.parse(widget.apkUrl);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final double? progress =
        _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null;
    final recMb = (_received / (1024 * 1024)).toStringAsFixed(1);
    final totMb = _total > 0 ? (_total / (1024 * 1024)).toStringAsFixed(1) : '';
    final pct = progress != null ? '${(progress * 100).round()}%' : '';

    return PopScope(
      canPop: !widget.forceUpdate && !_downloading,
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: AppColors.primarySoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.system_update_rounded,
                color: AppColors.primary,
                size: 22,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'EarnZI v${widget.latestVersion} Ready',
                style: const TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _downloading
                  ? 'Downloading update directly — Android will open the Update prompt automatically when finished.'
                  : 'A newer version of EarnZI is available with new features and fixes. Tap Update Now to update in place without losing your login.',
              style: const TextStyle(
                fontSize: 13.5,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
            if (_downloading) ...[
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 8,
                  backgroundColor: AppColors.primarySoft,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _total > 0
                    ? 'Downloading... $recMb / $totMb MB ($pct)'
                    : 'Downloading... $recMb MB',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.primaryDark,
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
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
          if (!widget.forceUpdate && !_downloading)
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Later'),
            ),
          if (_error != null && !_downloading)
            TextButton(
              onPressed: _openInBrowser,
              child: const Text('Browser Download'),
            ),
          ElevatedButton(
            onPressed: _downloading ? null : _startUpdate,
            child: Text(_downloading ? 'Downloading...' : 'Update Now'),
          ),
        ],
      ),
    );
  }
}
