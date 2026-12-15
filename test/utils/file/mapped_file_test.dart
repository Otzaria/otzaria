import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/file/mapped_file.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

/// האם [path] ממופה כרגע בתהליך. נקרא מ-/proc/self/maps ולכן קיים רק ב-Linux;
/// במערכות אחרות מוחזר null וההטענה על שחרור המיפוי מדולגת.
bool? _isMappedInProcess(String path) {
  final maps = File('/proc/self/maps');
  if (!maps.existsSync()) return null;
  final real = File(path).resolveSymbolicLinksSync();
  return maps.readAsLinesSync().any((line) => line.endsWith(real));
}

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('mapped_file_test'));
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('maps a file and reads back the exact bytes', () {
    final random = Random(7);
    final bytes = Uint8List.fromList(
      List.generate(300 * 1024, (_) => random.nextInt(256)),
    );
    final path = p.join(dir.path, 'data.bin');
    File(path).writeAsBytesSync(bytes);

    final copy = MappedFile.use(path, (file) {
      expect(file.length, bytes.length);
      return Uint8List.fromList(file.data.asTypedList(file.length));
    });
    expect(copy, bytes);
  });

  test('the file can be replaced after unmapping (no leaked handle)', () {
    final path = p.join(dir.path, 'swap.bin');
    File(path).writeAsBytesSync([1, 2, 3, 4]);
    MappedFile.use(path, (file) => file.data.asTypedList(file.length).first);
    expect(_isMappedInProcess(path) ?? false, isFalse);
    File(p.join(dir.path, 'new.bin'))
      ..writeAsBytesSync([9])
      ..renameSync(path);
    expect(File(path).readAsBytesSync(), [9]);
  });

  test('unmap is idempotent', () {
    final path = p.join(dir.path, 'once.bin');
    File(path).writeAsBytesSync([1, 2, 3]);
    final mapped = MappedFile.open(path);
    expect(_isMappedInProcess(path) ?? true, isTrue);
    mapped.unmap();
    mapped.unmap();
    expect(_isMappedInProcess(path) ?? false, isFalse);
  });

  test('rejects a missing or empty file', () {
    expect(
      () => MappedFile.open(p.join(dir.path, 'nope.bin')),
      throwsA(isA<MappedFileException>()),
    );
    final empty = p.join(dir.path, 'empty.bin');
    File(empty).writeAsBytesSync(const []);
    expect(
      () => MappedFile.open(empty),
      throwsA(isA<MappedFileException>()),
    );
  });

  test('unmaps even when the body throws', () {
    final path = p.join(dir.path, 'throw.bin');
    File(path).writeAsBytesSync([1, 2, 3]);
    var mappedInBody = false;
    expect(
      () => MappedFile.use<void>(path, (_) {
        mappedInBody = _isMappedInProcess(path) ?? true;
        throw StateError('boom');
      }),
      throwsStateError,
    );
    expect(mappedInBody, isTrue);
    // על POSIX מחיקה מצליחה גם כשהמיפוי חי, ולכן נבדק המיפוי עצמו.
    expect(_isMappedInProcess(path) ?? false, isFalse);
    File(path).deleteSync();
  });

  test('maps a database that is already open read-only', () {
    final path = p.join(dir.path, 'library.db');
    sqlite3.open(path)
      ..execute('CREATE TABLE t(a TEXT)')
      ..execute("INSERT INTO t VALUES ('x')")
      ..close();
    // The same mode the registry uses for an attached database.
    final reader = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      final header = MappedFile.use(
        path,
        (file) => file.data.asTypedList(15).toList(),
      );
      expect(utf8.decode(header), 'SQLite format 3');
    } finally {
      reader.close();
    }
  });

  test('refuses to map a file another handle may write', () {
    if (!Platform.isWindows) return markTestSkipped('Windows share modes only');
    final path = p.join(dir.path, 'writable.bin');
    File(path).writeAsBytesSync([1, 2, 3]);
    final writer = File(path).openSync(mode: FileMode.append);
    try {
      // A writer could truncate the file under the mapping, which on Windows
      // is an uncatchable in-page fault: the delta is skipped instead.
      expect(
        () => MappedFile.open(path),
        throwsA(isA<MappedFileException>()),
      );
    } finally {
      writer.closeSync();
    }
    MappedFile.use(path, (file) => file.length);
  });
}
