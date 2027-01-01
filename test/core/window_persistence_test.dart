import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart'
    show Listenable, debugDefaultTargetPlatformOverride, TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/window_bounds.dart';
import 'package:otzaria/core/user_state/window_session_store.dart';
import 'package:otzaria/core/window_persistence.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:screen_retriever/legacy.dart';
import 'package:window_manager/window_manager.dart' show TitleBarStyle;

import '../test_helpers/second_test_view.dart';
import '../test_helpers/memory_cache_provider.dart';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

void main() {
  // מסך ראשי 1920x1080 ומסך משני משמאלו, בפיקסלים פיזיים.
  const primary = Rect.fromLTWH(0, 0, 1920, 1040);
  const secondary = Rect.fromLTWH(-1920, 0, 1920, 1040);
  const strip = 32.0;

  bool reachable(Rect bounds, List<Rect> displays, {double extent = strip}) =>
      WindowPersistence.titleStripReachableOnAnyDisplay(
        bounds,
        displays,
        extent,
      );

  // בלי מסך מדומה השחזור שואל את המסכים האמיתיים, ובלינוקס בלי תצוגה
  // gtk_init מסיים את התהליך.
  setUp(
    () => useFakeScreens([
      Display(
        id: '0',
        size: const Size(1920, 1080),
        visiblePosition: Offset.zero,
        visibleSize: const Size(1920, 1040),
        scaleFactor: 1,
      ),
    ], cursor: Offset.zero),
  );

  group('WindowPersistence.physicalWorkAreaOrNull', () {
    test('מסך משני משמאל עם DPI שונה שומר על קואורדינטות שליליות', () {
      expect(
        WindowPersistence.physicalWorkAreaOrNull(
          const Rect.fromLTWH(-1600, 10, 1600, 900),
          1.25,
        ),
        const Rect.fromLTWH(-2000, 12.5, 2000, 1125),
      );
    });

    test('DPI אפס, שלילי או לא סופי מסונן', () {
      const rect = Rect.fromLTWH(0, 0, 1920, 1080);
      for (final scale in [0.0, -1.0, double.nan, double.infinity]) {
        expect(WindowPersistence.physicalWorkAreaOrNull(rect, scale), isNull);
      }
    });

    test('שטח מסך לא סופי או בעל ממדים לא חוקיים מסונן', () {
      final rects = <Rect>[
        const Rect.fromLTWH(0, 0, 0, 500),
        const Rect.fromLTWH(0, 0, -50, 500),
        const Rect.fromLTWH(double.nan, 0, 800, 500),
        const Rect.fromLTWH(0, double.infinity, 800, 500),
        const Rect.fromLTWH(1e308, 0, 1e308, 500),
      ];
      for (final rect in rects) {
        expect(WindowPersistence.physicalWorkAreaOrNull(rect, 1.0), isNull);
      }
    });

    test('גם גלישה לאחר הגדלת DPI מסוננת', () {
      expect(
        WindowPersistence.physicalWorkAreaOrNull(
          const Rect.fromLTWH(1e308, 0, 500, 500),
          4.0,
        ),
        isNull,
      );
    });
  });

  group('WindowPersistence.titleStripReachableOnAnyDisplay', () {
    test('חלון בתוך המסך הראשי — נגיש', () {
      const bounds = Rect.fromLTWH(100, 100, 1280, 720);
      expect(reachable(bounds, [primary]), isTrue);
    });

    test('גבולות חניה של חלון ממוזער (-32000) — לא נגישים', () {
      const bounds = Rect.fromLTWH(-32000, -32000, 420, 400);
      expect(reachable(bounds, [primary, secondary]), isFalse);
    });

    test('חלון על מסך משני שנותק — לא נגיש', () {
      const bounds = Rect.fromLTWH(-1800, 200, 1280, 720);
      expect(reachable(bounds, [primary]), isFalse);
      expect(reachable(bounds, [primary, secondary]), isTrue);
    });

    test('רק פינת החלון התחתונה על המסך — פס הכותרת בחוץ, לא נגיש', () {
      const bounds = Rect.fromLTWH(1888, -688, 1280, 720);
      expect(reachable(bounds, [primary]), isFalse);
    });

    test('פס הכותרת על המסך גם כשרוב החלון בחוץ — נגיש', () {
      const bounds = Rect.fromLTWH(1888, 1000, 1280, 720);
      expect(reachable(bounds, [primary]), isTrue);
    });

    test('פס הכותרת מעל קצה המסך העליון — לא ניתן לאחיזה, לא נגיש', () {
      const bounds = Rect.fromLTWH(100, -20, 1280, 720);
      expect(reachable(bounds, [primary]), isFalse);
    });

    test('חפיפה אופקית צרה מרצועת האחיזה — לא נגיש', () {
      const bounds = Rect.fromLTWH(1910, 100, 1280, 720);
      expect(reachable(bounds, [primary]), isFalse);
    });

    test('רצועה בקנה מידה פיזי (DPR 1.5) נבדקת לפי ההיקף שסופק', () {
      const bounds = Rect.fromLTWH(1876, 100, 1280, 720);
      expect(reachable(bounds, [primary], extent: strip * 1.5), isFalse);
      expect(reachable(bounds, [primary], extent: strip), isTrue);
    });

    test('רשימת מסכים ריקה — לא נגיש', () {
      const bounds = Rect.fromLTWH(100, 100, 1280, 720);
      expect(reachable(bounds, const []), isFalse);
    });
  });

  group('WindowPersistence.applyRestoredBounds', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    Future<_RecordingWindow> apply({required bool visible}) async {
      final window = _RecordingWindow(visible: visible);
      WindowPersistence.bindWindow(controller: window, geometry: window);
      await WindowPersistence.applyRestoredBounds();
      return window;
    }

    test(
      'חלון מוסתר (עלייה רגילה) בלי גבולות שמורים — גודל ברירת מחדל וריכוז',
      () async {
        final window = await apply(visible: false);
        // אין גבולות שמורים בבדיקה הזו: גודל ברירת המחדל, ואז מרכוז.
        expect(window.calls, ['setSize', 'center']);
      },
    );

    group('הפעלה ראשונה במסך קטן (#7688)', () {
      // מחשב נייד 1366x768 ב-125%: שטח עבודה לוגי 1092x582 (שורת משימות
      // למטה), ומשמאלו מסך חיצוני 1920x1080 ב-100% שהוא הראשי.
      Display display(String id, Rect screen, Rect work) => Display(
        id: id,
        size: screen.size,
        visiblePosition: work.topLeft,
        visibleSize: work.size,
        scaleFactor: 1,
      );
      final external = display(
        '0',
        const Rect.fromLTWH(0, 0, 1920, 1080),
        const Rect.fromLTWH(0, 0, 1920, 1040),
      );
      final laptop = display(
        '1',
        const Rect.fromLTWH(1920, 0, 1092, 614),
        const Rect.fromLTWH(1920, 0, 1092, 582),
      );

      Future<Size?> firstRunSize({required Offset cursor}) async {
        useFakeScreens([external, laptop], cursor: cursor);
        final window = await apply(visible: false);
        expect(window.calls, ['setSize', 'center']);
        return window.appliedSize;
      }

      test('החלון לא גדול משטח העבודה של המסך שעליו הוא ממורכז', () async {
        expect(
          await firstRunSize(cursor: const Offset(2400, 300)),
          const Size(1092, 582),
        );
      });

      test('במסך גדול — גודל ברירת המחדל', () async {
        expect(
          await firstRunSize(cursor: const Offset(500, 300)),
          WindowPersistence.defaultSize,
        );
      });
    });

    // hot restart: setBounds על חלון ממוקסם השאיר WS_MAXIMIZE עם מלבן קטן.
    test('חלון גלוי (main רץ שוב על חלון חי) — לא נוגעים בגבולות', () async {
      final window = await apply(visible: true);
      expect(window.calls, isEmpty);
    });
  });

  group('WindowPersistenceBinding — מופע לכל חלון', () {
    late Directory tmp;
    late UserStateDatabase database;
    late _ObservedWindowSessionStore sessions;
    final bindings = <WindowPersistenceBinding>[];

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('otzaria_window_persist_');
      database = UserStateDatabase.openAt('${tmp.path}/user_state.db');
      await database.database;
      sessions = _ObservedWindowSessionStore(database: database);
    });

    tearDown(() async {
      for (final binding in bindings) {
        binding.dispose();
      }
      bindings.clear();
      await database.flushWrites();
      database.close();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    WindowPersistenceBinding bindingFor(
      int? slot,
      Rect bounds, {
      double Function()? devicePixelRatio,
    }) {
      final window = _RecordingWindow(visible: true, bounds: bounds);
      final binding = WindowPersistenceBinding(
        controller: window,
        geometry: window,
        slot: () => slot,
        sessions: sessions,
        devicePixelRatio: devicePixelRatio,
      );
      bindings.add(binding);
      return binding;
    }

    Future<Rect?> savedBounds(int slot) async {
      final bounds = WindowBounds.decode(
        (await sessions.load(slot))?.boundsJson,
      );
      if (bounds == null) return null;
      return Rect.fromLTWH(
        bounds.left!,
        bounds.top!,
        bounds.width!,
        bounds.height!,
      );
    }

    for (final currentDpr in [1.0, 2.0]) {
      test(
        'macOS משחזר גבולות שמורים בנקודות עם DPR ישן 2 ל-$currentDpr',
        () async {
          debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          await Settings.init(cacheProvider: MemoryCacheProvider());
          await Settings.setValue(SettingsRepository.keyLibraryPath, tmp.path);
          const saved = WindowBounds(
            left: -1600,
            top: 100,
            width: 800,
            height: 600,
            dpr: 2,
          );
          await sessions.saveBounds(1, saved.encode());
          final window = _RecordingWindow(visible: false);
          final persistence = WindowPersistenceBinding(
            controller: window,
            geometry: window,
            slot: () => 1,
            sessions: sessions,
            devicePixelRatio: () => currentDpr,
            // בלי מסכים ידועים הגבולות מוחלים כמו שהם.
            displayAreas: () async => const [],
          );
          bindings.add(persistence);
          await persistence.restoreIfAny();
          await persistence.applyRestoredBounds();
          expect(
            window.appliedBounds,
            const Rect.fromLTWH(-1600, 100, 800, 600),
          );
        },
      );
    }

    group('שחזור בתוך שטח העבודה (#2457)', () {
      const screen = Size(1920, 1080);
      const workArea = Rect.fromLTWH(0, 0, 1920, 1040);
      const rightWorkArea = Rect.fromLTWH(1920, 0, 1920, 1080);
      setUp(() {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      });

      tearDown(() {
        debugDefaultTargetPlatformOverride = null;
      });

      Future<_RecordingWindow> restoreWindow(
        Rect saved, {
        List<Rect> workAreas = const [workArea],
        double displayScale = 1,
        double savedDpr = 1,
        double currentDpr = 1,
        bool maximized = false,
        bool fullscreen = false,
        List<DisplayArea>? displays,
      }) async {
        // המסכים בפיקסלים פיזיים, כמו ש-Windows מחזיר אותם.
        Future<List<DisplayArea>> displayAreas() async =>
            displays ??
            [
              for (final (i, area) in workAreas.indexed)
                (
                  workArea: area,
                  screen: i == 0 ? Offset.zero & screen : area,
                  scale: displayScale,
                ),
            ];
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue(SettingsRepository.keyLibraryPath, tmp.path);
        await Settings.setValue(SettingsRepository.keyIsFullscreen, fullscreen);
        await sessions.saveBounds(
          1,
          WindowBounds(
            left: saved.left,
            top: saved.top,
            width: saved.width,
            height: saved.height,
            dpr: savedDpr,
            maximized: maximized,
          ).encode(),
        );
        final window = _RecordingWindow(visible: false);
        final persistence = WindowPersistenceBinding(
          controller: window,
          geometry: window,
          slot: () => 1,
          sessions: sessions,
          devicePixelRatio: () => currentDpr,
          displayAreas: displayAreas,
        );
        bindings.add(persistence);
        await persistence.restoreIfAny();
        await persistence.applyRestoredBounds();
        return window;
      }

      Future<Rect?> restore(
        Rect saved, {
        List<Rect> workAreas = const [workArea],
        double displayScale = 1,
        double savedDpr = 1,
        double currentDpr = 1,
        bool maximized = false,
        bool fullscreen = false,
        List<DisplayArea>? displays,
      }) async => (await restoreWindow(
        saved,
        workAreas: workAreas,
        displayScale: displayScale,
        savedDpr: savedDpr,
        currentDpr: currentDpr,
        maximized: maximized,
        fullscreen: fullscreen,
        displays: displays,
      )).appliedBounds;

      test('חלון בגודל המסך כולו לא מכסה את שורת המשימות', () async {
        expect(await restore(const Rect.fromLTWH(0, 0, 1920, 1080)), workArea);
      });

      test('חלון שתחתיתו על שורת המשימות עולה מעליה בלי לשנות גודל', () async {
        expect(
          await restore(const Rect.fromLTWH(100, 670, 800, 400)),
          const Rect.fromLTWH(100, 640, 800, 400),
        );
      });

      test('חלון בתוך שטח העבודה נשאר במקומו', () async {
        const bounds = Rect.fromLTWH(100, 100, 800, 600);
        expect(await restore(bounds), bounds);
      });

      test('גבולות בלתי נראים של Windows (7px) אינם מזיזים חלון', () async {
        const bounds = Rect.fromLTWH(-7, 0, 974, 1047);
        expect(await restore(bounds), bounds);
      });

      test('חריגה של 8 פיקסלים בתחתית נשמרת', () async {
        const bounds = Rect.fromLTWH(100, 640, 800, 408);
        expect(await restore(bounds), bounds);
      });

      test('פס עליון מוגן לפני בדיקת הנגישות של רצועת הכותרת', () async {
        const topTaskbarWorkArea = Rect.fromLTWH(0, 40, 1920, 1040);
        expect(
          await restore(Offset.zero & screen, workAreas: [topTaskbarWorkArea]),
          topTaskbarWorkArea,
        );
      });

      test('ההתאמה בפיקסלים פיזיים כשה-DPR של החלון שונה', () async {
        expect(
          await restore(
            const Rect.fromLTWH(0, 0, 1536, 864),
            displayScale: 1.25,
            savedDpr: 1.25,
            currentDpr: 1.5,
          ),
          Rect.fromLTWH(0, 0, 1920 * (1 / 1.5), 1040 * (1 / 1.5)),
        );
      });

      test('גודל ומיקום נשמרים כשחלק מהחלון מחוץ למסך', () async {
        const bounds = Rect.fromLTWH(100, 700, 800, 400);
        expect(await restore(bounds), bounds);
      });

      test('חלון שנפרש על שני מסכים נשאר במקומו גם ליד פס משימות', () async {
        const bounds = Rect.fromLTWH(1510, 700, 810, 400);
        expect(
          await restore(bounds, workAreas: [workArea, rightWorkArea]),
          bounds,
        );
      });

      test('המיקום לחזרה ממיקסום או ממסך מלא נשמר', () async {
        final bounds = Offset.zero & screen;
        expect(await restore(bounds, maximized: true), bounds);
        expect(await restore(bounds, fullscreen: true), bounds);
      });

      group('מסכים ב-DPI שונה', () {
        // ראשי 100% ומשני 150% מימינו, בפיקסלים פיזיים. במרחב הלוגי של
        // nativeapi המשני מתחיל ב-1920 ולא ב-1920×1.5: אסור לערבב בין השניים.
        const List<DisplayArea> rightSecondary = [
          (
            workArea: Rect.fromLTWH(0, 0, 1920, 1040),
            screen: Rect.fromLTWH(0, 0, 1920, 1080),
            scale: 1,
          ),
          (
            workArea: Rect.fromLTWH(1920, 0, 2560, 1400),
            screen: Rect.fromLTWH(1920, 0, 2560, 1440),
            scale: 1.5,
          ),
        ];
        // חלון שנשמר על המשני בגרסה הקודמת: פיזי חלקי ה-DPR של רגע השמירה.
        const physical = Rect.fromLTWH(2200, 100, 1200, 900);
        final saved = Rect.fromLTWH(
          physical.left / 1.5,
          physical.top / 1.5,
          physical.width / 1.5,
          physical.height / 1.5,
        );

        Rect physicalOf(Rect? applied, double dpr) => Rect.fromLTWH(
          applied!.left * dpr,
          applied.top * dpr,
          applied.width * dpr,
          applied.height * dpr,
        );

        for (final currentDpr in [1.0, 1.5, 2.0]) {
          test(
            'גבולות שמורים על המשני חוזרים לאותם פיקסלים (DPR נוכחי $currentDpr)',
            () async {
              final applied = await restore(
                saved,
                savedDpr: 1.5,
                currentDpr: currentDpr,
                displays: rightSecondary,
              );
              final restored = physicalOf(applied, currentDpr);
              expect(restored.left, closeTo(physical.left, 0.01));
              expect(restored.top, closeTo(physical.top, 0.01));
              expect(restored.width, closeTo(physical.width, 0.01));
              expect(restored.height, closeTo(physical.height, 0.01));
            },
          );
        }

        test('משני 150% משמאל לראשי, בקואורדינטות שליליות', () async {
          const List<DisplayArea> leftSecondary = [
            (
              workArea: Rect.fromLTWH(0, 0, 1920, 1040),
              screen: Rect.fromLTWH(0, 0, 1920, 1080),
              scale: 1,
            ),
            (
              workArea: Rect.fromLTWH(-2560, -200, 2560, 1400),
              screen: Rect.fromLTWH(-2560, -200, 2560, 1440),
              scale: 1.5,
            ),
          ];
          const onLeft = Rect.fromLTWH(-2400, -150, 1500, 900);
          final applied = await restore(
            Rect.fromLTWH(-1600, -100, 1000, 600),
            savedDpr: 1.5,
            displays: leftSecondary,
          );
          expect(physicalOf(applied, 1), onLeft);
        });

        test('מסך משני שנותק: הגודל נשמר והחלון ממורכז על הראשי', () async {
          final window = await restoreWindow(
            saved,
            savedDpr: 1.5,
            displays: [rightSecondary.first],
          );
          expect(window.appliedBounds, isNull);
          expect(window.calls, contains('center'));
        });
      });

      for (final platform in [TargetPlatform.macOS, TargetPlatform.linux]) {
        test('שטח העבודה אינו משנה את הגבולות ב-$platform', () async {
          debugDefaultTargetPlatformOverride = platform;
          final bounds = Offset.zero & screen;
          expect(await restore(bounds), bounds);
        });
      }
    });

    // גבולות ממסך שנותק ממורכזים על מסך חי. אם הם גדולים משטח העבודה שלו,
    // center() מעלה את ראש החלון מעל קצה המסך — אותו פגם כמו בהפעלה ראשונה.
    test(
      'גבולות ממסך שנותק, גדולים מהמסך שנשאר — מוקטנים לשטח העבודה (#7688)',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        const workArea = Rect.fromLTWH(0, 0, 1092, 582);
        useFakeScreens([
          Display(
            id: '0',
            size: const Size(1092, 614),
            visiblePosition: workArea.topLeft,
            visibleSize: workArea.size,
            scaleFactor: 1,
          ),
        ], cursor: const Offset(500, 300));
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue(SettingsRepository.keyLibraryPath, tmp.path);
        await sessions.saveBounds(
          1,
          const WindowBounds(
            left: -1700,
            top: 100,
            width: 1600,
            height: 900,
            dpr: 1,
          ).encode(),
        );
        final window = _RecordingWindow(visible: false);
        final persistence = WindowPersistenceBinding(
          controller: window,
          geometry: window,
          slot: () => 1,
          sessions: sessions,
          devicePixelRatio: () => 1.0,
          displayAreas: () async => [
            (
              workArea: workArea,
              screen: const Rect.fromLTWH(0, 0, 1092, 614),
              scale: 1.0,
            ),
          ],
        );
        bindings.add(persistence);
        await persistence.restoreIfAny();
        await persistence.applyRestoredBounds();
        expect(window.calls, ['setSize', 'center']);
        expect(window.appliedSize, const Size(1092, 582));
      },
    );

    test('כל חלון שומר את הגבולות שלו לשורה שלו', () async {
      const a = Rect.fromLTWH(10, 20, 800, 600);
      const b = Rect.fromLTWH(900, 40, 640, 480);
      final saved = Future.wait([sessions.nextSave(1), sessions.nextSave(2)]);
      _fireSaveTimers(() {
        bindingFor(1, a).scheduleSave();
        bindingFor(2, b).scheduleSave();
      });
      await saved;

      expect(await savedBounds(1), a);
      expect(await savedBounds(2), b);
    });

    test('מצב splash של חלון אחד אינו חוסם שמירה של אחר', () async {
      const b = Rect.fromLTWH(900, 40, 640, 480);
      final first = bindingFor(1, const Rect.fromLTWH(0, 0, 500, 500))
        ..splashMode = true;
      final saved = sessions.nextSave(2);
      _fireSaveTimers(() {
        first.scheduleSave();
        bindingFor(2, b).scheduleSave();
      });
      await saved;

      expect(await savedBounds(1), isNull);
      expect(await savedBounds(2), b);
    });

    test('חלון בלי משבצת אינו שומר', () async {
      _fireSaveTimers(() {
        bindingFor(null, const Rect.fromLTWH(0, 0, 500, 500)).scheduleSave();
      });

      expect(await sessions.loadAll(), isEmpty);
    });

    test('כל חלון שומר את ה-DPR של התצוגה שלו', () async {
      const bounds = Rect.fromLTWH(10, 20, 800, 600);
      final saved = Future.wait([sessions.nextSave(1), sessions.nextSave(2)]);
      _fireSaveTimers(() {
        bindingFor(1, bounds, devicePixelRatio: () => 1.5).scheduleSave();
        bindingFor(2, bounds, devicePixelRatio: () => 2).scheduleSave();
      });
      await saved;

      double? savedDpr(WindowSession? session) =>
          WindowBounds.decode(session?.boundsJson)?.dpr;
      expect(savedDpr(await sessions.load(1)), 1.5);
      expect(savedDpr(await sessions.load(2)), 2);
    });

    test('ה-DPR נקרא מהתצוגה של החלון בכל שמירה', () async {
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      final view = SecondTestView(binding.platformDispatcher.views.first)
        ..devicePixelRatio = 1.75;
      final window = _RecordingWindow(
        visible: true,
        bounds: const Rect.fromLTWH(10, 20, 800, 600),
      );
      final persistence = WindowPersistenceBinding(
        controller: window,
        geometry: window,
        slot: () => 1,
        sessions: sessions,
        view: view,
      );
      bindings.add(persistence);
      Future<double?> saveAndReadDpr() async {
        final saved = sessions.nextSave(1);
        _fireSaveTimers(persistence.scheduleSave);
        await saved;
        return WindowBounds.decode((await sessions.load(1))?.boundsJson)?.dpr;
      }

      expect(await saveAndReadDpr(), 1.75);
      view.devicePixelRatio = 1.25;
      expect(await saveAndReadDpr(), 1.25);
    });

    test('כשל דיסק בשמירת הגבולות נרשם ואינו שגיאה לא מטופלת', () async {
      AppPaths.debugOverrideDataRootPath(tmp.path);
      addTearDown(() => AppPaths.debugOverrideDataRootPath(null));
      final window = _RecordingWindow(
        visible: true,
        bounds: const Rect.fromLTWH(10, 20, 800, 600),
      );
      final failingStore = _FailingBoundsStore(database: database);
      final persistence = WindowPersistenceBinding(
        controller: window,
        geometry: window,
        slot: () => 1,
        sessions: failingStore,
      );
      bindings.add(persistence);
      final unhandled = <Object>[];
      await runZonedGuarded(() async {
        _fireSaveTimers(persistence.scheduleSave);
        await failingStore.attempted.future;
        // נותן ל-catchError לכתוב את היומן אחרי כשל השמירה.
        await pumpEventQueue(times: 1);
      }, (error, _) => unhandled.add(error));

      expect(unhandled, isEmpty);
      await ErrorLogFile.flushPending(timeout: const Duration(seconds: 30));
      final log = File('${tmp.path}/logs/errors.txt').readAsStringSync();
      expect(log, contains('שמירת גבולות החלון נכשלה'));
      expect(log, contains('disk I/O error'));
    });
  });
}

// מקדמים רק את ה-debounce; פעולת השמירה ממשיכה ב-zone האמיתי כדי
// להמתין לכתיבת SQLite ב-isolate, ולא למועד שרירותי אחרי הפעלת הטיימר.
void _fireSaveTimers(void Function() schedule) {
  final clock = FakeAsync();
  final timerZone = clock.run((_) => Zone.current);
  var scheduling = true;
  runZoned(
    schedule,
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, callback) => scheduling
          ? timerZone.createTimer(duration, callback)
          : parent.createTimer(zone, duration, callback),
    ),
  );
  scheduling = false;
  clock.elapse(const Duration(seconds: 1));
}

class _ObservedWindowSessionStore extends WindowSessionStore {
  _ObservedWindowSessionStore({super.database});

  final _saves = <int, Completer<void>>{};

  Future<void> nextSave(int slot) => (_saves[slot] = Completer<void>()).future;

  @override
  Future<void> saveBounds(int slot, String? boundsJson) async {
    final saved = _saves.remove(slot);
    try {
      await super.saveBounds(slot, boundsJson);
      saved?.complete();
    } catch (error, stackTrace) {
      saved?.completeError(error, stackTrace);
      rethrow;
    }
  }
}

class _FailingBoundsStore extends WindowSessionStore {
  _FailingBoundsStore({super.database});

  final attempted = Completer<void>();

  @override
  Future<void> saveBounds(int slot, String? boundsJson) async {
    attempted.complete();
    throw const FileSystemException('disk I/O error');
  }
}

class _RecordingWindow implements AppWindowController, AppWindowGeometry {
  _RecordingWindow({required this.visible, this.bounds = Rect.zero});

  final bool visible;
  final Rect bounds;
  final List<String> calls = [];
  Rect? appliedBounds;
  Size? appliedSize;

  @override
  AppWindowId get id => AppWindowId.primary;
  @override
  Future<bool> isVisible() async => visible;
  @override
  Future<void> center() async => calls.add('center');
  @override
  Future<void> setBounds(Rect bounds) async {
    appliedBounds = bounds;
    calls.add('setBounds');
  }

  @override
  Future<void> setSize(Size size) async {
    appliedSize = size;
    calls.add('setSize');
  }

  @override
  Future<void> close() async {}
  @override
  Future<void> quitApplication() async {}
  @override
  Future<void> focus() async {}
  @override
  Future<Rect> getBounds() async => bounds;
  @override
  Future<bool> isFullScreen() async => false;
  @override
  Listenable get stateChanges => Listenable.merge(const []);
  @override
  Future<bool> isMaximized() async => false;
  @override
  Future<bool> isMinimized() async => false;
  @override
  Future<void> maximize() async {}
  @override
  Future<void> minimize() async {}
  @override
  Future<void> setFullScreen(bool value) async {}
  @override
  Future<void> setMinimumSize(Size size) async {}
  @override
  Future<void> setProgressBar(double progress) async {}
  @override
  Future<void> setTitleBarStyle(
    TitleBarStyle style, {
    required bool windowButtonVisibility,
  }) async {}
  @override
  Future<void> show() async {}
  @override
  Future<void> startDragging() async {}
  @override
  Future<void> unmaximize() async {}
}

class _FakeScreens extends ScreenRetrieverPlatform {
  _FakeScreens(this.displays, this.cursor);

  /// הראשון הוא המסך הראשי.
  final List<Display> displays;
  final Offset cursor;

  @override
  Future<Offset> getCursorScreenPoint() async => cursor;

  @override
  Future<Display> getPrimaryDisplay() async => displays.first;

  @override
  Future<List<Display>> getAllDisplays() async => displays;
}

void useFakeScreens(List<Display> displays, {required Offset cursor}) {
  final previous = ScreenRetrieverPlatform.instance;
  ScreenRetrieverPlatform.instance = _FakeScreens(displays, cursor);
  addTearDown(() => ScreenRetrieverPlatform.instance = previous);
}
