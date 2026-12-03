import 'package:otzaria/printing/printing_footer.dart';

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../models/daf_reader_geometry.dart';

List<List<int?>> dafPrintSheets(
  List<int> selected,
  int length,
  DafBookLayout layout,
) {
  final wanted = selected.toSet();
  final result = <List<int?>>[];
  final seen = <String>{};
  for (final i in selected) {
    final spread = dafSpread(
      i,
      length,
      layout,
    ).map((p) => wanted.contains(p) ? p : null).toList();
    if (seen.add(spread.join(','))) result.add(spread);
  }
  return result;
}

/// ציור מלא בגופני הקורא, עם צבעי נייר ודיו המיועדים להדפסה.
Future<Uint8List> rasterizeDafPrintSheet({
  required List<DafPage?> pages,
  required DafStyle style,
  int outputWidth = 2480,
}) async {
  final loaded = <int, DafPreparedPage>{};
  ui.Picture? picture;
  ui.Image? image;
  try {
    final paperStyle = style.copyWith(
      // ui-lint: allow UIL-015 — נייר פלט להדפסה, צבע תוכן קבוע (DD-24)
      paper: const Color(0xffffffff),
      // ui-lint: allow UIL-015 — דיו פלט להדפסה, צבע תוכן קבוע (DD-24)
      ink: const Color(0xff000000),
    );
    for (var i = 0; i < pages.length; i++) {
      final data = pages[i];
      if (data != null) {
        loaded[i] = DafPreparedPage.prepare(data, style: paperStyle);
      }
    }
    if (loaded.isEmpty) throw ArgumentError('Empty print sheet');
    final aspect = loaded.values.map((p) => p.page.aspect).reduce(math.max);
    final g = DafReaderGeometry(
      viewport: const Size(1000, 1400),
      aspect: aspect,
      columns: pages.length,
    );
    final scale = outputWidth / g.scene.width;
    final height = (g.scene.height * scale).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(scale);
    canvas.drawColor(paperStyle.paper, BlendMode.src);
    for (var slot = 0; slot < pages.length; slot++) {
      final page = loaded[slot];
      if (page == null) continue;
      final x = g.margin + (pages.length - 1 - slot) * (g.pageWidth + g.margin);
      page.paintPage(
        canvas,
        Rect.fromLTWH(x, g.margin, g.pageWidth, g.pageWidth * page.page.aspect),
      );
    }
    picture = recorder.endRecording();
    image = await picture.toImage(outputWidth, height);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) throw StateError('Page image unavailable');
    return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  } finally {
    image?.dispose();
    picture?.dispose();
    for (final page in loaded.values) {
      page.dispose();
    }
  }
}

/// כל גיליון מתפנה לפני הכנת הבא; המסמך מחזיק רק תמונות PNG דחוסות.
Future<Uint8List> buildDafPrintPdf({
  required List<DafPageRef> pages,
  required List<int> selected,
  required DafPageLoader loader,
  required DafStyle style,
  required DafBookLayout layout,
  required PdfPageFormat format,
  double dpi = 300,
}) async {
  final doc = pw.Document();
  final footerFont = await loadOtzariaPrintFooterFont();
  final sheets = dafPrintSheets(selected, pages.length, layout);
  for (var sheetIndex = 0; sheetIndex < sheets.length; sheetIndex++) {
    final sheet = sheets[sheetIndex];
    final data = <DafPage?>[];
    for (final i in sheet) {
      data.add(i == null ? null : await loader(i));
    }
    final png = await rasterizeDafPrintSheet(
      pages: data,
      style: style,
      outputWidth: (format.width / PdfPageFormat.inch * dpi).round().clamp(
        1,
        5000,
      ),
    );
    final raster = pw.MemoryImage(png);
    doc.addPage(
      pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        theme: pw.ThemeData.withFont(base: footerFont),
        build: (context) => pw.Column(
          children: [
            pw.Expanded(
              child: pw.Center(child: pw.Image(raster, fit: pw.BoxFit.contain)),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: buildOtzariaPrintFooter(
                context,
                topMargin: 4,
                fontSize: 8,
                pageNumber: sheetIndex + 1,
                pagesCount: sheets.length,
              ),
            ),
          ],
        ),
      ),
    );
  }
  return doc.save();
}
