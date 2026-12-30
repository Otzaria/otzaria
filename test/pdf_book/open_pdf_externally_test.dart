import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/utils/open_pdf_externally.dart';

/// #8505: "פתיחה בקורא PDF של המחשב" בתפריט הימני — רק לספר PDF שהוא קובץ
/// בדיסק, ורק במחשב.
void main() {
  late Directory dir;
  late File pdf;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pdf_ext_');
    pdf = File('${dir.path}/ספר.pdf')..writeAsBytesSync([37, 80, 68, 70]);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<BuildContext> pumpContext(WidgetTester tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    return context;
  }

  testWidgets('a PDF file on the disk gets the entry, and it opens that file', (
    tester,
  ) async {
    final context = await pumpContext(tester);
    final opened = <Uri>[];
    final entry = openPdfExternallyMenuEntry(
      context,
      PdfBook(title: 'ספר', path: pdf.path),
      launch: (uri, {BuildContext? context}) async {
        opened.add(uri);
        return true;
      },
    );

    expect(entry, isNotNull);
    expect(entry!.label, 'פתיחה בקורא PDF של המחשב');
    entry.onTap!();
    await tester.pump();
    expect(opened, [Uri.file(pdf.path)]);
  });

  testWidgets('no entry for a text book, a missing file or an empty path', (
    tester,
  ) async {
    final context = await pumpContext(tester);
    expect(
      openPdfExternallyMenuEntry(context, TextBook(title: 'בראשית')),
      isNull,
    );
    expect(
      openPdfExternallyMenuEntry(
        context,
        PdfBook(title: 'חסר', path: '${dir.path}/missing.pdf'),
      ),
      isNull,
    );
    expect(
      openPdfExternallyMenuEntry(context, PdfBook(title: 'ריק', path: '')),
      isNull,
    );
  });

  testWidgets('the reader passes the file it really opened', (tester) async {
    final context = await pumpContext(tester);
    final opened = <Uri>[];
    final entry = openPdfExternallyMenuEntry(
      context,
      PdfBook(title: 'ספר', path: '${dir.path}/old-name.pdf'),
      resolvedPath: pdf.path,
      launch: (uri, {BuildContext? context}) async {
        opened.add(uri);
        return true;
      },
    );
    expect(entry, isNotNull);
    entry!.onTap!();
    await tester.pump();
    expect(opened, [Uri.file(pdf.path)]);
  });

  testWidgets('a failed launch shows an error', (tester) async {
    final context = await pumpContext(tester);
    var errors = 0;
    final entry = openPdfExternallyMenuEntry(
      context,
      PdfBook(title: 'ספר', path: pdf.path),
      launch: (uri, {BuildContext? context}) async => false,
      onError: () => errors++,
    );
    entry!.onTap!();
    await tester.pump();
    expect(errors, 1);
  });

  testWidgets('a launcher that throws (Linux without a PDF reader) shows an '
      'error too', (tester) async {
    final context = await pumpContext(tester);
    var errors = 0;
    final entry = openPdfExternallyMenuEntry(
      context,
      PdfBook(title: 'ספר', path: pdf.path),
      launch: (uri, {BuildContext? context}) async =>
          throw PlatformException(code: 'Launch Error'),
      onError: () => errors++,
    );
    entry!.onTap!();
    await tester.pump();
    expect(errors, 1);
    expect(tester.takeException(), isNull);
  });
}
