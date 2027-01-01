part of 'attached_external_links_test.dart';

void _pdfLinkTests() {
  testWidgets('קישורי PDF חוזרים בדפדוף אחרי שחרור נעילת יעד באותו טאב', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => tempDir.path);
    final previousLibrary = await tester.runAsync(
      () async =>
          (value: DataRepository.instance.cachedLibraryFutureForTesting),
    );
    addTearDown(() {
      if (previousLibrary!.value == null) {
        DataRepository.instance.invalidateLibraryCache();
      } else {
        DataRepository.instance.library = previousLibrary.value!;
      }
    });
    final modulePath = Pdfrx.pdfiumModulePath;
    final moduleName = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$moduleName',
    ).absolute.path;
    addTearDown(() {
      Pdfrx.pdfiumModulePath = modulePath;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    late TextBook book;
    final file = File(p.join(tempDir.path, 'book.pdf'));
    await tester.runAsync(() async {
      final library = await attach(
        attachedDb(
          'pdf-lock',
          rows: [
            _row(1, targetLineIndex: 1, connectionType: LinkTypes.commentary),
          ],
        ),
      );
      await links.sync();
      book = await bookOf(BookSource.attached(library.slug), _commentaryTitle);
      DataRepository.instance.library = buildCatalog();
      await DataRepository.instance.library;
      await pdfrxFlutterInitialize();
      final pdf = pw.Document();
      for (var page = 0; page < 3; page++) {
        pdf.addPage(pw.Page(build: (_) => pw.Text('page ${page + 1}')));
      }
      await file.writeAsBytes(await pdf.save());
    });
    final tab = PdfBookTab(
      pageNumber: 1,
      book: PdfBook(
        title: book.title,
        path: file.path,
        categoryId: book.categoryId,
        source: book.source,
      ),
    );
    final tabs = TabsBloc(repository: _PdfTabsRepository());
    // ignore: invalid_use_of_visible_for_testing_member
    tabs.emit(TabsState(tabs: [tab], currentTabIndex: 0));
    final settings = StubSettingsBloc();
    final tour = TourCubit();
    addTearDown(tabs.close);
    addTearDown(settings.close);
    addTearDown(tour.close);
    final ready = ReceivePort();
    late Future<void> writer;
    SendPort? release;
    await tester.runAsync(() async {
      writer = _holdExclusiveWriter(officialPath, ready.sendPort);
      release = await ready.first as SendPort;
    });
    addTearDown(() async {
      release?.send(null);
      ready.close();
      await writer;
    });
    Future<void> pumpUntil(bool Function() condition) async {
      for (var attempt = 0; attempt < 200 && !condition(); attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(condition(), isTrue);
    }

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          mui.DefaultMaterialLocalizations.delegate,
        ],
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<TourCubit>.value(value: tour),
          ],
          child: PdfBookScreen(tab: tab),
        ),
      ),
    );
    await pumpUntil(
      () => tab.pdfViewerController.isReady && !tab.linksLoadingNotifier.value,
    );
    final screen = tester.state(find.byType(PdfBookScreen));
    final document = tab.pdfViewerController.document;
    expect(
      tab.links.where((link) => link.targetSource != book.source),
      isEmpty,
    );
    await tester.runAsync(() async {
      release!.send(null);
      release = null;
      await writer;
      await tab.pdfViewerController.goToPage(
        pageNumber: 2,
        duration: Duration.zero,
      );
    });
    await pumpUntil(
      () => tab.links.any((link) => link.targetSource == BookSource.official),
    );
    final viewer = find.byType(PdfViewer);
    final menu = tester.widget<AppContextMenuRegion>(
      find.descendant(of: viewer, matching: find.byType(AppContextMenuRegion)),
    );
    final commentators = menu
        .menuBuilder(tester.element(viewer), tester.getCenter(viewer))
        .firstWhere((entry) => entry.label == 'מפרשים')
        .childrenBuilder!();
    expect(
      commentators.map((entry) => entry.label),
      contains(SeforimFixtureIds.bereshitTitle),
    );
    expect(
      commentators.where(
        (entry) =>
            entry.label?.startsWith('הצג את כל ') == true &&
            entry.label != 'הצג את כל המפרשים',
      ),
      hasLength(1),
    );
    expect(tour.hasRegisteredCommentaryOpportunity, isTrue);
    expect(tester.state(find.byType(PdfBookScreen)), same(screen));
    expect(tab.pageNumber, 2);
    expect(tab.linksAreComplete, isFalse);
    expect(
      tab.links.where((link) => link.targetSource == BookSource.official),
      hasLength(1),
    );

    // בדיקת הטיימרים התלויים רצה לפני addTearDown,
    // ו-pdfrx ממתין 100ms לפני טעינת שאר העמודים.
    await tester.pumpWidget(const SizedBox.shrink());
    await disposePdfDocument(tester, document);
    await tester.pump(const Duration(milliseconds: 200));
  });

  test('מפרשי PDF משני מסדים בעלי אותה כותרת נשארים נפרדים', () async {
    final sources = <BookSource>[];
    for (final name in ['library-a', 'library-b']) {
      final path = attachedDb(name, rows: [_row(0, targetLineIndex: 1)]);
      final db = sqlite3.sqlite3.open(path);
      try {
        db.execute(
          'UPDATE line SET content = ? WHERE bookId = ? AND lineIndex = 0',
          ['תוכן של $name', SeforimFixtureIds.rashiId],
        );
      } finally {
        db.close();
      }
      final library = await attach(path);
      sources.add(BookSource.attached(library.slug));
    }
    await links.sync();
    final book = await bookOf(
      BookSource.official,
      SeforimFixtureIds.bereshitTitle,
    );
    final loaded = (await externalIn(book))
        .where((link) => link.path2 == _commentaryTitle)
        .toList();
    expect(loaded, hasLength(2));
    expect(loaded.map((link) => link.targetSource), sources);
    expect(await Future.wait(loaded.map(provider.getLinkContent)), [
      'תוכן של library-a',
      'תוכן של library-b',
    ]);

    expect(
      pdfScopedCommentaryLinks(
        links: loaded,
        startLine: 1,
        endLine: 10,
        extraLineIndices: null,
        activeCommentators: {_commentaryTitle},
        showAllWhenEmpty: false,
      ),
      loaded,
    );
  });
}
