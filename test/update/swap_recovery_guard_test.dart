// A new update must not start while a previous swap is unfinished: the backup of the
// interrupted swap is the only copy of the old installation, so nothing may write beside it or
// over it, recovery must be re-runnable after any failure, and two processes must never work
// on the same work directory at once.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/differential/swap_plan.dart';
import 'package:otzaria/update/differential/swap_recovery.dart';
import 'package:otzaria/update/differential/update_engine.dart';
import 'package:path/path.dart' as p;

import '../../tool/updater/updater_swap.dart';

final bool _required = Platform.environment['OTZARIA_E2E_REQUIRED'] == '1';

String _sha(String path) =>
    crypto.sha256.convert(File(path).readAsBytesSync()).toString();

void _write(String path, String content) {
  final file = File(path)..parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

Map<String, String> _tree(Directory root) => {
  for (final e in root.listSync(recursive: true, followLinks: false))
    if (e is File)
      p.relative(e.path, from: root.path).replaceAll(r'\', '/'): e
          .readAsStringSync(),
};

const _oldTree = {
  'otzaria.exe': 'old binary',
  'data/a.dat': 'old a',
  'data/b.dat': 'old b',
  'legacy.dll': 'obsolete',
};
const _newTree = {
  'otzaria.exe': 'new binary',
  'data/a.dat': 'new a',
  'data/b.dat': 'new b',
};

/// Fails the n-th mutating file operation (1-based); with [failAfter] every later one too, so
/// a rollback fails as well. Reads always work.
class _FailingFs extends SwapFileSystem {
  _FailingFs(this.failAt, {this.failAfter = true});
  final int failAt;
  final bool failAfter;
  int ops = 0;

  void _tick(String what) {
    ops++;
    if (ops == failAt || (failAfter && ops > failAt)) {
      throw FileSystemException('injected failure in $what #$ops');
    }
  }

  @override
  void copy(String from, String to) {
    _tick('copy');
    super.copy(from, to);
  }

  @override
  void replace(String from, String to) {
    _tick('replace');
    super.replace(from, to);
  }

  @override
  void delete(String path) {
    if (File(path).existsSync()) _tick('delete');
    super.delete(path);
  }
}

class _Scenario {
  _Scenario() {
    temp = Directory.systemTemp.createTempSync('otzaria-swap-guard');
    install = Directory(p.join(temp.path, 'install'))..createSync();
    work = Directory(p.join(temp.path, 'work'))..createSync();
    staging = Directory(p.join(work.path, kSwapStagingDirName))..createSync();
    backup = Directory(p.join(work.path, kSwapBackupDirName));
    _oldTree.forEach((k, v) => _write(p.join(install.path, k), v));
    _newTree.forEach((k, v) => _write(p.join(staging.path, k), v));
  }

  late final Directory temp;
  late final Directory install;
  late final Directory work;
  late final Directory staging;
  late final Directory backup;

  SwapPlan plan() => SwapPlan(
    platform: 'windows',
    architecture: 'x64',
    fromReleaseTag: '0.9.97+100',
    toReleaseTag: '0.9.97+101',
    installRoot: install.path,
    stagingRoot: staging.path,
    backupRoot: backup.path,
    files: [
      for (final path in _newTree.keys)
        SwapFile(
          path: path,
          sha256: _sha(p.join(staging.path, path)),
          size: File(p.join(staging.path, path)).lengthSync(),
        ),
    ],
    removals: [
      SwapRemoval(
        path: 'legacy.dll',
        sha256: _sha(p.join(install.path, 'legacy.dll')),
      ),
    ],
  );

  /// The updater died in the middle of the swap AND its own rollback failed: plan and backup
  /// stay behind, the installation is half old and half new.
  Future<SwapPlan> interrupt({int at = 5}) async {
    final built = plan();
    await writeSwapPlanFile(built, work);
    final result = applySwapPlan(built, fs: _FailingFs(at));
    expect(result.outcome, SwapOutcome.corrupted);
    return built;
  }

  /// What the updater does after a successful recovery.
  void cleanUpAfterRecovery() {
    if (work.existsSync()) work.deleteSync(recursive: true);
  }

  void dispose() => temp.deleteSync(recursive: true);
}

String? _findDart() {
  final name = Platform.isWindows ? 'dart.exe' : 'dart';
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 8; i++) {
    final candidate = File(p.join(dir.path, 'dart-sdk', 'bin', name));
    if (candidate.existsSync()) return candidate.path;
    dir = dir.parent;
  }
  return null;
}

void main() {
  late _Scenario s;
  setUp(() => s = _Scenario());
  tearDown(() => s.dispose());

  group('a failure in the middle of a swap', () {
    test(
      'leaves the plan and the backup, so the next update is blocked',
      () async {
        final built = await s.interrupt();

        expect(pendingInterruptedSwapPlan(s.work), isNotNull);
        expect(
          File(p.join(s.backup.path, 'data/a.dat')).readAsStringSync(),
          'old a',
        );
        expect(
          () => assertNoInterruptedSwap(s.work),
          throwsA(isA<InterruptedSwapPendingException>()),
        );
        final planBytes = File(p.join(s.work.path, kSwapPlanFileName))
            .readAsBytesSync();
        final backupBefore = _tree(s.backup);

        await expectLater(
          writeSwapPlanFile(built, s.work),
          throwsA(isA<InterruptedSwapPendingException>()),
        );
        expect(
          File(p.join(s.work.path, kSwapPlanFileName)).readAsBytesSync(),
          planBytes,
          reason: 'the old plan is not overwritten',
        );
        expect(
          _tree(s.backup),
          backupBefore,
          reason: 'the old backup is not touched',
        );
      },
    );

    test('a new swap over a leftover backup changes nothing', () async {
      final built = await s.interrupt();
      final installBefore = _tree(s.install);
      final backupBefore = _tree(s.backup);

      final result = applySwapPlan(built);

      expect(result.outcome, SwapOutcome.abortedBeforeAnyChange);
      expect(result.error, contains('recover it first'));
      expect(_tree(s.install), installBefore);
      expect(_tree(s.backup), backupBefore);
    });

    test(
      'recovery finishes it, and only then can a new update start',
      () async {
        final built = await s.interrupt();

        final recovered = recoverInterruptedSwap(built);

        expect(recovered.outcome, SwapRecovery.completed);
        expect(_tree(s.install), _newTree);
        s.cleanUpAfterRecovery();
        assertNoInterruptedSwap(s.work);
        // The next release builds its own staging in the (now free) work directory.
        _newTree.forEach(
          (k, v) => _write(p.join(s.staging.path, k), '$v, next release'),
        );
        _write(p.join(s.install.path, 'legacy.dll'), 'obsolete again');
        final file = await writeSwapPlanFile(s.plan(), s.work);
        expect(file.existsSync(), isTrue);
      },
    );

    test(
      'a give-up (plan without a backup) does not block a new update',
      () async {
        await writeSwapPlanFile(s.plan(), s.work);
        assertNoInterruptedSwap(s.work);
        await writeSwapPlanFile(s.plan(), s.work);
      },
    );

    test('a failure with a working rollback restores the old tree', () async {
      final built = s.plan();
      await writeSwapPlanFile(built, s.work);
      // Only the third operation fails, and the rollback works.
      final result = applySwapPlan(built, fs: _FailingFs(3, failAfter: false));
      expect(result.outcome, SwapOutcome.rolledBack);
      expect(_tree(s.install), _oldTree);
    });
  });

  group('a failure inside recovery itself', () {
    test('recovery can be re-run after a failure at any step', () async {
      for (var failAt = 1; failAt <= 12; failAt++) {
        final scenario = _Scenario();
        addTearDown(scenario.dispose);
        final built = await scenario.interrupt();

        final first = recoverInterruptedSwap(built, fs: _FailingFs(failAt));

        if (first.outcome == SwapRecovery.failed) {
          expect(
            pendingInterruptedSwapPlan(scenario.work),
            isNotNull,
            reason:
                'step $failAt: the failed recovery must keep plan and backup',
          );
        }
        final second = recoverInterruptedSwap(built);
        expect(
          second.outcome,
          anyOf(SwapRecovery.completed, SwapRecovery.restored),
          reason: 'step $failAt: the re-run recovers',
        );
        expect(
          _tree(scenario.install),
          anyOf(equals(_newTree), equals(_oldTree)),
          reason: 'step $failAt: one whole version, never a mixture',
        );
        expect(
          Directory(scenario.install.path)
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith(kIncomingSuffix)),
          isEmpty,
          reason: 'step $failAt: no half-written incoming file is left',
        );
      }
    });

    test('while recovery keeps failing, new updates stay blocked', () async {
      final built = await s.interrupt();
      final failed = recoverInterruptedSwap(built, fs: _FailingFs(1));
      expect(failed.outcome, SwapRecovery.failed);
      expect(
        () => assertNoInterruptedSwap(s.work),
        throwsA(isA<InterruptedSwapPendingException>()),
      );
      expect(s.backup.existsSync(), isTrue);
    });
  });

  group('two concurrent runs', () {
    Future<Process?> holdLock(File lock) async {
      final dart = _findDart();
      if (dart == null) {
        if (_required) fail('the dart SDK binary was not found');
        return null;
      }
      final child = await Process.start(dart, [
        'test/update/support/hold_swap_lock.dart',
        lock.path,
      ]);
      final line = await child.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 60));
      expect(line, 'LOCKED');
      return child;
    }

    test('the second recovery is told busy, touches nothing, and runs after the first ends', () async {
      final built = await s.interrupt();
      final lock = File(p.join(s.work.path, kSwapLockFileName));
      final child = await holdLock(lock);
      if (child == null) {
        markTestSkipped(
          'no dart SDK binary to hold the lock from another process',
        );
        return;
      }
      try {
        final installBefore = _tree(s.install);
        final backupBefore = _tree(s.backup);

        final blocked = recoverInterruptedSwap(built);

        expect(blocked.outcome, SwapRecovery.busy);
        expect(_tree(s.install), installBefore);
        expect(_tree(s.backup), backupBefore);
      } finally {
        await child.stdin.close();
        await child.exitCode;
      }

      final later = recoverInterruptedSwap(built);
      expect(later.outcome, SwapRecovery.completed);
      expect(_tree(s.install), _newTree);
    });

    test('a swap started while recovery holds the lock is refused before any change', () async {
      final built = await s.interrupt();
      s.backup.deleteSync(recursive: true);
      final lock = File(p.join(s.work.path, kSwapLockFileName));
      final child = await holdLock(lock);
      if (child == null) {
        markTestSkipped(
          'no dart SDK binary to hold the lock from another process',
        );
        return;
      }
      try {
        final installBefore = _tree(s.install);
        final result = applySwapPlan(built);
        expect(result.outcome, SwapOutcome.abortedBeforeAnyChange);
        expect(result.error, contains('already running'));
        expect(_tree(s.install), installBefore);
        expect(s.backup.existsSync(), isFalse);
      } finally {
        await child.stdin.close();
        await child.exitCode;
      }
    });

    test('the lock is released after a run, even a failed one', () async {
      final built = await s.interrupt();
      recoverInterruptedSwap(built, fs: _FailingFs(1));
      final again = tryLockSwapWorkRoot(built);
      expect(again, isNotNull);
      again!.release();
    });
  });
}
