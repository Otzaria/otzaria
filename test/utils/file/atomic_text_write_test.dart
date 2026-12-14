import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/file/atomic_text_write.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('atomic_text_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('כותב קובץ חדש ומחליף קיים, בלי קובץ זמני שנשאר', () async {
    final target = File(p.join(dir.path, 'marker.version'));

    await writeTextAtomically(target, 'v1');
    await writeTextAtomically(target, 'v2');

    expect(target.readAsStringSync(), 'v2');
    expect(dir.listSync().map((e) => p.basename(e.path)), ['marker.version']);
  });

  test('כתיבה מקבילה לאותו יעד אינה מתנגשת בקובץ זמני', () async {
    final target = File(p.join(dir.path, 'a.md'));

    await Future.wait([
      for (var i = 0; i < 20; i++) writeTextAtomically(target, 'v$i'),
    ]);

    expect(target.readAsStringSync(), matches(RegExp(r'^v\d+$')));
    expect(dir.listSync(), hasLength(1));
  });

  test('כשל בהחלפה משאיר את היעד כמות שהוא ומנקה את הזמני', () async {
    final target = Directory(p.join(dir.path, 'blocked'))..createSync();
    File(p.join(target.path, 'keep')).writeAsStringSync('x');

    await expectLater(
      writeTextAtomically(File(target.path), 'v1'),
      throwsA(isA<FileSystemException>()),
    );

    expect(File(p.join(target.path, 'keep')).existsSync(), isTrue);
    expect(dir.listSync().map((e) => p.basename(e.path)), ['blocked']);
  });

  test(
    'קובץ זמני יתום ישן נמחק בכתיבה הבאה, וטרי של כותב מקביל נשאר',
    () async {
      final target = File(p.join(dir.path, 'marker.version'));
      final orphan = File('${target.path}.123.tmp')..writeAsStringSync('x');
      orphan.setLastModifiedSync(
        DateTime.now().subtract(const Duration(days: 1)),
      );
      final fresh = File('${target.path}.456.tmp')..writeAsStringSync('y');
      final unrelated = File(p.join(dir.path, 'other.tmp'))
        ..writeAsStringSync('z');

      await writeTextAtomically(target, 'v1');

      expect(orphan.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
      expect(unrelated.existsSync(), isTrue);
    },
  );
}
