/// סידור עמודי PDF בגיליונות באמצעות PDFium, תוך שימור טקסט וגרפיקה וקטורית.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium_bindings;
import 'package:pdfrx/pdfrx.dart';

import 'pdf_export_cancellation.dart';

/// סדר עמודי המקור בתאי הגיליון; null שומר תא ריק רק לפני עמוד מאוחר יותר.
@visibleForTesting
List<int?> sheetSlotOrder({
  required int firstIndex,
  required int lastIndex,
  required int rows,
  required int cols,
  bool rightToLeft = true,
}) {
  final count = lastIndex - firstIndex + 1;
  final cells = rows * cols;
  final slots = <int?>[];
  for (var sheet = 0; sheet * cells < count; sheet++) {
    for (var row = 0; row < rows; row++) {
      for (var col = 0; col < cols; col++) {
        final logicalCol = rightToLeft ? cols - 1 - col : col;
        final offset = sheet * cells + row * cols + logicalCol;
        slots.add(offset < count ? firstIndex + offset : null);
      }
    }
  }
  while (slots.isNotEmpty && slots.last == null) {
    slots.removeLast();
  }
  return slots;
}

/// מסדר עמודים בגיליונות ומפנה את העובד בין השלבים ובמנות סידור הקריאה.
/// [document] בבעלות הקורא עד הסיום. ייבוא, N-up ושמירה הן קריאות אטומיות.
Future<Uint8List> composePdfSheets(
  PdfDocument document, {
  required int firstIndex,
  required int lastIndex,
  required int rows,
  required int cols,
  required double sheetWidth,
  required double sheetHeight,
  bool rightToLeft = true,
}) async {
  final request = _composeRequest(
    firstIndex: firstIndex,
    lastIndex: lastIndex,
    rows: rows,
    cols: cols,
    sheetWidth: sheetWidth,
    sheetHeight: sheetHeight,
    rightToLeft: rightToLeft,
  );
  final result = await _runCompose(document, request);
  return result.bytes!;
}

/// כותב ישירות לקובץ ביניים בבעלות הקורא ומחזיר את מספר הבתים שנכתבו.
/// אינו מפרסם או מוחק את הקובץ; [document] חייב להישאר פתוח עד ההשלמה.
Future<int> composePdfSheetsToFile(
  PdfDocument document, {
  required String outputPath,
  required int firstIndex,
  required int lastIndex,
  required int rows,
  required int cols,
  required double sheetWidth,
  required double sheetHeight,
  bool rightToLeft = true,
  PdfExportCancellationToken? cancellationToken,
}) async {
  final lease = cancellationToken?.acquire();
  try {
    final request = _composeRequest(
      firstIndex: firstIndex,
      lastIndex: lastIndex,
      rows: rows,
      cols: cols,
      sheetWidth: sheetWidth,
      sheetHeight: sheetHeight,
      rightToLeft: rightToLeft,
      outputPath: outputPath,
      cancellationAddress: lease?.address ?? 0,
    );
    final result = await _runCompose(document, request);
    PdfExportCancellationToken.throwIfCancelledAt(lease?.address ?? 0);
    return result.length;
  } finally {
    lease?.dispose();
  }
}

_ComposeRequest _composeRequest({
  required int firstIndex,
  required int lastIndex,
  required int rows,
  required int cols,
  required double sheetWidth,
  required double sheetHeight,
  required bool rightToLeft,
  String? outputPath,
  int cancellationAddress = 0,
}) {
  if (firstIndex < 0 ||
      lastIndex < firstIndex ||
      rows <= 0 ||
      cols <= 0 ||
      !sheetWidth.isFinite ||
      sheetWidth <= 0 ||
      !sheetHeight.isFinite ||
      sheetHeight <= 0) {
    throw ArgumentError('Invalid PDF sheet range or dimensions.');
  }
  PdfExportCancellationToken.throwIfCancelledAt(cancellationAddress);
  return (
    modulePath: Pdfrx.pdfiumModulePath,
    slots: sheetSlotOrder(
      firstIndex: firstIndex,
      lastIndex: lastIndex,
      rows: rows,
      cols: cols,
      rightToLeft: rightToLeft,
    ),
    rows: rows,
    cols: cols,
    sheetWidth: sheetWidth,
    sheetHeight: sheetHeight,
    rightToLeft: rightToLeft,
    outputPath: outputPath,
    cancellationAddress: cancellationAddress,
  );
}

typedef _ComposeRequest = ({
  String? modulePath,
  List<int?> slots,
  int rows,
  int cols,
  double sheetWidth,
  double sheetHeight,
  bool rightToLeft,
  String? outputPath,
  int cancellationAddress,
});

typedef _ComposeResult = ({Uint8List? bytes, int length});

class _FileComposeFailure {
  const _FileComposeFailure(this.error, this.stack);
  final Object error;
  final String stack;
}

Future<_ComposeResult> _runCompose(
  PdfDocument document,
  _ComposeRequest request,
) async {
  final backend = PdfrxEntryFunctions.instance;
  final result = backend is PdfrxCooperativeTaskRunner
      ? await (backend as PdfrxCooperativeTaskRunner).computeCooperativeTask(
          _ComposeTask.new,
          request,
          document: document,
        )
      : await backend.compute(_composeSynchronously, (
          request: request,
          handle: await document.useNativeDocumentHandle((handle) => handle),
        ));
  if (result is _FileComposeFailure) {
    Error.throwWithStackTrace(
      result.error,
      StackTrace.fromString(result.stack),
    );
  }
  return result as _ComposeResult;
}

Object _composeSynchronously(({_ComposeRequest request, int handle}) input) {
  final task = _ComposeTask(input.request, input.handle);
  try {
    while (!task.run()) {}
    return task.result;
  } finally {
    task.dispose();
  }
}

class _ComposeTask extends BackgroundWorkerTask<Object> {
  _ComposeTask(this.request, int? nativeDocumentHandle)
    : _sourceHandle = nativeDocumentHandle!;

  final _ComposeRequest request;
  final int _sourceHandle;
  pdfium_bindings.FPDF_DOCUMENT? _arranged;
  pdfium_bindings.FPDF_DOCUMENT? _sheets;
  int _cursor = 0;
  Object? _result;

  @override
  bool get isCanceled =>
      PdfExportCancellationToken.isCancelledAt(request.cancellationAddress);

  @override
  Object get result => _result!;

  @override
  bool run() {
    try {
      PdfExportCancellationToken.throwIfCancelledAt(
        request.cancellationAddress,
      );
      final pdfium = pdfium_bindings.getPdfium(modulePath: request.modulePath);
      if (_arranged == null) {
        _arranged = pdfium.FPDF_CreateNewDocument();
        if (_arranged!.address == 0) {
          throw StateError('PDFium could not create the output document.');
        }
        // One bulk import preserves shared fonts and images across all sheets.
        using(
          (arena) => _arrange(
            pdfium,
            pdfium_bindings.FPDF_DOCUMENT.fromAddress(_sourceHandle),
            _arranged!,
            request,
            arena,
          ),
        );
        return false;
      }
      final single = request.rows * request.cols == 1;
      if (!single && _sheets == null) {
        _sheets = pdfium.FPDF_ImportNPagesToOne(
          _arranged!,
          request.sheetWidth,
          request.sheetHeight,
          request.cols,
          request.rows,
        );
        if (_sheets!.address == 0) {
          throw StateError('PDFium could not compose the sheets.');
        }
        return false;
      }
      final output = _sheets ?? _arranged!;
      final count = pdfium.FPDF_GetPageCount(output);
      if (!single && request.rightToLeft && _cursor < count) {
        final end = min(_cursor + 32, count);
        using(
          (arena) => _putCellsInReadingOrder(
            pdfium,
            output,
            request,
            arena,
            firstPage: _cursor,
            endPage: end,
          ),
        );
        _cursor = end;
        return false;
      }
      _result = using((arena) => _save(pdfium, output, request, arena));
      return true;
    } on PdfExportCancelledException catch (error, stack) {
      _result = _FileComposeFailure(error, stack.toString());
      return true;
    } on FileSystemException catch (error, stack) {
      final osError = error.osError;
      _result = _FileComposeFailure(
        FileSystemException(
          error.message,
          error.path,
          osError == null ? null : OSError(osError.message, osError.errorCode),
        ),
        stack.toString(),
      );
      return true;
    }
  }

  @override
  void dispose() {
    final pdfium = pdfium_bindings.getPdfium(modulePath: request.modulePath);
    for (final document in [_sheets, _arranged]) {
      if (document != null && document.address != 0) {
        pdfium.FPDF_CloseDocument(document);
      }
    }
    _sheets = null;
    _arranged = null;
  }
}

typedef _WriteBlock = Int Function(
  Pointer<pdfium_bindings.FPDF_FILEWRITE>,
  Pointer<Void>,
  UnsignedLong,
);

/// `FPDF_SaveAsCopy` flag: write the whole file rather than an update.
const int _noIncremental = 2;

/// מעתיק לפי סדר התאים; תא ריק מקבל את גודל עמוד המקור הראשון.
void _arrange(
  pdfium_bindings.PDFium pdfium,
  pdfium_bindings.FPDF_DOCUMENT source,
  pdfium_bindings.FPDF_DOCUMENT target,
  _ComposeRequest request,
  Arena arena,
) {
  final slots = request.slots;
  final firstPage = slots.firstWhere((slot) => slot != null)!;
  final width = arena<Double>();
  final height = arena<Double>();
  pdfium.FPDF_GetPageSizeByIndex(source, firstPage, width, height);

  final indices = arena<Int>(slots.length);
  var count = 0;
  for (final slot in slots) {
    if (slot != null) indices[count++] = slot;
  }
  PdfExportCancellationToken.throwIfCancelledAt(request.cancellationAddress);
  if (pdfium.FPDF_ImportPagesByIndex(target, source, indices, count, 0) == 0) {
    throw StateError('PDFium could not copy the pages.');
  }
  for (var index = 0; index < slots.length; index++) {
    if (slots[index] != null) continue;
    PdfExportCancellationToken.throwIfCancelledAt(request.cancellationAddress);
    final page = pdfium.FPDFPage_New(target, index, width.value, height.value);
    pdfium.FPDF_ClosePage(page);
  }
}

/// PDFium inserts cells left to right; RTL extraction and selection need the right cell first.
void _putCellsInReadingOrder(
  pdfium_bindings.PDFium pdfium,
  pdfium_bindings.FPDF_DOCUMENT sheets,
  _ComposeRequest request,
  Arena arena, {
  required int firstPage,
  required int endPage,
}) {
  final cellWidth = request.sheetWidth / request.cols;
  final cellHeight = request.sheetHeight / request.rows;
  final left = arena<Float>();
  final bottom = arena<Float>();
  final right = arena<Float>();
  final top = arena<Float>();

  int readingIndex(pdfium_bindings.FPDF_PAGEOBJECT object) {
    // An empty cell's form has no bounds; its place in the order is moot.
    if (pdfium.FPDFPageObj_GetBounds(object, left, bottom, right, top) == 0) {
      return 1 << 30;
    }
    final centerX = (left.value + right.value) / 2;
    final centerY = (bottom.value + top.value) / 2;
    final row = ((request.sheetHeight - centerY) / cellHeight).floor();
    final col = (centerX / cellWidth).floor();
    return row * request.cols + (request.cols - 1 - col);
  }

  for (var index = firstPage; index < endPage; index++) {
    PdfExportCancellationToken.throwIfCancelledAt(request.cancellationAddress);
    final page = pdfium.FPDF_LoadPage(sheets, index);
    if (page.address == 0) {
      throw StateError('PDFium could not reopen sheet ${index + 1}.');
    }
    try {
      final objects = [
        for (var i = 0; i < pdfium.FPDFPage_CountObjects(page); i++)
          pdfium.FPDFPage_GetObject(page, i),
      ];
      final order = {
        for (final object in objects) object: readingIndex(object),
      };
      final sorted = [...objects]
        ..sort((a, b) => order[a]!.compareTo(order[b]!));
      for (final object in objects) {
        pdfium.FPDFPage_RemoveObject(page, object);
      }
      for (final object in sorted) {
        pdfium.FPDFPage_InsertObject(page, object);
      }
      if (pdfium.FPDFPage_GenerateContent(page) == 0) {
        throw StateError('PDFium could not rewrite sheet ${index + 1}.');
      }
    } finally {
      pdfium.FPDF_ClosePage(page);
    }
  }
}

_ComposeResult _save(
  pdfium_bindings.PDFium pdfium,
  pdfium_bindings.FPDF_DOCUMENT document,
  _ComposeRequest request,
  Arena arena,
) {
  PdfExportCancellationToken.throwIfCancelledAt(request.cancellationAddress);
  final path = request.outputPath;
  final file = path == null ? null : File(path).openSync(mode: FileMode.write);
  final output = file == null ? BytesBuilder() : null;
  var written = 0;
  Object? writeError;
  StackTrace? writeStack;
  int write(
    Pointer<pdfium_bindings.FPDF_FILEWRITE> _,
    Pointer<Void> data,
    int size,
  ) {
    if (writeError != null) return 0;
    try {
      PdfExportCancellationToken.throwIfCancelledAt(
        request.cancellationAddress,
      );
      // The native buffer is reused after return; finish the write while it is valid.
      final bytes = data.cast<Uint8>().asTypedList(size);
      if (file != null) {
        file.writeFromSync(bytes);
      } else {
        output!.add(bytes);
      }
      written += size;
      return 1;
    } catch (error, stack) {
      writeError = error;
      writeStack = stack;
      return 0;
    }
  }

  NativeCallable<_WriteBlock>? callback;
  Object? primaryError;
  try {
    callback = NativeCallable<_WriteBlock>.isolateLocal(
      write,
      exceptionalReturn: 0,
    );
    final fileWrite = arena<pdfium_bindings.FPDF_FILEWRITE>();
    fileWrite.ref
      ..version = 1
      ..WriteBlock = callback.nativeFunction;
    final saved = pdfium.FPDF_SaveAsCopy(document, fileWrite, _noIncremental);
    if (writeError != null) {
      Error.throwWithStackTrace(writeError!, writeStack!);
    }
    if (saved == 0) {
      throw StateError('PDFium could not write the sheets.');
    }
    PdfExportCancellationToken.throwIfCancelledAt(request.cancellationAddress);
    file?.flushSync();
    return (bytes: output?.takeBytes(), length: written);
  } catch (error) {
    primaryError = error;
    rethrow;
  } finally {
    callback?.close();
    try {
      file?.closeSync();
    } catch (_) {
      // Cleanup must not hide the write failure or turn cancellation into an error.
      if (primaryError == null) rethrow;
    }
  }
}
