// Settings ו-CacheProvider מבוססים על flutter_settings_screens 0.3.4
// (MIT, Copyright (c) 2019 Harshvardhan Joshi).

import 'dart:async';

import 'package:flutter/foundation.dart';

/// ספק האחסון דחה את הכתיבה.
class SettingsWriteException implements Exception {
  const SettingsWriteException(this.key);

  final String key;

  @override
  String toString() => 'SettingsWriteException: $key was not persisted';
}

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

  Future<void> setConfirmedString(String key, String value) =>
      setObject<String>(key, value);

  T? getValue<T>(String key, {T? defaultValue});
}

/// גישה סטטית להגדרות האפליקציה מעל [CacheProvider] שנמסר ל-[init].
class Settings {
  Settings._();

  static CacheProvider? _cacheProvider;

  // Some providers expose new values before they confirm the write.
  static final Map<String, String?> _unconfirmed = {};
  static final _confirmedChanges = StreamController<String>.broadcast();
  static Future<void>? _confirmedWrite;

  static bool get isInitialized => _cacheProvider != null;

  /// התראות מספק האחסון הפעיל, כולל כתיבות שלא עברו דרך SettingsBloc.
  static Stream<String> get changes => Stream.multi((controller) {
    final stored = _cacheProvider?.changes.listen(
      (key) {
        if (!_unconfirmed.containsKey(key)) controller.add(key);
      },
      onError: controller.addError,
    );
    final confirmed = _confirmedChanges.stream.listen(controller.add);
    controller.onCancel = () async {
      await stored?.cancel();
      await confirmed.cancel();
    };
  }, isBroadcast: true);

  static void _assertInitialized() {
    assert(
      isInitialized,
      'Must call Settings.init(cacheProvider) before using settings!',
    );
  }

  static Future<void> init({required CacheProvider cacheProvider}) async {
    _cacheProvider = cacheProvider;
    _unconfirmed.clear();
    _confirmedWrite = null;
    await cacheProvider.init();
  }

  static bool containsKey(String key) {
    _assertInitialized();
    if (_unconfirmed.containsKey(key)) return _unconfirmed[key] != null;
    return _cacheProvider?.containsKey(key) ?? false;
  }

  /// מחזיר את הערך השמור, או [defaultValue] כשאין ערך או שסוגו שונה.
  static T? getValue<T>(String key, {T? defaultValue}) {
    _assertInitialized();
    if (_unconfirmed.containsKey(key)) {
      final value = _unconfirmed[key];
      return value != null && value is T ? value as T : defaultValue;
    }
    final provider = _cacheProvider;
    if (provider == null || !provider.containsKey(key)) return defaultValue;
    return provider.getValue<T>(key, defaultValue: defaultValue) ??
        defaultValue;
  }

  /// שומר את [value]; `null` מוחק את המפתח.
  static Future<void> setValue<T>(String key, T value) async {
    _assertInitialized();
    try {
      if (value == null) {
        await _cacheProvider?.remove(key);
      } else {
        await _cacheProvider?.setObject<T>(key, value);
      }
    } on SettingsWriteException catch (error) {
      debugPrint('Settings: $error');
    }
  }

  static Iterable<String> get keys =>
      (_cacheProvider?.getKeys() ?? {}).whereType<String>();

  /// Serializes a read-modify-write operation (or a reset) against other
  /// confirmed operations for the current settings store.
  static Future<void> runConfirmedWrite(
    Future<void> Function() operation,
  ) async {
    final previous = _confirmedWrite;
    final done = Completer<void>();
    _confirmedWrite = done.future;
    try {
      if (previous != null) await previous;
      await operation();
    } finally {
      if (identical(_confirmedWrite, done.future)) _confirmedWrite = null;
      done.complete();
    }
  }

  /// Straight-through write of a single value, with errors reported to callers.
  /// Readers keep seeing the previous value while an optimistic provider
  /// writes it. Callers serialize edits to this key.
  static Future<void> writeConfirmedString(String key, String value) async {
    _assertInitialized();
    _unconfirmed[key] = getValue<String>(key);
    try {
      await _cacheProvider?.setConfirmedString(key, value);
    } finally {
      _unconfirmed.remove(key);
    }
    _confirmedChanges.add(key);
  }

  /// ממתין לסנכרון המאגר בנקודת מעבר המחייבת שמירת סדר כתיבה בדיסק.
  static Future<void> flush() async {
    _assertInitialized();
    await _cacheProvider?.flush();
  }

  static Future<void> clearCache() async {
    _assertInitialized();
    await _cacheProvider?.removeAll();
    _unconfirmed.clear();
  }
}
