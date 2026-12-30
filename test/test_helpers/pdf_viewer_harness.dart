import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

/// צופה PDF אמיתי (pdfium) על קובץ זמני שכל עמוד בו הוא שורה מ-pages.
class PdfViewerHarness {
  PdfViewerHarness._(this._tester, this.book, this.viewer);

  final WidgetTester _tester;
  final PdfBook book;
  final PdfViewerController viewer;
  late BuildContext context;

  /// [onViewer] רץ לפני שהצופה נבנה ומחזיר את ציורי העמוד שלו.
  static Future<PdfViewerHarness> pump(
    WidgetTester tester,
    List<String> pages, {
    List<PdfViewerPagePaintCallback> Function(
      PdfBook book,
      PdfViewerController viewer,
    )?
    onViewer,
  }) async {
    final originalModulePath = Pdfrx.pdfiumModulePath;
    final module = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$module',
    ).absolute.path;
    addTearDown(() => Pdfrx.pdfiumModulePath = originalModulePath);
    final directory = Directory.systemTemp.createTempSync('otzaria-pdf-');
    addTearDown(() => directory.deleteSync(recursive: true));
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          ..setMockMethodCallHandler(
            pathProvider,
            (_) async => directory.path,
          );
    addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));

    final file = File('${directory.path}/book.pdf');
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      final document = pw.Document();
      for (final line in pages) {
        document.addPage(
          pw.Page(
            pageFormat: const PdfPageFormat(400, 500),
            build: (_) => pw.Text(line),
          ),
        );
      }
      await file.writeAsBytes(await document.save());
    });

    final harness = PdfViewerHarness._(
      tester,
      PdfBook(title: 'ספר בדיקה', path: file.path),
      PdfViewerController(),
    );
    final paint = onViewer?.call(harness.book, harness.viewer);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            harness.context = context;
            return PdfViewer.file(
              file.path,
              controller: harness.viewer,
              params: PdfViewerParams(pagePaintCallbacks: paint),
            );
          },
        ),
      ),
    );
    // הצופה מוכן כשכל העמודים נטענו, כדי שטקסט כל עמוד זמין.
    await harness.settleUntil(
      () =>
          harness.viewer.isReady &&
          harness.viewer.document.pages.every((page) => page.isLoaded),
    );
    expect(harness.viewer.isReady, isTrue);
    return harness;
  }

  Future<void> settle() async {
    await _tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await _tester.pump(const Duration(milliseconds: 20));
  }

  Future<void> settleUntil(bool Function() ready) async {
    for (var i = 0; i < 200 && !ready(); i++) {
      await settle();
    }
  }

  /// מתחילת [from] בעמוד [firstPage] עד סוף [to] בעמוד [lastPage].
  Future<PdfTextSelectionRange> range(
    int firstPage,
    String from,
    int lastPage,
    String to,
  ) async => (await _tester.runAsync(() async {
    final cache = PdfPageTextCache.forDocument(viewer.document);
    final first = await cache.load(viewer.document.pages[firstPage - 1]);
    final last = await cache.load(viewer.document.pages[lastPage - 1]);
    return PdfTextSelectionRange.fromPoints(
      PdfTextSelectionPoint(first, first.fullText.indexOf(from)),
      // סוף הטווח כולל את התו שבו.
      PdfTextSelectionPoint(last, last.fullText.indexOf(to) + to.length - 1),
    );
  }))!;

  Future<void> select(PdfTextSelectionRange range) async {
    await _tester.runAsync(
      () => viewer.textSelectionDelegate.setTextSelectionPointRange(range),
    );
    await settle();
  }

  Future<void> close() async {
    await _tester.pumpWidget(const SizedBox.shrink());
    await _tester.pump(const Duration(milliseconds: 200));
  }
}
