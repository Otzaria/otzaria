import 'direct_error_report.dart';

/// גרסת מבנה תור הדיווחים ש"עדכוני אוצריא" קוראת וכותבת ב-`user_state.db`:
/// טבלת `pending_reports`, סוגים `<box>/pending_reports` ו-`<box>/sent_reports`
/// (box: `error_reports_queue`, `app_reports_queue`, `plugin_reports_queue`),
/// ו-`payload_json` = `toJson()` של [DirectErrorReport] / [AppReport] /
/// [PluginReportRecord]. סוג חדש שמופרד מהשאילתה של קורא ישן אינו משנה
/// את מבנה הטבלה או את החוזה של סוגי הדיווח שכבר נתמכים.
const int kReportsQueueFormat = 1;

/// קורא אופליין ישן אינו בוחר סוג זה, גם אם קובץ היכולות חסר או נדרס.
const String kAppReportsPendingKindV2 = 'app_reports_queue/pending_reports_v2';

/// דיווחי תוסף עם תמונות. קורא אופליין ישן מכיר רק את `pending_reports`, ולכן
/// לא יאסוף אותם ולא יסמן אותם כנשלחו בלי התמונות.
const String kPluginReportsPendingKindV2 =
    'plugin_reports_queue/pending_reports_v2';

/// Old book collectors decode unknown kinds as free text. Keep structured link
/// proposals outside their query, even when the capability marker is absent.
const String kLinkTargetsPendingKind =
    'error_reports_queue/pending_link_targets';

/// האם צריך להרחיק את הדיווח מאיסוף אוטומטי של לקוח ישן.
bool needsProtectedDirectReportQueue(Map payload) {
  final kind = payload['reportKind'];
  return !DirectErrorReport.supportsStoredSchema(payload['schemaVersion']) ||
      payload['linkTarget'] != null ||
      (kind != null && kind != 'free_text' && kind != 'text_correction');
}

/// `carriedBy` ברשומת היסטוריה ש"עדכוני אוצריא" אספה מהתור ושולחת בעצמה;
/// לצידו `carriedAt` (ISO-8601).
const String kCarriedByOfflineUpdate = 'offline-update';
