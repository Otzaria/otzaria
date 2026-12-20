import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_actions.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_note_requests.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/marker/view/reader/marker_notes_section.dart';
import 'package:otzaria/marker/view/widgets/marker_note_view.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor.dart';
import 'package:otzaria/personal_notes/widgets/commentary_notes_section.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/widgets/personal_notes_sidebar.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';

import 'marker_test_helpers.dart';

class _FakePersonalNotesBloc
    extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _FakePersonalNotesBloc(String search)
    : super(
        PersonalNotesState(
          isLoading: false,
          bookId: '',
          locatedNotes: const [],
          missingNotes: const [],
          errorMessage: null,
          filteredLocatedNotes: const [],
          filteredMissingNotes: const [],
          searchQuery: search,
        ),
      ) {
    on<PersonalNotesEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _FakeSettingsBloc() : super(SettingsState.initial()) {
    on<SettingsEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _EmptyNotesRepository extends PersonalNotesRepository {
  @override
  Future<List<PersonalNote>> loadNotes(
    String bookId, {
    int? categoryId,
  }) async => const [];
}

const _line = 'בראשית ברא אלהים את השמים ואת הארץ';

void main() {
  late Directory hiveDir;
  late MarkerDatabase db;
  late MarkerBookCache previous;
  late MarkerRepository repository;

  setUp(() async {
    hiveDir = await Directory.systemTemp.createTemp('marker_notes_');
    Hive.init(hiveDir.path);
    await Hive.openBox<dynamic>(HiveCache.keyName);
    await Settings.init(cacheProvider: HiveCache());
    MarkerSettings.instance.reload();
    final store = openTestMarkerStore();
    db = store.db;
    repository = store.repository;
    previous = MarkerBookCache.instance;
    MarkerBookCache.instance = MarkerBookCache(
      repository: store.repository,
      changes: store.changes,
    );
    await store.repository.importHighlights([
      MarkerHighlight(
        id: 'p3',
        bookTitle: 'ספר',
        bookUid: null,
        segments: [segmentFor(3, _line, 'אלהים')],
        pdf: true,
        text: 'אלהים',
        colorId: 'yellow',
        colorHex: '#F1E784',
        note: const MarkerNote(content: 'הערה בעמוד', plain: 'הערה בעמוד'),
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
      MarkerHighlight(
        id: 'p5',
        bookTitle: 'ספר',
        bookUid: null,
        segments: [segmentFor(5, _line, 'הארץ')],
        pdf: true,
        text: 'הארץ',
        colorId: 'green',
        colorHex: '#A5D6A7',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    ]);
    await MarkerBookCache.instance.ensureLoaded('ספר', null, pdf: true);
  });

  tearDown(() async {
    MarkerNoteRequests.reset();
    MarkerBookCache.instance.dispose();
    MarkerBookCache.instance = previous;
    db.close();
    await Hive.close();
    await hiveDir.delete(recursive: true);
  });

  Future<void> pump(
    WidgetTester tester, {
    String search = '',
    required void Function(int) onNavigate,
    double width = 400,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<PersonalNotesBloc>.value(
                value: _FakePersonalNotesBloc(search),
              ),
              BlocProvider<SettingsBloc>.value(value: _FakeSettingsBloc()),
            ],
            child: SingleChildScrollView(
              child: Align(
                alignment: Alignment.topRight,
                child: SizedBox(
                  width: width,
                  child: MarkerNotesSection(
                    book: PdfBook(title: 'ספר', path: 'C:/books/ספר.pdf'),
                    pdf: true,
                    onNavigate: onNavigate,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('a PDF lists only marks with notes and opens their page', (
    tester,
  ) async {
    int? page;
    await pump(tester, onNavigate: (value) => page = value);
    await tester.pumpAndSettle();
    expect(find.text('הערות על סימונים'), findsOneWidget);
    expect(find.text('הערה בעמוד', findRichText: true), findsOneWidget);
    expect(find.text('הארץ'), findsNothing);
    await tester.tap(find.text('אלהים'));
    expect(page, 3);
  });

  testWidgets('the notes search filters the marks too', (tester) async {
    await pump(tester, search: 'אחר', onNavigate: (_) {});
    await tester.pumpAndSettle();
    expect(find.text('הערות על סימונים'), findsNothing);
  });

  testWidgets('hiding the marks in all books hides their notes too', (
    tester,
  ) async {
    await pump(tester, onNavigate: (_) {});
    await tester.pumpAndSettle();
    expect(find.text('הערות על סימונים'), findsOneWidget);
    await tester.runAsync(
      () => MarkerSettings.instance.setShowHighlights(false),
    );
    await tester.pump();
    expect(find.text('הערות על סימונים'), findsNothing);
    await tester.runAsync(
      () => MarkerSettings.instance.setShowHighlights(true),
    );
    await tester.pump();
    expect(find.text('הערות על סימונים'), findsOneWidget);
  });

  testWidgets('hiding the marks of this book hides their notes too', (
    tester,
  ) async {
    await pump(tester, onNavigate: (_) {});
    await tester.pumpAndSettle();
    expect(find.text('הערות על סימונים'), findsOneWidget);
    // ספר טקסט באותה כותרת אינו הספר הזה.
    await tester.runAsync(
      () => MarkerSettings.instance.setBookHidden('ספר', true),
    );
    await tester.pump();
    expect(find.text('הערות על סימונים'), findsOneWidget);
    await tester.runAsync(
      () => MarkerSettings.instance.setBookHidden('ספר', true, pdf: true),
    );
    await tester.pump();
    expect(find.text('הערות על סימונים'), findsNothing);
    await tester.runAsync(
      () => MarkerSettings.instance.setBookHidden('ספר', false, pdf: true),
    );
    await tester.pump();
    expect(find.text('הערות על סימונים'), findsOneWidget);
  });

  testWidgets('notes on a commentary are rows under its name', (tester) async {
    final commentary = TextBook(title: 'רש"י על ספר');
    await tester.runAsync(() async {
      await repository.importHighlights([
        highlightFor(
          'c1',
          [segmentFor(2, _line, 'השמים')],
          book: commentary.title,
          uid: null,
          text: 'השמים',
          note: const MarkerNote(content: 'הערה במפרש', plain: 'הערה במפרש'),
        ),
        highlightFor(
          'c2',
          [segmentFor(4, _line, 'הארץ')],
          book: commentary.title,
          uid: null,
          text: 'הארץ',
        ),
      ]);
      await MarkerBookCache.instance.ensureLoaded(commentary.title, null);
    });
    (TextBook, int)? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MarkerCommentaryNoteTiles(
              commentaries: [commentary],
              onNavigate: (book, section) => opened = (book, section),
              builder: (context, tiles) => CommentaryNotesSection(
                bookIds: [commentary.title],
                loader: (_, {categoryId}) async => const [],
                revision: ValueNotifier(0),
                onOpenNote: (_, _) {},
                extraTiles: tiles,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('הערות על המפרשים המוצגים'), findsOneWidget);
    expect(find.text(commentary.title), findsOneWidget);
    expect(find.text('הערה במפרש'), findsOneWidget);
    // סימון בלי הערה אינו ברשימה.
    expect(find.text('הארץ', findRichText: true), findsNothing);
    await tester.tap(find.text('הערה במפרש'));
    expect(opened, (commentary, 2));
    // הסימונים במפרש הזה מוסתרים: גם ההערות עליהם.
    await tester.runAsync(
      () => MarkerSettings.instance.setBookHidden(commentary.title, true),
    );
    await tester.pumpAndSettle();
    expect(find.text('הערה במפרש'), findsNothing);
    await tester.runAsync(
      () => MarkerSettings.instance.setBookHidden(commentary.title, false),
    );
    await tester.pumpAndSettle();
    expect(find.text('הערה במפרש'), findsOneWidget);
    await tester.runAsync(
      () => MarkerSettings.instance.setShowHighlights(false),
    );
    await tester.pumpAndSettle();
    expect(find.text('הערות על המפרשים המוצגים'), findsNothing);
  });

  testWidgets('a request opens the editor in the card, also for a new note', (
    tester,
  ) async {
    await pump(tester, onNavigate: (_) {});
    await tester.pumpAndSettle();
    // לסימון p5 אין הערה, ולכן הוא אינו ברשימה עד שמבקשים להוסיף לו.
    expect(find.text('הארץ'), findsNothing);
    MarkerNoteRequests.open('p5');
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(MarkerNoteRequests.isShown('p5'), isTrue);
    expect(find.text('הערה חדשה לסימון'), findsOneWidget);
    // טיימרי העורך (פוקוס, שמירת טיוטה).
    await tester.pump(const Duration(seconds: 1));

    // החלונית נבנית מחדש (למשל כשהיא נפתחת): הכרטיס החדש לוקח את העורך.
    await tester.pumpWidget(const SizedBox());
    expect(MarkerNoteRequests.isShown('p5'), isFalse);
    await pump(tester, onNavigate: (_) {});
    await tester.pump();
    await tester.pump();
    expect(find.text('הערה חדשה לסימון'), findsOneWidget);
    // העורך נלקח שוב לפני שהיה נסגר כעזוב.
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('הערה חדשה לסימון'), findsOneWidget);

    MarkerNoteRequests.close('p5');
    await tester.pump();
    expect(find.text('הערה חדשה לסימון'), findsNothing);
    expect(find.text('הארץ'), findsNothing);
  });

  Widget tabs({required bool firstActive}) => MaterialApp(
    home: Scaffold(
      body: MultiBlocProvider(
        providers: [
          BlocProvider<PersonalNotesBloc>.value(
            value: _FakePersonalNotesBloc(''),
          ),
          BlocProvider<SettingsBloc>.value(value: _FakeSettingsBloc()),
        ],
        // אותו ספר בשתי כרטיסיות; רק אחת מהן פעילה.
        child: Column(
          children: [
            for (final first in [true, false])
              Expanded(
                key: ValueKey(first),
                child: TickerMode(
                  enabled: first == firstActive,
                  child: SingleChildScrollView(
                    child: MarkerNotesSection(
                      book: PdfBook(title: 'ספר', path: 'C:/books/ספר.pdf'),
                      pdf: true,
                      onNavigate: (_) {},
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  testWidgets('only the active tab shows the editor, and it moves with it', (
    tester,
  ) async {
    await tester.pumpWidget(tabs(firstActive: true));
    MarkerNoteRequests.open('p5');
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(MarkerNoteRequests.isShown('p5'), isTrue);
    expect(find.text('הערה חדשה לסימון'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));

    // הכרטיסייה השנייה נעשית פעילה: העורך עובר אליה.
    await tester.pumpWidget(tabs(firstActive: false));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(MarkerNoteRequests.isShown('p5'), isTrue);
    expect(find.text('הערה חדשה לסימון'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('an editor that no card shows is closed', (tester) async {
    await pump(tester, onNavigate: (_) {});
    MarkerNoteRequests.open('p5');
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // החלונית נסגרה.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
    expect(MarkerNoteRequests.editing.value, isEmpty);
  });

  testWidgets(
    'a pane with thousands of noted marks builds only the cards on screen',
    (
      tester,
    ) async {
      const count = 3000;
      await tester.runAsync(() async {
        await repository.importHighlights([
          for (var i = 0; i < count; i++)
            MarkerHighlight(
              id: 'n$i',
              bookTitle: 'ספר',
              bookUid: null,
              segments: [segmentFor(10 + i, _line, 'השמים')],
              pdf: true,
              text: 'השמים',
              colorId: 'yellow',
              colorHex: '#F1E784',
              note: MarkerNote(content: 'הערה $i', plain: 'הערה $i'),
              createdAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
            ),
        ]);
        await MarkerBookCache.instance.ensureLoaded('ספר', null, pdf: true);
      });
      final notesBloc = PersonalNotesBloc(repository: _EmptyNotesRepository());
      addTearDown(notesBloc.close);
      final watch = Stopwatch()..start();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<PersonalNotesBloc>.value(value: notesBloc),
                  BlocProvider<SettingsBloc>.value(value: _FakeSettingsBloc()),
                ],
                child: PersonalNotesSidebar(
                  bookId: 'ספר',
                  isPdf: true,
                  onNavigateToLine: (_, {note}) {},
                  header: MarkerNotesSection(
                    book: PdfBook(title: 'ספר', path: 'C:/books/ספר.pdf'),
                    pdf: true,
                    onNavigate: (_) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      // אין הערות אישיות; החלונית נבנית כשהטעינה שלהן מסתיימת.
      for (var i = 0; i < 100; i++) {
        final state = notesBloc.state;
        if (state.bookId == 'ספר' && !state.isLoading) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pump();
      watch.stop();
      final built = find
          .byType(MarkerNoteCard, skipOffstage: false)
          .evaluate()
          .length;
      // ignore: avoid_print
      print(
        'marker notes pane: $count noted marks, $built cards built, '
        '${watch.elapsedMilliseconds} ms',
      );
      expect(find.text('הערות על סימונים'), findsOneWidget);
      expect(built, lessThan(40));

      // עריכה של הערה רחוקה: הרשימה גוללת לכרטיס, שנבנה ומציג את העורך.
      MarkerNoteRequests.open('n2500');
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      expect(find.text('עריכת הערה לסימון'), findsOneWidget);
      expect(MarkerNoteRequests.isShown('n2500'), isTrue);
      await tester.pump(const Duration(seconds: 1));
      MarkerNoteRequests.close('n2500');
      await tester.pump();

      // החיפוש מסנן את כל הסימונים; חיפוש שכבר נעשה אינו מנרמל אותם שוב.
      notesBloc.add(const UpdateSearchQuery('הערה 2999'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(MarkerNoteCard), findsOneWidget);
      final searches = Stopwatch()..start();
      for (var i = 0; i < 20; i++) {
        notesBloc.add(UpdateSearchQuery(i.isEven ? 'הערה 2998' : 'הערה 2999'));
        await tester.pump();
      }
      searches.stop();
      // ignore: avoid_print
      print(
        'marker notes pane: 20 searches, ${searches.elapsedMilliseconds} ms',
      );
      expect(find.byType(MarkerNoteCard), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('a long note is shown short, with a button to show it all', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 300,
              child: CollapsibleMarkerNote(
                child: Column(
                  children: [
                    for (var i = 0; i < 12; i++) Text('שורה $i'),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('הצגת ההערה כולה'), findsOneWidget);
    expect(
      tester.getSize(find.byType(CollapsibleMarkerNote)).height,
      lessThan(CollapsibleMarkerNote.collapsedHeight + 60),
    );
    await tester.tap(find.text('הצגת ההערה כולה'));
    await tester.pumpAndSettle();
    expect(find.text('הצגה מקוצרת'), findsOneWidget);
    expect(find.text('שורה 11'), findsOneWidget);
  });

  testWidgets('a short note has no expand button', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CollapsibleMarkerNote(child: Text('הערה קצרה')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('הצגת ההערה כולה'), findsNothing);
  });

  testWidgets('a narrow pane folds the card actions into one menu', (
    tester,
  ) async {
    await pump(tester, onNavigate: (_) {}, width: 250);
    await tester.pumpAndSettle();
    expect(find.byTooltip('פעולות נוספות'), findsOneWidget);
    expect(find.byTooltip('שינוי הצבע'), findsNothing);
    await pump(tester, onNavigate: (_) {}, width: 400);
    await tester.pumpAndSettle();
    expect(find.byTooltip('שינוי הצבע'), findsOneWidget);
    expect(find.byTooltip('שינוי המיקום'), findsOneWidget);
    expect(find.byTooltip('מחיקה'), findsOneWidget);
  });

  group('saving from the note editor', () {
    const result = PersonalNoteEditorResult(
      content: 'הערה חדשה',
      contentPlain: 'הערה חדשה',
      contentFormat: PersonalNoteContentFormat.plain,
      tags: ['לעיון'],
    );

    Future<void> save(MarkerHighlight mark) => saveMarkerNoteFromEditor(
      null,
      mark,
      result,
      actions: MarkerActions(repository: repository),
      repository: repository,
    );

    test('writes the note and the tags typed in the editor', () async {
      await save((await repository.get('p5'))!);
      final saved = (await repository.get('p5'))!;
      expect(saved.note?.plain, 'הערה חדשה');
      expect(saved.tags, ['לעיון']);
    });

    test(
      'a mark changed elsewhere is not overwritten without a screen',
      () async {
        final stale = (await repository.get('p3'))!;
        await repository.setNote(
          'p3',
          const MarkerNote(content: 'מחלון אחר', plain: 'מחלון אחר'),
        );
        await expectLater(save(stale), throwsA(isA<MarkerNoteNotSaved>()));
        expect((await repository.get('p3'))!.note?.plain, 'מחלון אחר');
      },
    );

    test('a mark deleted elsewhere keeps the editor open', () async {
      final mark = (await repository.get('p5'))!;
      await repository.delete(['p5']);
      await expectLater(save(mark), throwsA(isA<MarkerNoteNotSaved>()));
    });
  });
}
