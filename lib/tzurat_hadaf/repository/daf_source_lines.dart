import 'package:flutter/foundation.dart';

import 'daf_source_coverage.dart';

/// טוען שורה [line] של מקור מכוסה מהספרייה, אחרי אימות המקור; null כשאינה שם.
typedef DafSourceLineLoader = Future<String?> Function(
  DafCoveredSource source,
  int line,
);

/// שורות שמורות של ספרים אחרים שבעמוד (מפרשים), לסימוני המרקר שעליהם.
/// נטענות רק לפי בקשה ומודיעות כשהגיעו; שורה שנכשלה אינה נטענת שוב עד [retry].
class DafSourceLines extends ChangeNotifier {
  DafSourceLines(this._load);

  final DafSourceLineLoader _load;
  final _lines = <(int, int), String>{};
  final _pending = <(int, int), Future<String?>>{};
  final _failed = <(int, int)>{};
  static const _maxLines = 512;
  bool _disposed = false;

  /// השורה כשכבר נטענה.
  String? lineOf(int bookId, int line) => _lines[(bookId, line)];

  /// השורה [line] של [source]: מהזיכרון, או בטעינה אחת לכל שורה.
  Future<String?> load(DafCoveredSource source, int line) {
    final key = (source.bookId, line);
    final known = _lines[key];
    if (known != null) return SynchronousFuture(known);
    if (_failed.contains(key) ||
        line < source.firstLine ||
        line > source.lastLine) {
      return SynchronousFuture(null);
    }
    return _pending[key] ??= _fetch(source, line, key);
  }

  Future<String?> _fetch(
    DafCoveredSource source,
    int line,
    (int, int) key,
  ) async {
    String? text;
    try {
      text = await _load(source, line);
    } catch (_) {
      text = null;
    } finally {
      _pending.remove(key);
    }
    if (_disposed) return text;
    if (text == null) {
      _failed.add(key);
      return null;
    }
    if (_lines.length >= _maxLines) _lines.remove(_lines.keys.first);
    _lines[key] = text;
    notifyListeners();
    return text;
  }

  /// שורות שנכשלו ייטענו שוב בבקשה הבאה (מעבר עמוד).
  void retry() => _failed.clear();

  @override
  void dispose() {
    _disposed = true;
    _lines.clear();
    _pending.clear();
    super.dispose();
  }
}
