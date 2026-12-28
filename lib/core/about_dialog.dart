import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'brand.dart';
import 'update_check.dart';

/// The app's name and version, with a button to look for an update straight away.
class AboutAppDialog extends StatefulWidget {
  const AboutAppDialog({super.key});

  @override
  State<AboutAppDialog> createState() => _AboutAppDialogState();
}

class _AboutAppDialogState extends State<AboutAppDialog> {
  final Future<PackageInfo> _info = PackageInfo.fromPlatform();
  bool _checking = false;
  String? _message;

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _message = null;
    });
    String? message;
    try {
      if (!await checkForUpdateNow(context)) message = 'You have the latest version.';
    } catch (e) {
      debugPrint('Update check failed: $e');
      message = "Couldn't check for updates. Check your internet connection and try again.";
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _message = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text(appName),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FutureBuilder<PackageInfo>(
            future: _info,
            builder: (context, snapshot) {
              final info = snapshot.data;
              return Text(info == null ? 'Version' : 'Version ${info.version} (build ${info.buildNumber})');
            },
          ),
          if (defaultTargetPlatform == TargetPlatform.android) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _checking ? null : _check,
              icon: const Icon(Icons.system_update),
              label: Text(_checking ? 'Checking…' : 'Check for updates'),
            ),
          ],
          if (_message != null) ...[const SizedBox(height: 12), Text(_message!)],
        ],
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))],
    );
  }
}
