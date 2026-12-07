import 'package:otzaria/printing/printing_footer.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show stripHtmlPreservingBreaks;

import 'dart:io';
import 'dart:isolate';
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
  final image = await _paintDafPrintSheet(pages, style, outputWidth);
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) throw StateError('Page image unavailable');
    return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  } finally {
    image.dispose();
  }
}

Future<ui.Image> _paintDafPrintSheet(
  List<DafPage?> pages,
  DafStyle style,
  int outputWidth,
) async {
  final loaded = <int, DafPreparedPage>{};
  ui.Picture? picture;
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
    return await picture.toImage(outputWidth, height);
  } finally {
    picture?.dispose();
    for (final page in loaded.values) {
      page.dispose();
    }
  }
}

Future<Uint8List> _compressOpaqueRgba(Uint8List rgba) => Isolate.run(() {
  final rgb = Uint8List(rgba.length ~/ 4 * 3);
  for (var source = 0, target = 0; source < rgba.length; source += 4) {
    rgb[target++] = rgba[source];
    rgb[target++] = rgba[source + 1];
    rgb[target++] = rgba[source + 2];
  }
  return Uint8List.fromList(zlib.encode(rgb));
});

Future<pw.ImageProvider> _makeDafPdfImage(
  PdfDocument document,
  List<DafPage?> pages,
  DafStyle style,
  int outputWidth,
) async {
  final image = await _paintDafPrintSheet(pages, style, outputWidth);
  final width = image.width, height = image.height;
  final ByteData? raw;
  try {
    raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  } finally {
    image.dispose();
  }
  if (raw == null) throw StateError('Page image unavailable');
  final bytes = await _compressOpaqueRgba(
    raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
  );
  // אותו זרם PDF של תמונת RGB, בסינון Flate ללא אובדן צבע או חדות.
  final raster = PdfImage.jpegStream(
    document,
    width: width,
    height: height,
    length: bytes.length,
    write: (output) => output.putBytes(bytes),
  )..params['/Filter'] = const PdfName('/FlateDecode');
  return pw.ImageProxy(raster);
}

/// כל גיליון נדחס לפני הכנת הבא כדי לשחרר את מערך הפיקסלים.
Future<Uint8List> buildDafPrintPdf({
  required List<DafPageRef> pages,
  required List<int> selected,
  required DafPageLoader loader,
  required DafStyle style,
  required DafBookLayout layout,
  required PdfPageFormat format,
  double dpi = 300,
  String? sourceAttribution,
}) async {
  final credit = stripHtmlPreservingBreaks(sourceAttribution ?? '').trim();
  final doc = pw.Document(subject: credit.isEmpty ? null : credit);
  final footerFont = await loadOtzariaPrintFooterFont();
  final sheets = dafPrintSheets(selected, pages.length, layout);
  for (var sheetIndex = 0; sheetIndex < sheets.length; sheetIndex++) {
    final sheet = sheets[sheetIndex];
    final data = <DafPage?>[];
    for (final i in sheet) {
      data.add(i == null ? null : await loader(i));
    }
    final raster = await _makeDafPdfImage(
      doc.document,
      data,
      style,
      (format.width / PdfPageFormat.inch * dpi).round().clamp(1, 5000),
    );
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
              child: pw.Column(
                children: [
                  if (credit.isNotEmpty)
                    pw.Text(
                      credit,
                      textDirection: pw.TextDirection.rtl,
                      textAlign: pw.TextAlign.center,
                      style: const pw.TextStyle(fontSize: 8),
                    ),
                  buildOtzariaPrintFooter(
                    context,
                    topMargin: 4,
                    fontSize: 8,
                    pageNumber: sheetIndex + 1,
                    pagesCount: sheets.length,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
  return doc.save();
}
