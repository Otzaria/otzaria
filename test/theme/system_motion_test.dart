import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/search/settings_anchor.dart';
import 'package:otzaria/settings/search/settings_search_registry.dart';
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

  testWidgets('הבזק בהגדרות עוקב אחרי כיבוי והפעלה בזמן שהכרטיס פתוח', (
    tester,
  ) async {
    await initWith(windows());
    const cardId = 'system-motion-test';
    await tester.pumpWidget(
      const MaterialApp(
        home: SystemMotionScope(
          child: SettingsAnchor(cardId: cardId, child: SizedBox()),
        ),
      ),
    );
    final scope = tester.element(find.byType(SystemMotionScope));
    final effect = find.descendant(
      of: find.byType(SettingsAnchor),
      matching: find.byType(DecoratedBox),
    );
    Future<void> playFlash() async {
      await SettingsSearchRegistry.instance.scrollAndHighlight(
        cardId,
        within: scope,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    }

    await playFlash();
    expect(effect, findsOneWidget);
    await tester.pumpAndSettle();

    await platformSends(windows(animations: false));
    await tester.pump();
    await playFlash();
    expect(effect, findsNothing);

    await platformSends(windows());
    await tester.pump();
    await playFlash();
    expect(effect, findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('מעבר לשונית עוקב אחרי כיבוי והפעלה בלי להחליף בקר', (
    tester,
  ) async {
    await initWith(windows());
    final controller = AppTabController(length: 3, vsync: tester);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: SystemMotionScope(
          child: Scaffold(
            appBar: AppBar(
              bottom: TabBar(
                controller: controller,
                tabs: const [
                  Tab(text: 'א'),
                  Tab(text: 'ב'),
                  Tab(text: 'ג'),
                ],
              ),
            ),
            body: TabBarView(
              controller: controller,
              children: const [SizedBox(), SizedBox(), SizedBox()],
            ),
          ),
        ),
      ),
    );
    final pages = tester.widget<PageView>(find.byType(PageView)).controller!;

    await tester.tap(find.text('ב'));
    await tester.pump();
    expect(controller.indexIsChanging, isTrue);
    await tester.pumpAndSettle();
    expect(pages.page, closeTo(1, 0.001));

    await platformSends(windows(animations: false));
    await tester.pump();
    await tester.tap(find.text('ג'));
    await tester.pump();
    expect(controller.indexIsChanging, isFalse);
    expect(pages.page, closeTo(2, 0.001));

    await tester.tap(find.text('א'));
    await tester.pump();
    expect(controller.indexIsChanging, isFalse);
    expect(pages.page, closeTo(0, 0.001));

    await platformSends(windows());
    await tester.pump();
    await tester.tap(find.text('ב'));
    await tester.pump();
    expect(controller.indexIsChanging, isTrue);
    await tester.pumpAndSettle();
    expect(pages.page, closeTo(1, 0.001));

    controller.animateTo(2, duration: Duration.zero);
    expect(controller.indexIsChanging, isFalse);
    await tester.pumpAndSettle();
    expect(pages.page, closeTo(2, 0.001));
  });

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
