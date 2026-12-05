import 'package:fieldwork_app/core/config/app_config.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/auth_provider.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _usernameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _showPassword = false;
  bool _staySignedIn = false;
  bool _loading = false;

  Future<void> _handleLogin() async {
    final username = _usernameCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (username.isEmpty || password.isEmpty) {
      _showAlert('Please enter your username and password.');
      return;
    }
    setState(() => _loading = true);
    try {
      await ref
          .read(authProvider.notifier)
          .login(username, password, rememberMe: _staySignedIn);
      // Router auto-redirects on auth state change
    } catch (e) {
      final msg = _extractError(e);
      _showAlert(msg);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _extractError(Object e) {
    if (e is DioException && e.response?.data is Map) {
      final data = e.response!.data as Map;
      if (data.containsKey('non_field_errors')) {
        return (data['non_field_errors'] as List).first.toString();
      }
      if (data.containsKey('detail')) {
        return data['detail'].toString();
      }
    }
    final str = e.toString();
    if (str.contains('non_field_errors')) return 'Invalid credentials.';
    if (str.contains('detail')) return 'Login failed. Check your credentials.';
    return 'Login failed. Server error or invalid credentials.';
  }

  void _showAlert(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: AppColors.danger),
    );
  }

  @override
  void dispose() {
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          // Decorative circles
          Positioned(
            top: -size.height * 0.15,
            right: -size.width * 0.2,
            child: _circle(size.width * 0.9,
                AppColors.primary.withValues(alpha: 0.08)),
          ),
          Positioned(
            bottom: -size.height * 0.1,
            left: -size.width * 0.3,
            child: _circle(size.width * 0.8,
                AppColors.secondary.withValues(alpha: 0.06)),
          ),

          SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  const SizedBox(height: 24),
                  // Card
                  Container(
                    constraints: const BoxConstraints(maxWidth: 480),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 24,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      children: [
                        // Logo
                        SizedBox(
                          child: Image.asset(
                            AppConfig.logoAsset,
                            width: 240,
                            height: 72,
                            fit: BoxFit.contain,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(AppConfig.appName,
                            style: TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.w900,
                                color: AppColors.black,
                                letterSpacing: 0.3)),
                        const SizedBox(height: 6),
                        const Text('Healthcare Professional Portal',
                            style: TextStyle(
                                fontSize: 13,
                                color: AppColors.textSecondary,
                                letterSpacing: 1)),
                        const SizedBox(height: 24),

                        // Badge
                        Container(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: const Column(
                            children: [
                              Icon(Icons.shield_outlined,
                                  size: 32, color: AppColors.primary),
                              SizedBox(height: 8),
                              Text('SECURE LOGIN',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.primary,
                                      letterSpacing: 1.5)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 28),
                        const Text('Welcome Back',
                            style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                color: AppColors.text)),
                        const SizedBox(height: 24),

                        // Username field
                        _buildField(
                          label: 'Username or Email',
                          ctrl: _usernameCtrl,
                          hint: 'Enter your username',
                          prefix: Icons.person_outline,
                        ),
                        const SizedBox(height: 16),

                        // Password field
                        _buildField(
                          label: 'Password',
                          ctrl: _passwordCtrl,
                          hint: '••••••••',
                          prefix: Icons.lock_outline,
                          obscure: !_showPassword,
                          suffix: IconButton(
                            onPressed: () =>
                                setState(() => _showPassword = !_showPassword),
                            icon: Icon(
                              _showPassword
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                              color: AppColors.gray,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Stay signed in
                        GestureDetector(
                          onTap: () =>
                              setState(() => _staySignedIn = !_staySignedIn),
                          child: Row(
                            children: [
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                width: 20,
                                height: 20,
                                decoration: BoxDecoration(
                                  color: _staySignedIn
                                      ? AppColors.primary
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(
                                      color: _staySignedIn
                                          ? AppColors.primary
                                          : AppColors.grayMedium),
                                ),
                                child: _staySignedIn
                                    ? const Icon(Icons.check,
                                        size: 14, color: Colors.white)
                                    : null,
                              ),
                              const SizedBox(width: 10),
                              const Text('Keep me signed in',
                                  style: TextStyle(
                                      fontSize: 13, color: AppColors.text)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),

                        // Sign In button
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: _loading ? null : _handleLogin,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12)),
                              elevation: 0,
                            ),
                            child: _loading
                                ? const SizedBox(
                                    height: 20,
                                    width: 20,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white),
                                  )
                                : const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text('Sign In',
                                          style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700)),
                                      SizedBox(width: 8),
                                      Icon(Icons.arrow_forward,
                                          color: Colors.white, size: 18),
                                    ],
                                  ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        const Text('Need help accessing your account?',
                            style: TextStyle(
                                fontSize: 13, color: AppColors.textSecondary)),
                        const SizedBox(height: 4),
                        const Text('Contact Admin Support',
                            style: TextStyle(
                                fontSize: 13,
                                color: AppColors.primary,
                                fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),

                  const SizedBox(height: 24),
                  const Text('EMPOWERING PHARMACEUTICAL EXCELLENCE',
                      style: TextStyle(
                          fontSize: 10,
                          color: AppColors.gray,
                          letterSpacing: 1.2,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                              color: AppColors.success,
                              shape: BoxShape.circle)),
                      const SizedBox(width: 6),
                      const Text('Server Operational',
                          style: TextStyle(
                              fontSize: 11, color: AppColors.textSecondary)),
                      const Text('  |  ',
                          style: TextStyle(color: AppColors.grayMedium)),
                      const Text('v4.2.1 Stable Build',
                          style: TextStyle(
                              fontSize: 11, color: AppColors.textSecondary)),
                    ],
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildField({
    required String label,
    required TextEditingController ctrl,
    required String hint,
    required IconData prefix,
    bool obscure = false,
    Widget? suffix,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.text)),
        const SizedBox(height: 6),
        TextField(
          controller: ctrl,
          obscureText: obscure,
          autocorrect: false,
          enableSuggestions: false,
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: AppColors.textSecondary),
            prefixIcon: Icon(prefix, color: AppColors.textSecondary, size: 20),
            suffixIcon: suffix,
            filled: true,
            fillColor: AppColors.grayLight,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AppColors.border)),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AppColors.border)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide:
                    const BorderSide(color: AppColors.primary, width: 1.5)),
          ),
          onSubmitted: (_) => _handleLogin(),
        ),
      ],
    );
  }

  Widget _circle(double size, Color color) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );
}
