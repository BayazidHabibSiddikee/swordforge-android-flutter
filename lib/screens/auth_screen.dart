import 'package:flutter/material.dart';
import '../services/auth_service.dart';
import '../theme/theme.dart';

/// Auth screen with Sign In and Sign Up tabs.
///
/// State-management fix (Problem A):
///   A [TabController] listener drives [setState] so the form body, button
///   label, and "Forgot Password?" link always reflect the active tab.
///   Previously the build method read [_tabController.index] without
///   listening, so switching tabs left the wrong form displayed.
///
/// Validation (Problems B/D):
///   Local validation runs before any network call:
///     • email regex (not just @-contains check)
///     • password length ≥ 6
///     • password-match for signup
///   Server errors are mapped to precise messages by [AuthService.errorMessage].
///
/// Security (Problem E):
///   • Password is never logged (no debugPrint of password values)
///   • Passed to the service as-is — only trimming happens on email
///   • Firebase Auth communicates over HTTPS
///   • Tokens are managed entirely by Firebase SDK; we never inspect them
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _confirmPassCtrl = TextEditingController();

  bool _isLoading = false;
  String? _errorMessage;
  bool _obscurePassword = true;
  bool _obscureConfirm = true;

  // Tracks the current tab index so the build method always has fresh state.
  int _tabIndex = 0;

  bool get _isSignIn => _tabIndex == 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(_onTabChanged);
  }

  void _onTabChanged() {
    // Only rebuild on index changes, not mid-swipe animation events.
    if (_tabController.indexIsChanging) return;
    if (_tabIndex == _tabController.index) return;
    setState(() {
      _tabIndex = _tabController.index;
      // Clear errors and field values when switching tabs so the user
      // starts fresh and validation messages from the previous tab don't linger.
      _errorMessage = null;
      _formKey.currentState?.reset();
      _emailCtrl.clear();
      _passCtrl.clear();
      _confirmPassCtrl.clear();
    });
  }

  @override
  void dispose() {
    _tabController
      ..removeListener(_onTabChanged)
      ..dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _confirmPassCtrl.dispose();
    super.dispose();
  }

  // ─── Actions ──────────────────────────────────────────────────────────────

  Future<void> _handleSignUp() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    _setLoading(true);
    try {
      await AuthService().signUp(
        email: _emailCtrl.text.trim(),
        password: _passCtrl.text, // NOT trimmed — passwords allow spaces
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Account created! Check your email to verify.'),
          backgroundColor: OneDarkColors.green,
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      _setError(e);
    } finally {
      _setLoading(false);
    }
  }

  Future<void> _handleSignIn() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    _setLoading(true);
    try {
      await AuthService().signIn(
        email: _emailCtrl.text.trim(),
        password: _passCtrl.text, // NOT trimmed
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      _setError(e);
    } finally {
      _setLoading(false);
    }
  }

  Future<void> _handleGoogleSignIn() async {
    _setLoading(true);
    setState(() => _errorMessage = null);
    try {
      final cred = await AuthService().signInWithGoogle();
      if (cred == null) return; // cancelled
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      _setError(e);
    } finally {
      _setLoading(false);
    }
  }

  Future<void> _handleForgotPassword() async {
    final email = _emailCtrl.text.trim();
    if (email.isEmpty || !_isValidEmail(email)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Enter a valid email address first'),
          backgroundColor: OneDarkColors.red,
        ),
      );
      return;
    }
    _setLoading(true);
    try {
      await AuthService().sendPasswordResetEmail(email);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Password reset email sent!'),
          backgroundColor: OneDarkColors.green,
        ),
      );
    } catch (e) {
      _setError(e);
    } finally {
      _setLoading(false);
    }
  }

  // ─── Helpers ──────────────────────────────────────────────────────────────

  void _setLoading(bool loading) {
    if (!mounted) return;
    setState(() => _isLoading = loading);
  }

  void _setError(Object e) {
    if (!mounted) return;
    setState(() => _errorMessage = AuthService.errorMessage(e));
  }

  static bool _isValidEmail(String email) {
    // RFC-5322–lite: must contain @ with at least one character on each side
    // and a dot after the @.
    return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email);
  }

  // ─── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OneDarkColors.bg,
      appBar: AppBar(
        title: Text(
          'SwordForge Account',
          style: TextStyle(color: OneDarkColors.fg, fontSize: 16),
        ),
        backgroundColor: OneDarkColors.bgDark,
        foregroundColor: OneDarkColors.fg,
        iconTheme: IconThemeData(color: OneDarkColors.fg),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: OneDarkColors.cyan,
          labelColor: OneDarkColors.cyan,
          unselectedLabelColor: OneDarkColors.fgDim,
          tabs: const [
            Tab(text: 'Sign In'),
            Tab(text: 'Sign Up'),
          ],
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                const SizedBox(height: 16),
                Icon(
                  Icons.shield_outlined,
                  size: 64,
                  color: OneDarkColors.cyan,
                ),
                const SizedBox(height: 16),
                Text(
                  _isSignIn ? 'Welcome Back' : 'Create an Account',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: OneDarkColors.fg,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _isSignIn
                      ? 'Sign in to sync your preferences and files.'
                      : 'Join SwordForge to enable cloud sync and backup.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: OneDarkColors.fgDim,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 32),

                // Error banner
                if (_errorMessage != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: OneDarkColors.red.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: OneDarkColors.red.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.error_outline,
                          color: OneDarkColors.red,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _errorMessage!,
                            style: TextStyle(color: OneDarkColors.red),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // Email
                _EmailField(controller: _emailCtrl, validator: _validateEmail),
                const SizedBox(height: 16),

                // Password
                _PasswordField(
                  controller: _passCtrl,
                  label: 'Password',
                  obscure: _obscurePassword,
                  onToggle: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                  validator: _validatePassword,
                ),

                // Confirm Password — only on Sign Up tab
                if (!_isSignIn) ...[
                  const SizedBox(height: 16),
                  _PasswordField(
                    controller: _confirmPassCtrl,
                    label: 'Confirm Password',
                    obscure: _obscureConfirm,
                    onToggle: () =>
                        setState(() => _obscureConfirm = !_obscureConfirm),
                    validator: (v) {
                      if (v == null || v.isEmpty) {
                        return 'Please confirm your password';
                      }
                      if (v != _passCtrl.text) return 'Passwords do not match';
                      return null;
                    },
                  ),
                ],

                const SizedBox(height: 24),

                // ── OR divider ──
                Row(
                  children: [
                    Expanded(child: Divider(color: OneDarkColors.dim)),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        'or',
                        style: TextStyle(
                          color: OneDarkColors.fgDim,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    Expanded(child: Divider(color: OneDarkColors.dim)),
                  ],
                ),
                const SizedBox(height: 16),

                // Google sign-in button
                OutlinedButton.icon(
                  onPressed: _isLoading ? null : _handleGoogleSignIn,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    side: BorderSide(color: OneDarkColors.dim),
                    foregroundColor: OneDarkColors.fg,
                  ),
                  icon: const Icon(Icons.g_mobiledata, size: 26),
                  label: const Text(
                    'Continue with Google',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                  ),
                ),
                const SizedBox(height: 16),

                // Submit button
                FilledButton(
                  onPressed: _isLoading
                      ? null
                      : (_isSignIn ? _handleSignIn : _handleSignUp),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    backgroundColor: OneDarkColors.cyan,
                    foregroundColor: OneDarkColors.bg,
                  ),
                  child: _isLoading
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          _isSignIn ? 'Sign In' : 'Create Account',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),

                const SizedBox(height: 16),

                // Forgot Password — only on Sign In tab
                if (_isSignIn)
                  TextButton(
                    onPressed: _isLoading ? null : _handleForgotPassword,
                    child: Text(
                      'Forgot Password?',
                      style: TextStyle(color: OneDarkColors.cyan),
                    ),
                  ),

                const SizedBox(height: 32),

                Text(
                  'Your files stay on device.\n'
                  'An account enables cloud sync, backup, and enhanced DOCX viewing.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: OneDarkColors.fgDim, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ─── Validators ───────────────────────────────────────────────────────────

  String? _validateEmail(String? v) {
    if (v == null || v.trim().isEmpty) return 'Enter your email address';
    if (!_isValidEmail(v.trim())) {
      return 'Enter a valid email (e.g. you@example.com)';
    }
    return null;
  }

  String? _validatePassword(String? v) {
    if (v == null || v.isEmpty) return 'Enter your password';
    if (v.length < 6) return 'Password must be at least 6 characters';
    return null;
  }
}

// ─── Reusable field widgets ─────────────────────────────────────────────────

class _EmailField extends StatelessWidget {
  final TextEditingController controller;
  final FormFieldValidator<String>? validator;

  const _EmailField({required this.controller, this.validator});

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: TextInputType.emailAddress,
      textInputAction: TextInputAction.next,
      autocorrect: false,
      enableSuggestions: false,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      style: TextStyle(color: OneDarkColors.fg),
      decoration: InputDecoration(
        labelText: 'Email',
        labelStyle: TextStyle(color: OneDarkColors.fgDim),
        prefixIcon: Icon(Icons.email_outlined, color: OneDarkColors.cyan),
        border: const OutlineInputBorder(),
        enabledBorder: OutlineInputBorder(
          borderSide: BorderSide(color: OneDarkColors.dim),
        ),
        focusedBorder: OutlineInputBorder(
          borderSide: BorderSide(color: OneDarkColors.cyan),
        ),
        errorBorder: OutlineInputBorder(
          borderSide: BorderSide(color: OneDarkColors.red),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderSide: BorderSide(color: OneDarkColors.red),
        ),
      ),
      validator: validator,
    );
  }
}

class _PasswordField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final bool obscure;
  final VoidCallback onToggle;
  final FormFieldValidator<String>? validator;

  const _PasswordField({
    required this.controller,
    required this.label,
    required this.obscure,
    required this.onToggle,
    this.validator,
  });

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      obscureText: obscure,
      textInputAction: TextInputAction.done,
      enableSuggestions: false,
      autocorrect: false,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      style: TextStyle(color: OneDarkColors.fg),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: OneDarkColors.fgDim),
        prefixIcon: Icon(Icons.lock_outline, color: OneDarkColors.cyan),
        suffixIcon: IconButton(
          tooltip: obscure ? 'Show password' : 'Hide password',
          icon: Icon(
            obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined,
            color: OneDarkColors.fgDim,
          ),
          onPressed: onToggle,
        ),
        border: const OutlineInputBorder(),
        enabledBorder: OutlineInputBorder(
          borderSide: BorderSide(color: OneDarkColors.dim),
        ),
        focusedBorder: OutlineInputBorder(
          borderSide: BorderSide(color: OneDarkColors.cyan),
        ),
        errorBorder: OutlineInputBorder(
          borderSide: BorderSide(color: OneDarkColors.red),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderSide: BorderSide(color: OneDarkColors.red),
        ),
      ),
      validator: validator,
    );
  }
}
