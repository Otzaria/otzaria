import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

/// בדיקת ההתאוששות מעדכון ספרייה שנקטע, בעליית התוכנה.
///
/// [run] משחזר גיבוי אם יש (rename מיידי) וחייב להסתיים לפני פתיחת ה-DB.
/// כשנמצא סימון עדכון ללא גיבוי (מסלול דלתא), נדרש `quick_check` שקורא את
/// **כל** קובץ ה-DB — שתי דקות ויותר על ספרייה מלאה (issue #1192). הוא אינו
/// נדרש לפתיחה: apply הדלתא רץ ב-transaction יחיד ו-SQLite מגלגל אותו אחורה
/// לבד, ולכן הוא נדחה ל-[verifyPending] שרץ אחרי חשיפת החלון.
/// תוצאת הבדיקה לסימון מסוים נשמרת בהעדפות, כי יש שני מצבים שבהם הסימון
/// שורד אותה: מחיקתו נכשלת (ProgramData ללא הרשאת כתיבה), או שה-DB פגום.
/// בלי הזיכרון הזה כל עלייה משלמת סריקה מלאה מחדש (issue #989).
class StartupRecoveryCheck {
  static const String prefKey = 'library-update-marker-check-result';

  final LibraryDbRecoveryService recovery;

  /// קורא בלבד: סימון `<db>.unverified` שייך לעדכון הבא, שמאמת את מצב ההתחלה.
  final OfflineLibraryDbRecoveryService unverifiedMarker;
  final Future<bool> Function(String dbPath) runQuickCheck;
  final String? Function(String key) readPref;
  final Future<void> Function(String key, String value) writePref;
  final void Function(String title, String message) logError;

  StartupRecoveryCheck({
    this.recovery = const LibraryDbRecoveryService(),
    this.unverifiedMarker = const OfflineLibraryDbRecoveryService(),
    Future<bool> Function(String dbPath)? runQuickCheck,
    required this.readPref,
    required this.writePref,
    required this.logError,
  }) : runQuickCheck = runQuickCheck ?? _quickCheckInIsolate;

  /// ברירת המחדל: הסריקה המלאה רצה ב-isolate כדי לא להקפיא את ה-main isolate
  /// (טיימרים, ערוץ ה-splash) למשך דקה ויותר.
  static Future<bool> _quickCheckInIsolate(String dbPath) {
    return Isolate.run(() => _quickCheck(dbPath));
  }

  /// כמו `checkDbHealthAfterCrash` של המעדכן, אבל DB נעול (BUSY/LOCKED) אינו
  /// "פגום": החריגה נזרקת, לא נשמרת תוצאה, והאימות חוזר בעלייה הבאה. גלגול
  /// journal חם מחזיק נעילה בלעדית לאורך כל משכו (issue #7057).
  static bool _quickCheck(String dbPath) {
    Database? db;
    try {
      db = sqlite3.open(dbPath, mode: OpenMode.readWrite);
      final result = db.select('PRAGMA quick_check');
      return result.isNotEmpty && result.first.values.first?.toString() == 'ok';
    } on SqliteException catch (e) {
      if (e.resultCode == SqlError.SQLITE_BUSY ||
          e.resultCode == SqlError.SQLITE_LOCKED) {
        rethrow;
      }
      return false;
    } catch (_) {
      return false;
    } finally {
      db?.close();
    }
  }

  Future<void> Function()? _pendingVerification;

  /// האם [run] השאיר אימות `quick_check` ל-[verifyPending].
  bool get hasPendingVerification => _pendingVerification != null;

  Future<void> run(String dbPath) async {
    try {
      final result = await recovery.recoverIfNeeded(dbPath);
      switch (result.action) {
        case RecoveryAction.restored:
          debugPrint('📦 ${result.detail}');
        case RecoveryAction.blockedMissingBackup:
          _pendingVerification = () =>
              _verifyAfterInterruptedDelta(dbPath, result);
        case RecoveryAction.none:
          break;
      }
    } catch (e) {
      debugPrint('library update recovery failed: $e');
    }
    await _noteUnverifiedContent(dbPath);
  }

  /// שרשרת עדכון מהכונן שנקטעה משאירה תוכן שלא אומת ב-hash. הקריאה נשארת
  /// מותרת, והעדכון הבא מאמת את מצב ההתחלה; מצב תקין אינו נרשם כשגיאה.
  Future<void> _noteUnverifiedContent(String dbPath) async {
    try {
      final path = unverifiedMarker.unverifiedMarkerPathFor(dbPath);
      if (!await File(path).exists()) return;
      final version = unverifiedMarker.unverifiedVersion(dbPath);
      debugPrint(
        'library update: content unverified (marker v${version ?? '?'}); '
        'the next update verifies the library first',
      );
    } catch (e) {
      debugPrint('library update unverified marker check failed: $e');
    }
  }

  /// מריץ את האימות שנדחה ב-[run], אם יש. בטוח לקריאה גם כשאין.
  Future<void> verifyPending() async {
    final verification = _pendingVerification;
    _pendingVerification = null;
    if (verification == null) return;
    try {
      await verification();
    } catch (e) {
      debugPrint('library update verification failed: $e');
    }
  }

  Future<void> _verifyAfterInterruptedDelta(
    String dbPath,
    RecoveryResult result,
  ) async {
    final marker = File(recovery.markerPathFor(dbPath));
    final stamp = _markerStamp(marker);
    if (stamp != null) {
      final previous = readPref(prefKey);
      if (previous == 'ok|$stamp' || previous == 'corrupt|$stamp') {
        return;
      }
    }

    if (await runQuickCheck(dbPath)) {
      debugPrint('📦 ${result.detail}: ה-DB עבר quick_check; מנקה סימון');
      recovery.clearStaleArtifacts(dbPath);
      if (marker.existsSync()) {
        if (stamp != null) await writePref(prefKey, 'ok|$stamp');
        logError(
          'Library update marker cleanup failed',
          'הסימון ${marker.path} אומת אך לא ניתן למחיקה (כנראה הרשאות). '
              'האימות נשמר בהעדפות כדי שהעליות הבאות לא יסרקו את כל ה-DB מחדש.',
        );
      }
    } else {
      debugPrint('   ⚠️ ה-DB פגום/לא קריא — נדרשת הורדה מלאה; משאיר סימון');
      if (stamp != null) await writePref(prefKey, 'corrupt|$stamp');
      logError(
        'Library DB failed quick_check after interrupted update',
        'עדכון ספרייה שנקטע הותיר DB שנכשל ב-quick_check — נדרשת הורדה מלאה. '
            'התוצאה נשמרה כדי שהעליות הבאות לא יסרקו את כל ה-DB מחדש.',
      );
    }
  }

  String? _markerStamp(File marker) {
    try {
      return marker.existsSync() ? marker.readAsStringSync() : null;
    } catch (_) {
      return null;
    }
  }
}
