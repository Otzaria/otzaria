import 'dart:convert';
import 'dart:io';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/plugins/services/plugin_report_service.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/services/offline_report_script_builder.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/services/offline_send_target.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/utils/file/save_file_with_extension.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:path_provider/path_provider.dart';

/// Pieces shared by the book, plugin and app report panels.

/// The action row under a saved or sent report.
Widget buildReportActions({required List<Widget> children}) {
  return Padding(
    padding: const EdgeInsetsDirectional.only(start: 56, end: 16, bottom: 12),
    child: Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        children: children,
      ),
    ),
  );
}

/// Dims [child] and blocks taps on it while [enabled] is false.
Widget buildManagedActionButton({
  required bool enabled,
  required Widget child,
}) {
  return IgnorePointer(
    ignoring: !enabled,
    child: Opacity(opacity: enabled ? 1 : 0.45, child: child),
  );
}

/// The send and clear buttons above the saved reports; a column on a narrow
/// panel. The download script for all kinds is in the dialog header.
Widget buildPendingQueueToolbar({
  required bool canSend,
  required bool hasReports,
  required VoidCallback onSend,
  required bool isSending,
  required VoidCallback onClear,
  required bool isClearing,
}) {
  return Padding(
    padding: const EdgeInsets.only(right: 16, left: 16, top: 8, bottom: 16),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < LayoutBreakpoints.compact;
        final send = buildManagedActionButton(
          enabled: canSend,
          child: ActionButton.recommended(
            text: context.settingsText('שלח עכשיו'),
            icon: FluentIcons.arrow_sync_24_regular,
            onPressed: onSend,
            isLoading: isSending,
          ),
        );
        final clear = buildManagedActionButton(
          enabled: hasReports,
          child: ActionButton.neutral(
            text: context.settingsText('נקה דיווחים'),
            icon: FluentIcons.delete_24_regular,
            onPressed: onClear,
            isLoading: isClearing,
          ),
        );
        if (isNarrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              send,
              const SizedBox(height: 8),
              clear,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: send),
            const SizedBox(width: 12),
            Expanded(child: clear),
          ],
        );
      },
    ),
  );
}

/// Tells that the saved reports can still be downloaded while offline.
Widget buildOfflineQueueNote(BuildContext context) {
  return Padding(
    padding: const EdgeInsets.only(right: 16, left: 16, bottom: 16),
    child: Text(
      context.settingsText(
        'במצב מנותק אי אפשר לשלוח כעת, אך ניתן להוריד סקריפט לשליחה ממחשב מחובר.',
      ),
      style: AppTextStyles.settingSubtitle,
    ),
  );
}

/// The "clear all history" button above the sent reports.
Widget buildClearSentHistoryButton(
  BuildContext context, {
  required bool enabled,
  required VoidCallback onPressed,
  required bool isLoading,
}) {
  return Padding(
    padding: const EdgeInsets.only(right: 16, left: 16, bottom: 16),
    child: Row(
      children: [
        Expanded(
          child: buildManagedActionButton(
            enabled: enabled,
            child: ActionButton.neutral(
              text: context.settingsText('נקה את כל ההיסטוריה'),
              icon: FluentIcons.delete_24_regular,
              onPressed: onPressed,
              isLoading: isLoading,
            ),
          ),
        ),
      ],
    ),
  );
}

/// The subtitle of the saved reports section.
String pendingReportsSubtitle(BuildContext context, {required int count}) {
  if (count == 0) {
    return context.settingsText('אין כרגע דיווחים שמורים בתור');
  }
  return context.settingsText(
    'יש כרגע {count} דיווחים שמורים בתור',
    args: {'count': count},
  );
}

/// The history keeps a fixed number of reports, so the total is shown apart.
String sentReportsSubtitle(
  BuildContext context, {
  required int shown,
  required int total,
}) {
  if (shown == 0) {
    return context.settingsText('עדיין אין דיווחים שנשלחו דרך המערכת');
  }
  if (total > shown) {
    return context.settingsText(
      'נשלחו {total} דיווחים, מוצגים {shown} האחרונים',
      args: {'total': total, 'shown': shown},
    );
  }
  return context.settingsText(
    'נשמרו {count} דיווחים שנשלחו',
    args: {'count': shown},
  );
}

/// The status of a history entry that "Otzaria Updates" took to send, with
/// its date; null for a report Otzaria sent itself.
String? carriedReportStatus(
  BuildContext context, {
  required bool carried,
  required DateTime? carriedAt,
}) {
  if (!carried) return null;
  final label = context.settingsText('הועבר לשליחה דרך עדכוני אוצריא');
  if (carriedAt == null) return label;
  final local = carriedAt.toLocal();
  return '$label · ${local.day}.${local.month}.${local.year}';
}

/// The icon of a history entry that "Otzaria Updates" took to send.
const IconData carriedReportIcon = FluentIcons.mail_inbox_arrow_up_24_regular;

/// The details dialog title of a history entry.
String sentReportDetailsTitle(BuildContext context, {required bool carried}) =>
    carried
    ? context.settingsText('הועבר לשליחה דרך עדכוני אוצריא')
    : context.settingsText('פרטי דיווח שנשלח');

/// One labelled part of a report in [showReportDetailsDialog].
class ReportDetailEntry {
  const ReportDetailEntry(this.label, this.value, {this.ltr = false});

  final String label;
  final String value;

  /// Code-like text, such as a stack trace, that reads left to right.
  final bool ltr;
}

/// The details of a saved or sent report: its heading, then its parts in a card.
Future<void> showReportDetailsDialog(
  BuildContext context, {
  required String title,
  required String heading,
  String? subtitle,
  required List<ReportDetailEntry> entries,
}) async {
  await showSingleActionDialog(
    context: context,
    title: title,
    icon: FluentIcons.document_text_24_regular,
    size: AppDialogSize.medium,
    confirmText: context.settingsText('סגור'),
    customContent: SizedBox(
      width: 560,
      child: AppSelectionArea(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DetailsHeading(title: heading, subtitle: subtitle),
              if (entries.isNotEmpty) ...[
                const SizedBox(height: AppTokens.spaceMD),
                DetailsCard(
                  children: [
                    for (final entry in entries)
                      DetailsInfoSection(
                        title: entry.label,
                        value: entry.value,
                        block: true,
                        valueDirection: entry.ltr ? TextDirection.ltr : null,
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

/// A report row: an icon, a title, a two-line summary and its actions.
Widget _buildReportTile({
  required IconData icon,
  required String title,
  required String subtitle,
  required List<Widget> actions,
}) {
  return Column(
    children: [
      ListTile(
        leading: Icon(icon),
        title: Text(title, style: AppTextStyles.settingTitle),
        subtitle: Text(
          subtitle,
          style: AppTextStyles.settingSubtitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      buildReportActions(children: actions),
    ],
  );
}

/// A report saved in the queue. [onMarkSent] adds the "mark as sent" action.
Widget buildPendingReportTile(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String subtitle,
  required bool canSend,
  required bool isSending,
  required VoidCallback onView,
  required VoidCallback onEdit,
  required VoidCallback onDelete,
  required VoidCallback onSend,
  VoidCallback? onMarkSent,
}) {
  return _buildReportTile(
    icon: icon,
    title: title,
    subtitle: subtitle,
    actions: [
      ActionButton.neutral(
        text: context.settingsText('צפה'),
        icon: FluentIcons.eye_24_regular,
        onPressed: onView,
      ),
      ActionButton.neutral(
        text: context.settingsText('ערוך'),
        icon: FluentIcons.edit_24_regular,
        onPressed: onEdit,
      ),
      ActionButton.neutral(
        text: context.settingsText('מחק'),
        icon: FluentIcons.delete_24_regular,
        onPressed: onDelete,
      ),
      if (onMarkSent != null)
        ActionButton.neutral(
          text: context.settingsText('סמן כנשלח'),
          icon: FluentIcons.checkmark_24_regular,
          onPressed: onMarkSent,
        ),
      buildManagedActionButton(
        enabled: canSend,
        child: ActionButton.recommended(
          text: context.settingsText('שלח'),
          icon: FluentIcons.send_24_regular,
          isLoading: isSending,
          onPressed: onSend,
        ),
      ),
    ],
  );
}

/// A report in the sent history; [extraAction] sits between view and delete.
Widget buildSentReportTile(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String subtitle,
  required VoidCallback onView,
  required VoidCallback onDelete,
  Widget? extraAction,
}) {
  return _buildReportTile(
    icon: icon,
    title: title,
    subtitle: subtitle,
    actions: [
      ActionButton.neutral(
        text: context.settingsText('צפה'),
        icon: FluentIcons.eye_24_regular,
        onPressed: onView,
      ),
      ?extraAction,
      ActionButton.neutral(
        text: context.settingsText('מחק'),
        icon: FluentIcons.delete_24_regular,
        onPressed: onDelete,
      ),
    ],
  );
}

/// Sends every queued report and tells how it went.
Future<void> flushReportQueue(
  BuildContext context, {
  required Future<int> Function() pendingCount,
  required Future<int> Function() flush,
  required ValueChanged<bool> setBusy,
  VoidCallback? onPendingReportsChanged,
}) async {
  setBusy(true);
  final pendingBefore = await pendingCount();
  final sentCount = await flush();
  final pendingAfter = await pendingCount();
  if (!context.mounted) return;
  onPendingReportsChanged?.call();
  setBusy(false);
  if (sentCount > 0) {
    UiSnack.showSuccess(ReportMessages.pendingFlushed(sentCount));
  } else if (pendingBefore == 0) {
    UiSnack.show(ReportMessages.noPendingToSend);
  } else {
    UiSnack.showError(ReportMessages.pendingFlushFailed(pendingAfter));
  }
}

/// Deletes the whole queue after a confirmation.
Future<void> clearPendingReports(
  BuildContext context, {
  required Future<void> Function() clear,
  required ValueChanged<bool> setBusy,
  VoidCallback? onPendingReportsChanged,
}) async {
  final confirmed = await showWarningDialog(
    context: context,
    title: context.settingsText('למחוק דיווחים שמורים?'),
    content: context.settingsText('כל הדיווחים השמורים בתור יימחקו מהמחשב.'),
    subtitle: context.settingsText('לא ניתן לשחזר דיווחים שנמחקו.'),
    cancelText: context.settingsText('ביטול'),
    confirmText: context.settingsText('מחק'),
  );
  if (confirmed != true) return;
  setBusy(true);
  await clear();
  if (!context.mounted) return;
  onPendingReportsChanged?.call();
  setBusy(false);
  UiSnack.show(ReportMessages.pendingCleared);
}

/// Clears the local sent history after a confirmation; [subtitle] says
/// whom the reports already reached.
Future<void> clearSentReports(
  BuildContext context, {
  required String subtitle,
  required Future<void> Function() clear,
  required ValueChanged<bool> setBusy,
}) async {
  final confirmed = await showWarningDialog(
    context: context,
    title: context.settingsText('לנקות את היסטוריית הדיווחים?'),
    content: context.settingsText(
      'כל הדיווחים שנשלחו יימחקו מההיסטוריה המקומית.',
    ),
    subtitle: subtitle,
    cancelText: context.settingsText('ביטול'),
    confirmText: context.settingsText('נקה'),
  );
  if (confirmed != true) return;
  setBusy(true);
  await clear();
  if (!context.mounted) return;
  setBusy(false);
  UiSnack.show(ReportMessages.historyCleared);
}

typedef _PendingReports = (
  List<DirectErrorReport>?,
  List<AppReport>?,
  List<PluginReportRecord>?,
);

/// Saves one script that sends every readable saved report — books, app and plugins —
/// from another computer (issue #7873).
Future<void> exportOfflineSendScript(
  BuildContext context, {
  required ValueChanged<bool> setBusy,
  PendingReportStore? reportStore,
}) async {
  if (!await verifySaferModePassword(context)) return;
  final books = DirectErrorReportService(reportStore: reportStore);
  final app = AppReportService(reportStore: reportStore);
  final plugins = PluginReportService(reportStore: reportStore);
  _PendingReports reports;
  try {
    reports = await (
      books.getPendingReports(),
      app.getPendingReports(),
      plugins.getPendingReports(),
    ).wait;
  } on ParallelWaitError<_PendingReports, Object> catch (error) {
    reports = error.values;
  }
  if (!context.mounted) return;
  final (bookReports, appReports, pluginReports) = reports;
  final isPartial =
      bookReports == null || appReports == null || pluginReports == null;
  final bookBatch = books.offlineSendBatch(bookReports ?? const []);
  if (bookBatch.payloads.isEmpty &&
      appReports?.isNotEmpty != true &&
      pluginReports?.isNotEmpty != true) {
    if (isPartial) {
      UiSnack.showError(ReportMessages.reportQueueReadFailed);
    } else {
      UiSnack.show(ReportMessages.noPendingToExport);
    }
    return;
  }
  if (isPartial) UiSnack.showWarning(ReportMessages.partialOfflineScriptExport);
  final target = await resolveOfflineSendTarget(context);
  if (target == null || !context.mounted) return;
  if (PluginReportService.imagesBytes(pluginReports ?? const []) > 0) {
    UiSnack.showWarning(ReportMessages.pluginReportScriptHasImages);
  }

  final script = buildOfflineReportScript(
    target: target,
    batches: [
      bookBatch,
      app.offlineSendBatch(appReports ?? const []),
      plugins.offlineSendBatch(pluginReports ?? const []),
    ],
  );
  final saveDialogTitle = context.settingsText(
    'בחר מיקום לשמירת סקריפט השליחה',
  );
  final downloadsDirectory = await getDownloadsDirectory();
  if (!context.mounted) return;
  final path = await saveFileWithExtension(
    context: context,
    dialogTitle: saveDialogTitle,
    fileName: script.fileName,
    initialDirectory: downloadsDirectory?.path,
    extension: target == OfflineSendScriptTarget.windows ? 'bat' : 'sh',
    bytes: Uint8List.fromList(utf8.encode(script.content)),
    directoryPurpose: 'reports.export-script',
  );
  if (path == null || !context.mounted) return;

  setBusy(true);
  try {
    // קובץ .sh נשמר ללא הרשאת הרצה; מוסיפים אותה כדי שאפשר יהיה להפעילו ישירות.
    if (target == OfflineSendScriptTarget.unix &&
        (Platform.isLinux || Platform.isMacOS)) {
      await Process.run('chmod', ['+x', path]);
    }
    if (!context.mounted) return;
    final savedMessage = target == OfflineSendScriptTarget.unix
        ? ReportMessages.scriptSavedUnix(script.fileName)
        : ReportMessages.scriptSavedWindows;
    if (isPartial) {
      UiSnack.showWarning(
        ReportMessages.partialOfflineScriptSaved(savedMessage),
      );
    } else {
      UiSnack.showSuccess(savedMessage);
    }
  } catch (e) {
    if (context.mounted) UiSnack.showError(ReportMessages.scriptSaveError(e));
  } finally {
    if (context.mounted) setBusy(false);
  }
}
