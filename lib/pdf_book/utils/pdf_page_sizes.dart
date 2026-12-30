import 'dart:ffi' show AllocatorAlloc, StructPointer;
import 'dart:ui' show Size;

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium_bindings;
import 'package:pdfrx/pdfrx.dart';

/// מידות כל עמודי [document] מתוך מילון העמודים, בלי לפענח את תוכנם: פענוח
/// עמוד סרוק אחד נמשך עשרות אלפיות שנייה. עמוד פגום מקבל [Size.zero].
/// null כשמנוע ה-PDF אינו מריץ משימות ב-worker.
Future<List<Size>?> readPdfPageSizes(PdfDocument document) async {
  final backend = PdfrxEntryFunctions.instance;
  if (backend is! PdfrxCooperativeTaskRunner) return null;
  return (backend as PdfrxCooperativeTaskRunner).computeCooperativeTask(
    _PageSizesTask.new,
    Pdfrx.pdfiumModulePath,
    document: document,
    priority: BackgroundWorkerPriority.high,
  );
}

class _PageSizesTask extends BackgroundWorkerTask<List<Size>> {
  _PageSizesTask(this._modulePath, int? documentHandle)
    : _documentHandle = documentHandle!;

  /// מסמך ענק אינו חוסם את ה-worker ברצף אחד.
  static const _pagesPerStep = 500;

  final String? _modulePath;
  final int _documentHandle;

  @override
  final List<Size> result = [];

  @override
  bool run() => using((arena) {
    final pdfium = pdfium_bindings.getPdfium(modulePath: _modulePath);
    final document = pdfium_bindings.FPDF_DOCUMENT.fromAddress(_documentHandle);
    final count = pdfium.FPDF_GetPageCount(document);
    final size = arena<pdfium_bindings.FS_SIZEF>();
    for (var i = 0; i < _pagesPerStep && result.length < count; i++) {
      final found = pdfium.FPDF_GetPageSizeByIndexF(
        document,
        result.length,
        size,
      );
      result.add(
        found == 0 ? Size.zero : Size(size.ref.width, size.ref.height),
      );
    }
    return result.length >= count;
  });

  @override
  void dispose() {}
}
