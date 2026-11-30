import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:otzaria/plugins/view/plugin_tab_page.dart';
import 'package:otzaria/theme/theme_exports.dart';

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
      VoidCallback? onTap,
      VoidCallback? onRetry,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: buildPluginTabBody(
            webView: _StateProbe(key: key, onTap: onTap),
            loading: loading,
            onRetry: onRetry,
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

    testWidgets('אחרי ההסתרה הלחיצה במרכז מגיעה ל-WebView', (tester) async {
      var taps = 0;
      final key = GlobalKey<_StateProbeState>();
      await pumpBody(tester, key: key, loading: false, onTap: () => taps++);
      await tester.tapAt(tester.getCenter(find.byKey(key)));
      expect(taps, 1);
    });

    testWidgets('החלפת המחוון בהודעת עיכוב שומרת על אותו WebView (#5917)', (
      tester,
    ) async {
      final key = GlobalKey<_StateProbeState>();
      await pumpBody(tester, key: key, loading: true);
      final state = key.currentState;
      await pumpBody(tester, key: key, loading: true, onRetry: () {});
      expect(find.text('הפעלת התוסף מתעכבת'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(key.currentState, same(state));
      expect(_StateProbeState.initCount, 1);
      await pumpBody(tester, key: key, loading: false);
      expect(find.text('הפעלת התוסף מתעכבת'), findsNothing);
      expect(key.currentState, same(state));
      expect(_StateProbeState.initCount, 1);
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('אפשר להפעיל ניסיון חוזר מהמקלדת (#5917)', (tester) async {
      var retries = 0;
      await pumpBody(
        tester,
        key: GlobalKey<_StateProbeState>(),
        loading: true,
        onRetry: () => retries++,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(retries, 1);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    for (final mode in ['light', 'dark', 'white']) {
      for (final width in [360.0, 1200.0]) {
        testWidgets(
          'הודעת עיכוב מתאימה ל־$mode ברוחב $width ובטקסט ×1.3 (#5917)',
          (
            tester,
          ) async {
            tester.view.physicalSize = Size(width, 640);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final brightness = mode == 'dark'
                ? Brightness.dark
                : Brightness.light;
            final colors = AppThemeData.createColorScheme(
              brightness == Brightness.dark
                  ? AppSeedColors.purple
                  : AppSeedColors.defaultLight,
              brightness,
            );
            var retries = 0;
            await tester.pumpWidget(
              MaterialApp(
                theme: AppThemeData.light(
                  colors,
                  compactMenuMode: false,
                  variant: mode == 'white'
                      ? AppThemeVariant.white
                      : AppThemeVariant.standard,
                ),
                builder: (context, app) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(1.3)),
                  child: Directionality(
                    textDirection: TextDirection.rtl,
                    child: app!,
                  ),
                ),
                home: Scaffold(
                  body: buildPluginTabBody(
                    webView: const SizedBox.expand(),
                    loading: true,
                    onRetry: () => retries++,
                  ),
                ),
              ),
            );
            final bounds = Rect.fromLTWH(0, 0, width, 640);
            for (final text in [
              'הפעלת התוסף מתעכבת',
              'אפשר להמתין להשלמת ההפעלה או לנסות שוב.',
              'נסה שוב',
            ]) {
              final finder = find.text(text);
              expect(finder, findsOneWidget);
              final rect = tester.getRect(finder);
              expect(bounds.contains(rect.topLeft), isTrue);
              expect(bounds.contains(rect.bottomRight), isTrue);
            }
            expect(tester.takeException(), isNull);
            await tester.tap(find.text('נסה שוב'));
            expect(retries, 1);
          },
          variant: TargetPlatformVariant.only(TargetPlatform.windows),
        );
      }
    }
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
