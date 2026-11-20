import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:otzaria/plugins/view/plugin_tab_page.dart';

void main() {
  group('buildPluginTabWebViewSettings', () {
    test(
      'native console policy and network blockers are set before navigation',
      () {
        final blockers = [
          ContentBlocker(
            trigger: ContentBlockerTrigger(urlFilter: '.*'),
            action: ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
          ),
        ];
        final settings = buildPluginTabWebViewSettings(
          isDevelopment: false,
          contentBlockers: blockers,
        );
        expect(settings.consoleMessageLevels, [
          ConsoleMessageLevel.WARNING,
          ConsoleMessageLevel.ERROR,
        ]);
        expect(settings.contentBlockers, same(blockers));
        expect(settings.allowUniversalAccessFromFileURLs, isFalse);
        expect(
          buildPluginTabWebViewSettings(
            isDevelopment: false,
            consoleMessageLevels: null,
          ).consoleMessageLevels,
          isNull,
        );
      },
    );

    test('זום חסום — צביטת מגע ו-Ctrl+גלגלת (issue #883)', () {
      final settings = buildPluginTabWebViewSettings(isDevelopment: false);
      expect(settings.supportZoom, isFalse);
      expect(settings.pinchZoomEnabled, isFalse);
    });

    for (final platform in TargetPlatform.values) {
      test('מחוות היסטוריה נחסמות רק ב־macOS: $platform (issue #3161)', () {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final settings = buildPluginTabWebViewSettings(isDevelopment: false);
        expect(
          settings.allowsBackForwardNavigationGestures,
          platform != TargetPlatform.macOS,
        );
      });
    }

    test('הגדרות אבטחה ותצוגה נשמרות', () {
      final settings = buildPluginTabWebViewSettings(isDevelopment: false);
      expect(settings.allowFileAccessFromFileURLs, isFalse);
      expect(settings.allowUniversalAccessFromFileURLs, isFalse);
      expect(settings.useShouldOverrideUrlLoading, isTrue);
      expect(settings.useShouldInterceptRequest, isTrue);
      expect(settings.statusBarEnabled, isFalse);
      expect(settings.cacheEnabled, isTrue);
    });

    test('רקע ה-WebView שקוף עד שהדף נצבע (בלי הבהוב לבן בכהה)', () {
      // ה-WebView אטום ולבן כברירת מחדל ומכסה את רקע הלוח שהמארח מצייר
      // מאחוריו; במצב כהה זה הבהוב לבן בפתיחת תוסף.
      expect(
        buildPluginTabWebViewSettings(
          isDevelopment: false,
        ).transparentBackground,
        isTrue,
      );
      expect(
        buildPluginTabWebViewSettings(
          isDevelopment: true,
        ).transparentBackground,
        isTrue,
      );
    });

    test('התאוששות Android מופעלת עם teardown בטוח בפורק', () {
      final settings = buildPluginTabWebViewSettings(isDevelopment: false);
      expect(settings.useOnRenderProcessGone, isTrue);
    });

    test('מצב פיתוח — ללא קאש ועם inspect', () {
      final settings = buildPluginTabWebViewSettings(isDevelopment: true);
      expect(settings.cacheEnabled, isFalse);
      expect(settings.isInspectable, isTrue);
      expect(settings.supportZoom, isFalse);
      expect(settings.pinchZoomEnabled, isFalse);
    });
  });

  group('pluginTabWebViewGestureRecognizers (פורום 2491)', () {
    // מדמה את המסך במובייל: WebView (platform view) בתוך PageView של
    // הטאבים, שיש בו שני דפים ולכן recognizer אופקי פעיל.
    Future<_RecordingPlatformViewController> pumpWebViewInTabs(
      WidgetTester tester,
      Set<Factory<OneSequenceGestureRecognizer>>? recognizers, {
      PageController? pageController,
    }) async {
      final controller = _RecordingPlatformViewController();
      await tester.pumpWidget(
        MaterialApp(
          home: PageView(
            controller: pageController,
            children: [
              PlatformViewSurface(
                controller: controller,
                hitTestBehavior: PlatformViewHitTestBehavior.opaque,
                gestureRecognizers:
                    recognizers ??
                    const <Factory<OneSequenceGestureRecognizer>>{},
              ),
              const SizedBox.expand(),
            ],
          ),
        ),
      );
      return controller;
    }

    Future<int> movesDeliveredBeforeRelease(
      WidgetTester tester,
      _RecordingPlatformViewController controller,
    ) async {
      final gesture = await tester.startGesture(
        const Offset(400, 400),
        kind: PointerDeviceKind.touch,
      );
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, -20));
      }
      final moves = controller.events.whereType<PointerMoveEvent>().length;
      await gesture.up();
      return moves;
    }

    testWidgets('בלי recognizer — המגע מעוכב עד השחרור (הבאג)', (
      tester,
    ) async {
      final controller = await pumpWebViewInTabs(tester, null);
      expect(await movesDeliveredBeforeRelease(tester, controller), 0);
    });

    testWidgets('במובייל — גרירה אנכית מגיעה לתוסף בזמן אמת', (tester) async {
      final controller = await pumpWebViewInTabs(
        tester,
        pluginTabWebViewGestureRecognizers(isTouchPlatform: true),
      );
      expect(await movesDeliveredBeforeRelease(tester, controller), 10);
    });

    testWidgets('במובייל — החלקה אופקית עדיין מחליפה טאב', (tester) async {
      final pageController = PageController();
      addTearDown(pageController.dispose);
      await pumpWebViewInTabs(
        tester,
        pluginTabWebViewGestureRecognizers(isTouchPlatform: true),
        pageController: pageController,
      );
      await tester.fling(
        find.byType(PageView),
        const Offset(-300, 0),
        1000,
      );
      await tester.pumpAndSettle();
      expect(pageController.page, 1);
    });

    test('בדסקטופ — ללא שינוי', () {
      expect(
        pluginTabWebViewGestureRecognizers(isTouchPlatform: false),
        isNull,
      );
    });
  });

  group('buildPluginTabBody — מחוון טעינה מעל ה-WebView', () {
    setUp(() => _StateProbeState.initCount = 0);

    Future<void> pumpBody(
      WidgetTester tester, {
      required GlobalKey key,
      required bool loading,
      bool creationDelayed = false,
      VoidCallback? onTap,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: buildPluginTabBody(
            webView: _StateProbe(key: key, onTap: onTap),
            loading: loading,
            creationDelayed: creationDelayed,
          ),
        ),
      ),
    );

    testWidgets('מוצג בזמן טעינה ונעלם בסופה בלי לבנות את ה-WebView מחדש', (
      tester,
    ) async {
      final key = GlobalKey<_StateProbeState>();
      await pumpBody(tester, key: key, loading: true);
      final state = key.currentState;
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await pumpBody(tester, key: key, loading: false);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(key.currentState, same(state));
      expect(_StateProbeState.initCount, 1);
      // אין ticker של ספינר מוסתר שממשיך לצייר פריימים.
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('הודעת עיכוב שומרת ניסיון יצירה יחיד ונעלמת בהתאוששות', (
      tester,
    ) async {
      final key = GlobalKey<_StateProbeState>();
      await pumpBody(tester, key: key, loading: true);
      final state = key.currentState;
      await pumpBody(
        tester,
        key: key,
        loading: true,
        creationDelayed: true,
      );
      expect(find.textContaining('הפעלת התוסף מתעכבת'), findsOneWidget);
      expect(find.text('נסה שוב'), findsNothing);
      expect(key.currentState, same(state));
      expect(_StateProbeState.initCount, 1);
      await pumpBody(tester, key: key, loading: true);
      expect(find.textContaining('הפעלת התוסף מתעכבת'), findsNothing);
      expect(key.currentState, same(state));
      await pumpBody(tester, key: key, loading: false);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(_StateProbeState.initCount, 1);
    });

    testWidgets('אחרי ההסתרה הלחיצה במרכז מגיעה ל-WebView', (tester) async {
      var taps = 0;
      final key = GlobalKey<_StateProbeState>();
      await pumpBody(tester, key: key, loading: false, onTap: () => taps++);
      await tester.tapAt(tester.getCenter(find.byKey(key)));
      expect(taps, 1);
    });
  });
}

/// מחליף את ה-WebView בבדיקה וסופר יצירות State.
class _StateProbe extends StatefulWidget {
  const _StateProbe({super.key, this.onTap});
  final VoidCallback? onTap;

  @override
  State<_StateProbe> createState() => _StateProbeState();
}

class _StateProbeState extends State<_StateProbe> {
  static int initCount = 0;

  @override
  void initState() {
    super.initState();
    initCount++;
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: widget.onTap,
    child: const SizedBox.expand(),
  );
}

class _RecordingPlatformViewController extends PlatformViewController {
  final events = <PointerEvent>[];

  @override
  int get viewId => 0;

  @override
  Future<void> dispatchPointerEvent(PointerEvent event) async {
    events.add(event);
  }

  @override
  Future<void> clearFocus() async {}

  @override
  Future<void> dispose() async {}
}
