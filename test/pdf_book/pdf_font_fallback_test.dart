import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/utils/pdf_font_fallback.dart';
import 'package:pdfrx/pdfrx.dart';

/// PDF עם טקסט עברי גלוי בגופן TrueType שאינו מוטמע — כמו מסכתות הבבלי
/// (ABBYY) וקובצי PDF אישיים רבים.
List<int> _nonEmbeddedHebrewPdf(
  String fontName, {
  int blankLeadingPages = 0,
  bool fixedPitch = true,
}) {
  final letters = [for (var i = 0; i < 27; i++) 0x05D0 + i];
  final diffs = letters
      .map((u) => '/uni${u.toRadixString(16).toUpperCase().padLeft(4, '0')}')
      .join(' ');
  final word = 'שלום';
  final codes = word.runes.map((r) => letters.indexOf(r) + 1);
  final content = StringBuffer('BT /F1 36 Tf\n');
  var x = 400.0;
  for (final code in codes) {
    x -= 20;
    content.write(
      '1 0 0 1 $x 700 Tm (\\${code.toRadixString(8).padLeft(3, '0')}) Tj\n',
    );
  }
  content.write('ET');

  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R '
        '/Resources << /Font << /F1 5 0 R >> >> >>',
    '<< /Length ${content.length} >>\nstream\n$content\nendstream',
    '<< /Type /Font /Subtype /TrueType /BaseFont /$fontName /FirstChar 0 '
        '/LastChar 255 /Widths [${List.generate(256, (i) => fixedPitch ? '500' : '${500 + i % 2}').join(' ')}] '
        '/Encoding << /Type /Encoding /BaseEncoding /WinAnsiEncoding '
        '/Differences [1 $diffs] >> /FontDescriptor 6 0 R >>',
    '<< /Type /FontDescriptor /FontName /$fontName /Flags 32 '
        '/FontBBox [0 -250 1000 850] /ItalicAngle 0 /Ascent 750 '
        '/Descent -250 /CapHeight 700 /StemV 80 >>',
  ];

  if (blankLeadingPages > 0) {
    final blanks = <int>[];
    for (var i = 0; i < blankLeadingPages; i++) {
      blanks.add(objects.length + 1);
      objects.add(
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] '
        '/Resources << >> >>',
      );
    }
    objects[1] =
        '<< /Type /Pages /Kids ['
        '${blanks.map((n) => '$n 0 R').join(' ')} 3 0 R] '
        '/Count ${blankLeadingPages + 1} >>';
  }

  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xref = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    out.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  out.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$xref\n%%EOF\n',
  );
  return latin1.encode(out.toString());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('otzaria-pdf-font-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          pathProviderChannel,
          (call) async => switch (call.method) {
            'getTemporaryDirectory' => tempDir.path,
            _ => null,
          },
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('familyFromPdfFace מסיר קידומת subset וסיומת סגנון', () {
    expect(PdfFontFallback.familyFromPdfFace('David'), 'David');
    expect(PdfFontFallback.familyFromPdfFace('David-Bold'), 'David');
    expect(
      PdfFontFallback.familyFromPdfFace('ABCDEF+Narkisim,Bold'),
      'Narkisim',
    );
  });

  testWidgets(
    'גופן עברי שאינו מוטמע: בלי גופן חלופי האותיות נעלמות, ואיתו הן נחלצות',
    (tester) async {
      await tester.runAsync(() async {
        await pdfrxFlutterInitialize();
        final path = '${tempDir.path}/non_embedded.pdf';
        File(path).writeAsBytesSync(
          _nonEmbeddedHebrewPdf('OtzariaTestHebrewFace'),
        );

        final plain = await PdfDocument.openFile(path);
        final plainText = (await plain.pages[0].loadStructuredText()).fullText;
        await plain.dispose();
        expect(plainText, isNot(contains('שלום')));

        final fixed = await PdfFontFallback.openFile(path);
        final fixedText = (await fixed.pages[0].loadStructuredText()).fullText;
        await fixed.dispose();
        expect(fixedText, contains('שלום'));
      });
    },
  );

  test('גופן מאוחר מרענן רק את המסמך שלו בלי להמתין לפתיחה אחרת', () async {
    await pdfrxFlutterInitialize();
    final openCounts = [0, 0];
    final secondOpen = Completer<void>();
    final refs = List.generate(2, (index) {
      final path = '${tempDir.path}/late-$index.pdf';
      File(path).writeAsBytesSync(
        _nonEmbeddedHebrewPdf(
          'OtzariaDeferredFace$index',
          blankLeadingPages: 8,
          fixedPitch: false,
        ),
      );
      return PdfDocumentRefByLoader((_) async {
        if (index == 1) await secondOpen.future;
        openCounts[index]++;
        return PdfFontFallback.openFile(path, useProgressiveLoading: true);
      }, key: PdfDocumentRefKey(path));
    });
    final listenables = refs.map((ref) => ref.resolveListenable()).toList();
    final associations = <PdfFontManagerAssociation?>[null, null];
    final associated = <PdfDocument?>[null, null];
    final fontResolutions = <String>[];
    final releases = <void Function()>[];
    for (var i = 0; i < 2; i++) {
      final listenable = listenables[i];
      releases.add(
        listenable.addListener(() {
          final document = listenable.document;
          if (document == null || identical(document, associated[i])) return;
          associations[i]?.dispose();
          associated[i] = document;
          associations[i] = document.associateFontManager(
            PdfFontFallback.manager,
            onLoadComplete: (result) async {
              fontResolutions.addAll(
                result.loaded.map(
                  (font) => '${font.query} => ${font.resolvedFace}',
                ),
              );
              if (result.hasLoadedFonts && listenable.document != null) {
                await listenable.load(forceReload: true);
              }
            },
          );
        }),
      );
    }
    addTearDown(() async {
      for (final association in associations) {
        association?.dispose();
      }
      final documents = listenables.map((l) => l.document).nonNulls.toList();
      for (final release in releases) {
        release();
      }
      await Future.wait(documents.map((document) => document.dispose()));
    });

    Future<PdfDocument> replacement(int index, PdfDocument original) {
      final completed = Completer<PdfDocument>();
      late void Function() release;
      release = listenables[index].addListener(() {
        final document = listenables[index].document;
        if (document != null && !identical(document, original)) {
          release();
          completed.complete(document);
        }
      });
      addTearDown(release);
      return completed.future;
    }

    final secondPending = listenables[1].load();
    await listenables[0].load();
    expect(openCounts, [1, 0]);
    final first = listenables[0].document!;
    final reports = <PdfDocumentMissingFontsEvent>[];
    final subscription = first.events.listen((event) {
      if (event is PdfDocumentMissingFontsEvent) reports.add(event);
    });
    final firstRecovery = replacement(0, first);
    final initialImage = await first.pages.last.render();
    expect(initialImage, isNotNull);
    initialImage!.dispose();
    final recoveredFirst = await firstRecovery;
    expect(reports.single.missingFontsByPage.keys, contains(9));
    expect(openCounts, [2, 0]);
    await subscription.cancel();

    secondOpen.complete();
    await secondPending;
    final second = listenables[1].document!;
    final secondRecovery = replacement(1, second);
    await second.loadPageMetadata(pageNumbers: [second.pages.length]);
    await secondRecovery;
    expect(listenables[0].document, same(recoveredFirst));
    expect(openCounts, [2, 2]);
    for (final listenable in listenables) {
      final document = listenable.document!;
      await document.loadPageMetadata(pageNumbers: [document.pages.length]);
      final text = await document.pages.last.loadStructuredText();
      expect(text.fullText, contains('שלום'));
      final image = await document.pages.last.render();
      expect(image, isNotNull);
      var ink = 0;
      for (var i = 0; i < image!.pixels.length; i += 4) {
        if (image.pixels[i] < 200 && image.pixels[i + 3] > 0) ink++;
      }
      image.dispose();
      expect(ink, greaterThan(100), reason: fontResolutions.join('; '));
    }
  });

  Future<String> protectedPdf() async {
    await pdfrxFlutterInitialize();
    final encoded = await File(
      'test/fixtures/pdf/password_hebrew.pdf.base64',
    ).readAsString();
    final file = File('${tempDir.path}/protected.pdf');
    await file.writeAsBytes(
      base64Decode(encoded.replaceAll(RegExp(r'\s+'), '')),
    );
    return file.path;
  }

  test('רענון גופנים של PDF מוצפן משתמש בסיסמה שהצליחה', () async {
    final path = await protectedPdf();
    var prompts = 0;
    final document = await PdfFontFallback.openFile(
      path,
      passwordProvider: () async {
        prompts++;
        return 'otzaria-test';
      },
    );
    expect(document.isEncrypted, isTrue);
    expect(prompts, 1);
    expect(
      (await document.pages.first.loadStructuredText()).fullText,
      contains('שלום'),
    );
    await document.dispose();
  });

  test('סיסמה שגויה אינה נשמרת במקום הסיסמה התקינה', () async {
    final path = await protectedPdf();
    var prompts = 0;
    final document = await PdfFontFallback.openFile(
      path,
      passwordProvider: () async => prompts++ == 0 ? 'wrong' : 'otzaria-test',
    );
    expect(document.isEncrypted, isTrue);
    expect(prompts, 2);
    await document.dispose();
  });

  test('ביטול סיסמה של PDF מוצפן מפסיק את הפתיחה', () async {
    final path = await protectedPdf();
    var prompts = 0;
    await expectLater(
      PdfFontFallback.openFile(
        path,
        passwordProvider: () async {
          prompts++;
          return null;
        },
      ),
      throwsA(isA<PdfPasswordException>()),
    );
    expect(prompts, 1);
  });

  test('documentRef טוען PDF מוצפן מחדש בלי בקשת סיסמה נוספת', () async {
    final path = await protectedPdf();
    var prompts = 0;
    final listenable = PdfFontFallback.documentRef(
      path,
      passwordProvider: () async {
        prompts++;
        return 'otzaria-test';
      },
    ).resolveListenable();
    final release = listenable.addListener(() {});
    addTearDown(() async {
      final document = listenable.document;
      release();
      await document?.dispose();
    });
    await listenable.load();
    expect(listenable.error, isNull);
    final original = listenable.document;
    await listenable.load(forceReload: true);
    expect(listenable.error, isNull);
    expect(listenable.document, isNot(same(original)));
    expect(listenable.document!.isEncrypted, isTrue);
    expect(prompts, 1);
  });

  for (final replacement in <String?>['changed', null]) {
    test('סיסמה שנשמרה ונדחתה חוזרת לספק הסיסמאות ($replacement)', () async {
      await pdfrxFlutterInitialize();
      final originalBackend = PdfrxEntryFunctions.instance;
      final backend = _PasswordBackend();
      PdfrxEntryFunctions.instance = backend;
      addTearDown(() => PdfrxEntryFunctions.instance = originalBackend);
      final answers = [
        'original',
        replacement,
        if (replacement == null) 'changed',
      ].iterator;
      var prompts = 0;
      final listenable = PdfFontFallback.documentRef(
        '${tempDir.path}/retry.pdf',
        passwordProvider: () async {
          prompts++;
          expect(answers.moveNext(), isTrue);
          return answers.current;
        },
      ).resolveListenable();
      final release = listenable.addListener(() {});
      addTearDown(release);
      await listenable.load();
      expect(listenable.error, isNull);
      backend.expectedPassword = 'changed';
      await listenable.load(forceReload: true);
      expect(backend.attemptedPasswords, ['original', 'original', replacement]);
      expect(prompts, 2);
      if (replacement == null) {
        expect(listenable.error, isA<PdfPasswordException>());
        await listenable.load(forceReload: true);
        expect(backend.attemptedPasswords, [
          'original',
          'original',
          null,
          'original',
          'changed',
        ]);
        expect(prompts, 3);
      }
      expect(listenable.error, isNull);
      await listenable.document!.dispose();
    });
  }

  test('סיסמה שנשמרה שייכת רק ל-documentRef שלה', () async {
    await pdfrxFlutterInitialize();
    final originalBackend = PdfrxEntryFunctions.instance;
    final backend = _PasswordBackend();
    PdfrxEntryFunctions.instance = backend;
    addTearDown(() => PdfrxEntryFunctions.instance = originalBackend);
    final prompts = [0, 0];
    final listenables = List.generate(
      2,
      (i) => PdfFontFallback.documentRef(
        '${tempDir.path}/scoped-$i.pdf',
        passwordProvider: () async {
          prompts[i]++;
          return 'password-$i';
        },
      ).resolveListenable(),
    );
    final releases = [for (final l in listenables) l.addListener(() {})];
    addTearDown(() {
      for (final release in releases) {
        release();
      }
    });
    for (var i = 0; i < 2; i++) {
      backend.expectedPassword = 'password-$i';
      await listenables[i].load();
      expect(listenables[i].error, isNull);
    }
    for (var i = 0; i < 2; i++) {
      backend.expectedPassword = 'password-$i';
      await listenables[i].load(forceReload: true);
      expect(listenables[i].error, isNull);
      await listenables[i].document!.dispose();
    }
    expect(prompts, [1, 1]);
  });
}

class _PasswordBackend implements PdfrxEntryFunctions {
  String expectedPassword = 'original';
  final attemptedPasswords = <String?>[];

  @override
  Future<PdfDocument> openFile(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
    bool firstAttemptByEmptyPassword = true,
    bool useProgressiveLoading = false,
  }) async {
    while (true) {
      final password = await passwordProvider!();
      attemptedPasswords.add(password);
      if (password == null) throw const PdfPasswordException('Cancelled');
      if (password == expectedPassword) return _PasswordDocument(filePath);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PasswordDocument extends PdfDocument {
  _PasswordDocument(String path) : super(sourceName: path);

  @override
  Stream<PdfDocumentEvent> get events => const Stream.empty();

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
