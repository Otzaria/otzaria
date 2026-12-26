import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/messages/marker_messages.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_actions.dart';
import 'package:otzaria/marker/services/marker_note_requests.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_note_draft_service.dart';
import 'package:otzaria/personal_notes/utils/create_personal_note.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor_dialog.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

/// ההערה של [mark] כהערה אישית, לתצוגה ולעורך של ההערות האישיות. null כשאין
/// לסימון הערה.
PersonalNote? markerNoteAsPersonalNote(MarkerHighlight mark) {
  final note = mark.note;
  if (note == null) return null;
  return PersonalNote(
    id: markerNoteDraftId(mark),
    bookId: mark.bookTitle,
    lineNumber: mark.sectionStart + 1,
    lastKnownLineNumber: null,
    status: PersonalNoteStatus.located,
    content: note.content,
    contentPlain: note.plain,
    contentFormat: note.format,
    tags: mark.tags,
    createdAt: mark.createdAt,
    updatedAt: mark.updatedAt,
  );
}

/// מזהה הטיוטה של ההערה, משותף לחלון הקופץ ולעורך שבחלונית. אינו מתנגש
/// במזהי הערות אישיות.
String markerNoteDraftId(MarkerHighlight mark) => 'marker:${mark.id}';

/// עורך את ההערה של [mark] בחלונית ההערות כשהיא פתוחה (ברירת המחדל של
/// [isNotesPanelOpen] — החלונית הקרובה), ואחרת בחלון קופץ.
Future<void> openMarkerNoteEditor(
  BuildContext context,
  MarkerHighlight mark, {
  bool? isNotesPanelOpen,
  VoidCallback? openNotesPanel,
}) async {
  final panelOpen =
      isNotesPanelOpen ??
      findPersonalNotesPanel(context)?.isPersonalNotesPanelOpen ??
      false;
  if (panelOpen) {
    openNotesPanel?.call();
    MarkerNoteRequests.open(mark.id);
    // כרטיס הסימון נבנה ולוקח את העורך בתוך פריים או שניים. כשאינו מוצג
    // (למשל גלול אל מחוץ לרשימה), העורך נפתח בחלון קופץ.
    for (var frame = 0; frame < 2; frame++) {
      await WidgetsBinding.instance.endOfFrame;
    }
    if (MarkerNoteRequests.isShown(mark.id) ||
        !MarkerNoteRequests.editing.value.contains(mark.id)) {
      return;
    }
    MarkerNoteRequests.close(mark.id);
    if (!context.mounted) return;
  }
  final draft = await PersonalNoteDraftService().loadDraft(
    bookId: mark.bookTitle,
    noteId: markerNoteDraftId(mark),
  );
  if (!context.mounted) return;
  await showDialogUntilTornDown<PersonalNoteEditorResult>(
    context: context,
    builder: (_) => PersonalNoteEditorDialog(
      title: mark.hasNote ? 'עריכת הערה לסימון' : 'הערה לסימון',
      icon: mark.hasNote
          ? FluentIcons.note_edit_24_regular
          : FluentIcons.note_add_24_regular,
      initialContent: draft?.content ?? mark.note?.content ?? '',
      initialContentFormat:
          draft?.contentFormat ??
          mark.note?.format ??
          PersonalNoteContentFormat.plain,
      initialTags: draft?.tags ?? mark.tags,
      referenceText: mark.text,
      bookId: mark.bookTitle,
      draftNoteId: markerNoteDraftId(mark),
      onSave: (result) => saveMarkerNoteFromEditor(
        context.mounted ? context : null,
        mark,
        result,
      ),
    ),
  );
}

/// הערה על סימון שלא נשמרה. העורך נשאר פתוח עם הטקסט והטיוטה שלו.
class MarkerNoteNotSaved implements Exception {
  final String message;

  const MarkerNoteNotSaved(this.message);

  @override
  String toString() => message;
}

/// שומר את ההערה מעורך ההערות (ה-onSave שלו). כשהסימון השתנה בחלון אחר
/// שואל אם לדרוס; כל מה שלא נשמר נזרק כ-[MarkerNoteNotSaved].
Future<void> saveMarkerNoteFromEditor(
  BuildContext? context,
  MarkerHighlight mark,
  PersonalNoteEditorResult result, {
  MarkerActions? actions,
  MarkerRepository? repository,
}) async {
  final writer = actions ?? MarkerActions.instance;
  final note = MarkerNote(
    content: result.content,
    plain: result.contentPlain,
    format: result.contentFormat,
  );
  MarkerHighlight? saved;
  try {
    try {
      saved = await writer.writeNote(
        mark.id,
        note,
        expectedVersion: mark.version,
      );
    } on MarkerConflictException {
      if (context == null || !context.mounted) {
        throw const MarkerNoteNotSaved(MarkerMessages.changedElsewhere);
      }
      final overwrite = await showTwoActionsDialog(
        context: context,
        title: 'הסימון השתנה',
        content:
            '${MarkerMessages.changedElsewhere} לשמור את ההערה הזו במקום '
            'מה שנשמר שם?',
        confirmText: context.settingsText('שמירה בכל זאת'),
      );
      if (overwrite != true) {
        throw const MarkerNoteNotSaved(MarkerMessages.changedElsewhere);
      }
      saved = await writer.writeNote(mark.id, note);
    }
  } on MarkerNoteNotSaved {
    rethrow;
  } catch (error) {
    debugPrint('Marker note save failed: $error');
    throw const MarkerNoteNotSaved(MarkerMessages.saveFailed);
  }
  if (saved == null) {
    throw const MarkerNoteNotSaved(MarkerMessages.deletedElsewhere);
  }
  // התגיות שבעורך הן התגיות של הסימון. ההערה כבר נשמרה, ולכן כשל כאן אינו
  // משאיר את העורך פתוח.
  if (!listEquals(saved.tags, result.tags)) {
    try {
      await (repository ?? MarkerRepository()).setTags(saved.id, result.tags);
    } catch (error) {
      debugPrint('Marker note tags save failed: $error');
    }
  }
}

/// ההערה של סימון בעיצוב שבו נכתבה, בתצוגה של ההערות האישיות.
class MarkerNoteView extends StatelessWidget {
  final MarkerHighlight mark;

  /// קיצור לתצוגה מקדימה; null — ההערה כולה.
  final int? maxChars;
  final TextStyle? textStyle;

  const MarkerNoteView({
    super.key,
    required this.mark,
    this.maxChars,
    this.textStyle,
  });

  @override
  Widget build(BuildContext context) => PersonalNoteContentView(
    // המפתח מרענן את התצוגה כשההערה נערכת.
    key: ValueKey((mark.id, mark.version)),
    note: markerNoteAsPersonalNote(mark)!,
    maxPreviewChars: maxChars,
    interactive: false,
    textAlign: TextAlign.start,
    textStyle: textStyle,
  );
}
