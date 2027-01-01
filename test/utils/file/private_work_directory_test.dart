import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/private_directory_check.dart';
import 'package:otzaria/utils/file/private_work_directory.dart';
import 'package:path/path.dart' as p;

/// בעלים אחר לכל נתיב: כמו תיקייה שמשתמש אחר יצר לפני כן.
class _ForeignOwner implements PosixOwnerSource {
  const _ForeignOwner();
  @override
  Future<int?> currentUid() async => 1000;
  @override
  Future<int?> ownerUid(String path) async => 1001;
}

void main() {
  late Directory base;

  setUp(() async {
    base = await Directory.systemTemp.createTemp('private_work_dir_test');
    debugPrivateWorkDirectoryBase = base.path;
  });

  tearDown(() async {
    resetPrivateWorkDirectoryForTesting();
    if (await base.exists()) await base.delete(recursive: true);
  });

  int modeOf(String path) => FileStat.statSync(path).mode & 0x1ff;

  group('לינוקס', () {
    setUp(() => debugPrivateWorkDirectoryIsLinux = true);

    test('תיקייה חדשה נוצרת במצב 0700', () async {
      final dir = await ensurePrivateWorkDirectory(
        privateWorkDirectory('otzaria_plugin_uploads'),
      );

      expect(p.equals(dir.parent.path, base.path), isTrue);
      expect(modeOf(dir.path), 0x1c0);
    }, testOn: 'linux');

    test('קריאות מקבילות עוברות כולן (בדיקה אחת משותפת)', () async {
      final dir = privateWorkDirectory('otzaria_plugin_remote_files');

      final results = await Future.wait([
        for (var i = 0; i < 5; i++) ensurePrivateWorkDirectory(dir),
      ]);

      expect(results.map((d) => d.path).toSet(), {dir.path});
      expect(modeOf(dir.path), 0x1c0);
    }, testOn: 'linux');

    test('תיקייה קיימת שלנו שנפתחה לכולם ננעלת שוב', () async {
      final dir = privateWorkDirectory('otzaria_font_faces')..createSync();
      await Process.run('chmod', ['777', dir.path]);

      await ensurePrivateWorkDirectory(dir);

      expect(modeOf(dir.path), 0x1c0);
    }, testOn: 'linux');

    test('תיקייה שמשתמש אחר יצר לפני כן אינה בשימוש', () async {
      final dir = privateWorkDirectory('otzaria_plugin_remote_files')
        ..createSync();

      await expectLater(
        ensurePrivateWorkDirectory(dir, owner: const _ForeignOwner()),
        throwsA(isA<FileSystemException>()),
      );
      expect(dir.listSync(), isEmpty);
    }, testOn: 'linux');

    test('קישור בשם התיקייה נדחה והיעד שלו אינו משתנה', () async {
      final target = Directory(p.join(base.path, 'target'))..createSync();
      await Process.run('chmod', ['755', target.path]);
      final name = privateWorkDirectory('otzaria_plugin_uploads');
      Link(name.path).createSync(target.path);

      await expectLater(
        ensurePrivateWorkDirectory(name),
        throwsA(isA<FileSystemException>()),
      );
      expect(modeOf(target.path), 0x1ed); // 0755, לא שונה
      expect(target.listSync(), isEmpty);
    }, testOn: 'linux');

    test('בלי עקיפה התיקייה אינה ב-/tmp המשותף', () {
      debugPrivateWorkDirectoryBase = null;
      if ((Platform.environment['HOME'] ?? '').isEmpty &&
          (Platform.environment['XDG_CACHE_HOME'] ?? '').isEmpty) {
        markTestSkipped('no HOME');
        return;
      }
      final dir = privateWorkDirectory('otzaria_plugin_uploads');

      expect(p.isWithin(Directory.systemTemp.path, dir.path), isFalse);
      expect(p.basename(dir.parent.path), 'otzaria');
    }, testOn: 'linux');
  });

  test('במערכות אחרות התיקייה בטמפ\' של המערכת, בלי בדיקת בעלות', () async {
    debugPrivateWorkDirectoryIsLinux = false;
    debugPrivateWorkDirectoryBase = null;

    final dir = privateWorkDirectory('otzaria_font_faces');
    expect(
      p.equals(
        dir.path,
        p.join(Directory.systemTemp.path, 'otzaria_font_faces'),
      ),
      isTrue,
    );
    debugPrivateWorkDirectoryBase = base.path;
    final created = await ensurePrivateWorkDirectory(
      privateWorkDirectory('otzaria_font_faces'),
      owner: const _ForeignOwner(),
    );
    expect(created.existsSync(), isTrue);
  });
}
