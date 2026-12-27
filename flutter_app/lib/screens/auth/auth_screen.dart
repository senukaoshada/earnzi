import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../config/app_config.dart';
import '../../models/user_profile.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/earnzi_logo.dart';
import '../../widgets/quick_signup_sheet.dart';

/// Upgraded EarnZI Auth Screen (Sign In + Sign Up Step 1):
/// - Hero gradient top third with EarnZI logo & tagline + 24-radius white form sheet
/// - Role cards with check badge & selected semantics
/// - Official 4-color Google G button preserving chosen role across OAuth redirect
/// - Floating labels, AutofillHints, Next/Done actions, inline errors, in-button spinner
/// - Password rules shown upfront before errors
/// - Terms & Privacy consent required before account creation (Email & Google)
/// - Generic non-enumerating Sign-In and Forgot-Password feedback
class AuthScreen extends StatefulWidget {
  final ValueChanged<UserProfile> onAuthenticated;
  final VoidCallback? onBrowseAsGuest;
  final bool initialSignUp;

  const AuthScreen({
    super.key,
    required this.onAuthenticated,
    this.onBrowseAsGuest,
    this.initialSignUp = true,
  });

  static const String pendingOAuthRoleKey = 'earnzi_pending_oauth_role';

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  late bool _isSignUp;
  String _selectedRole = 'worker'; // 'worker' or 'employer'
  String _employerType = 'business';
  bool _loading = false;
  bool _googleLoading = false;
  bool _obscurePassword = true;
  bool _acceptedTerms = false;

  String? _emailError;
  String? _passwordError;
  String? _termsError;
  String? _formError;

  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _cityCtrl = TextEditingController(text: 'Colombo');
  final _businessCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _isSignUp = widget.initialSignUp;
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _cityCtrl.dispose();
    _businessCtrl.dispose();
    super.dispose();
  }

  void _clearErrors() {
    if (_emailError != null ||
        _passwordError != null ||
        _termsError != null ||
        _formError != null) {
      setState(() {
        _emailError = null;
        _passwordError = null;
        _termsError = null;
        _formError = null;
      });
    }
  }

  bool _passwordMeetsRules(String pw) {
    return pw.length >= 8 && RegExp(r'[0-9]').hasMatch(pw);
  }

  Future<void> _continueWithGoogle() async {
    _clearErrors();
    if (_isSignUp && !_acceptedTerms) {
      HapticFeedback.vibrate();
      setState(() {
        _termsError =
            'Please agree to the Terms of Service & Privacy Policy first.';
      });
      return;
    }

    setState(() => _googleLoading = true);
    try {
      // Carry chosen role across Google OAuth redirect ONLY on Sign Up (clear on Sign In
      // so a stale Employer OAuth choice never hijacks a Worker account).
      final prefs = await SharedPreferences.getInstance();
      if (_isSignUp) {
        await prefs.setString(AuthScreen.pendingOAuthRoleKey, _selectedRole);
      } else {
        await prefs.remove(AuthScreen.pendingOAuthRoleKey);
      }

      final demoProfile = await EarnziService.instance.signInWithGoogle();
      if (demoProfile != null && mounted) {
        if (_isSignUp && _selectedRole != demoProfile.role) {
          EarnziService.instance.switchDemoRole(_selectedRole);
        }
        widget.onAuthenticated(
          demoProfile.copyWith(role: _isSignUp ? _selectedRole : demoProfile.role),
        );
      }
    } catch (_) {
      HapticFeedback.vibrate();
      if (mounted) {
        setState(() {
          _formError = 'Could not continue with Google right now. Please try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _googleLoading = false);
    }
  }

  Future<void> _submit() async {
    _clearErrors();
    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;

    if (EarnziService.instance.isLive) {
      bool valid = true;
      final emailRegex = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
      if (email.isEmpty || !emailRegex.hasMatch(email)) {
        _emailError = 'Enter a valid email address.';
        valid = false;
      }
      if (_isSignUp) {
        if (!_passwordMeetsRules(password)) {
          _passwordError = 'Use at least 8 characters with a number.';
          valid = false;
        }
        if (!_acceptedTerms) {
          _termsError =
              'Please agree to the Terms of Service & Privacy Policy to continue.';
          valid = false;
        }
        if (_selectedRole == 'employer') {
          final phoneDigits = _phoneCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
          if (_nameCtrl.text.trim().isEmpty) {
            _formError = 'Please enter your full name.';
            valid = false;
          } else if (phoneDigits.length < 9 || phoneDigits.length > 12) {
            _formError = 'Please enter a valid +94 mobile / WhatsApp number.';
            valid = false;
          }
        }
      } else {
        if (password.isEmpty) {
          _passwordError = 'Enter your password.';
          valid = false;
        }
      }

      if (!valid) {
        HapticFeedback.vibrate();
        setState(() {});
        return;
      }
    }

    setState(() => _loading = true);
    try {
      final UserProfile profile;
      if (_isSignUp && _selectedRole == 'worker') {
        profile = await EarnziService.instance.signUpWorkerQuick(
          email: email.isEmpty ? 'kasun@earnzi.lk' : email,
          password: password.isEmpty ? 'demo1234' : password,
        );
      } else if (_isSignUp && _selectedRole == 'employer') {
        profile = await EarnziService.instance.signUp(
          fullName: _nameCtrl.text.trim().isEmpty
              ? 'Employer Partner'
              : _nameCtrl.text.trim(),
          email: email.isEmpty ? 'employer@earnzi.lk' : email,
          password: password.isEmpty ? 'demo1234' : password,
          phone: _phoneCtrl.text.trim().isEmpty
              ? '0771234567'
              : _phoneCtrl.text.trim(),
          city: _cityCtrl.text.trim().isEmpty
              ? 'Colombo'
              : _cityCtrl.text.trim(),
          role: 'employer',
          employerType: _employerType,
          businessName: _businessCtrl.text.trim(),
        );
      } else {
        profile = await EarnziService.instance.signIn(
          email: email.isEmpty ? 'kasun@earnzi.lk' : email,
          password: password.isEmpty ? 'demo1234' : password,
          demoRole: _selectedRole,
        );
      }
      TextInput.finishAutofillContext();
      if (mounted) widget.onAuthenticated(profile);
    } catch (_) {
      HapticFeedback.vibrate();
      if (mounted) {
        setState(() {
          // Non-enumerating sign-in error message
          _formError = _isSignUp
              ? 'Could not create your account right now. Please check your details and try again.'
              : 'Invalid email or password. Please check your credentials and try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showLegalSheet({required bool isPrivacy}) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Ez.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Ez.rSheet)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Ez.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                isPrivacy ? 'Privacy Policy (PDPA Sri Lanka)' : 'Terms of Service',
                style: EzText.title,
              ),
              const SizedBox(height: 10),
              Text(
                isPrivacy
                    ? 'EarnZI collects only the details needed to match shifts and verify accounts. NIC and business documents are stored in private encrypted storage behind authenticated access, never displayed publicly, and every admin view is watermarked and logged.'
                    : 'EarnZI connects part-time workers and local employers in Sri Lanka. Employers pay workers directly via Cash or Bank Transfer on shift completion. Scam listings, registration fees, and fake accounts are strictly prohibited.',
                style: EzText.body.copyWith(color: Ez.inkSecondary),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                ),
                child: const Text('Got it'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showForgotPasswordDialog() async {
    final resetEmailCtrl = TextEditingController(text: _emailCtrl.text.trim());
    bool sending = false;
    String? dialogError;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> sendReset() async {
            final email = resetEmailCtrl.text.trim();
            if (email.isEmpty || !email.contains('@')) {
              setDialogState(
                () => dialogError = 'Enter a valid email address.',
              );
              return;
            }
            setDialogState(() {
              sending = true;
              dialogError = null;
            });
            try {
              await EarnziService.instance.sendPasswordResetEmail(email);
            } catch (_) {
              // Intentionally suppress existence errors so reset never reveals registered accounts
            }
            if (ctx.mounted) Navigator.pop(ctx);
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'If an account exists for that email, a password reset link has been sent.',
                  ),
                  backgroundColor: Ez.primaryDeep,
                  behavior: SnackBarBehavior.floating,
                  duration: Duration(seconds: 5),
                ),
              );
            }
          }

          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: const Text('Reset Password', style: EzText.title),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Enter your email address and we’ll send a password reset link if an account matches.',
                  style: EzText.body.copyWith(color: Ez.inkSecondary),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: resetEmailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.email],
                  autofocus: resetEmailCtrl.text.isEmpty,
                  decoration: InputDecoration(
                    labelText: 'Email Address',
                    prefixIcon: const Icon(Icons.email_outlined),
                    errorText: dialogError,
                  ),
                  onSubmitted: (_) {
                    if (!sending) sendReset();
                  },
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: sending ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: sending ? null : sendReset,
                child: sending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Send Link'),
              ),
            ],
          );
        },
      ),
    );

    Future<void>.delayed(
      const Duration(milliseconds: 350),
      resetEmailCtrl.dispose,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDemo = !AppConfig.isSupabaseConfigured;
    final busy = _loading || _googleLoading;

    return Scaffold(
      backgroundColor: Ez.surface,
      body: CustomScrollView(
        slivers: [
          // Gradient Top Third (Hero Header)
          SliverToBoxAdapter(
            child: Container(
              decoration: const BoxDecoration(gradient: Ez.hero),
              child: SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Row(
                        children: [
                          if (widget.onBrowseAsGuest != null)
                            IconButton(
                              tooltip: 'Back to shifts',
                              icon: const Icon(
                                Icons.arrow_back_rounded,
                                color: Colors.white,
                              ),
                              onPressed: busy ? null : widget.onBrowseAsGuest,
                            )
                          else
                            const SizedBox(height: 48),
                        ],
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        24,
                        _isSignUp ? 4 : 14,
                        24,
                        _isSignUp ? 26 : 36,
                      ),
                      child: const EarnziLogo(
                        iconSize: 54,
                        fontSize: 28,
                        subtitle: AppConfig.appTagline,
                        onGradient: true,
                        vertical: true,
                      ),
                    ),
                    // 24-radius white sheet cap seamlessly overlapping hero gradient
                    Container(
                      height: 24,
                      decoration: const BoxDecoration(
                        color: Ez.surface,
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(Ez.rSheet),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // White Form Sheet Body
          SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
                  child: AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Step 1 of 3 Header + 3-segment progress bar (Sign Up)
                        if (_isSignUp) ...[
                          const Text(
                            'Step 1 of 3',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Ez.primary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'Create your account. Verify before your first shift.',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: Ez.inkSecondary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: Container(
                                  height: 5,
                                  decoration: BoxDecoration(
                                    color: Ez.primary,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Container(
                                  height: 5,
                                  decoration: BoxDecoration(
                                    color: Ez.tint,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Container(
                                  height: 5,
                                  decoration: BoxDecoration(
                                    color: Ez.tint,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                        ],

                        // Role Selector Cards (with check mark & selected semantics)
                        if (_isSignUp || isDemo) ...[
                          Row(
                            children: [
                              Expanded(
                                child: _RoleCard(
                                  label: 'Find Shifts',
                                  sub: 'Worker / Student',
                                  icon: Icons.work_outline_rounded,
                                  selected: _selectedRole == 'worker',
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    setState(() => _selectedRole = 'worker');
                                  },
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: _RoleCard(
                                  label: 'Hire Crew',
                                  sub: 'Employer / Shop',
                                  icon: Icons.storefront_outlined,
                                  selected: _selectedRole == 'employer',
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    setState(() => _selectedRole = 'employer');
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                        ],

                        // Google Sign-In Button
                        GoogleSignInButton(
                          onPressed: busy ? null : _continueWithGoogle,
                          loading: _googleLoading,
                        ),
                        const SizedBox(height: 16),

                        // "or with email" divider using inkMuted on white (4.8:1)
                        const Row(
                          children: [
                            Expanded(child: Divider(color: Ez.divider)),
                            Padding(
                              padding: EdgeInsets.symmetric(horizontal: 12),
                              child: Text(
                                'or with email',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: Ez.inkMuted,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Expanded(child: Divider(color: Ez.divider)),
                          ],
                        ),
                        const SizedBox(height: 16),

                        // Employer fields (when creating employer account with email)
                        if (_isSignUp && _selectedRole == 'employer') ...[
                          TextField(
                            controller: _nameCtrl,
                            textCapitalization: TextCapitalization.words,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.name],
                            onChanged: (_) => _clearErrors(),
                            decoration: const InputDecoration(
                              labelText: 'Full Name',
                              prefixIcon: Icon(Icons.person_outline_rounded),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _phoneCtrl,
                            keyboardType: TextInputType.phone,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.telephoneNumber],
                            onChanged: (_) => _clearErrors(),
                            decoration: const InputDecoration(
                              labelText: 'Mobile / WhatsApp (+94)',
                              hintText: '077 123 4567',
                              prefixIcon: Icon(Icons.phone_outlined),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _cityCtrl,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: 'Area / Town',
                              hintText: 'Colombo, Nugegoda, Kandy...',
                              prefixIcon: Icon(Icons.location_on_outlined),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: ChoiceChip(
                                  label: const Text('Business / Shop'),
                                  selected: _employerType == 'business',
                                  onSelected: (_) => setState(
                                    () => _employerType = 'business',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: ChoiceChip(
                                  label: const Text('Individual'),
                                  selected: _employerType == 'individual',
                                  onSelected: (_) => setState(
                                    () => _employerType = 'individual',
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (_employerType == 'business') ...[
                            const SizedBox(height: 10),
                            TextField(
                              controller: _businessCtrl,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'Business / Shop Name',
                                prefixIcon: Icon(Icons.business_outlined),
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                        ],

                        // Email Input
                        TextField(
                          controller: _emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.email],
                          onChanged: (_) => _clearErrors(),
                          decoration: InputDecoration(
                            labelText: 'Email Address',
                            prefixIcon: const Icon(Icons.email_outlined),
                            errorText: _emailError,
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Password Input (shows password rules before errors on Sign Up)
                        TextField(
                          controller: _passwordCtrl,
                          obscureText: _obscurePassword,
                          textInputAction: TextInputAction.done,
                          autofillHints: _isSignUp
                              ? const [AutofillHints.newPassword]
                              : const [AutofillHints.password],
                          onChanged: (_) => _clearErrors(),
                          onSubmitted: (_) {
                            if (!busy) _submit();
                          },
                          decoration: InputDecoration(
                            labelText: 'Password',
                            helperText: _isSignUp
                                ? 'At least 8 characters with a number'
                                : null,
                            helperStyle: const TextStyle(
                              fontSize: 12,
                              color: Ez.inkMuted,
                              fontWeight: FontWeight.w500,
                            ),
                            errorText: _passwordError,
                            prefixIcon: const Icon(Icons.lock_outline_rounded),
                            suffixIcon: IconButton(
                              tooltip: _obscurePassword
                                  ? 'Show password'
                                  : 'Hide password',
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                color: Ez.inkSecondary,
                              ),
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                            ),
                          ),
                        ),

                        // Forgot Password link on Sign In
                        if (!_isSignUp) ...[
                          const SizedBox(height: 4),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: busy ? null : _showForgotPasswordDialog,
                              style: TextButton.styleFrom(
                                foregroundColor: Ez.primaryDeep,
                              ),
                              child: const Text('Forgot Password?'),
                            ),
                          ),
                        ],

                        // Terms & Privacy Consent Checkbox on Sign Up
                        if (_isSignUp) ...[
                          const SizedBox(height: 12),
                          InkWell(
                            onTap: () {
                              setState(() {
                                _acceptedTerms = !_acceptedTerms;
                                _termsError = null;
                              });
                            },
                            borderRadius: BorderRadius.circular(10),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Checkbox(
                                    value: _acceptedTerms,
                                    activeColor: Ez.primary,
                                    onChanged: (v) => setState(() {
                                      _acceptedTerms = v ?? false;
                                      _termsError = null;
                                    }),
                                  ),
                                  Expanded(
                                    child: Wrap(
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        const Text(
                                          'I agree to the ',
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: Ez.inkSecondary,
                                          ),
                                        ),
                                        GestureDetector(
                                          onTap: () =>
                                              _showLegalSheet(isPrivacy: false),
                                          child: const Text(
                                            'Terms of Service',
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: Ez.primaryDeep,
                                              decoration:
                                                  TextDecoration.underline,
                                            ),
                                          ),
                                        ),
                                        const Text(
                                          ' & ',
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: Ez.inkSecondary,
                                          ),
                                        ),
                                        GestureDetector(
                                          onTap: () =>
                                              _showLegalSheet(isPrivacy: true),
                                          child: const Text(
                                            'Privacy Policy',
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: Ez.primaryDeep,
                                              decoration:
                                                  TextDecoration.underline,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (_termsError != null)
                            Padding(
                              padding: const EdgeInsets.only(left: 12, top: 2),
                              child: Text(
                                _termsError!,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: Ez.danger,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],

                        // Inline form error banner
                        if (_formError != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Ez.dangerSoft,
                              borderRadius: BorderRadius.circular(Ez.rControl),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.error_outline_rounded,
                                  color: Ez.danger,
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _formError!,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: Ez.danger,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],

                        const SizedBox(height: 18),

                        // Shared Primary FilledButton (identical style for Continue & Sign In)
                        FilledButton(
                          onPressed: busy ? null : _submit,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(double.infinity, 52),
                          ),
                          child: _loading
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  _isSignUp
                                      ? (_selectedRole == 'employer'
                                          ? 'Create Employer Account'
                                          : 'Continue')
                                      : 'Sign In',
                                ),
                        ),
                        const SizedBox(height: 12),

                        // Toggle Sign In / Sign Up
                        TextButton(
                          onPressed: busy
                              ? null
                              : () {
                                  _clearErrors();
                                  setState(() => _isSignUp = !_isSignUp);
                                },
                          child: Text(
                            _isSignUp
                                ? 'Already have an account? Sign In'
                                : 'New to EarnZI? Create an Account',
                            textAlign: TextAlign.center,
                          ),
                        ),

                        // Browse shifts first (48 dp minimum touch target)
                        if (widget.onBrowseAsGuest != null)
                          TextButton.icon(
                            onPressed: busy ? null : widget.onBrowseAsGuest,
                            style: TextButton.styleFrom(
                              foregroundColor: Ez.inkSecondary,
                              minimumSize: const Size(double.infinity, 48),
                            ),
                            icon: const Icon(Icons.explore_outlined, size: 18),
                            label: const Text('Browse shifts first'),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  final String label;
  final String sub;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _RoleCard({
    required this.label,
    required this.sub,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '$label, $sub${selected ? ', selected' : ''}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Ez.rControl),
        child: AnimatedContainer(
          duration: ezMotion(context, 180),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
          decoration: BoxDecoration(
            color: selected ? Ez.tint : Ez.surface,
            borderRadius: BorderRadius.circular(Ez.rControl),
            border: Border.all(
              color: selected ? Ez.primary : Ez.controlBorder,
              width: selected ? 1.8 : 1.1,
            ),
          ),
          child: Stack(
            children: [
              if (selected)
                const Positioned(
                  right: 0,
                  top: 0,
                  child: CircleAvatar(
                    radius: 10,
                    backgroundColor: Ez.primary,
                    child: Icon(
                      Icons.check_rounded,
                      size: 13,
                      color: Colors.white,
                    ),
                  ),
                ),
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      icon,
                      color: selected ? Ez.primaryDeep : Ez.inkSecondary,
                      size: 24,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                        color: selected ? Ez.primaryDeep : Ez.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Ez.inkSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
