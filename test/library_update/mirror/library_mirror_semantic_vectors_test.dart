import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/local_source_client.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/library_mirror_companions.dart';
import 'package:otzaria/library_update/mirror/library_mirror_source.dart';
import 'package:otzaria/library_update/mirror/mirror_companion_gate.dart';
import 'package:otzaria/library_update/mirror/mirror_semantic_vectors.dart';
import 'package:otzaria/library_update/mirror/mirror_read_monitor.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/library_update/services/github_rate_limit.dart';
import 'package:otzaria/semantic_search/repository/semantic_mirror_source.dart';
import 'package:otzaria/semantic_search/repository/semantic_mirror_vectors.dart';
import 'package:otzaria/semantic_search/repository/semantic_release_locator.dart';

import '../../support/recording_drive.dart';

const _marker = CompanionMarker(tag: 'vectors-qa491-v40-x', digest: 'ab');

MirrorCompanionGate _gate(
  Future<CompanionMarker?> Function() offer, {
  MirrorReadMonitor? monitor,
}) => MirrorCompanionGate(
  probes: const {},
  provenOffers: {CompanionItem.semanticVectors: offer},
  monitor: monitor,
);

/// שער שמציע רק את הוקטורים, ורושם את סדר הפריטים שנשאלו.
class _VectorsOnlyGate implements CompanionItemGate {
  final asked = <CompanionItem>[];

  /// נקרא כשהשירות שואל על פריט; מאפשר לשנות מצב באמצע הריצה.
  void Function(CompanionItem item)? onAsked;
  Object? offerError;
  Object? checkError;

  @override
  Future<bool> offers(
    CompanionItem item, {
    bool Function()? isCancelled,
  }) async {
    asked.add(item);
    onAsked?.call(item);
    if (item != CompanionItem.semanticVectors) return false;
    final error = offerError;
    if (error != null) throw error;
    return true;
  }

  @override
  Future<void> checkSource(CompanionItem item) async {
    final error = checkError;
    if (item == CompanionItem.semanticVectors && error != null) throw error;
  }
}

class _NoVectors implements MirrorSemanticVectors {
  @override
  Future<CompanionMarker?> offer() async => null;

  @override
  CompanionSemanticVectorsRun get update =>
      ({onStatus, onDownloadProgress, required isCancelled}) async => false;
}

void main() {
  group('שער: הצעה לפי הוכחת גרסה', () {
    test('סימון מוצע: הפריט מוצע והתג נשמר לריצה', () async {
      final gate = _gate(() async => _marker);

      expect(await gate.offers(CompanionItem.semanticVectors), isTrue);
      expect(gate.offeredTag(CompanionItem.semanticVectors), _marker.tag);
    });

    test('בלי סימון אין מה להציע', () async {
      final gate = _gate(() async => null);

      expect(await gate.offers(CompanionItem.semanticVectors), isFalse);
      expect(gate.offeredTag(CompanionItem.semanticVectors), isNull);
    });

    test('כשל פריט וכונן לא נקרא עוברים כמו שהם', () async {
      await expectLater(
        _gate(
          () async => throw const CompanionItemFailed('הודעה', 'cause'),
        ).offers(CompanionItem.semanticVectors),
        throwsA(isA<CompanionItemFailed>()),
      );
      await expectLater(
        _gate(
          () async => throw const CompanionSourceUnreadable('cause'),
        ).offers(CompanionItem.semanticVectors),
        throwsA(isA<CompanionSourceUnreadable>()),
      );
    });

    test('כשל קריאה מהכונן הופך לכונן לא נקרא', () async {
      await expectLater(
        _gate(
          () async => throw const FileSystemException('unplugged'),
        ).offers(CompanionItem.semanticVectors),
        throwsA(isA<CompanionSourceUnreadable>()),
      );
    });

    test('שגיאה אחרת: לא מציעים בלי הוכחה, ובלי להפיל את הריצה', () async {
      final gate = _gate(() async => throw const FormatException('bad'));

      expect(await gate.offers(CompanionItem.semanticVectors), isFalse);
    });

    test('ביטול נקטע כמו שהוא ואינו כשל כונן', () async {
      await expectLater(
        _gate(
          () async => throw http.RequestAbortedException(),
        ).offers(CompanionItem.semanticVectors),
        throwsA(isA<http.RequestAbortedException>()),
      );
    });
  });

  group('השירות: וקטורים מהכונן', () {
    CompanionAssetsService service(
      _VectorsOnlyGate gate,
      CompanionSemanticVectorsRun? run,
    ) => CompanionAssetsService(itemGate: gate, semanticVectorsFromMirror: run);

    test('רץ אחרון, אחרי הנלווים האחרים, ומקבל ביטול והתקדמות', () async {
      final gate = _VectorsOnlyGate();
      final progress = <int>[];
      final statuses = <String>[];
      late bool Function() cancel;

      await service(gate, ({
        onStatus,
        onDownloadProgress,
        required isCancelled,
      }) async {
        cancel = isCancelled;
        onStatus?.call('מתקין', CompanionAssetPhase.applying);
        onDownloadProgress?.call(5, 10);
        return true;
      }).verifyAndUpdate(
        onStatus: (message, _) => statuses.add(message),
        onDownloadProgress: (received, _) => progress.add(received),
        isCancelled: () => false,
      );

      expect(gate.asked, CompanionItem.values);
      expect(gate.asked.last, CompanionItem.semanticVectors);
      expect(statuses, ['מתקין']);
      expect(progress, [5]);
      expect(cancel(), isFalse);
    });

    test('ביטול שהגיע באמצע הנלווים האחרונים: הוקטורים אינם רצים', () async {
      final gate = _VectorsOnlyGate();
      var cancelled = false;
      gate.onAsked = (item) {
        if (item == CompanionItem.authorLinks) cancelled = true;
      };
      var ran = false;

      await service(gate, ({
        onStatus,
        onDownloadProgress,
        required isCancelled,
      }) async {
        ran = true;
        return false;
      }).verifyAndUpdate(isCancelled: () => cancelled);

      expect(ran, isFalse);
      expect(gate.asked, isNot(contains(CompanionItem.semanticVectors)));
    });

    test('בלי ריצת וקטורים (רשת) הפריט אינו נשאל', () async {
      final gate = _VectorsOnlyGate();

      await service(gate, null).verifyAndUpdate();

      expect(gate.asked, isNot(contains(CompanionItem.semanticVectors)));
    });

    test('ריצה שבוטלה אינה מגיעה לוקטורים', () async {
      final gate = _VectorsOnlyGate();
      var ran = false;

      await service(gate, ({
        onStatus,
        onDownloadProgress,
        required isCancelled,
      }) async {
        ran = true;
        return false;
      }).verifyAndUpdate(isCancelled: () => true);

      expect(ran, isFalse);
      expect(gate.asked, isNot(contains(CompanionItem.semanticVectors)));
    });

    test('כשל פריט בגוף: ההודעה מדווחת, והכונן אינו מסומן כלא נקרא', () async {
      final failures = <String>[];
      var unreadable = 0;

      await service(
        _VectorsOnlyGate(),
        ({
          onStatus,
          onDownloadProgress,
          required isCancelled,
        }) async => throw const CompanionItemFailed('אין מקום', 'cause'),
      ).verifyAndUpdate(
        onItemFailed: failures.add,
        onSourceUnreadable: () => unreadable++,
      );

      expect(failures, ['אין מקום']);
      expect(unreadable, 0);
    });

    test('כשל פריט בהצעה: ההודעה מדווחת והגוף אינו רץ', () async {
      final gate = _VectorsOnlyGate()
        ..offerError = const CompanionItemFailed('לא תואם', 'cause');
      final failures = <String>[];
      var ran = false;

      await service(gate, ({
        onStatus,
        onDownloadProgress,
        required isCancelled,
      }) async {
        ran = true;
        return false;
      }).verifyAndUpdate(onItemFailed: failures.add);

      expect(failures, ['לא תואם']);
      expect(ran, isFalse);
    });

    test('כונן שלא נקרא שנזרק מהגוף עצמו מדווח כלא נקרא', () async {
      var unreadable = 0;
      final failures = <String>[];

      await service(
        _VectorsOnlyGate(),
        ({
          onStatus,
          onDownloadProgress,
          required isCancelled,
        }) async => throw const CompanionSourceUnreadable('pulled'),
      ).verifyAndUpdate(
        onSourceUnreadable: () => unreadable++,
        onItemFailed: failures.add,
      );

      expect(unreadable, 1);
      expect(failures, isEmpty);
    });

    test('כשל מקור שהשער מצא גובר על שגיאה שהגוף הפיק', () async {
      final gate = _VectorsOnlyGate()
        ..checkError = const CompanionSourceUnreadable('pulled');
      var unreadable = 0;
      final failures = <String>[];

      await service(
        gate,
        ({
          onStatus,
          onDownloadProgress,
          required isCancelled,
        }) async => throw const CompanionItemFailed('הודעה', 'cause'),
      ).verifyAndUpdate(
        onSourceUnreadable: () => unreadable++,
        onItemFailed: failures.add,
      );

      expect(unreadable, 1);
      expect(failures, isEmpty);
    });

    test('סט שהותקן מדווח כעדכון, ובלעדיו אין הודעה', () async {
      final updates = <String>[];
      CompanionSemanticVectorsRun installing(bool installed) =>
          ({onStatus, onDownloadProgress, required isCancelled}) async =>
              installed;

      await service(
        _VectorsOnlyGate(),
        installing(true),
      ).verifyAndUpdate(onItemUpdated: updates.add);
      await service(
        _VectorsOnlyGate(),
        installing(false),
      ).verifyAndUpdate(onItemUpdated: updates.add);

      expect(updates, [LibraryMessages.mirrorSemanticUpdated]);
    });

    test(
      'שגיאה לא צפויה בגוף אינה מפילה את הריצה ואינה מדווחת למשתמש',
      () async {
        var unreadable = 0;
        final failures = <String>[];

        final changed =
            await service(
              _VectorsOnlyGate(),
              ({
                onStatus,
                onDownloadProgress,
                required isCancelled,
              }) async => throw StateError('bug'),
            ).verifyAndUpdate(
              onSourceUnreadable: () => unreadable++,
              onItemFailed: failures.add,
            );

        expect(changed, isFalse);
        expect(unreadable, 0);
        expect(failures, isEmpty);
      },
    );
  });

  group('חיווט הוקטורים בהרכבה האמיתית', () {
    final mirror = LibraryMirror.parse('/mirror', {
      'formatVersion': 1,
      'repositories': <String, Object?>{},
      'files': <String, Object?>{},
    });

    test('מקור מראה רגיל כולל עדכון וקטורים; בלי וקטורים אין', () {
      expect(
        libraryMirrorUpdateSource(
          mirror,
        ).companions!.hasSemanticVectorsFromMirror,
        isTrue,
      );
      expect(
        libraryMirrorCompanionAssets(
          RecordingDrive(http.Client()),
        ).hasSemanticVectorsFromMirror,
        isFalse,
      );
    });

    test('הוקטורים שהוזרקו להרכבה מחוברים לשירות', () {
      final companions = libraryMirrorCompanionAssets(
        RecordingDrive(http.Client()),
        semanticVectors: (reads, monitor) => _NoVectors(),
      );

      expect(companions.hasSemanticVectorsFromMirror, isTrue);
    });

    test('כבוי בהגדרות: המאגר אינו נוצר ואין הצעה', () async {
      final vectors = SemanticSearchMirrorVectors(
        SemanticMirrorSource(
          mirror: mirror,
          locator: SemanticVectorsReleaseLocator(),
          download: ({
            required url,
            required destPath,
            required resumeIdentity,
            expectedSize,
            expectedSha256,
            onProgress,
            isCancelled,
          }) async {},
        ),
        repository: () => throw StateError('המאגר נוצר'),
        dataEnabled: () => false,
      );

      expect(await vectors.offer(), isNull);
    });
  });

  group('מקור מקומי מאחורי עטיפות', () {
    test('מעטפת מכסת GitHub שומרת על סימון מקור מקומי', () {
      expect(
        isLocalSourceClient(
          GithubRateLimitAwareClient(RecordingDrive(http.Client())),
        ),
        isTrue,
      );
      expect(
        isLocalSourceClient(GithubRateLimitAwareClient(http.Client())),
        isFalse,
      );
    });

    test('התקרה של הקורא אינה חלה על מקור מקומי', () {
      const network = Duration(seconds: 15);

      expect(
        callerTimeout(
          GithubRateLimitAwareClient(RecordingDrive(http.Client())),
          network,
        ),
        greaterThan(const Duration(hours: 1)),
      );
      expect(
        callerTimeout(GithubRateLimitAwareClient(http.Client()), network),
        network,
      );
    });
  });
}
