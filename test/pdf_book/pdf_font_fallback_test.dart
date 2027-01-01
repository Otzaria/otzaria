import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/utils/pdf_book_layout.dart';
import 'package:otzaria/pdf_book/utils/pdf_font_fallback.dart';
import 'package:pdfrx/pdfrx.dart';

import '../helpers/pdf_non_embedded_hebrew_fixture.dart';
import '../test_helpers/pdf_document_dispose.dart';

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
          nonEmbeddedHebrewPdf('OtzariaTestHebrewFace'),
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

  // #7670: אירוע הגופנים של עמוד הפתיחה נדחק מה-replay בהכנת העמוד השני, וגרם
  // לסבב גילוי נוסף — סריקה מלאה של הספר ופתיחה שלישית.
  test('הכנת שני עמודי כפולה אינה מאבדת את גופן הראשון', () async {
    await pdfrxFlutterInitialize();
    final path = '${tempDir.path}/opening-and-neighbour.pdf';
    File(path).writeAsBytesSync(
      nonEmbeddedHebrewPdf(
        'OtzariaOpeningPageFace',
        trailingFontName: 'OtzariaNeighbourPageFace',
      ),
    );
    final originalBackend = PdfrxEntryFunctions.instance;
    final backend = _CountingOpenBackend(originalBackend);
    PdfrxEntryFunctions.instance = backend;
    addTearDown(() => PdfrxEntryFunctions.instance = originalBackend);

    final listenable = PdfFontFallback.documentRef(
      path,
      openingPages: const [1, 2],
    ).resolveListenable();
    final release = listenable.addListener(() {});
    await listenable.load();
    final document = listenable.document!;
    addTearDown(() async {
      release();
      await document.dispose();
    });

    expect(backend.opens, 2);
    for (final page in document.pages) {
      expect(
        (await page.loadStructuredText()).fullText,
        contains('שלום'),
        reason: 'page ${page.pageNumber}',
      );
    }
  });

  test('הכנת הגופנים מדווחת התקדמות לפני פרסום המסמך', () async {
    await pdfrxFlutterInitialize();
    final path = '${tempDir.path}/progress.pdf';
    File(path).writeAsBytesSync(
      nonEmbeddedHebrewPdf(
        'OtzariaProgressFace',
        blankTrailingPages: 40,
      ),
    );
    var progress = 0;
    final listenable = PdfFontFallback.documentRef(
      path,
      onPreparationProgress: () => progress++,
    ).resolveListenable();
    final release = listenable.addListener(() {});
    await listenable.load();
    final document = listenable.document!;
    addTearDown(() async {
      release();
      await document.dispose();
    });

    expect(progress, greaterThan(0));
    expect(listenable.revision, 1);
    expect(
      (await document.pages.first.loadStructuredText()).fullText,
      contains('שלום'),
    );
  });

  // הסריקה לפני הפרסום עיכבה את התצוגה ב-55ms לכל עמוד: שניות רבות במסכת.
  test('גופן חסר בעמוד הפתיחה אינו מודד את כל הספר לפני ההצגה', () async {
    await pdfrxFlutterInitialize();
    final originalBackend = PdfrxEntryFunctions.instance;
    final backend = _ScanBackend(openingFace: 'OtzariaOpeningScanFace');
    PdfrxEntryFunctions.instance = backend;
    addTearDown(() => PdfrxEntryFunctions.instance = originalBackend);

    final listenable = PdfFontFallback.documentRef(
      '${tempDir.path}/opening-scan.pdf',
    ).resolveListenable();
    addTearDown(listenable.addListener(() {}));
    await listenable.load();

    expect(backend.documents, hasLength(2));
    expect(listenable.document, same(backend.documents.last));
    expect(backend.documents.map((document) => document.scanCallbacks), [0, 0]);
  });

  // פענוח השכנים האט את הפתיחה, ובלי מידותיהם כל טעינת עמוד הזיזה את הפריסה.
  test('בפתיחה מפוענח עמוד הפתיחה בלבד, ומידות כל העמודים ידועות', () async {
    await pdfrxFlutterInitialize();
    final path = '${tempDir.path}/page-sizes.pdf';
    File(path).writeAsBytesSync(
      nonEmbeddedHebrewPdf(
        'OtzariaPageSizesFace',
        blankTrailingPages: 30,
        variedBlankPages: true,
        rotatedBlankPages: true,
      ),
    );
    final listenable = PdfFontFallback.documentRef(path).resolveListenable();
    final release = listenable.addListener(() {});
    await listenable.load();
    final document = listenable.document!;
    addTearDown(() async {
      release();
      await document.dispose();
    });

    expect(
      [
        for (final page in document.pages)
          if (page.isLoaded) page.pageNumber,
      ],
      [1],
    );
    final layoutSizes = document.pages.map(PdfFontFallback.layoutSizeOf);
    final opened = layoutSizes.toList();
    await document.loadPagesProgressively();
    expect(document.pages.every((page) => page.isLoaded), isTrue);
    expect(opened, [
      for (final page in document.pages) Size(page.width, page.height),
    ]);
    expect(opened.toSet().length, greaterThan(5));
  });

  testWidgets('גופנים של עמודים שאינם מוצגים נאספים לרענון אחד', (
    tester,
  ) async {
    final path = '${tempDir.path}/one-refresh.pdf';
    File(path).writeAsBytesSync(
      nonEmbeddedHebrewPdf(
        'OtzariaOneRefreshFace',
        blankLeadingPages: 8,
        blankTrailingPages: 30,
        trailingFontName: 'OtzariaOneRefreshFarFace',
        fixedPitch: false,
      ),
    );
    final ref = PdfFontFallback.documentRef(path);
    final listenable = ref.resolveListenable();
    final viewport = PdfFontReloadViewport();
    final release = listenable.addListener(() {});
    addTearDown(() {
      viewport.detach();
      release();
    });
    await tester.runAsync(listenable.load);
    final original = listenable.document!;
    expect(original.pages[8].isLoaded, isFalse);
    await tester.pumpWidget(
      MaterialApp(
        home: PdfViewer(
          ref,
          params: PdfViewerParams(
            layoutStrategy: const SequentialPagesLayout(),
            calculateInitialPageNumber: viewport.initialPage,
            onViewerReady: viewport.restore,
            behaviorControlParams: const PdfViewerBehaviorControlParams(
              trailingPageLoadingDelay: Duration(hours: 1),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.runAsync(() async {
      unawaited(original.loadPageMetadata(pageNumbers: [9]));
    });
    for (var i = 0; i < 100 && listenable.revision == 1; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    final replacement = listenable.document!;
    expect(replacement, isNot(same(original)));
    final last = replacement.pages.length;
    final texts = await tester.runAsync(() async {
      await replacement.loadPageMetadata(pageNumbers: [9, last]);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return [
        for (final number in [9, last])
          (await replacement.pages[number - 1].loadStructuredText()).fullText,
      ];
    });
    expect(texts, everyElement(contains('שלום')));
    expect(listenable.document, same(replacement));
    expect(listenable.revision, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(hours: 1));
  }, timeout: const Timeout(Duration(seconds: 16)));

  testWidgets('גופן שמתגלה בחילוץ מאוחר מרענן את המסמך הרלוונטי', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      await File('${tempDir.path}/late-font.pdf').writeAsBytes(
        nonEmbeddedHebrewPdf('OtzariaLateHebrewFace', blankLeadingPages: 8),
      );
    });
    final controller = PdfViewerController();
    await tester.pumpWidget(
      MaterialApp(
        home: PdfViewer(
          PdfFontFallback.documentRef('${tempDir.path}/late-font.pdf'),
          controller: controller,
          params: const PdfViewerParams(
            behaviorControlParams: PdfViewerBehaviorControlParams(
              trailingPageLoadingDelay: Duration(hours: 1),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 100 && !controller.isReady; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    expect(controller.isReady, isTrue);
    final original = controller.document;
    final listenable = controller.documentRef.resolveListenable();
    expect(original.pages[8].isLoaded, isFalse);
    await tester.runAsync(() => original.loadPageMetadata(pageNumbers: [9]));
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      if (controller.isReady && !identical(controller.document, original)) {
        break;
      }
    }
    expect(controller.isReady, isTrue);
    expect(controller.document, isNot(same(original)));
    expect(listenable.revision, 2);
    await tester.runAsync(
      () => controller.document.loadPageMetadata(pageNumbers: [9]),
    );
    final text = await tester.runAsync(
      () => controller.document.pages[8].loadStructuredText(),
    );
    expect(text!.fullText, contains('שלום'));
    final replacement = controller.document;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(hours: 1));
    await disposePdfDocument(tester, replacement);
    await disposePdfDocument(tester, original);
  }, timeout: const Timeout(Duration(seconds: 25)));

  test('גופן מאוחר מרענן רק את המסמך שלו בלי להמתין לפתיחה אחרת', () async {
    await pdfrxFlutterInitialize();
    final secondOpen = Completer<void>();
    final refs = List.generate(2, (index) {
      final path = '${tempDir.path}/late-$index.pdf';
      File(path).writeAsBytesSync(
        nonEmbeddedHebrewPdf(
          'OtzariaDeferredFace$index',
          blankLeadingPages: 8,
          fixedPitch: false,
        ),
      );
      return PdfFontFallback.documentRef(path);
    });
    final listenables = refs.map((ref) => ref.resolveListenable()).toList();
    final releases = [for (final l in listenables) l.addListener(() {})];
    final unrelated = PdfDocumentRefByLoader((_) async {
      await secondOpen.future;
      return PdfDocument.openFile(refs[1].key.sourceName);
    }, key: PdfDocumentRefKey('unrelated')).resolveListenable();
    final releaseUnrelated = unrelated.addListener(() {});
    addTearDown(() async {
      if (!secondOpen.isCompleted) secondOpen.complete();
      final documents = [
        ...listenables.map((l) => l.document),
        unrelated.document,
      ].nonNulls.toList();
      for (final release in [...releases, releaseUnrelated]) {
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

    final secondPending = unrelated.load();
    await listenables[0].load();
    expect(unrelated.document, isNull);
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
    expect(listenables[0].revision, 2);
    expect(unrelated.document, isNull);
    await subscription.cancel();

    secondOpen.complete();
    await secondPending;
    await listenables[1].load();
    final second = listenables[1].document!;
    final secondRecovery = replacement(1, second);
    await second.loadPageMetadata(pageNumbers: [second.pages.length]);
    await secondRecovery;
    expect(listenables[0].document, same(recoveredFirst));
    expect(listenables.map((l) => l.revision), [2, 2]);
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
      expect(ink, greaterThan(100), reason: listenable.ref.key.sourceName);
    }
  });

  test('גופן מאוחר בקובץ משותף מחליף את המסמך פעם אחת', () async {
    await pdfrxFlutterInitialize();
    final path = '${tempDir.path}/shared.pdf';
    await File(path).writeAsBytes(
      nonEmbeddedHebrewPdf(
        'OtzariaSharedLateFace',
        blankLeadingPages: 8,
        fixedPitch: false,
      ),
    );
    final first = PdfFontFallback.documentRef(path).resolveListenable();
    final second = PdfFontFallback.documentRef(path).resolveListenable();
    expect(second, same(first));
    final ready = Completer<PdfDocument>();
    PdfDocument? original;
    final releaseFirst = first.addListener(() {
      final document = first.document;
      if (!ready.isCompleted &&
          original != null &&
          document != null &&
          !identical(original, document)) {
        ready.complete(document);
      }
    });
    final releaseSecond = second.addListener(() {});
    addTearDown(() async {
      final document = first.document;
      releaseSecond();
      releaseFirst();
      await document?.dispose();
    });

    await first.load();
    original = first.document!;
    expect(first.revision, 1);
    await original.loadPageMetadata(pageNumbers: [9]);
    final document = await ready.future.timeout(const Duration(seconds: 3));
    expect(second.document, same(document));
    expect(first.revision, 2);
    await document.loadPageMetadata(pageNumbers: [9]);
    expect(
      (await document.pages.last.loadStructuredText()).fullText,
      contains('שלום'),
    );
  });

  testWidgets('שני צפיינים שומרים עמוד וזום ברענון מסמך משותף', (tester) async {
    final path = '${tempDir.path}/viewport.pdf';
    File(path).writeAsBytesSync(
      nonEmbeddedHebrewPdf(
        'OtzariaLateViewportFace',
        blankLeadingPages: 8,
        fixedPitch: false,
      ),
    );
    const pageNumbers = [3, 5];
    final refs = [
      for (final page in pageNumbers)
        PdfFontFallback.documentRef(path, openingPages: [page]),
    ];
    final listenable = refs.first.resolveListenable();
    final controllers = [for (var i = 0; i < 2; i++) PdfViewerController()];
    final viewports = [for (var i = 0; i < 2; i++) PdfFontReloadViewport()];
    final release = listenable.addListener(() {});
    addTearDown(() {
      for (final viewport in viewports) {
        viewport.detach();
      }
      release();
    });
    await tester.runAsync(() async {
      await listenable.load();
      await listenable.document!.loadPageMetadata(
        pageNumbers: [for (var i = 1; i <= 8; i++) i],
      );
    });
    final firstDocument = listenable.document!;

    await tester.pumpWidget(
      MaterialApp(
        home: Row(
          children: [
            for (var i = 0; i < 2; i++)
              Expanded(
                child: PdfViewer(
                  refs[i],
                  controller: controllers[i],
                  initialPageNumber: pageNumbers[i],
                  params: PdfViewerParams(
                    layoutStrategy: const SequentialPagesLayout(),
                    calculateInitialPageNumber: viewports[i].initialPage,
                    onViewerReady: viewports[i].restore,
                    behaviorControlParams: const PdfViewerBehaviorControlParams(
                      loadPageDimensionsOnDemand: true,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(controllers.map((c) => c.pageNumber), pageNumbers);
    final zooms = [1.6, 2.1];
    for (var i = 0; i < 2; i++) {
      final controller = controllers[i];
      final page = controller.layout.pageLayouts[pageNumbers[i] - 1];
      controller.value = controller.calcMatrixFor(
        page.center + const Offset(22, 48),
        zoom: zooms[i],
      );
    }
    await tester.pump();
    final centers = controllers.map((c) => c.centerPosition).toList();
    expect(controllers.map((c) => c.pageNumber), pageNumbers);
    final replacement = Completer<void>();
    final releaseReplacement = listenable.addListener(() {
      if (listenable.document != null &&
          !identical(listenable.document, firstDocument) &&
          !replacement.isCompleted) {
        replacement.complete();
      }
    });
    addTearDown(releaseReplacement);
    await tester.runAsync(() async {
      unawaited(firstDocument.loadPageMetadata(pageNumbers: [9]));
    });
    // Both the PDFium worker and the widget test scheduler must keep running.
    for (var i = 0; i < 100 && !replacement.isCompleted; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
    expect(replacement.isCompleted, isTrue);
    expect(listenable.revision, 2);
    for (var i = 0; i < 2; i++) {
      final controller = controllers[i];
      expect(controller.document, same(listenable.document));
      expect(controller.pageNumber, pageNumbers[i]);
      expect(controller.currentZoom, closeTo(zooms[i], 0.001));
      expect((controller.centerPosition - centers[i]).distance, lessThan(1));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(seconds: 16)));

  // #7931: הרענון הכין את עמוד הפתיחה, והעמוד המוצג פורסם בגודל משוער.
  testWidgets('רענון גופן מכין את העמוד המוצג ולא את עמוד הפתיחה', (
    tester,
  ) async {
    final path = '${tempDir.path}/shown-page.pdf';
    File(path).writeAsBytesSync(
      nonEmbeddedHebrewPdf(
        'OtzariaShownPageFace7931',
        blankLeadingPages: 8,
        blankTrailingPages: 30,
        fixedPitch: false,
      ),
    );
    const shownPage = 30;
    final ref = PdfFontFallback.documentRef(path);
    final listenable = ref.resolveListenable();
    final controller = PdfViewerController();
    final viewport = PdfFontReloadViewport();
    final release = listenable.addListener(() {});
    addTearDown(() {
      viewport.detach();
      release();
    });
    await tester.runAsync(() async {
      await listenable.load();
      await listenable.document!.loadPageMetadata(
        pageNumbers: [for (var i = shownPage - 2; i <= shownPage + 2; i++) i],
      );
    });
    final original = listenable.document!;
    expect(original.pages[8].isLoaded, isFalse);

    await tester.pumpWidget(
      MaterialApp(
        home: PdfViewer(
          ref,
          controller: controller,
          initialPageNumber: shownPage,
          params: PdfViewerParams(
            layoutStrategy: const SequentialPagesLayout(),
            calculateInitialPageNumber: viewport.initialPage,
            onViewerReady: viewport.restore,
            behaviorControlParams: const PdfViewerBehaviorControlParams(
              loadPageDimensionsOnDemand: true,
              trailingPageLoadingDelay: Duration(hours: 1),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(controller.pageNumber, shownPage);

    final shownPageLoaded = Completer<bool>();
    final releaseReplacement = listenable.addListener(() {
      final document = listenable.document;
      if (document != null &&
          !identical(document, original) &&
          !shownPageLoaded.isCompleted) {
        shownPageLoaded.complete(document.pages[shownPage - 1].isLoaded);
      }
    });
    addTearDown(releaseReplacement);
    await tester.runAsync(() async {
      unawaited(original.loadPageMetadata(pageNumbers: [9]));
    });
    for (var i = 0; i < 100 && !shownPageLoaded.isCompleted; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(shownPageLoaded.isCompleted, isTrue);
    expect(await shownPageLoaded.future, isTrue);
    await tester.pumpAndSettle();
    expect(listenable.revision, 2);
    expect(controller.pageNumber, shownPage);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(hours: 1));
  }, timeout: const Timeout(Duration(seconds: 16)));

  // הפריים הראשון אחרי ההחלפה מצויר במיקום הישן: פריסה אחרת מקפיצה את העמוד.
  for (final layoutStrategy in const <PdfPageLayoutStrategy>[
    ContinuousPagesLayout(),
    BookViewLayout(hasCover: true),
  ]) {
    testWidgets(
      'החלפת מסמך שטרם נמדד אינה מזיזה עמודים (${layoutStrategy.runtimeType})',
      (
        tester,
      ) async {
        final path = '${tempDir.path}/stable-layout.pdf';
        File(path).writeAsBytesSync(
          nonEmbeddedHebrewPdf(
            'OtzariaStable${layoutStrategy.runtimeType}',
            blankLeadingPages: 8,
            blankTrailingPages: 30,
            fixedPitch: false,
            variedBlankPages: true,
          ),
        );
        final ref = PdfFontFallback.documentRef(path);
        final listenable = ref.resolveListenable();
        final controller = PdfViewerController();
        final viewport = PdfFontReloadViewport();
        final release = listenable.addListener(() {});
        addTearDown(() {
          viewport.detach();
          release();
        });
        await tester.runAsync(() async {
          await listenable.load();
          await listenable.document!.loadPageMetadata(
            pageNumbers: [
              for (var i = 1; i <= 30; i++)
                if (i != 9) i,
            ],
          );
        });
        await tester.pumpWidget(
          MaterialApp(
            home: PdfViewer(
              ref,
              controller: controller,
              initialPageNumber: 25,
              params: PdfViewerParams(
                layoutStrategy: layoutStrategy,
                calculateInitialPageNumber: viewport.initialPage,
                onViewerReady: viewport.restore,
                behaviorControlParams: const PdfViewerBehaviorControlParams(
                  trailingPageLoadingDelay: Duration(hours: 1),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final original = controller.document;
        final layout = controller.layout.pageLayouts;
        final matrix = controller.value.clone();
        await tester.runAsync(() async {
          unawaited(original.loadPageMetadata(pageNumbers: [9]));
        });
        for (var i = 0; i < 100 && listenable.revision == 1; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump();
        expect(controller.document, isNot(same(original)));
        expect(controller.document.pages.any((page) => !page.isLoaded), isTrue);
        expect(controller.layout.pageLayouts, layout);
        final moved =
            controller.value.getTranslation() - matrix.getTranslation();
        expect(moved.length, lessThan(0.5));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(hours: 1));
      },
      timeout: const Timeout(Duration(seconds: 16)),
    );
  }

  // #7931: כל גופן שהתגלה בעמוד אחר גרם לפתיחה ולפרסום נוספים — רענון גלוי לכל אחד.
  test('רענון גופן אוסף את גופני העמודים הבאים בסבב אחד', () async {
    await pdfrxFlutterInitialize();
    final path = '${tempDir.path}/single-round.pdf';
    await File(path).writeAsBytes(
      nonEmbeddedHebrewPdf(
        'OtzariaSingleRoundFace7931',
        blankLeadingPages: 8,
        blankTrailingPages: 10,
        trailingFontName: 'OtzariaSingleRoundLaterFace7931',
        fixedPitch: false,
      ),
    );
    final listenable = PdfFontFallback.documentRef(path).resolveListenable();
    final replaced = Completer<PdfDocument>();
    PdfDocument? original;
    final release = listenable.addListener(() {
      final document = listenable.document;
      if (!replaced.isCompleted &&
          original != null &&
          document != null &&
          !identical(original, document)) {
        replaced.complete(document);
      }
    });
    addTearDown(() async {
      final document = listenable.document;
      release();
      await document?.dispose();
    });

    await listenable.load();
    original = listenable.document!;
    expect(listenable.revision, 1);
    await original.loadPageMetadata(pageNumbers: [9]);
    final replacement = await replaced.future.timeout(
      const Duration(seconds: 5),
    );
    expect(listenable.revision, 2);

    final reports = <PdfDocumentMissingFontsEvent>[];
    final subscription = replacement.events.listen((event) {
      if (event is PdfDocumentMissingFontsEvent) reports.add(event);
    });
    addTearDown(subscription.cancel);
    final last = replacement.pages.length;
    await replacement.loadPageMetadata(pageNumbers: [last]);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(reports, isEmpty);
    expect(listenable.document, same(replacement));
    expect(listenable.revision, 2);
    expect(
      (await replacement.pages.last.loadStructuredText()).fullText,
      contains('שלום'),
    );
  });

  for (final closeWhileScanning in [false, true]) {
    test('סריקת רענון: תקציב זמן/סגירה (close=$closeWhileScanning)', () async {
      await pdfrxFlutterInitialize();
      final originalBackend = PdfrxEntryFunctions.instance;
      final originalBudget = PdfFontFallback.reloadScanBudget;
      final backend = _ScanBackend();
      PdfrxEntryFunctions.instance = backend;
      PdfFontFallback.reloadScanBudget = closeWhileScanning
          ? const Duration(hours: 1)
          : const Duration(milliseconds: 60);
      addTearDown(() {
        PdfrxEntryFunctions.instance = originalBackend;
        PdfFontFallback.reloadScanBudget = originalBudget;
      });

      final listenable = PdfFontFallback.documentRef(
        '${tempDir.path}/scan-$closeWhileScanning.pdf',
      ).resolveListenable();
      final release = listenable.addListener(() {});
      var released = false;
      addTearDown(() {
        if (!released) release();
      });
      await listenable.load();
      final original = listenable.document! as _ScanDocument;
      expect(backend.documents, hasLength(1));
      original.reportMissingFont('OtzariaScanFace$closeWhileScanning');
      await backend.scanStarted.future.timeout(const Duration(seconds: 5));
      final replacement = backend.documents[1];

      if (closeWhileScanning) {
        release();
        released = true;
        await replacement.disposed.future.timeout(const Duration(seconds: 5));
        expect(replacement.scanStopped, isTrue);
        expect(listenable.document, isNull);
        expect(listenable.error, isNull);
      } else {
        final published = Completer<void>();
        final releaseWatch = listenable.addListener(() {
          if (identical(listenable.document, replacement) &&
              !published.isCompleted) {
            published.complete();
          }
        });
        addTearDown(releaseWatch);
        await published.future.timeout(const Duration(seconds: 3));
        expect(replacement.scanStopped, isTrue);
        expect(replacement.scanCallbacks, lessThan(_ScanDocument.maxCallbacks));
        expect(listenable.revision, 2);
        expect(replacement.disposed.isCompleted, isFalse);
        await replacement.dispose();
      }
      expect(backend.documents, hasLength(2));
    });
  }

  test('רענון אוסף גם גופן שמתגלה בזמן רישום הגופן הראשון', () async {
    await pdfrxFlutterInitialize();
    final originalBackend = PdfrxEntryFunctions.instance;
    final backend = _HeldRegistrationBackend();
    PdfrxEntryFunctions.instance = backend;
    final listenable = PdfFontFallback.documentRef(
      '${tempDir.path}/overlapping-fonts.pdf',
    ).resolveListenable();
    final release = listenable.addListener(() {});
    addTearDown(() async {
      release();
      if (!backend.finishRegistration.isCompleted) {
        backend.finishRegistration.complete();
      }
      if (!backend.finishReopen.isCompleted) {
        backend.finishReopen.complete(true);
      }
      if (backend.reopening.isCompleted) {
        await backend.replacement.disposed.future.timeout(
          const Duration(seconds: 3),
        );
      }
      PdfrxEntryFunctions.instance = originalBackend;
    });

    await listenable.load();
    final document = listenable.document! as _FontEventDocument;
    const first = 'OtzariaFirstOverlappingRegistration';
    const second = 'OtzariaSecondOverlappingRegistration';
    document.reportMissingFont(first);
    await backend.registrationStarted.future;
    document.reportMissingFont(second);
    backend.finishRegistration.complete();
    await backend.reopening.future;
    expect(backend.registeredFaces, [first, second]);
  }, timeout: const Timeout(Duration(seconds: 8)));

  for (final closeWhileLoading in [false, true]) {
    test('late PDF font replacement after close=$closeWhileLoading', () async {
      await pdfrxFlutterInitialize();
      final originalBackend = PdfrxEntryFunctions.instance;
      final backend = _HeldFontBackend();
      PdfrxEntryFunctions.instance = backend;
      addTearDown(() => PdfrxEntryFunctions.instance = originalBackend);

      final path = '${tempDir.path}/old.pdf';
      final original = PdfFontFallback.documentRef(path).resolveListenable();
      final release = original.addListener(() {});
      addTearDown(release);
      await original.load();
      final oldDocument = original.document! as _FontEventDocument;
      oldDocument.reportMissingFont('OtzariaHeldFont$closeWhileLoading');
      await backend.reopening.future.timeout(const Duration(seconds: 5));

      if (closeWhileLoading) {
        release();
        final next = PdfFontFallback.documentRef(path).resolveListenable();
        final releaseNext = next.addListener(() {});
        addTearDown(releaseNext);
        expect(next, isNot(same(original)));
        await next.load();
        backend.finishReopen.complete(true);
        await backend.replacement.disposed.future.timeout(
          const Duration(seconds: 5),
        );
        expect(original.document, isNull);
        expect(next.document, same(backend.next));
        expect(next.revision, 1);
      } else {
        backend.finishReopen.complete(false);
        await Future<void>.delayed(Duration.zero);
        expect(oldDocument.disposed.isCompleted, isFalse);
        expect(original.document, same(oldDocument));
        expect(original.error, isNull);
        expect(original.revision, 1);
      }
    });
  }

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

  test('גופנים שמתגלים בפתיחות חוזרות נרשמים לפני פרסום המסמך', () async {
    await pdfrxFlutterInitialize();
    final originalBackend = PdfrxEntryFunctions.instance;
    final backend = _IteratingFontBackend();
    PdfrxEntryFunctions.instance = backend;
    final listenable = PdfFontFallback.documentRef(
      '${tempDir.path}/font-passes.pdf',
    ).resolveListenable();
    final release = listenable.addListener(() {});
    addTearDown(() async {
      release();
      for (final document in backend.documents) {
        await document.dispose();
      }
      PdfrxEntryFunctions.instance = originalBackend;
    });
    await listenable.load();
    expect(listenable.error, isNull);
    expect(listenable.document!.sourceName, 'font-pass-3');
    expect(listenable.revision, 1);
    expect(backend.documents, hasLength(4));
    expect(
      backend.documents
          .take(3)
          .every((document) => document.disposed.isCompleted),
      isTrue,
    );
    expect(backend.documents.last.disposed.isCompleted, isFalse);
  });

  test('הפתיחה הנקייה אחרי רישום גופנים נשארת הדרגתית', () async {
    await pdfrxFlutterInitialize();
    final path = '${tempDir.path}/progressive-after-fonts.pdf';
    await File(path).writeAsBytes(
      nonEmbeddedHebrewPdf(
        'OtzariaProgressiveInitialFace6568',
        blankLeadingPages: 8,
        blankTrailingPages: 30,
        trailingFontName: 'OtzariaProgressiveHiddenFace6568',
        fixedPitch: false,
      ),
    );
    final listenable = PdfFontFallback.documentRef(
      path,
      openingPages: const [9],
    ).resolveListenable();
    addTearDown(listenable.addListener(() {}));

    await listenable.load();
    expect(listenable.error, isNull);
    final document = listenable.document!;
    expect(document.pages[8].isLoaded, isTrue);
    expect(document.pages.last.isLoaded, isFalse);
    expect(
      (await document.pages[8].loadStructuredText()).fullText,
      contains('שלום'),
    );
    expect(listenable.revision, 1);

    final replaced = Completer<PdfDocument>();
    addTearDown(
      listenable.addListener(() {
        final current = listenable.document;
        if (current != null &&
            !identical(current, document) &&
            !replaced.isCompleted) {
          replaced.complete(current);
        }
      }),
    );
    await document.loadPageMetadata(pageNumbers: [document.pages.length]);
    final replacement = await replaced.future.timeout(
      const Duration(seconds: 5),
    );
    await replacement.loadPageMetadata(pageNumbers: [replacement.pages.length]);
    final text = await replacement.pages.last.loadStructuredText();
    expect(text.fullText, contains('שלום'));
    expect(listenable.revision, 2);
  });

  test('גופן שנרשם במסמך אחר מרענן גם מסמך שדיווח עליו באיחור', () async {
    await pdfrxFlutterInitialize();
    final originalBackend = PdfrxEntryFunctions.instance;
    final backend = _IteratingFontBackend(
      faces: const [
        'OtzariaSharedInitialFace6568',
        null,
        'OtzariaSharedInitialFace6568',
        null,
      ],
    );
    PdfrxEntryFunctions.instance = backend;
    final listenables = [
      for (final name in ['priming', 'stale'])
        PdfFontFallback.documentRef('${tempDir.path}/$name.pdf')
            .resolveListenable(),
    ];
    final releases = [
      for (final listenable in listenables) listenable.addListener(() {}),
    ];
    addTearDown(() async {
      for (final release in releases) {
        release();
      }
      for (final document in backend.documents) {
        await document.dispose();
      }
      PdfrxEntryFunctions.instance = originalBackend;
    });
    await listenables[0].load();
    await listenables[1].load();
    expect(listenables[0].error, isNull);
    expect(listenables[1].error, isNull);
    expect(listenables[0].document!.sourceName, 'font-pass-1');
    expect(listenables[1].document!.sourceName, 'font-pass-3');
    expect(listenables.map((listenable) => listenable.revision), [1, 1]);
    expect(backend.documents[2].disposed.isCompleted, isTrue);
  });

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
  List<PdfPage> get pages => const [];

  @override
  Stream<PdfDocumentEvent> get events => const Stream.empty();

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// מעביר הכול ל-pdfium האמיתי וסופר פתיחות קובץ.
class _CountingOpenBackend implements PdfrxEntryFunctions {
  _CountingOpenBackend(this._inner);

  final PdfrxEntryFunctions _inner;
  int opens = 0;

  @override
  Future<PdfDocument> openFile(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
    bool firstAttemptByEmptyPassword = true,
    bool useProgressiveLoading = false,
  }) {
    opens++;
    return _inner.openFile(
      filePath,
      passwordProvider: passwordProvider,
      firstAttemptByEmptyPassword: firstAttemptByEmptyPassword,
      useProgressiveLoading: useProgressiveLoading,
    );
  }

  @override
  Future<void> init() => _inner.init();

  @override
  Future<R> compute<M, R>(
    FutureOr<R> Function(M message) callback,
    M message,
  ) => _inner.compute(callback, message);

  @override
  Future<void> configureFontEnvironment({
    String? fontCachePath,
    List<String> fontPaths = const [],
  }) => _inner.configureFontEnvironment(
    fontCachePath: fontCachePath,
    fontPaths: fontPaths,
  );

  @override
  Future<void> reloadFonts() => _inner.reloadFonts();

  @override
  Future<void> addFontData({
    required String face,
    required Uint8List data,
    String? resolvedFace,
  }) => _inner.addFontData(face: face, data: data, resolvedFace: resolvedFace);

  @override
  Future<void> addFontFile({
    required String face,
    required String filePath,
    String? resolvedFace,
  }) => _inner.addFontFile(
    face: face,
    filePath: filePath,
    resolvedFace: resolvedFace,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HeldFontBackend implements PdfrxEntryFunctions {
  final reopening = Completer<void>();
  final finishReopen = Completer<bool>();
  final replacement = _FontEventDocument('replacement');
  final next = _FontEventDocument('next');
  int _opens = 0;

  @override
  Future<PdfDocument> openFile(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
    bool firstAttemptByEmptyPassword = true,
    bool useProgressiveLoading = false,
  }) async {
    switch (++_opens) {
      case 1:
        return _FontEventDocument(filePath);
      case 2:
        reopening.complete();
        if (await finishReopen.future) return replacement;
        throw FileSystemException('Unable to reopen PDF', filePath);
      default:
        return next;
    }
  }

  @override
  Future<void> configureFontEnvironment({
    String? fontCachePath,
    List<String> fontPaths = const [],
  }) async {}

  @override
  Future<void> init() async {}

  @override
  Future<void> reloadFonts() async {}

  @override
  Future<void> addFontData({
    required String face,
    required Uint8List data,
    String? resolvedFace,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HeldRegistrationBackend extends _HeldFontBackend {
  final registrationStarted = Completer<void>();
  final finishRegistration = Completer<void>();
  final registeredFaces = <String>[];

  @override
  Future<void> addFontData({
    required String face,
    required Uint8List data,
    String? resolvedFace,
  }) async {
    if (!registrationStarted.isCompleted) {
      registrationStarted.complete();
      await finishRegistration.future;
    }
    registeredFaces.add(face);
  }
}

class _FontEventDocument extends PdfDocument {
  _FontEventDocument(String source) : super(sourceName: source);

  @override
  List<PdfPage> get pages => const [];

  final _events = StreamController<PdfDocumentEvent>.broadcast();
  final disposed = Completer<void>();

  @override
  Stream<PdfDocumentEvent> get events => _events.stream;

  void reportMissingFont(String face) {
    _events.add(
      PdfDocumentMissingFontsEvent(this, [
        PdfFontQuery(
          face: face,
          weight: 400,
          isItalic: false,
          charset: PdfFontCharset.hebrew,
          pitchFamily: 0,
        ),
      ]),
    );
  }

  @override
  Future<void> dispose() async {
    if (disposed.isCompleted) return;
    disposed.complete();
    await _events.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// מסמכים שעמודיהם לא נמדדו, וסריקה מלאה שנמשכת עד שמבקשים לעצור אותה.
class _ScanBackend extends _HeldFontBackend {
  _ScanBackend({this.openingFace});

  /// גופן שהפתיחה הראשונה מדווחת כחסר בעמוד הפתיחה.
  final String? openingFace;
  final documents = <_ScanDocument>[];
  final scanStarted = Completer<void>();

  @override
  Future<PdfDocument> openFile(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
    bool firstAttemptByEmptyPassword = true,
    bool useProgressiveLoading = false,
  }) async {
    final document = _ScanDocument(
      'scan-${documents.length}',
      scanStarted,
      openingFace: documents.isEmpty ? openingFace : null,
    );
    documents.add(document);
    return document;
  }
}

class _ScanDocument extends _FontEventDocument
    implements PdfPageMetadataLoader {
  _ScanDocument(super.source, this._scanStarted, {this.openingFace});

  static const maxCallbacks = 500;
  final String? openingFace;
  final Completer<void> _scanStarted;
  int scanCallbacks = 0;
  bool scanStopped = false;

  @override
  late final List<PdfPage> pages = List.filled(40, _UnloadedPage());

  @override
  Future<void> loadPageMetadata({required List<int> pageNumbers}) async {
    if (openingFace case final face?) reportMissingFont(face);
  }

  @override
  Future<void> loadPagesProgressively<T>({
    PdfPageLoadingCallback<T>? onPageLoadProgress,
    T? data,
    Duration loadUnitDuration = const Duration(milliseconds: 250),
    int? startPageNumber,
  }) async {
    if (!_scanStarted.isCompleted) _scanStarted.complete();
    while (scanCallbacks < maxCallbacks) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      scanCallbacks++;
      if (!await onPageLoadProgress!(0, pages.length, data)) {
        scanStopped = true;
        return;
      }
    }
  }
}

class _UnloadedPage implements PdfPage {
  @override
  bool get isLoaded => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _IteratingFontBackend extends _HeldFontBackend {
  _IteratingFontBackend({
    this.faces = const [
      'OtzariaPass0Face6568',
      'OtzariaPass1Face6568',
      'OtzariaPass2Face6568',
      null,
    ],
  });

  final List<String?> faces;
  final documents = <_InitialFontDocument>[];

  @override
  Future<PdfDocument> openFile(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
    bool firstAttemptByEmptyPassword = true,
    bool useProgressiveLoading = false,
  }) async {
    final pass = documents.length;
    final document = _InitialFontDocument(
      'font-pass-$pass',
      pass < faces.length ? faces[pass] : null,
    );
    documents.add(document);
    return document;
  }
}

class _InitialFontDocument extends _FontEventDocument {
  _InitialFontDocument(super.source, this.face);

  final String? face;

  @override
  Stream<PdfDocumentEvent> get events async* {
    if (face != null) {
      yield PdfDocumentMissingFontsEvent(this, [
        PdfFontQuery(
          face: face!,
          weight: 400,
          isItalic: false,
          charset: PdfFontCharset.hebrew,
          pitchFamily: 0,
        ),
      ]);
    }
    yield* super.events;
  }
}
