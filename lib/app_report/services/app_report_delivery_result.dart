/// תוצאת המסירה של דיווח על התוכנה: נשלח, בתור או נכשל, ולמה.
library;

import 'package:otzaria_report_contract/otzaria_report_contract.dart';

enum AppReportDeliveryStatus { sent, queued, failed }

/// סיבת כשל קבוע במסירה.
enum AppReportFailureReason {
  /// מצב לא-מקוון והתור האוטומטי כבוי בהגדרות.
  offlineQueueDisabled,

  /// השרת דחה את התוכן (400/413/422) — אין טעם לנסות שוב.
  rejected,

  /// הדיווח דורש את המכסות המורחבות, שהשרת עדיין אינו מקבל.
  serverUpgradeRequired,

  /// השרת החזיק תוכן אחר באותו מזהה גם אחרי החלפת המזהה.
  idConflict,
}

/// תוצאת שליחת דיווח על התוכנה.
class AppReportDeliveryResult {
  const AppReportDeliveryResult({
    required this.status,
    required this.report,
    this.failureReason,
    this.httpStatus,
    this.rejectedField,
  });

  final AppReportDeliveryStatus status;

  /// הרשומה כפי שנשמרה (עם מזהה חדש אחרי 409, ומספר ה-issue אחרי שליחה).
  final AppReport report;
  final AppReportFailureReason? failureReason;
  final int? httpStatus;

  /// שם השדה שהשרת דחה ב-422, אם החזיר.
  final String? rejectedField;

  bool get isSent => status == AppReportDeliveryStatus.sent;
  bool get isQueued => status == AppReportDeliveryStatus.queued;

  int? get issueNumber => report.issueNumber;

  /// נוסף כתגובה ל-issue פתוח עם אותה חתימה.
  bool get merged => report.merged;

  /// נשמר בשרת, ה-issue ייפתח מאוחר יותר.
  bool get issuePending => report.issuePending;
}
