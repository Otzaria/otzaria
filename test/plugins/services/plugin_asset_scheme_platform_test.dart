import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/services/plugin_asset_scheme.dart';
import 'package:otzaria/plugins/services/plugin_content_security_policy.dart';
import 'package:otzaria/plugins/services/plugin_network_policy.dart';
import 'package:path/path.dart' as p;

/// issue #6809: בווינדוס תוסף עם ממשק נטען מ-`file://`, ולכל דפי `file://`
/// יש origin אחד — כל התוספים חלקו localStorage ו-IndexedDB, ו-`clear()`
/// בתוסף אחד מחק את הנתונים של כולם.
void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  /// ה-origin שבו נטען דף התוסף [pluginId] בפלטפורמה הנוכחית — אותה הכרעה
  /// שבה משתמשים PluginTabPage ומופע הרקע (`pluginEntrypointUri`).
  String entrypointOrigin(String pluginId) {
    final root = p.join('plugins', pluginId);
    final file = p.join(root, 'index.html');
    final uri = pluginAssetSchemeEnabled
        ? pluginAssetUri(
            pluginId: pluginId,
            rootPath: root,
            filePath: file,
            isolatedOrigin: defaultTargetPlatform == TargetPlatform.windows,
          )
        : Uri.file(file);
    return '${uri.scheme}://${uri.host}';
  }

  test('ווינדוס: לכל תוסף עם ממשק origin משלו, לא file://', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final a = entrypointOrigin('com.bookeditor.leaflets');
    final b = entrypointOrigin('com.example.luach');
    expect(a, isNot('file://'));
    expect(b, isNot('file://'));
    expect(a, isNot(b));
  });

  test('Windows preserves existing headless origins and distinguishes IDs', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    const first = 'com.example.tool_one';
    const second = 'com.example.tool-one';
    expect(entrypointOrigin(first), isNot(entrypointOrigin(second)));
    expect(
      pluginAssetOrigin(first),
      'otzaria-plugin://com.example.tool-one',
    );
    expect(entrypointOrigin(first), isNot(pluginAssetOrigin(first)));
  });

  test('ווינדוס: ה-CSP אינו מתיר file: (דף תוסף אחר)', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final csp = buildPluginContentSecurityPolicy(
      pluginId: 'a.plugin',
      policy: PluginNetworkPolicy.none,
      fileServerPort: 1,
    );
    expect(csp.split(' '), isNot(contains('file:')));
    expect(pluginFrameAncestorsDirective('a.plugin'), isNot(contains('file:')));
  });

  test('לינוקס ואנדרואיד נשארים על file://', () {
    for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(pluginAssetSchemeEnabled, isFalse, reason: '$platform');
    }
  });
}
