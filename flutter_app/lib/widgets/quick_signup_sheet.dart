import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/shift_model.dart';
import '../models/user_profile.dart';
import '../screens/auth/auth_screen.dart';
import '../services/pending_shift_service.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';
import 'ez_components.dart';

/// Google Sign-In button following official Google G mark & EarnZI controlBorder tokens.
class GoogleSignInButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final bool loading;
  final String label;

  const GoogleSignInButton({
    super.key,
    required this.onPressed,
    this.loading = false,
    this.label = 'Continue with Google',
  });

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: loading ? null : onPressed,
      style: OutlinedButton.styleFrom(
        backgroundColor: Ez.surface,
        foregroundColor: Ez.ink,
        minimumSize: const Size(double.infinity, 50),
        side: const BorderSide(color: Ez.controlBorder, width: 1.2),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Ez.rControl),
        ),
      ),
      child: loading
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: Ez.primary,
              ),
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                const OfficialGoogleGLogo(size: 20),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: Ez.ink,
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

/// Guest Apply Bottom Sheet:
/// Opens when a guest taps Apply on any shift, remembers the target shift,
/// and offers 1-tap Continue with Google or Sign up with Email (zero SMS OTP).
Future<void> showQuickSignUpSheet({
  required BuildContext context,
  ShiftModel? shift,
  required VoidCallback onChooseEmailSignUp,
  required VoidCallback onChooseSignIn,
  required ValueChanged<UserProfile> onDemoAuthenticated,
  VoidCallback? onGoogleOAuthStarted,
}) async {
  if (shift != null) {
    await PendingShiftService.instance.savePendingShift(shift);
  }

  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _QuickSignUpSheetBody(
      shift: shift,
      onChooseEmailSignUp: () {
        Navigator.pop(ctx);
        onChooseEmailSignUp();
      },
      onChooseSignIn: () {
        Navigator.pop(ctx);
        onChooseSignIn();
      },
      onDemoAuthenticated: (profile) {
        Navigator.pop(ctx);
        onDemoAuthenticated(profile);
      },
      onGoogleOAuthStarted: onGoogleOAuthStarted,
    ),
  );
}

class _QuickSignUpSheetBody extends StatefulWidget {
  final ShiftModel? shift;
  final VoidCallback onChooseEmailSignUp;
  final VoidCallback onChooseSignIn;
  final ValueChanged<UserProfile> onDemoAuthenticated;
  final VoidCallback? onGoogleOAuthStarted;

  const _QuickSignUpSheetBody({
    this.shift,
    required this.onChooseEmailSignUp,
    required this.onChooseSignIn,
    required this.onDemoAuthenticated,
    this.onGoogleOAuthStarted,
  });

  @override
  State<_QuickSignUpSheetBody> createState() => _QuickSignUpSheetBodyState();
}

class _QuickSignUpSheetBodyState extends State<_QuickSignUpSheetBody> {
  bool _googleLoading = false;
  String? _error;

  Future<void> _continueWithGoogle() async {
    setState(() {
      _googleLoading = true;
      _error = null;
    });
    try {
      // Explicitly ensure Worker role (prevents stale Employer OAuth role hijack)
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(AuthScreen.pendingOAuthRoleKey, 'worker');
      final demoProfile = await EarnziService.instance.signInWithGoogle();
      if (demoProfile != null && mounted) {
        widget.onDemoAuthenticated(demoProfile);
        return;
      }
      if (mounted) {
        Navigator.pop(context);
        widget.onGoogleOAuthStarted?.call();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _googleLoading = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.bolt_rounded,
                    color: AppColors.primary,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Quick 30-sec Sign Up to Apply',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'No CV upload • No SMS wait • Start earning fast',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (widget.shift != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.work_outline_rounded,
                      size: 18,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.shift!.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            '${widget.shift!.venueName} • ${Formatters.lkr(widget.shift!.payAmount)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.danger,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 18),
            GoogleSignInButton(
              onPressed: _continueWithGoogle,
              loading: _googleLoading,
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 50,
              child: ElevatedButton.icon(
                onPressed: _googleLoading ? null : widget.onChooseEmailSignUp,
                icon: const Icon(Icons.email_outlined, size: 19),
                label: const Text('Sign up with Email'),
              ),
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: _googleLoading ? null : widget.onChooseSignIn,
              child: const Text(
                'Already have an account? Sign In',
                style: TextStyle(
                  color: AppColors.primaryDark,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
