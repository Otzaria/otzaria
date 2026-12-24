import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:path/path.dart' as p;

/// כל קובץ `.sq` נארז באפליקציה ונטען בכל פתיחת מסד (גם ב-worker-ים). קובץ
/// שאין בו אף שאילתה בשם נטען לחינם ואין DAO שיכול לבקש ממנו דבר.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('כל קובץ .sq שנארז נטען, ויש בו לפחות שאילתה אחת בשם', () async {
    await QueryLoader.initialize();
    final loaded = QueryLoader.cacheSnapshot;

    final onDisk = Directory('lib/migration/database/sql')
        .listSync()
        .whereType<File>()
        .map((f) => p.basename(f.path))
        .where((name) => name.endsWith('.sq'))
        .toSet();

    expect(loaded.keys.toSet(), onDisk);
    final empty = [
      for (final entry in loaded.entries)
        if (entry.value.isEmpty) entry.key,
    ];
    expect(empty, isEmpty, reason: 'קבצי .sq בלי אף שאילתה בשם');
  });
}
