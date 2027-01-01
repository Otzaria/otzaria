// הקורא של צורת הדף ב-Windows עם טקסט מתמונה מוכנה: פתיחה, דפדוף וזום.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_page_wrapper.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_subpixels.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_text_image_page.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../helpers/memory_settings_cache.dart';
import 'talmud_daf_test_support.dart';

const _stems = [
  'ב-א', 'ב-ב', 'ג-א', 'ג-ב', 'ד-א', 'ד-ב', //
];

void main() {
  late DafSubpixels subpixels;
  var reads = 0;

  setUpAll(() async {
    subpixels = DafSubpixels(
      await ui.FragmentProgram.fromAsset(DafSubpixels.shaderAsset),
    );
  });

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    reads = 0;
    final saved = DafSubpixels.debugRead;
    addTearDown(() => DafSubpixels.debugRead = saved);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  /// ממתין לטעינה בזמן אמיתי, בלי לקדם את השעון של הבדיקה.
  Future<void> until(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 1000 && !ready(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(ready(), isTrue);
  }

  int shownCount() => find.byType(DafPageView).evaluate().length;

  Future<void> open(
    WidgetTester tester, {
    List<String> stems = _stems,
    String initial = 'ב-ב',
    double pixelRatio = 1,
    Size size = const Size(1366, 768),
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.devicePixelRatio = pixelRatio;
    tester.view.physicalSize = size * pixelRatio;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: brightness == Brightness.light
            ? AppThemeData.light(
                AppThemeData.createColorScheme(
                  AppSeedColors.defaultLight,
                  Brightness.light,
                ),
                compactMenuMode: false,
              )
            : AppThemeData.dark(
                AppThemeData.createColorScheme(
                  AppSeedColors.defaultDark,
                  Brightness.dark,
                ),
                compactMenuMode: false,
              ),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: TalmudDafView.withBloc(
              createBloc: () => TalmudDafBloc(
                tract: 'ברכות',
                initialStem: initial,
                openSource: () async => FakeDafSource({'ברכות': stems}),
                loadFonts: () async => fakeFonts,
              ),
            ),
          ),
        ),
      ),
    );
    await until(tester, () => shownCount() > 0);
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  }

  List<DafPreparedPage> pages(WidgetTester tester) {
    final shown = [
      for (final view in tester.widgetList<DafPageView>(
        find.byType(DafPageView),
      ))
        view.page,
    ];
    expect(shown, isNotEmpty);
    return shown;
  }

  Future<void> zoomOut(WidgetTester tester, int milliseconds) async {
    await tester.tap(find.byTooltip('הקטנה').first);
    await tester.pump();
    await tester.pump(Duration(milliseconds: milliseconds));
  }

  Future<void> bookView(WidgetTester tester) async {
    await tester.tap(find.byTooltip('בחר מצב תצוגה').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('תצוגת ספר').last);
    await until(tester, () => shownCount() == 2);
    await settle(tester);
    expect(pages(tester), hasLength(2));
  }

  final plain = everyElement(isNot(isA<DafPageWrapper>()));

  for (final clearType in [false, true]) {
    final mode = clearType ? 'ClearType' : 'gray';
    Matcher images({required bool subpixels}) => everyElement(
      isA<DafTextImagePage>().having(
        (p) => p.subpixels != null,
        'subpixels',
        subpixels,
      ),
    );
    final settled = images(subpixels: clearType);
    final gray = images(subpixels: false);

    void onWindows(String name, WidgetTesterCallback body) =>
        testWidgets('$mode: $name', (tester) {
          // ה-shader נטען תמיד אחרי הבנייה הראשונה.
          DafSubpixels.debugRead = () {
            reads++;
            if (!clearType) return null;
            return reads == 1 ? Future.value(subpixels) : subpixels;
          };
          return body(tester);
        }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    /// התמונות שנוצרו בזמן [body]: רוחב לכל אחת.
    Future<List<int>> created(Future<void> Function() body) async {
      final widths = <int>[];
      final saved = ui.Image.onCreate;
      ui.Image.onCreate = (image) => widths.add(image.width);
      try {
        await body();
      } finally {
        ui.Image.onCreate = saved;
      }
      return widths;
    }

    onWindows('a spread turns with one image for each new page', (
      tester,
    ) async {
      await open(tester);
      await bookView(tester);
      expect(pages(tester), settled);
      final width = (pages(tester).first as DafTextImagePage).pixelWidth;

      final turn = tester.widget<DafBookTurn>(find.byType(DafBookTurn));
      var frames = 0;
      final made = await created(() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        expect(turn.controller.isTurning, isTrue);
        for (; turn.controller.isTurning && frames < 200; frames++) {
          expect(pages(tester), settled);
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 1)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await settle(tester);
      });
      expect(turn.controller.isTurning, isFalse);
      expect(frames, greaterThan(20));
      expect(pages(tester).first.page.page, 'ג-ב');
      expect(pages(tester), settled);
      expect(made.where((w) => w == width.ceil()), hasLength(2));
      expect(
        made.where((w) => w == 3 * width.ceil()),
        hasLength(clearType ? 2 : 0),
      );
      await close(tester);
    });

    onWindows(
      'a zoom step is inked at once, a pinch is as without the change',
      (tester) async {
        await open(tester);
        for (var i = 0; i < 3; i++) {
          await zoomOut(tester, 250);
        }
        expect(pages(tester), settled);
        await zoomOut(tester, 16);
        expect(pages(tester), gray);
        await zoomOut(tester, 100);
        expect(pages(tester), gray);
        // מהשינוי השלישי זו תנועה רצופה.
        await zoomOut(tester, 16);
        expect(pages(tester), plain);
        await zoomOut(tester, 150);
        expect(pages(tester), plain);
        await settle(tester);
        expect(pages(tester), settled);
        await zoomOut(tester, 16);
        expect(pages(tester), gray);
        await close(tester);
      },
    );

    onWindows('zoom steps 250ms apart are always inked', (tester) async {
      await open(tester);
      await bookView(tester);
      for (var i = 0; i < 6; i++) {
        final made = await created(() async {
          await zoomOut(tester, 16);
          expect(pages(tester), gray);
          await tester.pump(const Duration(milliseconds: 234));
          expect(pages(tester), settled);
        });
        // לכל עמוד: תמונה לצעד, ועם ClearType עוד אחת כשהרוחב יציב.
        expect(made, hasLength(clearType ? 6 : 2));
      }
      await close(tester);
    });

    onWindows('a resized window keeps the ink of a fitted page', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.byTooltip(RegExp('התאם לעמוד שלם')).first);
      await settle(tester);
      expect(pages(tester), settled);
      tester.view.physicalSize = const Size(1000, 700);
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(pages(tester), gray);
      }
      await settle(tester);
      expect(pages(tester), settled);
      await close(tester);
    });

    onWindows('opening makes one image for each page', (tester) async {
      final made = await created(
        () => open(tester, size: const Size(700, 900)),
      );
      expect(pages(tester), settled);
      final width = (pages(tester).first as DafTextImagePage).pixelWidth.ceil();
      expect(made.toSet(), {width, if (clearType) 3 * width});
      // כל עמוד שהוצג הוכן פעם אחת.
      final count = pages(tester).length;
      expect(made.where((w) => w == width), hasLength(count));
      expect(
        made.where((w) => w == 3 * width),
        hasLength(clearType ? count : 0),
      );
      await close(tester);
    });

    onWindows('pages that enter during a continuous zoom get no image', (
      tester,
    ) async {
      final stems = [
        for (final daf in 'ב ג ד ה ו ז ח ט י יא יב יג'.split(' ')) ...[
          '$daf-א',
          '$daf-ב',
        ],
      ];
      await open(tester, stems: stems, initial: 'יא-א');
      for (var i = 0; i < 3; i++) {
        await zoomOut(tester, 250);
      }
      await settle(tester);
      expect(pages(tester), settled);
      Set<String> shown() => {for (final p in pages(tester)) p.page.page};
      await zoomOut(tester, 16);
      await zoomOut(tester, 16);
      await zoomOut(tester, 16);
      expect(pages(tester), plain);
      // רק עמודים שנכנסים מכאן והלאה נולדים בתוך התנועה.
      final before = shown();
      final made = await created(() async {
        for (var i = 0; i < 6; i++) {
          await zoomOut(tester, 0);
          for (var frame = 0; frame < 6; frame++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump(const Duration(milliseconds: 16));
            expect(pages(tester), plain);
          }
        }
        await until(tester, () => shown().difference(before).isNotEmpty);
        expect(pages(tester), plain);
      });
      expect(made, isEmpty);
      await settle(tester);
      expect(pages(tester), settled);
      await close(tester);
    });

    onWindows('many turns leave only the images of the shown pages', (
      tester,
    ) async {
      final alive = <ui.Image>{};
      final (create, dispose) = (ui.Image.onCreate, ui.Image.onDispose);
      ui.Image.onCreate = alive.add;
      ui.Image.onDispose = alive.remove;
      try {
        await open(tester);
        await bookView(tester);
        final turn = tester.widget<DafBookTurn>(find.byType(DafBookTurn));
        for (var i = 0; i < 12; i++) {
          final before = pages(tester).first.page.page;
          await tester.sendKeyEvent(
            i.isEven
                ? LogicalKeyboardKey.arrowLeft
                : LogicalKeyboardKey.arrowRight,
          );
          for (var k = 0; k < 100; k++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 1)),
            );
            await tester.pump(const Duration(milliseconds: 16));
            if (k > 2 && !turn.controller.isTurning) break;
          }
          expect(pages(tester).first.page.page, isNot(before));
        }
        await settle(tester);
        expect(alive, {
          for (final page in pages(tester))
            (page as DafTextImagePage).debugImage,
        });
        await close(tester);
        expect(alive, isEmpty);
      } finally {
        ui.Image.onCreate = create;
        ui.Image.onDispose = dispose;
      }
    });

    onWindows('a theme changed while reading', (tester) async {
      await open(tester);
      await bookView(tester);
      final light = pages(tester).cast<DafTextImagePage>();
      final images = [for (final page in light) page.debugImage!];
      await open(tester, brightness: Brightness.dark);
      expect(images.every((image) => image.debugDisposed), isTrue);
      // טקסט בהיר על כהה לא מחוזק: באפור העמוד כמו בלי השינוי.
      expect(pages(tester), clearType ? settled : plain);
      expect(
        pages(tester).every((page) => page.style.paper.computeLuminance() < .5),
        isTrue,
      );
      await open(tester);
      expect(pages(tester), settled);
      expect(pages(tester).first.style, light.first.style);
      await close(tester);
    });

    onWindows('above 1.5 pixels per point nothing changes', (tester) async {
      await open(tester, pixelRatio: 1.75);
      await bookView(tester);
      final made = await created(() async {
        for (var i = 0; i < 4; i++) {
          await zoomOut(tester, 250);
          expect(pages(tester), plain);
        }
      });
      expect(made, isEmpty);
      expect(reads, 0);
      await close(tester);
    });
  }
}
