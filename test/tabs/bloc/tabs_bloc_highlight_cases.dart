part of 'tabs_bloc_test.dart';

void _highlightAndRecentTests() {
  group('OpenedTab.from for search tabs', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('משכפל SearchingTab למופע חדש עם controllers חדשים', () {
      final original = SearchingTab('חיפוש: שבת', 'שבת');
      original.searchOptions['שבת_0'] = {'קידומות': true};
      original.alternativeWords[0] = ['שבתות'];
      original.spacingValues['0-1'] = '2';

      final cloned = OpenedTab.from(original) as SearchingTab;

      expect(cloned, isNot(same(original)));
      expect(cloned.queryController, isNot(same(original.queryController)));
      expect(
        cloned.searchFieldFocusNode,
        isNot(same(original.searchFieldFocusNode)),
      );
      expect(cloned.queryController.text, original.queryController.text);
      expect(cloned.searchOptions, isNot(same(original.searchOptions)));
      expect(cloned.searchOptions['שבת_0']?['קידומות'], isTrue);
      expect(cloned.alternativeWords[0], ['שבתות']);
      expect(cloned.spacingValues['0-1'], '2');

      original.dispose();

      expect(
        () => cloned.queryController.addListener(() {}),
        returnsNormally,
      );

      cloned.dispose();
    });

    test('TextBookTab משמר pinpointHighlight ו-section index בעת clone', () {
      final original = TextBookTab(
        book: TextBook(title: 'בראשית'),
        index: 12,
        pinpointHighlight: 'אור',
        pinpointHighlightSectionIndex: 7,
      );

      final cloned = OpenedTab.from(original) as TextBookTab;

      expect(cloned.pinpointHighlight, 'אור');
      expect(
        cloned.pinpointHighlightSectionIndex,
        7,
        reason: 'בעת clone או side-by-side חייבים לשמר את הסעיף שעליו הוחלה ההדגשה, אחרת ההדגשה תיעלם או תופיע בסעיף שגוי.',
      );

      original.dispose();
      cloned.dispose();
    });

    test('TextBookTab משמר צורת הדף ותצוגה מפוצלת גם כשה-bloc לא נטען', () {
      // תרחיש החלפת שולחן עבודה: הטאב השמור מעולם לא הוצג (state נשאר
      // TextBookInitial), ובחזרה אליו הוא משוכפל שוב.
      final original = TextBookTab(
        book: TextBook(title: 'בראשית'),
        index: 3,
        splitedView: false,
        showPageShapeView: true,
        openLeftPane: true,
      );

      final cloned = OpenedTab.from(original) as TextBookTab;
      final clonedState = cloned.bloc.state as TextBookInitial;

      expect(
        clonedState.showPageShapeView,
        isTrue,
        reason: 'טאב בשולחן עבודה לא-פעיל נשאר ב-TextBookInitial; בלי קריאת הערכים ממנו צורת הדף מתאפסת בכל החלפת שולחן עבודה.',
      );
      expect(clonedState.splitedView, isFalse);
      expect(clonedState.showLeftPane, isTrue);

      original.dispose();
      cloned.dispose();
    });

    test('TextBookTab.toJson משמר מפרשים ו-showLeftPane כשה-bloc לא נטען', () {
      // saveWorkspaces מסריאלת גם טאבים של שולחנות לא-פעילים שמעולם לא נטענו;
      // בלי נפילה לערכי הטאב הם היו נשמרים לדיסק עם [] ו-false.
      final tab = TextBookTab(
        book: TextBook(title: 'בראשית'),
        index: 3,
        commentators: ['רש"י'],
        openLeftPane: true,
        splitedView: false,
        showPageShapeView: true,
      );

      final json = tab.toJson();

      expect(json['commentators'], ['רש"י']);
      expect(json['showLeftPane'], isTrue);
      expect(json['showPageShapeView'], isTrue);
      expect(json['splitedView'], isFalse);

      tab.dispose();
    });

    test('TextBookTab dispose משחרר גם את openNotesTabNotifier', () {
      final tab = TextBookTab(
        book: TextBook(title: 'ספר בדיקה'),
        index: 0,
      );

      tab.dispose();

      expect(
        () => tab.openNotesTabNotifier.addListener(() {}),
        throwsA(isA<FlutterError>()),
        reason: 'ה-notifier נוסף בסטייט של הטאב וחייב להשתחרר יחד איתו כדי לא להשאיר מאזינים דולפים.',
      );
    });
  });

  group('OpenOrFocusTab עם highlight על טאב קיים', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    for (final loadedBeforeOpen in [true, false]) {
      test(
        'קישור טווח ממוחזר ושומר את גבולותיו (loaded=$loadedBeforeOpen)',
        () async {
          final tabs = _newBloc(_FakeTabsRepository());
          addTearDown(() => _closeBlocAndAllowDeferredDispose(tabs));
          final book = TextBook(id: 42, title: 'ספר טווח');
          final content = Completer<String>();
          final reader = TextBookBloc(
            repository: _PinpointFakeTextBookRepository(
              pendingContent: content.future,
            ),
            initialState: TextBookInitial.named(book, 0, false, const []),
          );
          reader.add(
            const LoadContent(
              fontSize: 18,
              showSplitView: false,
              removeNikud: false,
              loadCommentators: false,
            ),
          );
          if (loadedBeforeOpen) {
            content.complete('לפני ראשון\nאמצע\nאחרון סוף');
            await reader.stream.firstWhere((state) => state is TextBookLoaded);
          }
          final existing = TextBookTab(
            book: book,
            index: 0,
            blocOverride: reader,
          );
          tabs.add(AddTab(existing));
          await tabs.stream.firstWhere((state) => state.tabs.length == 1);
          const range = TextHighlightRange(
            startLine: 0,
            endLine: 2,
            startOffset: 5,
            endOffset: 5,
          );
          final updated = reader.stream.firstWhere(
            (state) => state is TextBookLoaded && state.highlightRange == range,
          );
          tabs.add(
            OpenOrFocusTab(
              TextBookTab(
                book: book,
                index: 0,
                highlightText: 'ראשון\nאמצע\nאחרון',
                permanentHighlightLine: 0,
                highlightRange: range,
              ),
            ),
          );
          if (!loadedBeforeOpen) {
            await Future<void>.delayed(Duration.zero);
            content.complete('לפני ראשון\nאמצע\nאחרון סוף');
          }
          await updated.timeout(const Duration(seconds: 5));
          expect(tabs.state.tabs.single, same(existing));
          expect((reader.state as TextBookLoaded).highlightRange, range);
          final saved = existing.toJson();
          final restored = TextBookTab.fromJson(saved);
          expect(restored.highlightRange, range);
          restored.dispose();
          final cleared = reader.stream.firstWhere(
            (state) => state is TextBookLoaded && state.highlightRange == null,
          );
          reader.add(
            const ApplyMarkHighlight(
              highlightText: 'ישן',
              permanentHighlightLine: 1,
            ),
          );
          await cleared.timeout(const Duration(seconds: 5));
          expect((reader.state as TextBookLoaded).highlightText, 'ישן');
        },
      );
    }

    test(
      'מחיל ApplyMarkHighlight על ה-bloc של הטאב הקיים במקום לפתוח טאב חדש',
      () async {
        final tabsBloc = _newBloc(_FakeTabsRepository());

        final existingBloc = _createLoadedTextBookBloc(
          book: TextBook(id: 42, title: 'בראשית'),
          initialIndex: 5,
        );
        await existingBloc.stream.firstWhere((s) => s is TextBookLoaded);

        final existingTab = TextBookTab(
          book: TextBook(id: 42, title: 'בראשית'),
          index: 5,
          blocOverride: existingBloc,
        );

        tabsBloc.add(AddTab(existingTab));
        await tabsBloc.stream.firstWhere((s) => s.tabs.length == 1);

        // אותו ספר מגיע מ‑deep link עם הדגשה ממוקדת לסעיף 5.
        final incomingTab = TextBookTab(
          book: TextBook(id: 42, title: 'בראשית'),
          index: 5,
          highlightText: 'אור',
          permanentHighlightLine: 5,
        );

        tabsBloc.add(OpenOrFocusTab(incomingTab));

        // ה-bloc של הטאב הקיים אמור לקבל ApplyMarkHighlight ולעדכן state.
        final updated =
            await existingBloc.stream
                    .firstWhere(
                      (s) => s is TextBookLoaded && s.highlightText == 'אור',
                    )
                    .timeout(const Duration(seconds: 2))
                as TextBookLoaded;

        expect(updated.permanentHighlightLine, 5);
        expect(updated.highlightText, 'אור');
        expect(
          tabsBloc.state.tabs,
          hasLength(1),
          reason: 'אסור להוסיף טאב חדש; הטאב הקיים אמור להתעדכן.',
        );
        expect(tabsBloc.state.currentTabIndex, 0);

        await _closeBlocAndAllowDeferredDispose(tabsBloc);
      },
    );

    for (final loadedBeforeOpen in [true, false]) {
      for (final inCombinedTab in [false, true]) {
        for (final withPlugin in [false, true]) {
          test(
            'קישור עם מיקום והדגשה שומר יעד בתוך שורה ארוכה '
            '(loaded=$loadedBeforeOpen, combined=$inCombinedTab, plugin=$withPlugin)',
            () async {
              if (!await tryInitSearchEngine()) {
                markTestSkipped(searchEngineSkipReason);
                return;
              }
              final registry = PluginTextReaderRegistry.instance;
              if (withPlugin) {
                await registry.select(reader.plugin(), true);
                addTearDown(() => registry.select(reader.plugin(), false));
              }
              final tabsBloc = _newBloc(_FakeTabsRepository());
              final longLine =
                  '${List.filled(80, 'מילה').join(' ')} יעד ההדגשה סוף';
              final contentReady = Completer<String>();
              final existingBloc = TextBookBloc(
                repository: _PinpointFakeTextBookRepository(
                  pendingContent: contentReady.future,
                ),
                initialState: TextBookInitial.named(
                  TextBook(id: 42, title: 'בראשית'),
                  0,
                  false,
                  const [],
                ),
              );
              existingBloc.add(
                const LoadContent(
                  fontSize: 20,
                  showSplitView: false,
                  removeNikud: false,
                  loadCommentators: false,
                ),
              );
              void completeContent() => contentReady.complete(
                ['שורה', 'שורה', longLine].join('\n'),
              );
              if (loadedBeforeOpen) {
                completeContent();
                await existingBloc.stream.firstWhere(
                  (s) => s is TextBookLoaded,
                );
              }
              final existingTab = TextBookTab(
                book: TextBook(id: 42, title: 'בראשית'),
                index: 0,
                blocOverride: existingBloc,
              );
              tabsBloc.add(
                AddTab(
                  inCombinedTab
                      ? CombinedTab(
                          rightTab: _createTextTab('שמות', categoryId: 2),
                          leftTab: existingTab,
                        )
                      : existingTab,
                ),
              );
              await tabsBloc.stream.firstWhere((s) => s.tabs.length == 1);

              final navigationStarted = Completer<void>();
              void onPosition() {
                if (existingTab.lines.position.value?.topLine == 2 &&
                    !navigationStarted.isCompleted) {
                  navigationStarted.complete();
                }
              }

              existingTab.lines.position.addListener(onPosition);
              final navigationReady = Completer<void>();
              var navigationCount = 0;
              if (withPlugin) {
                existingTab.lines.externalNavigator = (_) {
                  navigationCount++;
                  return navigationCount == 1
                      ? navigationReady.future
                      : Future<void>.value();
                };
              }
              tabsBloc.add(
                OpenOrFocusTab(
                  TextBookTab(
                    book: TextBook(id: 42, title: 'בראשית'),
                    index: 2,
                    highlightText: 'יעד ההדגשה',
                    permanentHighlightLine: 2,
                  ),
                  navigateToPositionIfReused: true,
                ),
              );
              await navigationStarted.future.timeout(
                const Duration(seconds: 2),
              );
              existingTab.lines.position.removeListener(onPosition);
              if (withPlugin) {
                expect(navigationCount, 1);
                expect(
                  existingTab.lines.position.value?.intraLineFraction,
                  0,
                );
                navigationReady.complete();
              }
              if (!loadedBeforeOpen) {
                await pumpEventQueue();
                expect(existingTab.lines.position.value?.topLine, 2);
                completeContent();
              }
              await existingBloc.stream
                  .firstWhere(
                    (s) => s is TextBookLoaded && s.highlightText.isNotEmpty,
                  )
                  .timeout(const Duration(seconds: 2));

              expect(tabsBloc.state.tabs, hasLength(1));
              expect(existingTab.lines.position.value?.topLine, 2);
              expect(
                existingTab.lines.position.value?.intraLineFraction,
                greaterThan(0.9),
              );
              await _closeBlocAndAllowDeferredDispose(tabsBloc);
            },
          );
        }
      }
    }

    test('בלי מילים שלמות: הדגשה מאמצע מילה בטאב קיים גוללת אליה', () async {
      if (!await tryInitSearchEngine()) {
        markTestSkipped(searchEngineSkipReason);
        return;
      }
      await InBookSearchPreferences.saveWholeWord(false);
      addTearDown(() => InBookSearchPreferences.saveWholeWord(true));
      final tabsBloc = _newBloc(_FakeTabsRepository());
      final longLine = '${List.filled(80, 'מילה').join(' ')} בירושלים סוף';
      final existingBloc = _createLoadedTextBookBloc(
        book: TextBook(id: 42, title: 'בראשית'),
        initialIndex: 2,
        content: ['שורה', 'שורה', longLine].join('\n'),
      );
      final loaded = await existingBloc.stream.firstWhere(
        (s) => s is TextBookLoaded,
      ) as TextBookLoaded;
      expect(loaded.searchWholeWord, isFalse);
      final existingTab = TextBookTab(
        book: TextBook(id: 42, title: 'בראשית'),
        index: 2,
        blocOverride: existingBloc,
      );
      tabsBloc.add(AddTab(existingTab));
      await tabsBloc.stream.firstWhere((s) => s.tabs.length == 1);

      tabsBloc.add(
        OpenOrFocusTab(
          TextBookTab(
            book: TextBook(id: 42, title: 'בראשית'),
            index: 2,
            highlightText: 'רושלים',
            permanentHighlightLine: 2,
          ),
        ),
      );
      await existingBloc.stream
          .firstWhere((s) => s is TextBookLoaded && s.highlightText.isNotEmpty)
          .timeout(const Duration(seconds: 2));

      expect(
        existingTab.lines.position.value?.intraLineFraction,
        greaterThan(0.9),
      );

      await _closeBlocAndAllowDeferredDispose(tabsBloc);
    });

    test(
      'מחיל ApplyMarkHighlight כש‑bloc הקיים עדיין ב‑Initial וטוען רק אחרי כן',
      () async {
        final tabsBloc = _newBloc(_FakeTabsRepository());

        // bloc חדש שעדיין לא טען — נשאר ב‑TextBookInitial עד שנוסיף LoadContent.
        final repository = _PinpointFakeTextBookRepository();
        final existingBloc = TextBookBloc(
          repository: repository,
          initialState: TextBookInitial.named(
            TextBook(id: 99, title: 'שמות'),
            3,
            false,
            const [],
          ),
        );

        final existingTab = TextBookTab(
          book: TextBook(id: 99, title: 'שמות'),
          index: 3,
          blocOverride: existingBloc,
        );
        tabsBloc.add(AddTab(existingTab));
        await tabsBloc.stream.firstWhere((s) => s.tabs.length == 1);

        // ההדגשה נשלחת לפני שה‑bloc הגיע ל‑Loaded — חייב להישאר ולהיות
        // מוחל ברגע שה‑Loaded מגיע.
        final incomingTab = TextBookTab(
          book: TextBook(id: 99, title: 'שמות'),
          index: 3,
          highlightText: 'משה',
          permanentHighlightLine: 3,
        );
        tabsBloc.add(OpenOrFocusTab(incomingTab));

        // עכשיו טוענים את התוכן — ה‑bloc יעבור ל‑Loaded וה‑pending יוחל.
        existingBloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );

        final updated =
            await existingBloc.stream
                    .firstWhere(
                      (s) => s is TextBookLoaded && s.highlightText == 'משה',
                    )
                    .timeout(const Duration(seconds: 2))
                as TextBookLoaded;

        expect(updated.permanentHighlightLine, 3);
        expect(updated.highlightText, 'משה');
        expect(tabsBloc.state.tabs, hasLength(1));

        await _closeBlocAndAllowDeferredDispose(tabsBloc);
      },
    );

    test(
      'pinpointHighlight על טאב קיים — מוחל באמצעות pinpointHighlightSectionIndex',
      () async {
        final tabsBloc = _newBloc(_FakeTabsRepository());

        final existingBloc = _createLoadedTextBookBloc(
          book: TextBook(id: 77, title: 'ויקרא'),
          initialIndex: 8,
        );
        await existingBloc.stream.firstWhere((s) => s is TextBookLoaded);

        final existingTab = TextBookTab(
          book: TextBook(id: 77, title: 'ויקרא'),
          index: 8,
          blocOverride: existingBloc,
        );
        tabsBloc.add(AddTab(existingTab));
        await tabsBloc.stream.firstWhere((s) => s.tabs.length == 1);

        // pinpoint לסעיף 8 (כפי שזורם מ-coordinator: tab.index == sectionIndex).
        final incomingTab = TextBookTab(
          book: TextBook(id: 77, title: 'ויקרא'),
          index: 8,
          pinpointHighlight: 'אהרן',
          pinpointHighlightSectionIndex: 8,
        );
        tabsBloc.add(OpenOrFocusTab(incomingTab));

        final updated =
            await existingBloc.stream
                    .firstWhere(
                      (s) => s is TextBookLoaded && s.highlightText == 'אהרן',
                    )
                    .timeout(const Duration(seconds: 2))
                as TextBookLoaded;

        expect(updated.highlightText, 'אהרן');
        expect(updated.permanentHighlightLine, 8);
        expect(tabsBloc.state.tabs, hasLength(1));

        await _closeBlocAndAllowDeferredDispose(tabsBloc);
      },
    );

    test(
      'pinpointHighlight בלי sectionIndex — נופל ל-incomingTab.index',
      () async {
        final tabsBloc = _newBloc(_FakeTabsRepository());

        final existingBloc = _createLoadedTextBookBloc(
          book: TextBook(id: 88, title: 'במדבר'),
          initialIndex: 4,
        );
        await existingBloc.stream.firstWhere((s) => s is TextBookLoaded);

        final existingTab = TextBookTab(
          book: TextBook(id: 88, title: 'במדבר'),
          index: 4,
          blocOverride: existingBloc,
        );
        tabsBloc.add(AddTab(existingTab));
        await tabsBloc.stream.firstWhere((s) => s.tabs.length == 1);

        // pinpointHighlight ללא sectionIndex — fallback ל-incomingTab.index.
        // מגן על הענף `?? incomingTab.index` ב-_propagatePinpointHighlightToExistingTab.
        final incomingTab = TextBookTab(
          book: TextBook(id: 88, title: 'במדבר'),
          index: 4,
          pinpointHighlight: 'מסע',
        );
        tabsBloc.add(OpenOrFocusTab(incomingTab));

        final updated =
            await existingBloc.stream
                    .firstWhere(
                      (s) => s is TextBookLoaded && s.highlightText == 'מסע',
                    )
                    .timeout(const Duration(seconds: 2))
                as TextBookLoaded;

        expect(
          updated.permanentHighlightLine,
          4,
          reason: 'כשאין sectionIndex, נופלים ל-incomingTab.index',
        );

        await _closeBlocAndAllowDeferredDispose(tabsBloc);
      },
    );

    test('pinpointHighlight גובר על highlightText כששניהם קיימים', () async {
      final tabsBloc = _newBloc(_FakeTabsRepository());

      final existingBloc = _createLoadedTextBookBloc(
        book: TextBook(id: 55, title: 'דברים'),
      );
      await existingBloc.stream.firstWhere((s) => s is TextBookLoaded);

      final existingTab = TextBookTab(
        book: TextBook(id: 55, title: 'דברים'),
        index: 0,
        blocOverride: existingBloc,
      );
      tabsBloc.add(AddTab(existingTab));
      await tabsBloc.stream.firstWhere((s) => s.tabs.length == 1);

      // שניהם קיימים — pinpoint אמור לזכות (סדר עדיפות).
      final incomingTab = TextBookTab(
        book: TextBook(id: 55, title: 'דברים'),
        index: 0,
        pinpointHighlight: 'pinpoint-value',
        pinpointHighlightSectionIndex: 3,
        highlightText: 'mark-value',
        permanentHighlightLine: 9,
      );
      tabsBloc.add(OpenOrFocusTab(incomingTab));

      final updated =
          await existingBloc.stream
                  .firstWhere(
                    (s) => s is TextBookLoaded && s.highlightText.isNotEmpty,
                  )
                  .timeout(const Duration(seconds: 2))
              as TextBookLoaded;

      expect(
        updated.highlightText,
        'pinpoint-value',
        reason: 'pinpoint גובר על mark',
      );
      expect(
        updated.permanentHighlightLine,
        3,
        reason: 'sectionIndex של pinpoint גובר על permanentHighlightLine',
      );

      await _closeBlocAndAllowDeferredDispose(tabsBloc);
    });
  });

  group('TabsBloc כרטיסיות שנסגרו לאחרונה', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('recentlyClosedTabs מחזיר מהאחרונה שנסגרה ואילך', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(RemoveTab(first));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      bloc.add(RemoveTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

      expect(
        bloc.recentlyClosedTabs.map((t) => t.title).toList(),
        ['ספר ב', 'ספר א'],
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('RestoreClosedTab משחזר כרטיסיה שאינה האחרונה שנסגרה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);

      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      bloc.add(RemoveTab(first));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      bloc.add(RemoveTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

      final oldest = bloc.recentlyClosedTabs.last;
      expect(oldest.title, 'ספר א');

      bloc.add(RestoreClosedTab(oldest));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(bloc.state.tabs.single.title, 'ספר א');
      expect(
        bloc.recentlyClosedTabs.map((t) => t.title).toList(),
        ['ספר ב'],
        reason: 'הכרטיסיה ששוחזרה יוצאת מרשימת הנסגרות',
      );

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test(
      'ClearRecentlyClosedTabs מרוקן את הרשימה ומשחרר אותה (issue #1414)',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        final first = _createTextTab('ספר א', categoryId: 1);
        final second = _createTextTab('ספר ב', categoryId: 2);

        bloc.add(AddTab(first));
        bloc.add(AddTab(second));
        await bloc.stream.firstWhere((s) => s.tabs.length == 2);
        bloc.add(RemoveTab(first));
        await bloc.stream.firstWhere((s) => s.tabs.length == 1);
        bloc.add(RemoveTab(second));
        await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

        final stored = bloc.recentlyClosedTabs.cast<TextBookTab>().toList();
        expect(stored, hasLength(2));

        final counterBefore = bloc.state.updateCounter;
        bloc.add(const ClearRecentlyClosedTabs());
        await bloc.stream.firstWhere((s) => s.updateCounter != counterBefore);

        expect(bloc.recentlyClosedTabs, isEmpty);
        expect(bloc.hasRecentlyClosedTabs, isFalse);
        expect(
          stored.every((tab) => tab.bloc.isClosed),
          isTrue,
          reason: 'הניקוי משחרר את המופעים ששמורים ברשימה ולא רק מנתק אותם',
        );

        await _closeBlocAndAllowDeferredDispose(bloc);
      },
    );

    test('אין מה לשחזר אחרי ניקוי הרשימה (issue #1414)', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      bloc.add(AddTab(_createTextTab('ספר א', categoryId: 1)));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      bloc.add(RemoveTab(bloc.state.tabs.single));
      await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

      final counterBefore = bloc.state.updateCounter;
      bloc.add(const ClearRecentlyClosedTabs());
      await bloc.stream.firstWhere((s) => s.updateCounter != counterBefore);

      bloc.add(const RestoreLastClosedTab());
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(bloc.state.tabs, isEmpty);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('רשימת הנסגרות מוגבלת ל-10 והישנות ביותר נושרות', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      for (var i = 0; i < 12; i++) {
        bloc.add(AddTab(_createTextTab('ספר $i', categoryId: i)));
      }
      await bloc.stream.firstWhere((s) => s.tabs.length == 12);

      for (final tab in List.of(bloc.state.tabs)) {
        bloc.add(RemoveTab(tab));
      }
      await bloc.stream.firstWhere((s) => s.tabs.isEmpty);

      final titles = bloc.recentlyClosedTabs.map((t) => t.title).toList();
      expect(titles, hasLength(10));
      expect(titles.first, 'ספר 11');
      expect(titles.contains('ספר 0'), isFalse);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('TabsBloc שמירה ביציאה', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('סגירת התוכנה שומרת מיקום קריאה שהשתנה בתוך הטאב', () async {
      final repository = _FakeTabsRepository();
      final bloc = _newBloc(repository);
      final pdf = PdfBookTab(
        book: PdfBook(title: 'שבת', path: p.join('/lib', 'שבת.pdf')),
        pageNumber: 1,
      );

      bloc.add(AddTab(pdf));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      await Future<void>.delayed(Duration.zero);
      expect(repository._tabsJson.single['pageNumber'], 1);

      // דפדוף בתוך הטאב אינו מפעיל SaveTabs — זה המצב שאיבד את המיקום.
      pdf.pageNumber = 214;

      await PreCloseRegistry.runAll();

      expect(repository._tabsJson.single['pageNumber'], 214);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('פתיחה ברקע (פתח בכרטיסייה חדשה)', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('AddTab ברקע מוסיף אחרי הנוכחי ומשאיר את המיקוד עליו', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      bloc.add(SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

      final background = _createTextTab('ספר ג', categoryId: 3);
      bloc.add(AddTab(background, insertAdjacent: true, inBackground: true));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      expect(bloc.state.currentTabIndex, 0);
      expect(bloc.state.currentTab, same(first));
      expect(bloc.state.tabs[1], same(background));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('AddTab ברקע כשאין טאבים פתוחים ממקד את הטאב החדש', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final tab = _createTextTab('ספר יחיד', categoryId: 1);
      bloc.add(AddTab(tab, inBackground: true));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      expect(bloc.state.currentTab, same(tab));

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('OpenOrFocusTab ברקע פותח טאב חדש גם כשאותו ספר כבר פתוח', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final existing = _createTextTab('ספר א', categoryId: 1);
      bloc.add(AddTab(existing));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      final duplicate = _createTextTab('ספר א', categoryId: 1);
      bloc.add(
        OpenOrFocusTab(duplicate, insertAdjacent: true, inBackground: true),
      );
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(bloc.state.currentTabIndex, 0);
      expect(bloc.state.currentTab, same(existing));
      expect(duplicate.bloc.isClosed, isFalse);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('Jump List focus queued during an earlier tab switch', () {
    setUp(() => Settings.init(cacheProvider: _MemoryCacheProvider()));

    test(
      'keeps the identity through replacement but not closed-tab restore',
      () async {
        final bloc = _newBloc(_FakeTabsRepository());
        addTearDown(() => _closeBlocAndAllowDeferredDispose(bloc));
        final original = _createTextTab('א', categoryId: 1);
        bloc.add(AddTab(original));
        await bloc.stream.firstWhere((s) => s.tabs.isNotEmpty);

        final oldId = original.runtimeId;
        final replacement = original.clone();
        bloc.add(ReplaceTab(oldTab: original, newTab: replacement));
        await bloc.stream.firstWhere(
          (s) => identical(s.tabs.single, replacement),
        );
        expect(replacement.runtimeId, oldId);

        bloc.add(RemoveTab(replacement));
        await bloc.stream.firstWhere((s) => s.tabs.isEmpty);
        bloc.add(RestoreLastClosedTab());
        await bloc.stream.firstWhere((s) => s.tabs.isNotEmpty);
        expect(bloc.state.tabs.single.runtimeId, isNot(oldId));
      },
    );

    for (final closeTarget in [false, true]) {
      test(
        closeTarget ? 'ignores a closed target' : 'finds a moved target',
        () async {
          final repository = _BlockedIndexSaveRepository();
          final bloc = _newBloc(repository);
          addTearDown(() async {
            if (!repository.release.isCompleted) repository.release.complete();
            await _closeBlocAndAllowDeferredDispose(bloc);
          });
          final first = _createTextTab('א', categoryId: 1);
          final target = _createTextTab('ב', categoryId: 2);
          final last = _createTextTab('ג', categoryId: 3);
          bloc
            ..add(AddTab(first))
            ..add(AddTab(target))
            ..add(AddTab(last));
          await bloc.stream.firstWhere((s) => s.tabs.length == 3);
          bloc.add(const SetCurrentTab(0));
          await repository.started.future;

          bloc.add(SetCurrentTab(1, targetTabId: target.runtimeId));
          if (closeTarget) {
            bloc.add(RemoveTab(target));
            await bloc.stream.firstWhere((s) => s.tabs.length == 2);
          } else {
            bloc.add(MoveTab(first, 2));
            await bloc.stream.firstWhere(
              (s) => identical(s.tabs.first, target),
            );
          }
          repository.release.complete();
          await pumpEventQueue();

          expect(bloc.state.currentTab, same(closeTarget ? first : target));
          expect(repository.loadCurrentTabIndex(), bloc.state.currentTabIndex);
        },
      );
    }
  });

  group('MoveTab', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('אינדקס שחורג מהרשימה מהודק במקום לזרוק', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final first = _createTextTab('ספר א', categoryId: 1);
      final second = _createTextTab('ספר ב', categoryId: 2);
      bloc.add(AddTab(first));
      bloc.add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      // הרצועה הצטמקה בין הריחוף לשחרור — האינדקס שחושב אז כבר אינו קיים.
      bloc.add(MoveTab(first, 5));
      await bloc.stream.firstWhere((s) => s.tabs.last == first);

      expect(bloc.state.tabs, [second, first]);
      expect(bloc.state.currentTabIndex, 1);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('MoveTab על כרטיסיה שאינה ברשימה אינו מחדיר אותה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final kept = _createTextTab('ספר א', categoryId: 1);
      final removed = _createTextTab('ספר ב', categoryId: 2);
      bloc.add(AddTab(kept));
      bloc.add(AddTab(removed));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(RemoveTab(removed));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);

      // ⚠️ ה-`dispose` של `removed` כבר מתוזמן; החדרה חוזרת שלה מכניסה
      // לרשימה כרטיסיה שעומדת להשתחרר.
      bloc.add(MoveTab(removed, 0));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(bloc.state.tabs, [kept]);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });

  group('כרטיסיית מפרשים ששרדה יורשת את טאב הספר', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test('סגירת טאב הספר אינה משחררת אותו מתחת לכרטיסיית המפרשים', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final book = _createTextTab('ספר א', categoryId: 1);
      final commentators = CommentatorsTab(sourceTab: book);

      bloc.add(AddTab(book));
      bloc.add(AddTab(commentators));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      bloc.add(RemoveTab(book));
      await bloc.stream.firstWhere((s) => s.tabs.length == 1);
      await _afterDeferredDispose();

      // רצועת הכרטיסיות קוראת את `sourceTab.currentTitle` דרך
      // `LiveTabTitleBuilder` — notifier משוחרר שם הוא מסך אדום.
      expect(book.bloc.isClosed, isFalse);
      expect(() => book.currentTitle.value, returnsNormally);

      // הבעלות עברה: שחרור כרטיסיית המפרשים משחרר גם את טאב הספר.
      commentators.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(book.bloc.isClosed, isTrue);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('טאב הספר נשאר חי עד סגירת כרטיסיית המפרשים האחרונה', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final book = _createTextTab('ספר א', categoryId: 1);
      final first = CommentatorsTab(sourceTab: book);
      final second = CommentatorsTab(sourceTab: book);

      bloc
        ..add(AddTab(book))
        ..add(AddTab(first))
        ..add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(RemoveTab(book));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      await _afterDeferredDispose();

      first.dispose();
      expect(book.bloc.isClosed, isFalse);
      expect(() => book.currentTitle.value, returnsNormally);

      second.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(book.bloc.isClosed, isTrue);

      await _closeBlocAndAllowDeferredDispose(bloc);
    });

    test('סגירת טאב PDF אינה משחררת אותו מתחת לכרטיסיית מפרשי PDF', () async {
      final bloc = _newBloc(_FakeTabsRepository());
      final book = _TrackedPdfBookTab(
        book: PdfBook(title: 'ספר PDF', path: 'a.pdf'),
        pageNumber: 1,
      );
      final first = PdfCommentatorsTab(sourceTab: book);
      final second = PdfCommentatorsTab(sourceTab: book);

      bloc
        ..add(AddTab(book))
        ..add(AddTab(first))
        ..add(AddTab(second));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      bloc.add(RemoveTab(book));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      await _afterDeferredDispose();

      expect(() => book.currentTitle.value, returnsNormally);
      first.dispose();
      expect(book.wasDisposed, isFalse);

      second.dispose();
      expect(book.wasDisposed, isTrue);
      await _closeBlocAndAllowDeferredDispose(bloc);
    });
  });
}
