import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/widgets/note_tile.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/personal_notes/widgets/personal_notes_sidebar.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../book_common/text_anchor/random_updates_model.dart'
    show FakeNotesDb;
import '../../test_helpers/memory_cache_provider.dart';

const _bookId = 'ספר בדיקה';

class _Repository extends PersonalNotesRepository {
  _Repository(this.notes);
  final List<PersonalNote> notes;

  @override
  Future<List<PersonalNote>> loadNotes(
    String bookId, {
    int? categoryId,
  }) async => notes;
}

/// הערות מגרסה קודמת, כפי שהן מוצגות ברשימה אחרי שהספר השתנה.
void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  Future<List<PersonalNote>> opened(List<List<String>> editions) async {
    final db = FakeNotesDb();
    final service = PersonalNotesService(database: db);
    final note = await service.createNote(
      bookId: _bookId,
      bookContent: editions.first.join('\n'),
      lineNumber: 2,
      content: 'תוכן',
      contentPlain: 'תוכן',
      contentFormat: PersonalNoteContentFormat.plain,
    );
    db.rows[note.id] = note.withoutEvidence();
    var notes = <PersonalNote>[];
    for (final lines in editions) {
      notes = await service.loadNotes(
        bookId: _bookId,
        bookContent: lines.join('\n'),
      );
    }
    return notes;
  }

  Future<void> pump(WidgetTester tester, List<PersonalNote> notes) async {
    final bloc = PersonalNotesBloc(repository: _Repository(notes));
    addTearDown(bloc.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: BlocProvider.value(
                  value: bloc,
                  child: PersonalNotesSidebar(
                    bookId: _bookId,
                    onNavigateToLine: (_, {note}) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // הערה בלי מיקום מוצגת כשהרשימה אינה מסוננת לטקסט הנראה.
    bloc.add(const ToggleShowOnlyVisible());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  const verse = 'ראשית הדברים';
  const twins = ['שער', verse, 'אמצע', verse, 'סוף'];

  testWidgets('מיקום משוער מוסבר, ומיקום ודאי מוצג כרגיל', (tester) async {
    await pump(tester, await opened([twins]));
    expect(
      find.textContaining(NotesMessages.notePlaceEstimated(2)),
      findsOneWidget,
    );
    expect(find.text('הערות חסרות מיקום'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await pump(
      tester,
      await opened([
        ['שער', verse, 'סוף'],
      ]),
    );
    expect(find.byType(NoteTile), findsOneWidget);
    expect(find.textContaining('משוער'), findsNothing);
  });

  testWidgets('חלונית הסימון בספר מסבירה מיקום משוער', (tester) async {
    Future<void> show(List<PersonalNote> notes) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PersonalNotesListView(notes: notes)),
      ),
    );
    await show(await opened([twins]));
    expect(find.text(NotesMessages.notePlaceEstimated(2)), findsOneWidget);
    await show(
      await opened([
        ['שער', verse, 'סוף'],
      ]),
    );
    expect(find.textContaining('משוער'), findsNothing);
  });

  testWidgets('כשאין דרך להכריע ההערה ברשימה, עם הסיבה והשורה שנשמרה', (
    tester,
  ) async {
    await pump(
      tester,
      await opened([
        twins,
        ['זר', verse, 'אחר', 'שער', verse, 'אמצע'],
      ]),
    );
    expect(
      find.text('${NotesMessages.notePlaceUndecided} · שורה קודמת: 2'),
      findsOneWidget,
    );
  });
}
