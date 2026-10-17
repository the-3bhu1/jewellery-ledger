import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// Offers a newer APK if the platform project lists one (set with tools/onboard_client/set_app_version.js).
/// Builds below `minBuild` get a dialog that can't be dismissed.
Future<void> checkForUpdate(BuildContext context) async {
  if (!Platform.isAndroid) return;
  try {
    final doc = await FirebaseFirestore.instance.collection('appConfig').doc('android').get();
    final data = doc.data();
    if (data == null) return;

    final info = await PackageInfo.fromPlatform();
    final currentBuild = int.tryParse(info.buildNumber) ?? 0;
    final latestBuild = (data['latestBuild'] as num?)?.toInt() ?? 0;
    final minBuild = (data['minBuild'] as num?)?.toInt() ?? 0;
    final apkUrl = data['apkUrl'] as String?;
    if (apkUrl == null || currentBuild >= latestBuild) return;

    final isRequired = currentBuild < minBuild;
    final notes = data['notes'] as String?;
    if (!context.mounted) return;
    await showDialog(
      context: context,
      barrierDismissible: !isRequired,
      builder: (context) => PopScope(
        canPop: !isRequired,
        child: AlertDialog(
          title: Text(isRequired ? 'Update required' : 'Update available'),
          content: Text([
            'Version ${data['latestVersion'] ?? latestBuild} is available (you have ${info.version}).',
            if (isRequired) 'Please update to keep using the app.',
            if (notes != null && notes.isNotEmpty) '\n$notes',
          ].join('\n')),
          actions: [
            if (!isRequired) TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Later')),
            FilledButton(
              onPressed: () => launchUrl(Uri.parse(apkUrl), mode: LaunchMode.externalApplication),
              child: const Text('Download'),
            ),
          ],
        ),
      ),
    );
  } catch (_) {
    // Offline or not configured: never block the app over an update check.
  }
}
