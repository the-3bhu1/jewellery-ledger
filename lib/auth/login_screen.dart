import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../core/brand.dart';
import '../core/tenant_service.dart';
import '../home_page.dart';

class LoginScreen extends StatefulWidget {
  /// Shown above the form, e.g. why the user was signed out.
  final String? message;

  const LoginScreen({this.message, super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _loginController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _isLoading = false;
  bool _obscurePassword = true;
  String? _error;

  @override
  void dispose() {
    _loginController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  static const _unreachable = "Can't reach the server. Check the internet connection, or try mobile data.";

  Future<void> _signIn() async {
    if (_loginController.text.trim().isEmpty || _passwordController.text.isEmpty) {
      setState(() => _error = 'Enter your username and password');
      return;
    }
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      await Get.find<TenantService>().signIn(_loginController.text, _passwordController.text);
      Get.offAll(() => const HomePage());
    } on FirebaseAuthException catch (e) {
      setState(() => _error = switch (e.code) {
            'invalid-credential' || 'wrong-password' || 'user-not-found' || 'invalid-email' =>
              'Wrong username or password',
            'user-disabled' => 'This account has been disabled',
            'too-many-requests' => 'Too many attempts. Wait a few minutes and try again.',
            'network-request-failed' => 'No internet connection',
            _ => 'Sign in failed: ${e.message}',
          });
    } on AccessDeniedException catch (e) {
      setState(() => _error = e.message);
    } on TimeoutException {
      setState(() => _error = _unreachable);
    } on FirebaseException catch (e) {
      setState(() => _error = e.code == 'unavailable' ? _unreachable : 'Sign in failed: ${e.message}');
    } catch (e) {
      setState(() => _error = 'Sign in failed: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _forgotPassword() async {
    final login = _loginController.text.trim();
    if (!TenantService.isRealEmail(login)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ask your admin to reset your password, or enter your email address above.')),
      );
      return;
    }
    try {
      await Get.find<TenantService>().auth.sendPasswordResetEmail(email: login);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Password reset email sent to $login')),
      );
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Couldn't send reset email: ${e.message}")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tenant = Get.find<TenantService>();
    final width = MediaQuery.of(context).size.width;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClientLogo(client: tenant.client, width: width * 0.4),
                const SizedBox(height: 16),
                Text(tenant.client.name, style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
                const SizedBox(height: 24),
                if (widget.message != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Text(widget.message!, style: const TextStyle(color: Colors.red), textAlign: TextAlign.center),
                  ),
                TextField(
                  controller: _loginController,
                  autocorrect: false,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: 'Username or email',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(7)),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _passwordController,
                  obscureText: _obscurePassword,
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) => _isLoading ? null : _signIn(),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    errorText: _error,
                    errorMaxLines: 3,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(7)),
                    suffixIcon: IconButton(
                      icon: Icon(_obscurePassword ? Icons.visibility : Icons.visibility_off),
                      onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _isLoading ? null : _signIn,
                    child: _isLoading
                        ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Sign in'),
                  ),
                ),
                TextButton(onPressed: _forgotPassword, child: const Text('Forgot password?')),
                const SizedBox(height: 16),
                TextButton(
                  onPressed: _isLoading ? null : tenant.switchCompany,
                  child: Text('Not ${tenant.client.name}? Change company'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
