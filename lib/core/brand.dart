import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'tenant_service.dart';

/// Product name shown before a company is chosen.
const String appName = 'Jewellery Ledger';

/// The company's logo: the one its admin uploaded, else one from the directory, else the app logo.
class ClientLogo extends StatelessWidget {
  final ClientInfo? client;
  final double width;

  const ClientLogo({super.key, this.client, required this.width});

  @override
  Widget build(BuildContext context) {
    final appLogo = Image.asset('assets/images/app_logo.png', width: width, height: width, fit: BoxFit.contain);
    if (client == null) return appLogo;
    final tenant = Get.find<TenantService>();
    return Obx(() {
      final uploaded = tenant.logo.value;
      if (uploaded != null) {
        return Image.memory(uploaded, width: width, height: width, fit: BoxFit.contain, gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) => appLogo);
      }
      final logoUrl = client!.logoUrl;
      if (logoUrl == null || logoUrl.isEmpty) return appLogo;
      return Image.network(logoUrl, width: width, height: width, fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) => appLogo);
    });
  }
}
