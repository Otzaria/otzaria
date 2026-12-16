import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// פעולת רקע שמסומנת בביטים 29–31 של מילת ההקשר.
enum IncidentActivity { libraryUpdate, indexing, pluginInstall }

/// תמונת מצב קצרה לרשומת הקריסה או התקיעה של Windows.
abstract final class NativeIncidentContext {
  static bool _enabled = false;
  static int _base = 0;
  static int? _last;
  static final _active = List<int>.filled(IncidentActivity.values.length, 0);
  static final _publish = _lookup();

  /// נקרא אחרי חשיפת החלון. חיפוש סמל ה-FFI נדחה עד הפרסום הראשון.
  static void enable() {
    _enabled = !kIsWeb && Platform.isWindows;
    // פעולה שהתחילה לפני החשיפה.
    if (_enabled && word != 0) _publishWord();
  }

  static void update(Map<String, Object?> context, bool semanticsEnabled) {
    if (!_enabled) return;
    _base = encode(context, semanticsEnabled);
    _publishWord();
  }

  /// מסמן את [activity] כפעילה עד ש-[action] מסתיימת. מונה לכל סוג, לחפיפות.
  static Future<T> track<T>(
    IncidentActivity activity,
    Future<T> Function() action,
  ) async {
    _active[activity.index]++;
    _publishWord();
    try {
      return await action();
    } finally {
      _active[activity.index]--;
      _publishWord();
    }
  }

  /// המילה שתפורסם: ההקשר האחרון ודגלי הפעולות הפעילות.
  @visibleForTesting
  static int get word {
    var word = _base;
    for (final activity in IncidentActivity.values) {
      if (_active[activity.index] > 0) word |= 1 << (29 + activity.index);
    }
    return word;
  }

  static void _publishWord() {
    if (!_enabled) return;
    final current = word;
    if (current == _last) return;
    _publish?.call(current);
    _last = current;
  }

  static void Function(int)? _lookup() {
    final executable = DynamicLibrary.executable();
    const name = 'OtzariaSetIncidentContext';
    if (!executable.providesSymbol(name)) return null;
    return executable.lookupFunction<Void Function(Uint32), void Function(int)>(
      name,
      isLeaf: true,
    );
  }

  /// ארבעה שדות מתחום ערכים קבוע, ודגל נגישות. אין כאן מחרוזות משתמש.
  @visibleForTesting
  static int encode(Map<String, Object?> context, bool semanticsEnabled) {
    final screen = switch (context['screen']) {
      'library' => 1,
      'find' => 2,
      'reading' => 3,
      'search' => 4,
      'settings' => 5,
      _ => 0,
    };
    if (screen == 0) return 0;
    final tab = switch (context['currentTab']) {
      null => 0,
      'TextBookTab' => 1,
      'PdfBookTab' => 2,
      'CommentatorsTab' => 3,
      'PdfCommentatorsTab' => 4,
      'SearchingTab' => 5,
      'ToolTab' => 6,
      'CombinedTab' => 7,
      _ => 8,
    };
    final tool = switch (context['currentTool']) {
      null => 0,
      'builtin.calendar' => 1,
      'builtin.shamor_zachor' => 2,
      'builtin.measurements' => 3,
      'builtin.notes' => 4,
      'builtin.tikkun_korim' => 5,
      'builtin.gematria' => 6,
      'builtin.aramaic_dictionary' => 7,
      'builtin.acronyms_dictionary' => 8,
      'builtin.biographies' => 9,
      'plugin' => 15,
      _ => 14,
    };
    final tabs = context['tabs'];
    final count = tabs is int ? tabs.clamp(0, 0xffff) : 0;
    return screen |
        (tab << 4) |
        (semanticsEnabled ? 1 << 8 : 0) |
        (count << 9) |
        (tool << 25);
  }
}
