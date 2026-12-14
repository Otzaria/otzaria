import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_print.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_print_vector.dart';
import 'package:pdf/pdf.dart';
import 'package:pdfrx/pdfrx.dart' as rx;
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// משווה את הדף הווקטורי לציור של הקורא: דיו לכל שורה (IoU) ובכל העמוד.
/// עמודים נוספים: TZURAT_FIXTURES=<תיקיית JSON של עמודים>.
const double _scale = 2;

List<File> _fixtures() => [
  for (final dir in [
    'test/tzurat_hadaf/fixtures',
    ?Platform.environment['TZURAT_FIXTURES'],
  ])
    if (Directory(dir).existsSync())
      ...Directory(dir).listSync().whereType<File>().where(
        (f) => f.path.endsWith('.json'),
      ),
];

Uint8List _inkOfRgba(Uint8List rgba) {
  final out = Uint8List(rgba.length ~/ 4);
  for (var i = 0; i < out.length; i++) {
    final l = (rgba[i * 4] + rgba[i * 4 + 1] + rgba[i * 4 + 2]) ~/ 3;
    out[i] = l < 128 ? 1 : 0;
  }
  return out;
}

/// IoU של שתי מסכות בתוך [r], עם סובלנות של פיקסל אחד לכל צד.
(double, int, int) _iou(Uint8List a, Uint8List b, int width, Rect r) {
  final height = a.length ~/ width;
  final x0 = r.left.floor().clamp(0, width - 1);
  final x1 = r.right.ceil().clamp(0, width);
  final y0 = r.top.floor().clamp(0, height - 1);
  final y1 = r.bottom.ceil().clamp(0, height);
  bool near(Uint8List m, int x, int y) {
    for (var dy = -1; dy <= 1; dy++) {
      for (var dx = -1; dx <= 1; dx++) {
        final xx = x + dx, yy = y + dy;
        if (xx >= 0 && yy >= 0 && xx < width && yy < height) {
          if (m[yy * width + xx] == 1) return true;
        }
      }
    }
    return false;
  }

  var inter = 0, union = 0, inkA = 0, inkB = 0;
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      final pa = a[y * width + x] == 1, pb = b[y * width + x] == 1;
      if (pa) inkA++;
      if (pb) inkB++;
      if (!pa && !pb) continue;
      union++;
      if ((pa && near(b, x, y)) || (pb && near(a, x, y))) inter++;
    }
  }
  return (union == 0 ? 1 : inter / union, inkA, inkB);
}

/// ציור הקורא ב-[pw]×[ph] פיקסלים, כתמונה שממלאת עמוד PDF בגודל [size].
Future<Uint8List> _rasterPdf(
  DafPreparedPage page,
  Size size,
  int pw,
  int ph,
) async {
  final recorder = ui.PictureRecorder();
  page.paintPage(
    Canvas(recorder),
    Rect.fromLTWH(0, 0, pw.toDouble(), ph.toDouble()),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(pw, ph);
  final rgba = (await image.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  ))!.buffer.asUint8List();
  image.dispose();
  picture.dispose();
  final doc = PdfDocument();
  final pdfPage = PdfPage(
    doc,
    pageFormat: PdfPageFormat(size.width, size.height),
  );
  pdfPage.getGraphics().drawImage(
    PdfImage(doc, image: rgba, width: pw, height: ph),
    0,
    0,
    size.width,
    size.height,
  );
  return doc.save();
}

/// גבול לעלייה בזיכרון בבניית 20 עמודים וקטוריים.
const _vectorPeakBudget = 160 << 20;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final originalModule = rx.Pdfrx.pdfiumModulePath;
  late Directory temp;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('daf-fidelity-');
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

  for (final file in _fixtures()) {
    final name = file.uri.pathSegments.last;
    testWidgets('$name: vector text matches the reader drawing', (t) async {
      await t.runAsync(() async {
        final set = await TalmudDafFontLoader.load();
        final style = DafStyle(
          fonts: set.fonts,
          faces: set.faces,
          paper: const Color(0xffffffff),
          ink: const Color(0xff000000),
        );
        final page = DafPreparedPage.prepare(
          DafPage.fromJsonBytes(file.readAsBytesSync()),
          style: style,
        );
        final export = page.exportLayout();
        final w = (export.size.width * _scale).round();
        final h = (export.size.height * _scale).round();

        final recorder = ui.PictureRecorder();
        page.paintPage(
          Canvas(recorder),
          Rect.fromLTWH(0, 0, w.toDouble(), export.size.height * _scale),
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(w, h);
        final rgba = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!.buffer.asUint8List();
        image.dispose();
        picture.dispose();

        final doc = PdfDocument();
        final fonts = DafVectorFonts(doc);
        final Uint8List bytes;
        try {
          final plan = await planDafVectorPage(export, fonts);
          final pdfPage = PdfPage(
            doc,
            pageFormat: PdfPageFormat(export.size.width, export.size.height),
          );
          paintDafVectorPage(
            pdfPage.getGraphics(),
            plan,
            PdfRect(0, 0, export.size.width, export.size.height),
          );
          bytes = await doc.save();
        } finally {
          fonts.dispose();
        }
        Future<Uint8List> render(Uint8List bytes) async {
          final pdf = await rx.PdfDocument.openData(bytes);
          try {
            final rendered = (await pdf.pages.first.render(
              width: w,
              height: h,
              fullWidth: w.toDouble(),
              fullHeight: h.toDouble(),
              backgroundColor: 0xffffffff,
            ))!;
            final ink = _inkOfRgba(rendered.pixels);
            rendered.dispose();
            return ink;
          } finally {
            await pdf.dispose();
          }
        }

        final vector = await render(bytes);
        final raster = _inkOfRgba(rgba);
        // אותו ציור של הקורא, כתמונה ב-PDF שגם היא עוברת דרך pdfium.
        final rasterPdf = await render(
          await _rasterPdf(page, export.size, w * 2, h * 2),
        );

        final whole = _iou(
          raster,
          vector,
          w,
          Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        );
        final ious = <double>[];
        final roleInk = <String, List<int>>{};
        final scored = <(double, String)>[];
        var worst = (1.0, -1);
        for (final line in export.lines) {
          final r = Rect.fromLTRB(
            line.bounds.left * _scale,
            line.bounds.top * _scale,
            line.bounds.right * _scale,
            line.bounds.bottom * _scale,
          );
          final (iou, inkA, inkB) = _iou(raster, vector, w, r);
          if (inkA + inkB < 20) continue;
          ious.add(iou);
          final run = line.runs.first;
          final (_, _, inkPdf) = _iou(raster, rasterPdf, w, r);
          final sums = roleInk[run.role.name] ??= [0, 0, 0];
          sums[0] += inkA;
          sums[1] += inkPdf;
          sums[2] += inkB;
          scored.add((
            iou,
            '${line.element} iou ${iou.toStringAsFixed(3)} ink $inkA/$inkB '
                'scaleX ${line.scaleX.toStringAsFixed(3)} track ${line.track} '
                '${run.fontFamily} w${run.fontWeight.value} '
                '${line.runs.map((r) => r.text).join('|')}',
          ));
          if (iou < worst.$1) worst = (iou, line.element);
        }
        ious.sort();
        final mean = ious.reduce((a, b) => a + b) / ious.length;
        debugPrint(
          '[fidelity] $name: page IoU ${whole.$1.toStringAsFixed(4)}, '
          'ink raster ${whole.$2} vector ${whole.$3} '
          '(${(whole.$3 / whole.$2).toStringAsFixed(3)}), '
          'lines ${ious.length}: mean ${mean.toStringAsFixed(4)}, '
          'p10 ${ious[ious.length ~/ 10].toStringAsFixed(4)}, '
          'min ${worst.$1.toStringAsFixed(4)} (element ${worst.$2}), '
          'pdf ${bytes.length} bytes',
        );
        for (final MapEntry(key: role, value: ink) in roleInk.entries) {
          debugPrint(
            '[fidelity]   ink $role: reader ${ink[0]}, reader via pdfium '
            '${ink[1]}, vector ${ink[2]} (vector/reader-via-pdfium '
            '${(ink[2] / ink[1]).toStringAsFixed(3)})',
          );
        }
        scored.sort((a, b) => a.$1.compareTo(b.$1));
        for (final (_, info) in scored.take(6)) {
          debugPrint('[fidelity]   worst: $info');
        }
        page.dispose();
        expect(whole.$1, greaterThan(0.9));
        expect(ious[ious.length ~/ 10], greaterThan(0.85));
      });
    });
  }

  testWidgets('memory: a 20-page range, vector and image', (t) async {
    await t.runAsync(() async {
      final set = await TalmudDafFontLoader.load();
      final style = DafStyle(fonts: set.fonts, faces: set.faces);
      final page = DafPage.fromJsonBytes(_fixtures().first.readAsBytesSync());
      final pages = [
        for (var i = 0; i < 20; i++) DafPageRef(page.tract, 'p$i'),
      ];
      for (final vector in [true, false]) {
        final before = ProcessInfo.currentRss;
        var peak = before;
        // נדגם גם בזמן save(), שבו נבנים העמודים בפועל.
        final sampler = Timer.periodic(const Duration(milliseconds: 5), (_) {
          final rss = ProcessInfo.currentRss;
          if (rss > peak) peak = rss;
        });
        final watch = Stopwatch()..start();
        final pdf = await buildDafPrintPdf(
          pages: pages,
          selected: [for (var i = 0; i < 20; i++) i],
          loader: (_) async => page,
          style: style,
          layout: DafBookLayout.single,
          format: PdfPageFormat.a4,
          vector: vector,
        );
        watch.stop();
        sampler.cancel();
        final after = ProcessInfo.currentRss;
        if (after > peak) peak = after;
        debugPrint(
          '[memory] ${vector ? 'vector' : 'image'} 20 pages: '
          '${(pdf.length / 1024).round()} KB PDF, ${watch.elapsedMilliseconds} ms, '
          'RSS before ${before >> 20} MB, peak ${peak >> 20} MB, '
          'after ${after >> 20} MB',
        );
        if (vector) expect(peak - before, lessThan(_vectorPeakBudget));
      }
      expect(debugLivePreparedPages, 0);
      expect(DafVectorFonts.debugLiveShapers, 0);
    });
  });
}
