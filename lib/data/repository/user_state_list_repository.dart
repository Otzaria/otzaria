import 'package:flutter/foundation.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/utils/file/hive_utils.dart';

/// רשימה טיפוסית של מצב המשתמש (היסטוריה, סימניות, שולחנות) על גבי
/// [UserStateListStore]. `T` צריך `fromJson`/`toJson`.
///
/// ## שני נתיבים, ורק אחד מהם כותב
///
/// [load] סובלני לרשומה פגומה (היא מדולגת). [mutate] הוא נתיב הכתיבה, והוא
/// מחיל את השינוי על הרשימה **הטרייה** מהמסד — לא על עותק שבזיכרון.
class UserStateListRepository<T> {
  UserStateListRepository({
    required this.boxName,
    required this.key,
    required this.fromJson,
    required this.toJson,
    this.decodeInBackground = false,
    UserStateListStore? store,
  }) : _store = store ?? UserStateListStore.instance;

  /// שם המאגר ההיסטורי (Hive box) — נשאר כמזהה הרשימה במסד.
  final String boxName;
  final String key;
  final T Function(Map<String, dynamic>) fromJson;
  final Map<String, dynamic> Function(T) toJson;

  /// ה-JSON של רשימה גדולה מפוענח תמיד ב-isolate; כש-true גם [fromJson] רץ שם,
  /// ולכן רק כשהוא מייצר נתונים טהורים — טאב משחזר bloc-ים, ואסור לבנות אותם ב-isolate אחר.
  final bool decodeInBackground;
  final UserStateListStore _store;

  /// מזהה הכותב: כל חלון מחזיק מופע משלו, וכך מסנן רק את הכתיבות שלו.
  final Object _origin = Object();

  /// אות שהרשימה הזו שונתה בחלון אחר. כתיבה של המופע הזה אינה מחזירה אות.
  Stream<void> get remoteChanges => _store.changes.where(
    (changed) =>
        changed.box == boxName &&
        changed.key == key &&
        !identical(changed.origin, _origin),
  );

  /// טוען את הרשימה. כשל קריאה מהמסד מתפשט — "לא ידוע" אינו "ריק", וגיבוי
  /// שנכתב מרשימה ריקה כזו היה מוחק את הנתונים בשחזור.
  Future<List<T>> load() async {
    if (decodeInBackground) {
      return _store.readDecoded(
        boxName,
        key,
        _entriesDecoder(fromJson, '$boxName/$key'),
      );
    }
    final raw = await _store.readDecoded(
      boxName,
      key,
      UserStateListStore.decodePayload,
    );
    return _decode(raw).items;
  }

  /// [load] ואחריו [toJson] לכל פריט. עם [decodeInBackground] שניהם רצים
  /// ב-isolate, כדי שגיבוי של אלפי פריטים לא יבנה את ה-JSON על ה-UI.
  Future<List<Map<String, dynamic>>> loadJson() async {
    if (!decodeInBackground) return (await load()).map(toJson).toList();
    return _store.readDecoded(
      boxName,
      key,
      _jsonDecoder(fromJson, toJson, '$boxName/$key'),
    );
  }

  static List<Map<String, dynamic>> Function(String? payload) _jsonDecoder<T>(
    T Function(Map<String, dynamic>) fromJson,
    Map<String, dynamic> Function(T) toJson,
    String label,
  ) => (payload) {
    final decoded = _decodeEntries(
      UserStateListStore.decodePayload(payload),
      fromJson,
      label,
    );
    return decoded.items.map(toJson).toList();
  };

  // static: closure במתודת מופע הייתה לוכדת את this, שאינו נשלח ל-isolate.
  static List<T> Function(String? payload) _entriesDecoder<T>(
    T Function(Map<String, dynamic>) fromJson,
    String label,
  ) =>
      (payload) => _decodeEntries(
        UserStateListStore.decodePayload(payload),
        fromJson,
        label,
      ).items;

  /// מחיל [apply] על הרשימה הטרייה ושומר את התוצאה אטומית. מחזיר את מה שנשמר.
  ///
  /// [apply] רץ פעם אחת, באופן סינכרוני, מול הרשימה שבטרנזקציית הכתיבה.
  Future<List<T>> mutate(List<T> Function(List<T> current) apply) async {
    late List<T> next;
    await _store.mutate(boxName, key, origin: _origin, (raw) {
      final decoded = _decode(raw);
      next = apply(decoded.items);
      // ⚠️ רשומות שלא נפענחו נשמרות. הן אינן מוצגות, אבל כתיבה שמשמיטה
      // אותן מוחקת נתונים של המשתמש בגלל באג פענוח — וזה בדיוק מה שאסור.
      return [...next.map(toJson), ...decoded.undecodable];
    });
    return next;
  }

  /// כמו [mutate], אבל הפענוח, [apply] והקידוד רצים ב-isolate הכותב, ורק
  /// [R] חוזר. [apply] נוצר בפונקציה סטטית ולוכד נתונים טהורים בלבד; רק עם
  /// [decodeInBackground], כי גם [fromJson] רץ שם.
  Future<R> mutateInWorker<R>((List<T>, R) Function(List<T> current) apply) {
    assert(decodeInBackground);
    return _store.mutateInWorker(
      boxName,
      key,
      origin: _origin,
      _workerApply(fromJson, toJson, apply, '$boxName/$key'),
    );
  }

  static (List<dynamic>, R) Function(List<dynamic> raw) _workerApply<T, R>(
    T Function(Map<String, dynamic>) fromJson,
    Map<String, dynamic> Function(T) toJson,
    (List<T>, R) Function(List<T> current) apply,
    String label,
  ) => (raw) {
    final decoded = _decodeEntries(raw, fromJson, label);
    final (next, result) = apply(decoded.items);
    // כמו ב-[mutate]: רשומות שלא נפענחו נשמרות.
    return ([...next.map(toJson), ...decoded.undecodable], result);
  };

  /// כתיבת הרשימה במלואה, בלי מיזוג.
  ///
  /// ⚠️ **דריסה מוחלטת.** מוצדק בשחזור מגיבוי בלבד — שם הכוונה היא בדיוק
  /// להחליף את מה שיש. לכל שינוי אחר השתמש ב-[mutate].
  Future<void> overwrite(List<T> items) =>
      _store.write(boxName, key, items.map(toJson).toList(), origin: _origin);

  /// הפריטים שב-[raw] שמפוענחים; רשומה פגומה מדולגת, כמו ב-[load].
  List<T> decodeJson(List<dynamic> raw) => _decode(raw).items;

  /// שחזור מגיבוי: [overwrite] מ-JSON. רשומה שלא פוענחה נכתבת כמות שהיא.
  Future<void> overwriteJson(List<dynamic> raw) {
    final decoded = _decode(raw);
    return _store.write(boxName, key, [
      ...decoded.items.map(toJson),
      ...decoded.undecodable,
    ], origin: _origin);
  }

  /// "מחק הכול" פירושו הכול, כולל מה שחלון אחר הוסיף בשנייה האחרונה.
  Future<void> clear() => _store.clear(boxName, key, origin: _origin);

  _Decoded<T> _decode(List<dynamic> raw) =>
      _decodeEntries(raw, fromJson, '$boxName/$key');
}

_Decoded<T> _decodeEntries<T>(
  List<dynamic> raw,
  T Function(Map<String, dynamic>) fromJson,
  String label,
) {
  final items = <T>[];
  final undecodable = <dynamic>[];
  for (final entry in raw) {
    try {
      items.add(fromJson(castMap(entry)));
    } catch (e) {
      debugPrint('⚠️ $label: skipping undecodable entry: $e');
      undecodable.add(entry);
    }
  }
  return _Decoded(items, undecodable);
}

class _Decoded<T> {
  const _Decoded(this.items, this.undecodable);

  final List<T> items;
  final List<dynamic> undecodable;
}
