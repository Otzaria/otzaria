// Settings ו-CacheProvider מבוססים על flutter_settings_screens 0.3.4
// (MIT, Copyright (c) 2019 Harshvardhan Joshi).

import 'dart:async';

import 'package:flutter/foundation.dart';

/// ממשק האחסון שמתחת ל-[Settings].
abstract class CacheProvider {
  CacheProvider();

  Future<void> init();

  /// מסנכרן כתיבות אצל ספק שמנהל מאגר קבצים הניתן לסנכרון.
  Future<void> flush() async {}

  /// שמות המפתחות שהשתנו באחסון, אם הספק תומך בהתראות.
  Stream<String> get changes => const Stream<String>.empty();

  int? getInt(String key, {int? defaultValue});

  String? getString(String key, {String? defaultValue});

  double? getDouble(String key, {double? defaultValue});

  bool? getBool(String key, {bool? defaultValue});

  Future<void> setInt(String key, int? value);

  Future<void> setString(String key, String? value);

  Future<void> setDouble(String key, double? value);

  Future<void> setBool(String key, bool? value);

  bool containsKey(String key);

  Set getKeys();

  Future<void> remove(String key);

  Future<void> removeAll();

  Future<void> setObject<T>(String key, T? value);

  /// true: הכתיבות אינן עושות דבר.
  bool get isReadOnly => false;

  T? getValue<T>(String key, {T? defaultValue});
}

/// ספק שדיווח שהכתיבה לא הגיעה לדיסק, אף שהערך בזיכרון שלו כבר השתנה.
class SettingsWriteException implements Exception {
  const SettingsWriteException(this.key);

  final String key;

  @override
  String toString() => 'SettingsWriteException: $key was not persisted';
}

/// גישה סטטית להגדרות האפליקציה מעל [CacheProvider] שנמסר ל-[init].
class Settings {
  Settings._();

  static CacheProvider? _cacheProvider;

  /// הרישום של [setAll]: כל המפתחות שלה, בכתיבה אחת לפני שהם מתעדכנים. אם
  /// התוכנה נסגרת באמצע, [init] הבא משלים אותם ממנו.
  static const String pendingWriteKey = 'settings-pending-write';

  /// מה שכבר נרשם ועוד לא התעדכן במפתחות עצמם. קריאה רואה אותו קודם.
  static Map<String, Object?> _pending = const {};

  /// מי שמנקה את האחסון עצמו מוחק גם את הרישום, ואז אין יותר מה להשלים.
  static bool _isPending(String key) =>
      _pending.containsKey(key) &&
      (_cacheProvider?.containsKey(pendingWriteKey) ?? false);

  /// המפתחות של [setAll] שעוד לא הסתיימה. כתיבה בודדת אליהם מחכה לה.
  static final List<Map<String, Object?>> _batches = [];
  static Future<void>? _lastTask;

  static bool get isInitialized => _cacheProvider != null;

  /// התראות מספק האחסון הפעיל, כולל כתיבות שלא עברו דרך SettingsBloc.
  static Stream<String> get changes =>
      _cacheProvider?.changes ?? const Stream<String>.empty();

  static void _assertInitialized() {
    assert(
      isInitialized,
      'Must call Settings.init(cacheProvider) before using settings!',
    );
  }

  static Future<void> init({required CacheProvider cacheProvider}) async {
    _cacheProvider = cacheProvider;
    _pending = const {};
    _batches.clear();
    _lastTask = null;
    await cacheProvider.init();
    try {
      _pending = Map.from(
        cacheProvider.getValue<Map<dynamic, dynamic>>(pendingWriteKey) ??
            const {},
      );
    } catch (error) {
      // רישום פגום אינו סיבה לא להעלות את ההגדרות.
      debugPrint('Settings: ignoring an unreadable recorded write: $error');
    }
    await _tryApplyPending();
  }

  static bool containsKey(String key) {
    _assertInitialized();
    if (_isPending(key)) return _pending[key] != null;
    return _cacheProvider?.containsKey(key) ?? false;
  }

  /// מחזיר את הערך השמור, או [defaultValue] כשאין ערך או שסוגו שונה.
  static T? getValue<T>(String key, {T? defaultValue}) {
    _assertInitialized();
    if (_isPending(key)) {
      final value = _pending[key];
      return value is T ? value ?? defaultValue : defaultValue;
    }
    final provider = _cacheProvider;
    if (provider == null || !provider.containsKey(key)) return defaultValue;
    return provider.getValue<T>(key, defaultValue: defaultValue) ??
        defaultValue;
  }

  /// שומר את [value]; `null` מוחק את המפתח. ספק שלא הצליח לכתוב לדיסק ממשיך עם
  /// הערך שבזיכרון, כדי שהתוכנה תפעל גם כשהדיסק מלא או חסום.
  static Future<void> setValue<T>(String key, T value) async {
    _assertInitialized();
    try {
      // גם כשהרישום נמחק ברגע זה: אם המחיקה תיכשל, הוא יחזור וידרוס.
      if (_pending.containsKey(key) ||
          _batches.any((batch) => batch.containsKey(key))) {
        await _enqueue(_applyPending);
      }
      if (value == null) {
        await _cacheProvider?.remove(key);
      } else {
        await _cacheProvider?.setObject<T>(key, value);
      }
    } on SettingsWriteException catch (error) {
      debugPrint('Settings: $error');
      if (_isPending(key)) _pending = {..._pending, key: value};
    }
  }

  /// שומר את כל [values], או אף אחד מהם; `null` מוחק. מסתיים כשהשינוי בדיסק,
  /// ושגיאה פירושה שלא השתנה דבר. [onCommitted] נקרא ברגע שהקריאה רואה אותו.
  static Future<void> setAll(
    Map<String, Object?> values, {
    void Function()? onCommitted,
  }) {
    _assertInitialized();
    final provider = _cacheProvider;
    if (provider == null) return Future.value();
    final batch = Map.of(values);
    _batches.add(batch);
    return _enqueue(() async {
      try {
        // רישום קודם שעוד לא הושלם היה נדרס ואובד.
        await _applyPending();
        await _record(provider, batch);
        _pending = batch;
      } finally {
        _batches.removeWhere((other) => identical(other, batch));
      }
      onCommitted?.call();
      await _tryApplyPending();
    });
  }

  static Future<void> _record(
    CacheProvider provider,
    Map<String, Object?> values,
  ) async {
    try {
      await provider.setObject<Map<String, Object?>>(pendingWriteKey, values);
      await provider.flush();
    } catch (_) {
      try {
        await provider.remove(pendingWriteKey);
      } catch (_) {}
      // ספק יכול לזרוק גם אחרי שכתב או מחק, ולכן קובע מה שנמצא שם בפועל:
      // רישום שנשאר יושלם בהפעלה הבאה, והשינוי נשמר.
      if (!provider.containsKey(pendingWriteKey)) rethrow;
    }
  }

  static Future<void> _applyPending() async {
    final provider = _cacheProvider;
    if (_pending.isEmpty || provider == null || provider.isReadOnly) return;
    if (!provider.containsKey(pendingWriteKey)) {
      _pending = const {};
      return;
    }
    for (final MapEntry(:key, :value) in _pending.entries) {
      value == null
          ? await provider.remove(key)
          : await provider.setObject<Object>(key, value);
    }
    await provider.remove(pendingWriteKey);
    _pending = const {};
  }

  /// כישלון כאן אינו מאבד דבר: השינוי רשום, והקריאה רואה אותו.
  static Future<void> _tryApplyPending() async {
    try {
      await _applyPending();
    } catch (error) {
      debugPrint('Settings: completing a recorded write failed: $error');
    }
  }

  static Future<void> _enqueue(Future<void> Function() task) async {
    final previous = _lastTask;
    final done = Completer<void>();
    _lastTask = done.future;
    try {
      if (previous != null) await previous;
      await task();
    } finally {
      if (identical(_lastTask, done.future)) _lastTask = null;
      done.complete();
    }
  }

  /// ממתין לסוף השמירות שבדרך, למי שקורא את האחסון עצמו ולא דרך [getValue].
  static Future<void> settled() => _enqueue(_tryApplyPending);

  /// ממתין לסנכרון המאגר בנקודת מעבר המחייבת שמירת סדר כתיבה בדיסק.
  static Future<void> flush() async {
    _assertInitialized();
    await _cacheProvider?.flush();
  }

  static Future<void> clearCache() {
    _assertInitialized();
    return _enqueue(() async {
      await _cacheProvider?.removeAll();
      _pending = const {};
    });
  }
}
