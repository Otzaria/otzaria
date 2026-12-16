import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/view/plugin_clipboard_read_script.dart';

void main() {
  group('buildPluginClipboardReadScripts (issue #6988)', () {
    test('Windows: מוזרק לפני קוד הדף, למסגרת הראשית בלבד', () {
      final scripts = buildPluginClipboardReadScripts(TargetPlatform.windows);
      expect(scripts, hasLength(1));
      final script = scripts.single;
      expect(script.injectionTime, UserScriptInjectionTime.AT_DOCUMENT_START);
      // ה-bridge של flutter_inappwebview קיים רק במסגרת הראשית; ב-iframe
      // נשאר המסלול של הדפדפן עם אותו שער הרשאות.
      expect(script.forMainFrameOnly, isTrue);
      expect(script.source, contains("'$pluginClipboardReadTextHandler'"));
      expect(script.source, contains('readText'));
    });

    test('בשאר הפלטפורמות לא מוזרק — שם לא נמדדה הבעיה', () {
      for (final platform in [
        TargetPlatform.linux,
        TargetPlatform.macOS,
        TargetPlatform.android,
        TargetPlatform.iOS,
      ]) {
        expect(buildPluginClipboardReadScripts(platform), isEmpty);
      }
    });
  });
}
