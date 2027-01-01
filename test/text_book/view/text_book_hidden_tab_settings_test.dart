import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/models/index_update_mode.dart';
import 'package:otzaria/indexing/models/indexing_resource_policy.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/personal_notes_system.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart'
    hide UpdateFontSize;
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// טאב רקע לא מעבד שינויי הגדרות (גופן, ניקוד, פיסוק) בכל שינוי, אלא פעם אחת
/// כשהוא מוצג, ולפני הפריים שמציג אותו.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => registerFallbackValue(const UpdateFontSize(0)));

  late FocusRepository focusRepository;
  late _TestBookmarkBloc bookmarkBloc;
  late PersonalNotesBloc personalNotesBloc;
  late TourCubit tourCubit;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
    focusRepository = FocusRepository()..resetForTesting();
    bookmarkBloc = _TestBookmarkBloc();
    personalNotesBloc = PersonalNotesBloc();
    tourCubit = TourCubit();
  });

  tearDown(() async {
    await bookmarkBloc.close();
    await personalNotesBloc.close();
    await tourCubit.close();
    focusRepository.resetForTesting();
  });

  Future<
    ({
      _MockTextBookBloc bloc,
      TextBookTab tab,
      TextBookTab other,
      _TestTabsBloc tabsBloc,
      _TestSettingsBloc settingsBloc,
      ValueNotifier<bool> shown,
    })
  >
  pumpHiddenTab(
    WidgetTester tester, {
    Stream<TextBookState> states = const Stream.empty(),
    TextBookState Function(TextBook book)? initialState,
  }) async {
    final book = TextBook(title: 'ספר בדיקה');
    final bloc = _MockTextBookBloc();
    when(() => bloc.isClosed).thenReturn(false);
    whenListen(
      bloc,
      states,
      initialState:
          initialState?.call(book) ?? _loadedState(book, fontSize: 18),
    );
    final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
    final otherBook = TextBook(title: 'ספר אחר');
    final otherBloc = _MockTextBookBloc();
    whenListen(
      otherBloc,
      const Stream<TextBookState>.empty(),
      initialState: _loadedState(otherBook, fontSize: 18),
    );
    final other = TextBookTab(
      book: otherBook,
      index: 0,
      blocOverride: otherBloc,
    );
    final tabsBloc = _TestTabsBloc(
      TabsState(tabs: [other, tab], currentTabIndex: 0),
    );
    final settingsBloc = _TestSettingsBloc(SettingsState.initial());
    final shown = ValueNotifier(false);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await bloc.close();
      await otherBloc.close();
      await tabsBloc.close();
      await settingsBloc.close();
      shown.dispose();
      tab.dispose();
      other.dispose();
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<FocusRepository>.value(value: focusRepository),
          ChangeNotifierProvider<ShamorZachorDataProvider>.value(
            value: _FakeShamorZachorDataProvider(),
          ),
          ChangeNotifierProvider<ShamorZachorProgressProvider>.value(
            value: _FakeShamorZachorProgressProvider(),
          ),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<BookmarkBloc>.value(value: bookmarkBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<TourCubit>.value(value: tourCubit),
          ],
          child: MaterialApp(
            // כמו ב-ReadingScreen: טאב רקע מקבל TickerMode כבוי.
            home: ValueListenableBuilder<bool>(
              valueListenable: shown,
              builder: (_, isShown, child) =>
                  TickerMode(enabled: isShown, child: child!),
              child: TextBookViewerBloc(
                tab: tab,
                isInCombinedView: false,
                openBookCallback: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    return (
      bloc: bloc,
      tab: tab,
      other: other,
      tabsBloc: tabsBloc,
      settingsBloc: settingsBloc,
      shown: shown,
    );
  }

  testWidgets('טאב רקע מחיל גודל גופן פעם אחת, כשבוחרים בו ולפני הפריים', (
    tester,
  ) async {
    final h = await pumpHiddenTab(tester);

    for (final size in [24.0, 26.0, 28.0, 30.0]) {
      h.settingsBloc.emitStateForTest(
        SettingsState.initial().copyWith(fontSize: size),
      );
      await tester.pump();
    }
    verifyNever(() => h.bloc.add(any(that: isA<UpdateFontSize>())));

    // הבחירה בטאב: ה-TabsBloc מודיע לפני שה-ReadingScreen בונה אותו.
    h.tabsBloc.emitForTest(
      TabsState(tabs: [h.other, h.tab], currentTabIndex: 1),
    );
    await tester.idle();
    verify(() => h.bloc.add(const UpdateFontSize(30))).called(1);

    h.shown.value = true;
    await tester.pump();
    verifyNever(() => h.bloc.add(any(that: isA<UpdateFontSize>())));
  });

  testWidgets('טאב רקע שמוצג בלי שינוי ב-TabsBloc מחיל את השינוי בהצגה', (
    tester,
  ) async {
    final h = await pumpHiddenTab(tester);

    h.settingsBloc.emitStateForTest(
      SettingsState.initial().copyWith(fontSize: 30),
    );
    await tester.pump();
    verifyNever(() => h.bloc.add(any(that: isA<UpdateFontSize>())));

    h.shown.value = true;
    await tester.pump();
    verify(() => h.bloc.add(const UpdateFontSize(30))).called(1);
  });

  testWidgets('גודל גופן המפרשים בטאב רקע מוחל בהצגה, יחד עם גודל הגוף', (
    tester,
  ) async {
    final h = await pumpHiddenTab(tester);
    final initial = SettingsState.initial();

    h.settingsBloc.emitStateForTest(
      initial.copyWith(commentatorsFontSize: 31),
    );
    await tester.pump();
    h.settingsBloc.emitStateForTest(
      initial.copyWith(commentatorsFontSize: 33, fontSize: 29),
    );
    await tester.pump();
    verifyNever(() => h.bloc.add(any(that: isA<UpdateBookReadingMetrics>())));

    h.shown.value = true;
    await tester.pump();
    verify(
      () =>
          h.bloc.add(const UpdateBookReadingMetrics(commentatorsFontSize: 33)),
    ).called(1);
    verify(() => h.bloc.add(const UpdateFontSize(29))).called(1);
  });

  testWidgets('חזרה לברירת המחדל בטאב רקע מבטלת גודל גופן מקומי', (
    tester,
  ) async {
    final initial = SettingsState.initial();
    final h = await pumpHiddenTab(
      tester,
      initialState: (book) => _loadedState(
        book,
        fontSize: initial.fontSize + 2,
      ).copyWith(commentatorsFontSize: initial.commentatorsFontSize + 2),
    );

    h.settingsBloc.emitStateForTest(
      initial.copyWith(
        fontSize: initial.fontSize + 4,
        commentatorsFontSize: initial.commentatorsFontSize + 4,
      ),
    );
    await tester.pump();
    h.settingsBloc.emitStateForTest(initial);
    await tester.pump();
    verifyNever(() => h.bloc.add(any(that: isA<UpdateFontSize>())));
    verifyNever(() => h.bloc.add(any(that: isA<UpdateBookReadingMetrics>())));

    h.shown.value = true;
    await tester.pump();
    verify(() => h.bloc.add(UpdateFontSize(initial.fontSize))).called(1);
    verify(
      () => h.bloc.add(
        UpdateBookReadingMetrics(
          commentatorsFontSize: initial.commentatorsFontSize,
        ),
      ),
    ).called(1);
  });

  testWidgets('הטאב הנוכחי מתחת למסך מכסה (TickerMode כבוי) מחיל מיד', (
    tester,
  ) async {
    final h = await pumpHiddenTab(tester);
    // הטאב נבחר אבל מכוסה (הגדרות פתוחות מעליו): TickerMode עדיין כבוי.
    h.tabsBloc.emitForTest(
      TabsState(tabs: [h.other, h.tab], currentTabIndex: 1),
    );
    await tester.pump();

    h.settingsBloc.emitStateForTest(
      SettingsState.initial().copyWith(fontSize: 27),
    );
    await tester.pump();
    verify(() => h.bloc.add(const UpdateFontSize(27))).called(1);
  });

  testWidgets('שינוי הגדרה שאף ספר לא מציג (גיבוי, עדכונים, כלים) לא בונה מחדש '
      'את הקורא', (tester) async {
    final h = await pumpHiddenTab(tester);
    h.shown.value = true;
    await tester.pump();
    await tester.pump();
    var readerBuilds = 0;
    var rebuilt = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      // כל רכיב בתוך הטאב: הקורא, השורות וסרגל הכלים.
      if (element.debugGetCreatorChain(200).contains('TextBookViewerBloc')) {
        rebuilt++;
      }
      if (element.widget is BlocBuilder<SettingsBloc, SettingsState> &&
          element.debugGetCreatorChain(2).contains('LineScrollScope')) {
        readerBuilds++;
      }
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    // כל אחת מאלה נשמרת בלחיצה אחת במסך ההגדרות, בזמן שהספרים פתוחים.
    final initial = SettingsState.initial();
    final changes = <SettingsState>[
      initial.copyWith(autoBackupFrequency: 'daily'),
      initial.copyWith(backupPath: '/backups'),
      initial.copyWith(backupRetentionProfile: 'long'),
      initial.copyWith(backupSections: const {'notes': false}),
      initial.copyWith(autoSync: !initial.autoSync),
      initial.copyWith(updateCheckFrequency: 'never'),
      initial.copyWith(downloadsWifiOnly: !initial.downloadsWifiOnly),
      initial.copyWith(
        softwareAndBookUpdatesEnabled: !initial.softwareAndBookUpdatesEnabled,
      ),
      initial.copyWith(unusedPluginsNotice: !initial.unusedPluginsNotice),
      initial.copyWith(indexPdfBooks: !initial.indexPdfBooks),
      initial.copyWith(
        indexUpdateMode: IndexUpdateMode.values.firstWhere(
          (mode) => mode != initial.indexUpdateMode,
        ),
      ),
      initial.copyWith(
        indexingResourceMode: IndexingResourceMode.values.firstWhere(
          (mode) => mode != initial.indexingResourceMode,
        ),
      ),
      initial.copyWith(hiddenBuiltInToolIds: const {'gematria'}),
      initial.copyWith(builtInToolsOrder: const ['calendar', 'gematria']),
      initial.copyWith(builtInToolsPinnedToNavRail: const {'calendar'}),
      initial.copyWith(showOtzarHachochma: !initial.showOtzarHachochma),
      initial.copyWith(showHebrewBooks: !initial.showHebrewBooks),
      initial.copyWith(showExternalBooks: !initial.showExternalBooks),
      initial.copyWith(showLocalHebrewBooks: !initial.showLocalHebrewBooks),
      initial.copyWith(hebrewBooksPath: '/hebrewbooks'),
      initial.copyWith(
        mergeUserBooksIntoLibrary: !initial.mergeUserBooksIntoLibrary,
      ),
      initial.copyWith(
        protectedModePasswordSet: !initial.protectedModePasswordSet,
      ),
    ];
    for (final changed in changes) {
      h.settingsBloc.emitStateForTest(changed);
      await tester.pump();
      await tester.pump();
      h.settingsBloc.emitStateForTest(initial);
      await tester.pump();
      await tester.pump();
    }
    expect(readerBuilds, 0);
    expect(rebuilt, 0);

    // הגדרה שהקורא מציג עדיין בונה אותו מחדש.
    h.settingsBloc.emitStateForTest(initial.copyWith(fontBold: true));
    await tester.pump();
    await tester.pump();
    expect(readerBuilds, 1);
  });

  testWidgets('שינוי גודל הגופן הכללי בלבד לא בונה מחדש את הקורא', (
    tester,
  ) async {
    final h = await pumpHiddenTab(tester);
    var readerBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is BlocBuilder<SettingsBloc, SettingsState> &&
          element.debugGetCreatorChain(2).contains('LineScrollScope')) {
        readerBuilds++;
      }
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    final bigger = SettingsState.initial().fontSize + 4;

    h.settingsBloc.emitStateForTest(
      SettingsState.initial().copyWith(fontSize: bigger),
    );
    await tester.pump();
    await tester.pump();
    expect(readerBuilds, 0);

    // שינוי של הגדרה אחרת עדיין בונה את הקורא מחדש.
    h.settingsBloc.emitStateForTest(
      SettingsState.initial().copyWith(fontSize: bigger, fontBold: true),
    );
    await tester.pump();
    await tester.pump();
    expect(readerBuilds, 1);
  });

  testWidgets('גופן אחר מצויר בלי לטעון מחדש את הספר', (
    tester,
  ) async {
    final h = await pumpHiddenTab(tester);
    const first = 'TaameyDavidCLM';
    const second = 'FrankRuhlCLM';
    expect(SettingsState.initial().fontFamily, isNot(first));

    // טאב רקע: הקורא אינו צריך טעינה של הספר כדי לצייר בגופן אחר.
    h.settingsBloc.emitStateForTest(
      SettingsState.initial().copyWith(fontFamily: first),
    );
    await tester.pump();
    verifyNever(() => h.bloc.add(any(that: isA<LoadContent>())));

    h.tabsBloc.emitForTest(
      TabsState(tabs: [h.other, h.tab], currentTabIndex: 1),
    );
    h.shown.value = true;
    await _pumpLines(tester);
    expect(_fontFamiliesOf(tester, 'שורה א'), {first});

    // טאב מוצג: גם כאן אין טעינה, והשורות מצוירות מיד בגופן החדש.
    h.settingsBloc.emitStateForTest(
      SettingsState.initial().copyWith(fontFamily: second),
    );
    await tester.pump();
    await tester.pump();
    verifyNever(() => h.bloc.add(any(that: isA<LoadContent>())));
    expect(_fontFamiliesOf(tester, 'שורה א'), {second});
  });

  testWidgets('טעינת ספר אחרי שינוי גודל הגופן לוקחת את הגודל החדש', (
    tester,
  ) async {
    final states = StreamController<TextBookState>();
    addTearDown(states.close);
    final h = await pumpHiddenTab(
      tester,
      states: states.stream,
      initialState: (book) => TextBookInitial(book, 0, false, const []),
    );
    h.settingsBloc.emitStateForTest(
      SettingsState.initial().copyWith(fontSize: 30),
    );
    await tester.pump();

    // לפני טעינה ה-bloc שומר את העדכון בלי לפלוט מצב חדש.
    verify(() => h.bloc.add(const UpdateFontSize(30))).called(1);

    // ה-builder של הקורא רץ שוב במצב התחלתי בלי שה-SettingsBloc בנה אותו.
    states.add(TextBookInitial(h.tab.book, 0, false, const []));
    await tester.pump();

    final loads = verify(
      () => h.bloc.add(captureAny(that: isA<LoadContent>())),
    ).captured.cast<LoadContent>();
    expect(loads.last.fontSize, 30);
  });
}

/// השורות של הקורא נבנות כמה פריימים אחרי שהטאב מוצג.
Future<void> _pumpLines(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// משפחות הגופן של ה-RichText שמציג את [text].
Set<String?> _fontFamiliesOf(WidgetTester tester, String text) {
  final families = <String?>{};
  final richTexts = find.byWidgetPredicate((widget) => widget is RichText);
  for (final rich in tester.widgetList<RichText>(richTexts)) {
    if (!rich.text.toPlainText().contains(text)) continue;
    rich.text.visitChildren((span) {
      if (span is TextSpan && span.text != null) {
        families.add(span.style?.fontFamily ?? rich.text.style?.fontFamily);
      }
      return true;
    });
  }
  return families;
}

TextBookLoaded _loadedState(TextBook book, {required double fontSize}) {
  return TextBookLoaded(
    book: book,
    showLeftPane: false,
    content: const ['שורה א', 'שורה ב', 'שורה ג'],
    fontSize: fontSize,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const <Link>[],
    visibleLinks: const <Link>[],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    removePunctuation: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
    currentTitle: 'סימן א',
    searchMode: SearchMode.exact,
  );
}

class _MockTextBookBloc extends MockBloc<TextBookEvent, TextBookState>
    implements TextBookBloc {}

class _TestSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _TestSettingsBloc(super.initialState) {
    on<SettingsEvent>((event, emit) {});
  }

  void emitStateForTest(SettingsState state) => emit(state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TestTabsBloc(super.initialState);

  void emitForTest(TabsState state) => emit(state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestBookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _TestBookmarkBloc() : super(BookmarkState.initial());

  @override
  bool addBookmark({
    required String ref,
    required Book book,
    required int index,
    List<String>? commentatorsToShow,
    BookmarkTargetKind targetKind = BookmarkTargetKind.book,
    String? label,
    String? workspaceId,
    ReadingAnchor? readingAnchor,
  }) {
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeShamorZachorDataProvider extends ShamorZachorDataProvider {
  @override
  bool get hasData => false;

  @override
  Future<void> ensureLoaded() async {}
}

class _FakeShamorZachorProgressProvider extends ShamorZachorProgressProvider {
  @override
  Future<void> ensureLoaded() async {}
}
