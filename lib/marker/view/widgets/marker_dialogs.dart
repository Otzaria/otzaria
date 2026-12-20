import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/messages/marker_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/models/marker_text.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_actions.dart';
import 'package:otzaria/marker/view/widgets/marker_note_view.dart'
    show openMarkerNoteEditor;
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
import 'package:otzaria/widgets/dialogs/input_dialog.dart';

String markerQuote(String text, [int max = 60]) {
  final cut = truncateGraphemes(text, max);
  return cut == text ? text : '$cut…';
}

/// עורך את ההערה של [mark]: בחלונית ההערות כשהקורא מציג אותה ([openNotes]),
/// ואחרת בחלון קופץ.
Future<void> editMarkerNote(
  BuildContext context,
  MarkerHighlight mark, {
  VoidCallback? openNotes,
}) => openMarkerNoteEditor(
  context,
  mark,
  isNotesPanelOpen: openNotes != null ? true : null,
  openNotesPanel: openNotes,
);

Future<void> deleteMarkerNote(
  BuildContext context,
  MarkerHighlight mark,
) async {
  final confirmed = await confirmMarkerAction(
    context,
    title: 'למחוק את ההערה?',
    content: 'ההערה של הסימון תימחק. הסימון עצמו יישאר.',
    confirmText: context.settingsText('מחק'),
  );
  if (!confirmed) return;
  try {
    await MarkerActions.instance.writeNote(
      mark.id,
      null,
      expectedVersion: mark.version,
    );
    UiSnack.showQuick(MarkerMessages.noteDeleted);
  } on MarkerConflictException {
    UiSnack.show(MarkerMessages.changedElsewhere);
  } catch (error) {
    debugPrint('Marker note delete failed: $error');
    UiSnack.showError(MarkerMessages.saveFailed);
  }
}

/// תגיות מופרדות בפסיקים. מחזיר null בביטול.
Future<List<String>?> askMarkerTags(
  BuildContext context, {
  List<String> initial = const [],
  String title = 'תגיות',
}) async {
  final text = await showInputDialog(
    context: context,
    title: title,
    subtitle: 'הפרד בין התגיות בפסיק',
    labelText: 'תגיות',
    hintText: 'לעיון, הלכה',
    initialValue: initial.join(', '),
    icon: FluentIcons.tag_24_regular,
  );
  if (text == null) return null;
  return MarkerHighlight.normalizeTags([text]);
}

Future<void> editMarkerTags(BuildContext context, MarkerHighlight mark) async {
  final tags = await askMarkerTags(context, initial: mark.tags);
  if (tags == null) return;
  await MarkerActions.instance.setTags(mark.id, tags);
}

/// אישור לפני פעולה הרסנית (מחיקה, השבתה); true רק באישור.
Future<bool> confirmMarkerAction(
  BuildContext context, {
  required String title,
  required String content,
  required String confirmText,
}) async =>
    await showWarningDialog(
      context: context,
      title: title,
      content: content,
      confirmText: confirmText,
    ) ==
    true;
