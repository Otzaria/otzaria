import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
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
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

import '../../test_helpers/context_menu_description.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  // issue #7280: בספר מפרש, כותרת שמסמנת קטע שלם (למשל עמוד) לא הציגה
  // "מעבר למקור" ו"מפרשים נוספים", כי המקור נלקח משורת הכותרת בלבד.
  for (final pageShape in [false, true]) {
    group(pageShape ? 'צורת הדף' : 'מפרשים בצד', () {
      testWidgets('תפריט כותרת בספר מפרש מציג מעבר למקור של הקטע', (
        tester,
      ) async {
        final fixture = await _pump(tester, pageShape: pageShape);
        await _openHeadingMenu(tester);

        expect(find.text('מעבר למקור: ברכות ב.'), findsOneWidget);
        expect(find.textContaining('מפרשים נוספים על ברכות'), findsOneWidget);
        expect(find.text('מעבר למקור: ברכות ג.'), findsNothing);
        expect(fixture.repository.calls, [(start: 0, end: 2)]);
      });

      testWidgets('תפריט כותרת: מקור מהשאילתה כשאינו בחלון הטעינה', (
        tester,
      ) async {
        final linksReady = Completer<void>();
        final fixture = await _pump(
          tester,
          pageShape: pageShape,
          windowLinks: false,
          linksReady: linksReady.future,
        );
        await _openHeadingMenu(tester);

        final source = find.textContaining('מעבר למקור: ברכות');
        final siblings = find.textContaining('מפרשים נוספים על ברכות');
        expect(source, findsNothing);
        expect(siblings, findsNothing);
        linksReady.complete();
        await tester.pumpAndSettle();

        expect(source, findsOneWidget);
        expect(siblings, findsOneWidget);
        await tester.tap(siblings);
        await tester.pumpAndSettle();
        expect(find.textContaining('ריטב״א'), findsOneWidget);
        expect(fixture.repository.siblingSources, [(title: 'ברכות', index: 9)]);
      });

      testWidgets('תפריט פסקה רגילה ממשיך להציג את המקור של אותה פסקה', (
        tester,
      ) async {
        await _pump(tester, pageShape: pageShape);
        final descriptions = describeContextMenu(await _menu(tester, 2));

        expect(descriptions, contains('מעבר למקור: ברכות ב:'));
        expect(descriptions, isNot(contains('מעבר למקור: ברכות ב.')));
      });
    });
  }
}

Future<void> _openHeadingMenu(WidgetTester tester) async {
  final center = tester.getCenter(find.byType(AppContextMenuRegion).first);
  final gesture = await tester.createGesture(
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryButton,
  );
  await gesture.addPointer(location: center);
  addTearDown(gesture.removePointer);
  await gesture.down(center);
  await gesture.up();
  await tester.pumpAndSettle();
}

const _content = [
  '<h2>דף ב עמוד א</h2>',
  'דיבור ראשון',
  'דיבור שני',
  '<h2>דף ב עמוד ב</h2>',
  'דיבור בעמוד הבא',
];

Map<int, List<Link>> _sources() => {
  2: [_source(2, 'ברכות ב.', 10)],
  3: [_source(3, 'ברכות ב:', 20)],
  5: [_source(5, 'ברכות ג.', 30)],
};

Link _source(int line, String heRef, int index2) => Link(
  heRef: heRef,
  index1: line,
  path2: 'ברכות',
  index2: index2,
  connectionType: LinkTypes.source,
);

Future<_Fixture> _pump(
  WidgetTester tester, {
  required bool pageShape,
  double width = 900,
  double textScale = 1,
  bool processSelections = false,
  bool windowLinks = true,
  Future<void>? linksReady,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 700));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final repository = _Repository(linksReady);
  final book = TextBook(title: 'רשב"א על ברכות');
  final bloc = _RecordingBloc(
    TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: _content,
      fontSize: 18,
      showSplitView: false,
      showPageShapeView: pageShape,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      commentatorsLoaded: true,
      links: const [],
      visibleLinks: const [],
      linksByLine: windowLinks ? _sources() : const {},
      tableOfContents: [
        TocEntry(text: 'דף ב עמוד א', index: 0, level: 2),
        TocEntry(text: 'דף ב עמוד ב', index: 3, level: 2),
      ],
      removeNikud: false,
      visibleIndices: const [0],
      selectedIndex: null,
      searchText: '',
    ),
    repository,
    processSelections: processSelections,
  );
  final settingsBloc = StubSettingsBloc(SettingsState.initial());
  final notesBloc = StubPersonalNotesBloc(const PersonalNotesState.initial());
  final tab = TextBookTab(book: book, index: 0);
  final fixture = _Fixture(bloc, repository);

  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
    tab.dispose();
    await bloc.close();
    await settingsBloc.close();
    await notesBloc.close();
  });

  final viewer = pageShape
      ? SimpleTextViewer(
          content: _content,
          fontSize: 18,
          openBookCallback: (opened) => opened.dispose(),
          isMainText: true,
          onOpenCommentatorsPane: () {},
          onOpenCommentatorsPaneWithFilter: () {},
          onOpenSidebarTab: (_) => fixture.linksPaneOpens++,
        )
      : CombinedView(
          data: _content,
          openBookCallback: (opened) => opened.dispose(),
          openLeftPaneTab: (_, {searchText}) {},
          textSize: 18,
          showCommentaryAsExpansionTiles: false,
          onOpenCommentatorsPane: () {},
          onOpenCommentatorsPaneWithFilter: () {},
          onOpenLinksPane: () => fixture.linksPaneOpens++,
          tab: tab,
        );

  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
      ),
      home: MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: bloc),
          BlocProvider<PersonalNotesBloc>.value(value: notesBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
        ],
        child: Scaffold(body: viewer),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fixture;
}

Future<List<AppContextMenuEntry>> _menu(WidgetTester tester, int index) async {
  final finder = find.byType(AppContextMenuRegion).at(index);
  List<AppContextMenuEntry> build() {
    final region = tester.widget<AppContextMenuRegion>(finder);
    return region.menuBuilder(tester.element(finder), tester.getCenter(finder));
  }

  build();
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pump();
  return build();
}

class _Fixture {
  _Fixture(this.bloc, this.repository);

  final _RecordingBloc bloc;
  final _Repository repository;
  int linksPaneOpens = 0;
}

class _RecordingBloc extends TextBookBloc {
  _RecordingBloc(
    TextBookLoaded loaded,
    TextBookRepository repository, {
    required this.processSelections,
  }) : super(
         initialState: TextBookInitial.named(loaded.book, 0, false, const []),
         repository: repository,
       ) {
    emit(loaded);
  }

  final bool processSelections;
  final received = <TextBookEvent>[];

  TextBookLoaded get loaded => state as TextBookLoaded;

  void setActiveCommentators(List<String> titles) =>
      emit(loaded.copyWith(activeCommentators: titles));

  @override
  void add(TextBookEvent event) {
    received.add(event);
    if (processSelections && event is UpdateSelectedIndex) {
      super.add(event);
    }
  }
}

class _Repository implements TextBookRepository {
  _Repository(this.linksReady);

  final Future<void>? linksReady;
  final calls = <({int start, int end})>[];
  final siblingSources = <({String title, int index})>[];

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    calls.add((start: startIndex, end: endIndex));
    if (linksReady case final ready?) await ready;
    return [
      for (final MapEntry(key: line, value: links) in _sources().entries)
        if (line >= startIndex + 1 && line <= endIndex + 1) ...links,
    ];
  }

  @override
  Future<List<Link>> getSiblingCommentaries({
    required String sourceBookTitle,
    required int? sourceCategoryId,
    required int sourceLineIndex,
    required String currentBookTitle,
    required int? currentCategoryId,
    BookSource sourceBookSource = BookSource.official,
    BookSource currentBookSource = BookSource.official,
    bool requireExactLine = false,
  }) async {
    siblingSources.add((title: sourceBookTitle, index: sourceLineIndex));
    return [
      Link(
        heRef: 'ריטב״א',
        index1: sourceLineIndex + 1,
        path2: 'ריטב״א',
        index2: 10,
        connectionType: LinkTypes.commentary,
      ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
