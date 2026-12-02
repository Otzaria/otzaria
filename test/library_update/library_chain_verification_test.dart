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
  const changed = 'changed-earlier-in-chain';

  group('chainVerifyManifest', () {
    test('טבלה זהה בכל השרשרת נשארת זהה, וטבלה שצעד קודם שינה מסומנת', () {
      final result = chainVerifyManifest(_chain())!;

      expect(result.fromTableContentHashes, {
        'a': 'A',
        'b': changed,
        'c': 'C1',
      });
      expect(result.toTableContentHashes, {'a': 'A', 'b': 'B2', 'c': 'C2'});
      expect(result.fromContentHash, 'h2');
      expect(result.toContentHash, 'h3');
    });

    test('טבלה ששורותיה שונו בצעד קודם מסומנת גם כשה-hash שלה חזר', () {
      final result = chainVerifyManifest(_chain(), changedEarlier: {'a'})!;

      expect(result.fromTableContentHashes!['a'], changed);
      expect(result.fromTableContentHashes!['c'], 'C1');
    });

    test('צעד בודד: רק changedEarlier משנה את המפה', () {
      final single = [_chain().last];

      expect(
        chainVerifyManifest(single)!.fromTableContentHashes,
        single.first.fromTableContentHashes,
      );
      expect(
        chainVerifyManifest(
          single,
          changedEarlier: {'c'},
        )!.fromTableContentHashes!['c'],
        changed,
      );
    });

    test('שרשרת שבורה לפי hash: מאמתים את כל המסד', () {
      final broken = [
        _chain().first,
        _manifest(
          2,
          fromHash: 'other',
          toHash: 'h3',
          fromTables: {'a': 'A'},
          toTables: {'a': 'A'},
        ),
      ];

      expect(chainVerifyManifest(broken), isNull);
    });

    test('צעד בלי מפות טבלאות, מוקדם או אחרון: מאמתים את כל המסד', () {
      final chain = _chain();
      final noMapsFirst = [
        _manifest(1, fromHash: 'h1', toHash: 'h2'),
        chain.last,
      ];
      final noMapsLast = [
        chain.first,
        _manifest(2, fromHash: 'h2', toHash: 'h3'),
      ];

      expect(chainVerifyManifest(noMapsFirst), isNull);
      expect(chainVerifyManifest(noMapsLast), isNull);
      expect(chainVerifyManifest(const []), isNull);
    });
  });

  group('stepVerification', () {
    test('everyStep: כל צעד מאמת תוצאה; from רק בצעד הראשון ורק עם סימון', () {
      final chain = _chain();
      for (var i = 0; i < chain.length; i++) {
        final plain = stepVerification(
          mode: LibraryChainVerification.everyStep,
          chain: chain,
          index: i,
          startsUnverified: false,
        );
        final marked = stepVerification(
          mode: LibraryChainVerification.everyStep,
          chain: chain,
          index: i,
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
        chain: chain,
        index: 0,
        startsUnverified: true,
      );

      expect(first.manifest, same(chain.first));
      expect(first.fromHash, isTrue);
      expect(first.toHash, isFalse);
      expect(first.partial, isFalse);
      expect(first.leavesUnverified, isTrue);
      expect(first.clearsUnverified, isFalse);
    });

    test('onceOnLastStep: הצעד האחרון מאמת חלקית מול מניפסט השרשרת', () {
      final last = stepVerification(
        mode: LibraryChainVerification.onceOnLastStep,
        chain: _chain(),
        index: 1,
        startsUnverified: false,
        changedEarlier: {'c'},
      );

      expect(last.toHash, isTrue);
      expect(last.clearsUnverified, isTrue);
      expect(last.partial, isTrue);
      expect(last.fromHash, isFalse);
      expect(last.manifest.fromTableContentHashes!['b'], changed);
      expect(last.manifest.fromTableContentHashes!['c'], changed);
    });

    test('onceOnLastStep: שרשרת שבורה מאמתת את כל המסד במניפסט המקורי', () {
      final chain = [
        _manifest(1, fromHash: 'h1', toHash: 'h2'),
        _chain().last,
      ];
      final last = stepVerification(
        mode: LibraryChainVerification.onceOnLastStep,
        chain: chain,
        index: 1,
        startsUnverified: false,
      );

      expect(last.manifest, same(chain.last));
      expect(last.toHash, isTrue);
      expect(last.partial, isFalse);
    });

    test('onceOnLastStep: מיגרציה בצעד קודם מאמתת את כל המסד', () {
      final chain = _chain();
      expect(chainVerifyManifest(chain, migratedEarlier: true), isNull);

      final last = stepVerification(
        mode: LibraryChainVerification.onceOnLastStep,
        chain: chain,
        index: 1,
        startsUnverified: false,
        migratedEarlier: true,
      );

      expect(last.manifest, same(chain.last));
      expect(last.toHash, isTrue);
      expect(last.partial, isFalse);
    });

    test('המסלול קובע את מדיניות האימות: רשת כל צעד, כונן פעם אחת', () {
      expect(
        LibraryUpdatePipeline.sequential.chainVerification,
        LibraryChainVerification.everyStep,
      );
      expect(
        LibraryUpdatePipeline.overlapped.chainVerification,
        LibraryChainVerification.onceOnLastStep,
      );
    });
  });

  group('chainVerifyManifest: מקרים מבדיקות הלאנצ\'ר', () {
    DeltaManifest step(
      Map<String, String> from,
      Map<String, String> to, {
      String? fromHash,
      String? toHash,
    }) => _manifest(
      1,
      fromHash: fromHash ?? '$from',
      toHash: toHash ?? '$to',
      fromTables: from,
      toTables: to,
    );

    test('טבלה שנוספה בצעד מוקדם ולא שונתה אחריו מסומנת כשונה', () {
      final merged = chainVerifyManifest([
        step({'a': '1'}, {'a': '1', 'n': '5'}),
        step({'a': '1', 'n': '5'}, {'a': '1', 'n': '5'}),
      ])!;

      expect(merged.fromTableContentHashes!['n'], changed);
      expect(merged.fromTableContentHashes!['a'], '1');
    });

    test('טבלה שנמחקה בצעד מוקדם אינה מופיעה ואינה מפילה את המיזוג', () {
      final merged = chainVerifyManifest([
        step({'a': '1', 'd': '9'}, {'a': '2'}),
        step({'a': '2'}, {'a': '2'}),
      ])!;

      expect(merged.fromTableContentHashes!.keys, ['a']);
      expect(merged.fromTableContentHashes!['a'], changed);
    });

    test('טבלה שנמחקה ונוספה מחדש בשרשרת נשארת מחוץ למפת from', () {
      final merged = chainVerifyManifest([
        step({'a': '1', 't': '3'}, {'a': '1'}),
        step({'a': '1'}, {'a': '1', 't': '4'}),
      ])!;

      expect(merged.fromTableContentHashes!.containsKey('t'), isFalse);
      expect(merged.toTableContentHashes!['t'], '4');
    });

    test('טבלה שלא השתנתה בשום צעד נשארת לא מסומנת', () {
      final merged = chainVerifyManifest([
        step({'a': '1', 'u': '7'}, {'a': '2', 'u': '7'}),
        step({'a': '2', 'u': '7'}, {'a': '2', 'u': '7'}),
      ])!;

      expect(merged.fromTableContentHashes!['u'], '7');
    });

    test('release שפורסם מחדש באותה גרסה שובר את השרשרת: אימות מלא', () {
      expect(
        chainVerifyManifest([
          step({'a': '1', 't': 'W'}, {'a': '1', 't': 'X'}),
          step({'a': '1', 't': 'Y'}, {'a': '1', 't': 'Y'}),
        ]),
        isNull,
      );
    });

    test('hash של טבלה שאינו רציף בין צעדים מסומן גם כשאף צעד לא שינה', () {
      final merged = chainVerifyManifest([
        step({'a': '1', 't': 'X'}, {'a': '2', 't': 'X'}, toHash: 'h'),
        step({'a': '2', 't': 'Y'}, {'a': '2', 't': 'Y'}, fromHash: 'h'),
      ])!;

      expect(merged.fromTableContentHashes!['t'], changed);
    });

    test('טבלה שחסרה במפה של צעד מוקדם מסומנת', () {
      final merged = chainVerifyManifest([
        step({'a': '1'}, {'a': '1'}, toHash: 'h'),
        step({'a': '1', 'k': '3'}, {'a': '1', 'k': '3'}, fromHash: 'h'),
      ])!;

      expect(merged.fromTableContentHashes!['k'], changed);
    });

    test('טבלה שצעד מוקדם שינה בה שורות מסומנת גם כשהמפות זהות', () {
      final merged = chainVerifyManifest(
        [
          step({'a': '1', 'r': '5'}, {'a': '1', 'r': '5'}),
          step({'a': '1', 'r': '5'}, {'a': '1', 'r': '5'}),
        ],
        changedEarlier: {'r'},
      )!;

      expect(merged.fromTableContentHashes!['r'], changed);
      expect(merged.fromTableContentHashes!['a'], '1');
    });
  });
}
