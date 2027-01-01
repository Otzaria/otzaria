import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search.dart';
import 'package:otzaria/personal_notes/services/personal_note_draft_service.dart';
import 'package:otzaria/personal_notes/utils/note_collection_utils.dart';
import 'package:otzaria/personal_notes/utils/open_personal_notes_target.dart';
import 'package:otzaria/personal_notes/utils/personal_note_source_link.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor_dialog.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_view_dialog.dart';
import 'package:otzaria/personal_notes/widgets/personal_notes_sidebar.dart'
    show openNoteLink;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

/// לפעולות ולצילום העורך יש דור ולקוח משלהם. רענון עוגנים או תוצאות אינו
/// מבטל פתיחה שכבר ביקש המשתמש; החלפת שאילתה או הסרת המדור כן מבטלות אותה.
class PersonalNotesResultActions {
  PersonalNotesResultActions({required this.repository, required this.refresh})
    : _snapshot = repository.createSearch();

  final PersonalNotesRepository repository;
  final VoidCallback refresh;
  final PersonalNotesSearch _snapshot;
  PersonalNotesSearchCancellation? _snapshotCancellation;
  int _generation = 0;
  bool _disposed = false;

  bool _current(int generation) => !_disposed && generation == _generation;

  void invalidate() {
    _generation++;
    _snapshotCancellation?.cancel();
  }

  Future<void> dispose() {
    _disposed = true;
    invalidate();
    return _snapshot.dispose();
  }

  Future<PersonalNote?> _resolve(
    BuildContext context,
    String id,
    int generation,
  ) async {
    final stored = await repository.loadStoredNote(id);
    if (!context.mounted || !_current(generation)) return null;
    if (stored == null) {
      UiSnack.show(NotesMessages.noteNoLongerExists);
      refresh();
      return null;
    }
    final library = context.read<LibraryBloc?>()?.state.library;
    final book = library == null || stored.isGeneralNote
        ? null
        : personalNoteSourceBook(library, stored);
    // הערה כללית או ממקור שאינו זמין עדיין ניתנת לקריאה ולעריכה. אין
    // לטעון ספר אחר בעל שם דומה כדי ליישב את העוגן שלה.
    if (book == null) return stored;
    final revision = repository.localSearchRevision;
    final notes = await repository.loadNotes(
      stored.bookId,
      categoryId: book.categoryId,
    );
    if (!context.mounted || !_current(generation)) return null;
    final current = notes.where((note) => note.id == id).firstOrNull;
    // יישוב עוגנים עשוי לכתוב גם להערה אחרת בספר בלי לפרסם התראה.
    if (current != stored || revision != repository.localSearchRevision) {
      refresh();
    }
    return current;
  }

  Future<void> view(BuildContext context, PersonalNote hit) async {
    invalidate();
    final generation = _generation;
    try {
      final note = await _resolve(context, hit.id, generation);
      if (!context.mounted || !_current(generation) || note == null) return;
      await showPersonalNoteViewDialog(
        context,
        note,
        subtitleFor: (shown) => shown.isGeneralNote
            ? null
            : [
                personalNotesBookDisplayTitle(shown.bookId),
                ?noteEstimatedPlace(shown),
              ].join(' · '),
        findNote: (id) => _resolve(context, id, generation),
        onEdit: (shown) {
          if (!context.mounted || !_current(generation)) return;
          unawaited(edit(context, shown));
        },
        onOpenInBook: (shown) {
          if (!context.mounted || !_current(generation)) return;
          unawaited(openInBook(context, shown));
        },
        onLinkTap: (source, url) {
          if (!context.mounted || !_current(generation)) return;
          unawaited(
            openNoteLink(
              context,
              url,
              source.bookId,
              (line, {note}) {
                if (!context.mounted || !_current(generation)) return;
                unawaited(
                  openInBook(
                    context,
                    note ?? source,
                    linkedLine: line,
                  ),
                );
              },
              sourceNote: source,
            ),
          );
        },
      );
    } catch (error) {
      if (context.mounted && _current(generation)) {
        UiSnack.showError(NotesMessages.notesListLoadError(error));
      }
    }
  }

  Future<void> edit(BuildContext context, PersonalNote original) async {
    invalidate();
    final generation = _generation;
    final token = _snapshotCancellation = PersonalNotesSearchCancellation();
    try {
      final note = await _resolve(context, original.id, generation);
      if (!context.mounted || !_current(generation) || note == null) return;
      final library = context.read<LibraryBloc?>()?.state.library;
      final categoryId = library == null
          ? null
          : personalNoteSourceBook(library, note)?.categoryId;
      final draft = await PersonalNoteDraftService().loadDraft(
        bookId: note.bookId,
        categoryId: categoryId,
        noteId: note.id,
      );
      if (!context.mounted || !_current(generation)) return;
      final notes = await _snapshot.snapshot(cancellation: token);
      if (!context.mounted || !_current(generation)) return;
      final current = notes.where((value) => value.id == note.id).firstOrNull;
      if (current == null || current.bookId != note.bookId) {
        refresh();
        UiSnack.show(NotesMessages.noteNoLongerExists);
        return;
      }
      await showDialogUntilTornDown<PersonalNoteEditorResult>(
        context: context,
        builder: (_) => PersonalNoteEditorDialog(
          title: context.settingsText('ערוך הערה'),
          initialContent: draft?.content ?? current.content,
          initialContentPlain: draft?.contentPlain ?? current.contentPlain,
          initialContentFormat: draft?.contentFormat ?? current.contentFormat,
          initialTags: draft?.tags ?? current.tags,
          referenceText: current.displayTitle,
          icon: FluentIcons.edit_24_regular,
          bookId: current.bookId,
          categoryId: categoryId,
          draftNoteId: current.id,
          linkableNotes: notes,
          onSave: (result) async {
            token.throwIfCancelled();
            if (!_current(generation)) {
              throw const PersonalNotesSearchCancelled();
            }
            final latest = await repository.loadStoredNote(current.id);
            token.throwIfCancelled();
            if (!_current(generation)) {
              throw const PersonalNotesSearchCancelled();
            }
            if (latest == null) {
              throw StateError(NotesMessages.noteNoLongerExists);
            }
            if (latest.bookId != current.bookId) {
              throw StateError(NotesMessages.noteMovedToDifferentBook);
            }
            await repository.persistNote(
              bookId: current.bookId,
              categoryId: categoryId,
              noteId: current.id,
              originalNote: current,
              content: result.content,
              contentPlain: result.contentPlain,
              contentFormat: result.contentFormat,
              tags: result.tags,
            );
          },
        ),
      );
    } on PersonalNotesSearchCancelled {
      // פעולה חדשה או סגירת המדור שייכות לדור אחר.
    } catch (error) {
      if (context.mounted && _current(generation)) {
        UiSnack.showError(NotesMessages.notesListLoadError(error));
      }
    } finally {
      if (_current(generation)) _snapshotCancellation = null;
    }
  }

  Future<void> openInBook(
    BuildContext context,
    PersonalNote original, {
    int? linkedLine,
  }) async {
    invalidate();
    final generation = _generation;
    try {
      final note = await _resolve(context, original.id, generation);
      if (!context.mounted || !_current(generation) || note == null) return;
      if (note.isGeneralNote || (linkedLine == null && !note.hasLocation)) {
        UiSnack.show(NotesMessages.noteHasNoLocation);
        return;
      }
      final library = context.read<LibraryBloc?>()?.state.library;
      if (library == null) {
        UiSnack.show(NotesMessages.libraryNotLoadedYet);
        return;
      }
      final book = personalNoteSourceBook(library, note);
      if (book == null) {
        UiSnack.show(
          NotesMessages.bookNotFound(
            personalNotesBookDisplayTitle(note.bookId),
          ),
        );
        return;
      }
      final coordinator = bookOpenCoordinatorOf(context);
      final line = linkedLine ?? note.pdfAnchor?.pageNumber ?? note.lineNumber!;
      final tab = coordinator.buildTab(
        book,
        book is PdfBook ? line : (line - 1).clamp(0, 1 << 30),
        '',
        explicitIndex: true,
        requiresStableLayout: true,
        selectLine: book is! PdfBook,
      );
      if (tab is PdfBookTab && linkedLine == null && note.pdfAnchor != null) {
        tab.requestPersonalNoteNavigation(note.pdfAnchor!);
      }
      if (linkedLine == null) showEstimatedPlace(note);
      coordinator.openTab(tab, navigateToPositionIfReused: true);
    } catch (error) {
      if (context.mounted && _current(generation)) {
        UiSnack.showError(NotesMessages.notesListLoadError(error));
      }
    }
  }
}
