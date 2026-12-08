import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('centerMainWindow', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() {
      messenger.setMockMethodCallHandler(RunnerWindowChannel.channel, null);
    });

    test('ממתין לתוצאת המרכוז של ה-runner', () async {
      final invoked = Completer<MethodCall>();
      final result = Completer<void>();
      messenger.setMockMethodCallHandler(RunnerWindowChannel.channel, (
        call,
      ) async {
        invoked.complete(call);
        await result.future;
        return null;
      });
      var completed = false;
      final centering = const RunnerWindowChannel().centerMainWindow().then(
        (_) => completed = true,
      );
      final call = await invoked.future;
      expect(call.method, 'centerMainWindow');
      expect(call.arguments, isNull);
      expect(completed, isFalse);
      result.complete();
      await centering;
      expect(completed, isTrue);
    });

    test('כשל נייטיבי מגיע לקורא', () async {
      messenger.setMockMethodCallHandler(RunnerWindowChannel.channel, (
        call,
      ) async {
        throw PlatformException(code: 'centerMainWindowFailed');
      });
      await expectLater(
        const RunnerWindowChannel().centerMainWindow(),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'centerMainWindowFailed',
          ),
        ),
      );
    });
  });

  group('dragOutToSystem', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    Map<String, Object?> reply = const {};

    setUp(() {
      RunnerWindowChannel.debugSupportedOverride = true;
      calls.clear();
      messenger.setMockMethodCallHandler(RunnerWindowChannel.channel, (
        call,
      ) async {
        calls.add(call);
        return reply;
      });
    });

    tearDown(() {
      RunnerWindowChannel.debugSupportedOverride = null;
      messenger.setMockMethodCallHandler(RunnerWindowChannel.channel, null);
    });

    test('גרירת OLE מסומנת, ובלעדיה הארגומנטים כמו קודם', () async {
      reply = const {'ran': true};
      const channel = RunnerWindowChannel();
      await channel.dragOutToSystem(selfHwnd: 7, withHwnd: true, ole: true);
      await channel.dragOutToSystem(selfHwnd: 7, withHwnd: true);
      await channel.dragOutToSystem();

      expect(calls[0].arguments, {
        'ole': true,
        'withHwnd': true,
        'selfHwnd': 7,
      });
      expect(calls[1].arguments, {'selfHwnd': 7});
      expect(calls[2].arguments, isNull);
    });

    test('runner ישן בלי moveLoop: לולאת ההזזה רצה כש-ran', () async {
      const channel = RunnerWindowChannel();
      reply = const {'ran': true, 'atTaskbarEdge': true};
      final ran = await channel.dragOutToSystem();
      reply = const {'ran': false};
      final notRan = await channel.dragOutToSystem();

      expect(ran!.moveLoop, isTrue);
      expect(ran.atTaskbarEdge, isTrue);
      expect(notRan!.moveLoop, isFalse);
    });

    test('שחרור OLE: moveLoop=false ו-atTaskbarEdge=false', () async {
      reply = const {'ran': true, 'moveLoop': false, 'atTaskbarEdge': false};
      final outcome = await const RunnerWindowChannel().dragOutToSystem(
        ole: true,
      );

      expect(outcome!.ran, isTrue);
      expect(outcome.moveLoop, isFalse);
      expect(outcome.atTaskbarEdge, isFalse);
      expect(outcome.inWorkArea, isTrue);
    });
  });

  group('canTransfer', () {
    test('כרטיסיית כלי ניתנת להעברה', () {
      expect(
        RunnerWindowChannel.canTransfer(
          ToolTab(toolId: 'acronyms', title: 'ראשי תיבות'),
        ),
        isTrue,
      );
    });

    test('כרטיסיה שאינה שורדת סריאליזציה נחסמת ואינה זורקת', () {
      // ⚠️ זו ההגנה מפני אובדן: בלעדיה כרטיסיה שלא ניתנת לשחזור הייתה
      // נעלמת מהחלון המקורי ולא נפתחת בחדש.
      expect(RunnerWindowChannel.canTransfer(_UnserializableTab()), isFalse);
    });

    test('טאב מפוצל שאיבד חלונית נחסם — "לא זרק" אינו "נאמן"', () {
      // ⚠️ `decodeCombinedTab` בולע חלונית שנכשלה ומחזיר את השורדת. זו
      // התנהגות נכונה בשחזור מדיסק — עדיף חצי ספר מכלום — ואובדן מידע
      // בהעברה, כי הכרטיסיה כבר נמחקת מהמקור. הבדיקה הקודמת בדקה רק
      // שהסריאליזציה אינה זורקת, ולכן פיצול חצי היה עובר אותה.
      final half = CombinedTab(
        rightTab: ToolTab(toolId: 'acronyms', title: 'ראשי תיבות'),
        leftTab: _UnserializableTab(),
      );
      expect(RunnerWindowChannel.canTransfer(half), isFalse);
    });

    test('טאב מפוצל ששתי חלוניותיו שורדות עובר', () {
      final whole = CombinedTab(
        rightTab: ToolTab(toolId: 'acronyms', title: 'ראשי תיבות'),
        leftTab: ToolTab(toolId: 'gematria', title: 'גימטריה'),
      );
      expect(RunnerWindowChannel.canTransfer(whole), isTrue);
    });
  });
}

/// כרטיסיה שה-JSON שלה אינו ניתן לשחזור — `type` שאינו מוכר ל-
/// `OpenedTab.fromJson`.
class _UnserializableTab extends OpenedTab {
  _UnserializableTab() : super('כרטיסיה שבורה');

  @override
  Map<String, dynamic> toJson() => {'type': 'DefinitelyNotATabType'};

  @override
  OpenedTab clone() => _UnserializableTab();
}
