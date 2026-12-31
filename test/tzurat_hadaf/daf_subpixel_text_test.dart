import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_inked_page.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_small_page_ink.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_subpixel_text.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../helpers/memory_settings_cache.dart';
import 'talmud_daf_test_support.dart';

const _screen = Size(440, 640);
const _paper = Color(0xFFFFF7F4), _ink = Color(0xFF1D1B14);

DafPreparedPage _prepare({Color paper = _paper, Color ink = _ink}) {
  final page = DafPreparedPage.prepare(
    DafPage.fromJson(pageJson('ברכות', 'ב.')),
    style: DafStyle(paper: paper, ink: ink),
  );
  addTearDown(page.dispose);
  return page;
}

/// סופר ציורי טקסט שמחוץ ל-paintPage, כלומר את הדיו השני.
class _SecondInk extends DafPageWrapper {
  _SecondInk(super.source);
  int count = 0;

  @override
  void paintPage(
    Canvas canvas,
    Rect dst, {
    Rect? visible,
    List<DafDecoration> decorations = const [],
  }) =>
      source.paintPage(canvas, dst, visible: visible, decorations: decorations);

  @override
  void paintContent(Canvas canvas, {Rect? visible}) {
    count++;
    super.paintContent(canvas, visible: visible);
  }

  @override
  void dispose() {}
}

/// הפיקסלים של המסך, בלי האלפא.
class _Shot {
  _Shot(this.data);
  final Uint8List data;

  (int, int, int) at(int x, int y) {
    final i = (y * _screen.width.toInt() + x) * 4;
    return (data[i], data[i + 1], data[i + 2]);
  }

  Iterable<(int, int, int)> get pixels sync* {
    for (var i = 0; i < data.length; i += 4) {
      yield (data[i], data[i + 1], data[i + 2]);
    }
  }

  /// כמה פיקסלים אינם על הקו שבין הנייר לדיו, כלומר צבעוניים.
  int coloured(Color paper, Color ink) {
    double cover(int v, double paper, double ink) =>
        (v / 255 - paper) / (ink - paper);
    return pixels.where((p) {
      final r = cover(p.$1, paper.r, ink.r), b = cover(p.$3, paper.b, ink.b);
      return (r - b).abs() > .1;
    }).length;
  }

  /// סך המרחק מהנייר, בכל הערוצים.
  double inkSum(Color paper) => pixels.fold(
    0.0,
    (sum, p) =>
        sum +
        (p.$1 - paper.r * 255).abs() +
        (p.$2 - paper.g * 255).abs() +
        (p.$3 - paper.b * 255).abs(),
  );
}

void main() {
  late DafSubpixels rgb, bgr;

  setUpAll(() async {
    final program = await ui.FragmentProgram.fromAsset(
      DafSubpixels.shaderAsset,
    );
    rgb = DafSubpixels(program);
    bgr = DafSubpixels(program, bgr: true);
  });

  final screenKey = GlobalKey();

  Future<void> pump(
    WidgetTester tester,
    DafPreparedPage page, {
    DafSubpixels? subpixels,
    Offset offset = const Offset(20, 20),
    double scale = 1,
    double? screenWidth,
    double pixelRatio = 1,
    List<DafDecoration> decorations = const [],
  }) async {
    tester.view.devicePixelRatio = pixelRatio;
    tester.view.physicalSize = _screen * pixelRatio;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: screenKey,
        child: ColoredBox(
          color: page.style.paper,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Stack(
              children: [
                Positioned(
                  width: 400,
                  height: 600,
                  child: Transform(
                    transform: Matrix4.identity()
                      ..translateByDouble(offset.dx, offset.dy, 0, 1)
                      ..scaleByDouble(scale, scale, 1, 1),
                    child: DafSmallPageInk(
                      page: page,
                      screenWidth: screenWidth ?? 400 * scale,
                      subpixels: subpixels,
                      builder: (page) =>
                          DafPageView(page: page, decorations: decorations),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<_Shot> shot(WidgetTester tester) async =>
      (await tester.runAsync(() async {
        final boundary =
            screenKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return _Shot(data!.buffer.asUint8List());
      }))!;

  DafPreparedPage shown(WidgetTester tester) =>
      tester.widget<DafPageView>(find.byType(DafPageView)).page;
  ui.Image imageOf(WidgetTester tester) =>
      (shown(tester) as DafSubpixelPage).debugImage!;

  for (final (name, paper, ink) in [
    ('light', _paper, _ink),
    ('dark', const Color(0xFF1C1B1F), const Color(0xFFE6E1E5)),
  ]) {
    testWidgets('$name: subpixel text is coloured and keeps the ink weight', (
      tester,
    ) async {
      final page = _prepare(paper: paper, ink: ink);
      await pump(tester, page);
      final gray = await shot(tester);
      await pump(tester, page, subpixels: rgb);
      final crisp = await shot(tester);

      expect(gray.coloured(paper, ink), 0);
      expect(crisp.coloured(paper, ink), greaterThan(50));
      expect(crisp.at(220, 400), gray.at(220, 400));
      expect(
        crisp.inkSum(paper) / gray.inkSum(paper),
        inInclusiveRange(.95, 1.05),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('the left edge of a dark letter is red in RGB, blue in BGR', (
    tester,
  ) async {
    const white = Color(0xFFFFFFFF), black = Color(0xFF000000);
    final page = _prepare(paper: white, ink: black);
    Future<int> redness(DafSubpixels subpixels) async {
      await pump(tester, page, subpixels: subpixels);
      final screen = await shot(tester);
      var sum = 0;
      for (var y = 0; y < _screen.height; y++) {
        for (var x = 1; x < _screen.width - 1; x++) {
          final (r, _, b) = screen.at(x, y);
          if (screen.at(x - 1, y).$2 > 240 && screen.at(x + 1, y).$2 < 60) {
            sum += r - b;
          }
        }
      }
      return sum;
    }

    expect(await redness(rgb), greaterThan(1000));
    expect(await redness(bgr), lessThan(-1000));
  });

  testWidgets('BGR is the mirror of RGB', (tester) async {
    const white = Color(0xFFFFFFFF), black = Color(0xFF000000);
    final page = _prepare(paper: white, ink: black);
    await pump(tester, page, subpixels: rgb);
    final a = (await shot(tester)).pixels.toList();
    await pump(tester, page, subpixels: bgr);
    final b = (await shot(tester)).pixels.toList();
    expect(b, [for (final (r, g, blue) in a) (blue, g, r)]);
    expect(a, isNot(b));
  });

  testWidgets('a large page is painted as without subpixels', (tester) async {
    final page = _prepare();
    await pump(tester, page, screenWidth: 1200);
    final plain = await shot(tester);
    await pump(tester, page, screenWidth: 1200, subpixels: rgb);
    expect(shown(tester), same(page));
    expect((await shot(tester)).data, plain.data);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a high density screen gets gray text', (tester) async {
    final page = _prepare();
    await pump(tester, page, subpixels: rgb, pixelRatio: 1.5);
    expect(shown(tester), isA<DafSubpixelPage>());
    await pump(tester, page, subpixels: rgb, pixelRatio: 1.75);
    expect(shown(tester), same(page));
  });

  testWidgets('a page on translucent paper gets gray text', (tester) async {
    final page = _prepare(paper: _paper.withValues(alpha: .5));
    await pump(tester, page, subpixels: rgb);
    expect(shown(tester), same(page));
  });

  testWidgets('only dark text is inked twice in subpixels', (tester) async {
    final dark = _SecondInk(_prepare());
    await pump(tester, dark, subpixels: rgb);
    expect(dark.count, 1);
    final light = _SecondInk(
      _prepare(paper: const Color(0xFF1C1B1F), ink: const Color(0xFFE6E1E5)),
    );
    await pump(tester, light, subpixels: rgb);
    expect(light.count, 0);
  });

  testWidgets('a screen turned to portrait gets gray text', (tester) async {
    addTearDown(tester.view.display.reset);
    final page = _prepare();
    tester.view.display.size = const Size(1080, 1920);
    await pump(tester, page, subpixels: rgb);
    expect(shown(tester), same(page));
    tester.view.display.size = const Size(1920, 1080);
    await pump(tester, page, subpixels: rgb);
    expect(shown(tester), isA<DafSubpixelPage>());
  });

  testWidgets('a fractional position shows the same pixels, moved whole', (
    tester,
  ) async {
    final page = _prepare();
    await pump(tester, page, subpixels: rgb);
    final image = imageOf(tester);
    final whole = await shot(tester);
    for (final (offset, dx, dy) in const [
      (Offset(20.3, 20.4), 0, 0),
      (Offset(19.7, 23.8), 0, 4),
      (Offset(20.25, 31.5), 0, 12),
      (Offset(26.5, 20.5), 7, 1),
    ]) {
      await pump(tester, page, subpixels: rgb, offset: offset);
      // הזזה בלבד לא מציירת את העמוד מחדש.
      expect(imageOf(tester), same(image));
      final moved = await shot(tester);
      var different = 0;
      for (var y = 40; y < 560; y++) {
        for (var x = 40; x < 400; x++) {
          if (moved.at(x + dx, y + dy) != whole.at(x, y)) different++;
        }
      }
      expect(different, 0, reason: '$offset');
    }
  });

  testWidgets('a scaled viewer shows one image pixel per screen pixel', (
    tester,
  ) async {
    final page = _prepare();
    await pump(tester, page, subpixels: rgb, scale: .77);
    final crisp = await shot(tester);
    final image = imageOf(tester);
    expect(image.width, 308);
    final data = (await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    ))!;
    var different = 0;
    for (var y = 5; y < 450; y++) {
      for (var x = 5; x < 300; x++) {
        final i = (y * image.width + x) * 4;
        final pixel = (
          data.getUint8(i),
          data.getUint8(i + 1),
          data.getUint8(i + 2),
        );
        if (crisp.at(x + 20, y + 20) != pixel) different++;
      }
    }
    expect(different, 0);
  });

  testWidgets('a new size or a new page replaces the image', (tester) async {
    final page = _prepare(), other = _prepare();
    await pump(tester, page, subpixels: rgb);
    final first = imageOf(tester);
    await pump(tester, page, subpixels: rgb, scale: .9);
    final second = imageOf(tester);
    expect(first.debugDisposed, isTrue);
    expect(second.width, 360);
    await pump(tester, other, subpixels: rgb, scale: .9);
    final third = imageOf(tester);
    expect((shown(tester) as DafSubpixelPage).source, same(other));
    expect(second.debugDisposed, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(third.debugDisposed, isTrue);
  });

  testWidgets('decorations are part of the subpixel page', (tester) async {
    const yellow = (255, 255, 0);
    final page = _prepare();
    await pump(tester, page, subpixels: rgb);
    final first = imageOf(tester);
    expect((await shot(tester)).pixels.where((p) => p == yellow), isEmpty);
    List<DafDecoration> marks() => [
      DafDecoration(
        range: DafTextRange(page.drawnElements.first, 0, 4),
        color: const Color(0xFFFFFF00),
      ),
    ];
    await pump(tester, page, subpixels: rgb, decorations: marks());
    final marked = imageOf(tester);
    expect(first.debugDisposed, isTrue);
    expect((await shot(tester)).pixels.where((p) => p == yellow), isNotEmpty);

    await pump(tester, page, subpixels: rgb, decorations: marks());
    expect(imageOf(tester), same(marked));
  });

  testWidgets('selection and semantics work on the subpixel page', (
    tester,
  ) async {
    final page = _prepare();
    final selection = DafSelectionController(
      length: 1,
      loader: (_) async => page.page,
    )..register(0, page.page);
    addTearDown(selection.dispose);
    final semantics = tester.ensureSemantics();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: DafSmallPageInk(
          page: page,
          screenWidth: 400,
          subpixels: rgb,
          builder: (page) => DafSelectablePage(
            page: page,
            index: 0,
            selection: selection,
            semanticsLabel: 'עמוד',
            onHandleDrag: (_, _) {},
          ),
        ),
      ),
    );
    expect(shown(tester), isA<DafSubpixelPage>());
    final element = page.drawnElements.first;
    selection
      ..begin(0, element, 0)
      ..extend(0, element, 4);
    await tester.pump();
    expect(find.bySemanticsLabel('עמוד'), findsOneWidget);
    expect(find.bySemanticsLabel('תחילת הבחירה'), findsOneWidget);
    expect(find.bySemanticsLabel('סוף הבחירה'), findsOneWidget);
    semantics.dispose();
  });

  group('reader', () {
    setUp(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
      final saved = DafSubpixels.debugLoad;
      DafSubpixels.debugLoad = () async => rgb;
      addTearDown(() => DafSubpixels.debugLoad = saved);
    });

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 40));
      }
    }

    Future<void> open(
      WidgetTester tester,
      List<String> stems,
      String initial,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 768);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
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
      await settle(tester);
    }

    List<DafPreparedPage> pages(WidgetTester tester) => [
      for (final view in tester.widgetList<DafPageView>(
        find.byType(DafPageView),
      ))
        view.page,
    ];

    testWidgets('a spread is in subpixels, also while turning', (tester) async {
      await open(tester, [
        'ב-א', 'ב-ב', 'ג-א', 'ג-ב', 'ד-א', 'ד-ב', //
      ], 'ב-ב');
      await tester.tap(find.byTooltip('תצוגת ספר').first);
      await settle(tester);
      expect(pages(tester), hasLength(2));
      expect(pages(tester), everyElement(isA<DafSubpixelPage>()));

      final turn = tester.widget<DafBookTurn>(find.byType(DafBookTurn));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(turn.controller.isTurning, isTrue);
      for (var frame = 0; turn.controller.isTurning && frame < 100; frame++) {
        expect(pages(tester), everyElement(isA<DafSubpixelPage>()));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await settle(tester);
      expect(turn.controller.isTurning, isFalse);
      expect(pages(tester).first.page.page, 'ג-ב');
      expect(pages(tester), everyElement(isA<DafSubpixelPage>()));
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    });

    testWidgets('one zoom step keeps the second ink, a pinch does not', (
      tester,
    ) async {
      await open(tester, ['ב-א', 'ב-ב', 'ג-א', 'ג-ב'], 'ב-א');
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byTooltip('הקטנה').first);
        await settle(tester);
      }
      expect(pages(tester), everyElement(isA<DafSubpixelPage>()));
      Future<void> step(int milliseconds) async {
        await tester.tap(find.byTooltip('הקטנה').first);
        await tester.pump(Duration(milliseconds: milliseconds));
        expect(pages(tester), isNotEmpty);
      }

      final inked = everyElement(isA<DafInkedPage>());
      final plain = everyElement(isNot(isA<DafPageWrapper>()));
      await step(16);
      expect(pages(tester), inked);
      await step(120);
      expect(pages(tester), inked);
      // מהשינוי השלישי זו תנועה רצופה, גם כשהמחשב איטי ופריים מתעכב.
      await step(16);
      expect(pages(tester), plain);
      await step(150);
      expect(pages(tester), plain);
      await settle(tester);
      expect(pages(tester), everyElement(isA<DafSubpixelPage>()));
      // התנועה נגמרה: שינוי בודד אחריה שוב מחוזק.
      await step(16);
      expect(pages(tester), inked);
      await settle(tester);
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('a resized window keeps the second ink of a fitted page', (
      tester,
    ) async {
      await open(tester, ['ב-א', 'ב-ב', 'ג-א', 'ג-ב'], 'ב-א');
      await tester.tap(find.byTooltip(RegExp('התאם לעמוד שלם')).first);
      await settle(tester);
      expect(pages(tester), everyElement(isA<DafSubpixelPage>()));
      tester.view.physicalSize = const Size(1000, 700);
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(pages(tester), isNotEmpty);
        expect(pages(tester), everyElement(isA<DafInkedPage>()));
      }
      await settle(tester);
      expect(pages(tester), everyElement(isA<DafSubpixelPage>()));
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('zooming far into the book stays gray until it settles', (
      tester,
    ) async {
      final stems = [
        for (final daf in 'ב ג ד ה ו ז ח ט י יא יב יג'.split(' ')) ...[
          '$daf-א',
          '$daf-ב',
        ],
      ];
      await open(tester, stems, 'יא-א');
      // בהתאמה לרוחב העמוד גדול מכדי שיצויר בתת־פיקסלים.
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byTooltip('הקטנה').first);
        await settle(tester);
      }
      expect(pages(tester), isNotEmpty);
      expect(pages(tester), everyElement(isA<DafSubpixelPage>()));
      var shownWhileZooming = 0;
      for (var i = 0; i < 4; i++) {
        await tester.tap(find.byTooltip('הקטנה').first);
        for (var frame = 0; frame < 3; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          // עמוד שעוד נטען אינו מצויר כלל.
          shownWhileZooming += pages(tester).length;
          expect(pages(tester), everyElement(isNot(isA<DafSubpixelPage>())));
        }
      }
      expect(shownWhileZooming, greaterThan(0));
      await settle(tester);
      expect(pages(tester), isNotEmpty);
      expect(pages(tester), everyElement(isA<DafSubpixelPage>()));
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    });
  });
}
