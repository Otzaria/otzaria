import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart'
    hide UpdateFontSize;
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/settings/tabs/text_settings_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/view/widgets/unloaded_paragraph_placeholder.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_settings_bloc.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDataRoot;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    // טעינות המסד ברקע יכולות להימשך אחרי מחיקת הגדרות הספר הזמניות.
    await Settings.setValue<String>(
      SettingsRepository.keyDatabasesPath,
      p.join(await AppPaths.getDataRootPath(), 'databases'),
    );
    tempDataRoot = await Directory.systemTemp.createTemp('per_book_metrics');
    AppPaths.debugOverrideDataRootPath(tempDataRoot.path);
  });

  tearDown(() async {
    AppPaths.debugOverrideDataRootPath(null);
    if (await tempDataRoot.exists()) {
      await tempDataRoot.delete(recursive: true);
    }
  });

  test('השדות החדשים נשמרים בקובץ הספר ונקראים בחזרה', () {
    final json = TextBookPerBookSettings(
      commentatorsFontSize: 30,
      lineHeight: 2.2,
    ).toJson();
    final restored = TextBookPerBookSettings.fromJson(json);
    expect(restored.commentatorsFontSize, 30);
    expect(restored.lineHeight, 2.2);
    expect(TextBookPerBookSettings.fromJson(const {}).lineHeight, isNull);
  });

  Future<TextBookLoaded> load(TextBook book) async {
    final bloc = TextBookBloc(
      repository: _Repository(),
      initialState: TextBookInitial.named(book, 0, false, const []),
    );
    addTearDown(bloc.close);
    addTearDown(PerBookSettings.settle);
    bloc.add(
      const LoadContent(
        fontSize: 20,
        showSplitView: false,
        removeNikud: false,
        loadCommentators: false,
      ),
    );
    return await bloc.stream.firstWhere((s) => s is TextBookLoaded)
        as TextBookLoaded;
  }

  for (final enabled in [true, false]) {
    test(
      'פתיחת ספר טוענת את ההתאמות שלו בלבד (שמירה לספר: $enabled)',
      () async {
        await Settings.setValue<bool>(
          SettingsRepository.keyEnablePerBookSettings,
          enabled,
        );
        final bookA = TextBook(title: 'ספר א');
        final bookB = TextBook(title: 'ספר ב');
        await TextBookPerBookSettings.mutate(
          bookA,
          (_) =>
              TextBookPerBookSettings(commentatorsFontSize: 30, lineHeight: 2),
        );

        final a = await load(bookA);
        final b = await load(bookB);

        expect(a.commentatorsFontSize, enabled ? 30 : null);
        expect(a.lineHeight, enabled ? 2 : null);
        expect(b.commentatorsFontSize, isNull);
        expect(b.lineHeight, isNull);
      },
    );
  }

  testWidgets('כיבוי השמירה משעה מרווח שורות אך אינו משנה זום מקומי', (
    tester,
  ) async {
    final enabled = SettingsState.initial().copyWith(
      enablePerBookSettings: true,
    );
    final settingsBloc = StubSettingsBloc(enabled);
    addTearDown(settingsBloc.close);

    await tester.pumpWidget(
      BlocProvider<SettingsBloc>.value(
        value: settingsBloc,
        child: const Center(
          child: UnloadedParagraphPlaceholder(
            lineCount: 2,
            fontSize: 10,
            lineHeight: 2,
          ),
        ),
      ),
    );
    final placeholder = find.byType(UnloadedParagraphPlaceholder);
    expect(tester.getSize(placeholder).height, 40);
    expect(settingsBloc.state.commentatorsFontSizeForBook(30), 30);

    settingsBloc.emit(enabled.copyWith(enablePerBookSettings: false));
    await tester.pumpAndSettle();
    expect(tester.getSize(placeholder).height, enabled.lineHeight * 20);
    expect(settingsBloc.state.commentatorsFontSizeForBook(30), 30);

    settingsBloc.emit(enabled);
    await tester.pumpAndSettle();
    expect(tester.getSize(placeholder).height, 40);
    expect(settingsBloc.state.commentatorsFontSizeForBook(30), 30);
  });

  for (final inherit in [false, true]) {
    test('עדכוני גופן בזמן טעינה קודמים להעדפת הספר: ירושה $inherit', () async {
      await Settings.setValue<bool>(
        SettingsRepository.keyEnablePerBookSettings,
        true,
      );
      final book = TextBook(title: 'ספר בטעינה');
      await TextBookPerBookSettings.mutate(
        book,
        (_) => TextBookPerBookSettings(commentatorsFontSize: 30, lineHeight: 2),
      );
      final barrier = Completer<void>();
      final repository = _Repository(contentBarrier: barrier.future);
      final bloc = TextBookBloc(
        repository: repository,
        initialState: TextBookInitial.named(book, 0, false, const []),
        protectionLoader: (_) async => BookProtection.none,
        bookNotesLoader: (_) async => BookNotes.empty,
      );
      addTearDown(() async {
        if (!barrier.isCompleted) barrier.complete();
        await bloc.close();
      });
      final loaded = bloc.stream.firstWhere((state) => state is TextBookLoaded);
      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: false,
        ),
      );
      await repository.contentStarted.future;
      expect(bloc.state, isA<TextBookLoading>());
      bloc.add(const UpdateFontSize(37));
      bloc.add(const UpdateBookReadingMetrics(commentatorsFontSize: 28));
      bloc.add(
        UpdateBookReadingMetrics(commentatorsFontSize: 29, inherit: inherit),
      );
      await Future<void>.delayed(Duration.zero);
      barrier.complete();
      final state = await loaded as TextBookLoaded;
      expect(state.fontSize, 37);
      expect(state.commentatorsFontSize, inherit ? null : 29);
      expect(state.lineHeight, 2);
      expect(
        (await TextBookPerBookSettings.load(book))!.commentatorsFontSize,
        30,
      );
    });

    test(
      'רענון תצוגה משמר גודל מפרשים חי בלי לקרוא שוב העדפה: ירושה $inherit',
      () async {
        await Settings.setValue<bool>(
          SettingsRepository.keyEnablePerBookSettings,
          true,
        );
        final book = TextBook(title: 'ספר ברענון');
        await TextBookPerBookSettings.mutate(
          book,
          (_) =>
              TextBookPerBookSettings(commentatorsFontSize: 30, lineHeight: 2),
        );
        final bloc = TextBookBloc(
          repository: _Repository(),
          initialState: TextBookInitial.named(book, 0, false, const []),
          protectionLoader: (_) async => BookProtection.none,
          bookNotesLoader: (_) async => BookNotes.empty,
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
        expect((await loaded as TextBookLoaded).commentatorsFontSize, 30);
        final changed = bloc.stream.firstWhere(
          (state) =>
              state is TextBookLoaded &&
              state.commentatorsFontSize == (inherit ? null : 24),
        );
        bloc.add(
          UpdateBookReadingMetrics(commentatorsFontSize: 24, inherit: inherit),
        );
        await changed;
        final refreshed = bloc.stream.firstWhere(
          (state) => state is TextBookLoaded && state.fontSize == 27,
        );
        bloc.add(
          const LoadContent(
            fontSize: 27,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
            preserveState: true,
            preserveCommentatorsFontSize: true,
          ),
        );
        final state = await refreshed as TextBookLoaded;
        expect(state.commentatorsFontSize, inherit ? null : 24);
        expect(state.lineHeight, 2);
        expect(
          (await TextBookPerBookSettings.load(book))!.commentatorsFontSize,
          30,
        );

        await TextBookPerBookSettings.delete(book);
        final reset = bloc.stream.firstWhere(
          (state) => state is TextBookLoaded && state.fontSize == 20,
        );
        bloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
            loadCommentators: false,
            preserveState: true,
          ),
        );
        final resetState = await reset as TextBookLoaded;
        expect(resetState.commentatorsFontSize, isNull);
        expect(resetState.lineHeight, isNull);
      },
    );
  }

  group('המחוונים בחלונית שמעל הספר', () {
    late _MockSettingsBloc settingsBloc;

    setUpAll(() {
      registerFallbackValue(const UpdateLineHeight(0));
    });

    TextBookLoaded loaded(TextBook book) => TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: const ['שורה א'],
      fontSize: 25,
      showSplitView: false,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      links: const [],
      linksByLine: const {},
      tableOfContents: const [],
      removeNikud: false,
      visibleIndices: const [0],
      searchText: '',
    );

    final commentarySlider = find.byWidgetPredicate(
      (w) => w is Slider && w.min == 10 && w.max == 40,
    );
    final lineHeightSlider = find.byWidgetPredicate(
      (w) => w is Slider && w.min == 1 && w.max == 3,
    );

    Future<(TextBookBloc, TextBookBloc)> pumpTab(
      WidgetTester tester, {
      required bool perBook,
      Stream<SettingsState> settingsChanges = const Stream.empty(),
    }) async {
      settingsBloc = _MockSettingsBloc();
      whenListen(
        settingsBloc,
        settingsChanges,
        initialState: SettingsState.initial().copyWith(
          enablePerBookSettings: perBook,
        ),
      );
      TextBookBloc bloc(String title) {
        final b = TextBookBloc(
          repository: _Repository(),
          initialState: TextBookInitial.named(
            TextBook(title: title),
            0,
            false,
            const [],
          ),
        )..emit(loaded(TextBook(title: title)));
        addTearDown(b.close);
        return b;
      }

      final bookA = bloc('ספר א');
      final bookB = bloc('ספר ב');
      await tester.binding.setSurfaceSize(const Size(1200, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<SettingsBloc>.value(
            value: settingsBloc,
            child: Scaffold(
              body: PrimaryScrollController.none(
                child: TextSettingsTab(
                  isDialog: true,
                  scope: TextSettingsScope.book,
                  book: bookA,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return (bookA, bookB);
    }

    Future<void> tapRight(WidgetTester tester, Finder slider) async {
      await tester.tapAt(tester.getCenter(slider) + const Offset(150, 0));
      await tester.pump();
    }

    testWidgets('גודל המפרשים גלובלי ומרווח השורות נשאר שמור לספר', (
      tester,
    ) async {
      final (bookA, bookB) = await pumpTab(tester, perBook: true);
      final global = SettingsState.initial();

      await tapRight(tester, commentarySlider);
      await tapRight(tester, lineHeightSlider);

      verify(
        () => settingsBloc.add(any(that: isA<UpdateCommentatorsFontSize>())),
      ).called(1);
      verifyNever(() => settingsBloc.add(any(that: isA<UpdateLineHeight>())));
      final a = bookA.state as TextBookLoaded;
      expect(a.commentatorsFontSize, isNull);
      expect(a.lineHeight, greaterThan(global.lineHeight));
      final b = bookB.state as TextBookLoaded;
      expect(b.commentatorsFontSize, isNull);
      expect(b.lineHeight, isNull);

      // ונשמר לקובץ של ספר א, כך שייטען בפתיחה הבאה.
      Map<String, dynamic>? saved;
      // הכתיבה האמיתית לקובץ מתקדמת רק בזמן אמת, וההמשכים שלה רק ב-pump.
      for (var i = 0; i < 60 && (i < 10 || saved?['lineHeight'] == null); i++) {
        saved = await tester.runAsync<Map<String, dynamic>?>(() async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return PerBookSettings.loadSettings(PerBookSettings.bookKey(a.book));
        });
        await tester.pump();
      }
      expect(saved?['commentatorsFontSize'], a.commentatorsFontSize);
      expect(saved?['lineHeight'], a.lineHeight);
    });

    testWidgets('חזרה למרווח השורות הכללי מחזירה את הספר לרשת אותו', (
      tester,
    ) async {
      final changes = StreamController<SettingsState>();
      addTearDown(changes.close);
      final (bookA, _) = await pumpTab(
        tester,
        perBook: true,
        settingsChanges: changes.stream,
      );
      final global = SettingsState.initial().copyWith(
        enablePerBookSettings: true,
      );

      await tapRight(tester, commentarySlider);
      await tapRight(tester, lineHeightSlider);
      expect((bookA.state as TextBookLoaded).lineHeight, isNotNull);

      tester.widget<Slider>(commentarySlider).onChanged!(
        global.commentatorsFontSize,
      );
      tester.widget<Slider>(lineHeightSlider).onChanged!(global.lineHeight);
      await tester.pump();

      // null = הספר יורש, כך ששינוי כללי מאוחר חל עליו בלי טעינה מחדש.
      final a = bookA.state as TextBookLoaded;
      expect(a.commentatorsFontSize, isNull);
      expect(a.lineHeight, isNull);

      // שינוי כללי בזמן שהספר פתוח חל עליו מיד.
      changes.add(global.copyWith(commentatorsFontSize: 30, lineHeight: 1.8));
      await tester.pump();
      expect(tester.widget<Slider>(commentarySlider).value, 30);
      expect(tester.widget<Slider>(lineHeightSlider).value, 1.8);
    });

    testWidgets('כשהשמירה לספר כבויה — משנים את ההגדרה הכללית', (tester) async {
      final (bookA, _) = await pumpTab(tester, perBook: false);

      await tapRight(tester, commentarySlider);
      await tapRight(tester, lineHeightSlider);

      verify(
        () => settingsBloc.add(any(that: isA<UpdateCommentatorsFontSize>())),
      ).called(1);
      verify(
        () => settingsBloc.add(any(that: isA<UpdateLineHeight>())),
      ).called(1);
      expect((bookA.state as TextBookLoaded).commentatorsFontSize, isNull);
    });
  });
}

class _Repository extends TextBookRepository {
  _Repository({this.contentBarrier})
    : super(fileSystem: FileSystemData.instance);

  final Future<void>? contentBarrier;
  final contentStarted = Completer<void>();

  @override
  Future<bool> supportsContinuousReadingMode(TextBook book) async => false;

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async {
    if (!contentStarted.isCompleted) contentStarted.complete();
    await contentBarrier;
    return const BookContentRange(
      startLine: 0,
      endLine: 1,
      totalLines: 2,
      lines: ['שורה א', 'שורה ב'],
    );
  }

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];

  @override
  Future<String> getBookContent(TextBook book) async => 'שורה א\nשורה ב';

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => const [];

  @override
  Future<List<String>> getAvailableCommentators(TextBook book) async =>
      const [];
}
