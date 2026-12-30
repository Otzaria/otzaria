import 'dart:async';
import 'dart:io';

import 'package:otzaria/search/models/search_engine_types.dart';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/search/in_book_search_preferences.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_preferences.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_strategy.dart';
import 'package:otzaria/text_book/utils/reader_build_policy.dart';
import 'package:otzaria/text_book/utils/view_mode_preferences.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';

import '../../tzurat_hadaf/integrated_page_test_support.dart';

/// שורה שחורגת בוודאות מחלון הקישורים שנטען סביב תחילת הספר, ולכן מחייבת
/// שאילתה חדשה. נגזר מהקבועים כדי שכוונון החלון לא ישבור את הבדיקות.
const int _farLine =
    TextBookBloc.linkLookAheadLines + TextBookBloc.linksReloadThresholdLines;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TextBookBloc', () {
    setUp(() async {
      await Settings.init(cacheProvider: _MemoryCacheProvider());
    });

    test(
      'restored fixed page without a database falls back to columns',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'missing-fixed-daf-',
        );
        AppPaths.debugOverrideDataRootPath(root.path);
        addTearDown(() async {
          AppPaths.debugOverrideDataRootPath(null);
          await root.delete(recursive: true);
        });
        final bloc = TextBookBloc(
          repository: _FakeTextBookRepository(),
          initialState: TextBookInitial.named(
            TextBook(title: 'ברכות', categoryPath: 'תלמוד בבלי/סדר זרעים'),
            10,
            false,
            const [],
            showPageShapeView: true,
            showFixedPageView: true,
          ),
        );
        addTearDown(bloc.close);
        final loaded = bloc.stream.firstWhere((s) => s is TextBookLoaded);
        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        final state = await loaded as TextBookLoaded;
        expect(state.showFixedPageView, isFalse);
        expect(state.showPageShapeView, isTrue);
        expect(state.visibleIndices, [10]);
      },
    );

    test(
      'fallback uses the saved columns without resetting fixed-page preference',
      () async {
        final book = TextBook(
          title: 'ברכות',
          categoryPath: 'תלמוד בבלי/סדר זרעים',
        );
        final epoch = ValueNotifier(1);
        addTearDown(epoch.dispose);
        final bloc = TextBookBloc(
          repository: _FakeTextBookRepository(),
          initialState: TextBookInitial.named(book, 10, false, const []),
          readingNavigationEpoch: epoch,
        );
        addTearDown(bloc.close);
        final loaded = bloc.stream.firstWhere(
          (state) => state is TextBookLoaded,
        );
        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        final fixed = (await loaded as TextBookLoaded).copyWith(
          showFixedPageView: true,
          selectedTextForNote: 'טקסט מצורת הדף',
          selectedTextSectionIndex: 10,
        );
        bloc.emit(fixed);
        await FixedPagePreferences.save(book, true);
        await PageShapeSettingsManager.saveViewModePreference(book.title, true);
        final fallback = bloc.stream.firstWhere(
          (state) => state is TextBookLoaded && state.showPageShapeView,
        );
        bloc.add(const FallbackFromFixedPageView(0));
        await Future<void>.delayed(Duration.zero);
        expect((bloc.state as TextBookLoaded).showFixedPageView, isTrue);
        bloc.add(const FallbackFromFixedPageView(1));
        final state = await fallback as TextBookLoaded;
        expect(state.showFixedPageView, isFalse);
        expect(state.selectedTextForNote, isNull);
        expect(state.selectedTextSectionIndex, isNull);
        expect(FixedPagePreferences.get(book), isTrue);
      },
    );

    test('מעבר לצורת הדף ובחזרה מנקה את הבחירה של התצוגה הקודמת', () async {
      final book = TextBook(title: 'ספר');
      final bloc = TextBookBloc(
        repository: _FakeTextBookRepository(),
        initialState: TextBookInitial.named(book, 10, false, const []),
      );
      addTearDown(bloc.close);
      final loaded = bloc.stream.firstWhere((state) => state is TextBookLoaded);
      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: false,
        ),
      );
      final selected = (await loaded as TextBookLoaded).copyWith(
        showPageShapeView: false,
        selectedTextForNote: 'טקסט מהתצוגה הרגילה',
        selectedTextSectionIndex: 10,
      );
      for (final show in [true, false]) {
        bloc.emit(selected.copyWith(showPageShapeView: !show));
        final switched = bloc.stream.firstWhere(
          (state) => state is TextBookLoaded && state.showPageShapeView == show,
        );
        bloc.add(TogglePageShapeView(show, remember: false));
        final state = await switched as TextBookLoaded;
        expect(state.selectedTextForNote, isNull);
        expect(state.selectedTextSectionIndex, isNull);
      }
    });

    testWidgets(
      'missing page data offers a temporary exit without changing preferences',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync('missing-fixed-page');
        addTearDown(() => dir.deleteSync(recursive: true));
        final book = TextBook(
          title: 'שבת',
          categoryPath: 'תלמוד בבלי/סדר מועד',
        );
        final bloc = TextBookBloc(
          repository: _FakeTextBookRepository(),
          initialState: TextBookInitial.named(book, 10, false, const []),
        );
        final tab = TextBookTab(book: book, index: 10, blocOverride: bloc);
        addTearDown(tab.dispose);
        bloc.emit(
          TextBookLoaded.initial(
            book: book,
            index: 10,
            showLeftPane: false,
            splitView: false,
          ).copyWith(showFixedPageView: true),
        );
        await FixedPagePreferences.save(book, true);
        await PageShapeSettingsManager.saveViewModePreference(book.title, true);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BlocBuilder<TextBookBloc, TextBookState>(
                bloc: bloc,
                builder: (context, state) =>
                    state is TextBookLoaded && state.showFixedPageView
                    ? TalmudDafBookView(
                        dbPath: '${dir.path}/missing.db',
                        book: book,
                        textIndex: 10,
                        lineCount: state.content.length,
                        tab: tab,
                      )
                    : const SizedBox(),
              ),
            ),
          ),
        );
        final back = find.text('חזרה לטקסט');
        for (var i = 0; i < 10 && back.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump();
        }
        expect(find.text('נתוני צורת הדף אינם מותקנים'), findsOneWidget);
        await tester.tap(back);
        await tester.pumpAndSettle();
        expect((bloc.state as TextBookLoaded).showFixedPageView, isFalse);
        expect(FixedPagePreferences.get(book), isTrue);
        expect(
          PageShapeSettingsManager.getViewModePreference(book.title),
          isTrue,
        );
      },
    );

    Future<TextBookBloc> loadedBloc(TextBook book, {bool fixed = false}) async {
      final bloc = TextBookBloc(
        repository: _FakeTextBookRepository(),
        initialState: TextBookInitial.named(book, 10, false, const []),
      );
      addTearDown(bloc.close);
      final loaded = bloc.stream.firstWhere((s) => s is TextBookLoaded);
      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: true,
          removeNikud: false,
          loadCommentators: false,
        ),
      );
      final state = await loaded as TextBookLoaded;
      if (fixed) bloc.emit(state.copyWith(showFixedPageView: true));
      return bloc;
    }

    test(
      'leaving fixed page without remember keeps the saved preference',
      () async {
        final book = TextBook(
          title: 'שבת',
          categoryPath: 'תלמוד בבלי, סדר מועד',
        );
        final bloc = await loadedBloc(book, fixed: true);
        await FixedPagePreferences.save(book, true);
        addTearDown(() => FixedPagePreferences.save(book, false));
        ViewModePreferences.rememberKind(book, ReaderViewKind.fixedPage);
        final left = bloc.stream.firstWhere(
          (s) => s is TextBookLoaded && !s.showFixedPageView,
        );
        bloc.add(const ToggleFixedPageView(false, remember: false));
        await left;
        await Future<void>.delayed(Duration.zero);
        expect(FixedPagePreferences.get(book), isTrue);
        expect(ViewModePreferences.kindOf(book), ReaderViewKind.fixedPage);
      },
    );

    test(
      'commentary position is saved for the folder, not as the global default',
      () async {
        final book = TextBook(
          title: 'שבת',
          categoryPath: 'תלמוד בבלי, סדר מועד',
        );
        await Settings.setValue<bool>('key-splited-view', true);
        final bloc = await loadedBloc(book);
        ViewModePreferences.rememberKind(book, ReaderViewKind.columns);
        bloc.add(const ToggleSplitView(false));
        await bloc.stream.firstWhere(
          (s) => s is TextBookLoaded && !s.showSplitView,
        );
        bloc.add(const ToggleSplitView(true, remember: false));
        await bloc.stream.firstWhere(
          (s) => s is TextBookLoaded && s.showSplitView,
        );
        await Future<void>.delayed(Duration.zero);
        expect(ViewModePreferences.splitViewOf(book), isFalse);
        // מיקום המפרשים אינו מבטל את בחירת הטורים של הקבוצה.
        expect(ViewModePreferences.kindOf(book), ReaderViewKind.columns);
        expect(Settings.getValue<bool>('key-splited-view'), isTrue);
      },
    );

    test(
      'commentary group takes precedence over the legacy book setting',
      () async {
        final root = await Directory.systemTemp.createTemp('reader-position-');
        AppPaths.debugOverrideDataRootPath(root.path);
        addTearDown(() async {
          AppPaths.debugOverrideDataRootPath(null);
          await root.delete(recursive: true);
        });
        await Settings.setValue<bool>(
          SettingsRepository.keyEnablePerBookSettings,
          true,
        );
        final book = TextBook(
          title: 'ספר בדיקה',
          categoryPath: 'תלמוד בבלי, סדר מועד',
        );
        await TextBookPerBookSettings.mutate(
          book,
          (_) => TextBookPerBookSettings(commentatorsBelow: true),
        );

        final before = await loadedBloc(book);
        expect((before.state as TextBookLoaded).showSplitView, isFalse);

        ViewModePreferences.rememberPosition(book, beside: true);
        final after = await loadedBloc(book);
        expect((after.state as TextBookLoaded).showSplitView, isTrue);
      },
    );

    test(
      'the first opening restores view preferences without the group cache',
      () async {
        final fixture = IntegratedPageFixture();
        addTearDown(() async {
          await TalmudDafAvailability.waitForReads();
          TalmudDafAvailability.invalidate();
          fixture.close();
        });
        fixture.edition(
          'grouped',
          volume: 'א',
          presentation: {
            'group': {'id': 'restored', 'title': 'קבוצה משוחזרת', 'order': 1},
          },
        );
        await Settings.setValue<String>(
          SettingsRepository.keyDbEffectivePath,
          fixture.path,
        );
        await Settings.setValue<String>(
          'reader-view-mode:kind:group:restored',
          'columns',
        );
        await Settings.setValue<String>(
          'reader-view-mode:position:group:restored',
          'below',
        );
        TalmudDafAvailability.invalidate();

        final source = integratedTestSources.first;
        final book = TextBook(
          id: source.$1,
          title: source.$2,
          categoryPath: 'מדף',
        );
        final normal = TextBookTab(book: book, index: 0);
        final explicit = TextBookTab.fromJson({
          ...normal.toJson(),
          'showPageShapeView': false,
          'showFixedPageView': false,
          'splitedView': true,
        });
        addTearDown(normal.dispose);
        addTearDown(explicit.dispose);
        expect(TalmudDafAvailability.groupIdOf(book), isNull);
        expect(
          (normal.blocState as TextBookInitial).showPageShapeView,
          isFalse,
        );
        for (final (tab, opensInColumns) in [
          (normal, true),
          (explicit, false),
        ]) {
          final initial = tab.blocState as TextBookInitial;
          final bloc = TextBookBloc(
            repository: _FakeTextBookRepository(),
            initialState: initial,
          );
          addTearDown(bloc.close);
          final loaded = bloc.stream.firstWhere(
            (state) => state is TextBookLoaded,
          );
          bloc.add(
            LoadContent(
              fontSize: 20,
              showSplitView: initial.splitedView,
              removeNikud: false,
              loadCommentators: false,
            ),
          );
          final state = await loaded as TextBookLoaded;
          expect(state.showPageShapeView, opensInColumns);
          expect(state.showSplitView, !opensInColumns);
        }
      },
    );

    group('searchWholeWord נזרע מההעדפה', () {
      tearDown(() => InBookSearchPreferences.saveWholeWord(false));

      Future<TextBookLoaded> loadState({
        required SearchMatchPolicy matchPolicy,
      }) async {
        final bloc = _createBloc(
          repository: _FakeTextBookRepository(),
          showPageShapeView: false,
          matchPolicy: matchPolicy,
        );
        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'TextBookLoaded',
        );
        final state = bloc.state as TextBookLoaded;
        await bloc.close();
        return state;
      }

      test('העדפה כבויה — הדגשה חלקית כבר בטעינה', () async {
        await InBookSearchPreferences.saveWholeWord(false);
        final state = await loadState(
          matchPolicy: SearchMatchPolicy.standard,
        );
        expect(state.searchWholeWord, isFalse);
      });

      test('העדפה דלוקה — מילים שלמות', () async {
        await InBookSearchPreferences.saveWholeWord(true);
        final state = await loadState(
          matchPolicy: SearchMatchPolicy.standard,
        );
        expect(state.searchWholeWord, isTrue);
      });

      test('מסלול המנוע מתעלם מההעדפה', () async {
        await InBookSearchPreferences.saveWholeWord(false);
        final state = await loadState(
          matchPolicy: const SearchMatchPolicy(
            wordMatchMode: WordMatchMode.anyWord,
          ),
        );
        expect(state.searchWholeWord, isTrue);
      });
    });

    test(
      'קורא מובנה שנוצר אחרי קריאה בתוסף מתחיל במיקום הכרטיסייה המעודכן',
      () async {
        final bloc = _createBloc(
          repository: _FakeTextBookRepository(),
          showPageShapeView: false,
          initialIndex: 0,
        );
        addTearDown(bloc.close);
        bloc.add(
          const LoadContent(
            startIndex: 25,
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'TextBookLoaded',
        );
        expect((bloc.state as TextBookLoaded).visibleIndices.first, 25);
        bloc.add(
          const LoadContent(
            startIndex: 2,
            preserveState: true,
            fontSize: 22,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () =>
              bloc.state is TextBookLoaded &&
              (bloc.state as TextBookLoaded).fontSize == 22,
          description: 'font reload',
        );
        expect((bloc.state as TextBookLoaded).visibleIndices.first, 25);
      },
    );

    test('במפרשים למטה טוען קישורים מיד עבור הטווח הגלוי', () async {
      final repository = _FakeTextBookRepository();
      final bloc = _createBloc(
        repository: repository,
        showPageShapeView: false,
      );

      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: false,
        ),
      );

      await _waitFor(
        () => repository.getBookLinksInRangeCalls >= 1,
        description: 'getBookLinksInRangeCalls >= 1',
      );

      expect(repository.getBookLinksInRangeCalls, 1);
      expect(repository.lastStartIndex, 0);
      expect(repository.lastEndIndex, 10 + TextBookBloc.linkLookAheadLines);
      expect(repository.lastTargetBookTitles, isEmpty);

      await bloc.close();
    });

    test(
      'במפרשים למטה טעינת הקישורים הראשונית אינה מסננת קישורים רגילים',
      () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );

        await _waitFor(
          () => repository.getBookLinksInRangeCalls >= 1,
          description: 'getBookLinksInRangeCalls >= 1',
        );

        expect(repository.getBookLinksInRangeCalls, 1);
        expect(repository.lastTargetBookTitles, isEmpty);

        await bloc.close();
      },
    );

    test('preview נשמר עם padding כדי לשמור אינדקסים אבסולוטיים', () {
      final lines = TextBookBloc.buildPreviewLinesForTesting(
        'שורה 11\nשורה 12\nשורה 13',
        11,
      );

      expect(lines.length, 14);
      expect(lines[0], '');
      expect(lines[10], '');
      expect(lines[11], 'שורה 11');
      expect(lines[13], 'שורה 13');
    });

    test('Markdown נטען כתוכן מומר מלא בלי טווח או preview גולמי', () async {
      final repository = _FakeTextBookRepository();
      var previewCalls = 0;
      final bloc = _createBloc(
        repository: repository,
        showPageShapeView: false,
        book: TextBook(title: 'ספר Markdown', fileType: 'md'),
        quickPreviewLoader:
            (
              title,
              currentLine, {
              categoryId,
              fileType,
              preferSource = BookSource.official,
            }) async {
              previewCalls++;
              return 'מקור גולמי';
            },
      );

      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: false,
        ),
      );
      await _waitFor(() => bloc.state is TextBookLoaded);

      expect(repository.getBookContentCalls, 1);
      expect(repository.getBookContentRangeCalls, 0);
      expect(previewCalls, 0);
      expect((bloc.state as TextBookLoaded).content, hasLength(40));
      expect((bloc.state as TextBookLoaded).content.first, 'שורה 0');
      await bloc.close();
    });

    test('קובץ Markdown מזוהה לפי הנתיב גם אם fileType מיושן', () async {
      final repository = _FakeTextBookRepository();
      final bloc = _createBloc(
        repository: repository,
        showPageShapeView: false,
        book: TextBook(
          title: 'ספר Markdown ישן',
          fileType: 'txt',
          filePath: r'C:\books\legacy.md',
        ),
      );

      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: false,
        ),
      );
      await _waitFor(() => bloc.state is TextBookLoaded);

      expect(repository.getBookContentCalls, 1);
      expect(repository.getBookContentRangeCalls, 0);
      await bloc.close();
    });

    test('Markdown בונה תוכן עניינים מאותו HTML שמוצג', () async {
      final repository = _MarkdownTocRepository();
      final bloc = _createBloc(
        repository: repository,
        showPageShapeView: false,
        book: TextBook(title: 'ספר Markdown', fileType: 'md'),
      );

      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: false,
        ),
      );
      await _waitFor(() => bloc.state is TextBookLoaded);

      final toc = (bloc.state as TextBookLoaded).tableOfContents;
      expect(toc.map((entry) => entry.index), [1, 4]);
      expect(toc.map((entry) => entry.text), ['כותרת ראשונה', 'כותרת שנייה']);
      await bloc.close();
    });

    test('החלפת תוכן רקע מלא שומרת את תוכן העניינים של הספר', () async {
      final bloc = _createBloc(
        repository: _FakeTextBookRepository(),
        showPageShapeView: false,
        book: TextBook(title: 'ספר מיושן', fileType: 'txt'),
      );
      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: false,
        ),
      );
      await _waitFor(() => bloc.state is TextBookLoaded);

      final initialToc = (bloc.state as TextBookLoaded).tableOfContents;

      bloc.add(
        const ApplyFullBookContent(
          bookTitle: 'ספר מיושן',
          content: [
            '<h1 id="first">ראשון</h1>',
            '<p>תוכן</p>',
            '<h2 id="second">שני</h2>',
          ],
        ),
      );
      final toc = (bloc.state as TextBookLoaded).tableOfContents;
      expect(toc, initialToc);
      await bloc.close();
    });

    test('טווחי תוכן טעונים נשמרים כרשימת טווחים ממוזגת ללא הנחת רציפות', () {
      final merged = TextBookBloc.mergeLoadedContentRanges(
        const [
          (startLine: 0, endLine: 100),
          (startLine: 500, endLine: 700),
        ],
        startLine: 101,
        endLine: 180,
      );

      expect(merged, const [
        (startLine: 0, endLine: 180),
        (startLine: 500, endLine: 700),
      ]);
    });

    test('בדיקת sufficiency לא מחליקה על חור באמצע הטווח', () {
      const loadedRanges = [
        (startLine: 0, endLine: 180),
        (startLine: 500, endLine: 700),
      ];

      expect(
        TextBookBloc.isContentWindowSufficient(
          loadedRanges: loadedRanges,
          startLine: 300,
          endLine: 340,
          reloadThresholdLines: 60,
        ),
        isFalse,
      );

      expect(
        TextBookBloc.isContentWindowSufficient(
          loadedRanges: loadedRanges,
          startLine: 560,
          endLine: 600,
          reloadThresholdLines: 40,
        ),
        isTrue,
      );
    });

    test('warming בוחר קודם הרחבה קדימה סביב ה-viewport', () {
      expect(
        TextBookBloc.nextWarmContentStartNearViewportForTesting(
          loadedRanges: const [
            (startLine: 4920, endLine: 5180),
          ],
          totalLines: 12000,
          visibleIndices: const [5000, 5001, 5002],
          chunkLines: 640,
        ),
        5181,
      );
    });

    test('warming חוזר אחורה רק אחרי שההמשך קדימה כבר כוסה', () {
      expect(
        TextBookBloc.nextWarmContentStartNearViewportForTesting(
          loadedRanges: const [
            (startLine: 4920, endLine: 11999),
          ],
          totalLines: 12000,
          visibleIndices: const [5000, 5001, 5002],
          chunkLines: 640,
        ),
        4280,
      );
    });

    test('warming נופל חזרה לחור הראשון אם ה-viewport לא חופף לטווח טעון', () {
      expect(
        TextBookBloc.nextWarmContentStartNearViewportForTesting(
          loadedRanges: const [
            (startLine: 1000, endLine: 1200),
            (startLine: 5000, endLine: 5200),
          ],
          totalLines: 8000,
          visibleIndices: const [3000, 3001],
          chunkLines: 640,
        ),
        0,
      );
    });

    test(
      'LoadContent משתמש ב-categoryId וב-fileType במסלול quick preview',
      () async {
        final repository = _EmptyContentTextBookRepository();
        final quickPreviewCalls =
            <
              ({
                String title,
                int currentLine,
                int? categoryId,
                String? fileType,
                BookSource preferSource,
              })
            >[];

        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
          // ספר אישי בשם זהה לספר רשמי: בלי preferSource ה-quick preview
          // היה מאתר את הספר הרשמי לפי שם בלבד מ-seforim.db.
          book: TextBook(
            title: 'ספר כפול',
            categoryId: 42,
            fileType: 'txt',
            source: BookSource.user,
          ),
          quickPreviewLoader:
              (
                String title,
                int currentLine, {
                int? categoryId,
                String? fileType,
                BookSource preferSource = BookSource.official,
              }) async {
                quickPreviewCalls.add((
                  title: title,
                  currentLine: currentLine,
                  categoryId: categoryId,
                  fileType: fileType,
                  preferSource: preferSource,
                ));

                if (categoryId == 42 && fileType == 'txt') {
                  return 'תוכן תצוגה מקדימה נכון';
                }

                return 'תוכן שגוי';
              },
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );

        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'TextBookLoaded',
        );

        expect(quickPreviewCalls, hasLength(1));
        expect(quickPreviewCalls.single.title, 'ספר כפול');
        expect(quickPreviewCalls.single.currentLine, 10);
        expect(quickPreviewCalls.single.categoryId, 42);
        expect(quickPreviewCalls.single.fileType, 'txt');
        expect(quickPreviewCalls.single.preferSource, BookSource.user);

        final state = bloc.state;
        expect(state, isA<TextBookLoaded>());
        expect(
          (state as TextBookLoaded).content.contains('תוכן תצוגה מקדימה נכון'),
          isTrue,
        );

        await bloc.close();
      },
    );

    test(
      'בצורת הדף מתעלם מעדכון visibleIndices שגוי לפני יישור הגלילה הראשוני',
      () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: true,
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );

        await _waitFor(
          () =>
              bloc.state is TextBookLoaded &&
              repository.getBookLinksInRangeCalls >= 1,
          description: 'טעינת תוכן וקישורים בצורת הדף',
        );

        expect(repository.getBookLinksInRangeCalls, 1);
        expect((bloc.state as TextBookLoaded).visibleIndices, const [10]);

        bloc.add(const UpdateVisibleIndecies([0, 1, 2, 3]));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(repository.getBookLinksInRangeCalls, 1);
        expect((bloc.state as TextBookLoaded).visibleIndices, const [10]);

        bloc.add(const UpdateVisibleIndecies([10, 11, 12]));
        await _waitFor(() {
          final state = bloc.state;
          return state is TextBookLoaded &&
              state.visibleIndices.length == 3 &&
              state.visibleIndices.first == 10 &&
              state.visibleIndices.last == 12;
        }, description: 'עדכון visibleIndices תקין');
        expect((bloc.state as TextBookLoaded).visibleIndices, const [
          10,
          11,
          12,
        ]);

        await bloc.close();
      },
    );

    test(
      'מסווג raw positions שגויים ככאלה שיש להתעלם מהם בזמן היישור הראשוני',
      () {
        final classification =
            TextBookBloc.classifyRawPositionsDuringInitialPageShapeVisibleSyncForTesting(
              awaitingInitialPageShapeVisibleSync: true,
              showPageShapeView: true,
              currentVisibleIndices: const [1360],
              selectedIndex: null,
              nextVisibleIndices: const [0, 1, 2, 3],
            );

        expect(classification.shouldIgnore, isTrue);
        expect(classification.shouldDispatchImmediately, isFalse);
      },
    );

    test(
      'מסווג raw positions מיושרים ככאלה שיש לשלוח מייד בזמן היישור הראשוני',
      () {
        final classification =
            TextBookBloc.classifyRawPositionsDuringInitialPageShapeVisibleSyncForTesting(
              awaitingInitialPageShapeVisibleSync: true,
              showPageShapeView: true,
              currentVisibleIndices: const [1360],
              selectedIndex: null,
              nextVisibleIndices: const [1360, 1361, 1362, 1363],
            );

        expect(classification.shouldIgnore, isFalse);
        expect(classification.shouldDispatchImmediately, isTrue);
      },
    );

    test(
      'מסווג קפיצה אמיתית מתחילת הספר כעדכון גלוי ולא כתקלה ראשונית',
      () {
        final classification =
            TextBookBloc.classifyRawPositionsDuringInitialPageShapeVisibleSyncForTesting(
              awaitingInitialPageShapeVisibleSync: true,
              showPageShapeView: true,
              currentVisibleIndices: const [0],
              selectedIndex: null,
              nextVisibleIndices: const [84, 85, 86],
            );

        expect(classification.shouldIgnore, isFalse);
        expect(classification.shouldDispatchImmediately, isTrue);
      },
    );

    test(
      'בצורת הדף מקבל דיווח גלילה אמיתי מסימן רחוק גם אם state התחיל בתחילת הספר',
      () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: true,
          initialIndex: 0,
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );

        await _waitFor(
          () => repository.getBookLinksInRangeCalls >= 1,
          description: 'getBookLinksInRangeCalls >= 1',
        );

        expect((bloc.state as TextBookLoaded).visibleIndices, const [0]);
        expect(repository.lastStartIndex, 0);

        bloc.add(UpdateVisibleIndecies([_farLine, _farLine + 1, _farLine + 2]));

        await _waitFor(
          () => repository.getBookLinksInRangeCalls >= 2,
          description: 'getBookLinksInRangeCalls >= 2',
        );

        expect(
          (bloc.state as TextBookLoaded).visibleIndices,
          [_farLine, _farLine + 1, _farLine + 2],
        );
        expect(
          repository.lastStartIndex,
          _farLine - TextBookBloc.linkLookBehindLines,
        );
        expect(
          repository.lastEndIndex,
          _farLine + 2 + TextBookBloc.linkLookAheadLines,
        );

        await bloc.close();
      },
    );

    test(
      'בצורת הדף ApplyMarkHighlight טוען קישורים לחלון היעד גם כשה-controller לא מחובר',
      () async {
        // רגרסיה: קישור deep-link לטאב ברקע נבלע ב-position listener (הגלילה
        // מדולגת כי ה-controller לא מחובר), ואז חלוניות המפרשים נשארו על החלון
        // הקודם. הטעינה הישירה של קישורי היעד מבטיחה סנכרון נכון.
        final repository = _FakeTextBookRepository();
        final lines = LineScrollController();
        addTearDown(lines.dispose);
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: true,
          initialIndex: 10,
          readingPosition: lines.position,
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );

        await _waitFor(
          () => repository.getBookLinksInRangeCalls >= 1,
          description: 'getBookLinksInRangeCalls >= 1',
        );

        bloc.add(const ApplyMarkHighlight(permanentHighlightLine: 1801));
        // הקורא אינו מחובר: היעד ממתין, אבל המיקום מתעדכן מיד.
        unawaited(lines.scrollToLine(1801));

        await _waitFor(
          () => repository.getBookLinksInRangeCalls >= 2,
          description: 'getBookLinksInRangeCalls >= 2',
        );

        expect(
          repository.lastStartIndex,
          1801 - TextBookBloc.linkLookBehindLines,
        );
        expect(
          repository.lastEndIndex,
          1801 + TextBookBloc.linkLookAheadLines,
        );

        await bloc.close();
      },
    );

    test('בצורת הדף טוען קישורים רק למפרשים שנבחרו בחלוניות', () async {
      final repository = _FakeTextBookRepository();
      await PageShapeSettingsManager.saveConfiguration(
        'בראשית',
        {
          'left': 'אבן עזרא על בראשית',
          'right': 'תרגום אונקלוס על בראשית',
          'bottom': 'אברבנאל על תורה',
          'bottomRight': 'בעל הטורים על בראשית',
        },
        columnVisibility: const {
          'left': true,
          'right': true,
          'bottom': true,
        },
      );

      final bloc = _createBloc(
        repository: repository,
        showPageShapeView: true,
      );

      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: false,
        ),
      );

      await _waitFor(
        () => bloc.state is TextBookLoaded,
        description: 'initial load',
      );

      bloc.add(
        const UpdateAvailableCommentators(
          [
            'אבן עזרא על בראשית',
            'תרגום אונקלוס על בראשית',
            'אברבנאל על תורה',
            'בעל הטורים על בראשית',
            'כלי יקר על בראשית',
            'רש"י על בראשית',
          ],
          [],
        ),
      );

      await _waitFor(
        () => repository.lastTargetBookTitles?.isNotEmpty == true,
        description: 'page-shape links load',
      );

      expect(
        repository.lastTargetBookTitles,
        unorderedEquals(const [
          'אבן עזרא על בראשית',
          'תרגום אונקלוס על בראשית',
          'אברבנאל על תורה',
          'בעל הטורים על בראשית',
        ]),
      );

      await bloc.close();
    });

    test('בצורת הדף גלילה שומרת גם את מפרשי חלונית הצד (issue #906)', () async {
      final repository = _FakeTextBookRepository();
      await PageShapeSettingsManager.saveConfiguration(
        'בראשית',
        {
          'left': 'אבן עזרא על בראשית',
          'right': null,
          'bottom': null,
          'bottomRight': null,
        },
      );

      final bloc = _createBloc(
        repository: repository,
        showPageShapeView: true,
        commentators: const ['כלי יקר על בראשית'],
      );

      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: false,
        ),
      );

      await _waitFor(
        () => bloc.state is TextBookLoaded,
        description: 'initial load',
      );

      bloc.add(
        const UpdateAvailableCommentators(
          ['אבן עזרא על בראשית', 'כלי יקר על בראשית'],
          [],
        ),
      );

      await _waitFor(
        () => repository.lastTargetBookTitles?.isNotEmpty == true,
        description: 'page-shape links load',
      );

      bloc.add(
        const UpdateVisibleIndecies([_farLine, _farLine + 1, _farLine + 2]),
      );

      await _waitFor(
        () =>
            (bloc.state as TextBookLoaded).visibleIndices.first == _farLine &&
            repository.lastStartIndex ==
                _farLine - TextBookBloc.linkLookBehindLines,
        description: 'links reload after scroll',
      );

      expect(
        repository.lastTargetBookTitles,
        unorderedEquals(const [
          'אבן עזרא על בראשית',
          'כלי יקר על בראשית',
        ]),
      );

      await bloc.close();
    });

    test('בצורת הדף רענון קישורים מכבד הגדרות טורים לפי שולחן עבודה', () async {
      final repository = _FakeTextBookRepository();
      const pageShapeConfig = {
        'left': 'אבן עזרא על בראשית',
        'right': 'תרגום אונקלוס על בראשית',
        'bottom': 'אברבנאל על תורה',
        'bottomRight': 'בעל הטורים על בראשית',
      };
      await PageShapeSettingsManager.saveConfiguration(
        'בראשית',
        pageShapeConfig,
      );
      await PageShapeSettingsManager.saveConfiguration(
        'בראשית',
        pageShapeConfig,
        saveToWorkspaceId: 'workspace-1',
        columnVisibility: const {
          'left': true,
          'right': false,
          'bottom': false,
          'bottomRight': false,
        },
      );
      await PageShapeSettingsManager.saveConfiguration(
        'בראשית',
        pageShapeConfig,
        saveToWorkspaceId: 'workspace-2',
        columnVisibility: const {
          'left': false,
          'right': true,
          'bottom': false,
          'bottomRight': false,
        },
      );

      final bloc = _createBloc(
        repository: repository,
        showPageShapeView: true,
      );

      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: false,
        ),
      );

      await _waitFor(
        () => bloc.state is TextBookLoaded,
        description: 'initial load',
      );

      bloc.add(
        const UpdateAvailableCommentators(
          [
            'אבן עזרא על בראשית',
            'תרגום אונקלוס על בראשית',
            'אברבנאל על תורה',
            'בעל הטורים על בראשית',
          ],
          [],
        ),
      );

      await _waitFor(
        () => repository.lastTargetBookTitles?.isNotEmpty == true,
        description: 'initial links load',
      );

      bloc.add(
        const RefreshLinksForCurrentWindow(
          reason: 'workspace-1',
          workspaceId: 'workspace-1',
        ),
      );
      await _waitFor(
        () => repository.lastTargetBookTitles?.length == 1,
        description: 'workspace-1 links reload',
      );
      expect(repository.lastTargetBookTitles, ['אבן עזרא על בראשית']);

      bloc.add(
        const RefreshLinksForCurrentWindow(
          reason: 'workspace-2',
          workspaceId: 'workspace-2',
        ),
      );
      await _waitFor(
        () =>
            repository.lastTargetBookTitles?.length == 1 &&
            repository.lastTargetBookTitles?.first == 'תרגום אונקלוס על בראשית',
        description: 'workspace-2 links reload',
      );
      expect(repository.lastTargetBookTitles, ['תרגום אונקלוס על בראשית']);

      await bloc.close();
    });

    test('במצב מפוצל טוען קישורים רק למפרשים הפעילים', () async {
      final repository = _FakeTextBookRepository();
      final bloc = _createBloc(
        repository: repository,
        showPageShapeView: false,
        commentators: const [
          'רש"י על בראשית',
          'אבן עזרא על בראשית',
        ],
      );

      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: true,
          removeNikud: false,
          loadCommentators: false,
        ),
      );

      await _waitFor(
        () => repository.lastTargetBookTitles != null,
        description: 'טעינת קישורים',
      );

      expect(
        repository.lastTargetBookTitles,
        [
          'אבן עזרא על בראשית',
          'רש"י על בראשית',
        ],
      );

      await bloc.close();
    });

    test('במפרשים למטה גלילה טוענת מחדש קישורים גם כשהחלונית סגורה', () async {
      final repository = _FakeTextBookRepository();
      final bloc = _createBloc(
        repository: repository,
        showPageShapeView: false,
        commentators: const ['רש"י על בראשית'],
      );

      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: false,
        ),
      );

      await _waitFor(
        () => repository.getBookLinksInRangeCalls >= 1,
        description: 'טעינה ראשונה',
      );
      expect(repository.getBookLinksInRangeCalls, 1);

      // חורג מחלון הקישורים שכבר נטען, אחרת הגלילה נענית ממנו בלי שאילתה.
      bloc.add(UpdateVisibleIndecies([_farLine, _farLine + 1, _farLine + 2]));
      await _waitFor(
        () => repository.getBookLinksInRangeCalls >= 2,
        description: 'טעינה מחדש בגלילה',
      );

      expect(repository.getBookLinksInRangeCalls, 2);

      await bloc.close();
    });

    test(
      'במפרשים למטה בחירה חוזרת של אותה שורה לא טוענת מחדש כשהחלון כבר מכוסה',
      () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
          commentators: const ['רש"י על בראשית'],
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );

        await _waitFor(
          () => repository.getBookLinksInRangeCalls >= 1,
          description: 'טעינה ראשונה',
        );
        expect(repository.getBookLinksInRangeCalls, 1);

        bloc.add(const UpdateSelectedIndex(12));
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(repository.getBookLinksInRangeCalls, 1);

        bloc.add(const UpdateSelectedIndex(12));
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(repository.getBookLinksInRangeCalls, 1);

        await bloc.close();
      },
    );

    test(
      'חיפוש ראשוני יוצר בקשת אתחול וטעינה חוזרת אינה מחדשת אותה',
      () async {
        final bloc = _createBloc(
          repository: _FakeTextBookRepository(),
          showPageShapeView: false,
          initialIndex: 12,
          searchText: 'מקור',
        );
        addTearDown(bloc.close);
        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: true,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'initial search load',
        );
        final initial = bloc.state as TextBookLoaded;
        expect(initial.searchResultNavigation!.line, 12);
        expect(initial.searchResultNavigation!.isInitial, isTrue);
        bloc.add(const UpdateSelectedIndex(5));
        await _waitFor(
          () => (bloc.state as TextBookLoaded).selectedIndex == 5,
          description: 'cancel initial request',
        );
        expect((bloc.state as TextBookLoaded).searchResultNavigation, isNull);
        bloc.add(
          const LoadContent(
            fontSize: 22,
            showSplitView: true,
            removeNikud: false,
            loadCommentators: false,
            preserveState: true,
          ),
        );
        await _waitFor(
          () =>
              bloc.state is TextBookLoaded &&
              (bloc.state as TextBookLoaded).fontSize == 22,
          description: 'reload',
        );
        expect((bloc.state as TextBookLoaded).searchResultNavigation, isNull);
      },
    );

    group('מקור השאילתה בחיפוש בספר', () {
      late TextBookBloc bloc;

      TextBookLoaded loaded() => bloc.state as TextBookLoaded;

      setUp(() async {
        bloc = _createBloc(
          repository: _FakeTextBookRepository(),
          showPageShapeView: false,
        );
        addTearDown(bloc.close);
        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(() => bloc.state is TextBookLoaded, description: 'load');
      });

      test('רענון הגדרות תצוגה שומר את מקור השאילתה מהחלונית', () async {
        final source = Object();
        bloc.add(UpdateSearchText('ד', textSource: source));
        await _waitFor(() => loaded().searchText == 'ד', description: 'query');
        bloc.add(
          const LoadContent(
            fontSize: 22,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
            preserveState: true,
          ),
        );
        await _waitFor(() => loaded().fontSize == 22, description: 'reload');
        expect(loaded().searchText, 'ד');
        expect(loaded().searchTextSource, same(source));
      });

      test('אותה שאילתה חיצונית מפורסמת מחדש לחלונית', () async {
        const query = UpdateSearchText('אב');
        bloc.add(query);
        await _waitFor(() => loaded().searchText == 'אב', description: 'query');
        final first = loaded();

        bloc.add(query);
        await Future<void>.delayed(Duration.zero);

        expect(loaded().searchText, first.searchText);
        expect(loaded().searchTextSource, isNot(same(first.searchTextSource)));
        expect(shouldRebuildReader(first, loaded()), isTrue);
      });
    });

    test('ניווט חיפוש מפורש נפרד מבחירת שורה ומתבטל בשינוי החיפוש', () async {
      final bloc = _createBloc(
        repository: _FakeTextBookRepository(),
        showPageShapeView: false,
      );
      addTearDown(bloc.close);
      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: true,
          removeNikud: false,
          loadCommentators: false,
        ),
      );
      await _waitFor(() => bloc.state is TextBookLoaded, description: 'load');
      TextBookLoaded loaded() => bloc.state as TextBookLoaded;
      expect(loaded().searchResultNavigation, isNull);
      bloc.add(const SelectSearchResult(12));
      await _waitFor(
        () => loaded().searchResultNavigation != null,
        description: 'first result',
      );
      final first = loaded().searchResultNavigation!;
      expect(first.line, 12);
      expect(first.isInitial, isFalse);
      expect(loaded().selectedIndex, 12);
      expect(loaded().selectedIndices, {12});
      bloc.add(const SelectSearchResult(12));
      await _waitFor(
        () => loaded().searchResultNavigation!.requestId > first.requestId,
        description: 'same result',
      );
      expect(loaded().searchResultNavigation!.requestId, first.requestId + 1);
      bloc.add(const UpdateSelectedIndex(5));
      await _waitFor(
        () => loaded().selectedIndex == 5,
        description: 'manual selection',
      );
      expect(loaded().searchResultNavigation, isNull);
      bloc.add(const SelectSearchResult(12));
      await _waitFor(
        () => loaded().searchResultNavigation != null,
        description: 'new result',
      );
      bloc.add(const UpdateSearchText('מקור'));
      await _waitFor(
        () => loaded().searchText == 'מקור',
        description: 'new query',
      );
      expect(loaded().searchResultNavigation, isNull);
      bloc.add(const SelectSearchResult(12));
      await _waitFor(
        () => loaded().searchResultNavigation != null,
        description: 'new selection',
      );
      bloc.add(const UpdateSearchText('מקור', searchDistance: 1));
      await _waitFor(
        () => loaded().searchDistance == 1,
        description: 'new parameters',
      );
      expect(loaded().searchResultNavigation, isNull);
    });

    test(
      'Ctrl+בחירה (additive) צובר ומסיר קטעים מ-selectedIndices',
      () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
          commentators: const ['רש"י על בראשית'],
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'initial load',
        );
        TextBookLoaded loaded() => bloc.state as TextBookLoaded;

        bloc.add(const UpdateSelectedIndex(12));
        await _waitFor(
          () => bloc.state is TextBookLoaded && loaded().selectedIndex == 12,
          description: 'select 12',
        );
        expect(loaded().selectedIndices, {12});

        // הוספת קטע שני בלחיצת Ctrl
        bloc.add(const UpdateSelectedIndex(20, additive: true));
        await _waitFor(
          () => loaded().selectedIndices.contains(20),
          description: 'add 20',
        );
        expect(loaded().selectedIndices, {12, 20});
        expect(loaded().selectedIndex, 20);

        // Ctrl על קטע שכבר נבחר → מסיר אותו, העוגן עובר לקטע שנותר
        bloc.add(const UpdateSelectedIndex(20, additive: true));
        await _waitFor(
          () => !loaded().selectedIndices.contains(20),
          description: 'remove 20',
        );
        expect(loaded().selectedIndices, {12});
        expect(loaded().selectedIndex, 12);

        // לחיצה רגילה (לא additive) מאפסת לקטע יחיד
        bloc.add(const UpdateSelectedIndex(5));
        await _waitFor(
          () => loaded().selectedIndices.contains(5),
          description: 'reset to 5',
        );
        expect(loaded().selectedIndices, {5});

        await bloc.close();
      },
    );

    test(
      'במפרשים למטה שינוי מפרשים טוען את הטווח הנוכחי בלי force מיותר',
      () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
          commentators: const ['רש"י על בראשית'],
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );

        await _waitFor(
          () => repository.getBookLinksInRangeCalls >= 1,
          description: 'טעינה ראשונה',
        );

        // גלילה בתוך החלון שכבר נטען אינה מייצרת שאילתה נוספת.
        bloc.add(const UpdateVisibleIndecies([20, 21, 22]));
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(repository.getBookLinksInRangeCalls, 1);

        bloc.add(const UpdateCommentators(['אבן עזרא על בראשית']));
        await _waitFor(
          () => repository.getBookLinksInRangeCalls >= 2,
          description: 'טעינה אחרי שינוי מפרשים',
        );

        expect(repository.getBookLinksInRangeCalls, 2);
        expect(repository.lastStartIndex, 0);
        expect(
          repository.lastEndIndex,
          22 + TextBookBloc.linkLookAheadLines,
        );
        expect(repository.lastTargetBookTitles, ['אבן עזרא על בראשית']);

        await bloc.close();
      },
    );

    group('חלון טעינת הקישורים', () {
      test('הכיסוי קדימה ואחורה מגיע לפחות עד נקודת הטעינה מחדש', () {
        // אילו הכיסוי היה קטן מהסף, שורות שבין קצה הכיסוי לנקודת הטעינה
        // היו מוצגות בלי מפרשים ושום טעינה לא הייתה מופעלת עבורן.
        expect(
          TextBookBloc.linkLookAheadLines,
          greaterThanOrEqualTo(TextBookBloc.linksReloadThresholdLines),
        );
        expect(
          TextBookBloc.linkLookBehindLines,
          greaterThanOrEqualTo(TextBookBloc.linksReloadThresholdLines),
        );
      });

      test('גלילה בתוך החלון הטעון אינה מייצרת שאילתה נוספת', () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
          commentators: const ['רש"י על בראשית'],
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );

        await _waitFor(
          () => repository.getBookLinksInRangeCalls >= 1,
          description: 'טעינה ראשונה',
        );
        final afterLoad = repository.getBookLinksInRangeCalls;

        for (final index in [12, 15, 18, 21, 24]) {
          bloc.add(UpdateVisibleIndecies([index, index + 1]));
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }

        expect(repository.getBookLinksInRangeCalls, afterLoad);

        await bloc.close();
      });

      test('גלילה מעבר לחלון הטעון מייצרת שאילתה', () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
          commentators: const ['רש"י על בראשית'],
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );

        await _waitFor(
          () => repository.getBookLinksInRangeCalls >= 1,
          description: 'טעינה ראשונה',
        );

        bloc.add(UpdateVisibleIndecies([_farLine, _farLine + 1]));

        await _waitFor(
          () => repository.getBookLinksInRangeCalls >= 2,
          description: 'טעינה אחרי חריגה מהחלון',
        );

        expect(
          repository.lastEndIndex,
          _farLine + 1 + TextBookBloc.linkLookAheadLines,
        );

        await bloc.close();
      });

      test(
        'בצורת הדף בחירת מפרש בחלונית הצד אינה מנתקת את הקישורים',
        () async {
          // רגרסיה: UpdateCommentators דורס את הקישורים ביעדים של הסרגל.
          // אם הגלילה שאחריו לא תפתור מחדש את יעדי צורת הדף, חלוניות
          // המפרשים יישארו בלי קישורים ויפסיקו לעקוב אחרי הטקסט.
          final repository = _FakeTextBookRepository();
          final bloc = _createBloc(
            repository: repository,
            showPageShapeView: true,
            commentators: const ['רש"י על בראשית'],
          );

          bloc.add(
            const LoadContent(
              fontSize: 20,
              showSplitView: false,
              removeNikud: false,
              loadCommentators: false,
            ),
          );

          await _waitFor(
            () => repository.getBookLinksInRangeCalls >= 1,
            description: 'טעינה ראשונה',
          );

          bloc.add(const UpdateCommentators(['אבן עזרא על בראשית']));
          await Future<void>.delayed(const Duration(milliseconds: 80));
          final afterOverride = repository.getBookLinksInRangeCalls;

          bloc.add(
            const UpdateVisibleIndecies([
              _farLine,
              _farLine + 1,
              _farLine + 2,
            ]),
          );

          await _waitFor(
            () => repository.getBookLinksInRangeCalls > afterOverride,
            description: 'הגלילה פותרת מחדש את יעדי צורת הדף',
          );

          await bloc.close();
        },
      );
    });

    test('ToggleLeftPane לא פולט state חדש אם הערך לא השתנה', () async {
      // סופרים רק מעברים של האירוע עצמו; טעינות רקע ממשיכות לפלוט במקביל.
      // ה-observer נלכד בבניית הבלוק, ולכן מוגדר לפניה.
      final transitions = <Transition<Object?, Object?>>[];
      final previousObserver = Bloc.observer;
      Bloc.observer = _TransitionRecorder(transitions);
      addTearDown(() => Bloc.observer = previousObserver);

      final repository = _FakeTextBookRepository();
      final bloc = _createBloc(
        repository: repository,
        showPageShapeView: false,
      );

      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: false,
        ),
      );

      await _waitFor(
        () => bloc.state is TextBookLoaded,
        description: 'TextBookLoaded',
      );

      bloc.add(const ToggleLeftPane(false));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(transitions.where((t) => t.event is ToggleLeftPane), isEmpty);

      await bloc.close();
    });

    // ── בדיקות שמירת מצב ניקוד ונעיצה ב-preserveState reload ──

    test(
      'LoadContent(preserveRemoveNikud:true) שומר ניקוד שהמשתמש שינה ידנית',
      () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
        );

        // טעינה ראשונית עם removeNikud=false
        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'TextBookLoaded',
        );
        expect((bloc.state as TextBookLoaded).removeNikud, isFalse);

        // המשתמש מפעיל הסרת ניקוד ידנית
        bloc.add(
          const ApplyDisplayPatch(
            target: TextTarget.body,
            patch: TextDisplayPatch(nikud: MarkVisibility.hide),
          ),
        );
        await _waitFor(
          () => (bloc.state as TextBookLoaded).removeNikud,
          description: 'הסרת ניקוד ידנית',
        );
        expect((bloc.state as TextBookLoaded).removeNikud, isTrue);

        // רענון בגין שינוי גופן בלבד – מצפה שמצב הניקוד יישמר
        bloc.add(
          const LoadContent(
            fontSize: 21,
            showSplitView: false,
            removeNikud: false, // ערך Settings: false
            preserveState: true,
            preserveRemoveNikud: true, // שמור את מה שהמשתמש בחר
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () =>
              bloc.state is TextBookLoaded &&
              (bloc.state as TextBookLoaded).fontSize == 21,
          description: 'רענון עם הגופן החדש',
        );

        expect(
          (bloc.state as TextBookLoaded).removeNikud,
          isTrue,
          reason: 'שינוי גופן לא אמור לאפס את בחירת הניקוד של המשתמש',
        );

        await bloc.close();
      },
    );

    test(
      'LoadContent(preserveState:true) שומר עקיפות תצוגה של מפרשים',
      () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'TextBookLoaded',
        );

        // ערכים ששונים מברירת המחדל — ערך שזהה לה נמחק מהעקיפה.
        bloc.add(
          const ApplyDisplayPatch(
            target: TextTarget.commentary,
            patch: TextDisplayPatch(nikud: MarkVisibility.hide),
          ),
        );
        bloc.add(
          const ApplyDisplayPatch(
            target: TextTarget.commentary,
            patch: TextDisplayPatch(punctuation: MarkVisibility.hide),
          ),
        );
        await _waitFor(
          () => _commentaryOverridesApplied(bloc.state),
          description: 'עקיפות מפרשים',
        );

        bloc.add(
          const LoadContent(
            fontSize: 21,
            showSplitView: false,
            removeNikud: false,
            preserveState: true,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () =>
              bloc.state is TextBookLoaded &&
              (bloc.state as TextBookLoaded).fontSize == 21,
          description: 'רענון עם הגופן החדש',
        );

        final state = bloc.state as TextBookLoaded;
        expect(state.commentaryRemoveNikudOverride, isTrue);
        expect(state.commentaryRemovePunctuationOverride, isTrue);

        await bloc.close();
      },
    );

    test(
      'LoadContent(preserveRemoveNikud:false) מחיל ניקוד חדש מה-Settings',
      () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
        );

        // טעינה ראשונית עם removeNikud=false
        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'טעינה ראשונית לפני שינוי הניקוד',
        );

        // המשתמש מפעיל הסרת ניקוד ידנית
        bloc.add(
          const ApplyDisplayPatch(
            target: TextTarget.body,
            patch: TextDisplayPatch(nikud: MarkVisibility.hide),
          ),
        );
        await _waitFor(() {
          final state = bloc.state;
          return state is TextBookLoaded && state.removeNikud;
        }, description: 'הסתרת ניקוד ידנית');
        expect((bloc.state as TextBookLoaded).removeNikud, isTrue);

        // רענון בגין שינוי הגדרות ניקוד גלובליות – מצפה להחיל ערך חדש
        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false, // ערך Settings החדש: false
            preserveState: true,
            preserveRemoveNikud: false, // אל תשמר – החל ערך חדש
            loadCommentators: false,
          ),
        );
        await _waitFor(() {
          final state = bloc.state;
          return state is TextBookLoaded && !state.removeNikud;
        }, description: 'החלת הגדרת הניקוד החדשה');

        expect(
          (bloc.state as TextBookLoaded).removeNikud,
          isFalse,
          reason: 'שינוי הגדרות ניקוד גלובלי חייב להחיל את הערך החדש',
        );

        await bloc.close();
      },
    );

    test(
      'LoadContent(preserveRemovePunctuation:true) שומר פיסוק שהמשתמש הסתיר',
      () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'טעינה ראשונית לפני שינוי הפיסוק',
        );
        expect((bloc.state as TextBookLoaded).removePunctuation, isFalse);

        // המשתמש מסתיר פיסוק ידנית
        bloc.add(
          const ApplyDisplayPatch(
            target: TextTarget.body,
            patch: TextDisplayPatch(punctuation: MarkVisibility.hide),
          ),
        );
        await _waitFor(() {
          final state = bloc.state;
          return state is TextBookLoaded && state.removePunctuation;
        }, description: 'הסתרת פיסוק ידנית');
        expect((bloc.state as TextBookLoaded).removePunctuation, isTrue);

        // רענון בגין שינוי גופן – מצפה שהסתרת הפיסוק תישמר
        bloc.add(
          const LoadContent(
            fontSize: 21,
            showSplitView: false,
            removeNikud: false,
            preserveState: true,
            preserveRemoveNikud: true,
            preserveRemovePunctuation: true,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () =>
              bloc.state is TextBookLoaded &&
              (bloc.state as TextBookLoaded).fontSize == 21,
          description: 'רענון עם הגופן החדש',
        );

        expect(
          (bloc.state as TextBookLoaded).removePunctuation,
          isTrue,
          reason: 'שינוי גופן לא אמור להחזיר פיסוק שהמשתמש הסתיר',
        );

        await bloc.close();
      },
    );

    test(
      'LoadContent ללא preserveRemovePunctuation מאפס את הסתרת הפיסוק',
      () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'טעינה ראשונית לפני איפוס הפיסוק',
        );

        bloc.add(
          const ApplyDisplayPatch(
            target: TextTarget.body,
            patch: TextDisplayPatch(punctuation: MarkVisibility.hide),
          ),
        );
        await _waitFor(() {
          final state = bloc.state;
          return state is TextBookLoaded && state.removePunctuation;
        }, description: 'הסתרת פיסוק לפני איפוס הגדרות');
        expect((bloc.state as TextBookLoaded).removePunctuation, isTrue);

        // המסלול של _resetPerBookSettings – בלי הדגל, הפיסוק חוזר לברירת מחדל
        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            preserveState: true,
            loadCommentators: false,
          ),
        );
        await _waitFor(() {
          final state = bloc.state;
          return state is TextBookLoaded && !state.removePunctuation;
        }, description: 'איפוס הגדרות הפיסוק');

        expect(
          (bloc.state as TextBookLoaded).removePunctuation,
          isFalse,
          reason: 'איפוס הגדרות פר-ספר חייב להחזיר את הפיסוק לברירת המחדל',
        );

        await bloc.close();
      },
    );

    test(
      'LoadContent(preserveState:true) שומר חלונית ניווט פתוחה ברענון גופן',
      () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'initial TextBookLoaded',
        );

        bloc.add(const ToggleLeftPane(true));
        await _waitFor(
          () =>
              bloc.state is TextBookLoaded &&
              (bloc.state as TextBookLoaded).showLeftPane,
          description: 'opened left pane',
        );
        expect((bloc.state as TextBookLoaded).showLeftPane, isTrue);

        // רענון בגין שינוי גופן – החלונית נשארת פתוחה
        bloc.add(
          const LoadContent(
            fontSize: 21,
            showSplitView: false,
            removeNikud: false,
            preserveState: true,
            preserveRemoveNikud: true,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () =>
              bloc.state is TextBookLoaded &&
              (bloc.state as TextBookLoaded).fontSize == 21,
          description: 'font refresh',
        );

        expect(
          (bloc.state as TextBookLoaded).showLeftPane,
          isTrue,
          reason: 'שינוי גופן לא אמור לסגור את חלונית הניווט',
        );

        await bloc.close();
      },
    );

    test(
      'LoadContent(preserveState:true) שומר חלונית ניווט פתוחה ברענון ניקוד',
      () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'initial TextBookLoaded',
        );

        bloc.add(const ToggleLeftPane(true));
        await _waitFor(
          () =>
              bloc.state is TextBookLoaded &&
              (bloc.state as TextBookLoaded).showLeftPane,
          description: 'opened left pane',
        );
        expect((bloc.state as TextBookLoaded).showLeftPane, isTrue);

        // רענון בגין שינוי הגדרות ניקוד – החלונית נשארת פתוחה
        bloc.add(
          const LoadContent(
            fontSize: 21,
            showSplitView: false,
            removeNikud: false,
            preserveState: true,
            preserveRemoveNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () =>
              bloc.state is TextBookLoaded &&
              (bloc.state as TextBookLoaded).fontSize == 21,
          description: 'nikud settings refresh',
        );

        expect(
          (bloc.state as TextBookLoaded).showLeftPane,
          isTrue,
          reason: 'שינוי הגדרות ניקוד לא אמור לסגור את חלונית הניווט',
        );

        await bloc.close();
      },
    );
    test('LoadContent מציג preview לפני שטעינת הספר המלא הסתיימה', () async {
      final repository = _DelayedContentTextBookRepository();
      final bloc = _createBloc(
        repository: repository,
        showPageShapeView: false,
        quickPreviewLoader:
            (
              String title,
              int currentLine, {
              int? categoryId,
              String? fileType,
              BookSource preferSource = BookSource.official,
            }) async {
              return 'שורת preview 10\nשורת preview 11';
            },
      );

      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: false,
        ),
      );

      await _waitFor(
        () =>
            bloc.state is TextBookLoaded &&
            (bloc.state as TextBookLoaded).content.contains('שורת preview 10'),
        description: 'preview content loaded',
      );

      var state = bloc.state;
      expect(state, isA<TextBookLoaded>());
      expect(
        (state as TextBookLoaded).content,
        contains('שורת preview 10'),
      );
      expect(repository.getBookContentCalls, 1);

      repository.completeFullContent(
        List.generate(30, (index) => 'שורה מלאה $index').join('\n'),
      );
      await _waitFor(
        () =>
            bloc.state is TextBookLoaded &&
            (bloc.state as TextBookLoaded).content.length == 30,
        description: 'full content loaded',
      );

      state = bloc.state;
      expect((state as TextBookLoaded).content.length, 30);
      expect(state.content.first, 'שורה מלאה 0');

      await bloc.close();
    });

    test(
      'UpdateFontSize שמגיע בזמן Loading מוחל כשהמצב עובר ל-Loaded',
      () async {
        // רגרסיה: בעליית התוכנה ההגדרות נטענות מהר יותר מתוכן הספר, כך
        // ש-UpdateFontSize (מהאזנה ל-SettingsBloc) מגיע בזמן TextBookLoading.
        // לפני התיקון הוא נבלע (no-op), והתצוגה נתקעה על גודל ברירת המחדל.
        final repository = _DelayedContentTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
          quickPreviewLoader:
              (
                String title,
                int currentLine, {
                int? categoryId,
                String? fileType,
                BookSource preferSource = BookSource.official,
              }) async =>
                  null, // ללא preview – הבלוק נשאר ב-Loading עד getBookContent
        );

        bloc.add(
          const LoadContent(
            fontSize: 16, // ערך ברירת מחדל "תקוע" של SettingsState.initial()
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );

        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(bloc.state, isA<TextBookLoading>());

        // ההגדרות נטענו ושידרו 25 בעוד התוכן עדיין נטען
        bloc.add(const UpdateFontSize(25));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // השלמת טעינת התוכן → המעבר ל-Loaded חייב לשקף את 25, לא את 16
        repository.completeFullContent(
          List.generate(30, (index) => 'שורה $index').join('\n'),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'TextBookLoaded',
        );

        final state = bloc.state;
        expect(state, isA<TextBookLoaded>());
        expect(
          (state as TextBookLoaded).fontSize,
          25,
          reason: 'שינוי גופן שהגיע בזמן הטעינה לא אמור ללכת לאיבוד',
        );

        await bloc.close();
      },
    );

    group('הדגשה מ-deep link', () {
      test('טווח שהגיע בזמן טעינה נשמר ברענון ומתנקה בביטול', () async {
        final repository = _DelayedContentTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
        );
        addTearDown(bloc.close);
        bloc.add(
          const LoadContent(
            fontSize: 18,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => repository.getBookContentCalls > 0,
          description: 'תחילת טעינת הספר',
        );
        const range = TextHighlightRange(
          startLine: 0,
          endLine: 2,
          startOffset: 5,
          endOffset: 5,
        );
        bloc.add(
          const ApplyMarkHighlight(
            highlightText: 'ראשון\nאמצע\nאחרון',
            permanentHighlightLine: 0,
            highlightRange: range,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        repository.completeFullContent('לפני ראשון\nאמצע\nאחרון סוף');
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'הדגשת טווח אחרי טעינה',
        );
        expect((bloc.state as TextBookLoaded).highlightRange, range);
        bloc.add(
          const LoadContent(
            fontSize: 19,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
            preserveState: true,
          ),
        );
        await _waitFor(
          () =>
              bloc.state is TextBookLoaded &&
              (bloc.state as TextBookLoaded).fontSize == 19,
          description: 'רענון הספר',
        );
        expect((bloc.state as TextBookLoaded).highlightRange, range);
        bloc.add(const ApplyMarkHighlight());
        await _waitFor(
          () => (bloc.state as TextBookLoaded).highlightText.isEmpty,
          description: 'ביטול הדגשת הקישור',
        );
        expect((bloc.state as TextBookLoaded).highlightRange, isNull);
      });

      test(
        'ApplyMarkHighlight מגדיר highlightText ו-permanentHighlightLine',
        () async {
          final repository = _FakeTextBookRepository();
          final bloc = _createBloc(
            repository: repository,
            showPageShapeView: false,
          );

          bloc.add(
            const LoadContent(
              fontSize: 20,
              showSplitView: false,
              removeNikud: false,
              loadCommentators: false,
            ),
          );
          await _waitFor(
            () => bloc.state is TextBookLoaded,
            description: 'טעינה ראשונית לפני הדגשה מקישור',
          );

          bloc.add(
            const UpdateSearchText(
              'שאלה ישנה',
              searchOptions: {},
              alternativeWords: {},
              spacingValues: {},
            ),
          );
          await _waitFor(() {
            final state = bloc.state;
            return state is TextBookLoaded && state.searchText == 'שאלה ישנה';
          }, description: 'עדכון שאילתת החיפוש הקודמת');

          bloc.add(
            const ApplyMarkHighlight(highlightText: 'בראשית'),
          );
          await _waitFor(() {
            final state = bloc.state;
            return state is TextBookLoaded &&
                state.highlightText == 'בראשית' &&
                state.searchText.isEmpty;
          }, description: 'הדגשת הטקסט מקישור');

          final state = bloc.state as TextBookLoaded;
          expect(state.highlightText, 'בראשית');
          expect(state.searchText, isEmpty);
          expect(state.searchMode, SearchMode.exact);

          await bloc.close();
        },
      );

      test(
        'ApplyMarkHighlight עם permanentHighlightLine=null מנקה הדגשה',
        () async {
          final repository = _FakeTextBookRepository();
          final bloc = _createBloc(
            repository: repository,
            showPageShapeView: false,
          );

          bloc.add(
            const LoadContent(
              fontSize: 20,
              showSplitView: false,
              removeNikud: false,
              loadCommentators: false,
            ),
          );
          await _waitFor(
            () => bloc.state is TextBookLoaded,
            description: 'טעינה ראשונית לפני ניקוי הדגשה',
          );

          bloc.add(
            const ApplyMarkHighlight(
              highlightText: 'תורה',
              permanentHighlightLine: 3,
            ),
          );
          await _waitFor(() {
            final state = bloc.state;
            return state is TextBookLoaded && state.permanentHighlightLine == 3;
          }, description: 'הגדרת הדגשה קבועה');

          bloc.add(const ApplyMarkHighlight());
          await _waitFor(() {
            final state = bloc.state;
            return state is TextBookLoaded &&
                state.permanentHighlightLine == null;
          }, description: 'ניקוי ההדגשה הקבועה');

          final state = bloc.state as TextBookLoaded;
          expect(state.permanentHighlightLine, isNull);

          await bloc.close();
        },
      );

      test('ApplyMarkHighlight עם highlightText ריק', () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'טעינה ראשונית לפני הדגשה ריקה',
        );

        bloc.add(
          const ApplyMarkHighlight(
            highlightText: '',
            permanentHighlightLine: 5,
          ),
        );
        await _waitFor(() {
          final state = bloc.state;
          return state is TextBookLoaded &&
              state.highlightText.isEmpty &&
              state.permanentHighlightLine == 5;
        }, description: 'החלת הדגשה ריקה');

        final state = bloc.state as TextBookLoaded;
        expect(state.highlightText, '');
        expect(state.permanentHighlightLine, 5);

        await bloc.close();
      });
    });

    group('מדיניות ההתאמה של החיפוש', () {
      test('נשמרת מה-state ההתחלתי אל TextBookLoaded', () async {
        // הטאב נפתח עם הקונפיגורציה שבה נמצאה התוצאה; בלעדיה חלונית החיפוש
        // בספר הייתה שולחת למנוע חיפוש מרווח-מילים רגיל.
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
          matchPolicy: const SearchMatchPolicy(
            proximityScope: SearchScope.sameParagraph,
            wordMatchMode: WordMatchMode.atLeast,
            wordMatchCount: 3,
          ),
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'טעינת תוכן',
        );

        final policy = (bloc.state as TextBookLoaded).matchPolicy;
        expect(policy.proximityScope, SearchScope.sameParagraph);
        expect(policy.wordMatchMode, WordMatchMode.atLeast);
        expect(policy.wordMatchCount, 3);

        await bloc.close();
      });

      test('שורות התוצאות נשמרות ב-state, ושאילתה חדשה מאפסת אותן', () async {
        // ההדגשה במדיניות שאינה ברירת המחדל מוגבלת לשורות האלה; שאריות
        // מחיפוש קודם היו צובעות שורות שאינן תוצאה.
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'טעינת תוכן',
        );
        expect((bloc.state as TextBookLoaded).searchResultLines, isNull);

        bloc.add(const UpdateSearchResultLines({3, 17}));
        await _waitFor(
          () => (bloc.state as TextBookLoaded).searchResultLines != null,
          description: 'עדכון שורות התוצאות',
        );
        expect((bloc.state as TextBookLoaded).searchResultLines, {3, 17});

        bloc.add(
          const UpdateSearchText(
            'שאילתה אחרת',
            searchOptions: {},
            alternativeWords: {},
            spacingValues: {},
          ),
        );
        await _waitFor(
          () => (bloc.state as TextBookLoaded).searchText == 'שאילתה אחרת',
          description: 'עדכון השאילתה',
        );
        expect((bloc.state as TextBookLoaded).searchResultLines, isNull);

        await bloc.close();
      });

      test(
        'שורת תוצאה גלובלית נשמרת מהמצב ההתחלתי אל TextBookLoaded',
        () async {
          final bloc = _createBloc(
            repository: _FakeTextBookRepository(),
            showPageShapeView: false,
            initialSearchResultLines: {10},
          );

          bloc.add(
            const LoadContent(
              fontSize: 20,
              showSplitView: false,
              removeNikud: false,
              loadCommentators: false,
            ),
          );
          await _waitFor(
            () => bloc.state is TextBookLoaded,
            description: 'טעינת תוכן',
          );

          expect((bloc.state as TextBookLoaded).searchResultLines, {10});
          await bloc.close();
        },
      );

      test('UpdateSearchText מעדכן את מדיניות ההתאמה', () async {
        final repository = _FakeTextBookRepository();
        final bloc = _createBloc(
          repository: repository,
          showPageShapeView: false,
        );

        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
          ),
        );
        await _waitFor(
          () => bloc.state is TextBookLoaded,
          description: 'טעינת תוכן',
        );

        bloc.add(
          const UpdateSearchText(
            'תדע זרעך',
            searchOptions: {},
            alternativeWords: {},
            spacingValues: {},
            searchMode: SearchMode.advanced,
            searchDistance: 3,
            matchPolicy: SearchMatchPolicy(
              proximityScope: SearchScope.sameSection,
            ),
          ),
        );
        await _waitFor(
          () =>
              (bloc.state as TextBookLoaded).matchPolicy.proximityScope ==
              SearchScope.sameSection,
          description: 'עדכון מדיניות ההתאמה',
        );

        final state = bloc.state as TextBookLoaded;
        expect(state.searchDistance, 3);
        expect(state.searchMode, SearchMode.advanced);

        await bloc.close();
      });
    });
  });
}

/// ממתינה למצב המבוקש במקום להניח משך קבוע לפעולות האסינכרוניות ב-bloc.
Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
  String description = 'condition',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('$description not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

TextBookBloc _createBloc({
  required TextBookRepository repository,
  required bool showPageShapeView,
  List<String> commentators = const [],
  TextBook? book,
  int initialIndex = 10,
  String searchText = '',
  SearchMatchPolicy matchPolicy = SearchMatchPolicy.standard,
  Set<int>? initialSearchResultLines,
  Future<String?> Function(
    String title,
    int currentLine, {
    int? categoryId,
    String? fileType,
    BookSource preferSource,
  })?
  quickPreviewLoader,
  ValueListenable<ReadingPosition?>? readingPosition,
}) {
  return TextBookBloc(
    repository: repository,
    quickPreviewLoader: quickPreviewLoader,
    readingPosition: readingPosition,
    initialState: TextBookInitial.named(
      book ?? TextBook(title: 'בראשית'),
      initialIndex,
      false,
      commentators,
      searchText: searchText,
      searchMode: SearchMode.exact,
      matchPolicy: matchPolicy,
      initialSearchResultLines: initialSearchResultLines,
      showPageShapeView: showPageShapeView,
    ),
  );
}

bool _commentaryOverridesApplied(TextBookState state) =>
    state is TextBookLoaded &&
    state.commentaryRemoveNikudOverride == true &&
    state.commentaryRemovePunctuationOverride == true;

class _TransitionRecorder extends BlocObserver {
  _TransitionRecorder(this.transitions);

  final List<Transition<Object?, Object?>> transitions;

  @override
  void onTransition(
    Bloc<dynamic, dynamic> bloc,
    Transition<dynamic, dynamic> transition,
  ) {
    super.onTransition(bloc, transition);
    transitions.add(transition);
  }
}

class _FakeTextBookRepository extends TextBookRepository {
  _FakeTextBookRepository() : super(fileSystem: FileSystemData.instance);

  int getBookLinksInRangeCalls = 0;
  int? lastStartIndex;
  int? lastEndIndex;
  List<String>? lastTargetBookTitles;
  int getBookContentCalls = 0;
  int getBookContentRangeCalls = 0;

  @override
  Future<String> getBookContent(TextBook book) async {
    getBookContentCalls++;
    return List.generate(40, (index) => 'שורה $index').join('\n');
  }

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async {
    getBookContentRangeCalls++;
    final contentLines = List.generate(40, (index) => 'line $index');
    final normalizedStart = startLine.clamp(0, contentLines.length - 1);
    final normalizedEnd = endLine.clamp(
      normalizedStart,
      contentLines.length - 1,
    );
    return BookContentRange(
      startLine: normalizedStart,
      endLine: normalizedEnd,
      totalLines: contentLines.length,
      lines: contentLines.sublist(normalizedStart, normalizedEnd + 1),
    );
  }

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async {
    return const [];
  }

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    getBookLinksInRangeCalls++;
    lastStartIndex = startIndex;
    lastEndIndex = endIndex;
    lastTargetBookTitles = targetBookTitles?.toList();
    return const [];
  }

  @override
  Future<List<String>> getAvailableCommentators(TextBook book) async {
    return const [];
  }
}

class _EmptyContentTextBookRepository extends _FakeTextBookRepository {
  @override
  Future<String> getBookContent(TextBook book) async {
    return '';
  }

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async {
    return null;
  }
}

class _MarkdownTocRepository extends _FakeTextBookRepository {
  @override
  Future<String> getBookContent(TextBook book) async {
    getBookContentCalls++;
    return [
      '<p>פתיחה</p>',
      '<h1 id="first">כותרת ראשונה</h1>',
      '<p>א</p>',
      '<p>ב</p>',
      '<h1 id="second">כותרת שנייה</h1>',
      '<p>סיום</p>',
    ].join('\n');
  }

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async {
    // Simulates a stale TOC whose indexes came from raw Markdown.
    return [TocEntry(text: 'כותרת ראשונה', index: 0)];
  }
}

class _DelayedContentTextBookRepository extends _FakeTextBookRepository {
  final Completer<String> _fullContentCompleter = Completer<String>();

  @override
  Future<String> getBookContent(TextBook book) async {
    getBookContentCalls++;
    return _fullContentCompleter.future;
  }

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async {
    return null;
  }

  void completeFullContent(String content) {
    if (!_fullContentCompleter.isCompleted) {
      _fullContentCompleter.complete(content);
    }
  }
}

class _MemoryCacheProvider extends CacheProvider {
  final Map<String, Object?> _values = {};

  @override
  Future<void> init() async {}

  @override
  bool containsKey(String key) => _values.containsKey(key);

  @override
  Set getKeys() => _values.keys.toSet();

  @override
  bool? getBool(String key, {bool? defaultValue}) =>
      _values[key] as bool? ?? defaultValue;

  @override
  double? getDouble(String key, {double? defaultValue}) =>
      _values[key] as double? ?? defaultValue;

  @override
  int? getInt(String key, {int? defaultValue}) =>
      _values[key] as int? ?? defaultValue;

  @override
  String? getString(String key, {String? defaultValue}) =>
      _values[key] as String? ?? defaultValue;

  @override
  T? getValue<T>(String key, {T? defaultValue}) {
    final value = _values[key];
    if (value is T) {
      return value;
    }
    return defaultValue;
  }

  @override
  Future<void> remove(String key) async {
    _values.remove(key);
  }

  @override
  Future<void> removeAll() async {
    _values.clear();
  }

  @override
  Future<void> setBool(String key, bool? value) async {
    _values[key] = value;
  }

  @override
  Future<void> setDouble(String key, double? value) async {
    _values[key] = value;
  }

  @override
  Future<void> setInt(String key, int? value) async {
    _values[key] = value;
  }

  @override
  Future<void> setObject<T>(String key, T? value) async {
    _values[key] = value;
  }

  @override
  Future<void> setString(String key, String? value) async {
    _values[key] = value;
  }
}
