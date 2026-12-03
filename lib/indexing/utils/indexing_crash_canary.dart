import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/error_log_file.dart';

/// ספר שנשאר באמצע אינדוקס כשהתהליך מת, פעמיים ברצף.
class IndexingCrashedBefore implements Exception {
  const IndexingCrashedBefore();

  @override
  String toString() => 'אינדוקס הספר הפיל את התוכנה פעמיים ברצף; הספר דולג';
}

/// מוני קריסות של ספרים שבאינדוקס וחסימות שטרם נחתמו באינדקס.
class IndexingCrashCanary {
  IndexingCrashCanary._(this._file) : _attempts = _read(_file) {
    _recoveryKeys.addAll(_attempts.keys);
  }

  /// הריצה הפעילה; סגירה מסודרת של התוכנה מסיימת אותה ([finish]).
  static IndexingCrashCanary? current;

  static void start(
    String? indexPath, {
    Iterable<String> Function()? pendingKeys,
  }) {
    current = indexPath == null
        ? null
        : IndexingCrashCanary._(File('$indexPath.in_flight.json'));
    final canary = current;
    if (canary != null && canary.recovering && pendingKeys != null) {
      final keys = pendingKeys().toSet();
      final previousCount = canary._attempts.length;
      canary._attempts.removeWhere((key, _) => !keys.contains(key));
      canary._recoveryKeys.retainAll(keys);
      if (canary._attempts.length != previousCount) canary._write();
    }
    if (canary != null && canary.recovering) canary._logCrash();
  }

  @visibleForTesting
  static void Function(String entry) writeLog = ErrorLogFile.appendText;

  static const maxAttempts = 2;

  final File _file;
  final Map<String, int> _attempts;
  final Set<String> _recoveryKeys = {};
  final Set<String> _inFlight = {};
  final Set<String> _skipped = {};
  RandomAccessFile? _raf;
  Future<void> _writing = Future.value();
  bool _dirty = false;

  /// ריצה קודמת מתה באמצע: מאנדקסים ספר-ספר, כדי שרק האשם ייספר.
  bool get recovering => _recoveryKeys.isNotEmpty;

  static Map<String, int> _read(File file) {
    try {
      return Map<String, int>.from(jsonDecode(file.readAsStringSync()) as Map);
    } catch (_) {
      return {};
    }
  }

  /// false לספר שכבר הפיל [maxAttempts] ריצות; החסימה נשמרת עד commit.
  /// חובה להמתין ל-[flush] לפני שהספר נכנס לעבודה native.
  bool begin(String key) {
    // אצווה שנכשלה פותחת את הספר שוב ספר-ספר; ניסיון אחד אינו נספר פעמיים.
    if (_inFlight.contains(key)) return true;
    final attempts = _attempts[key] ?? 0;
    if (attempts >= maxAttempts) {
      _skipped.add(key);
      return false;
    }
    if (_inFlight.add(key)) {
      _attempts[key] = attempts + 1;
      _write();
    }
    return true;
  }

  void end(String key) {
    if (_skipped.contains(key)) return;
    if (!_inFlight.remove(key)) return;
    if (_removeAttempt(key)) _write();
  }

  /// מסתיים כשכל השינויים עד עכשיו בדיסק.
  Future<void> flush() => _writing;

  /// רק דילוגים שנחתמו באינדקס יכולים לאבד את חסימת הקריסה.
  void committed(Set<String> indexedKeys) {
    if (_skipped.isEmpty) return;
    final saved = _skipped.where(indexedKeys.contains).toList();
    if (saved.isEmpty) return;
    saved.forEach(_removeAttempt);
    _skipped.removeAll(saved);
    _write();
  }

  /// מנקה רק ספרים שה-reader קרא מהאינדקס החתום בדיסק.
  void forgetIndexed(Iterable<String> committedKeys) {
    final previousCount = _attempts.length;
    committedKeys.forEach(_removeAttempt);
    if (_attempts.length != previousCount) _write();
  }

  bool _removeAttempt(String key) {
    if (_attempts.remove(key) == null) return false;
    _recoveryKeys.remove(key);
    return true;
  }

  /// הריצה הסתיימה (או התוכנה נסגרה) בלי שהתהליך מת — מה שבטיסה לא הפיל אותו.
  Future<void> finish() {
    if (identical(current, this)) current = null;
    _inFlight.toList().forEach(end);
    return _writing = _writing.then((_) async {
      try {
        await _raf?.close();
      } catch (_) {}
      _raf = null;
    });
  }

  // קריסה native אינה משאירה רשומה; בלי זה דיווח שנשלח מיד אחריה אינו מזהה את הספר.
  void _logCrash() {
    try {
      final books = _attempts.entries.toList();
      writeLog(
        ErrorLogFile.formatEntry(
          title: 'Indexing crash detected',
          error: 'The previous indexing run died while these books were open',
          details: {
            for (var i = 0; i < books.length; i++)
              'Book ${i + 1}': '${books[i].key} (attempts: ${books[i].value})',
          },
        ),
      );
    } catch (_) {}
  }

  // כתיבה סינכרונית עוצרת את ה-GC של כל ה-isolates עד סופה (#3332). שינויים
  // רצופים, כמו ספרי אצווה, מתאחדים לכתיבה אחת של המצב האחרון.
  void _write() {
    if (_dirty) return;
    _dirty = true;
    _writing = _writing.then((_) => _writeNow());
  }

  // קובץ פתוח לאורך הריצה: פתיחה לכל כתיבה עלתה פי 10 (נמדד ב-Windows).
  Future<void> _writeNow() async {
    _dirty = false;
    try {
      final bytes = utf8.encode(jsonEncode(_attempts));
      final raf = _raf ??= await _file.open(mode: FileMode.write);
      await raf.setPosition(0);
      await raf.writeFrom(bytes);
      await raf.truncate(bytes.length);
    } catch (_) {}
  }
}
