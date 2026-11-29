import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

/// שמירה וטעינה של ההסתרות ב-`app_preferences`, הנכלל בגיבוי ההגדרות.
class HiddenLibraryStore {
  static final StreamController<HiddenLibrarySelection> _changes =
      StreamController<HiddenLibrarySelection>.broadcast(sync: true);
  static final StreamController<HiddenLibrarySelection> _searchChanges =
      StreamController<HiddenLibrarySelection>.broadcast(sync: true);
  static final StreamController<void> _indexChanges =
      StreamController<void>.broadcast(sync: true);

  /// בחירה שנשמרה (בכל חלון), אחרי ששני המפתחות נכתבו.
  Stream<HiddenLibrarySelection> get changes =>
      isSearchOnly ? _searchChanges.stream : _changes.stream;

  static final Stream<void> _visibilityChanges = _changes.stream.map((_) {});
  static final Stream<void> _searchVisibilityChanges = _searchChanges.stream
      .map((_) {});

  /// כמו [changes], בלי הבחירה עצמה.
  Stream<void> get visibilityChanges =>
      isSearchOnly ? _searchVisibilityChanges : _visibilityChanges;

  /// מצב עבודת האינדקס משותף לשני סוגי הבחירה ולכל החלונות.
  Stream<void> get indexChanges => _indexChanges.stream;
  bool get isIndexUpdateRunning => _visibilityWorkInFlight.isNotEmpty;

  /// המפתחות מוצהרים ב-[SettingsRepository] ונמצאים ב-`allKeys`, כדי
  /// שהגיבוי יתפוס אותם גם במסלול הנסיגה שבו Hive אינו פתוח ונאספת רשימת
  /// המפתחות המוצהרת בלבד.
  static const String bookKeysSetting = SettingsRepository.keyHiddenBookKeys;
  static const String categoryPathsSetting =
      SettingsRepository.keyHiddenCategoryPaths;
  static const String searchBookKeysSetting =
      SettingsRepository.keySearchExcludedBookKeys;
  static const String searchCategoryPathsSetting =
      SettingsRepository.keySearchExcludedCategoryPaths;
  static const String pendingIndexReconciliationSetting =
      'pending-hidden-index-reconciliation';
  static const String pendingVisibilityIndexSetting =
      'pending-visibility-index-reconciliation';
  static int _visibilityRevision = 0;
  static bool _visibilityWorkFailed = false;
  static final Set<int> _visibilityWorkInFlight = {};
  // תור נפרד: פעולה ב-[HiddenLibraryUpdateQueue.instance] ממתינה לכתיבות האלה.
  static final _markerWrites = HiddenLibraryUpdateQueue();

  final bool isSearchOnly;

  const HiddenLibraryStore() : isSearchOnly = false;

  /// רשימה נפרדת: אינה משנה את הספרייה, האיתור או נראות המפרשים.
  const HiddenLibraryStore.searchOnly() : isSearchOnly = true;

  String get _bookKeysSetting =>
      isSearchOnly ? searchBookKeysSetting : bookKeysSetting;
  String get _categoryPathsSetting =>
      isSearchOnly ? searchCategoryPathsSetting : categoryPathsSetting;

  bool get hasPendingIndexReconciliation {
    try {
      return Settings.getValue<bool>(pendingIndexReconciliationSetting) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> markIndexReconciliationPending() async {
    await Settings.setValue<bool>(pendingIndexReconciliationSetting, true);
    _indexChanges.add(null);
  }

  Future<void> clearPendingIndexReconciliation() async {
    await Settings.setValue<bool>(pendingIndexReconciliationSetting, false);
    _indexChanges.add(null);
  }

  bool get hasPendingVisibilityIndex {
    try {
      return Settings.getValue<bool>(pendingVisibilityIndexSetting) ?? false;
    } catch (_) {
      return false;
    }
  }

  int get visibilityRevision => _visibilityRevision;

  Future<int> beginVisibilityIndexUpdate() => _markerWrites.run(() async {
    final revision = ++_visibilityRevision;
    await Settings.setValue<bool>(pendingVisibilityIndexSetting, true);
    _visibilityWorkInFlight.add(revision);
    _indexChanges.add(null);
    return revision;
  });

  Future<void> completeVisibilityIndexUpdate(int revision, bool success) =>
      _markerWrites.run(() async {
        if (!_visibilityWorkInFlight.remove(revision)) return;
        if (!success) _visibilityWorkFailed = true;
        try {
          if (success &&
              !_visibilityWorkFailed &&
              _visibilityWorkInFlight.isEmpty &&
              revision == _visibilityRevision) {
            await Settings.setValue<bool>(pendingVisibilityIndexSetting, false);
          }
        } finally {
          // כשל בניקוי הסמן משאיר חוב התאוששות, אך העבודה כבר אינה רצה.
          _indexChanges.add(null);
        }
      });

  Future<void> resetRuntimeStateForAppRestart() => _markerWrites.run(() async {
    ++_visibilityRevision;
    _visibilityWorkInFlight.clear();
    _visibilityWorkFailed = false;
    _indexChanges.add(null);
  });

  Future<void> clearPendingVisibilityIndex(int revision) =>
      _markerWrites.run(() async {
        if (revision != _visibilityRevision ||
            _visibilityWorkInFlight.isNotEmpty) {
          return;
        }
        await Settings.setValue<bool>(pendingVisibilityIndexSetting, false);
        _visibilityWorkFailed = false;
        _indexChanges.add(null);
      });

  HiddenLibrarySelection load() => HiddenLibrarySelection(
    bookKeys: _readSet(_bookKeysSetting),
    categoryPaths: _readSet(_categoryPathsSetting),
  );

  /// רק האינדקס משתמש באיחוד. קוראי הנראות ממשיכים להשתמש ב-[load].
  HiddenLibrarySelection loadForIndex() {
    final selection = load();
    final other = isSearchOnly
        ? const HiddenLibraryStore().load()
        : const HiddenLibraryStore.searchOnly().load();
    return HiddenLibrarySelection(
      bookKeys: {...selection.bookKeys, ...other.bookKeys},
      categoryPaths: {...selection.categoryPaths, ...other.categoryPaths},
    );
  }

  Future<void> save(HiddenLibrarySelection selection) async {
    final before = load();
    try {
      await Settings.setValue<String>(
        _bookKeysSetting,
        jsonEncode(selection.bookKeys.toList()..sort()),
      );
      await Settings.setValue<String>(
        _categoryPathsSetting,
        jsonEncode(selection.categoryPaths.toList()..sort()),
      );
    } finally {
      final actual = load();
      if (actual != before) {
        (isSearchOnly ? _searchChanges : _changes).add(actual);
      }
    }
  }

  /// מחזיר את המצב שנשמר בפועל גם כשכתיבת המפתח השני נכשלת.
  Future<({HiddenLibrarySelection actual, Object? error})> saveAndRead(
    HiddenLibrarySelection selection,
  ) async {
    Object? error;
    try {
      await save(selection);
    } catch (caught) {
      error = caught;
    }
    return (actual: load(), error: error);
  }

  /// ערך פגום או הגדרות שטרם אותחלו אינם מפילים את מסך הספרייה — במקרה כזה
  /// אין הסתרות, וזו ברירת המחדל הבטוחה: ספר מוצג ולא נעלם בשקט.
  Set<String> _readSet(String key) {
    final String? raw;
    try {
      raw = Settings.getValue<String>(key);
    } catch (error) {
      debugPrint('[HiddenLibrary] settings unavailable for $key: $error');
      return const {};
    }
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const {};
      return decoded
          .whereType<String>()
          .where((value) => value.isNotEmpty)
          .toSet();
    } catch (error) {
      debugPrint('[HiddenLibrary] corrupt value for $key: $error');
      return const {};
    }
  }
}
