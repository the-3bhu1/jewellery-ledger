import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komarla_jewellers/core/about_dialog.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Sends every request to a local stand-in for GitHub.
class _LocalClient implements HttpClient {
  final HttpClient _inner;
  final int _port;
  _LocalClient(this._inner, this._port);

  @override
  set connectionTimeout(Duration? value) => _inner.connectionTimeout = value;
  @override
  Future<HttpClientRequest> getUrl(Uri url) => _inner.getUrl(Uri.parse('http://127.0.0.1:$_port/'));
  @override
  void close({bool force = false}) => _inner.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LocalOverrides extends HttpOverrides {
  final int port;
  _LocalOverrides(this.port);
  @override
  HttpClient createHttpClient(SecurityContext? context) => _LocalClient(super.createHttpClient(context), port);
}

void main() {
  Future<void> check(WidgetTester tester, {required int status, required String tag}) async {
    PackageInfo.setMockInitialValues(
        appName: '', packageName: '', version: '2.0.2', buildNumber: '4', buildSignature: '');
    await tester.runAsync(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        request.response
          ..statusCode = status
          ..write(jsonEncode({
            'tag_name': tag,
            'assets': [
              {'name': 'app-release.apk', 'browser_download_url': 'https://example.com/app-release.apk'}
            ],
          }))
          ..close();
      });
      final previous = HttpOverrides.current;
      HttpOverrides.global = _LocalOverrides(server.port);
      try {
        await tester.pumpWidget(const MaterialApp(home: AboutAppDialog()));
        await tester.pump();
        expect(find.text('Version 2.0.2 (build 4)'), findsOneWidget);
        await tester.tap(find.text('Check for updates'));
        await tester.pump();
        expect(find.text('Checking…'), findsOneWidget);
        await Future<void>.delayed(const Duration(milliseconds: 500));
      } finally {
        HttpOverrides.global = previous;
        await server.close(force: true);
      }
    });
    await tester.pumpAndSettle();
  }

  testWidgets('says when this is the latest version', (tester) async {
    await check(tester, status: 200, tag: 'v2.0.2+4');
    expect(find.text('You have the latest version.'), findsOneWidget);
    expect(find.text('Check for updates'), findsOneWidget);
  });

  testWidgets('offers a newer version', (tester) async {
    await check(tester, status: 200, tag: 'v2.0.3+5');
    expect(find.text('Update available'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    // The check was started outside the test's fake clock, so it also finishes there.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('Check for updates'), findsOneWidget);
  });

  testWidgets("says when GitHub can't be reached", (tester) async {
    await check(tester, status: 500, tag: '');
    expect(find.textContaining("Couldn't check for updates"), findsOneWidget);
  });
}
