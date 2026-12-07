import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:meta/meta.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium_bindings;
import 'package:pdfrx_engine/pdfrx_engine.dart';

/// קריאת worker אחת: טקסטי העמודים מ-[first] ועד לפני [end] לפי הסדר, עד
/// שהתקציב מוצה (לפחות עמוד אחד).
typedef PdfTextBatchRunner = Future<List<String>> Function(int first, int end);

/// טקסט עמודי PDF לאינדוקס, כפי ש-[PdfPage.loadText] מחזיר אותו, במנות.
///
/// כל מנה היא קריאת worker אחת שמחזירה עמודים רבים ורק את הטקסט שלהם:
/// מלבני התווים נשארים ב-worker, ואין סבב UI לכל עמוד.
class PdfPageTextBatches {
  @visibleForTesting
  PdfPageTextBatches(this.pageCount, this._run) : _cancelFlag = null;

  PdfPageTextBatches._native(this.pageCount, this._run, this._cancelFlag);

  /// ‏20ms לקריאה, כמו מנות המדידה של pdfrx: קורא שממתין בתור ה-worker
  /// מחכה לכל היותר מנה אחת.
  static const defaultBudget = Duration(milliseconds: 20);

  /// [document] חייב להישאר פתוח עד ש-[close] מסתיים.
  static Future<PdfPageTextBatches> open(
    PdfDocument document, {
    Duration budget = defaultBudget,
  }) async {
    final handle = await document.useNativeDocumentHandle((handle) => handle);
    final cancelFlag = calloc<Bool>();
    final modulePath = Pdfrx.pdfiumModulePath;
    final normalizeHebrew = Pdfrx.normalizeHebrewText;
    final decodeLegacyHebrew = Pdfrx.decodeLegacyHebrewText;
    return PdfPageTextBatches._native(
      document.pages.length,
      (first, end) => PdfrxEntryFunctions.instance.compute(_extractTextBatch, (
        document: handle,
        modulePath: modulePath,
        first: first,
        end: end,
        budgetMicros: budget.inMicroseconds,
        normalizeHebrew: normalizeHebrew,
        decodeLegacyHebrew: decodeLegacyHebrew,
        cancelFlag: cancelFlag.address,
      )),
      cancelFlag,
    );
  }

  final int pageCount;
  final PdfTextBatchRunner _run;
  Pointer<Bool>? _cancelFlag;

  final _texts = <int, String>{};
  Future<void>? _inFlight;
  int _covered = 0;
  bool _cancelled = false;

  /// טקסט העמוד [pageIndex], או null אחרי [cancel].
  Future<String?> textOf(int pageIndex) async {
    RangeError.checkValidIndex(pageIndex, this, 'pageIndex', pageCount);
    for (;;) {
      final text = _texts.remove(pageIndex);
      if (text != null || _cancelled) return text;
      final running = _inFlight;
      if (running == null) break;
      await running;
    }
    // עמוד שמנה קודמת כבר כיסתה (ניסיון חוזר) מחולץ לבדו.
    final end = pageIndex < _covered ? pageIndex + 1 : pageCount;
    final batch = _run(pageIndex, end).then((texts) {
      if (_cancelled) return;
      for (var i = 0; i < texts.length; i++) {
        _texts[pageIndex + i] = texts[i];
      }
      if (pageIndex + texts.length > _covered) {
        _covered = pageIndex + texts.length;
      }
    });
    _inFlight = batch
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _inFlight = null);
    await batch;
    return _texts.remove(pageIndex);
  }

  /// עוצר את המנה הרצה אחרי העמוד הנוכחי ומבטל מנות שטרם התחילו.
  void cancel() {
    _cancelled = true;
    _cancelFlag?.value = true;
  }

  /// מסתיים כשה-worker כבר לא נוגע במסמך; רק אחריו מותר לסגור אותו.
  Future<void> close() async {
    cancel();
    for (var running = _inFlight; running != null; running = _inFlight) {
      await running;
    }
    _texts.clear();
    final flag = _cancelFlag;
    _cancelFlag = null;
    if (flag != null) calloc.free(flag);
  }
}

/// הבקשה שנשלחת ל-worker; [cancelFlag] הוא כתובת דגל הביטול הנייטיבי.
typedef PdfTextBatchRequest = ({
  int document,
  String? modulePath,
  int first,
  int end,
  int budgetMicros,
  bool normalizeHebrew,
  bool decodeLegacyHebrew,
  int cancelFlag,
});

final _pdfiumByModule = <String?, pdfium_bindings.PDFium>{};

/// רץ ב-worker של pdfrx. כל עמוד נבנה כמו ב-`loadText` של pdfrx: Unicode
/// ומלבן לכל תו, ונרמול העברית (שזקוק למלבנים) לפני שמחזירים טקסט בלבד.
List<String> _extractTextBatch(PdfTextBatchRequest request) {
  final pdfium = _pdfiumByModule[request.modulePath] ??= pdfium_bindings
      .getPdfium(modulePath: request.modulePath);
  final document = pdfium_bindings.FPDF_DOCUMENT.fromAddress(request.document);
  final cancelled = Pointer<Bool>.fromAddress(request.cancelFlag);
  final clock = Stopwatch()..start();
  final texts = <String>[];
  using((arena) {
    final box = arena<Double>(4);
    final bounds = arena<pdfium_bindings.FS_RECTF>();
    for (var index = request.first; index < request.end; index++) {
      if (cancelled.value) break;
      texts.add(_pageText(pdfium, document, index, box, bounds, request));
      if (clock.elapsedMicroseconds >= request.budgetMicros) break;
    }
  });
  return texts;
}

String _pageText(
  pdfium_bindings.PDFium pdfium,
  pdfium_bindings.FPDF_DOCUMENT document,
  int index,
  Pointer<Double> box,
  Pointer<pdfium_bindings.FS_RECTF> bounds,
  PdfTextBatchRequest request,
) {
  final page = pdfium.FPDF_LoadPage(document, index);
  if (page == nullptr) return '';
  final textPage = pdfium.FPDFText_LoadPage(page);
  try {
    // כמו ב-pdfrx: מלבני התווים יחסית לפינת ה-bounding box של העמוד.
    if (pdfium.FPDF_GetPageBoundingBox(page, bounds) == 0) {
      bounds.ref
        ..left = 0
        ..bottom = 0;
    }
    final left = bounds.ref.left.toDouble();
    final bottom = bounds.ref.bottom.toDouble();
    final count = pdfium.FPDFText_CountChars(textPage);
    final text = StringBuffer();
    final rects = <PdfRect>[];
    for (var i = 0; i < count; i++) {
      text.writeCharCode(pdfium.FPDFText_GetUnicode(textPage, i));
      pdfium.FPDFText_GetCharBox(textPage, i, box, box + 2, box + 3, box + 1);
      rects.add(
        PdfRect(box[0] - left, box[1] - bottom, box[2] - left, box[3] - bottom),
      );
    }
    final raw = PdfPageRawText(text.toString(), rects);
    if (!request.normalizeHebrew) return raw.fullText;
    return PdfHebrewTextNormalizer.normalize(
      raw,
      decodeLegacyEncoding: request.decodeLegacyHebrew,
    ).fullText;
  } finally {
    pdfium.FPDFText_ClosePage(textPage);
    pdfium.FPDF_ClosePage(page);
  }
}
