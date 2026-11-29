import 'package:flutter/widgets.dart';
import 'package:otzaria/app_report/bloc/app_report_bloc.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

/// מכין דיווח לעריכה; טיוטה קיימת נטענת כרגיל ואינה נדרסת בהקשר האיתור.
Future<AppReportDeliveryResult?> showFindRefReportDialog(
  BuildContext context, {
  required String input,
  required String query,
  AppReportBloc Function(String title, String description)? createBloc,
}) {
  if (query.trim().isEmpty) return Future.value();
  final title = context.settingsText('בעיה באיתור מראה מקום');
  final inputLabel = context.settingsText('מה שהוקלד:');
  final queryLabel = context.settingsText('השאילתה המלאה:');
  final description = [
    '$inputLabel\n$input',
    if (input != query) '$queryLabel\n$query',
    context.settingsText('מראה המקום שציפיתי למצוא:'),
    context.settingsText('מה חסר או לא מדויק בתוצאות:'),
  ].join('\n\n');
  return showAppReportDialog(
    context,
    createBloc: () =>
        createBloc?.call(title, description) ??
        AppReportBloc(
          trigger: AppReportTrigger.manual,
          initialTitle: title,
          initialDescription: description,
        ),
  );
}
