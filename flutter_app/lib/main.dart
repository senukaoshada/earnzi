import 'dart:async';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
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
import 'services/active_chat_tracker.dart';
import 'services/apk_updater.dart';
import 'services/notification_service.dart';
import 'services/pending_shift_service.dart';
import 'services/supabase_service.dart';
import 'theme/app_theme.dart';

/// Compares two semantic version strings (e.g. '1.0.14' vs '1.0.9').
/// Returns > 0 if [a] is newer than [b], 0 if equal, < 0 if older.
int compareSemver(String a, String b) {
  List<int> parse(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first.split('-').first;
    return cleaned.split('.').map((p) => int.tryParse(p.trim()) ?? 0).toList();
  }

  final pa = parse(a);
  final pb = parse(b);
  final maxLen = pa.length > pb.length ? pa.length : pb.length;
  for (int i = 0; i < maxLen; i++) {
    final va = i < pa.length ? pa[i] : 0;
    final vb = i < pb.length ? pb[i] : 0;
    if (va != vb) return va.compareTo(vb);
  }
  return 0;
}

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
  bool _recoveryDialogOpen = false;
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
          _handleOAuthOrSessionSignedIn(sessionUserId: data.session?.user.id);
        } else if (data.event == AuthChangeEvent.signedOut) {
          PendingShiftService.instance.clear();
          ActiveChatTracker.clear();
          setState(() {
            _profile = null;
            _showAuthScreen = false;
            _loading = false;
          });
        }
      });
    } catch (_) {}
  }

  Future<void> _handleOAuthOrSessionSignedIn({String? sessionUserId}) async {
    // Avoid redundant re-runs when _handleAuthenticated already hydrated this exact user
    final prefs = await SharedPreferences.getInstance();
    final pendingRole = prefs.getString(AuthScreen.pendingOAuthRoleKey);
    if (_profile != null &&
        sessionUserId != null &&
        _profile!.id == sessionUserId &&
        (pendingRole == null || pendingRole.isEmpty)) {
      return;
    }

    var profile = await EarnziService.instance.getCurrentProfile();
    if (!mounted) return;
    if (profile == null) {
      setState(() => _loading = false);
      return;
    }

    // Carry chosen role (worker vs employer) across Google OAuth sign-up redirect.
    // Only clear the pending key AFTER the profile update succeeds.
    try {
      if (pendingRole != null && pendingRole.isNotEmpty) {
        if (!profile.onboardingCompleted &&
            profile.role != pendingRole &&
            profile.role != 'admin') {
          await EarnziService.instance.updateProfile({
            'role': pendingRole,
            if (pendingRole == 'employer') 'onboarding_completed': true,
          });
          profile = await EarnziService.instance.getCurrentProfile() ?? profile;
        }
        await prefs.remove(AuthScreen.pendingOAuthRoleKey);
      }
    } catch (_) {}

    if (!mounted) return;
    await EarnziService.instance.hydrateSavedShiftIds();
    NotificationService.instance.initialize();
    // Pop any stacked guest routes (e.g. ShiftDetailScreen) so onboarding / authenticated
    // shell is never hidden underneath a stale guest route.
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() {
      _profile = profile;
      _showAuthScreen = false;
      _loading = false;
    });
  }

  Future<void> _showSetNewPasswordDialog() async {
    if (_recoveryDialogOpen || !mounted) return;
    _recoveryDialogOpen = true;
    try {
      final updated = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const _SetNewPasswordDialog(),
      );
      if (updated == true) {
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
      } else {
        // User cancelled password recovery — sign out the temporary recovery session
        await EarnziService.instance.signOut();
      }
    } finally {
      _recoveryDialogOpen = false;
    }
  }

  Future<void> _bootstrap() async {
    try {
      final profile = await EarnziService.instance.getCurrentProfile();
      if (profile != null) {
        await EarnziService.instance.hydrateSavedShiftIds();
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
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final cfg = await EarnziService.instance.fetchAppConfig();
      final latest = (cfg['latest_android_version'] ?? AppConfig.appVersion).trim();
      final url = (cfg['apk_download_url'] ?? '').trim();
      final force = (cfg['force_update'] ?? 'false').toLowerCase() == 'true';
      if (compareSemver(latest, AppConfig.appVersion) > 0 &&
          url.startsWith('https://') &&
          mounted) {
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
    EarnziService.instance.hydrateSavedShiftIds();
    if (mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
      setState(() {
        _profile = profile;
        _showAuthScreen = false;
      });
    }
    NotificationService.instance.initialize();
  }

  void _handleSignOut() {
    PendingShiftService.instance.clear();
    ActiveChatTracker.clear();
    if (mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
      setState(() {
        _profile = null;
        _showAuthScreen = false;
      });
    }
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
        key: ValueKey('employer-${_profile!.id}'),
        profile: _profile!,
        onProfileChanged: _refreshProfile,
        onSignOut: _handleSignOut,
        onSwitchDemoRole: demoSwitch,
      );
    }

    return WorkerShell(
      key: ValueKey('worker-${_profile!.id}'),
      profile: _profile!,
      onProfileChanged: _refreshProfile,
      onSignOut: _handleSignOut,
      onOpenAuth: _openAuth,
      onAuthenticated: _handleAuthenticated,
      onSwitchDemoRole: demoSwitch,
    );
  }
}

class _SetNewPasswordDialog extends StatefulWidget {
  const _SetNewPasswordDialog();

  @override
  State<_SetNewPasswordDialog> createState() => _SetNewPasswordDialogState();
}

class _SetNewPasswordDialogState extends State<_SetNewPasswordDialog> {
  final _newPassCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _obscure = true;
  bool _saving = false;
  String? _errMsg;

  @override
  void dispose() {
    _newPassCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final pw = _newPassCtrl.text;
    final cf = _confirmCtrl.text;
    if (pw.length < 6) {
      setState(() => _errMsg = 'Password must be at least 6 characters.');
      return;
    }
    if (pw != cf) {
      setState(() => _errMsg = 'Passwords do not match.');
      return;
    }
    setState(() {
      _saving = true;
      _errMsg = null;
    });
    try {
      await EarnziService.instance.updatePassword(pw);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _errMsg = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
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
            controller: _newPassCtrl,
            obscureText: _obscure,
            decoration: InputDecoration(
              labelText: 'New Password',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _confirmCtrl,
            obscureText: _obscure,
            decoration: const InputDecoration(
              labelText: 'Confirm New Password',
              prefixIcon: Icon(Icons.lock_outline_rounded),
            ),
          ),
          if (_errMsg != null) ...[
            const SizedBox(height: 10),
            Text(
              _errMsg!,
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
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: _saving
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
    final uri = Uri.tryParse(widget.apkUrl.trim());
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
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
