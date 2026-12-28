import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

const _latestReleaseUrl = 'https://api.github.com/repos/the-3bhu1/jewellery-ledger/releases/latest';
const _lastCheckKey = 'updateCheckedOn';
const _networkTimeout = Duration(seconds: 20);

/// A version of the app that can be downloaded.
class AppUpdate {
  final String version;
  final String url;
  final String notes;

  const AppUpdate({required this.version, required this.url, this.notes = ''});

  /// Reads GitHub's "latest release" answer. Null if the release has no APK attached.
  static AppUpdate? fromRelease(Map<String, dynamic> release) {
    for (final asset in (release['assets'] as List? ?? const []).cast<Map<String, dynamic>>()) {
      if ((asset['name'] as String).toLowerCase().endsWith('.apk')) {
        return AppUpdate(
          version: (release['tag_name'] as String).replaceFirst(RegExp('^[vV]'), ''),
          url: asset['browser_download_url'] as String,
          notes: (release['body'] as String? ?? '').trim(),
        );
      }
    }
    return null;
  }

  /// Compares with the installed version. [version] is written like pubspec's: `2.1.0` or
  /// `2.1.0+3`; the build number only matters when the version names are the same.
  bool isNewerThan(String installedVersion, int installedBuild) {
    final match = RegExp(r'^(\d+(?:\.\d+)*)(?:\+(\d+))?$').firstMatch(version);
    if (match == null) return false;
    final theirs = match[1]!.split('.').map(int.parse).toList();
    final ours = installedVersion.split('.').map((part) => int.tryParse(part) ?? 0).toList();
    for (var i = 0; i < theirs.length || i < ours.length; i++) {
      final a = i < theirs.length ? theirs[i] : 0;
      final b = i < ours.length ? ours[i] : 0;
      if (a != b) return a > b;
    }
    return (int.tryParse(match[2] ?? '') ?? 0) > installedBuild;
  }
}

bool _checking = false;

/// Once a day, offers the APK attached to the latest GitHub release if it's newer than this app.
Future<void> checkForDailyUpdate(BuildContext context) async {
  if (!Platform.isAndroid || _checking) return;
  _checking = true;
  try {
    final prefs = await SharedPreferences.getInstance();
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (prefs.getString(_lastCheckKey) == today) return;

    final update = await _fetchLatest();
    final info = await PackageInfo.fromPlatform();
    if (update != null && update.isNewerThan(info.version, int.tryParse(info.buildNumber) ?? 0)) {
      if (!context.mounted) return;
      await _showUpdate(context, update, info.version);
    }
    // Saved last: if the app is closed part-way through an update, it's offered again next time.
    await prefs.setString(_lastCheckKey, today);
  } catch (e) {
    // Offline or GitHub unreachable: try again next time the app is opened.
    debugPrint('Update check failed: $e');
  } finally {
    _checking = false;
  }
}

/// The "Check for updates" button: checks right away, whatever was checked today. Returns false
/// if this is already the latest version. Throws if GitHub can't be reached.
Future<bool> checkForUpdateNow(BuildContext context) async {
  final update = await _fetchLatest();
  final info = await PackageInfo.fromPlatform();
  if (update == null || !update.isNewerThan(info.version, int.tryParse(info.buildNumber) ?? 0)) return false;
  if (!context.mounted) return true;
  _checking = true; // No second popup from the daily check when coming back from the installer
  try {
    await _showUpdate(context, update, info.version);
  } finally {
    _checking = false;
  }
  return true;
}

/// On every launch, blocks builds below `minBuild` in the platform project until they're updated
/// (set with tools/onboard_client/set_app_version.js).
Future<void> checkForRequiredUpdate(BuildContext context) async {
  if (!Platform.isAndroid) return;
  try {
    final data = (await FirebaseFirestore.instance.collection('appConfig').doc('android').get()).data();
    final url = data?['apkUrl'] as String?;
    if (data == null || url == null) return;
    final info = await PackageInfo.fromPlatform();
    final build = int.tryParse(info.buildNumber) ?? 0;
    if (build >= ((data['minBuild'] as num?)?.toInt() ?? 0)) return;
    if (!context.mounted) return;
    await _showUpdate(
      context,
      AppUpdate(
        version: '${data['latestVersion'] ?? data['latestBuild']}',
        url: url,
        notes: data['notes'] as String? ?? '',
      ),
      info.version,
      required: true,
    );
  } catch (_) {
    // Offline or not configured: never block the app over an update check.
  }
}

Future<AppUpdate?> _fetchLatest() async {
  final client = HttpClient()..connectionTimeout = _networkTimeout;
  try {
    return await () async {
      final request = await client.getUrl(Uri.parse(_latestReleaseUrl));
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'app-update-check');
      final response = await request.close();
      if (response.statusCode != 200) throw HttpException('GitHub answered ${response.statusCode}');
      return AppUpdate.fromRelease(jsonDecode(await utf8.decodeStream(response)) as Map<String, dynamic>);
    }()
        .timeout(_networkTimeout);
  } finally {
    client.close(force: true);
  }
}

Future<void> _showUpdate(BuildContext context, AppUpdate update, String installed, {bool required = false}) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _UpdateDialog(update: update, installed: installed, required: required),
    );

class _UpdateDialog extends StatefulWidget {
  final AppUpdate update;
  final String installed;
  final bool required;

  const _UpdateDialog({required this.update, required this.installed, required this.required});

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  final HttpClient _client = HttpClient()..connectionTimeout = _networkTimeout;
  File? _apk; // Set once fully downloaded
  bool _busy = false;
  double? _progress;
  String? _error;

  @override
  void dispose() {
    _client.close(force: true); // Also stops a download in progress
    super.dispose();
  }

  Future<void> _update() async {
    final uri = Uri.parse(widget.update.url);
    if (!uri.path.toLowerCase().endsWith('.apk')) {
      await launchUrl(uri, mode: LaunchMode.externalApplication); // A web page, not the file itself
      return;
    }
    setState(() {
      _busy = true;
      _progress = null;
      _error = null;
    });
    String? error;
    try {
      _apk ??= await _download(uri);
      if (!mounted) return;
      // Android asks once whether this app may install updates.
      if (!await Permission.requestInstallPackages.request().isGranted) {
        error = 'Allow this app to install updates, then tap Install.';
      } else {
        final result = await OpenFilex.open(_apk!.path, type: 'application/vnd.android.package-archive');
        if (result.type != ResultType.done) error = "Couldn't open the installer: ${result.message}";
      }
    } catch (e) {
      debugPrint('Update failed: $e');
      error = _apk == null
          ? "Couldn't download the update. Check your internet connection and try again."
          : "Couldn't open the installer. Try again.";
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<File> _download(Uri uri) async {
    final folder = Directory('${(await getTemporaryDirectory()).path}/update');
    if (await folder.exists()) await folder.delete(recursive: true); // Left over from an earlier update
    await folder.create(recursive: true);
    final file = File('${folder.path}/update.apk');

    final request = await _client.getUrl(uri).timeout(_networkTimeout);
    final response = await request.close().timeout(_networkTimeout);
    if (response.statusCode != 200) throw HttpException('Download answered ${response.statusCode}');
    final sink = file.openWrite();
    var received = 0;
    try {
      await for (final chunk in response.timeout(_networkTimeout)) {
        sink.add(chunk);
        received += chunk.length;
        if (!mounted || response.contentLength <= 0) continue;
        final progress = (received * 100 ~/ response.contentLength) / 100;
        if (progress != _progress) setState(() => _progress = progress); // Not for every tiny chunk
      }
    } finally {
      await sink.close();
    }
    return file;
  }

  @override
  Widget build(BuildContext context) {
    final update = widget.update;
    final percent = _progress == null ? '' : ' ${(_progress! * 100).round()}%';
    return PopScope(
      canPop: !widget.required && !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(widget.required ? 'Update required' : 'Update available'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Version ${update.version.split('+').first} is available (you have ${widget.installed}).'),
            if (widget.required) const Text('Please update to keep using the app.'),
            if (update.notes.isNotEmpty) ...[const SizedBox(height: 12), Text(update.notes)],
            if (_busy && _apk == null) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _progress),
              const SizedBox(height: 6),
              Text('Downloading…$percent'),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
        actions: [
          if (!widget.required)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(_busy && _apk == null ? 'Cancel' : 'Later'),
            ),
          FilledButton(onPressed: _busy ? null : _update, child: Text(_apk == null ? 'Update' : 'Install')),
        ],
      ),
    );
  }
}
