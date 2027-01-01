import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/core/ui_snack.dart' show navigatorKey;
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/models/personal_note_edit.dart'
    show NoteSaveCancelled, PersonalNoteEditTransfer;
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/services/personal_note_draft_service.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart'
    show NoteWordsNotFoundError;
import 'package:otzaria/personal_notes/widgets/personal_note_editor.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor_dialog.dart';
import 'package:otzaria/widgets/dialogs/confirmation_dialog.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

/// פותח עורך בחלונית הערות פעילה, או דיאלוג בלי לשנות את מצב החלוניות.
Future<void> createPersonalNote(
  BuildContext context, {
  required bool isNotesPanelOpen,
  required String bookId,
  required int lineNumber,
  String title = 'הערה חדשה',
  int? categoryId,
  String? referenceText,
  String? selectedText,
  int? selectionColumn,
  String? sourceSelectedText,
  int? sourceSelectionOffset,
  bool punctuationHidden = false,
  PdfNoteAnchor? pdfAnchor,
  VoidCallback? openNotesPanel,
  PersonalNotesRepository? repository,
}) async {
  final bloc = context.read<PersonalNotesBloc?>();
  StartCreatingPersonalNote request([PersonalNoteEditTransfer? transfer]) =>
      StartCreatingPersonalNote(
        bookId: bookId,
        lineNumber: lineNumber,
        referenceText: referenceText,
        selectedText: selectedText,
        selectionColumn: selectionColumn,
        sourceSelectedText: sourceSelectedText,
        sourceSelectionOffset: sourceSelectionOffset,
        punctuationHidden: punctuationHidden,
        pdfAnchor: pdfAnchor,
        editTransfer: transfer,
      );
  void loadTarget(PersonalNotesBloc notesBloc) {
    if (notesBloc.state.bookId != bookId ||
        notesBloc.state.categoryId != categoryId) {
      notesBloc.add(LoadPersonalNotes(bookId, categoryId: categoryId));
    }
  }

  if (isNotesPanelOpen) {
    final notesBloc = bloc ?? context.read<PersonalNotesBloc>();
    if (openNotesPanel != null) {
      openNotesPanel();
      // מעבר מהערות מפרש לספר הראשי מעדכן את יעד ה-sidebar. נותנים לו
      // להשלים את ביטול העורך הקודם לפני הבקשה החדשה.
      await WidgetsBinding.instance.endOfFrame;
      if (!context.mounted) return;
    }
    loadTarget(notesBloc);
    notesBloc.add(request());
    return;
  }

  final notesRepository = repository ?? PersonalNotesRepository();
  Future<void> save(PersonalNoteEditorResult result) => saveNewPersonalNote(
    context,
    result,
    repository: notesRepository,
    bookId: bookId,
    lineNumber: lineNumber,
    selectedText: selectedText,
    selectionColumn: selectionColumn,
    sourceSelectedText: sourceSelectedText,
    sourceSelectionOffset: sourceSelectionOffset,
    punctuationHidden: punctuationHidden,
    categoryId: categoryId,
    pdfAnchor: pdfAnchor,
  );

  await showNewPersonalNoteDialog(
    context,
    bookId: bookId,
    categoryId: categoryId,
    lineNumber: lineNumber,
    title: title,
    referenceText: referenceText,
    pdfAnchor: pdfAnchor,
    linkableNotes: bloc?.state.bookId == bookId
        ? [...bloc!.state.locatedNotes, ...bloc.state.missingNotes]
        : const [],
    onSave: save,
    onMoveToSidePanel: openNotesPanel == null || bloc == null
        ? null
        : (edit) {
            final transfer = PersonalNoteEditTransfer(edit, categoryId, save);
            return bloc.transferEdit(
              transfer,
              () => request(transfer),
              prepare: () async {
                if (!context.mounted) return false;
                openNotesPanel();
                await WidgetsBinding.instance.endOfFrame;
                if (!context.mounted || bloc.isClosed || !transfer.isPending) {
                  return false;
                }
                loadTarget(bloc);
                return true;
              },
            );
          },
  );
}

/// שומר הערה חדשה. כשהמילים שנבחרו לא אותרו בספר, או שהבחירה היא חלק מכמה
/// שורות, שואל אם לשמור על השורות בשלמותן;
/// ביטול זורק [NoteSaveCancelled], והעורך נשאר פתוח עם מה שנכתב.
Future<void> saveNewPersonalNote(
  BuildContext context,
  PersonalNoteEditorResult result, {
  required PersonalNotesRepository repository,
  required String bookId,
  required int lineNumber,
  String? selectedText,
  int? selectionColumn,
  String? sourceSelectedText,
  int? sourceSelectionOffset,
  bool punctuationHidden = false,
  int? categoryId,
  PdfNoteAnchor? pdfAnchor,
}) async {
  Future<void> create({
    required int line,
    int? endLine,
    required bool onWords,
    bool requireWords = false,
  }) => repository.createNote(
    bookId: bookId,
    lineNumber: line,
    endLineNumber: endLine,
    content: result.content,
    contentPlain: result.contentPlain,
    contentFormat: result.contentFormat,
    tags: result.tags,
    selectedText: onWords ? selectedText : null,
    selectionColumn: onWords ? selectionColumn : null,
    sourceSelectedText: onWords ? sourceSelectedText : null,
    sourceSelectionOffset: onWords ? sourceSelectionOffset : null,
    punctuationHidden: punctuationHidden,
    categoryId: categoryId,
    pdfAnchor: pdfAnchor,
    requireWordAnchor: requireWords,
  );

  try {
    await create(
      line: lineNumber,
      onWords: true,
      requireWords:
          pdfAnchor == null && (selectedText?.trim().isNotEmpty ?? false),
    );
  } on NoteWordsNotFoundError catch (error) {
    final line = error.lineNumber;
    // טקסט הספר לא נקרא: המילים אינן נשמרות כהערה על מספר השורה.
    if (line == null) throw StateError(NotesMessages.bookTextUnavailable);
    final endLine = error.endLineNumber;
    if (endLine == null || !error.wholeLines) {
      final dialogContext = context.mounted
          ? context
          : navigatorKey.currentContext;
      if (dialogContext == null || !dialogContext.mounted) rethrow;
      final confirmed = await showConfirmationDialog(
        context: dialogContext,
        title: endLine == null ? 'המילים לא אותרו בספר' : 'הבחירה חוצה שורות',
        content: endLine == null
            ? 'לא נמצא המקום המדויק של המילים שנבחרו. לשמור הערה על השורה?'
            : 'הערה על כמה שורות חלה על כולן בשלמותן, ולא רק על החלק שנבחר. '
                  'לשמור כך?',
        confirmText: endLine == null ? 'הערה על השורה' : 'הערה על כל השורות',
        icon: FluentIcons.note_add_24_regular,
      );
      if (confirmed != true) throw const NoteSaveCancelled();
    }
    await create(line: line, endLine: endLine, onWords: false);
  }
}

/// דיאלוג הערה חדשה בשורה [lineNumber], עם [initialEdit] שהועברה מעורך
/// אחר, או עם הטיוטה השמורה שלה אם יש.
Future<void> showNewPersonalNoteDialog(
  BuildContext context, {
  required String bookId,
  int? categoryId,
  required int lineNumber,
  String title = 'הערה חדשה',
  String? referenceText,
  PdfNoteAnchor? pdfAnchor,
  PersonalNoteEditorResult? initialEdit,
  List<PersonalNote> linkableNotes = const [],
  required Future<void> Function(PersonalNoteEditorResult) onSave,
  PersonalNoteMoveCallback? onMoveToSidePanel,
}) async {
  final draft = initialEdit != null
      ? null
      : await PersonalNoteDraftService().loadDraft(
          bookId: bookId,
          categoryId: categoryId,
          lineNumber: lineNumber,
          pdfAnchor: pdfAnchor,
        );
  if (!context.mounted) return;
  await showDialogUntilTornDown<PersonalNoteEditorResult>(
    context: context,
    builder: (_) => PersonalNoteEditorDialog(
      title: title,
      referenceText: referenceText,
      icon: FluentIcons.note_add_24_regular,
      bookId: bookId,
      categoryId: categoryId,
      draftLineNumber: lineNumber,
      pdfAnchor: pdfAnchor,
      initialContent: initialEdit?.content ?? draft?.content ?? '',
      initialContentPlain: initialEdit?.contentPlain,
      initialContentFormat:
          initialEdit?.contentFormat ??
          draft?.contentFormat ??
          PersonalNoteContentFormat.plain,
      initialTags: initialEdit?.tags ?? draft?.tags ?? const [],
      linkableNotes: linkableNotes,
      onSave: onSave,
      onMoveToSidePanel: onMoveToSidePanel,
    ),
  );
}

/// מצב החלונית בפועל, לקריאה בעת קיצור מקלדת מהמסך העוטף.
abstract interface class PersonalNotesPanelVisibility {
  bool get isPersonalNotesPanelOpen;

  void revealPersonalNotesTarget(
    String bookId,
    int? categoryId,
    int lineNumber,
  );
}

/// תפריט מפרש יכול להופיע בכמה מסכי קריאה. משתמשים בפאנל של המסך הקרוב
/// בלבד, וקוראים את מצבו בעת הפעולה — גם אם כרטיס המפרש נשמר במטמון.
PersonalNotesPanelVisibility? findPersonalNotesPanel(BuildContext context) {
  PersonalNotesPanelVisibility? panel;
  context.visitAncestorElements((element) {
    if (element is StatefulElement) {
      final Object state = element.state;
      if (state is PersonalNotesPanelVisibility) {
        panel = state;
        return false;
      }
    }
    return true;
  });
  return panel;
}
