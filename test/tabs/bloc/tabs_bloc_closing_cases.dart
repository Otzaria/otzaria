part of 'tabs_bloc_test.dart';

void _closingAndSelectionTests() {
  group('TabsBloc remap book paths', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('RemapBookPaths ממפה נתיב PDF פתוח בזיכרון', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final pdf = PdfBookTab(
        book: PdfBook(title: 'ברכות', path: p.join('/lib', 'old', 'ברכות.pdf')),
        pageNumber: 1,
      );

      bloc.add(AddTab(pdf));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final newPath = p.join('/lib', 'new', 'ברכות.pdf');
      bloc.add(RemapBookPaths(p.join('/lib', 'old'), p.join('/lib', 'new')));
      await bloc.stream.firstWhere(
        (s) =>
            s.tabs.isNotEmpty &&
            (s.tabs.first as PdfBookTab).book.path == newPath,
      );

      expect((bloc.state.tabs.first as PdfBookTab).book.path, newPath);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('רענון כותרת משאיר פתיחת טאב שעדיין פותרת יעד', () {
      final repo = _FakeTabsRepository();
      final manager = LibraryProviderManager.instance;
      addTearDown(manager.resetForTesting);
      final resolving = ResolvingTab(
        fallbackTab: _createTextTab('שות באר מרדכי', categoryId: 7),
        resolve: () async => _createTextTab('יעד מקורי', categoryId: 8),
      );
      addTearDown(resolving.dispose);
      final provider = _CatalogProvider();
      final key = BookCompositeKey.create(
        title: 'שו״ת באר מרדכי',
        categoryId: 7,
      );
      manager.seedMappingsForTesting(
        mapping: {key: provider},
        providers: [provider],
        bookIds: {key: 7458},
      );

      expect(repo.refreshCatalogTitles([resolving]).single, same(resolving));
    });

    test('רענון כותרת שומר גם טאב שנוסף בזמן הכתיבה', () async {
      final repo = _BlockedFirstSaveRepository();
      final bloc = _newBloc(repo);
      final manager = LibraryProviderManager.instance;
      addTearDown(manager.resetForTesting);
      try {
        final restored = _createTextTab('שות באר מרדכי', categoryId: 7);
        bloc.add(AddTab(restored));
        await repo.firstSaveStarted.future;

        final provider = _CatalogProvider();
        manager.seedMappingsForTesting(
          mapping: {
            BookCompositeKey.create(title: 'שו״ת באר מרדכי', categoryId: 7):
                provider,
          },
          providers: [provider],
          bookIds: {
            BookCompositeKey.create(title: 'שו״ת באר מרדכי', categoryId: 7):
                7458,
          },
        );
        final refreshed = bloc.stream.firstWhere(
          (s) => !identical(s.tabs.single, restored),
        );
        bloc.add(const RefreshCatalogTitles());
        await refreshed;
        final added = bloc.stream.firstWhere((s) => s.tabs.length == 2);
        bloc.add(AddTab(_createTextTab('נוסף במקביל', categoryId: 8)));
        await added;
        repo.releaseFirstSave.complete();
        await pumpEventQueue();

        expect(repo._tabsJson.map((tab) => tab['book']['title']), [
          'שו״ת באר מרדכי',
          'נוסף במקביל',
        ]);
      } finally {
        if (!repo.releaseFirstSave.isCompleted) {
          repo.releaseFirstSave.complete();
        }
        await _closeBlocAndAllowDeferredDispose(bloc);
      }
    });

    test(
      'RefreshCatalogTitles מעדכן טאב ששוחזר לפני בניית הקטלוג (#2766)',
      () async {
        final repo = _FakeTabsRepository();
        final bloc = _newBloc(repo);
        final restored = TextBookTab(
          book: TextBook(title: 'שות באר מרדכי', categoryId: 7),
          index: 3,
        );
        bloc.add(AddTab(restored));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        final provider = _CatalogProvider();
        LibraryProviderManager.instance.seedMappingsForTesting(
          mapping: {
            BookCompositeKey.create(title: 'שו״ת באר מרדכי', categoryId: 7):
                provider,
          },
          providers: [provider],
          bookIds: {
            BookCompositeKey.create(title: 'שו״ת באר מרדכי', categoryId: 7):
                7458,
          },
        );
        addTearDown(LibraryProviderManager.instance.resetForTesting);

        bloc.add(const RefreshCatalogTitles());
        final state = await bloc.stream.firstWhere(
          (s) => !identical(s.tabs.single, restored),
        );
        final refreshed = state.tabs.single as TextBookTab;

        expect(refreshed.book.title, 'שו״ת באר מרדכי');
        expect(refreshed.title, 'שו״ת באר מרדכי');
        expect(refreshed.index, 3);
        bloc.add(const SaveTabs());
        await pumpEventQueue();
        expect(repo._tabsJson.single['book']['title'], 'שו״ת באר מרדכי');

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test(
      'remapBookPathsAwaitable ממתין לסיום המיפוי (זיכרון + שמירה)',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final pdf = PdfBookTab(
          book: PdfBook(
            title: 'ברכות',
            path: p.join('/lib', 'old', 'ברכות.pdf'),
          ),
          pageNumber: 1,
        );

        bloc.add(AddTab(pdf));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);

        // ה-Future נפתר רק אחרי שה-state כבר עודכן — בלי race.
        await bloc.remapBookPathsAwaitable(
          p.join('/lib', 'old'),
          p.join('/lib', 'new'),
        );

        expect(
          (bloc.state.tabs.first as PdfBookTab).book.path,
          p.join('/lib', 'new', 'ברכות.pdf'),
        );

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test('remapBookPathsAwaitable נכשל אם שמירת הטאבים נכשלה', () async {
      final repo = _ThrowingSaveTabsRepository();
      final bloc = _newBloc(repo);
      final pdf = PdfBookTab(
        book: PdfBook(title: 'ברכות', path: p.join('/lib', 'old', 'ברכות.pdf')),
        pageNumber: 1,
      );

      bloc.add(AddTab(pdf));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      repo.armed = true;
      await expectLater(
        bloc.remapBookPathsAwaitable(
          p.join('/lib', 'old'),
          p.join('/lib', 'new'),
        ),
        throwsA(isA<Exception>()),
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('RemapBookPaths לא משנה state כשאין נתיב תואם', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final pdf = PdfBookTab(
        book: PdfBook(title: 'אחר', path: p.join('/other', 'book.pdf')),
        pageNumber: 1,
      );

      bloc.add(AddTab(pdf));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      final before = bloc.state;

      bloc.add(RemapBookPaths(p.join('/lib', 'old'), p.join('/lib', 'new')));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(identical(bloc.state.tabs.first, pdf), isTrue);
      expect(bloc.state, same(before));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc close active tab focus', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('סגירת הטאב הפעיל באמצע מעבירה לטאב שהוצג לפניו', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      bloc.add(AddTab(third));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(const SetCurrentTab(1));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);

      bloc.add(RemoveTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      // ספר ג הוצג לפני ספר ב, ולכן הוא שנבחר.
      expect(bloc.state.currentTabIndex, 1);
      expect(bloc.state.tabs[1].title, 'ספר ג');

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('סגירת הטאב הפעיל האחרון מעבירה לטאב שלפניו', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      // ספר ב פעיל ואחרון — אין טאב הבא, נופלים לטאב שלפניו.
      bloc.add(RemoveTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(bloc.state.currentTabIndex, 0);
      expect(bloc.state.tabs[0].title, 'ספר א');

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('סגירת הפעיל חוזרת לטאב שהוצג לפניו ולא לשכן', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      bloc.add(AddTab(third));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      bloc.add(RemoveTab(first));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.currentTab, same(third));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('טאב שנפתח ברקע ולא הוצג אינו נבחר בסגירת הפעיל', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final background = _createTextTab('ספר רקע', categoryId: 3);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      bloc.add(AddTab(background, insertAdjacent: true, inBackground: true));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);
      expect(bloc.state.currentTab, same(second));

      bloc.add(RemoveTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.currentTab, same(first));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('כשאף טאב שנותר לא הוצג, הסגירה עוברת לסמוך', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);

      bloc.add(ReplaceAllTabs([first, second, third], 1));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(RemoveTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.currentTab, same(third));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('סגירת קבוצה עם הפעיל חוזרת לטאב שהוצג לאחרונה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);
      final fourth = _createTextTab('ספר ד', categoryId: 4);

      for (final tab in [first, second, third, fourth]) {
        bloc.add(AddTab(tab));
      }
      await bloc.stream.firstWhere((s) => s.tabs.length == 4);
      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(const SetCurrentTab(2));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 2);

      bloc.add(RemoveTabs([second, third]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.currentTab, same(first));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc remove multiple tabs', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('RemoveTabs סוגר קבוצה ומשאיר את הטאב הפעיל ששרד', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);
      final fourth = _createTextTab('ספר ד', categoryId: 4);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      bloc.add(AddTab(third));
      bloc.add(AddTab(fourth));
      await bloc.stream.firstWhere((s) => s.tabs.length == 4);

      bloc.add(const SetCurrentTab(2));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 2);

      bloc.add(RemoveTabs([first, fourth]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.tabs.map((t) => t.title), ['ספר ב', 'ספר ג']);
      expect(bloc.state.currentTab, same(third));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('RemoveTabs שכולל את הטאב הפעיל מעביר לטאב הסמוך ששרד', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      bloc.add(AddTab(third));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(const SetCurrentTab(1));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);

      bloc.add(RemoveTabs([first, second]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(bloc.state.tabs.single.title, 'ספר ג');
      expect(bloc.state.currentTabIndex, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('RemoveTabs של כל הטאבים מרוקן את הרשימה בלי לקרוס', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(RemoveTabs([first, second]));
      await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

      expect(bloc.state.currentTabIndex, 0);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('RemoveTabs מתעלם מטאבים שכבר אינם ברשימה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final ghost = _createTextTab('רפאים', categoryId: 9);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(RemoveTabs([second, ghost]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(bloc.state.tabs.single, same(first));
      ghost.dispose();

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('שחזור אחרי RemoveTabs מחזיר את הטאבים שנסגרו', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      bloc.add(AddTab(third));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(RemoveTabs([first, second]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      bloc.add(const RestoreLastClosedTab());
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      bloc.add(const RestoreLastClosedTab());
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      expect(
        bloc.state.tabs.map((t) => t.title).toList(),
        ['ספר א', 'ספר ב', 'ספר ג'],
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc סדר שחזור אחרי סגירה קבוצתית', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    Future<(TabsBloc, List<TextBookTab>)> openFour() async {
      final bloc = _newBloc(_FakeTabsRepository());
      final tabs = [
        for (final (i, title) in ['א', 'ב', 'ג', 'ד'].indexed)
          _createTextTab(title, categoryId: i + 1),
      ];
      for (final tab in tabs) {
        bloc.add(AddTab(tab));
      }
      await bloc.stream.firstWhere((s) => s.tabs.length == 4);
      return (bloc, tabs);
    }

    Future<List<String>> restoreAll(TabsBloc bloc, int count) async {
      for (var i = 0; i < count; i++) {
        final length = bloc.state.tabs.length;
        bloc.add(const RestoreLastClosedTab());
        await bloc.stream.firstWhere((s) => s.tabs.length == length + 1);
      }
      return bloc.state.tabs.map((t) => t.title).toList();
    }

    test('CloseAllTabs ושחזור סדרתי מחזירים את הסדר המקורי', () async {
      final (bloc, _) = await openFour();

      bloc.add(CloseAllTabs());
      await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

      expect(await restoreAll(bloc, 4), ['א', 'ב', 'ג', 'ד']);
      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('CloseOtherTabs ושחזור סדרתי מחזירים את הסדר המקורי', () async {
      final (bloc, tabs) = await openFour();

      bloc.add(CloseOtherTabs(tabs[1]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(await restoreAll(bloc, 3), ['א', 'ב', 'ג', 'ד']);
      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test(
      'CloseOtherTabs משאיר כרטיסיות מוצמדות, כמו CloseAllTabs (#4950)',
      () async {
        final (bloc, tabs) = await openFour();
        tabs[0].isPinned = true;

        bloc.add(CloseOtherTabs(tabs[2]));
        await bloc.stream.firstWhere((s) => s.tabs.length < 4);

        expect(bloc.state.tabs.map((t) => t.title), ['א', 'ג']);
        expect(bloc.state.currentTab, same(tabs[2]));
        expect(await restoreAll(bloc, 2), ['א', 'ב', 'ג', 'ד']);
        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test('AdoptTab ושחזור סדרתי מחזירים את הסדר המקורי', () async {
      final (bloc, _) = await openFour();

      bloc.add(AdoptTab(_createTextTab('מאומצת', categoryId: 9)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(await restoreAll(bloc, 4), ['א', 'ב', 'ג', 'ד', 'מאומצת']);
      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc tab selection', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    Future<TabsBloc> createBlocWithTabs(List<TextBookTab> tabs) async {
      final bloc = _newBloc(_FakeTabsRepository());
      for (final tab in tabs) {
        bloc.add(AddTab(tab));
      }
      await bloc.stream.firstWhere((s) => s.tabs.length == tabs.length);
      return bloc;
    }

    test('ToggleTabSelection ראשון מצרף גם את הכרטיסיה הפעילה', () async {
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);
      final bloc = await createBlocWithTabs([first, second, third]);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      bloc.add(ToggleTabSelection(third));
      await bloc.stream.firstWhere((s) => s.selectedTabs.isNotEmpty);

      expect(bloc.state.selectedTabs, containsAll([first, third]));
      expect(bloc.state.selectedTabs, hasLength(2));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('הסרה שמותירה כרטיסיה בודדת מפרקת את הבחירה', () async {
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final bloc = await createBlocWithTabs([first, second]);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      bloc.add(ToggleTabSelection(second));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 2);

      bloc.add(ToggleTabSelection(second));
      await bloc.stream.firstWhere((s) => s.selectedTabs.isEmpty);

      expect(bloc.state.selectedTabs, isEmpty);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('SelectTabRange בוחר טווח מהכרטיסיה הפעילה', () async {
      final tabs = [
        _createTextTab('ספר א', categoryId: 1),
        _createTextTab('ספר ב', categoryId: 2),
        _createTextTab('ספר ג', categoryId: 3),
        _createTextTab('ספר ד', categoryId: 4),
      ];
      final bloc = await createBlocWithTabs(tabs);

      bloc.add(const SetCurrentTab(1));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);

      bloc.add(SelectTabRange(tabs[3]));
      await bloc.stream.firstWhere((s) => s.selectedTabs.isNotEmpty);

      expect(bloc.state.selectedTabs, [tabs[1], tabs[2], tabs[3]]);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ClearTabSelection מנקה את הבחירה', () async {
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final bloc = await createBlocWithTabs([first, second]);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(ToggleTabSelection(second));
      await bloc.stream.firstWhere((s) => s.selectedTabs.isNotEmpty);

      bloc.add(const ClearTabSelection());
      await bloc.stream.firstWhere((s) => s.selectedTabs.isEmpty);

      expect(bloc.state.selectedTabs, isEmpty);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('CloseCurrentTab סוגר את כל הקבוצה כשהפעילה נבחרה', () async {
      final tabs = [
        _createTextTab('ספר א', categoryId: 1),
        _createTextTab('ספר ב', categoryId: 2),
        _createTextTab('ספר ג', categoryId: 3),
      ];
      final bloc = await createBlocWithTabs(tabs);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      bloc.add(ToggleTabSelection(tabs[1]));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 2);

      // Ctrl+W: הכרטיסיה הפעילה בבחירה — הקיצור סוגר את כל הקבוצה.
      bloc.add(const CloseCurrentTab());
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(bloc.state.tabs.single.title, 'ספר ג');
      expect(bloc.state.selectedTabs, isEmpty);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('CloseCurrentTab סוגר רק את הפעילה כשאינה חלק מהבחירה', () async {
      final tabs = [
        _createTextTab('ספר א', categoryId: 1),
        _createTextTab('ספר ב', categoryId: 2),
        _createTextTab('ספר ג', categoryId: 3),
      ];
      final bloc = await createBlocWithTabs(tabs);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(ToggleTabSelection(tabs[1]));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 2);

      // מעבר לכרטיסיה שמחוץ לבחירה — הקיצור סוגר רק אותה.
      bloc.add(const SetCurrentTab(2));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 2);

      bloc.add(const CloseCurrentTab());
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.tabs.map((t) => t.title), ['ספר א', 'ספר ב']);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('RemoveTab שמותיר נבחרת יחידה מפרק את הבחירה כולה', () async {
      final tabs = [
        _createTextTab('ספר א', categoryId: 1),
        _createTextTab('ספר ב', categoryId: 2),
        _createTextTab('ספר ג', categoryId: 3),
      ];
      final bloc = await createBlocWithTabs(tabs);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(ToggleTabSelection(tabs[1]));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 2);

      // "העבר לחלון חדש" שולח RemoveTab; הנבחרת שנותרה לבדה אינה קבוצה.
      bloc.add(RemoveTab(tabs[1]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.selectedTabs, isEmpty);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('ReplaceTab מנרמל את הבחירה מול הטאב המוחלף', () async {
      final tabs = [
        _createTextTab('ספר א', categoryId: 1),
        _createTextTab('ספר ב', categoryId: 2),
      ];
      final bloc = await createBlocWithTabs(tabs);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(ToggleTabSelection(tabs[1]));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 2);

      final replacement = _createTextTab('ספר ב מעודכן', categoryId: 2);
      bloc.add(ReplaceTab(oldTab: tabs[1], newTab: replacement));
      await bloc.stream.firstWhere((s) => identical(s.tabs[1], replacement));

      expect(
        bloc.state.selectedTabs,
        isEmpty,
        reason: 'המוחלף יצא מהבחירה והקבוצה שנותרה בת אחת מתפרקת',
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('CreateCombinedTab מנרמל בחירה שכללה את הטאבים שאוחדו', () async {
      final tabs = [
        _createTextTab('ספר א', categoryId: 1),
        _createTextTab('ספר ב', categoryId: 2),
        _createTextTab('ספר ג', categoryId: 3),
      ];
      final bloc = await createBlocWithTabs(tabs);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(SelectTabRange(tabs[2]));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 3);

      bloc.add(CreateCombinedTab(rightTab: tabs[0], leftTab: tabs[1]));
      await bloc.stream.firstWhere((s) => s.currentTab is CombinedTab);

      expect(
        bloc.state.selectedTabs,
        isEmpty,
        reason: 'שני הטאבים שאוחדו הוחלפו ב-CombinedTab; נותרה אחת — מתפרקת',
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('RemoveTab מנקה את הכרטיסיה שנסגרה מהבחירה', () async {
      final tabs = [
        _createTextTab('ספר א', categoryId: 1),
        _createTextTab('ספר ב', categoryId: 2),
        _createTextTab('ספר ג', categoryId: 3),
      ];
      final bloc = await createBlocWithTabs(tabs);

      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(SelectTabRange(tabs[2]));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 3);

      bloc.add(RemoveTab(tabs[1]));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.selectedTabs, [tabs[0], tabs[2]]);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test(
      'TogglePinTab על קבוצה מחיל את מצב הכרטיסיה על כולן בעדכון אחד (#6739)',
      () async {
        final tabs = [
          _createTextTab('ספר א', categoryId: 1),
          _createTextTab('ספר ב', categoryId: 2),
          _createTextTab('ספר ג', categoryId: 3),
        ];
        tabs[0].isPinned = true;
        final bloc = await createBlocWithTabs(tabs);
        final emitted = <TabsState>[];
        final sub = bloc.stream.listen(emitted.add);

        bloc.add(TogglePinTab(tabs[1], group: tabs));
        await bloc.stream.first;
        await Future<void>.delayed(Duration.zero);

        expect(tabs.map((t) => t.isPinned), [true, true, true]);
        expect(emitted, hasLength(1));

        await sub.cancel();
        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );
  });

  group('TabsBloc restore closed tab', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test(
      'משחזר את הטאב האחרון שנסגר לאינדקס המקורי ומעביר אליו פוקוס',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final first = _createTextTab('ספר א', categoryId: 1);
        final second = _createTextTab('ספר ב', index: 14, categoryId: 2);
        final third = _createTextTab('ספר ג', categoryId: 3);

        bloc.add(AddTab(first));
        bloc.add(AddTab(second));
        bloc.add(AddTab(third));
        await bloc.stream.firstWhere((s) => s.tabs.length == 3);

        bloc.add(RemoveTab(second));
        await bloc.stream.firstWhere(
          (s) => s.tabs.length == 2 && s.tabs.every((tab) => tab != second),
        );

        bloc.add(const RestoreLastClosedTab());
        await bloc.stream.firstWhere(
          (s) =>
              s.tabs.length == 3 &&
              s.currentTabIndex == 1 &&
              s.tabs[1].title == 'ספר ב',
        );

        expect(bloc.state.tabs[1], isA<TextBookTab>());
        expect((bloc.state.tabs[1] as TextBookTab).index, 14);

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test('שחזור סדרתי פותח קודם את האחרון שנסגר ואז את זה שלפניו', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      final third = _createTextTab('ספר ג', categoryId: 3);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      bloc.add(AddTab(third));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(RemoveTab(third));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(RemoveTab(second));
      await bloc.stream.firstWhere(
        (s) => s.tabs.length == 1 && s.tabs.single.title == 'ספר א',
      );

      bloc.add(const RestoreLastClosedTab());
      await bloc.stream.firstWhere(
        (s) =>
            s.tabs.length == 2 &&
            s.currentTabIndex == 1 &&
            s.tabs[1].title == 'ספר ב',
      );

      bloc.add(const RestoreLastClosedTab());
      await bloc.stream.firstWhere(
        (s) =>
            s.tabs.length == 3 &&
            s.currentTabIndex == 2 &&
            s.tabs[2].title == 'ספר ג',
      );

      expect(
        bloc.state.tabs.map((tab) => tab.title).toList(),
        ['ספר א', 'ספר ב', 'ספר ג'],
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc replace tab', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test(
      'ReplaceTab מחליף את הטאב באותו מיקום ושומר את האינדקס הנוכחי',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final first = _createTextTab('ספר א', categoryId: 1);
        final placeholder = ResolvingTab(
          fallbackTab: _createTextTab('ברכות', categoryId: 2),
          resolve: () async => _createTextTab('ברכות', categoryId: 2),
        );
        final third = _createTextTab('ספר ג', categoryId: 3);

        bloc.add(AddTab(first));
        bloc.add(AddTab(placeholder));
        bloc.add(AddTab(third));
        await bloc.stream.firstWhere((s) => s.tabs.length == 3);

        bloc.add(SetCurrentTab(0));
        await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

        final resolved = _createTextTab('ברכות', index: 7, categoryId: 2);
        bloc.add(ReplaceTab(oldTab: placeholder, newTab: resolved));
        await bloc.stream.firstWhere((s) => identical(s.tabs[1], resolved));

        expect(bloc.state.tabs, hasLength(3));
        expect(bloc.state.currentTabIndex, 0);
        expect(bloc.state.tabs.map((tab) => tab.title).toList(), [
          'ספר א',
          'ברכות',
          'ספר ג',
        ]);

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test('ReplaceTab על טאב שכבר נסגר לא מוסיף את הטאב החדש', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final placeholder = ResolvingTab(
        fallbackTab: _createTextTab('ברכות', categoryId: 2),
        resolve: () async => _createTextTab('ברכות', categoryId: 2),
      );

      bloc.add(AddTab(first));
      bloc.add(AddTab(placeholder));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(RemoveTab(placeholder));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      bloc.add(
        ReplaceTab(
          oldTab: placeholder,
          newTab: _createTextTab('ברכות', categoryId: 2),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state.tabs, hasLength(1));
      expect(bloc.state.tabs.single.title, 'ספר א');

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('ResolvingTab', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('ensureResolved ממוזכר — הרזולוציה רצה פעם אחת בלבד', () async {
      var calls = 0;
      final tab = ResolvingTab(
        fallbackTab: _createTextTab('ברכות', categoryId: 2),
        resolve: () async {
          calls++;
          return _createTextTab('ברכות', categoryId: 2);
        },
      );

      final firstResult = await tab.ensureResolved();
      final secondResult = await tab.ensureResolved();

      expect(calls, 1);
      expect(identical(firstResult, secondResult), isTrue);
      firstResult.dispose();
      tab.dispose();
    });

    test('כשל ברזולוציה נופל לעותק של טאב היעד החלופי', () async {
      final tab = ResolvingTab(
        fallbackTab: _createTextTab('ברכות', index: 5, categoryId: 2),
        resolve: () async => throw Exception('mapping failed'),
      );

      final resolved = await tab.ensureResolved();

      expect(resolved, isA<TextBookTab>());
      expect(resolved.title, 'ברכות');
      expect((resolved as TextBookTab).index, 5);
      expect(identical(resolved, tab.fallbackTab), isFalse);
      resolved.dispose();
      tab.dispose();
    });

    test('שמירה ושחזור עוברים דרך טאב היעד החלופי', () async {
      final tab = ResolvingTab(
        fallbackTab: _createTextTab('ברכות', index: 12, categoryId: 2),
        resolve: () async => _createTextTab('ברכות', categoryId: 2),
      );

      final json = tab.toJson();
      expect(json['type'], 'TextBookTab');
      expect(json['initalIndex'], 12);

      final clone = OpenedTab.from(tab);
      expect(clone, isA<TextBookTab>());
      expect(clone.title, 'ברכות');
      clone.dispose();
      tab.dispose();
    });
  });
}
