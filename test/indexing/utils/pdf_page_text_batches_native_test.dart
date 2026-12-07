import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/indexing/utils/pdf_page_text_batches.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../tool/perf_probe/pdf_text_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final originalModulePath = Pdfrx.pdfiumModulePath;
  final originalNormalize = Pdfrx.normalizeHebrewText;
  final originalDecodeLegacy = Pdfrx.decodeLegacyHebrewText;
  late Directory directory;
  late File corpus;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('pdf-text-batches-');
    final moduleName = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$moduleName',
    ).absolute.path;
    await pdfrxInitialize(tmpPath: directory.path);
    // עברית, ניקוד, טורים, כיוונים מעורבים, עמודים מסובבים, סדר חזותי ומיפוי ישן.
    corpus = File('${directory.path}/corpus.pdf');
    await writePdfTextFixture(
      corpus,
      fontFile: File('fonts/Tinos-Regular.ttf'),
    );
  });
  tearDownAll(() async {
    Pdfrx.pdfiumModulePath = originalModulePath;
    Pdfrx.normalizeHebrewText = originalNormalize;
    Pdfrx.decodeLegacyHebrewText = originalDecodeLegacy;
    await directory.delete(recursive: true);
  });

  for (final normalize in [true, false]) {
    test(
      'מנות מחזירות את הטקסט של loadText תו בתו (נרמול: $normalize)',
      () async {
        Pdfrx.normalizeHebrewText = normalize;
        Pdfrx.decodeLegacyHebrewText = normalize;
        final document = await PdfDocument.openFile(corpus.path);
        try {
          final expected = [
            for (final page in document.pages)
              (await page.loadText())!.fullText,
          ];
          expect(expected, hasLength(pdfTextFixturePageCount));
          // עמוד אחד לכל מנה, מנות של 20ms, וכל הספר במנה אחת.
          for (final budget in [
            Duration.zero,
            PdfPageTextBatches.defaultBudget,
            const Duration(minutes: 1),
          ]) {
            final batches = await PdfPageTextBatches.open(
              document,
              budget: budget,
            );
            try {
              expect([
                for (var i = 0; i < expected.length; i++)
                  await batches.textOf(i),
              ], expected);
            } finally {
              await batches.close();
            }
          }
        } finally {
          await document.dispose();
        }
      },
    );
  }
}
