import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library_update/repository/library_update_pipeline.dart';
import 'package:otzaria/library_update/repository/library_update_repository.dart';

void main() {
  group('LibraryUpdateRunProgress', () {
    test('releaseSource בלי דיווח קודם: לא נשלח כלום, והבא נושא את הסימון', () {
      final seen = <LibraryUpdateProgress>[];
      final run = LibraryUpdateRunProgress(seen.add);

      run.releaseSource();
      expect(seen, isEmpty);

      run(const LibraryUpdateProgress(phase: LibraryUpdatePhase.applying));
      expect(seen.single.sourceReleased, isTrue);
    });

    test('releaseSource שולח שוב את הדיווח האחרון פעם אחת בלבד', () {
      final seen = <LibraryUpdateProgress>[];
      final run = LibraryUpdateRunProgress(seen.add);

      run(const LibraryUpdateProgress(phase: LibraryUpdatePhase.downloading));
      expect(seen.single.sourceReleased, isFalse);
      run.releaseSource();
      run.releaseSource();

      expect(seen, hasLength(2));
      expect(seen.last.phase, LibraryUpdatePhase.downloading);
      expect(seen.last.sourceReleased, isTrue);
    });

    test('בלי callback אינו נכשל', () {
      LibraryUpdateRunProgress(null)
        ..call(const LibraryUpdateProgress(phase: LibraryUpdatePhase.done))
        ..releaseSource();
    });
  });

  group('StagedPatch', () {
    test('take מחזיר את הנתיב, וכשל נשמר עד take', () async {
      final ok = StagedPatch((_) async => 'a.db');
      final failed = StagedPatch((_) async => throw StateError('x'));

      expect(await ok.take(), 'a.db');
      await expectLater(failed.take(), throwsStateError);
    });

    test('discard מסמן aborted, ממתין להבאה ומוחק את מה שהכינה', () async {
      final gate = Completer<void>();
      var sawAbort = false;
      final staged = StagedPatch((handle) async {
        await gate.future;
        sawAbort = handle.aborted;
        return 'b.db';
      });
      final deleted = <String>[];

      final discarding = staged.discard((path) async => deleted.add(path));
      gate.complete();

      expect(await discarding, isNull);
      expect(sawAbort, isTrue);
      expect(deleted, ['b.db']);
    });

    test('discard מחזיר את הכשל שנשמר ולא מוחק כלום', () async {
      final staged = StagedPatch((_) async => throw StateError('x'));
      final deleted = <String>[];

      final error = await staged.discard((path) async => deleted.add(path));

      expect(error, isA<StateError>());
      expect(deleted, isEmpty);
    });
  });
}
