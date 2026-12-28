import 'package:flutter_test/flutter_test.dart';
import 'package:komarla_jewellers/core/update_check.dart';

void main() {
  bool newer(String version, String installed, int build) =>
      AppUpdate(version: version, url: '').isNewerThan(installed, build);

  test('compares versions number by number', () {
    expect(newer('2.0.1', '2.0.0', 2), isTrue);
    expect(newer('2.10.0', '2.9.0', 2), isTrue);
    expect(newer('2.1', '2.0.9', 2), isTrue);
    expect(newer('2.0.0', '2.0.0', 2), isFalse);
    expect(newer('1.9.9+50', '2.0.0', 2), isFalse);
  });

  test('build number decides when the version is the same', () {
    expect(newer('2.0.0+3', '2.0.0', 2), isTrue);
    expect(newer('2.0.0+2', '2.0.0', 2), isFalse);
  });

  test('ignores tags that are not versions', () => expect(newer('latest', '2.0.0', 2), isFalse));

  test('reads the APK from a GitHub release', () {
    final update = AppUpdate.fromRelease({
      'tag_name': 'v2.1.0+3',
      'body': 'Fixes\n',
      'assets': [
        {'name': 'notes.txt', 'browser_download_url': 'https://example.com/notes.txt'},
        {'name': 'app-release.apk', 'browser_download_url': 'https://example.com/app-release.apk'},
      ],
    })!;
    expect(update.version, '2.1.0+3');
    expect(update.url, 'https://example.com/app-release.apk');
    expect(update.notes, 'Fixes');
    expect(AppUpdate.fromRelease({'tag_name': 'v2.1.0', 'body': null, 'assets': []}), isNull);
  });
}
