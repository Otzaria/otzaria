import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/printing/pdf_export_cancellation.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_divine_names.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_print.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_print_vector.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_strategy.dart'
    show dafPrintTransform;
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';
import 'package:pdf/pdf.dart';
import 'package:pdfrx/pdfrx.dart' as rx;
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../support/force_gc.dart';

final _fixture = File('test/tzurat_hadaf/fixtures/ברכות__ב-א.json');

Map<String, Object?> _diagramPage(String tract, String stem) => {
  'v': 2,
  'tract': tract,
  'page': stem,
  'w': 100,
  'h': 100,
  'boldEm': 1,
  'leadEm': 1,
  'els': [
    {
      'c': ['diagram'],
      'l': 10,
      't': 50,
      'w': 30,
      'h': 20,
      'diagram': {'w': 3, 'h': 2, 'bits': 'oOA=', 'source': 'x'},
      'runs': [
        ['ציור', <String>[]],
      ],
    },
    {
      'c': ['line', 'g'],
      'r': 10,
      't': 10,
      'w': 80,
      'h': 5,
      'fs': 4,
      'dw': 80,
      'df': 1.0,
      'runs': [
        ['שורה $tract', <String>[]],
      ],
    },
  ],
};

Future<DafStyle> _style() async {
  final set = await TalmudDafFontLoader.load();
  return DafStyle(fonts: set.fonts, faces: set.faces);
}

Future<List<String>> _texts(Uint8List pdf) async {
  final doc = await rx.PdfDocument.openData(pdf);
  try {
    return [for (final page in doc.pages) (await page.loadText())!.fullText];
  } finally {
    await doc.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final originalModule = rx.Pdfrx.pdfiumModulePath;
  late Directory temp;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('daf-print-pdf-');
    final module = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    rx.Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$module',
    ).absolute.path;
    await rx.pdfrxInitialize(tmpPath: temp.path);
  });
  tearDownAll(() async {
    rx.Pdfrx.pdfiumModulePath = originalModule;
    await temp.delete(recursive: true);
  });

  testWidgets(
    'a fixed page prints as embedded vector text that extracts in reading order',
    (t) async {
      await t.runAsync(() async {
        final page = DafPage.fromJsonBytes(_fixture.readAsBytesSync());
        final fallbacks = <Object>[];
        final pdf = await buildDafPrintPdf(
          pages: [DafPageRef(page.tract, page.page)],
          selected: [0],
          loader: (_) async => page,
          style: await _style(),
          layout: DafBookLayout.single,
          format: PdfPageFormat.a4,
          pageMargin: 30,
          onRasterFallback: (_, reason) => fallbacks.add(reason),
        );
        expect(fallbacks, isEmpty);
        final raw = latin1.decode(pdf);
        expect(raw, contains('/FontFile3'));
        expect(raw, contains('/ToUnicode'));
        expect(raw, isNot(matches(r'/Subtype\s*/Image')));
        final text = (await _texts(pdf)).single;
        expect(text, contains('ברכות · דף ב.'));
        expect(text, contains('קורין את שמע בערבין'));
        // שורה עם אות הפניה מוגבהת (Ts): pdftotext משאיר את האות במקומה; pdfium
        // מוציא אובייקט מוגבה לקצה השורה, אבל השורה נשארת אחת ובסדר.
        String flat(String text) => text.replaceAll(RegExp(r'\s'), '');
        const inline = [
          'למהאמרוחכמיםאעדחצותכדילהרחיק',
          'דכתיבאבשכבךובקומך',
          'כדתניאזגובא',
        ];
        final line = text
            .split(RegExp(r'[\r\n]+'))
            .singleWhere((l) => l.contains('עד חצות כדי להרחיק'));
        expect(line, contains('למה אמרו חכמים עד חצות כדי להרחיק'));
        expect(
          line.replaceAll('למה אמרו חכמים עד חצות כדי להרחיק', ''),
          contains('א'),
        );
        // סימן בן כמה אותיות נשאר רצוף, ורווח מפריד אותו מהמילה שאחריו.
        expect(text, contains(RegExp(r'(^|\s)זג\s')));
        expect(text, contains('דה עד שיעלה'));
        final which = await Process.run('which', ['pdftotext']);
        if (which.exitCode == 0) {
          final file = File('${temp.path}/marks.pdf')..writeAsBytesSync(pdf);
          final out = await Process.run('pdftotext', [
            '-enc',
            'UTF-8',
            file.path,
            '-',
          ], stdoutEncoding: utf8);
          file.deleteSync();
          for (final line in inline) {
            expect(flat(out.stdout as String), contains(line));
          }
        }
        expect(text, contains('עמוד 1 מתוך 1'));
      });
    },
  );

  testWidgets('a long build lets timers run and stops once cancelled', (
    t,
  ) async {
    await t.runAsync(() async {
      final page = DafPage.fromJsonBytes(_fixture.readAsBytesSync());
      final style = await _style();
      final pages = [for (var i = 0; i < 8; i++) DafPageRef(page.tract, 'p$i')];
      var ticks = 0;
      final timer = Timer.periodic(
        const Duration(milliseconds: 1),
        (_) => ticks++,
      );
      var ticksAtSave = 0;
      await buildDafPrintPdf(
        pages: pages,
        selected: [for (var i = 0; i < pages.length; i++) i],
        loader: (i) async {
          if (i == pages.length - 1) ticksAtSave = ticks;
          return page;
        },
        style: style,
        layout: DafBookLayout.single,
        format: PdfPageFormat.a4,
      );
      timer.cancel();
      expect(ticksAtSave, greaterThanOrEqualTo(pages.length - 1));
      expect(ticks, greaterThan(ticksAtSave));

      // ביטול בזמן טעינת העמוד הראשון נבדק לפני התכנון, שטוען את הגופנים.
      var loads = 0, resolved = 0;
      await expectLater(
        buildDafPrintPdf(
          pages: pages,
          selected: [for (var i = 0; i < pages.length; i++) i],
          loader: (_) async {
            loads++;
            return page;
          },
          style: style,
          layout: DafBookLayout.single,
          format: PdfPageFormat.a4,
          isCancelled: () => loads >= 1,
          resolveFaces: (family) {
            resolved++;
            return resolveDafPrintFaces(family);
          },
          onRasterFallback: (_, _) => fail('a cancel is not a raster fallback'),
        ),
        throwsA(isA<PdfExportCancelledException>()),
      );
      expect((loads, resolved), (1, 0));
    });
  });

  testWidgets('a vector page draws the separator line', (t) async {
    await t.runAsync(() async {
      final json = _diagramPage('א', 'ב-א')
        ..['v'] = 1
        ..['els'] = [
          {
            'c': ['rule'],
            'r': 20,
            't': 40,
            'w': 60,
            'h': 2,
            'runs': <Object>[],
          },
        ];
      final pdf = await buildDafPrintPdf(
        pages: [const DafPageRef('א', 'ב-א')],
        selected: [0],
        loader: (_) async => DafPage.fromJson(json),
        style: await _style(),
        layout: DafBookLayout.single,
        format: const PdfPageFormat(200, 200),
        pageMargin: 0,
        header: false,
        onRasterFallback: (_, _) => fail('drawn as an image'),
      );
      final doc = await rx.PdfDocument.openData(pdf);
      try {
        const size = 200;
        final image = (await doc.pages.single.render(
          width: size,
          height: size,
          fullWidth: size.toDouble(),
          fullHeight: size.toDouble(),
          backgroundColor: 0xffffffff,
        ))!;
        final xs = <int>[], ys = <int>[];
        for (var y = 0; y < size; y++) {
          for (var x = 0; x < size; x++) {
            if (image.pixels[(y * size + x) * 4] < 128) {
              xs.add(x);
              ys.add(y);
            }
          }
        }
        image.dispose();
        expect(xs, isNotEmpty);
        xs.sort();
        // 60 אחוזי רוחב וב-20 אחוז מימין, כמו בעמוד.
        expect(xs.first, closeTo(40, 8));
        expect(xs.last, closeTo(160, 8));
        expect(ys.last - ys.first, lessThan(8));
      } finally {
        await doc.dispose();
      }
    });
  });

  testWidgets('a page plan does not keep the full export', (t) async {
    await t.runAsync(() async {
      final page = DafPage.fromJsonBytes(_fixture.readAsBytesSync());
      final prepared = DafPreparedPage.prepare(page, style: await _style());
      final fonts = DafVectorFonts(PdfDocument());
      // בפונקציה נפרדת: משתנה מקומי בטסט עצמו נשאר חי במסגרת עד סופו.
      Future<(WeakReference<DafLayoutExport>, DafVectorPagePlan)> plan() async {
        final export = prepared.exportLayout();
        return (WeakReference(export), await planDafVectorPage(export, fonts));
      }

      final (export, kept) = await plan();
      prepared.dispose();
      await forceGc();
      expect(export.target, isNull);
      expect(kept.size.width, greaterThan(0));
      fonts.dispose();
    });
  });

  test('the checked-page cache does not keep all raw pages alive', () async {
    final cache = DafPrintPageCache();
    var loads = 0;
    Future<DafPage> load() async {
      loads++;
      return DafPage.fromJson(_diagramPage('א', 'ב-א'));
    }

    Future<WeakReference<DafPage>> read() async {
      final page = await cache.load(0, load);
      expect(await cache.load(0, load), same(page));
      return WeakReference(page);
    }

    final page = await read();
    expect(loads, 1);
    await forceGc();
    expect(page.target, isNull);
    await cache.load(0, load);
    expect(loads, 2);
  });

  testWidgets('margins leave the page edges blank', (t) async {
    await t.runAsync(() async {
      final page = DafPage.fromJsonBytes(_fixture.readAsBytesSync());
      final style = await _style();
      Future<int> inkNearEdge(double margin) async {
        final pdf = await buildDafPrintPdf(
          pages: [DafPageRef(page.tract, page.page)],
          selected: [0],
          loader: (_) async => page,
          style: style,
          layout: DafBookLayout.single,
          format: PdfPageFormat.a4,
          pageMargin: margin,
          header: false,
        );
        final doc = await rx.PdfDocument.openData(pdf);
        try {
          final p = doc.pages.single;
          const w = 300, h = 424;
          final image = (await p.render(
            width: w,
            height: h,
            fullWidth: w.toDouble(),
            fullHeight: h.toDouble(),
            backgroundColor: 0xffffffff,
          ))!;
          // 50pt of 595: about 25px at this size.
          var ink = 0;
          for (var y = 0; y < h; y++) {
            for (final x in [...List.generate(20, (i) => i), w - 1]) {
              if (image.pixels[(y * w + x) * 4] < 128) ink++;
            }
          }
          image.dispose();
          return ink;
        } finally {
          await doc.dispose();
        }
      }

      expect(await inkNearEdge(60), 0);
      expect(await inkNearEdge(0), greaterThan(0));
    });
  });

  testWidgets(
    'a page without its fonts falls back to an image; diagrams stay vector masks',
    (t) async {
      await t.runAsync(() async {
        final style = await _style();
        final pages = [
          DafPageRef('א', 'ב-א'),
          DafPageRef('א', 'ב-ב'),
          DafPageRef('ב', 'ב-א'),
        ];
        DafPage load(int i) =>
            DafPage.fromJson(_diagramPage(pages[i].tract, pages[i].page));

        final vector = await buildDafPrintPdf(
          pages: pages,
          selected: [0, 1, 2],
          loader: (i) async => load(i),
          style: style,
          layout: DafBookLayout.single,
          format: PdfPageFormat.a5,
        );
        final raw = latin1.decode(vector);
        expect(raw, contains('/SMask'));
        expect(raw, contains('/ToUnicode'));
        final texts = await _texts(vector);
        expect(texts, hasLength(3));
        expect(texts[0], contains('שורה א'));
        expect(texts[2], contains('ב · דף ב.'));

        final failed = <String>[];
        final raster = await buildDafPrintPdf(
          pages: pages,
          selected: [0],
          loader: (i) async => load(i),
          // קורא כהה: התמונה מודפסת בכל זאת בנייר לבן ודיו שחור.
          style: style.copyWith(
            paper: const Color(0xff000000),
            ink: const Color(0xffffffff),
          ),
          layout: DafBookLayout.single,
          format: PdfPageFormat.a5,
          dpi: 36,
          resolveFaces: (_) async => null,
          onRasterFallback: (ref, _) => failed.add(ref.page),
        );
        expect(failed, ['ב-א']);
        final rasterRaw = latin1.decode(raster);
        expect(rasterRaw, matches(r'/Subtype\s*/Image'));
        expect(rasterRaw, isNot(contains('/FontFile3')));
        final doc = await rx.PdfDocument.openData(raster);
        final image = (await doc.pages.first.render(
          width: 420,
          height: 595,
          backgroundColor: 0xff808080,
        ))!;
        final px = image.pixels;
        var white = 0, black = 0;
        for (var i = 0; i < px.length; i += 4) {
          if (px[i] > 225 && px[i + 1] > 225 && px[i + 2] > 225) white++;
          if (px[i] < 80 && px[i + 1] < 80 && px[i + 2] < 80) black++;
        }
        image.dispose();
        await doc.dispose();
        expect(white, greaterThan(black));
        expect(black, greaterThan(0));
      });
    },
  );

  testWidgets('the page transform is applied before drawing', (t) async {
    await t.runAsync(() async {
      final pages = [DafPageRef('א', 'ב-א')];
      final pdf = await buildDafPrintPdf(
        pages: pages,
        selected: [0],
        loader: (_) async => DafPage.fromJson(_diagramPage('א', 'ב-א')),
        style: await _style(),
        layout: DafBookLayout.single,
        format: PdfPageFormat.a5,
        transformPage: (page) =>
            DafPage.fromJson(_diagramPage('מוחלף', page.page)),
      );
      expect((await _texts(pdf)).single, contains('שורה מוחלף'));
    });
  });

  testWidgets('the print shows the page as the reader shows it under its '
      'text profile', (t) async {
    await t.runAsync(() async {
      final json = jsonDecode(_fixture.readAsStringSync()) as Map;
      // פיסוק עומד באמצע שורת גמרא: כשהוא מוסתר נשארת במקומו מילת U+2060.
      final line = (json['els'] as List).cast<Map>().firstWhere(
        (e) => (e['c'] as List).contains('g') && e['runs'].length == 1,
      );
      final run = line['runs'][0] as List;
      run[0] = (run[0] as String).replaceFirst(' ', ' : ');
      final page = DafPage.fromJson(json.cast<String, Object?>());
      const profile = TextDisplayProfile(
        nikud: MarkVisibility.hide,
        punctuation: MarkVisibility.hide,
        holyName: HolyNameDisplay.asIs,
      );
      // הקורא מציג את מה ש-prepareDafPageText מחזיר (TalmudDafView._pageLoader).
      final shown = await prepareDafPageText(page, profile);
      expect(
        shown.elements
            .expand((e) => e.runs)
            .any((r) => r.text.contains('\u2060')),
        isTrue,
      );
      final fallbacks = <Object>[];
      Future<String> printed(DafPageTransform? transform) async =>
          (await _texts(
            await buildDafPrintPdf(
              pages: [DafPageRef(page.tract, page.page)],
              selected: [0],
              loader: (_) async => page,
              style: await _style(),
              layout: DafBookLayout.single,
              format: PdfPageFormat.a4,
              transformPage: transform,
              onRasterFallback: (_, reason) => fallbacks.add(reason),
            ),
          )).single;
      final text = await printed(dafPrintTransform(profile));
      expect(fallbacks, isEmpty);
      // מילה שהוסתרה (U+2060) אינה מוסיפה רווח כפול מעבר לעמוד בלי פרופיל.
      int doubles(String s) => RegExp(r' {2,}').allMatches(s).length;
      expect(doubles(text), lessThanOrEqualTo(doubles(await printed(null))));
      expect(text, contains('ויקרא אלהים לאור יום'));
      expect(text, contains('קורין את שמע'));
      expect(
        text,
        isNot(contains(RegExp('[\u05B0-\u05BC\u05C7\u2060\uFFFD]'))),
      );
      expect(text, contains(RegExp(r'(^|\s)זג\s')));
      String flat(String s) => s.replaceAll(RegExp('[\\s\u2060]'), '');
      final flatText = flat(text);
      for (final e in shown.elements) {
        // סימן הפניה מוגבה יוצא מ-pdfium בקצה השורה (ראו הבדיקה הראשונה).
        if (!e.classes.contains('g') ||
            e.runs.any((r) => r.flags.contains('mk'))) {
          continue;
        }
        expect(flatText, contains(flat(e.runs.map((r) => r.text).join())));
      }
    });
  });

  test('sheets split spreads per tractate and headers name both', () {
    final pages = [
      DafPageRef('א', 'ב-א'),
      DafPageRef('א', 'ב-ב'),
      DafPageRef('א', 'ג-א'),
      DafPageRef('ב', 'ב-א'),
      DafPageRef('ב', 'ב-ב'),
    ];
    expect(dafPrintSheets([1, 2, 3, 4], 5, DafBookLayout.cover, pages: pages), [
      [1, 2],
      [null, 3],
      [4, null],
    ]);
    expect(dafPrintSheets([2, 3], 5, DafBookLayout.single, pages: pages), [
      [2],
      [3],
    ]);
    expect(dafPrintSheetHeader([pages[0], pages[1]]), 'א · דף ב. – דף ב:');
    expect(dafPrintSheetHeader([pages[2], pages[3]]), 'א דף ג. – ב דף ב.');
  });

  test('each tractate opens its spreads on its own first side', () {
    final pages = [
      DafPageRef('א', 'ב-א'),
      DafPageRef('א', 'ב-ב'),
      DafPageRef('א', 'ג-א'),
      DafPageRef('ב', 'כה-ב'),
      DafPageRef('ב', 'כו-א'),
      DafPageRef('ב', 'כו-ב'),
    ];
    List<List<int?>> sheets(DafBookLayout layout) => dafPrintSheets(
      [0, 1, 2, 3, 4, 5],
      6,
      layout,
      pages: pages,
      firstSide: (tract) =>
          tract == 'ב' ? DafFirstSide.right : DafFirstSide.left,
    );
    expect(sheets(DafBookLayout.cover), [
      [null, 0],
      [1, 2],
      [3, 4],
      [5, null],
    ]);
    expect(sheets(DafBookLayout.pairs), [
      [0, 1],
      [2, null],
      [3, 4],
      [5, null],
    ]);
  });

  testWidgets('each page is printed in the style of its edition', (t) async {
    await t.runAsync(() async {
      final page = DafPage.fromJsonBytes(_fixture.readAsBytesSync());
      final style = await _style();
      final asked = <String>[];
      await buildDafPrintPdf(
        pages: [DafPageRef('א', page.page), DafPageRef('ב', page.page)],
        selected: [0, 1],
        loader: (_) async => page,
        style: style,
        styleFor: (ref) async {
          asked.add(ref.tract);
          return style;
        },
        layout: DafBookLayout.single,
        format: PdfPageFormat.a4,
      );
      expect(asked, ['א', 'ב']);
    });
  });

  test('the PDF cache reuses bytes only while key, source, '
      'protection and library version hold', () async {
    final cache = DafPrintPdfCache();
    var builds = 0, version = 0;
    final owner = Object();
    Future<Uint8List> get(Object key, {Object? source, Object? p}) =>
        cache.obtain(
          key: key,
          owner: source ?? owner,
          protection: p ?? 'none',
          captureValidity: () async {
            final captured = version;
            return () {
              if (version != captured) throw StateError('changed');
            };
          },
          build: () async => Uint8List.fromList([++builds]),
        );

    expect(await get('a'), [1]);
    expect(await get('a'), [1]);
    expect(await get('b'), [2]);
    expect(await get('b', source: Object()), [3]);
    expect(await get('b'), [4]);
    expect(await get('b', p: 'limited'), [5]);
    version++;
    expect(await get('b', p: 'limited'), [6]);
    expect(await get('b', p: 'limited'), [6]);
    cache.clear();
    expect(await get('b', p: 'limited'), [7]);
  });

  testWidgets('failures release every page and font: a page that fails to '
      'load, a corrupt font file', (t) async {
    await t.runAsync(() async {
      final style = await _style();
      final pages = [DafPageRef('א', 'ב-א'), DafPageRef('א', 'ב-ב')];
      await expectLater(
        buildDafPrintPdf(
          pages: pages,
          selected: [0, 1],
          loader: (i) async => i == 0
              ? DafPage.fromJson(_diagramPage('א', 'ב-א'))
              : throw StateError('page unavailable'),
          style: style,
          layout: DafBookLayout.single,
          format: PdfPageFormat.a5,
        ),
        throwsStateError,
      );
      expect(debugLivePreparedPages, 0);
      expect(DafVectorFonts.debugLiveShapers, 0);

      final failed = <Object>[];
      final pdf = await buildDafPrintPdf(
        pages: pages,
        selected: [0],
        loader: (_) async => DafPage.fromJson(_diagramPage('א', 'ב-א')),
        style: style,
        layout: DafBookLayout.single,
        format: PdfPageFormat.a5,
        dpi: 36,
        resolveFaces: (_) async => [Uint8List.fromList(List.filled(64, 7))],
        onRasterFallback: (_, reason) => failed.add(reason),
      );
      expect(failed.single, isA<DafVectorUnavailable>());
      expect(latin1.decode(pdf), matches(r'/Subtype\s*/Image'));
      expect(debugLivePreparedPages, 0);
      expect(DafVectorFonts.debugLiveShapers, 0);
    });
  });

  tearDown(() {
    expect(debugLivePreparedPages, 0);
    expect(DafVectorFonts.debugLiveShapers, 0);
  });
}
