import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/services/nikud_display_service.dart';
import 'package:otzaria/text_display/text_display_exports.dart';

/// מחלקה לניהול הגדרות פר-ספר
class PerBookSettings {
  /// מפתח קובץ יציב וייחודי לספר. שני ספרים עם אותו [Book.title] (ספר אישי מול
  /// רשמי, או קטגוריות שונות) חייבים מפתחות נפרדים כדי שלא ידרסו זה את הגדרות זה.
  /// קובצי PDF/קובץ ממופתחים לפי הנתיב הייחודי; ספרי DB לפי scope+קטגוריה+שם.
  static String bookKey(Book book) {
    // המפתח משמש כשם קובץ, ולכן בלי ה-':' של wireKey.
    final scope = switch (book.source) {
      OfficialBookSource() => 'o',
      UserBookSource() => 'u',
      AttachedBookSource(:final slug) => 'd_$slug',
    };
    if (book is FileBook) return '${scope}__${book.path}';
    final cat = book.categoryId?.toString() ?? 'x';
    // נוסח חלופי הוא ספר נפרד לעניין ההגדרות: במפתח משותף כל שינוי בכרטיסייה
    // של נוסח אחד היה נכתב לקובץ שהכרטיסייה של הנוסח האחר קוראת ממנו.
    final version = book is TextBook && book.versionTitle != null
        ? '__v__${book.versionTitle}'
        : '';
    return '${scope}__${cat}__${book.title}$version';
  }

  /// מפתח ההגדרות של ספר בשולחן עבודה; בלי שולחן הוא המפתח הגלובלי.
  static String scopedKey(String key, String? workspaceId) =>
      workspaceId == null || workspaceId.isEmpty ? key : '$key@ws:$workspaceId';

  /// ההגדרות של השולחן, ובהיעדרן ההגדרות הגלובליות של הספר.
  static Future<Map<String, dynamic>?> _loadLayered(
    String key,
    String legacyName,
    String? workspaceId,
  ) async {
    final scoped = scopedKey(key, workspaceId);
    if (scoped != key) {
      final json = await loadSettings(scoped);
      if (json != null) return json;
    }
    await _migrateLegacyFile(key, legacyName);
    return loadSettings(key);
  }

  /// כותב לקובץ השולחן; בלי שולחן, לקובץ הגלובלי.
  static Future<void> _saveScoped(
    String key,
    String legacyName,
    String? workspaceId,
    Map<String, dynamic> json,
  ) async {
    final scoped = scopedKey(key, workspaceId);
    if (json.isEmpty) {
      await (scoped == key
          ? _clearOrTombstone(key, legacyName)
          : deleteSettings(scoped));
    } else {
      await saveSettings(scoped, json);
    }
  }

  /// שם קובץ יציב באורך קבוע מהמפתח (hash). מונע התנגשות מהמרה לא-חד-חד-ערכית
  /// של נתיבים (a_b.pdf מול a\b.pdf) וחריגה ממגבלת אורך שם הקובץ.
  static String _hashKey(String key) =>
      sha1.convert(utf8.encode(key)).toString();

  /// תור סדרתי לפי קובץ (hash), למניעת דריסה הדדית בין קריאה-שינוי-כתיבה של
  /// שמירות, מחיקות וניקוי הרצות במקביל על אותו קובץ. ממופתח ב-hash כדי
  /// שגם הניקוי (שמכיר רק את שם הקובץ) וגם השמירות (שמכירות את המפתח) ינעלו
  /// על אותו ערך.
  static final Map<String, Future<void>> _fileLocks = {};
  static Completer<void>? _resetGate;

  /// מריץ [action] בזו-אחר-זו עם שאר הפעולות על אותו [lockKey] (hash הקובץ).
  static Future<T> runLocked<T>(
    String lockKey,
    Future<T> Function() action,
  ) async {
    while (_resetGate != null) {
      await _resetGate!.future;
    }
    final previous = _fileLocks[lockKey] ?? Future.value();
    // התעלמות מכשל קודם רק לצורך המשכיות התור; כל קורא מקבל את שגיאתו דרך await.
    final current = previous
        .then<void>((_) {}, onError: (_) {})
        .then((_) => action());
    final gate = current.then((_) {}, onError: (_) {});
    _fileLocks[lockKey] = gate;
    try {
      return await current;
    } finally {
      if (identical(_fileLocks[lockKey], gate)) {
        _fileLocks.remove(lockKey);
      }
    }
  }

  /// גרסת נוחות הנועלת לפי [key] של ספר (ממיר ל-hash פנימית).
  static Future<T> runLockedForKey<T>(
    String key,
    Future<T> Function() action,
  ) => runLocked(_hashKey(key), action);

  /// ממתין לסיום כל פעולות ההגדרות הפר-ספריות שיצאו לדרך.
  ///
  /// חובה לפני מחיקת תיקיית ההגדרות: שמירה שלא ממתינים לה מחזיקה את הקובץ
  /// פתוח (המחיקה נכשלת ב-Windows) ומחזירה אותו לחיים אחרי המחיקה.
  /// אינו זורק (ה-gates בולעים שגיאות). אין לקרוא מתוך [runLocked] — המתנה
  /// לתור שאתה עצמך חוסם היא דדלוק. מכסה פעולה מרגע כניסתה לתור;
  /// [cleanupRedundantSettings] סורק את התיקייה לפני כן, ולכן מגן על עצמו
  /// בבדיקות קיום בתוך הנעילה במקום להסתמך על ה-barrier.
  static Future<void> settle() async {
    while (_resetGate != null) {
      await _resetGate!.future;
    }
    await _settleFileLocks();
  }

  static Future<void> _settleFileLocks() async {
    // כל ערך הוא הפעולה האחרונה בתור של קובץ, והתור סדרתי — ההמתנה לו
    // מכסה את כולו. הלולאה קולטת פעולות שנוספו בזמן ההמתנה.
    while (_fileLocks.isNotEmpty) {
      await Future.wait(_fileLocks.values.toList());
    }
  }

  /// תאימות לאחור: קבצים ישנים מופתחו לפי שם הספר בלבד. אם אין קובץ למפתח
  /// החדש אך קיים קובץ-מורשת לפי השם — מעתיקים אותו (copy, לא rename) כדי
  /// שגם ספר נוסף בעל אותו שם יוכל לרשת את ההגדרות הישנות. בהעתקה, שדות
  /// ששווים לברירת המחדל הגלובלית מנורמלים החוצה כדי שהספר יירש שינויים
  /// עתידיים בברירת המחדל במקום לקבע override מיושן.
  static Future<void> _migrateLegacyFile(String key, String legacyName) async {
    try {
      final dir = await _getSettingsDirectory();
      final newPath = '${dir.path}/settings_${_hashKey(key)}.json';
      if (await File(newPath).exists()) return;
      final legacyPath =
          '${dir.path}/settings_${_sanitizeBookName(legacyName)}.json';
      if (newPath == legacyPath) return;
      final legacyFile = File(legacyPath);
      if (!await legacyFile.exists()) return;

      final normalized = _normalizeAgainstGlobalDefaults(
        await legacyFile.readAsString(),
      );
      if (normalized == null) {
        await legacyFile.copy(newPath);
      } else if (normalized.isEmpty) {
        // הכל זהה לברירת המחדל: tombstone מונע מיגרציה חוזרת שתחיה את
        // ה-override אם ברירת המחדל תשתנה בעתיד.
        await saveSettings(key, const {resetMarker: true});
      } else {
        await saveSettings(key, normalized);
      }
    } catch (e) {
      debugPrint('❌ Error migrating per-book settings: $e');
    }
  }

  /// מסיר מ-JSON של legacy שדות ששווים לברירת המחדל הגלובלית הנוכחית.
  /// מחזיר null כשאי-אפשר לנרמל (JSON פגום או Settings לא מאותחל) —
  /// ואז ההעתקה נשארת גולמית כבעבר.
  static Map<String, dynamic>? _normalizeAgainstGlobalDefaults(String raw) {
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final cleaned = Map<String, dynamic>.of(json);
      if (cleaned['fontSize'] ==
          (Settings.getValue<double>('key-font-size') ??
              AppFonts.defaultReadingSize)) {
        cleaned.remove('fontSize');
      }
      final policy = SettingsRepository().loadTextDisplayPolicy();
      _removeRedundantDisplayFields(
        cleaned,
        defaultRemoveNikud: policy.defaultRemoveNikud,
        removeNikudFromTanach: policy.removeNikudFromTanach,
        defaultRemovePunctuation: policy.defaultRemovePunctuation,
      );
      if (cleaned['commentatorsBelow'] ==
          !(Settings.getValue<bool>('key-splited-view') ?? true)) {
        cleaned.remove('commentatorsBelow');
      }
      if (cleaned['continuousReadingMode'] ==
          (Settings.getValue<bool>('key-continuous-reading-mode') ?? false)) {
        cleaned.remove('continuousReadingMode');
      }
      return cleaned;
    } catch (_) {
      return null;
    }
  }

  /// מסיר override של ניקוד/פיסוק ששווה לברירת המחדל האפקטיבית של הספר.
  /// החרגות התנ"ך נגזרות מדגל isTanach שנשמר לצד ה-override.
  static void _removeRedundantDisplayFields(
    Map<String, dynamic> cleaned, {
    required bool defaultRemoveNikud,
    required bool removeNikudFromTanach,
    required bool defaultRemovePunctuation,
  }) {
    final isTanach = cleaned['isTanach'] == true;

    final effectiveNikud = shouldRemoveNikudForBook(
      defaultRemoveNikud: defaultRemoveNikud,
      removeNikudFromTanach: removeNikudFromTanach,
      isTanach: isTanach,
    );
    if (cleaned['removeNikud'] == effectiveNikud) {
      cleaned.remove('removeNikud');
    }

    final effectivePunctuation = shouldRemovePunctuationForBook(
      defaultRemovePunctuation: defaultRemovePunctuation,
      isTanach: isTanach,
    );
    if (cleaned['removePunctuation'] == effectivePunctuation) {
      cleaned.remove('removePunctuation');
    }

    // הדגל הוא לוויין של ה-overrides; בלעדיהם אין לו משמעות.
    if (!cleaned.containsKey('removePunctuation') &&
        !cleaned.containsKey('removeNikud')) {
      cleaned.remove('isTanach');
    }
  }

  /// סמן "אופס" בקובץ ההגדרות. נכתב במקום מחיקה כשקיים קובץ-מורשת, כדי
  /// שהמיגרציה לא תשחזר את ההגדרות הישנות מ-legacy בפתיחה הבאה.
  static const String resetMarker = '__reset__';

  /// איפוס/מחיקת הגדרות ספר. אם קיים קובץ-מורשת לאותו שם — כותבים tombstone
  /// במקום מחיקה (כך שהמיגרציה לא תשחזר, וה-legacy המשותף נשאר לספרים אחרים
  /// בעלי אותו שם שטרם עברו מיגרציה). אחרת — מחיקה רגילה ונקייה.
  static Future<void> _clearOrTombstone(String key, String legacyName) async {
    final dir = await _getSettingsDirectory();
    final legacyFile = File(
      '${dir.path}/settings_${_sanitizeBookName(legacyName)}.json',
    );
    if (await legacyFile.exists()) {
      await saveSettings(key, const {resetMarker: true});
    } else {
      await deleteSettings(key);
    }
  }

  /// קבלת נתיב תיקיית ההגדרות
  /// נשמרת תחת שורש הנתונים האחיד של האפליקציה.
  static Future<Directory> _getSettingsDirectory() async {
    final settingsDir = Directory(await AppPaths.getPerBookSettingsPath());
    if (!await settingsDir.exists()) {
      await settingsDir.create(recursive: true);
    }
    return settingsDir;
  }

  /// יצירת שם קובץ בטוח מתוך שם ספר
  static String _sanitizeBookName(String bookName) {
    // הסרת תווים לא חוקיים משם הקובץ
    return bookName
        .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
        .replaceAll(' ', '_');
  }

  /// קבלת נתיב קובץ הגדרות לספר (לפי hash של המפתח)
  static Future<File> _getSettingsFile(String key) async {
    final dir = await _getSettingsDirectory();
    return File('${dir.path}/settings_${_hashKey(key)}.json');
  }

  /// שמירת הגדרות לספר
  static Future<void> saveSettings(
    String bookName,
    Map<String, dynamic> settings,
  ) async {
    try {
      final file = await _getSettingsFile(bookName);
      debugPrint('📁 Saving to file: ${file.path}');
      final json = jsonEncode(settings);
      debugPrint('📄 JSON content: $json');
      await file.writeAsString(json);
      debugPrint('✅ Saved per-book settings for: $bookName');
    } catch (e) {
      debugPrint('❌ Error saving per-book settings: $e');
      rethrow;
    }
  }

  /// טעינת הגדרות של ספר
  static Future<Map<String, dynamic>?> loadSettings(String bookName) async {
    try {
      final file = await _getSettingsFile(bookName);
      debugPrint('📁 Looking for file: ${file.path}');
      if (!await file.exists()) {
        debugPrint('📁 File does not exist');
        return null;
      }
      final json = await file.readAsString();
      debugPrint('📄 JSON content: $json');
      final settings = jsonDecode(json) as Map<String, dynamic>;
      debugPrint('✅ Loaded per-book settings for: $bookName');
      return settings;
    } catch (e) {
      debugPrint('❌ Error loading per-book settings: $e');
      return null;
    }
  }

  /// מחיקת הגדרות של ספר
  static Future<void> deleteSettings(String bookName) async {
    try {
      final file = await _getSettingsFile(bookName);
      if (await file.exists()) {
        await file.delete();
        debugPrint('✅ Deleted per-book settings for: $bookName');
      }
    } catch (e) {
      debugPrint('❌ Error deleting per-book settings: $e');
    }
  }

  /// מחיקת כל קבצי ההגדרות. מחזיר האם המחיקה הושלמה.
  ///
  /// ה-[settle] מחייב: בלעדיו שמירה תלויה מכשילה את המחיקה או כותבת את
  /// הקובץ מחדש אחריה. הנתיב נבנה ישירות ולא דרך [_getSettingsDirectory],
  /// שיוצר את התיקייה — אין טעם ליצור תיקייה רק כדי למחוק אותה.
  static Future<bool> deleteAllSettings() async {
    while (_resetGate != null) {
      await _resetGate!.future;
    }
    final resetGate = Completer<void>();
    _resetGate = resetGate;
    try {
      await _settleFileLocks();
      final dir = Directory(await AppPaths.getPerBookSettingsPath());
      if (await dir.exists()) {
        await dir.delete(recursive: true);
        debugPrint('✅ Deleted all per-book settings');
      }
      return true;
    } catch (e) {
      debugPrint('❌ Error deleting all per-book settings: $e');
      return false;
    } finally {
      _resetGate = null;
      resetGate.complete();
    }
  }

  /// ניקוי קבצי הגדרות שהפכו למיותרים (זהים לברירת המחדל)
  static Future<void> cleanupRedundantSettings({
    required double defaultFontSize,
    required bool defaultRemoveNikud,
    required bool defaultShowSplitView,
    bool removeNikudFromTanach = false,
    bool defaultRemovePunctuation = false,
    bool defaultContinuousReadingMode = false,
  }) async {
    try {
      final dir = await _getSettingsDirectory();
      if (!await dir.exists()) {
        return;
      }

      final files = (await dir.list().toList()).whereType<File>();
      int cleanedCount = 0;

      // hash של קובץ פר-ספר הוא SHA-1 (40 תווי hex). קובצי legacy (שם מ-
      // sanitize של כותרת) אינם נוגעים כאן: הם read-only artifact, וה-override
      // שלהם מנוקה כשהם היגרו לקובץ hash — בלי להתנגש עם מיגרציה מקבילה.
      final hashPattern = RegExp(r'settings_([0-9a-f]{40})\.json$');

      for (final file in files) {
        final match = hashPattern.firstMatch(file.path);
        if (match == null) continue;

        // כל קובץ hash מטופל דרך תור הנעילה שלו (עקבי עם mutate/save/delete),
        // כדי שקריאה-שינוי-כתיבה לא תדרוס פעולה פר-ספרית מקבילה. הקריאה נעשית
        // בתוך הנעילה כי הקובץ עלול להשתנות בזמן ההמתנה בתור.
        await runLocked(match.group(1)!, () async {
          try {
            if (!await file.exists()) return;
            final json =
                jsonDecode(await file.readAsString()) as Map<String, dynamic>;

            // קובץ tombstone (איפוס) חייב לשרוד את הניקוי, אחרת המיגרציה
            // תשחזר את ה-legacy בפתיחה הבאה.
            if (json.containsKey(resetMarker)) return;

            // הסרת שדות שהפכו זהים לברירת המחדל הגלובלית — הספר יירש אותה.
            // מסירים שדה-שדה (לא קובץ שלם) כדי שגם קובץ עם שדה פר-ספר אמיתי
            // (מפרשים/רוחבים) לא ישאיר override מיושן שסותר את ברירת המחדל.
            final cleaned = Map<String, dynamic>.of(json);
            if (cleaned['fontSize'] == defaultFontSize) {
              cleaned.remove('fontSize');
            }
            _removeRedundantDisplayFields(
              cleaned,
              defaultRemoveNikud: defaultRemoveNikud,
              removeNikudFromTanach: removeNikudFromTanach,
              defaultRemovePunctuation: defaultRemovePunctuation,
            );
            if (cleaned['commentatorsBelow'] == !defaultShowSplitView) {
              cleaned.remove('commentatorsBelow');
            }
            if (cleaned['continuousReadingMode'] ==
                defaultContinuousReadingMode) {
              cleaned.remove('continuousReadingMode');
            }

            if (cleaned.isEmpty) {
              await file.delete();
              cleanedCount++;
              debugPrint('🧹 Cleaned redundant settings file: ${file.path}');
            } else if (cleaned.length != json.length) {
              await file.writeAsString(jsonEncode(cleaned));
              cleanedCount++;
              debugPrint('🧹 Trimmed redundant fields from: ${file.path}');
            }
          } catch (e) {
            debugPrint('❌ Error processing file ${file.path}: $e');
          }
        });
      }

      if (cleanedCount > 0) {
        debugPrint('🧹 Cleaned $cleanedCount redundant settings files');
      }
    } catch (e) {
      debugPrint('❌ Error cleaning redundant settings: $e');
    }
  }
}

/// הגדרות פר-ספר לספרי טקסט
class TextBookPerBookSettings {
  final double? fontSize;
  final double? commentatorsFontSize;
  final double? lineHeight;
  final bool? commentatorsBelow; // true = מתחת, false = בצד
  final bool? removeNikud;
  final bool? removePunctuation;

  /// נשמר לצד [removePunctuation]: בתנ"ך ברירת המחדל האפקטיבית לפיסוק היא
  /// תמיד false, והניקוי (שרואה רק קובץ hash) זקוק לדגל כדי לחשב אותה.
  final bool? isTanach;

  /// שכבת תצוגת הטקסט של הספר (ניקוד/טעמים/פיסוק/שם הוי"ה/ציונים לכל
  /// חריץ). מחליפה את [removeNikud] ו-[removePunctuation], שנשמרים לקריאה
  /// בלבד מקבצים ישנים.
  final TextDisplayLayer? displayLayer;
  final bool? continuousReadingMode;

  /// המפרשים הנבחרים בספר זה. נשמר תמיד (לא תלוי ב-enablePerBookSettings) כדי
  /// שבחירת המשתמש תיטען בכל פתיחה. רשימה ריקה = המשתמש ביטל את כל הבחירה.
  final List<String>? activeCommentators;

  /// בחירת המפרשים האחרונה בכרטיסיית מפרשים של ספר זה, נפרדת מ-
  /// [activeCommentators] של החלונית הצדדית. כרטיסיית מפרשים חדשה נפתחת ממנה.
  final List<String>? commentatorsTabSelection;

  // רוחב/גודל הטורים בצורת הדף (נשמר רק אם המשתמש שינה אותם בתצוגה זו)
  final double? pageShapeLeftWidth; // רוחב טור המפרש השמאלי
  final double? pageShapeRightWidth; // רוחב טור המפרש הימני
  final double? pageShapeBottomHeight; // גובה הטור התחתון
  final double? pageShapeBottomLeftWidth; // רוחב המפרש התחתון-שמאלי

  TextBookPerBookSettings({
    this.fontSize,
    this.commentatorsFontSize,
    this.lineHeight,
    this.commentatorsBelow,
    this.removeNikud,
    this.removePunctuation,
    this.isTanach,
    this.displayLayer,
    this.continuousReadingMode,
    this.activeCommentators,
    this.commentatorsTabSelection,
    this.pageShapeLeftWidth,
    this.pageShapeRightWidth,
    this.pageShapeBottomHeight,
    this.pageShapeBottomLeftWidth,
  });

  // מיגרציה לפי כותרת עלולה להעתיק לספר אישי בחירה ממקור אחר.
  static String _activeCommentatorsKey(bool forUserBook) =>
      forUserBook ? 'userBookActiveCommentators' : 'activeCommentators';

  Map<String, dynamic> toJson({bool forUserBook = false}) => {
    if (fontSize != null) 'fontSize': fontSize,
    if (commentatorsFontSize != null)
      'commentatorsFontSize': commentatorsFontSize,
    if (lineHeight != null) 'lineHeight': lineHeight,
    if (commentatorsBelow != null) 'commentatorsBelow': commentatorsBelow,
    if (removeNikud != null) 'removeNikud': removeNikud,
    if (removePunctuation != null) 'removePunctuation': removePunctuation,
    if (isTanach != null) 'isTanach': isTanach,
    if (displayLayer != null && displayLayer!.isNotEmpty)
      'display': displayLayer!.toJson(),
    if (continuousReadingMode != null)
      'continuousReadingMode': continuousReadingMode,
    if (activeCommentators != null)
      _activeCommentatorsKey(forUserBook): activeCommentators,
    if (commentatorsTabSelection != null)
      'commentatorsTabSelection': commentatorsTabSelection,
    if (pageShapeLeftWidth != null) 'pageShapeLeftWidth': pageShapeLeftWidth,
    if (pageShapeRightWidth != null) 'pageShapeRightWidth': pageShapeRightWidth,
    if (pageShapeBottomHeight != null)
      'pageShapeBottomHeight': pageShapeBottomHeight,
    if (pageShapeBottomLeftWidth != null)
      'pageShapeBottomLeftWidth': pageShapeBottomLeftWidth,
  };

  factory TextBookPerBookSettings.fromJson(
    Map<String, dynamic> json, {
    bool forUserBook = false,
  }) {
    return TextBookPerBookSettings(
      fontSize: json['fontSize'] as double?,
      commentatorsFontSize: (json['commentatorsFontSize'] as num?)?.toDouble(),
      lineHeight: (json['lineHeight'] as num?)?.toDouble(),
      commentatorsBelow: json['commentatorsBelow'] as bool?,
      removeNikud: json['removeNikud'] as bool?,
      removePunctuation: json['removePunctuation'] as bool?,
      isTanach: json['isTanach'] as bool?,
      displayLayer: json['display'] is Map
          ? TextDisplayLayer.fromJson(
              Map<String, dynamic>.from(json['display'] as Map),
            )
          : null,
      continuousReadingMode: json['continuousReadingMode'] as bool?,
      activeCommentators:
          (json[_activeCommentatorsKey(forUserBook)] as List<dynamic>?)
              ?.cast<String>(),
      commentatorsTabSelection:
          (json['commentatorsTabSelection'] as List<dynamic>?)?.cast<String>(),
      pageShapeLeftWidth: (json['pageShapeLeftWidth'] as num?)?.toDouble(),
      pageShapeRightWidth: (json['pageShapeRightWidth'] as num?)?.toDouble(),
      pageShapeBottomHeight: (json['pageShapeBottomHeight'] as num?)
          ?.toDouble(),
      pageShapeBottomLeftWidth: (json['pageShapeBottomLeftWidth'] as num?)
          ?.toDouble(),
    );
  }

  /// שכבת התצוגה האפקטיבית: החדשה, או תרגום השדות הישנים כשאין חדשה.
  TextDisplayLayer get effectiveDisplayLayer =>
      displayLayer ??
      legacyBookDisplayLayer(
        removeNikud: removeNikud,
        removePunctuation: removePunctuation,
      );

  TextBookPerBookSettings copyWith({
    double? fontSize,
    double? commentatorsFontSize,
    double? lineHeight,
    bool? commentatorsBelow,
    bool? removeNikud,
    bool? removePunctuation,
    TextDisplayLayer? displayLayer,
    bool? continuousReadingMode,
    List<String>? activeCommentators,
    List<String>? commentatorsTabSelection,
    bool clearActiveCommentators = false,
    bool clearCommentatorsTabSelection = false,
    double? pageShapeLeftWidth,
    double? pageShapeRightWidth,
    double? pageShapeBottomHeight,
    double? pageShapeBottomLeftWidth,
  }) {
    return TextBookPerBookSettings(
      fontSize: fontSize ?? this.fontSize,
      commentatorsFontSize: commentatorsFontSize ?? this.commentatorsFontSize,
      lineHeight: lineHeight ?? this.lineHeight,
      commentatorsBelow: commentatorsBelow ?? this.commentatorsBelow,
      removeNikud: removeNikud ?? this.removeNikud,
      removePunctuation: removePunctuation ?? this.removePunctuation,
      isTanach: isTanach,
      displayLayer: displayLayer ?? this.displayLayer,
      continuousReadingMode:
          continuousReadingMode ?? this.continuousReadingMode,
      activeCommentators: clearActiveCommentators
          ? null
          : activeCommentators ?? this.activeCommentators,
      commentatorsTabSelection: clearCommentatorsTabSelection
          ? null
          : commentatorsTabSelection ?? this.commentatorsTabSelection,
      pageShapeLeftWidth: pageShapeLeftWidth ?? this.pageShapeLeftWidth,
      pageShapeRightWidth: pageShapeRightWidth ?? this.pageShapeRightWidth,
      pageShapeBottomHeight:
          pageShapeBottomHeight ?? this.pageShapeBottomHeight,
      pageShapeBottomLeftWidth:
          pageShapeBottomLeftWidth ?? this.pageShapeBottomLeftWidth,
    );
  }

  /// עדכון אטומי של ההגדרות הפר-ספריות לספר נתון.
  ///
  /// [transform] מקבלת את ההגדרות הקיימות (או null אם אין) ומחזירה את
  /// ההגדרות לשמירה. אם התוצאה null או ריקה (כל השדות null) — הקובץ נמחק.
  /// כל הפעולות על אותו קובץ מבוצעות בזו אחר זו (דרך תור הנעילה המשותף), כך
  /// שה-load תמיד רואה את התוצאה של הכתיבה הקודמת.
  static Future<void> mutate(
    Book book,
    FutureOr<TextBookPerBookSettings?> Function(
      TextBookPerBookSettings? existing,
    )
    transform, {
    String? workspaceId,
  }) async {
    final key = PerBookSettings.bookKey(book);
    await PerBookSettings.runLockedForKey(key, () async {
      final existingJson = await PerBookSettings._loadLayered(
        key,
        book.title,
        workspaceId,
      );
      final existing = existingJson == null
          ? null
          : TextBookPerBookSettings.fromJson(
              existingJson,
              forUserBook: book.isUserBook,
            );
      final updated = await transform(existing);
      await PerBookSettings._saveScoped(
        key,
        book.title,
        workspaceId,
        updated?.toJson(forUserBook: book.isUserBook) ?? const {},
      );
    });
  }

  /// שומר את בחירת המפרשים של כרטיסיית מפרשים לספר (issue #5810).
  static Future<void> saveCommentatorsTabSelection(
    Book book,
    List<String> commentators, {
    String? workspaceId,
  }) => mutate(
    book,
    (existing) => (existing ?? TextBookPerBookSettings()).copyWith(
      commentatorsTabSelection: List<String>.from(commentators),
    ),
    workspaceId: workspaceId,
  );

  /// מחיל את ברירת המחדל לקטגוריה על החלונית אם הבחירה עודנה אותה בחירה.
  static Future<void> clearActiveCommentators(
    Book book, {
    List<String>? expected,
    String? workspaceId,
  }) => mutate(
    book,
    (existing) =>
        expected == null || listEquals(existing?.activeCommentators, expected)
        ? existing?.copyWith(clearActiveCommentators: true)
        : existing,
    workspaceId: workspaceId,
  );

  /// מחיל ברירת מחדל לכרטיסייה בלי לדרוס בחירה ששונתה בזמן השמירה.
  static Future<void> clearCommentatorsTabSelection(
    Book book,
    List<String> expected, {
    String? workspaceId,
  }) => mutate(
    book,
    (existing) => listEquals(existing?.commentatorsTabSelection, expected)
        ? existing?.copyWith(clearCommentatorsTabSelection: true)
        : existing,
    workspaceId: workspaceId,
  );

  /// טעינת הגדרות
  static Future<TextBookPerBookSettings?> load(
    Book book, {
    String? workspaceId,
  }) async {
    final key = PerBookSettings.bookKey(book);
    return PerBookSettings.runLockedForKey(key, () async {
      final json = await PerBookSettings._loadLayered(
        key,
        book.title,
        workspaceId,
      );
      if (json == null) return null;
      return TextBookPerBookSettings.fromJson(
        json,
        forUserBook: book.isUserBook,
      );
    });
  }

  /// מחיקת הגדרות
  static Future<void> delete(Book book, {String? workspaceId}) async {
    final key = PerBookSettings.bookKey(book);
    await PerBookSettings.runLockedForKey(
      key,
      () => PerBookSettings._saveScoped(key, book.title, workspaceId, const {}),
    );
  }
}

/// מצב תצוגת PDF
enum PdfLayoutMode {
  regularView, // תצוגה רגילה
  bookView, // תצוגת ספר — עמוד ראשון בודד (עם "עמוד ריק" לצדו)
  bookViewNoCover, // תצוגת ספר — זוגות מהעמוד הראשון: (1,2), (3,4)
}

extension PdfLayoutModeX on PdfLayoutMode {
  bool get isBookView => this != PdfLayoutMode.regularView;

  /// האם העמוד הראשון עומד לבדו בתצוגת ספר (כמו עמוד שער).
  bool get hasCoverPage => this == PdfLayoutMode.bookView;
}

/// הגדרות פר-ספר לספרי PDF
class PdfBookPerBookSettings {
  final double? zoom;
  final double? commentatorsFontSize;
  final List<String>? activeCommentators;
  final List<String>? commentatorsTabSelection;
  final PdfLayoutMode? layoutMode;

  PdfBookPerBookSettings({
    this.zoom,
    this.commentatorsFontSize,
    this.activeCommentators,
    this.commentatorsTabSelection,
    this.layoutMode,
  });

  PdfBookPerBookSettings copyWith({
    double? zoom,
    double? commentatorsFontSize,
    bool clearCommentatorsFontSize = false,
    List<String>? activeCommentators,
    List<String>? commentatorsTabSelection,
    PdfLayoutMode? layoutMode,
  }) {
    return PdfBookPerBookSettings(
      zoom: zoom ?? this.zoom,
      commentatorsFontSize: clearCommentatorsFontSize
          ? null
          : commentatorsFontSize ?? this.commentatorsFontSize,
      activeCommentators: activeCommentators ?? this.activeCommentators,
      commentatorsTabSelection:
          commentatorsTabSelection ?? this.commentatorsTabSelection,
      layoutMode: layoutMode ?? this.layoutMode,
    );
  }

  /// גרסת קנה המידה שבו נמדד [zoom]. קובץ בלי השדה נכתב כשפריסת תצוגת
  /// הספר עבדה בחצי גודל, ולכן הזום שבו שווה לכפליים הזום של היום.
  static const int _zoomLayoutVersion = 2;
  static const double _legacyBookViewZoomFactor = 0.5;

  Map<String, dynamic> toJson() => {
    if (zoom != null) 'zoom': zoom,
    if (zoom != null) 'zoomLayoutVersion': _zoomLayoutVersion,
    'commentatorsFontSize': ?commentatorsFontSize,
    if (activeCommentators != null) 'activeCommentators': activeCommentators,
    'commentatorsTabSelection': ?commentatorsTabSelection,
    if (layoutMode != null) 'layoutMode': layoutMode!.name,
  };

  factory PdfBookPerBookSettings.fromJson(Map<String, dynamic> json) {
    final layoutMode = json['layoutMode'] != null
        ? PdfLayoutMode.values.firstWhere(
            (e) => e.name == json['layoutMode'],
            orElse: () => PdfLayoutMode.regularView,
          )
        : null;
    final rawZoom = (json['zoom'] as num?)?.toDouble();
    // בלי layoutMode שמור אי אפשר לדעת באיזו תצוגה נמדד הזום — לא ממירים,
    // כי המרה מיותרת מורגשת יותר מהמרה שהוחמצה.
    final needsLayoutMigration =
        (json['zoomLayoutVersion'] as int? ?? 1) < _zoomLayoutVersion &&
        (layoutMode?.isBookView ?? false);

    return PdfBookPerBookSettings(
      zoom: rawZoom != null && needsLayoutMigration
          ? rawZoom * _legacyBookViewZoomFactor
          : rawZoom,
      commentatorsFontSize: (json['commentatorsFontSize'] as num?)?.toDouble(),
      activeCommentators: (json['activeCommentators'] as List<dynamic>?)
          ?.cast<String>(),
      commentatorsTabSelection:
          (json['commentatorsTabSelection'] as List<dynamic>?)?.cast<String>(),
      layoutMode: layoutMode,
    );
  }

  /// שמירת הגדרות
  Future<void> save(
    Book book, {
    bool clearCommentatorsFontSize = false,
    String? workspaceId,
  }) async {
    final key = PerBookSettings.bookKey(book);
    await PerBookSettings.runLockedForKey(key, () async {
      final existingJson = await PerBookSettings._loadLayered(
        key,
        book.title,
        workspaceId,
      );
      final existingSettings = existingJson == null
          ? null
          : PdfBookPerBookSettings.fromJson(existingJson);
      final settingsToSave =
          existingSettings?.copyWith(
            zoom: zoom,
            commentatorsFontSize: commentatorsFontSize,
            clearCommentatorsFontSize: clearCommentatorsFontSize,
            activeCommentators: activeCommentators,
            commentatorsTabSelection: commentatorsTabSelection,
            layoutMode: layoutMode,
          ) ??
          copyWith(clearCommentatorsFontSize: clearCommentatorsFontSize);

      final json = settingsToSave.toJson();
      if (clearCommentatorsFontSize || json.isNotEmpty) {
        await PerBookSettings._saveScoped(key, book.title, workspaceId, json);
      } else {
        await PerBookSettings.saveSettings(
          PerBookSettings.scopedKey(key, workspaceId),
          json,
        );
      }
    });
  }

  /// ניקוי בחירת המפרשים הפר-ספרית בלבד (זום ופריסה נשמרים). משמש אחרי
  /// קביעת מפרשים לקטגוריה, כדי שהקביעה תחול גם על הספר הנוכחי.
  static Future<void> clearActiveCommentators(
    Book book, {
    List<String>? expected,
    String? workspaceId,
  }) => _clearSelection(
    book,
    expected: expected,
    tab: false,
    workspaceId: workspaceId,
  );

  static Future<void> clearCommentatorsTabSelection(
    Book book,
    List<String> expected, {
    String? workspaceId,
  }) => _clearSelection(
    book,
    expected: expected,
    tab: true,
    workspaceId: workspaceId,
  );

  static Future<void> _clearSelection(
    Book book, {
    required List<String>? expected,
    required bool tab,
    String? workspaceId,
  }) async {
    final key = PerBookSettings.bookKey(book);
    await PerBookSettings.runLockedForKey(key, () async {
      final json = await PerBookSettings._loadLayered(
        key,
        book.title,
        workspaceId,
      );
      if (json == null) return;
      final existing = PdfBookPerBookSettings.fromJson(json);
      final current = tab
          ? existing.commentatorsTabSelection
          : existing.activeCommentators;
      if (current == null ||
          (expected != null && !listEquals(current, expected))) {
        return;
      }
      final updated = PdfBookPerBookSettings(
        zoom: existing.zoom,
        commentatorsFontSize: existing.commentatorsFontSize,
        activeCommentators: tab ? existing.activeCommentators : null,
        commentatorsTabSelection: tab
            ? null
            : existing.commentatorsTabSelection,
        layoutMode: existing.layoutMode,
      );
      await PerBookSettings._saveScoped(
        key,
        book.title,
        workspaceId,
        updated.toJson(),
      );
    });
  }

  /// טעינת הגדרות
  static Future<PdfBookPerBookSettings?> load(
    Book book, {
    String? workspaceId,
  }) async {
    final key = PerBookSettings.bookKey(book);
    return PerBookSettings.runLockedForKey(key, () async {
      final json = await PerBookSettings._loadLayered(
        key,
        book.title,
        workspaceId,
      );
      if (json == null) return null;
      return PdfBookPerBookSettings.fromJson(json);
    });
  }

  /// מחיקת הגדרות
  static Future<void> delete(Book book, {String? workspaceId}) async {
    final key = PerBookSettings.bookKey(book);
    await PerBookSettings.runLockedForKey(
      key,
      () => PerBookSettings._saveScoped(key, book.title, workspaceId, const {}),
    );
  }
}
