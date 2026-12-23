import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentators_tab_screen.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';
import '../../unit/mocks/mock_settings_repository.mocks.dart';

/// bloc של כרטיסיית המפרשים: נטען רק ב-LoadContent, כמו ה-bloc האמיתי.
class _LoadingTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _LoadingTextBookBloc(super.initialState, TextBookLoaded loaded) {
    on<TextBookEvent>((event, emit) {
      if (event is LoadContent) emit(loaded);
      if (event is LoadAllLinksForIndices) linkLoads.add(event.indices);
    });
  }

  final linkLoads = <List<int>>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// ספר → פרק (שורה 0) → קטעים. קטע 3 ארוך ונמשך על שורות 3–4.
List<TocEntry> _toc() {
  final root = TocEntry(text: 'ספר', index: 0);
  final chapter = TocEntry(text: 'פרק א', index: 0, level: 2, parent: root);
  root.children.add(chapter);
  for (final i in [1, 2, 3, 5, 6]) {
    chapter.children.add(
      TocEntry(text: 'קטע $i', index: i, level: 3, parent: chapter),
    );
  }
  return [root];
}

final _longLine = 'תחילת הקטע ${List.filled(20, 'מילה').join(' ')} סוף השורה';
const _continuation = 'המשך הקטע <b>בשורה השנייה</b>';

List<String> _content() => [
  for (var i = 0; i < 8; i++)
    i == 3
        ? _longLine
        : i == 4
        ? _continuation
        : 'שורה $i',
];

TextBookLoaded _loaded(TextBook book, {int index = 1}) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: _content(),
  fontSize: 25,
  showSplitView: false,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: _toc(),
  removeNikud: false,
  visibleIndices: [index],
  selectedIndex: index,
  selectedIndices: {index},
  searchText: '',
);

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  Future<void> pumpTab(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final book = TextBook(title: 'בראשית');
    final source = TextBookTab(
      book: book,
      index: 1,
      blocOverride: StubTextBookBloc(_loaded(book)),
    );
    addTearDown(source.dispose);
    final tabBloc = _LoadingTextBookBloc(
      TextBookInitial.named(book, 1, false, const []),
      _loaded(book),
    );
    final tab = CommentatorsTab(sourceTab: source, blocOverride: tabBloc);
    addTearDown(tab.dispose);
    final settings = SettingsBloc(repository: MockSettingsRepository());
    final notes = StubPersonalNotesBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await settings.close();
      await notes.close();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: Scaffold(
            body: CommentatorsTabScreen(tab: tab, openBookCallback: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byType(NavPanelToggleButton).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets(
    'ריחוף על קטע בעץ הקטעים מציג את כל הטקסט שלו (issue #7094)',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpTab(tester);
      final full = '$_longLine\nהמשך הקטע בשורה השנייה';
      // השורה בעץ מציגה רק את תחילת הקטע.
      final row = find.textContaining('תחילת הקטע');
      expect(row, findsOneWidget);
      expect(tester.widget<Text>(row).data, isNot(contains('סוף השורה')));

      // הריחוף על השורה מציג את כל הקטע: שתי השורות, בלי תגיות.
      expect(tester.getSemantics(row).tooltip, full);
      await tester.ensureVisible(row);
      await tester.pump();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(row));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(full), findsOneWidget);
      semantics.dispose();
    },
  );
}
