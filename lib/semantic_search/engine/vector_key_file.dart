import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// קובץ המפתחות של סט וקטורים (`keys/v<גרסת ספרייה>.olk`): לכל שורה בגרסה
/// הזאת, מפתחות הטקסט של חלונותיה. המבנה מתועד ב-`line-keys/src/file.rs`.
///
/// הקריאות סינכרוניות: משתמשים בו רק מחוץ ל-isolate הראשי.
class VectorKeyFile {
  VectorKeyFile._(this._file, this.libraryVersion, this._table, this._books);

  static String pathIn(String vectorsDir, int libraryVersion) =>
      p.join(vectorsDir, 'keys', 'v$libraryVersion.olk');

  /// זורק [FileSystemException] או [FormatException].
  factory VectorKeyFile.open(String path) {
    final file = File(path).openSync();
    try {
      final length = file.lengthSync();
      if (length < _header + _footer + _trailer) {
        throw const FormatException('not a key file');
      }
      final header = _read(file, 0, _header);
      if (String.fromCharCodes(header.buffer.asUint8List(0, 8)) !=
              'OTZKEYS\u0000' ||
          header.getUint32(8, Endian.little) != 1) {
        throw const FormatException('not a key file of version 1');
      }
      final footerAt = length - _trailer - _footer;
      final footer = _read(file, footerAt, _footer);
      final tableAt = footer.getUint64(0, Endian.little);
      final books = footer.getUint32(24, Endian.little);
      final version = footer.getUint32(28, Endian.little);
      if (version != header.getUint32(12, Endian.little) ||
          tableAt + books * _entry != footerAt) {
        throw const FormatException('a key file with a misplaced table');
      }
      return VectorKeyFile._(
        file,
        version,
        _read(file, tableAt, books * _entry),
        books,
      );
    } catch (_) {
      file.closeSync();
      rethrow;
    }
  }

  static const _header = 16, _entry = 32, _footer = 32, _trailer = 32;
  static const _linesPerMark = 64;

  final RandomAccessFile _file;
  final int libraryVersion;
  final ByteData _table;
  final int _books;

  static ByteData _read(RandomAccessFile file, int at, int length) {
    file.setPositionSync(at);
    final bytes = Uint8List(length);
    if (file.readIntoSync(bytes) != length) {
      throw const FormatException('a truncated key file');
    }
    return ByteData.sublistView(bytes);
  }

  /// מיקום הרשומה של [book] בטבלה, או `-1`.
  int _find(int book) {
    var low = 0, high = _books - 1;
    while (low <= high) {
      final middle = (low + high) >> 1;
      final id = _table.getInt64(middle * _entry, Endian.little);
      if (id == book) return middle * _entry;
      if (id < book) {
        low = middle + 1;
      } else {
        high = middle - 1;
      }
    }
    return -1;
  }

  /// מזהי הספרים שבקובץ.
  Iterable<int> get books => Iterable.generate(
    _books,
    (i) => _table.getInt64(i * _entry, Endian.little),
  );

  /// כמה שורות היו ל-[book] בגרסה הזאת; 0 כשאינו בקובץ.
  int linesOf(int book) {
    final entry = _find(book);
    return entry < 0 ? 0 : _table.getUint32(entry + 16, Endian.little);
  }

  /// המפתחות של שורות [from] עד [to] (לא כולל): לכל שורה, מספר חלון ומפתח.
  List<List<(int, int)>> keysOf(int book, int from, int to) {
    final entry = _find(book);
    final lines = entry < 0 ? 0 : _table.getUint32(entry + 16, Endian.little);
    if (from < 0 || to > lines || from >= to) return const [];
    final windows = _table.getUint32(entry + 20, Endian.little);
    final marksAt = _table.getUint64(entry + 8, Endian.little) + 8 * windows;
    final countsAt =
        marksAt + 4 * ((lines + _linesPerMark - 1) ~/ _linesPerMark);
    final marked = from ~/ _linesPerMark * _linesPerMark;
    var first = _read(
      _file,
      marksAt + 4 * (from ~/ _linesPerMark),
      4,
    ).getUint32(0, Endian.little);
    final counts = _read(_file, countsAt + marked, to - marked);
    for (var i = 0; i < from - marked; i++) {
      first += counts.getUint8(i);
    }
    var total = 0;
    for (var i = from - marked; i < to - marked; i++) {
      total += counts.getUint8(i);
    }
    if (first + total > windows) {
      throw const FormatException('a key file whose counts disagree');
    }
    final keys = _read(_file, marksAt - 8 * (windows - first), 8 * total);
    final ordinals = _read(_file, countsAt + lines + first, total);
    var at = 0;
    return [
      for (var i = from - marked; i < to - marked; i++)
        [
          for (var n = counts.getUint8(i); n > 0; n--, at++)
            (ordinals.getUint8(at), keys.getInt64(8 * at, Endian.little)),
        ],
    ];
  }

  void close() => _file.closeSync();
}
