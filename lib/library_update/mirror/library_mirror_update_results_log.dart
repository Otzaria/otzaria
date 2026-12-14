import 'dart:io';

import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/jsonl_results_log.dart';
import 'package:path/path.dart' as p;

/// מה עלה בגורל בקשת `otzaria://library/update-from-mirror`.
enum LibraryMirrorUpdateOutcome {
  /// הקישור נדחה (נתיב לא בטוח או מזהה פגום) — לא הוצג למשתמש.
  rejected('rejected'),

  /// המראה חסר או פגום, או שאין ספרייה מותקנת לעדכן.
  failed('failed'),

  declined('declined'),

  /// עדכון ספרייה אחר כבר פועל.
  busy('busy'),

  started('started'),

  /// העדכון ממתין לבחירת המשתמש (הורדה מלאה או מסלול ארוך).
  waitingForUser('waiting_for_user'),

  /// אפשר לנתק: גם הקבצים הנלווים נקראו; פעם אחת, לא סופי. `waiting_for_user`
  /// שאחריו פירושו שהכונן נדרש שוב.
  sourceReleased('source_released'),

  completed('completed'),

  /// הוחלו צעדים בלי אימות, האימות האחרון נכשל והמשתמש סירב להורדה מלאה:
  /// הספרייה בגרסת ביניים שלא אומתה.
  completedUnverified('completed_unverified'),
  upToDate('up_to_date'),
  blocked('blocked'),
  cancelled('cancelled'),

  /// ריצת עדכון אחרת התחילה בזמן שהבקשה המתינה לבחירת המשתמש.
  superseded('superseded');

  const LibraryMirrorUpdateOutcome(this.wireName);

  final String wireName;

  bool get isFinal =>
      this != LibraryMirrorUpdateOutcome.started &&
      this != LibraryMirrorUpdateOutcome.waitingForUser &&
      this != LibraryMirrorUpdateOutcome.sourceReleased;
}

/// יומן התוצאות שהמעדכן הלא-מקוון קורא אחרי שביקש עדכון מהכונן. שורה לכל
/// שינוי מצב; הקורא מתאים לפי `request`, ושורה עם `isFinal` סוגרת את הבקשה.
class LibraryMirrorUpdateResultsLog {
  LibraryMirrorUpdateResultsLog({
    Future<String> Function()? resolveDataRoot,
    DateTime Function()? now,
  }) : _log = JsonlResultsLog(
         resolveFile: () => _file(resolveDataRoot ?? AppPaths.getDataRootPath),
       ),
       _now = now ?? DateTime.now;

  static Future<File> _file(Future<String> Function() dataRoot) async =>
      File(p.join(await dataRoot(), 'library_update_results.jsonl'));

  static final LibraryMirrorUpdateResultsLog instance =
      LibraryMirrorUpdateResultsLog();

  static const String resultsFileName = 'library_update_results.jsonl';

  final JsonlResultsLog _log;
  final DateTime Function() _now;

  /// מסתיים כשכל השורות שכבר בתור נכתבו.
  Future<void> get idle => _log.idle;

  Future<void> append({
    required String? requestId,
    required LibraryMirrorUpdateOutcome outcome,
    String? message,
  }) => _log.append({
    'request': requestId,
    'outcome': outcome.wireName,
    'final': outcome.isFinal,
    'message': message,
    'at': _now().toUtc().toIso8601String(),
  });
}
