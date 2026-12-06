import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// יומן JSON Lines בשורש הנתונים, שהמעדכן הלא-מקוון קורא כדי לדעת מה עלה
/// בגורל בקשה שמסר לאוצריא. הכתיבות עוברות בתור, והקובץ נחתך לסופו כשהוא גדל.
class JsonlResultsLog {
  JsonlResultsLog({required this.fileName, required this.resolveDataRoot});

  static const int _maxLines = 500;
  static const int _keptLines = 200;

  final String fileName;
  final Future<String> Function() resolveDataRoot;
  Future<void> _pending = Future.value();

  /// מסתיים כשכל הכתיבות שכבר בתור נכתבו (או נכשלו).
  Future<void> get idle => _pending;

  Future<void> append(Map<String, Object?> entry) {
    final line = jsonEncode(entry);
    final write = _pending.then((_) => _write(line));
    // כשל של כתיבה אחת מגיע לקורא שלה ואינו חוסם את הבאות בתור.
    _pending = write.catchError((Object _) {});
    return write;
  }

  Future<void> _write(String line) async {
    final file = File(p.join(await resolveDataRoot(), fileName));
    await file.parent.create(recursive: true);
    await file.writeAsString('$line\n', mode: FileMode.append, flush: true);

    final lines = (await file.readAsLines())
        .where((l) => l.trim().isNotEmpty)
        .toList();
    if (lines.length <= _maxLines) return;
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      '${lines.sublist(lines.length - _keptLines).join('\n')}\n',
      flush: true,
    );
    await tmp.rename(file.path);
  }
}
