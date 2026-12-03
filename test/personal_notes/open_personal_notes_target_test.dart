import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/personal_notes/models/pdf_note_anchor.dart';
import 'package:otzaria/personal_notes/utils/open_personal_notes_target.dart';

class _RecordingPersonalNotesBloc
    extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _RecordingPersonalNotesBloc(super.initialState) {
    on<PersonalNotesEvent>((event, emit) => events.add(event));
  }

  final List<PersonalNotesEvent> events = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('יעד באותו קורא שומר סינון לפי שורותיו ומנקה חיפוש', () async {
    final bloc = _RecordingPersonalNotesBloc(
      const PersonalNotesState.initial().copyWith(
        bookId: 'ספר בדיקה',
        categoryId: 9,
        searchQuery: 'חיפוש קודם',
      ),
    );
    addTearDown(bloc.close);
    expect(bloc.state.visibleLineIndices, isEmpty);

    openPersonalNotesTarget(
      bloc,
      bookId: 'ספר בדיקה',
      categoryId: 9,
      lineNumber: 7,
      visibleLineIndices: const [6],
    );
    await Future<void>.delayed(Duration.zero);

    expect(bloc.events, [
      const UpdateSearchQuery(''),
      const LoadPersonalNotes('ספר בדיקה', categoryId: 9),
      const RequestExpandNotesForLine(7),
    ]);
  });

  for (final target in [
    (
      name: 'שורה מחוץ לתצוגה',
      bookId: 'ספר בדיקה',
      categoryId: 9,
      visibleLines: const [7],
      pdfAnchor: null,
    ),
    (
      name: 'ספר אחר באותה שורה',
      bookId: 'ספר אחר',
      categoryId: 9,
      visibleLines: const [6],
      pdfAnchor: null,
    ),
    (
      name: 'אותו שם בקטגוריה אחרת',
      bookId: 'ספר בדיקה',
      categoryId: 10,
      visibleLines: const [6],
      pdfAnchor: null,
    ),
    (
      name: 'תצוגה לא ידועה למרות מצב גלובלי ישן',
      bookId: 'ספר בדיקה',
      categoryId: 9,
      visibleLines: const <int>[],
      pdfAnchor: null,
    ),
    (
      name: 'נקודת PDF',
      bookId: 'ספר בדיקה',
      categoryId: 9,
      visibleLines: const [6],
      pdfAnchor: const PdfNoteAnchor(
        pageNumber: 7,
        x: .2,
        y: .8,
        documentId: 'user|document.pdf',
      ),
    ),
  ]) {
    test('חשיפת יעד עדיין מבטלת סינון: ${target.name}', () async {
      final bloc = _RecordingPersonalNotesBloc(
        const PersonalNotesState.initial().copyWith(
          bookId: 'ספר בדיקה',
          categoryId: 9,
          visibleLineIndices: const [6],
        ),
      );
      addTearDown(bloc.close);

      openPersonalNotesTarget(
        bloc,
        bookId: target.bookId,
        categoryId: target.categoryId,
        lineNumber: 7,
        visibleLineIndices: target.visibleLines,
        pdfAnchor: target.pdfAnchor,
      );
      await Future<void>.delayed(Duration.zero);

      expect(bloc.events, [
        const ToggleShowOnlyVisible(),
        LoadPersonalNotes(target.bookId, categoryId: target.categoryId),
        RequestExpandNotesForLine(7, pdfAnchor: target.pdfAnchor),
      ]);
    });
  }

  test('פתיחת יעד מנקה סינון, טוענת את ספר המפרש ומרחיבה את השורה', () async {
    final bloc = _RecordingPersonalNotesBloc(
      const PersonalNotesState.initial().copyWith(
        showOnlyVisible: true,
        searchQuery: 'חיפוש קודם',
      ),
    );
    addTearDown(bloc.close);

    openPersonalNotesTarget(
      bloc,
      bookId: 'רש"י',
      categoryId: 9,
      lineNumber: 7,
    );
    await Future<void>.delayed(Duration.zero);

    expect(bloc.events, hasLength(4));
    expect(bloc.events[0], isA<ToggleShowOnlyVisible>());
    expect(bloc.events[1], const UpdateSearchQuery(''));
    expect(bloc.events[2], const LoadPersonalNotes('רש"י', categoryId: 9));
    expect(bloc.events[3], const RequestExpandNotesForLine(7));
  });

  test('פתיחת PDF שומרת את הנקודה המדויקת בבקשת ההרחבה', () async {
    final bloc = _RecordingPersonalNotesBloc(
      const PersonalNotesState.initial().copyWith(showOnlyVisible: false),
    );
    addTearDown(bloc.close);
    const anchor = PdfNoteAnchor(
      pageNumber: 7,
      x: .2,
      y: .8,
      documentId: 'user|document.pdf',
    );
    openPersonalNotesTarget(
      bloc,
      bookId: 'ספר בדיקה',
      lineNumber: 7,
      pdfAnchor: anchor,
    );
    await Future<void>.delayed(Duration.zero);
    expect(bloc.events, [
      const LoadPersonalNotes('ספר בדיקה'),
      const RequestExpandNotesForLine(7, pdfAnchor: anchor),
    ]);
  });
}
