// Real privacy checks of the update download directory: a DACL check on Windows and an
// owner check on POSIX. The unit tests inject fake ACL / owner sources and run on every
// host; the "real" groups run only on the OS they are about and skip cleanly elsewhere.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/private_directory_check.dart';
import 'package:otzaria/update/verified_artifact.dart';
import 'package:path/path.dart' as p;

final bool _required = Platform.environment['OTZARIA_E2E_REQUIRED'] == '1';

const _me = 'S-1-5-21-111-222-333-1001';
const _other = 'S-1-5-21-111-222-333-1002';

class _FakeAcl implements WindowsAclSource {
  _FakeAcl({this.sddl, this.sid = _me, this.restrictOk = true});
  String? sddl;
  String? sid;
  bool restrictOk;
  final restricted = <String>[];

  @override
  Future<String?> currentUserSid() async => sid;
  @override
  Future<String?> readSddl(String path) async => sddl;
  @override
  Future<bool> restrictToOwner(String path, String userSid) async {
    restricted.add(path);
    if (restrictOk) {
      sddl = 'D:PAI(A;OICI;FA;;;$userSid)(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)';
    }
    return restrictOk;
  }
}

class _FakeOwner implements PosixOwnerSource {
  _FakeOwner({this.owner = 1000, this.current = 1000});
  int? owner;
  int? current;
  @override
  Future<int?> currentUid() async => current;
  @override
  Future<int?> ownerUid(String path) async => owner;
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('otzaria_priv_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('windowsSddlIsPrivate (SDDL parsing)', () {
    test('user, SYSTEM and Administrators only: private', () {
      expect(
        windowsSddlIsPrivate(
          'D:PAI(A;OICI;FA;;;$_me)(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)',
          _me,
        ),
        isTrue,
      );
    });

    test('the built-in Administrator (RID 500) is written as the alias LA', () {
      // The DACL a GitHub Windows runner produces (user runneradmin, SID ...-500).
      const sddl = 'D:PAI(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;FA;;;LA)';
      expect(
        windowsSddlIsPrivate(
          sddl,
          'S-1-5-21-3844424287-2097225502-1594716964-500',
        ),
        isTrue,
      );
      expect(
        windowsSddlIsPrivate(
          sddl,
          'S-1-5-21-3844424287-2097225502-1594716964-1001',
        ),
        isFalse,
        reason: 'LA is another account for an ordinary user',
      );
    });

    test('another user with modify rights: not private', () {
      expect(
        windowsSddlIsPrivate(
          'D:PAI(A;OICIID;0x1301bf;;;$_other)(A;OICIID;FA;;;SY)(A;OICIID;FA;;;$_me)',
          _me,
        ),
        isFalse,
      );
    });

    test('Everyone, Users or Authenticated Users with write: not private', () {
      for (final trustee in ['WD', 'BU', 'AU', 'IU', 'S-1-1-0']) {
        expect(
          windowsSddlIsPrivate(
            'D:PAI(A;OICI;FA;;;$_me)(A;OICI;FW;;;$trustee)',
            _me,
          ),
          isFalse,
          reason: trustee,
        );
      }
    });

    test('read-only entries for others do not matter', () {
      expect(
        windowsSddlIsPrivate('D:PAI(A;OICI;FA;;;$_me)(A;OICI;FR;;;WD)', _me),
        isTrue,
      );
      expect(
        windowsSddlIsPrivate(
          'D:PAI(A;OICI;FA;;;$_me)(A;OICI;0x1200a9;;;$_other)',
          _me,
        ),
        isTrue,
      );
    });

    test('add-file and add-subdirectory rights count as write', () {
      expect(windowsSddlIsPrivate('D:(A;;0x2;;;$_other)', _me), isFalse);
      expect(windowsSddlIsPrivate('D:(A;;0x4;;;$_other)', _me), isFalse);
      expect(windowsSddlIsPrivate('D:(A;;WD;;;$_other)', _me), isFalse);
    });

    test('a deny entry alone grants nothing', () {
      expect(windowsSddlIsPrivate('D:(D;;FA;;;WD)(A;;FA;;;$_me)', _me), isTrue);
    });

    test('no DACL (null DACL = full access to everybody): not private', () {
      expect(windowsSddlIsPrivate('O:BAG:SY', _me), isFalse);
    });

    test('a foreign owner is not private even with a clean DACL', () {
      expect(windowsSddlIsPrivate('O:${_other}D:(A;;FA;;;$_me)', _me), isFalse);
      expect(windowsSddlIsPrivate('O:${_me}D:(A;;FA;;;$_me)', _me), isTrue);
      expect(windowsSddlIsPrivate('O:BAG:SYD:(A;;FA;;;$_me)', _me), isTrue);
    });

    test('an unparsable rights field fails closed', () {
      expect(windowsSddlIsPrivate('D:(A;;ZZ;;;$_other)', _me), isFalse);
    });
  });

  group('isPrivateDirectory with an injected Windows ACL', () {
    test('unreadable ACL or unknown user fails closed', () async {
      expect(
        await isPrivateDirectory(tmp, isWindows: true, acl: _FakeAcl()),
        isFalse,
      );
      expect(
        await isPrivateDirectory(
          tmp,
          isWindows: true,
          acl: _FakeAcl(sddl: 'D:(A;;FA;;;$_me)', sid: null),
        ),
        isFalse,
      );
    });

    test('a directory whose DACL lets another user write is refused', () async {
      expect(
        await isPrivateDirectory(
          tmp,
          isWindows: true,
          acl: _FakeAcl(sddl: 'D:PAI(A;OICI;FA;;;$_me)(A;OICI;FA;;;WD)'),
        ),
        isFalse,
      );
    });

    test('a private DACL passes, a missing directory does not', () async {
      final acl = _FakeAcl(sddl: 'D:PAI(A;OICI;FA;;;$_me)');
      expect(await isPrivateDirectory(tmp, isWindows: true, acl: acl), isTrue);
      expect(
        await isPrivateDirectory(
          Directory(p.join(tmp.path, 'missing')),
          isWindows: true,
          acl: acl,
        ),
        isFalse,
      );
    });

    test(
      'createPrivateDirectory hardens the new directory and verifies it',
      () async {
        final acl = _FakeAcl(sddl: 'D:(A;;FA;;;WD)');
        final dir = await createPrivateDirectory(
          tmp,
          isWindows: true,
          acl: acl,
        );
        expect(acl.restricted, [dir.path]);
        expect(dir.existsSync(), isTrue);
      },
    );

    test('createPrivateDirectory deletes the directory when it cannot be restricted', () async {
      final acl = _FakeAcl(restrictOk: false);
      await expectLater(
        createPrivateDirectory(tmp, isWindows: true, acl: acl),
        throwsA(isA<FileSystemException>()),
      );
      expect(tmp.listSync(), isEmpty);
    });
  });

  group('isOwnedByCurrentUser (injected POSIX owner)', () {
    test('same uid is ours; another uid or unknown uid is not', () async {
      expect(await isOwnedByCurrentUser(tmp, owner: _FakeOwner()), isTrue);
      expect(
        await isOwnedByCurrentUser(tmp, owner: _FakeOwner(owner: 0)),
        isFalse,
      );
      expect(
        await isOwnedByCurrentUser(tmp, owner: _FakeOwner(owner: null)),
        isFalse,
      );
      expect(
        await isOwnedByCurrentUser(tmp, owner: _FakeOwner(current: null)),
        isFalse,
      );
    });
  });

  group('real POSIX directory', () {
    final posix = !Platform.isWindows;

    test(
      'a 0700 directory of ours is private; a widened mode is not',
      () async {
        final dir = Directory(p.join(tmp.path, 'mine'))..createSync();
        await Process.run('chmod', ['700', dir.path]);
        expect(await isPrivateDirectory(dir), isTrue);
        await Process.run('chmod', ['755', dir.path]);
        expect(await isPrivateDirectory(dir), isFalse);
      },
      skip: posix ? false : 'POSIX only',
    );

    test('a 0700 directory owned by another uid is refused', () async {
      final dir = Directory(p.join(tmp.path, 'theirs'))..createSync();
      await Process.run('chmod', ['700', dir.path]);
      expect(
        await isPrivateDirectory(
          dir,
          owner: _FakeOwner(owner: 4242, current: 1000),
        ),
        isFalse,
      );
    }, skip: posix ? false : 'POSIX only');

    test('a 0700 directory really owned by another user is refused', () async {
      final dir = Directory(p.join(tmp.path, 'chowned'))..createSync();
      await Process.run('chmod', ['700', dir.path]);
      final id = await Process.run('id', ['-u']);
      final isRoot = '${id.stdout}'.trim() == '0';
      final chown = isRoot
          ? await Process.run('chown', ['65534', dir.path])
          : await Process.run('sudo', ['-n', 'chown', '65534', dir.path]);
      if (chown.exitCode != 0) {
        if (_required) fail('chown to another user failed: ${chown.stderr}');
        markTestSkipped('needs root or passwordless sudo: ${chown.stderr}');
        return;
      }
      try {
        expect(await isPrivateDirectory(dir), isFalse);
      } finally {
        // Hand it back, or the cleanup of the temp directory cannot delete it.
        final me = '${id.stdout}'.trim();
        await (isRoot
            ? Process.run('chown', [me, dir.path])
            : Process.run('sudo', ['-n', 'chown', me, dir.path]));
      }
    }, skip: posix ? false : 'POSIX only');

    test('createPrivateDirectory makes a 0700 directory of ours', () async {
      final dir = await createPrivateDirectory(tmp);
      expect((dir.statSync().mode & 0x1ff), 448);
      expect(await isPrivateDirectory(dir), isTrue);
    }, skip: posix ? false : 'POSIX only');
  });

  group('real Windows DACL', () {
    final windows = Platform.isWindows;

    test(
      'a directory created by createPrivateDirectory passes the real check',
      () async {
        final dir = await createPrivateDirectory(tmp);
        expect(await isPrivateDirectory(dir), isTrue);
      },
      skip: windows ? false : 'Windows only',
    );

    test('granting Everyone write access makes the real check fail', () async {
      final dir = await createPrivateDirectory(tmp);
      final grant = await Process.run('icacls', [
        dir.path,
        '/grant',
        '*S-1-1-0:(OI)(CI)W',
      ]);
      expect(grant.exitCode, 0, reason: '${grant.stdout}${grant.stderr}');
      expect(await isPrivateDirectory(dir), isFalse);
    }, skip: windows ? false : 'Windows only');

    test(
      'inherited entries from the parent are dropped by hardening',
      () async {
        final parent = Directory(p.join(tmp.path, 'open'))..createSync();
        await Process.run('icacls', [
          parent.path,
          '/grant',
          '*S-1-1-0:(OI)(CI)W',
        ]);
        final dir = await createPrivateDirectory(parent);
        expect(await isPrivateDirectory(dir), isTrue);
      },
      skip: windows ? false : 'Windows only',
    );
  });
}
