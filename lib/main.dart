import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:komarla_jewellers/splash_screen.dart';
import 'core/brand.dart';
import 'core/tenant_service.dart';
import 'core/theme.dart';
import 'firebase_options.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The default app is the platform project (directory of clients); each client's own
  // project is connected later by TenantService.
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  Get.put(TenantService(), permanent: true);
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      title: appName,
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: const SplashScreen(),
    );
  }
}
