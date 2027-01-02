import 'dart:convert';

import 'package:otzaria/settings/engine/app_settings_store.dart';

/// Stores all keyboard shortcuts together. The entries inside retain their
/// legacy representation so restoring an old backup and undoing a change
/// preserve direct overrides, aliases and explicit empty values.
class ShortcutPreferences {
  static const storageKey = 'keyboard-shortcut-preferences-v1';
  static const centralKey = 'shortcuts';
  static const dynamicKey = 'key-dynamic-shortcuts';

  static String? _lastJson;
  static Map<String, Object?>? _lastDecoded;
  static bool _resetting = false;

  static Object? value(String key) {
    final raw = Settings.getValue<String>(storageKey);
    final stored = raw == null ? null : _decode(raw);
    return stored == null ? _readLegacyValue(key) : stored[key];
  }

  static Map<String, Object?>? _decode(String raw) {
    if (identical(raw, _lastJson)) return _lastDecoded;
    _lastJson = raw;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return _lastDecoded = null;
      return _lastDecoded = {
        for (final entry in decoded.entries)
          if (_validEntry(entry.key, entry.value)) entry.key: entry.value,
      };
    } on FormatException {
      return _lastDecoded = null;
    }
  }

  static bool isLegacyKey(String key) =>
      key == centralKey || key == dynamicKey || key.startsWith('key-shortcut-');

  static bool _validEntry(String key, Object? value) =>
      key == centralKey ? value is Map : isLegacyKey(key) && value is String;

  static Object? _readLegacyValue(String key) => key == centralKey
      ? Settings.getValue<Map>(key)
      : Settings.getValue<String>(key);

  static Map<String, Object?> read() =>
      Settings.isInitialized ? readFrom(_readLegacyValue, Settings.keys) : {};

  static Map<String, Object?> readFrom(
    Object? Function(String) readValue,
    Iterable<String> keys,
  ) {
    if (readValue(storageKey) case final String json) {
      if (_decode(json) case final stored?) return Map.of(stored);
    }
    return {
      for (final key in {centralKey, dynamicKey, ...keys.where(isLegacyKey)})
        if (readValue(key) case final Object value when _validEntry(key, value))
          key: value,
    };
  }

  static Future<void> update(
    void Function(Map<String, Object?>) edit, {
    void Function()? onSaved,
  }) => updateIf((preferences) {
    edit(preferences);
    return true;
  }, onSaved: onSaved);

  /// Runs [edit] and [onSaved] inside the write queue, so both see what earlier
  /// writes (such as a backup restore) stored. [edit] returning false = no write.
  static Future<void> updateIf(
    bool Function(Map<String, Object?>) edit, {
    void Function()? onSaved,
  }) {
    if (_resetting) {
      return Future.error(StateError('Shortcut settings are being reset'));
    }
    return Settings.runConfirmedWrite(() async {
      final preferences = read();
      if (!edit(preferences)) return;
      preferences.removeWhere((key, value) => !_validEntry(key, value));
      if (preferences[centralKey] case final Map central) {
        preferences[centralKey] = {
          for (final entry in central.entries)
            if (entry case MapEntry(:final String key, :final String value))
              key: value,
        };
      }
      await Settings.writeConfirmedString(storageKey, jsonEncode(preferences));
      onSaved?.call();
    });
  }

  /// Wait for in-flight edits and keep other windows from saving during reset.
  static Future<void> reset(Future<void> Function() clear) async {
    if (_resetting) throw StateError('Shortcut settings are being reset');
    _resetting = true;
    try {
      await Settings.runConfirmedWrite(clear);
    } finally {
      _resetting = false;
    }
  }
}
