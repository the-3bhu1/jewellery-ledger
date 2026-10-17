import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../core/brand.dart';
import '../core/tenant_service.dart';

/// Admin-only: choose or remove the company logo shown on the splash, login and home screens.
class CompanyLogoDialog extends StatefulWidget {
  const CompanyLogoDialog({super.key});

  @override
  State<CompanyLogoDialog> createState() => _CompanyLogoDialogState();
}

class _CompanyLogoDialogState extends State<CompanyLogoDialog> {
  final TenantService _tenant = Get.find<TenantService>();
  bool _isSaving = false;
  String? _error;

  Future<void> _choose() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    await _save(() async => compute(_prepareLogo, await picked.readAsBytes()));
  }

  Future<void> _remove() => _save(() async => null);

  Future<void> _save(Future<Uint8List?> Function() getBytes) async {
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await _tenant.setLogo(await getBytes());
    } catch (e) {
      if (mounted) setState(() => _error = "Couldn't save the logo: $e");
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Company logo'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClientLogo(client: _tenant.client, width: 140),
          const SizedBox(height: 12),
          const Text('Shown on the start, login and home screens for everyone in your company.',
              textAlign: TextAlign.center),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          if (_isSaving) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
        ],
      ),
      actions: [
        Obx(() => _tenant.logo.value == null
            ? const SizedBox.shrink()
            : TextButton(onPressed: _isSaving ? null : _remove, child: const Text('Use default'))),
        TextButton(onPressed: _isSaving ? null : _choose, child: const Text('Choose image')),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
      ],
    );
  }
}

/// Runs in a background isolate: shrinks the logo to at most 512px so it fits easily in Firestore.
/// Keeps PNG (and its transparency) unless that would be too large.
Uint8List _prepareLogo(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw Exception('Unsupported image format');
  var image = img.bakeOrientation(decoded);
  if (image.width > 512 || image.height > 512) {
    image = image.width >= image.height ? img.copyResize(image, width: 512) : img.copyResize(image, height: 512);
  }
  final png = img.encodePng(image, level: 9);
  return png.length <= 700 * 1024 ? png : img.encodeJpg(image, quality: 85);
}
