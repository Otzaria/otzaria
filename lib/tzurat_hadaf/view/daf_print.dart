import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/printing/pdf_export_cancellation.dart';
import 'package:otzaria/printing/printing_footer.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show stripHtmlPreservingBreaks;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../models/daf_reader_geometry.dart';
import '../models/talmud_daf_ref.dart';
import 'daf_print_vector.dart';

/// משנה את העמוד לפני ההדפסה (למשל פרופיל תצוגת טקסט); ברירת המחדל: כמות שהוא.
typedef DafPageTransform = FutureOr<DafPage> Function(DafPage page);

/// הגיליונות של [selected]. עם [pages] כל מסכת נחלקת לכפולות משלה, והראשונה
/// בה נפתחת בצד שלפי [firstSide].
List<List<int?>> dafPrintSheets(
  List<int> selected,
  int length,
  DafBookLayout layout, {
  List<DafPageRef>? pages,
  DafFirstSide Function(String tract)? firstSide,
}) {
  final wanted = selected.toSet();
  final result = <List<int?>>[];
  final seen = <String>{};
  for (final i in selected) {
    var first = 0, count = length;
    var side = DafFirstSide.left;
    if (pages != null) {
      final tract = pages[i].tract;
      side = firstSide?.call(tract) ?? side;
      while (first < i && pages[first].tract != tract) {
        first++;
      }
      while (first > 0 && pages[first - 1].tract == tract) {
        first--;
      }
      count = 0;
      while (first + count < pages.length &&
          pages[first + count].tract == tract) {
        count++;
      }
    }
    final spread = dafSpread(i - first, count, layout, firstSide: side)
        .map((p) => p == null || !wanted.contains(p + first) ? null : p + first)
        .toList();
    if (seen.add(spread.join(','))) result.add(spread);
  }
  return result;
}

/// כותרת הגיליון: המסכת, והדף והעמוד של כל עמוד בו מימין לשמאל.
String dafPrintSheetHeader(
  List<DafPageRef?> slots, {
  String? Function(DafPageRef)? pageLabel,
  String Function(String)? tractLabel,
}) {
  final refs = slots.whereType<DafPageRef>().toList();
  String tract(DafPageRef ref) => tractLabel?.call(ref.tract) ?? ref.tract;
  String label(DafPageRef ref) =>
      pageLabel?.call(ref) ??
      TalmudDafPosition.fromStem(ref.page)?.tocLabel ??
      ref.page;
  if (refs.every((r) => r.tract == refs.first.tract)) {
    return '${tract(refs.first)} · ${refs.map(label).join(' – ')}';
  }
  return refs.map((r) => '${tract(r)} ${label(r)}').join(' – ');
}

DafStyle _paperStyle(DafStyle style) => style.copyWith(
  // ui-lint: allow UIL-015 — נייר פלט להדפסה, צבע תוכן קבוע (DD-24)
  paper: const Color(0xffffffff),
  // ui-lint: allow UIL-015 — דיו פלט להדפסה, צבע תוכן קבוע (DD-24)
  ink: const Color(0xff000000),
);

Future<Uint8List> _compressOpaqueRgba(Uint8List rgba) => Isolate.run(() {
  final rgb = Uint8List(rgba.length ~/ 4 * 3);
  for (var source = 0, target = 0; source < rgba.length; source += 4) {
    rgb[target++] = rgba[source];
    rgb[target++] = rgba[source + 1];
    rgb[target++] = rgba[source + 2];
  }
  return Uint8List.fromList(zlib.encode(rgb));
});

/// תמונת RGB של עמוד אחד, לעמוד שאינו ניתן לשרטוט וקטורי.
Future<PdfImage> _rasterDafPage(
  PdfDocument document,
  DafPreparedPage page,
  int width,
) async {
  final height = (width * page.page.aspect).ceil();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final ByteData? raw;
  final ui.Picture picture;
  try {
    page.paintPage(
      canvas,
      Rect.fromLTWH(0, 0, width.toDouble(), width * page.page.aspect),
    );
  } finally {
    picture = recorder.endRecording();
  }
  try {
    final image = await picture.toImage(width, height);
    try {
      raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
  if (raw == null) throw StateError('Page image unavailable');
  final bytes = await _compressOpaqueRgba(
    raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
  );
  // אותו זרם PDF של תמונת RGB, בסינון Flate ללא אובדן צבע או חדות.
  return PdfImage.jpegStream(
    document,
    width: width,
    height: height,
    length: bytes.length,
    write: (output) => output.putBytes(bytes),
  )..params['/Filter'] = const PdfName('/FlateDecode');
}

/// עמוד בגיליון: מתוכנן לשרטוט וקטורי, או תמונה כשלא ניתן.
class _Slot {
  _Slot(this.aspect, {this.plan, this.raster});
  final double aspect;
  final DafVectorPagePlan? plan;
  final PdfImage? raster;
}

const double _slotGap = .025;

void _paintSheet(PdfGraphics canvas, PdfPoint size, List<_Slot?> slots) {
  final n = slots.length;
  final aspect = slots.whereType<_Slot>().map((s) => s.aspect).reduce(math.max);
  final gap = size.x * _slotGap;
  var width = (size.x - gap * (n - 1)) / n;
  if (width * aspect > size.y) width = size.y / aspect;
  final left = (size.x - (n * width + gap * (n - 1))) / 2;
  final top = size.y - (size.y - width * aspect) / 2;
  for (var i = 0; i < n; i++) {
    final slot = slots[i];
    if (slot == null) continue;
    final height = width * slot.aspect;
    // הכפולה נקראת מימין לשמאל: העמוד הראשון מימין.
    final target = PdfRect(
      left + (n - 1 - i) * (width + gap),
      top - height,
      width,
      height,
    );
    final plan = slot.plan;
    if (plan != null) {
      paintDafVectorPage(canvas, plan, target);
    } else {
      canvas.drawImage(
        slot.raster!,
        target.x,
        target.y,
        target.width,
        target.height,
      );
    }
  }
}

/// עמודים מוכנים של ההדפסה שעוד לא שוחררו (לבדיקות דליפה).
@visibleForTesting
int debugLivePreparedPages = 0;

/// PDF של העמודים [selected]: טקסט וקטורי בגופני הקורא, וכל עמוד שאינו ניתן
/// לשרטוט כזה — כתמונה. [transformPage] משנה עמוד שנטען לפני השרטוט.
/// [styleFor] נותן את הסגנון של כל עמוד כשהטווח חוצה מהדורות; בלעדיו [style].
Future<Uint8List> buildDafPrintPdf({
  required List<DafPageRef> pages,
  required List<int> selected,
  required DafPageLoader loader,
  required DafStyle style,
  required DafBookLayout layout,
  DafFirstSide Function(String tract)? firstSide,
  Future<DafStyle> Function(DafPageRef page)? styleFor,
  required PdfPageFormat format,
  double dpi = 300,
  double pageMargin = 0,
  bool header = true,
  bool vector = true,
  String? Function(DafPageRef)? pageLabel,
  String Function(String)? tractLabel,
  DafPageTransform? transformPage,
  DafFontFacesResolver? resolveFaces,
  void Function(DafPageRef page, Object reason)? onRasterFallback,
  String? sourceAttribution,
  bool Function()? isCancelled,
}) async {
  void checkCancelled() {
    if (isCancelled?.call() ?? false) throw const PdfExportCancelledException();
  }

  // מסירה ללולאת האירועים בין עמודים: ה-await-ים כאן על עתידים שכבר הושלמו.
  Future<void> yieldOrCancel() async {
    await Future<void>.delayed(Duration.zero);
    checkCancelled();
  }

  final credit = stripHtmlPreservingBreaks(sourceAttribution ?? '').trim();
  final doc = pw.Document(subject: credit.isEmpty ? null : credit);
  final footerFont = await loadOtzariaPrintFooterFont();
  // כמו כותרת ההדפסה הרגילה: הגופן המובנה הראשון, ו-Noto לסימנים החסרים בו.
  final headerFont = pw.Font.ttf(
    await rootBundle.load(AppFonts.fontPaths.values.first),
  );
  final headerFallback = pw.Font.ttf(
    await rootBundle.load(AppFonts.fontPaths['NotoSerifHebrew']!),
  );
  final fonts = DafVectorFonts(doc.document, resolve: resolveFaces);
  var fallbackLogged = false;
  try {
    final sheets = dafPrintSheets(
      selected,
      pages.length,
      layout,
      pages: pages,
      firstSide: firstSide,
    );
    final paperStyle = _paperStyle(style);
    for (var sheetIndex = 0; sheetIndex < sheets.length; sheetIndex++) {
      final sheet = sheets[sheetIndex];
      final columns = sheet.length;
      final slotWidth =
          (format.width - 2 * pageMargin) *
          (1 - _slotGap * (columns - 1)) /
          columns;
      final rasterWidth = (slotWidth / PdfPageFormat.inch * dpi).round().clamp(
        1,
        5000,
      );
      final slots = <_Slot?>[];
      for (final i in sheet) {
        if (i == null) {
          slots.add(null);
          continue;
        }
        await yieldOrCancel();
        var data = await loader(i);
        checkCancelled();
        if (transformPage != null) data = await transformPage(data);
        checkCancelled();
        final pageStyle = styleFor == null
            ? paperStyle
            : _paperStyle(await styleFor(pages[i]));
        checkCancelled();
        final prepared = DafPreparedPage.prepare(data, style: pageStyle);
        debugLivePreparedPages++;
        try {
          DafVectorPagePlan? plan;
          if (vector) {
            try {
              final export = prepared.exportLayout();
              checkCancelled();
              plan = await planDafVectorPage(export, fonts);
            } on PdfExportCancelledException {
              rethrow;
            } catch (error, stackTrace) {
              onRasterFallback?.call(pages[i], error);
              debugPrint('[TalmudDaf] page ${pages[i].page} printed as image');
              if (!fallbackLogged) {
                fallbackLogged = true;
                ErrorLogFile.appendInBackground(
                  title: '[TalmudDaf] fixed page printed as image',
                  error: error,
                  stackTrace: stackTrace,
                  details: {'Page': '${pages[i].tract} ${pages[i].page}'},
                );
              }
            }
          }
          slots.add(
            _Slot(
              data.aspect,
              plan: plan,
              raster: plan == null
                  ? await _rasterDafPage(doc.document, prepared, rasterWidth)
                  : null,
            ),
          );
        } finally {
          prepared.dispose();
          debugLivePreparedPages--;
        }
      }
      if (slots.every((s) => s == null)) throw ArgumentError('Empty sheet');
      final title = header
          ? dafPrintSheetHeader(
              [for (final i in sheet) i == null ? null : pages[i]],
              pageLabel: pageLabel,
              tractLabel: tractLabel,
            )
          : null;
      // Page.generate רק רושם עמוד; addPage שומר את תכנית השרטוט עד save.
      // מציירים עכשיו ומשחררים את התכניות לפני טעינת הגיליון הבא.
      final page = pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.all(pageMargin),
        theme: pw.ThemeData.withFont(base: footerFont),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              pw.Padding(
                padding: const pw.EdgeInsets.fromLTRB(12, 6, 12, 4),
                child: pw.Text(
                  title,
                  textDirection: pw.TextDirection.rtl,
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(
                    font: headerFont,
                    fontFallback: [headerFallback],
                    fontSize: 10,
                    color: PdfColors.grey,
                  ),
                ),
              ),
            pw.Expanded(
              child: pw.CustomPaint(
                size: const PdfPoint(double.infinity, double.infinity),
                painter: (canvas, size) => _paintSheet(canvas, size, slots),
              ),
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
      );
      page.generate(doc);
      page.postProcess(doc);
      slots.clear();
    }
    await yieldOrCancel();
    final bytes = await doc.document.save(enableEventLoopBalancing: true);
    checkCancelled();
    return bytes;
  } finally {
    fonts.dispose();
  }
}

/// עמודים שכבר נבדקו בבקשת הדפסה, בלי למנוע את איסופם מהזיכרון.
class DafPrintPageCache {
  final _loaded = <int, WeakReference<DafPage>>{};

  Future<DafPage> load(
    int i,
    Future<DafPage> Function() loader, {
    bool Function()? isCancelled,
  }) async {
    if (isCancelled?.call() ?? false) throw const PdfExportCancelledException();
    final page = _loaded[i]?.target ?? await loader();
    if (isCancelled?.call() ?? false) throw const PdfExportCancelledException();
    _loaded[i] = WeakReference(page);
    return page;
  }
}

/// ה-PDF האחרון של מסך ההדפסה: משמש שוב כל עוד המפתח (טווח, דף, שוליים),
/// מקור העמודים, ההגנה שנבדקה זה עתה וגרסת הספרייה לא השתנו.
class DafPrintPdfCache {
  ({
    Object key,
    Object owner,
    Object protection,
    Uint8List bytes,
    void Function() validity,
  })?
  _entry;

  /// [captureValidity] מצלם את גרסת הספרייה ומחזיר בודק שזורק כשהשתנתה.
  Future<Uint8List> obtain({
    required Object key,
    required Object owner,
    required Object protection,
    required Future<void Function()> Function() captureValidity,
    required Future<Uint8List> Function() build,
  }) async {
    final entry = _entry;
    if (entry != null &&
        entry.key == key &&
        identical(entry.owner, owner) &&
        entry.protection == protection) {
      try {
        entry.validity();
        return entry.bytes;
      } on StateError {
        _entry = null;
      }
    }
    final validity = await captureValidity();
    final bytes = await build();
    validity();
    _entry = (
      key: key,
      owner: owner,
      protection: protection,
      bytes: bytes,
      validity: validity,
    );
    return bytes;
  }

  void clear() => _entry = null;
}
