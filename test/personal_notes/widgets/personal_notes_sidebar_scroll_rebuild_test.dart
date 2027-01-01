import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart' as widgets show debugOnRebuildDirtyWidget;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/widgets/note_tile.dart';
import 'package:otzaria/personal_notes/widgets/notes_search_header.dart';
import 'package:otzaria/personal_notes/widgets/personal_notes_sidebar.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// גלילה בקורא בונה מחדש את הכותרת ואת כרטיסי ההערות רק כשהיא משנה את
/// ההערות המוצגות: לא כשהסינון "רק לטקסט הנראה" כבוי, ולא כשאותן הערות
/// נשארות גלויות.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  PersonalNote note(int line) => PersonalNote(
    id: 'note-$line',
    bookId: 'ספר בדיקה',
    lineNumber: line,
    displayTitle: 'הערה בשורה $line',
    lastKnownLineNumber: line,
    status: PersonalNoteStatus.located,
    content: 'תוכן $line',
    contentPlain: 'תוכן $line',
    contentFormat: PersonalNoteContentFormat.plain,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );

  Future<(PersonalNotesBloc, EmittingStubTextBookBloc)> pumpSidebar(
    WidgetTester tester,
  ) async {
    final notesBloc = PersonalNotesBloc(
      repository: _FakeRepository([for (var i = 1; i <= 40; i++) note(i)]),
    );
    addTearDown(notesBloc.close);
    final textBookBloc = EmittingStubTextBookBloc(_loaded(const [0, 1, 2]));
    addTearDown(textBookBloc.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<PersonalNotesBloc>.value(value: notesBloc),
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
            ],
            child: PersonalNotesSidebar(
              bookId: 'ספר בדיקה',
              onNavigateToLine: (_, {note}) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (notesBloc, textBookBloc);
  }

  Future<Map<Type, int>> countScrollRebuilds(
    WidgetTester tester,
    EmittingStubTextBookBloc textBookBloc,
    List<List<int>> steps,
  ) async {
    final counts = <Type, int>{};
    widgets.debugOnRebuildDirtyWidget = (element, builtOnce) {
      final type = element.widget.runtimeType;
      if (type == NoteTile || type == NotesSearchHeader) {
        counts[type] = (counts[type] ?? 0) + 1;
      }
    };
    addTearDown(() => widgets.debugOnRebuildDirtyWidget = null);
    for (final lines in steps) {
      textBookBloc.emitState(_loaded(lines));
      await tester.pump();
      await tester.pump();
    }
    widgets.debugOnRebuildDirtyWidget = null;
    return counts;
  }

  testWidgets('בלי סינון: גלילה אינה בונה מחדש את הכותרת ואת הכרטיסים', (
    tester,
  ) async {
    final (_, textBookBloc) = await pumpSidebar(tester);
    await tester.tap(find.text('הצג רק הערות לטקסט הנראה'));
    await tester.pumpAndSettle();
    expect(find.text('40/40'), findsOneWidget);

    final counts = await countScrollRebuilds(tester, textBookBloc, [
      for (var first = 3; first < 30; first += 3) [first, first + 1, first + 2],
    ]);

    expect(counts[NotesSearchHeader] ?? 0, 0);
    expect(counts[NoteTile] ?? 0, 0);
    expect(find.text('40/40'), findsOneWidget);
    expect(find.text('הערה בשורה 1'), findsOneWidget);
  });

  testWidgets('עם סינון: גלילה שאינה משנה את ההערות המוצגות אינה בונה מחדש', (
    tester,
  ) async {
    final (_, textBookBloc) = await pumpSidebar(tester);
    expect(find.text('3/40'), findsOneWidget);

    // שורות בלי הערות נכנסות ויוצאות, ואותן שלוש הערות נשארות גלויות
    final counts = await countScrollRebuilds(tester, textBookBloc, [
      for (var extra = 100; extra < 109; extra++) [0, 1, 2, extra],
    ]);

    expect(counts[NotesSearchHeader] ?? 0, 0);
    expect(counts[NoteTile] ?? 0, 0);
    expect(find.text('3/40'), findsOneWidget);
  });

  testWidgets('עם סינון: גלילה עדיין מחליפה את ההערות המוצגות', (
    tester,
  ) async {
    final (_, textBookBloc) = await pumpSidebar(tester);
    expect(find.text('הערה בשורה 2'), findsOneWidget);
    expect(find.text('3/40'), findsOneWidget);

    textBookBloc.emitState(_loaded(const [20, 21]));
    await tester.pumpAndSettle();

    expect(find.text('הערה בשורה 2'), findsNothing);
    expect(find.text('הערה בשורה 21'), findsOneWidget);
    expect(find.text('2/40'), findsOneWidget);

    // כיבוי הסינון אחרי גלילה וחזרה אליו משתמשים בשורות הנוכחיות
    await tester.tap(find.text('הצג רק הערות לטקסט הנראה'));
    await tester.pumpAndSettle();
    textBookBloc.emitState(_loaded(const [30]));
    await tester.pumpAndSettle();
    expect(find.text('40/40'), findsOneWidget);
    await tester.tap(find.text('הצג רק הערות לטקסט הנראה'));
    await tester.pumpAndSettle();
    expect(find.text('1/40'), findsOneWidget);
    expect(find.text('הערה בשורה 31'), findsOneWidget);
  });
}

class _FakeRepository extends PersonalNotesRepository {
  _FakeRepository(this.notes);

  final List<PersonalNote> notes;

  @override
  Future<List<PersonalNote>> loadNotes(
    String bookId, {
    int? categoryId,
  }) async => notes;
}

TextBookLoaded _loaded(List<int> visibleIndices) => TextBookLoaded(
  book: TextBook(title: 'ספר בדיקה'),
  showLeftPane: false,
  content: const ['שורה א', 'שורה ב'],
  fontSize: 18,
  showSplitView: true,
  showPageShapeView: false,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const <Link>[],
  visibleLinks: const <Link>[],
  linksByLine: const {},
  tableOfContents: const [],
  removeNikud: false,
  visibleIndices: visibleIndices,
  selectedIndex: null,
  searchText: '',
);
