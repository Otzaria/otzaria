import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/note_collection_utils.dart';

/// טוען ספר בלשונית ההערות ומבקש להרחיב את הערות השורה שנבחרה.
void openPersonalNotesTarget(
  PersonalNotesBloc bloc, {
  required String bookId,
  required int lineNumber,
  int? categoryId,
  PdfNoteAnchor? pdfAnchor,
  Iterable<int> visibleLineIndices = const [],
}) {
  final state = bloc.state;
  final targetIsVisible =
      pdfAnchor == null &&
      state.bookId == bookId &&
      state.categoryId == categoryId &&
      visibleLineIndices.contains(lineNumber - 1);
  if (state.showOnlyVisible && !targetIsVisible) {
    bloc.add(const ToggleShowOnlyVisible());
  }
  if (state.searchQuery.isNotEmpty) {
    bloc.add(const UpdateSearchQuery(''));
  }
  bloc.add(LoadPersonalNotes(bookId, categoryId: categoryId));
  bloc.add(RequestExpandNotesForLine(lineNumber, pdfAnchor: pdfAnchor));
}

/// מודיע שהספר נפתח במיקום משוער של [note], מחוץ לחלונית שמסבירה אותו.
void showEstimatedPlace(PersonalNote note) {
  if (noteEstimatedPlace(note) case final text?) UiSnack.show(text);
}
