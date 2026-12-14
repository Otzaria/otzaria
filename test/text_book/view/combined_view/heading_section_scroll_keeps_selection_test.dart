import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_render.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';

/// לחיצה על כותרת (למשל "דף כו:") מסמנת את כל הקטע שתחתיה בפס בצד.
/// גלילה שמוציאה רק את שורת הכותרת מהתצוגה, כשהקטע המסומן עדיין נראה,
/// לא מבטלת את הסימון (issue #7278).
final List<String> _lines = [
  for (var i = 0; i < 300; i++)
    if (i == _heading)
      '<h2>דף כו:</h2>'
    else if (i == _sectionEnd + 1)
      '<h2>דף כז.</h2>'
    else
      'שורה $i בספר הבדיקה',
];

class _RecordingBloc extends TextBookBloc {
  _RecordingBloc(TextBookTab tab)
    : super(
        initialState: TextBookInitial.named(tab.book, 0, false, const []),
        repository: _Repository(),
        readingPosition: tab.lines.position,
        protectionLoader: (_) async => BookProtection.none,
        bookNotesLoader: (_) async => BookNotes.empty,
      );

  final List<UpdateSelectedIndex> events = [];

  @override
  void onEvent(TextBookEvent event) {
    super.onEvent(event);
    if (event is UpdateSelectedIndex) events.add(event);
  }
}

class _FileSystem implements FileSystemData {
  @override
  Future<bool> isTanachBook(
    String title, {
    int? categoryId,
    String? fileType,
  }) async => false;

  @override
  Future<Map<String, Map<String, dynamic>>> get metadata async => const {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repository implements TextBookRepository {
  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => [
    TocEntry(text: 'דף כו:', index: _heading, level: 2),
    TocEntry(text: 'דף כז.', index: _sectionEnd + 1, level: 2),
  ];

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async {
    final start = startLine.clamp(0, _lines.length - 1);
    final end = endLine.clamp(start, _lines.length - 1);
    return BookContentRange(
      startLine: start,
      endLine: end,
      totalLines: _lines.length,
      lines: _lines.sublist(start, end + 1),
    );
  }

  @override
  Future<bool> supportsContinuousReadingMode(TextBook book) async => true;

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _heading = 30;
const _sectionEnd = 90;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    final previous = FileSystemData.instance;
    FileSystemData.instance = _FileSystem();
    addTearDown(() => FileSystemData.instance = previous);
  });

  Future<(_RecordingBloc, TextBookTab)> mount(
    WidgetTester tester, {
    bool continuous = false,
  }) async {
    final tab = TextBookTab(book: TextBook(title: 'ספר קטעים'), index: 0);
    final bloc = _RecordingBloc(tab);
    final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
    final settings = StubSettingsBloc(SettingsState.initial());
    addTearDown(bloc.close);
    addTearDown(notes.close);
    addTearDown(settings.close);
    addTearDown(tab.dispose);
    bloc.add(
      const LoadContent(
        fontSize: 18,
        showSplitView: true,
        removeNikud: false,
        loadCommentators: false,
      ),
    );
    await tester.pump();
    expect(bloc.state, isA<TextBookLoaded>());
    if (continuous) {
      bloc.add(const ToggleContinuousReadingMode(true));
      await tester.pump();
    }
    final state = bloc.state as TextBookLoaded;
    expect(state.continuousReadingMode, continuous);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('he', 'IL'),
        supportedLocales: const [Locale('he', 'IL')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
            BlocProvider<SettingsBloc>.value(value: settings),
          ],
          child: Scaffold(
            body: CombinedView(
              data: state.content,
              openBookCallback: (_) {},
              openLeftPaneTab: (_, {searchText}) {},
              textSize: 18,
              showCommentaryAsExpansionTiles: false,
              tab: tab,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final jump = tab.lines.jumpToLine(_heading, alignment: 0);
    await tester.pumpAndSettle();
    await jump;
    await tester.pump(const Duration(milliseconds: 200));
    final top = tab.lines.position.value!;
    expect(top.topLine, _heading);
    // הקטע ארוך מהמסך: סופו מחוץ לתצוגה.
    expect(top.visibleLines, isNot(contains(_sectionEnd)));
    final heading = find.byWidgetPredicate(
      (widget) => widget is ReaderLineBlock && widget.lineIndex == _heading,
    );
    await tester.tap(heading);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(bloc.events.single, isA<SelectHeadingSection>());
    expect(
      (bloc.state as TextBookLoaded).selectedHeadingSectionEnd,
      _sectionEnd,
    );
    bloc.events.clear();
    return (bloc, tab);
  }

  Future<void> scrollBy(WidgetTester tester, double dy) async {
    final list = find.byType(Scrollable).first;
    await tester.drag(list, Offset(0, -dy));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
  }

  for (final continuous in [false, true]) {
    testWidgets(
      'גלילה שמוציאה רק את הכותרת משאירה את הקטע מסומן (#7278, רציף: $continuous)',
      (tester) async {
        final (bloc, tab) = await mount(tester, continuous: continuous);

        await scrollBy(tester, 200);
        await scrollBy(tester, 40);

        final visible = tab.lines.position.value!.visibleLines;
        expect(visible.first, greaterThan(_heading + 3));
        expect(visible, contains(_heading + 20));
        expect(bloc.events, isEmpty);
        final state = bloc.state as TextBookLoaded;
        expect(state.visibleIndices, visible);
        expect(state.selectedIndex, _heading);
        expect(state.selectedIndices, contains(_heading + 20));
      },
    );
  }

  testWidgets('גלילה אל מעבר לסוף הקטע מבטלת את הסימון', (tester) async {
    final (bloc, tab) = await mount(tester);

    for (var i = 0; i < 6; i++) {
      await scrollBy(tester, 500);
    }

    final visible = tab.lines.position.value!.visibleLines;
    expect(visible.every((line) => line > _sectionEnd), isTrue);
    expect(bloc.events.map((e) => e.index), [null]);
    expect((bloc.state as TextBookLoaded).selectedIndex, isNull);
  });
}
