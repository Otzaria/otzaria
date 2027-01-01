// Adapted from flutter_settings_screens 0.3.4 (lib/src/cache/cache_provider_impl.dart).
//
// MIT License
//
// Copyright (c) 2019 Harshvardhan Joshi
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [CacheProvider] מעל shared_preferences — נסיגה כשפתיחת [HiveCache] נכשלת.
class SharePreferenceCache extends CacheProvider {
  SharedPreferences? _preferences;
  final _changes = StreamController<String>.broadcast();
  Future<void>? _lastWrite;

  Future<void> _serialize(Future<void> Function() action) async {
    final previous = _lastWrite;
    final done = Completer<void>();
    _lastWrite = done.future;
    try {
      if (previous != null) await previous;
      await action();
    } finally {
      if (identical(_lastWrite, done.future)) _lastWrite = null;
      done.complete();
    }
  }

  @override
  Future<void> setConfirmedString(String key, String value) =>
      _serialize(() async {
        final preferences = _preferences!;
        final previous = preferences.getString(key);
        try {
          if (!await preferences.setString(key, value)) {
            throw SettingsWriteException(key);
          }
        } catch (_) {
          // Windows and Linux mutate the cached map before writing the file.
          // Restore the previous value before the next write uses that map.
          if (previous == null) {
            await preferences.remove(key);
          } else {
            await preferences.setString(key, previous);
          }
          rethrow;
        }
        _changes.add(key);
      });

  @override
  Stream<String> get changes => _changes.stream;

  @override
  Future<void> init() async {
    WidgetsFlutterBinding.ensureInitialized();
    _preferences = await SharedPreferences.getInstance();
  }

  @override
  bool? getBool(String key, {bool? defaultValue}) => _preferences?.getBool(key);

  @override
  double? getDouble(String key, {double? defaultValue}) =>
      _preferences?.getDouble(key);

  @override
  int? getInt(String key, {int? defaultValue}) => _preferences?.getInt(key);

  @override
  String? getString(String key, {String? defaultValue}) =>
      _preferences?.getString(key);

  @override
  Future<void> setBool(String key, bool? value) =>
      setObject(key, value ?? false);

  @override
  Future<void> setDouble(String key, double? value) async =>
      setObject(key, value!);

  @override
  Future<void> setInt(String key, int? value) async => setObject(key, value!);

  @override
  Future<void> setString(String key, String? value) async =>
      setObject(key, value!);

  @override
  Future<void> setObject<T>(String key, T? value) => _serialize(() async {
    final preferences = _preferences;
    if (preferences == null) return;
    final bool persisted;
    if (T == int || value is int) {
      persisted = await preferences.setInt(key, value as int);
    } else if (T == double || value is double) {
      persisted = await preferences.setDouble(key, value as double);
    } else if (T == bool || value is bool) {
      persisted = await preferences.setBool(key, value as bool);
    } else if (T == String || value is String) {
      persisted = await preferences.setString(key, value as String);
    } else if (value is Map) {
      persisted = await preferences.setString(key, jsonEncode(value));
    } else {
      throw Exception('SharePreferenceCache cannot store type $T');
    }
    _changes.add(key);
    if (!persisted) throw SettingsWriteException(key);
  });

  @override
  bool containsKey(String key) => _preferences?.containsKey(key) ?? false;

  @override
  Set getKeys() => _preferences?.getKeys() ?? {};

  @override
  Future<void> remove(String key) => _serialize(() async {
    final preferences = _preferences;
    if (preferences == null || !containsKey(key)) return;
    final persisted = await preferences.remove(key);
    _changes.add(key);
    if (!persisted) throw SettingsWriteException(key);
  });

  @override
  Future<void> removeAll() => _serialize(() async {
    final keys = _preferences?.getKeys() ?? <String>{};
    await _preferences?.clear();
    keys.forEach(_changes.add);
  });

  /// כמו `HiveCache.getValue`: הערך השמור אם הוא מסוג [T] (גם `bool?` וכו'),
  /// אחרת [defaultValue].
  @override
  T? getValue<T>(String key, {T? defaultValue}) {
    final value = _preferences?.get(key);
    if (value == null) return defaultValue;
    if (value is T) return value as T;
    // מפה נשמרת כ-JSON, כי shared_preferences אינו מכיר מפות.
    if (value is String && const <String, dynamic>{} is T) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is T) return decoded;
      } on FormatException {
        return defaultValue;
      }
    }
    return defaultValue;
  }
}
