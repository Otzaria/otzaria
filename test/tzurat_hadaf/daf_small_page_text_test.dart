// הטקסט של עמוד קטן ב-Windows: תמונה מוכנה, בגווני אפור או בתת־פיקסלים.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_page_resizes.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_page_wrapper.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_small_page_text.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_subpixels.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_text_image_page.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'talmud_daf_test_support.dart';

const _screen = Size(440, 640);
const _paper = Color(0xFFFFF7F4), _ink = Color(0xFF1D1B14);
const _darkPaper = Color(0xFF1C1B1F), _lightInk = Color(0xFFE6E1E5);

/// שורת טקסט, כותרת במסגרת, קו מפריד ותרשים.
Map<String, Object?> _graphicsPage() {
  final json = pageJson('ברכות', 'ב.');
  final line = (json['els']! as List).single as Map<String, Object?>;
  return {
    ...json,
    'v': 2,
    'els': [
      line,
      {
        ...line,
        'c': ['header'],
        'r': 20,
        't': 5,
        'w': 60,
        'h': 10,
        'bw': 2.0,
      },
      {
        'c': ['rule'],
        'r': 15.3,
        't': 40.1,
        'w': 60,
        'h': .13,
        'runs': <Object>[],
      },
      {
        'c': ['diagram'],
        'l': 10.2,
        't': 50.1,
        'w': 30,
        'h': 20,
        'diagram': {'w': 3, 'h': 2, 'bits': 'oOA=', 'source': 'x'},
        'runs': [
          ['ציור', <String>[]],
        ],
      },
    ],
  };
}

/// אותיות אמיתיות; גופן הבדיקה הוא ריבועים מלאים, בלי קצוות מוחלקים.
late final DafFonts _fonts;

DafPreparedPage _prepare({
  Color paper = _paper,
  Color ink = _ink,
  Map<String, Object?>? json,
  bool recorded = false,
}) {
  final page = DafPreparedPage.prepare(
    DafPage.fromJson(json ?? pageJson('ברכות', 'ב.')),
    style: DafStyle(paper: paper, ink: ink, fonts: _fonts),
  );
  if (recorded) page.prepareDrawing();
  addTearDown(page.dispose);
  return page;
}

/// מחזיק את [DafPageResizes] כמו הקורא.
class _Reader extends StatefulWidget {
  const _Reader({super.key, required this.builder});
  final Widget Function(DafPageResizes resizes) builder;
  @override
  State<_Reader> createState() => _ReaderState();
}

class _ReaderState extends State<_Reader> {
  final _resizes = DafPageResizes();
  @override
  void dispose() {
    _resizes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_resizes);
}

/// המקומות על המסך שיש בהם אותיות, כשהעמוד ב-(20, 20) וברוחב 400.
List<Rect> _textBoxes(DafPreparedPage page) {
  final onScreen = page.paintTransform(const Rect.fromLTWH(20, 20, 400, 600));
  return [
    for (final element in page.drawnElements)
      for (final box in page.boxesForRange(
        element,
        0,
        page.page.elements[element].text.length,
      ))
        MatrixUtils.transformRect(onScreen, box).inflate(4),
  ];
}

/// סופר כמה פעמים תוכן העמוד צויר כדי להכין תמונה.
class _Counting extends DafPageWrapper {
  _Counting(super.source);
  int renders = 0;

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
    renders++;
    super.paintContent(canvas, visible: visible);
  }

  @override
  void dispose() {}
}

/// הפיקסלים של המסך, בלי האלפא.
class _Shot {
  _Shot(this.data);
  final List<int> data;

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
  var reads = 0;
  FutureOr<DafSubpixels?> Function() clearType = () => null;

  setUpAll(() async {
    _fonts = (await TalmudDafFontLoader.load(face: DafSquareFace.frankRuehl))
        .fonts;
    final program = await ui.FragmentProgram.fromAsset(
      DafSubpixels.shaderAsset,
    );
    rgb = DafSubpixels(program);
    bgr = DafSubpixels(program, bgr: true);
  });

  setUp(() {
    reads = 0;
    clearType = () => null;
    final saved = DafSubpixels.debugRead;
    DafSubpixels.debugRead = () {
      reads++;
      return clearType();
    };
    addTearDown(() => DafSubpixels.debugRead = saved);
  });

  final screenKey = GlobalKey();
  var builds = 0;

  Future<void> pump(
    WidgetTester tester,
    DafPreparedPage page, {
    Offset offset = const Offset(20, 20),
    double scale = 1,
    double? screenWidth,
    double pixelRatio = 1,
    List<DafDecoration> decorations = const [],
    Key? key,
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
                    child: _Reader(
                      key: key,
                      builder: (resizes) => DafSmallPageText(
                        page: page,
                        screenWidth: screenWidth ?? 400 * scale,
                        resizes: resizes,
                        builder: (page) {
                          builds++;
                          return DafPageView(
                            page: page,
                            decorations: decorations,
                          );
                        },
                      ),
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

  /// העמוד כמו שהוא בלי השינוי, באותו מקום.
  Future<_Shot> plainShot(
    WidgetTester tester,
    DafPreparedPage page, {
    List<DafDecoration> decorations = const [],
  }) async {
    await pump(
      tester,
      page,
      screenWidth: 1200,
      decorations: decorations,
      key: UniqueKey(),
    );
    expect(
      tester.widget<DafPageView>(find.byType(DafPageView)).page,
      same(page),
    );
    return shot(tester);
  }

  DafPreparedPage shown(WidgetTester tester) =>
      tester.widget<DafPageView>(find.byType(DafPageView)).page;
  ui.Image imageOf(WidgetTester tester) =>
      (shown(tester) as DafTextImagePage).debugImage!;

  final gray = isA<DafTextImagePage>().having(
    (p) => p.subpixels,
    'subpixels',
    isNull,
  );
  final coloured = isA<DafTextImagePage>().having(
    (p) => p.subpixels,
    'subpixels',
    isNotNull,
  );

  /// [realFonts]: המידות תלויות במנוע הגופנים, ולכן רק במחשב Windows.
  void onWindows(
    String name,
    WidgetTesterCallback body, {
    bool realFonts = false,
  }) => testWidgets(
    name,
    body,
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    skip: realFonts && !Platform.isWindows,
  );

  /// הריצה בשני המסלולים: ClearType כבוי ודלוק.
  void inBoth(String name, WidgetTesterCallback body) {
    onWindows('gray: $name', body);
    onWindows('ClearType: $name', (tester) {
      clearType = () => rgb;
      return body(tester);
    });
  }

  for (final recorded in [false, true]) {
    onWindows('gray text is as dark as text painted twice '
        '(recorded: $recorded)', (tester) async {
      final page = _prepare(recorded: recorded);
      final plain = await plainShot(tester, page);
      await pump(tester, page);
      expect(shown(tester), gray);
      final small = await shot(tester);
      // סכום ולא פיקסל מול פיקסל: אות עשויה להתעגל לרבע פיקסל אחר.
      final text = _textBoxes(page);
      var once = 0.0, twice = 0.0, painted = 0.0;
      for (var y = 0; y < _screen.height; y++) {
        for (var x = 0; x < _screen.width; x++) {
          if (!text.any((box) => box.contains(Offset(x + .5, y + .5)))) {
            continue;
          }
          double cover(_Shot screen) =>
              (_paper.g - screen.at(x, y).$2 / 255) / (_paper.g - _ink.g);
          final before = cover(plain);
          once += before;
          twice += before * (2 - before);
          painted += cover(small);
        }
      }
      expect(painted / twice, closeTo(1, .03));
      expect(twice / once, greaterThan(1.1));
    }, realFonts: true);

    inBoth('frames, rules and diagrams are as without the change '
        '(recorded: $recorded)', (tester) async {
      final page = _prepare(json: _graphicsPage(), recorded: recorded);
      final plain = await plainShot(tester, page);
      await pump(tester, page);
      expect(shown(tester), isA<DafTextImagePage>());
      final small = await shot(tester);

      final text = _textBoxes(page);
      expect(text, isNotEmpty);
      var graphics = 0, letters = 0;
      for (var y = 0; y < _screen.height; y++) {
        for (var x = 0; x < _screen.width; x++) {
          final at = Offset(x + .5, y + .5);
          if (text.any((box) => box.contains(at))) {
            if (small.at(x, y) != plain.at(x, y)) letters++;
            continue;
          }
          expect(small.at(x, y), plain.at(x, y), reason: '$x,$y');
          if (plain.at(x, y).$1 < 200) graphics++;
        }
      }
      expect(letters, greaterThan(50));
      expect(graphics, greaterThan(1000));
    });
  }

  inBoth('decorations lie under and over the text, and keep the image', (
    tester,
  ) async {
    const yellow = Color(0xFFFFFF00), blue = Color(0xFF0000FF);
    final page = _Counting(_prepare());
    List<DafDecoration> marks(Color color, {required bool above}) => [
      DafDecoration(
        range: DafTextRange(page.drawnElements.first, 0, 7),
        color: color,
        aboveText: above,
      ),
    ];
    await pump(tester, page);
    final image = imageOf(tester);
    expect(page.renders, 1);

    await pump(tester, page, decorations: marks(yellow, above: false));
    final under = await shot(tester);
    expect(
      under.pixels.where((p) => p == (255, 255, 0)).length,
      greaterThan(100),
    );
    final box = page.decorationRects(marks(yellow, above: false).single).first;
    final area = MatrixUtils.transformRect(
      page.paintTransform(const Rect.fromLTWH(20, 20, 400, 600)),
      box,
    );
    Iterable<(int, int, int)> inside(_Shot screen) sync* {
      for (var y = area.top.ceil(); y < area.bottom.floor(); y++) {
        for (var x = area.left.ceil(); x < area.right.floor(); x++) {
          yield screen.at(x, y);
        }
      }
    }

    // האותיות נראות מעל הסימון שמתחתיהן, ומכוסות בסימון שמעליהן.
    expect(inside(under).where((p) => p.$1 < 120), isNotEmpty);
    await pump(tester, page, decorations: marks(blue, above: true));
    expect(inside(await shot(tester)).toSet(), {(0, 0, 255)});

    expect(imageOf(tester), same(image));
    expect(page.renders, 1);
  });

  for (final (name, paper, ink) in [
    ('light', _paper, _ink),
    ('dark', _darkPaper, _lightInk),
  ]) {
    onWindows('$name: ClearType text is coloured and keeps the ink weight', (
      tester,
    ) async {
      final page = _prepare(paper: paper, ink: ink);
      final dark = paper == _darkPaper;
      // בערכה כהה הטקסט באפור נשאר כמו שהוא, וזה גם המשקל של ClearType.
      await pump(tester, page, key: UniqueKey());
      expect(shown(tester), dark ? same(page) : gray);
      final before = await shot(tester);
      clearType = () => rgb;
      await pump(tester, page, key: UniqueKey());
      expect(shown(tester), coloured);
      final crisp = await shot(tester);

      expect(before.coloured(paper, ink), 0);
      expect(crisp.coloured(paper, ink), greaterThan(50));
      expect(crisp.at(220, 400), before.at(220, 400));
      expect(
        crisp.inkSum(paper) / before.inkSum(paper),
        inInclusiveRange(.95, 1.05),
      );
    }, realFonts: true);
  }

  onWindows('the left edge of a dark letter is red in RGB, blue in BGR', (
    tester,
  ) async {
    const white = Color(0xFFFFFFFF), black = Color(0xFF000000);
    final page = _prepare(paper: white, ink: black);
    Future<_Shot> of(DafSubpixels subpixels) async {
      clearType = () => subpixels;
      await pump(tester, page, key: UniqueKey());
      return shot(tester);
    }

    int redness(_Shot screen) {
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

    final a = await of(rgb), b = await of(bgr);
    expect(redness(a), greaterThan(200));
    expect(redness(b), lessThan(-200));
    expect(b.pixels, [for (final (r, g, blue) in a.pixels) (blue, g, r)]);
  });

  group('the page is untouched', () {
    Future<void> expectUntouched(
      WidgetTester tester,
      DafPreparedPage page, {
      double? screenWidth,
      double pixelRatio = 1,
      bool asks = false,
    }) async {
      builds = 0;
      Future<void> at(double width) =>
          pump(tester, page, screenWidth: width, pixelRatio: pixelRatio);
      final width = screenWidth ?? 400;
      await at(width);
      for (var step = 1; step < 5; step++) {
        await at(width + step);
        expect(shown(tester), same(page));
      }
      // בלי טיימר ובלי setState: רק חמש הבניות שהבדיקה עצמה ביקשה.
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(builds, 5);
      expect(shown(tester), same(page));
      if (!asks) expect(reads, 0);
    }

    for (final clear in [false, true]) {
      final mode = clear ? 'ClearType' : 'gray';
      void check(String name, WidgetTesterCallback body) =>
          onWindows('$mode: $name', (tester) {
            if (clear) clearType = () => Future.value(rgb);
            return body(tester);
          });

      check('above 1.5 pixels per point', (tester) async {
        await expectUntouched(tester, _prepare(), pixelRatio: 1.75);
      });
      check('when it is wide', (tester) async {
        await expectUntouched(tester, _prepare(), screenWidth: 1200);
      });
      check('on translucent paper', (tester) async {
        await expectUntouched(
          tester,
          _prepare(paper: _paper.withValues(alpha: .5)),
        );
      });
      testWidgets('$mode: on another platform', (tester) async {
        if (clear) clearType = () => Future.value(rgb);
        await expectUntouched(tester, _prepare());
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));
    }

    onWindows('gray: in a dark theme', (tester) async {
      await pump(tester, _prepare(paper: _darkPaper, ink: _lightInk));
      expect(shown(tester), isNot(isA<DafTextImagePage>()));
    });
  });

  inBoth('1.5 pixels per point still counts', (tester) async {
    await pump(tester, _prepare(), pixelRatio: 1.5);
    expect(shown(tester), isA<DafTextImagePage>());
    expect(imageOf(tester).width, 600);
  });

  onWindows('a screen turned to portrait gets gray text', (tester) async {
    addTearDown(tester.view.display.reset);
    clearType = () => rgb;
    final page = _prepare();
    tester.view.display.size = const Size(1080, 1920);
    await pump(tester, page);
    expect(shown(tester), gray);
    tester.view.display.size = const Size(1920, 1080);
    await pump(tester, page);
    expect(shown(tester), coloured);
  });

  onWindows(
    'until ClearType is known the page is plain, and one image is made',
    (tester) async {
      final answer = Completer<DafSubpixels?>();
      clearType = () => answer.future;
      final page = _Counting(_prepare());
      await pump(tester, page);
      await pump(tester, page, offset: const Offset(21, 20));
      expect(shown(tester), same(page));
      expect(page.renders, 0);
      answer.complete(rgb);
      await tester.pump();
      await tester.pump();
      expect(shown(tester), coloured);
      expect(page.renders, 1);
      expect(reads, 1);
    },
  );

  onWindows('a page closed before ClearType is known', (tester) async {
    final answer = Completer<DafSubpixels?>();
    clearType = () => answer.future;
    await pump(tester, _prepare());
    await tester.pumpWidget(const SizedBox());
    answer.complete(rgb);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  for (final scale in const [1.0, .77]) {
    inBoth('at scale $scale a fractional position shows the same pixels, '
        'moved whole', (tester) async {
      final page = _Counting(_prepare());
      await pump(tester, page, scale: scale);
      final whole = await shot(tester);
      for (final (offset, dx, dy) in const [
        (Offset(20.3, 20.4), 0, 0),
        (Offset(19.7, 23.8), 0, 4),
        (Offset(20.25, 31.5), 0, 12),
        (Offset(26.5, 20.5), 7, 1),
      ]) {
        // הזזה משנה את הזום בשגיאת עיגול.
        await pump(
          tester,
          page,
          offset: offset,
          scale: scale,
          screenWidth: 400 * scale * (1 + 1e-12 * dy),
        );
        final moved = await shot(tester);
        var different = 0;
        for (var y = 40; y < 20 + 560 * scale; y++) {
          for (var x = 40; x < 10 + 390 * scale; x++) {
            if (moved.at(x + dx, y + dy) != whole.at(x, y)) different++;
          }
        }
        expect(different, 0, reason: '$offset');
      }
      // הזזה בלבד לא מכינה את הטקסט מחדש.
      expect(page.renders, 1);
    });
  }

  inBoth('a scaled viewer shows one image pixel per screen pixel', (
    tester,
  ) async {
    final page = _prepare();
    await pump(tester, page, scale: .77);
    final screen = await shot(tester);
    final image = imageOf(tester);
    expect(image.width, 308);
    final data = (await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawStraightRgba),
    ))!;
    final isGray = (shown(tester) as DafTextImagePage).subpixels == null;
    var different = 0;
    for (var y = 5; y < 450; y++) {
      for (var x = 5; x < 300; x++) {
        final i = (y * image.width + x) * 4;
        final (r, g, b) = screen.at(x + 20, y + 20);
        for (final (channel, value, paper, ink) in [
          (0, r, _paper.r, _ink.r),
          (1, g, _paper.g, _ink.g),
          (2, b, _paper.b, _ink.b),
        ]) {
          final a = data.getUint8(i + (isGray ? 3 : channel)) / 255;
          final light = isGray ? (1 - a) * (1 - a) : 1 - a;
          final expected = (ink + (paper - ink) * light) * 255;
          if ((value - expected).abs() > 2.5) different++;
        }
      }
    }
    expect(different, 0);
  });

  inBoth('a new size or a new page replaces the image', (tester) async {
    final page = _prepare(), other = _prepare();
    await pump(tester, page);
    final first = imageOf(tester);
    await pump(tester, page, scale: .9);
    await tester.pump(const Duration(milliseconds: 250));
    final second = imageOf(tester);
    expect(first.debugDisposed, isTrue);
    expect(second.width, 360);
    await pump(tester, other, scale: .9);
    final third = imageOf(tester);
    expect((shown(tester) as DafTextImagePage).source, same(other));
    expect(second.debugDisposed, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(third.debugDisposed, isTrue);
  });

  inBoth('moving to a dense screen and back', (tester) async {
    final page = _prepare();
    await pump(tester, page);
    final first = imageOf(tester);
    await pump(tester, page, pixelRatio: 1.75);
    expect(shown(tester), same(page));
    expect(first.debugDisposed, isTrue);
    await tester.pump(const Duration(seconds: 2));
    expect(shown(tester), same(page));
    await pump(tester, page);
    expect(shown(tester), isA<DafTextImagePage>());
    expect(imageOf(tester).debugDisposed, isFalse);
  });

  onWindows('when ClearType cannot be loaded the text is gray', (tester) async {
    clearType = () => Future.value();
    final page = _Counting(_prepare());
    await pump(tester, page);
    expect(shown(tester), same(page));
    await tester.pump();
    expect(shown(tester), gray);
    expect(page.renders, 1);
  });

  onWindows('a new ClearType setting is used from the next image', (
    tester,
  ) async {
    final page = _prepare();
    await pump(tester, page);
    clearType = () => rgb;
    await pump(tester, page, offset: const Offset(25, 20));
    expect(shown(tester), gray);
    expect(reads, 1);
    await pump(tester, page, scale: .9);
    await tester.pump(const Duration(milliseconds: 250));
    expect(shown(tester), coloured);
    clearType = () => null;
    await pump(tester, _prepare(), scale: .9);
    expect(shown(tester), gray);
  });

  onWindows('a page that becomes small in the middle of a zoom', (
    tester,
  ) async {
    clearType = () => rgb;
    final page = _prepare();
    final widths = <int>[];
    final saved = ui.Image.onCreate;
    ui.Image.onCreate = (image) => widths.add(image.width);
    try {
      await pump(tester, page, screenWidth: 1200);
      expect(shown(tester), same(page));
      for (final (width, matcher) in [
        (1190.0, same(page)),
        (1180.0, same(page)),
        (990.0, gray),
        (980.0, gray),
        (970.0, same(page)),
      ]) {
        await pump(tester, page, screenWidth: width);
        await tester.pump(const Duration(milliseconds: 50));
        expect(shown(tester), matcher);
      }
      expect(widths, [990, 980]);
      await tester.pump(const Duration(milliseconds: 250));
      expect(shown(tester), coloured);
    } finally {
      ui.Image.onCreate = saved;
    }
  });

  inBoth('continuous resizing is as without the change until it stops', (
    tester,
  ) async {
    final page = _Counting(_prepare());
    await pump(tester, page);
    final settled = shown(tester).runtimeType;
    var width = 400.0;
    Future<void> step() async {
      await pump(tester, page, screenWidth: width -= 5);
      await tester.pump(const Duration(milliseconds: 100));
    }

    await step();
    expect(shown(tester), gray);
    await step();
    expect(shown(tester), gray);
    page.renders = 0;
    for (var i = 0; i < 6; i++) {
      await step();
      expect(shown(tester), same(page));
    }
    expect(page.renders, 0);
    await tester.pump(const Duration(milliseconds: 150));
    expect(shown(tester).runtimeType, settled);
    expect(page.renders, 1);
  });

  inBoth('drawing only the visible part misses no text', (tester) async {
    final source = _prepare(json: _graphicsPage());
    await pump(tester, source);
    final page = shown(tester);
    const dst = Rect.fromLTWH(30, 50, 400, 600);
    Future<List<int>> painted(Rect clip, {Rect? visible}) async =>
        (await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder)..clipRect(clip);
          page.paintPage(canvas, dst, visible: visible);
          final picture = recorder.endRecording();
          final image = await picture.toImage(460, 700);
          picture.dispose();
          final data = await image.toByteData();
          image.dispose();
          return data!.buffer.asUint8List();
        }))!;

    for (final element in page.drawnElements) {
      final box = MatrixUtils.transformRect(
        page.paintTransform(dst),
        page.elementRect(element)!,
      );
      // פיקסלים שלמים: בקצה של שבר פיקסל הנייר מתערבב אחרת.
      final part = Rect.fromLTRB(
        box.left.ceilToDouble(),
        box.top.ceilToDouble(),
        box.right.floorToDouble(),
        box.bottom.floorToDouble(),
      );
      expect(await painted(part, visible: part), await painted(part));
    }
  });

  inBoth('selection and semantics work', (tester) async {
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
        home: _Reader(
          builder: (resizes) => DafSmallPageText(
            page: page,
            screenWidth: 400,
            resizes: resizes,
            builder: (page) => DafSelectablePage(
              page: page,
              index: 0,
              selection: selection,
              semanticsLabel: 'עמוד',
              onHandleDrag: (_, _) {},
            ),
          ),
        ),
      ),
    );
    expect(shown(tester), isA<DafTextImagePage>());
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
}
