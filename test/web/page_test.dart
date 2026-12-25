import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The page around the app: what a shared link shows, and what is on the screen
/// while the app itself is still loading.
void main() {
  final page = File('web/index.html').readAsStringSync();

  String? meta(String name) =>
      RegExp('<meta (?:property|name)="${RegExp.escape(name)}" content="([^"]+)"').firstMatch(page)?.group(1);

  test('a shared link has a title, words and a picture that is really there', () {
    expect(meta('og:title'), startsWith('Homestretch'));
    expect(meta('og:description'), isNotNull);
    expect(meta('twitter:card'), 'summary_large_image');
    final picture = Uri.parse(meta('og:image') ?? '');
    expect(picture.isScheme('https'), isTrue, reason: 'sites that show links do not follow relative addresses');
    expect(File('web${picture.path}').existsSync(), isTrue);
  });

  test('the page names its language, and says that it is opening until the first frame', () {
    expect(page, contains('<html lang="en">'));
    expect(page, contains('id="opening"'));
    expect(page, contains("addEventListener('flutter-first-frame'"));
    expect(page, contains('<noscript>'));
  });
}
