import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:komarla_jewellers/home_page.dart';

import 'auth/company_code_screen.dart';
import 'auth/login_screen.dart';
import 'core/brand.dart';
import 'core/tenant_service.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _fadeAnimation;
  final TenantService _tenant = Get.find<TenantService>();
  bool _hasClient = false;

  @override
  void initState() {
    super.initState();

    // Initialize animation controller for 2-second fade effect
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    );

    // Define fade-in animation from opacity 0 to 1
    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: Curves.easeIn,
      ),
    );

    // Start the animation
    _controller.forward();

    _route();
  }

  /// Opens the company code screen, the login screen, or the app, depending on what this phone remembers.
  Future<void> _route() async {
    final minimumSplash = Future.delayed(const Duration(seconds: 2));
    Widget Function() next;
    try {
      _hasClient = await _tenant.restoreClient();
      if (mounted) setState(() {}); // Show the company's name while the splash finishes
      if (!_hasClient) {
        next = () => const CompanyCodeScreen();
      } else if (_tenant.auth.currentUser != null && await _tenant.loadCurrentUser()) {
        next = () => const HomePage();
      } else {
        if (_tenant.auth.currentUser != null) await _tenant.auth.signOut();
        next = () => const LoginScreen();
      }
    } catch (e) {
      next = _hasClient
          ? () => const LoginScreen(message: "Couldn't check your account. Check your internet connection.")
          : () => const CompanyCodeScreen();
    }
    await minimumSplash;
    Get.off(next);
  }

  @override
  void dispose() {
    _controller.dispose(); // Dispose of the controller
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var width = MediaQuery.of(context).size.width;
    var height = MediaQuery.of(context).size.height;
    return Scaffold(
      body: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Center(
            child: FadeTransition(
              opacity: _fadeAnimation, // Apply fade-in animation to the logo
              child: ClientLogo(client: _hasClient ? _tenant.client : null, width: width * 0.8),
            ),
          ),
          SizedBox(height: height * 0.02),
          FadeTransition(
            opacity: _fadeAnimation, // Apply fade-in animation to the text
            child: Text(
              _hasClient ? _tenant.client.name : appName,
              style: TextStyle(fontSize: width * 0.05),
            ),
          ),
        ],
      ),
    );
  }
}