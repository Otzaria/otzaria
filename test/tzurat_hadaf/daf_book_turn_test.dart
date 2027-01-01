import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/ui_snack.dart' as ui_snack;
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_event.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_state.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_actions.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../helpers/memory_settings_cache.dart';
import 'talmud_daf_test_support.dart';

void main() {
  late _HeldSource source;
  late List<String> changes;
  late DafReaderCommands commands;

  setUpAll(() => Settings.init(cacheProvider: MemorySettingsCache()));

  setUp(() {
    source = _HeldSource({
      // מתחיל ב-ב-ב: השער לבדו, ואחריו שני העמודים של כל דף הם כפולה.
      'ברכות': [
        for (var daf = 2; daf <= 12; daf++)
          for (final bet in [false, true])
            TalmudDafPosition(daf, isAmudBet: bet).stem,
      ].skip(1).toList(),
    });
    changes = [];
    commands = DafReaderCommands();
  });

  /// הצילומים של ההיפוך מגיעים מהמנוע, ולכן צריך גם זמן אמיתי.
  Future<void> pump(WidgetTester tester, [int ms = 10]) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(Duration(milliseconds: ms));
  }

  DafBookTurnController turn(WidgetTester tester) =>
      tester.widget<DafBookTurn>(find.byType(DafBookTurn)).controller;

  String shown(WidgetTester tester) => source
      .pages('ברכות')[tester
          .state<TalmudDafPagerState>(find.byType(TalmudDafPager))
          .cache
          .current]
      .page;

  Future<void> untilMoving(WidgetTester tester) async {
    for (var i = 0; i < 60 && !turn(tester).isAnimating; i++) {
      await pump(tester);
    }
    expect(turn(tester).isAnimating, isTrue);
  }

  Future<void> untilStill(WidgetTester tester) async {
    for (var i = 0; i < 300 && turn(tester).isTurning; i++) {
      await pump(tester);
    }
    expect(turn(tester).isTurning, isFalse);
  }

  /// אורך ההנפשה שרצה עכשיו, בקירוב של צעד אחד.
  Future<int> length(WidgetTester tester) async {
    var ms = 0;
    while (turn(tester).isAnimating && ms < 2000) {
      await tester.pump(const Duration(milliseconds: 20));
      ms += 20;
    }
    return ms;
  }

  Future<void> open(
    WidgetTester tester, {
    String stem = 'ג-א',
    FocusNode? button,
  }) async {
    addTearDown(commands.dispose);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: ui_snack.navigatorKey,
        theme: AppThemeData.light(
          AppThemeData.createColorScheme(
            AppSeedColors.defaultLight,
            Brightness.light,
          ),
          compactMenuMode: false,
        ),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Column(
              children: [
                if (button != null)
                  TextButton(
                    focusNode: button,
                    onPressed: commands.nextPage,
                    child: const Text('הבא'),
                  ),
                Expanded(
                  child: TalmudDafView.withBloc(
                    createBloc: () => TalmudDafBloc(
                      tract: 'ברכות',
                      initialStem: stem,
                      openSource: () async => source,
                      loadFonts: () async => fakeFonts,
                    ),
                    commands: commands,
                    onPageChanged: (ref) => changes.add(ref.stem),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await pump(tester, 20);
    }
    commands.setLayout(DafBookLayout.cover);
    for (var i = 0; i < 40; i++) {
      await pump(tester, 20);
    }
    changes.clear();
  }

  Future<void> close(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, 200);
    expect(tester.takeException(), isNull);
  }

  const next = LogicalKeyboardKey.arrowLeft;

  testWidgets('שני העמודים של הכפולה הבאה מוכנים לפני הלחיצה', (tester) async {
    await open(tester);
    expect(shown(tester), 'ג-א');
    expect(source.loads.map((p) => p.page), containsAll(['ד-א', 'ד-ב']));
    final loaded = source.loads.length;
    await tester.sendKeyEvent(next);
    await untilMoving(tester);
    expect(
      source.loads.skip(loaded).map((p) => p.page),
      isNot(anyOf(contains('ד-א'), contains('ד-ב'))),
    );
    await untilStill(tester);
    await close(tester);
  });

  testWidgets('לחיצה כשהדף נע מסיימת אותו ומתחילה היפוך לכפולה הבאה', (
    tester,
  ) async {
    await open(tester);
    await tester.sendKeyEvent(next);
    await untilMoving(tester);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.sendKeyEvent(next);
    expect(turn(tester).isAnimating, isFalse);
    await untilMoving(tester);
    expect(
      await length(tester),
      closeTo(AppMotion.bookPageTurn.inMilliseconds, 40),
    );
    await untilStill(tester);
    expect(changes, ['ד-א', 'ה-א']);
    expect(shown(tester), 'ה-א');
    await close(tester);
  });

  testWidgets('לחצן היפוך וכיוון הפוך באמצע', (tester) async {
    await open(tester, stem: 'ה-א');
    await tester.sendKeyEvent(next);
    await untilMoving(tester);
    commands.previousPage();
    await tester.pump();
    expect(turn(tester).isAnimating, isFalse, reason: 'ההיפוך הראשון נחת');
    await untilMoving(tester);
    await untilStill(tester);
    // אחורה מגיעים לעמוד השני של הכפולה.
    expect(changes, ['ו-א', 'ה-ב']);
    await close(tester);
  });

  testWidgets('לחיצות לפני שהדף נע לא מצטברות', (tester) async {
    await open(tester);
    for (var i = 0; i < 8; i++) {
      await tester.sendKeyEvent(next);
    }
    await untilMoving(tester);
    await untilStill(tester);
    expect(changes, ['ד-א']);
    await close(tester);
  });

  testWidgets('מקש מוחזק לא קוטע היפוך, וההיפוכים שלו קצרים', (tester) async {
    await open(tester);
    await tester.sendKeyDownEvent(next);
    await untilMoving(tester);
    await tester.sendKeyRepeatEvent(next);
    expect(turn(tester).isAnimating, isTrue);
    await untilStill(tester);
    await tester.sendKeyRepeatEvent(next);
    await untilMoving(tester);
    expect(
      await length(tester),
      closeTo(AppMotion.pageTurn.inMilliseconds, 40),
    );
    await untilStill(tester);
    await tester.sendKeyUpEvent(next);
    expect(changes, ['ד-א', 'ה-א']);
    // לחיצה רגילה אחרי ההחזקה חוזרת להיפוך המלא.
    await tester.sendKeyEvent(next);
    await untilMoving(tester);
    expect(
      await length(tester),
      closeTo(AppMotion.bookPageTurn.inMilliseconds, 40),
    );
    await untilStill(tester);
    await close(tester);
  });

  testWidgets('Enter מוחזק על לחצן מתנהג כמו חץ מוחזק', (tester) async {
    final button = FocusNode();
    addTearDown(button.dispose);
    await open(tester, button: button);
    button.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await untilMoving(tester);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    expect(turn(tester).isAnimating, isTrue);
    await untilStill(tester);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await untilMoving(tester);
    expect(
      await length(tester),
      closeTo(AppMotion.pageTurn.inMilliseconds, 40),
    );
    await untilStill(tester);
    // פקודה בלי מקש היא היפוך רגיל, גם אם שחרור המקש לא הגיע.
    commands.nextPage();
    await untilMoving(tester);
    expect(
      await length(tester),
      closeTo(AppMotion.bookPageTurn.inMilliseconds, 40),
    );
    await untilStill(tester);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(changes, ['ד-א', 'ה-א', 'ו-א']);
    await close(tester);
  });

  testWidgets('החזקה בסוף הספר לא מקצרת את ההיפוך הבא', (tester) async {
    await open(tester, stem: 'יב-א');
    await tester.sendKeyDownEvent(next);
    await tester.sendKeyRepeatEvent(next);
    await tester.sendKeyUpEvent(next);
    expect(turn(tester).isTurning, isFalse);
    commands.previousPage();
    await untilMoving(tester);
    expect(
      await length(tester),
      closeTo(AppMotion.bookPageTurn.inMilliseconds, 40),
    );
    await untilStill(tester);
    await close(tester);
  });

  testWidgets('קפיצה לסוף הספר, החלפת תצוגה וסגירה באמצע היפוך', (
    tester,
  ) async {
    await open(tester);
    await tester.sendKeyEvent(next);
    await untilMoving(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await untilMoving(tester);
    await untilStill(tester);
    expect(changes, ['ד-א', 'יב-ב']);
    commands.previousPage();
    await untilMoving(tester);
    commands.setLayout(DafBookLayout.single);
    await pump(tester);
    expect(turn(tester).isTurning, isFalse);
    commands.setLayout(DafBookLayout.cover);
    for (var i = 0; i < 10; i++) {
      await pump(tester, 20);
    }
    commands.previousPage();
    await untilMoving(tester);
    await close(tester);
  });

  for (final shownFirst in [false, true]) {
    testWidgets('חזרה לכפולה המוצגת לפני שהדף נע לא הופכת אותו '
        '(${shownFirst ? 'אחרי' : 'לפני'} שהיעד נקבע)', (tester) async {
      await open(tester);
      final bloc = BlocProvider.of<TalmudDafBloc>(
        tester.element(find.byType(TalmudDafPager)),
      );
      final index = (bloc.state as TalmudDafReady).index;
      // עמוד רחוק עוד לא נטען, ולכן ההכנה ארוכה.
      final gate = source.hold = Completer<void>();
      bloc.add(TalmudDafPageRequested(index + 12));
      await tester.pump();
      if (shownFirst) {
        for (var i = 0; i < 20; i++) {
          await pump(tester);
        }
        expect(turn(tester).isTurning, isTrue);
        expect(changes, isEmpty);
      }
      bloc.add(TalmudDafPageRequested(index));
      await tester.pump();
      gate.complete();
      for (var i = 0; i < 40; i++) {
        await pump(tester);
        expect(turn(tester).isAnimating, isFalse);
      }
      expect(turn(tester).isTurning, isFalse);
      expect(shown(tester), 'ג-א');
      expect(
        find.textContaining(CommonMessages.loadFailed.replaceAll('.', '')),
        findsNothing,
      );
      await close(tester);
    });
  }

  testWidgets('טעינה שבאמת נכשלה מציגה הודעה', (tester) async {
    await open(tester);
    source.fail = true;
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await untilStill(tester);
    await pump(tester, 50);
    expect(
      find.textContaining(CommonMessages.loadFailed.replaceAll('.', '')),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
    await close(tester);
  });

  testWidgets('זום מסיים היפוך, וגלילה שלא הזיזה דבר לא', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(next);
    await untilMoving(tester);
    // הדף כבר בראשו.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(find.byType(DafBookTurn)),
        scrollDelta: const Offset(0, -40),
      ),
    );
    expect(turn(tester).isAnimating, isTrue);
    commands.zoomIn();
    expect(turn(tester).isAnimating, isFalse);
    await untilStill(tester);
    expect(shown(tester), 'ד-א');
    await close(tester);
  });

  testWidgets('גרירת הדף מסיימת היפוך', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(next);
    await untilMoving(tester);
    final center = tester.getCenter(find.byType(DafBookTurn));
    final gesture = await tester.startGesture(center);
    // הדף כבר בראשו, ולכן גרירה למטה לא מזיזה אותו.
    await gesture.moveBy(const Offset(0, 40));
    await gesture.moveBy(const Offset(0, 40));
    expect(turn(tester).isAnimating, isTrue);
    await gesture.moveBy(const Offset(0, -160));
    expect(turn(tester).isAnimating, isFalse);
    await gesture.up();
    await untilStill(tester);
    expect(shown(tester), 'ד-א');
    await close(tester);
  });

  for (final height in [1500, 2100, 1200]) {
    testWidgets('בחירה שנגררת לתחתית הופכת לכפולה בגובה $height בהיפוך מלא', (
      tester,
    ) async {
      source.heights = {'ד-א': height, 'ד-ב': height};
      await open(tester);
      final first = find.byWidgetPredicate(
        (w) => w is DafPageView && w.page.page.page == 'ג-א',
      );
      final page = tester.widget<DafPageView>(first).page;
      final box = tester.renderObject<RenderDafPage>(first);
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(
        box.localToGlobal(
          page.fromPage(page.boxesForRange(0, 0, 1).first.center, box.size),
        ),
      );
      await pump(tester);
      final view = tester.getRect(find.byType(DafBookTurn));
      await gesture.moveTo(Offset(view.center.dx, view.bottom - 4));
      // הדף נגלל קודם עד סופו.
      for (var i = 0; i < 400 && !turn(tester).isAnimating; i++) {
        await pump(tester, 20);
      }
      expect(turn(tester).isAnimating, isTrue);
      // יד שגוררת לא עומדת במקום.
      await gesture.moveBy(const Offset(4, 0));
      await gesture.moveBy(const Offset(-4, 1));
      expect(turn(tester).isAnimating, isTrue);
      expect(
        await length(tester),
        closeTo(AppMotion.bookPageTurn.inMilliseconds, 40),
      );
      await gesture.up();
      await untilStill(tester);
      await close(tester);
    });
  }
}

/// מקור שאפשר לעכב בו טעינה.
class _HeldSource extends FakeDafSource {
  _HeldSource(super.byTract);

  Completer<void>? hold;
  bool fail = false;
  Map<String, int> heights = const {};

  @override
  Future<DafPage> load(DafPageRef ref) async {
    await hold?.future;
    if (fail) throw StateError('לא נטען');
    final height = heights[ref.page];
    if (height == null) return super.load(ref);
    return DafPage.fromJson({...pageJson(ref.tract, ref.page), 'h': height});
  }
}
