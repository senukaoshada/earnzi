import 'package:flutter/material.dart';
import '../../config/app_config.dart';
import '../../models/user_profile.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/earnzi_logo.dart';

class AuthScreen extends StatefulWidget {
  final ValueChanged<UserProfile> onAuthenticated;

  const AuthScreen({super.key, required this.onAuthenticated});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool _isSignUp = false;
  String _selectedRole = 'worker'; // 'worker' or 'employer'
  bool _isUniStudent = false;
  String _employerType = 'business';
  bool _loading = false;
  bool _obscurePassword = true;

  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _cityCtrl = TextEditingController(text: 'Colombo');
  final _uniCtrl = TextEditingController();
  final _businessCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _phoneCtrl.dispose();
    _cityCtrl.dispose();
    _uniCtrl.dispose();
    _businessCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;

    if (EarnziService.instance.isLive) {
      if (email.isEmpty || !email.contains('@')) {
        _showError('Please enter a valid email address.');
        return;
      }
      if (password.length < 6) {
        _showError('Password must be at least 6 characters.');
        return;
      }
      if (_isSignUp && _nameCtrl.text.trim().isEmpty) {
        _showError('Please enter your full name.');
        return;
      }
      if (_isSignUp && _phoneCtrl.text.trim().length < 9) {
        _showError('Please enter your active mobile / WhatsApp number.');
        return;
      }
    }

    setState(() => _loading = true);
    try {
      final UserProfile profile;
      if (_isSignUp) {
        profile = await EarnziService.instance.signUp(
          fullName: _nameCtrl.text.trim().isEmpty
              ? 'Kasun Perera'
              : _nameCtrl.text.trim(),
          email: email.isEmpty ? 'kasun@earnzi.lk' : email,
          password: password.isEmpty ? 'demo1234' : password,
          phone: _phoneCtrl.text.trim().isEmpty
              ? '0771234567'
              : _phoneCtrl.text.trim(),
          city: _cityCtrl.text.trim().isEmpty
              ? 'Colombo'
              : _cityCtrl.text.trim(),
          role: _selectedRole,
          isUniStudent: _selectedRole == 'worker' && _isUniStudent,
          universityName: _selectedRole == 'worker' && _isUniStudent
              ? _uniCtrl.text.trim()
              : null,
          employerType: _selectedRole == 'employer' ? _employerType : null,
          businessName: _selectedRole == 'employer'
              ? _businessCtrl.text.trim()
              : null,
        );
      } else {
        profile = await EarnziService.instance.signIn(
          email: email.isEmpty ? 'kasun@earnzi.lk' : email,
          password: password.isEmpty ? 'demo1234' : password,
          demoRole: _selectedRole,
        );
      }
      if (mounted) widget.onAuthenticated(profile);
    } catch (e) {
      _showError(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _showSuccess(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: const Color(0xFF16A34A),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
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
              setDialogState(() {
                dialogError = 'Please enter a valid email address.';
              });
              return;
            }
            setDialogState(() {
              sending = true;
              dialogError = null;
            });
            try {
              await EarnziService.instance.sendPasswordResetEmail(email);
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) {
                _showSuccess(
                  AppConfig.isSupabaseConfigured
                      ? 'Password reset link sent to $email! Check your inbox (and Spam folder).'
                      : 'Preview Mode: Password reset link would be sent to $email.',
                );
              }
            } catch (e) {
              final raw = e.toString().replaceFirst('Exception: ', '');
              final friendly = raw.toLowerCase().contains('rate') ||
                      raw.contains('429')
                  ? 'Too many reset requests right now. Please wait a few minutes and try again.'
                  : raw;
              if (ctx.mounted) {
                setDialogState(() {
                  sending = false;
                  dialogError = friendly;
                });
              }
            }
          }

          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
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
                    Icons.lock_reset_rounded,
                    color: AppColors.primary,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Reset Password',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Enter your registered email address and we\'ll send you a secure link to create a new password.',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: AppColors.textSecondary,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: resetEmailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  autofocus: resetEmailCtrl.text.isEmpty,
                  decoration: const InputDecoration(
                    labelText: 'Email Address',
                    hintText: 'you@example.com',
                    prefixIcon: Icon(Icons.email_outlined),
                  ),
                  onSubmitted: (_) {
                    if (!sending) sendReset();
                  },
                ),
                if (dialogError != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    dialogError!,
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
                onPressed: sending ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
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
                    : const Text('Send Reset Link'),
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

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withAlpha(10),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(
                      child: EarnziLogo(
                        iconSize: 42,
                        fontSize: 26,
                        subtitle: AppConfig.appTagline,
                      ),
                    ),
                    const SizedBox(height: 18),
                    if (isDemo)
                      Container(
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: AppColors.primarySoft,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.primaryBorder),
                        ),
                        child: const Text(
                          'Preview Mode active — choose Worker or Employer below and tap Continue to explore EarnZI!',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppColors.primaryDark,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),

                    // Role Selector (Always visible on SignUp or Demo Mode)
                    if (_isSignUp || isDemo) ...[
                      const Text(
                        'I want to use EarnZI as:',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _RoleChip(
                              label: 'Find Shifts',
                              sub: 'Worker / Student',
                              icon: Icons.work_outline_rounded,
                              selected: _selectedRole == 'worker',
                              onTap: () =>
                                  setState(() => _selectedRole = 'worker'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _RoleChip(
                              label: 'Hire Crew',
                              sub: 'Employer / Shop',
                              icon: Icons.storefront_outlined,
                              selected: _selectedRole == 'employer',
                              onTap: () =>
                                  setState(() => _selectedRole = 'employer'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                    ],

                    if (_isSignUp) ...[
                      TextField(
                        controller: _nameCtrl,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                          labelText: 'Full Name',
                          prefixIcon: Icon(Icons.person_outline_rounded),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _phoneCtrl,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(
                          labelText: 'Mobile / WhatsApp Number',
                          hintText: '077 123 4567',
                          prefixIcon: Icon(Icons.phone_outlined),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _cityCtrl,
                        decoration: const InputDecoration(
                          labelText: 'City / Area',
                          hintText: 'Colombo, Nugegoda, Kandy...',
                          prefixIcon: Icon(Icons.location_on_outlined),
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (_selectedRole == 'worker') ...[
                        CheckboxListTile(
                          value: _isUniStudent,
                          onChanged: (v) =>
                              setState(() => _isUniStudent = v ?? false),
                          activeColor: AppColors.primary,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text(
                            'I am a University Student',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (_isUniStudent) ...[
                          TextField(
                            controller: _uniCtrl,
                            decoration: const InputDecoration(
                              labelText: 'University Name',
                              hintText: 'e.g. USJ, UOC, UOM, SLIIT, NSBM',
                              prefixIcon: Icon(Icons.school_outlined),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                      ] else ...[
                        Row(
                          children: [
                            Expanded(
                              child: ChoiceChip(
                                label: const Text('Business / Shop'),
                                selected: _employerType == 'business',
                                selectedColor: AppColors.primarySoft,
                                onSelected: (_) =>
                                    setState(() => _employerType = 'business'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ChoiceChip(
                                label: const Text('Individual'),
                                selected: _employerType == 'individual',
                                selectedColor: AppColors.primarySoft,
                                onSelected: (_) => setState(
                                    () => _employerType = 'individual'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (_employerType == 'business') ...[
                          TextField(
                            controller: _businessCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Business / Cafe / Brand Name',
                              prefixIcon: Icon(Icons.business_outlined),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                      ],
                    ],

                    TextField(
                      controller: _emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Email Address',
                        prefixIcon: Icon(Icons.email_outlined),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _passwordCtrl,
                      obscureText: _obscurePassword,
                      decoration: InputDecoration(
                        labelText: 'Password',
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        suffixIcon: IconButton(
                          tooltip: _obscurePassword
                              ? 'Show password'
                              : 'Hide password',
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            color: AppColors.textSecondary,
                          ),
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                        ),
                      ),
                    ),
                    if (!_isSignUp) ...[
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: _loading ? null : _showForgotPasswordDialog,
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.primaryDark,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.lock_reset_rounded, size: 18),
                          label: const Text(
                            'Forgot Password?',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),

                    SizedBox(
                      height: 50,
                      child: ElevatedButton(
                        onPressed: _loading ? null : _submit,
                        child: _loading
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: Colors.white,
                                ),
                              )
                            : Text(
                                isDemo
                                    ? 'Continue to EarnZI (${_selectedRole == 'worker' ? 'Worker' : 'Employer'})'
                                    : (_isSignUp ? 'Create Account' : 'Sign In'),
                              ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: () => setState(() => _isSignUp = !_isSignUp),
                      child: Text(
                        _isSignUp
                            ? 'Already have an account? Sign In'
                            : 'New to EarnZI? Create an Account',
                        style: const TextStyle(
                          color: AppColors.primaryDark,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RoleChip extends StatelessWidget {
  final String label;
  final String sub;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _RoleChip({
    required this.label,
    required this.sub,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.primarySoft : AppColors.background,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Column(
          children: [
            Icon(
              icon,
              color: selected ? AppColors.primary : AppColors.textSecondary,
              size: 22,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13.5,
                color: selected ? AppColors.primaryDark : AppColors.textPrimary,
              ),
            ),
            Text(
              sub,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
