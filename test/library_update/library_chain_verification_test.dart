import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library_update/repository/library_chain_verification.dart';
import 'package:otzaria/library_update/repository/library_update_pipeline.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show DeltaManifest;

DeltaManifest _manifest(
  int from, {
  required String fromHash,
  required String toHash,
  Map<String, String>? fromTables,
  Map<String, String>? toTables,
}) => DeltaManifest.fromJson({
  'fromVersion': from,
  'toVersion': from + 1,
  'fromSchemaVersion': 4,
  'toSchemaVersion': 4,
  'patchFormatVersion': 4,
  'fromContentHash': fromHash,
  'toContentHash': toHash,
  'fromTableContentHashes': ?fromTables,
  'toTableContentHashes': ?toTables,
  'patchFiles': [
    {
      'file': 'patch-$from.db.zst',
      'compression': 'zstd',
      'sha256': 'aa',
      'size': 1,
      'uncompressedSha256': 'bb',
      'uncompressedSize': 1,
    },
  ],
});

/// שרשרת של שני צעדים: a זהה בכולם, b משתנה בצעד הראשון, c בשני.
List<DeltaManifest> _chain() => [
  _manifest(
    1,
    fromHash: 'h1',
    toHash: 'h2',
    fromTables: {'a': 'A', 'b': 'B1', 'c': 'C1'},
    toTables: {'a': 'A', 'b': 'B2', 'c': 'C1'},
  ),
  _manifest(
    2,
    fromHash: 'h2',
    toHash: 'h3',
    fromTables: {'a': 'A', 'b': 'B2', 'c': 'C1'},
    toTables: {'a': 'A', 'b': 'B2', 'c': 'C2'},
  ),
];

void main() {
  group('stepVerification', () {
    test('perTransaction: כל מקטע מאמת; from רק בראשון ורק עם סימון', () {
      final chain = _chain();
      for (var i = 0; i < chain.length; i++) {
        final plain = stepVerification(
          mode: LibraryChainVerification.perTransaction,
          manifest: chain[i],
          isFirst: i == 0,
          isLast: i == chain.length - 1,
          startsUnverified: false,
        );
        final marked = stepVerification(
          mode: LibraryChainVerification.perTransaction,
          manifest: chain[i],
          isFirst: i == 0,
          isLast: i == chain.length - 1,
          startsUnverified: true,
        );

        expect(plain.manifest, same(chain[i]));
        expect(plain.fromHash, isFalse);
        expect(plain.toHash, isTrue);
        expect(plain.partial, isTrue);
        expect(plain.leavesUnverified, isFalse);
        expect(plain.clearsUnverified, isFalse);
        expect(marked.fromHash, i == 0);
        expect(marked.clearsUnverified, i == 0);
      }
    });

    test('onceOnLastStep: צעד ביניים אינו מאמת ונשאר לא מאומת', () {
      final chain = _chain();
      final first = stepVerification(
        mode: LibraryChainVerification.onceOnLastStep,
        manifest: chain.first,
        isFirst: true,
        isLast: false,
        startsUnverified: true,
      );

      expect(first.manifest, same(chain.first));
      expect(first.fromHash, isTrue);
      expect(first.toHash, isFalse);
      expect(first.partial, isFalse);
      expect(first.leavesUnverified, isTrue);
      expect(first.clearsUnverified, isFalse);
    });

    test('onceOnLastStep: אימות מלא לפני סיום גם כשיש מפות טבלאות', () {
      final chain = _chain();
      final last = stepVerification(
        mode: LibraryChainVerification.onceOnLastStep,
        manifest: chain.last,
        isFirst: false,
        isLast: true,
        startsUnverified: false,
      );

      expect(last.manifest, same(chain.last));
      expect(last.toHash, isTrue);
      expect(last.clearsUnverified, isTrue);
      expect(last.partial, isFalse);
      expect(last.fromHash, isFalse);
    });

    test('המסלול קובע את מדיניות האימות: רשת לכל מקטע, כונן פעם אחת', () {
      expect(
        LibraryUpdatePipeline.sequential.chainVerification,
        LibraryChainVerification.perTransaction,
      );
      expect(
        LibraryUpdatePipeline.overlapped.chainVerification,
        LibraryChainVerification.onceOnLastStep,
      );
    });
  });
}
