import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/view/plugin_audio_suspend_script.dart';

void main() {
  group('buildPluginAudioSuspendScript', () {
    test('מוזרק לפני קוד הדף וגם ל-iframes', () {
      final script = buildPluginAudioSuspendScript();
      expect(script.injectionTime, UserScriptInjectionTime.AT_DOCUMENT_START);
      expect(script.forMainFrameOnly, isFalse);
    });

    test('עוקב אחרי שני שמות הבנאי ומשהה/מחדש לפי נראות המסמך', () {
      final source = buildPluginAudioSuspendScript().source;
      expect(source, contains("'AudioContext'"));
      expect(source, contains("'webkitAudioContext'"));
      expect(source, contains("'visibilitychange'"));
      expect(source, contains('ctx.suspend()'));
      expect(source, contains('ctx.resume()'));
    });

    test('מחדש רק הקשרים שהוא עצמו השהה, ומוזרק פעם אחת בלבד', () {
      final source = buildPluginAudioSuspendScript().source;
      expect(source, contains('held.add(ctx)'));
      expect(source, contains('held.clear()'));
      expect(source, contains('__otzariaAudioSuspend'));
    });
  });
}
