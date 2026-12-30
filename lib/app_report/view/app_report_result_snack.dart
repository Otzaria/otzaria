import 'package:flutter/widgets.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/reports/view_scope.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

/// Shared delivery feedback; only interface messages are translated.
void showAppReportResultSnack(
  AppReportDeliveryResult result, {
  BuildContext? context,
  AppWindowKeys? window,
}) {
  String text(String source, {Map<String, Object?>? args}) => context == null
      ? source.replaceAllMapped(
          RegExp(r'\{([^}]+)\}'),
          (m) => '${args?[m[1]] ?? m[0]}',
        )
      : reportText(context, source, args: args);
  switch (result.status) {
    case AppReportDeliveryStatus.sent:
      final number = result.issueNumber;
      UiSnack.showSuccess(
        result.merged
            ? number == null
                  ? text('הדיווח צורף לדיווח קיים על אותה תקלה. תודה!')
                  : text(
                      'הדיווח צורף לדיווח קיים מספר {number} על אותה תקלה. תודה!',
                      args: {'number': number},
                    )
            : number == null
            ? text(ReportMessages.sentToOtzaria)
            : text(
                'הדיווח נקלט ונפתח עבורו דיווח מספר {number}. תודה!',
                args: {'number': number},
              ),
        window: window,
      );
    case AppReportDeliveryStatus.queued:
      UiSnack.show(
        text(
          // רק במצב לא מקוון התור נאסף בתוכנת העדכון; אחרת התוכנה שולחת אותו.
          result.report.schema >= 2 && _offlineMode
              ? ReportMessages.extendedReportQueued
              : 'הדיווח נשמר בתור לשליחה. ניתן לנהל או לייצא אותו בהגדרות.',
        ),
        window: window,
      );
    case AppReportDeliveryStatus.failed:
      UiSnack.showError(
        result.failureReason == AppReportFailureReason.offlineQueueDisabled
            ? text(ReportMessages.offlineQueueDisabled)
            : result.failureReason ==
                  AppReportFailureReason.serverUpgradeRequired
            ? text(ReportMessages.reportServerUpgradeRequired)
            : text(ReportMessages.reportRejectedPreserved),
        window: window,
      );
  }
}

bool get _offlineMode =>
    Settings.isInitialized &&
    (Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false);

String appReportInvalidFieldMessage(
  String field, {
  required bool emailEmpty,
  BuildContext? context,
}) {
  final source = switch (field) {
    'title' => ReportMessages.appReportTitleRequired,
    'description' => ReportMessages.appReportDescriptionRequired,
    'reporterEmail' =>
      emailEmpty
          ? ReportMessages.appReportEmailRequired
          : ReportMessages.appReportInvalidEmail,
    'attachments.images' ||
    'attachments.minidump' ||
    'attachments.diagnostics' ||
    'attachments.errorLog' ||
    'attachments' => 'עד 10 MiB לקובץ, ועד 20 MiB לכלל הקבצים המצורפים יחד.',
    'draftLoad' => 'לא ניתן לטעון את הטיוטה. יש לסגור ולנסות לפתוח אותה שוב; התוכן השמור לא שונה.',
    'draftSave' => 'לא ניתן לשמור את הטיוטה. הטופס נשאר פתוח; נסו שוב.',
    'draftFinalize' => 'הדיווח נמסר, אך הסרת הטיוטה לא הושלמה. לחצו על סיום השמירה המקומית כדי לנסות שוב בלי לשלוח שוב.',
    'delivery' =>
      'השליחה לא הושלמה. התוכן נשאר בטיוטה וניתן לערוך אותו או לשמור בתור.',
    _ => ReportMessages.sendFailed,
  };
  return context == null ? source : reportText(context, source);
}
