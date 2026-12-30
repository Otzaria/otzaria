import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/system_motion.dart';

/// winmotion30: "אפקטי הנפשה" ו"משך הצגת הודעות" של Windows. המנוע מעביר
/// ל-Flutter רק ניגודיות גבוהה, ולכן האפליקציה קוראת אותם מה-runner.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('otzaria/system_motion');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Map<String, Object> windows({
    bool animations = true,
    int messageDurationMs = 5000,
  }) => {'animations': animations, 'messageDurationMs': messageDurationMs};

  Future<void> initWith(Map<String, Object> values) async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'read');
      return values;
    });
    await SystemMotion.init(isWindows: true);
  }

  Future<void> platformSends(Map<String, Object> values) =>
      messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('changed', values)),
        (_) {},
      );

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    SystemMotion.debugReset();
  });

  test('אנימציות כבויות ב-Windows: AppMotion מפחית, גם בשינוי חי', () async {
    await initWith(windows(animations: false));
    expect(AppMotion.reducedByPlatform, isTrue);
    expect(AppMotion.controller(const Duration(seconds: 1)), Duration.zero);

    await platformSends(windows());
    expect(AppMotion.reducedByPlatform, isFalse);
    await platformSends(windows(animations: false));
    expect(AppMotion.reducedByPlatform, isTrue);
  });

  test('ברירת המחדל של Windows לא משנה דבר', () async {
    await initWith(windows());
    expect(AppMotion.reducedByPlatform, isFalse);
    expect(
      SystemMotion.messageDuration(const Duration(seconds: 3)),
      const Duration(seconds: 3),
    );
  });

  test('משך הודעות ארוך מברירת המחדל: הודעה לא נסגרת לפניו', () async {
    await initWith(windows(messageDurationMs: 15000));
    expect(
      SystemMotion.messageDuration(const Duration(seconds: 3)),
      const Duration(seconds: 15),
    );
    expect(
      SystemMotion.messageDuration(const Duration(seconds: 30)),
      const Duration(seconds: 30),
    );
    expect(SystemMotion.messageDuration(null), isNull);
  });

  test('לא ב-Windows: לא נשלחת קריאה ושום דבר לא משתנה', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls++;
      return windows(animations: false);
    });
    await SystemMotion.init(isWindows: false);
    expect(calls, 0);
    expect(AppMotion.reducedByPlatform, isFalse);
  });

  testWidgets(
    'SystemMotionScope: MediaQuery.disableAnimations עוקב אחרי Windows בלי '
    'לבנות מחדש את העץ',
    (tester) async {
      await initWith(windows());
      final reads = <bool>[];
      final key = GlobalKey<_ProbeState>();
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(),
          child: SystemMotionScope(
            child: _Probe(key: key, onBuild: reads.add),
          ),
        ),
      );
      final state = key.currentState;
      expect(reads.last, isFalse);

      await platformSends(windows(animations: false));
      await tester.pump();
      expect(reads.last, isTrue);
      expect(key.currentState, same(state));

      await platformSends(windows());
      await tester.pump();
      expect(reads.last, isFalse);
      expect(key.currentState, same(state));
    },
  );

  testWidgets('הפחתה שהמערכת כבר ביקשה נשמרת', (tester) async {
    await initWith(windows());
    final reads = <bool>[];
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: SystemMotionScope(child: _Probe(onBuild: reads.add)),
      ),
    );
    expect(reads.last, isTrue);
  });
}

class _Probe extends StatefulWidget {
  const _Probe({super.key, required this.onBuild});

  final void Function(bool reduced) onBuild;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  Widget build(BuildContext context) {
    widget.onBuild(AppMotion.reduced(context));
    return const SizedBox();
  }
}
