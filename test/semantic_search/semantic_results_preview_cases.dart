part of 'semantic_results_screen_test.dart';

void _previewPaneTests() {
  for (final width in const [220.0, 360.0]) {
    testWidgets(
      'אזור ברוחב $width במסך רחב: לחיצה מציגה תצוגה מקדימה צפה, ו-Escape חוזר לתוצאות (issue #6080)',
      (tester) async {
        await useWideScreen(tester);
        final harness = await _pumpScreen(
          tester,
          preview: true,
          paneWidth: width,
          screenSize: const Size(1400, 900),
        );

        await tester.tap(find.text('ספר 1, א'));
        await settle(tester);

        expect(harness.tab.previewTarget.value, isNotNull);
        expect(harness.tabs.opened, isEmpty);
        expect(find.byType(BookPreviewPanel), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);

        expect(harness.tab.previewTarget.value, isNull);
        expect(harness.tabs.opened, isEmpty);
        expect(
          find.descendant(
            of: find.byType(SemanticSearchResultsScreen),
            matching: find.byWidget(
              FocusManager.instance.primaryFocus!.context!.widget,
            ),
          ),
          findsWidgets,
          reason: 'הפוקוס נשאר בתוצאות',
        );
        SemanticDwellBinding.resetForTesting();
      },
    );
  }

  testWidgets(
    'אזור ברוחב 799 במסך רחב: לחיצה מציגה תצוגה מקדימה ולא פותחת ספר (issue #6080)',
    (tester) async {
      await useWideScreen(tester);
      final harness = await _pumpScreen(
        tester,
        preview: true,
        paneWidth: 799,
        screenSize: const Size(1400, 900),
      );

      await tester.tap(find.text('ספר 1, א'));
      await settle(tester);

      expect(harness.tab.previewTarget.value, isNotNull);
      expect(harness.tabs.opened, isEmpty);
      expect(find.byType(BookPreviewPanel), findsOneWidget);
      SemanticDwellBinding.resetForTesting();
    },
  );

  // בטלפון (מסך צר מ-600, כמו בספרייה) לחיצה אחת ממשיכה לפתוח את הספר.
  for (final width in const [360.0, 599.0]) {
    testWidgets('במסך טלפון ברוחב $width לחיצה פותחת את הספר (issue #6080)', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final harness = await _pumpScreen(
        tester,
        preview: true,
        screenSize: Size(width, 900),
      );

      await tester.tap(find.text('ספר 1, א'));
      await settle(tester);

      expect(harness.tabs.opened, hasLength(1));
      expect(harness.tab.previewTarget.value, isNull);
      expect(find.byType(BookPreviewPanel), findsNothing);
      expect(tester.takeException(), isNull);
      SemanticDwellBinding.resetForTesting();
    });
  }

  // Y-PLONI ב-#6727: Escape אינו סוגר אחרי שינוי רוחב מפריסה מוצמדת לשכבה.
  testWidgets(
    'תצוגה מוצמדת שהפכה לשכבה בצמצום: Escape סוגר וחוזר לתוצאות (issue #6080)',
    (tester) async {
      await useWideScreen(tester);
      final paneWidths = ValueNotifier<double?>(1200);
      addTearDown(paneWidths.dispose);
      final harness = await _pumpScreen(
        tester,
        preview: true,
        paneWidths: paneWidths,
        screenSize: const Size(1400, 900),
      );
      await tester.tap(find.text('ספר 1, א'));
      await settle(tester);
      expect(harness.tab.previewTarget.value, isNotNull);
      // מוצמדת: התצוגה לצד התוצאות ואינה מכסה אותן.
      expect(
        tester
            .getRect(find.byType(BookPreviewPanel))
            .overlaps(tester.getRect(find.text('ספר 1, א'))),
        isFalse,
      );

      paneWidths.value = 360;
      await settle(tester);
      expect(harness.tab.previewTarget.value, isNotNull);
      expect(find.byType(BookPreviewPanel), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);

      expect(harness.tab.previewTarget.value, isNull);
      expect(harness.tabs.opened, isEmpty);
      final focused = FocusManager.instance.primaryFocus?.context?.widget;
      expect(focused, isNotNull);
      expect(
        find.descendant(
          of: find.byType(SemanticSearchResultsScreen),
          matching: find.byWidget(focused!),
        ),
        findsWidgets,
        reason: 'הפוקוס חוזר לתוצאות',
      );
      expect(
        find.descendant(
          of: find.byType(BookPreviewPanel),
          matching: find.byWidget(focused),
        ),
        findsNothing,
      );
      SemanticDwellBinding.resetForTesting();
    },
  );

  // Y-PLONI ב-#6727: בקשת איתור מושהית פותחת תצוגה אחרי שהרוחב ירד מתחת לסף
  // וחזר אליו.
  testWidgets(
    'בקשת תצוגה מושהית מתבטלת כשהמסך יורד מתחת ל-600 וחוזר (issue #6080)',
    (tester) async {
      await useWideScreen(tester);
      final screenSizes = ValueNotifier(const Size(1400, 900));
      addTearDown(screenSizes.dispose);
      final library = Library(categories: const [])
        ..books.add(TextBook(id: 1, title: 'ספר 1'));
      final harness = await _pumpScreen(
        tester,
        preview: true,
        library: library,
        paneWidth: 799,
        screenSizes: screenSizes,
      );
      final pending = Completer<Library>();
      addTearDown(() {
        if (!pending.isCompleted) pending.complete(library);
      });
      DataRepository.instance.library = pending.future;

      await tester.tap(find.text('ספר 1, א'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(harness.tab.previewTarget.value, isNull);

      screenSizes.value = const Size(500, 900);
      await settle(tester);
      screenSizes.value = const Size(1400, 900);
      await settle(tester);

      pending.complete(library);
      await settle(tester);

      expect(
        harness.tab.previewTarget.value,
        isNull,
        reason: 'בקשה שהתחילה לפני מעבר הסף אינה פותחת תצוגה אחריו',
      );
      expect(find.byType(BookPreviewPanel), findsNothing);
      expect(harness.tabs.opened, isEmpty);
      SemanticDwellBinding.resetForTesting();
    },
  );

  testWidgets('תצוגה מקדימה מושהית מתבטלת כשהחיפוש מתחלף', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final oldItems = [resultItem(1), resultItem(2)];
    final source = FakeResultsSource(items: oldItems);
    final harness = await _pumpScreen(
      tester,
      preview: true,
      injectedSource: source,
    );
    final pending = Completer<Library>();
    DataRepository.instance.library = pending.future;
    await tester.tap(find.text('ספר 1, א'));
    await tester.pump(const Duration(milliseconds: 350));
    oldItems[0] = resultItem(3);
    harness.tab.submit(const SemanticQueryOptions(query: 'שאילתה חדשה'));
    await settle(tester);
    expect(harness.tab.resultsBloc.state.options!.query, 'שאילתה חדשה');
    expect(harness.tab.previewTarget.value, isNull);
    final library = Library(categories: const []);
    library.books.addAll([
      TextBook(id: 1, title: 'ספר 1'),
      TextBook(id: 3, title: 'ספר 3'),
    ]);
    pending.complete(library);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    expect(
      harness.tab.previewTarget.value,
      isNull,
      reason: 'A preview requested before the new search must be invalidated',
    );
    SemanticDwellBinding.resetForTesting();
  });

  for (final isPdf in [false, true]) {
    testWidgets('X סוגר תוצאה חכמה בלי לכבות תצוגה מקדימה (PDF: $isPdf)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final library = Library(categories: const [])
        ..books.add(
          isPdf
              ? PdfBook(title: 'ספר 1', path: '/preview-test.pdf')
              : TextBook(id: 1, title: 'ספר 1'),
        );
      final harness = await _pumpScreen(
        tester,
        preview: true,
        library: library,
        injectedSource: FakeResultsSource(
          items: [_engineItem(1, TextStatus.ok, isPdf: isPdf)],
        ),
      );
      final settings =
          tester
                  .element(find.byType(SemanticSearchResultsScreen))
                  .read<SettingsBloc>()
              as _MockSettingsBloc;
      void openPreview() => tester
          .widget<SemanticResultCard>(
            find.byKey(const ValueKey('semantic-result-0')),
          )
          .onTap();

      openPreview();
      await settle(tester);
      expect(harness.tab.previewTarget.value?.isPdf, isPdf);
      await tester.tap(find.byTooltip('סגור תצוגה מקדימה'));
      await settle(tester);

      expect(harness.tab.previewTarget.value, isNull);
      expect(settings.state.searchShowPreview, isTrue);
      expect(settings.events, isEmpty);
      expect(harness.tabs.opened, isEmpty);

      openPreview();
      await settle(tester);
      expect(harness.tab.previewTarget.value?.isPdf, isPdf);
      expect(find.byTooltip('סגור תצוגה מקדימה'), findsOneWidget);
    });
  }

  testWidgets('X מבטל תצוגה מקדימה חכמה שעדיין ממתינה לפתרון הספר', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final library = Library(categories: const [])
      ..books.addAll([
        TextBook(id: 1, title: 'ספר 1'),
        TextBook(id: 2, title: 'ספר 2'),
      ]);
    final harness = await _pumpScreen(
      tester,
      preview: true,
      library: library,
      injectedSource: FakeResultsSource(items: [resultItem(1), resultItem(2)]),
    );
    tester
        .widget<SemanticResultCard>(
          find.byKey(const ValueKey('semantic-result-0')),
        )
        .onTap();
    await settle(tester);
    final initialTarget = harness.tab.previewTarget.value;
    expect(initialTarget, isNotNull);
    final pending = Completer<Library>();
    addTearDown(() {
      if (!pending.isCompleted) pending.complete(library);
    });
    DataRepository.instance.library = pending.future;
    tester
        .widget<SemanticResultCard>(
          find.byKey(const ValueKey('semantic-result-1')),
        )
        .onTap();
    await tester.pump();
    expect(harness.tab.previewTarget.value, same(initialTarget));

    await tester.tap(find.byTooltip('סגור תצוגה מקדימה'));
    await tester.pump();
    pending.complete(library);
    await settle(tester);

    expect(harness.tab.previewTarget.value, isNull);
    expect(harness.recorder.opens, hasLength(1));
    expect(harness.tabs.opened, isEmpty);
  });

  testWidgets('לחיצה על תוצאה באמצע הרשימה משאירה אותה במקומה (issue #6716)', (
    tester,
  ) async {
    const height = 900.0;
    tester.view.physicalSize = const Size(1280, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // קטע ארוך — ברוחב המצומצם שליד התצוגה המקדימה הכרטיס מתארך.
    final longHtml = List.filled(
      6,
      'ידע תדע כי גר יהיה זרעך בארץ לא להם ועבדום וענו אותם ארבע מאות שנה',
    ).join(' ');
    final library = Library(categories: const []);
    for (var i = 1; i <= 20; i++) {
      library.books.add(TextBook(id: i, title: 'ספר $i'));
    }
    final harness = await _pumpScreen(
      tester,
      preview: true,
      library: library,
      injectedSource: FakeResultsSource(
        items: [for (var i = 1; i <= 20; i++) resultItem(i, html: longHtml)],
      ),
    );
    harness.tab.isLeftPaneOpen.value = false;
    await tester.pumpAndSettle();

    final title = find.text('ספר 7, א');
    final card = find.byKey(const ValueKey('semantic-result-6'));
    final list = tester.widget<SuperListView>(
      find.ancestor(
        of: find.byKey(const ValueKey('semantic-result-0')),
        matching: find.byType(SuperListView),
      ),
    );
    unawaited(list.listController!.jumpToIndex(6, offset: 220));
    await tester.pumpAndSettle();
    final before = tester.getRect(card);
    void expectInPlace() {
      expect(tester.getTopLeft(card).dy, closeTo(before.top, 2));
      expect(tester.getRect(title).bottom, lessThanOrEqualTo(height));
      expect(title.hitTestable(), findsOneWidget);
    }

    await tester.tap(title.hitTestable());
    await settle(tester);
    await tester.pumpAndSettle();
    expect(harness.tab.previewTarget.value?.filePath, 'id:7');
    expect(tester.getSize(card).width, lessThan(before.width));
    expect(tester.getSize(card).height, greaterThan(before.height));
    expectInPlace();

    final eye = find.byTooltip('הסתר תצוגה מקדימה');
    final settings =
        tester.element(eye).read<SettingsBloc>() as _MockSettingsBloc;
    await tester.tap(eye);
    await settle(tester);
    await tester.pumpAndSettle();
    expect(harness.tab.previewTarget.value, isNull);
    expect(settings.events, contains(const UpdateSearchShowPreview(false)));
    expect(tester.getSize(card).width, closeTo(before.width, 1));
    expectInPlace();
  });

  testWidgets('מעבר לספר אחר בזמן הכנת המשוב מסיים את העיון בספר שנפתח', (
    tester,
  ) async {
    final source = _PendingSnapshotSource();
    final harness = await _pumpScreen(tester, injectedSource: source);
    final context = tester.element(find.byType(SemanticSearchResultsScreen));
    final tracker = SemanticDwellBinding.of(
      harness.tabs,
      context.read<NavigationBloc>(),
    ).tracker;
    final otherTab = Object();
    void observe(Object active, List<Object> open) {
      tracker.observe(
        SemanticDwellObservation(
          activePane: active,
          openPanes: open,
          showsTabs: true,
        ),
      );
    }

    observe(harness.tab, [harness.tab, otherTab]);
    await tester.tap(find.text('ספר 1, א'));
    await settle(tester);
    final opened = harness.tabs.opened.single.tab;
    observe(opened, [harness.tab, opened, otherTab]);
    observe(otherTab, [harness.tab, opened, otherTab]);
    expect(harness.recorder.opens, isEmpty);

    source.snapshot.complete(const SemanticEngineSnapshot(state: 'ready'));
    await settle(tester);

    expect(harness.recorder.opens, hasLength(1));
    expect(harness.recorder.dwells.map((dwell) => dwell.end), [
      SearchFeedbackDwellEnd.tabSwitched,
    ]);
  });

  testWidgets('פתיחה מושהית אינה מיוחסת לתוצאה מהחיפוש החדש', (tester) async {
    final items = [resultItem(1), resultItem(2)];
    final source = FakeResultsSource(items: items);
    final harness = await _pumpScreen(tester, injectedSource: source);
    final pending = Completer<Library>();
    DataRepository.instance.library = pending.future;
    await tester.tap(find.text('ספר 1, א'));
    await tester.pump();
    items[0] = resultItem(3);
    harness.tab.submit(const SemanticQueryOptions(query: 'שאילתה חדשה'));
    await settle(tester);
    expect(harness.tab.resultsBloc.state.items.first.id, BigInt.from(3));
    final library = Library(categories: const []);
    for (var i = 1; i <= 3; i++) {
      library.books.add(TextBook(id: i, title: 'ספר $i'));
    }
    pending.complete(library);
    await settle(tester);
    expect((harness.tabs.opened.single.tab as TextBookTab).book.title, 'ספר 1');
    expect(harness.recorder.opens.single.result.title, 'ספר 1');
    SemanticDwellBinding.resetForTesting();
  });

  testWidgets('כשל עמוד נוסף מוצג ומאפשר ניסיון חוזר בלי בקשות אוטומטיות', (
    tester,
  ) async {
    final harness = await _pumpScreen(tester);
    harness.source.error = StateError('injected page failure');
    for (var i = 0; i < 4; i++) {
      await tester.drag(find.byType(SuperListView), const Offset(0, -3000));
      await settle(tester);
    }
    expect(harness.tab.resultsBloc.state.message, isNotNull);
    expect(
      find.text(
        harness.tab.resultsBloc.state.message!.replaceAll(
          '{name}',
          kSemanticSearchModeName,
        ),
      ),
      findsWidgets,
      reason: 'A loaded list must show its subsequent page failure',
    );
    expect(harness.source.fetches, hasLength(2));
    harness.source.error = null;
    await tester.tap(find.byKey(const ValueKey('semantic-results-more')));
    await settle(tester);
    expect(harness.tab.resultsBloc.state.items, hasLength(35));
    expect(harness.tab.resultsBloc.state.message, isNull);
    expect(
      find.byKey(const ValueKey('semantic-results-page-error')),
      findsNothing,
    );
    expect(harness.source.fetches, hasLength(3));
    expect(harness.recorder.shown.map((page) => page.offset), [0, 30]);
  });
  testWidgets('רשימה גדולה בונה רק כרטיסים הנראים במסך', (tester) async {
    final harness = await _pumpScreen(
      tester,
      injectedSource: FakeResultsSource(total: 10000),
    );
    expect(harness.tab.resultsBloc.state.items, hasLength(30));
    final rendered = find.byType(SemanticResultCard).evaluate().length;
    expect(rendered, inInclusiveRange(1, 29));
    expect(harness.source.fetches, hasLength(1));
  });
}
