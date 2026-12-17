import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';

import 'plugin_trust_token_test_support.dart';

const _id = 'org.a';
const _verified = PluginStoreTrust(isVerified: true);
const _ai = PluginStoreTrust(aiTorahContent: true);

final _shaA = testSha('archive-a');
final _shaB = testSha('archive-b');
final _artifactA = PluginArtifact(version: '1.0.0', sha256: _shaA);

String _token({
  String uid = _id,
  String version = '1.0.0',
  String? sha,
  bool verified = true,
  bool ai = false,
  required int iat,
}) => signTestTrustToken(
  uid: uid,
  version: version,
  sha256: sha ?? _shaA,
  isVerified: verified,
  aiTorahContent: ai,
  iat: iat,
);

void main() {
  late List<String> writes;
  PluginTrustStore store([String? stored]) {
    writes = [];
    return PluginTrustStore(
      reader: () => stored,
      writer: (json) async => writes.add(json),
      publicKey: testTrustPublicKey,
    );
  }

  Map<String, PluginInstalledMark> marksOf(PluginTrustStore s) => s.marks;
  const markA = PluginInstalledMark('1.0.0', _verified);

  group('recordInstall', () {
    test('אסימון לוואי שמעיד על הארכיון שהותקן → סימון', () {
      final s = store();
      s.recordInstall(_id, _artifactA, sidecarToken: _token(iat: 5));
      expect(marksOf(s), {_id: markA});
      expect(s.latestIatOf(_id), 5);
      expect(writes, hasLength(1));
    });

    test('ZIP אחר באותו מזהה וגרסה (SHA אחר) → אין סימון', () {
      final s = store();
      s.recordInstall(
        _id,
        PluginArtifact(version: '1.0.0', sha256: _shaB),
        sidecarToken: _token(iat: 5),
      );
      expect(marksOf(s), isEmpty);
      expect(s.tokenOf(_id), isNull);
      // אסימון תקף מעלה את ה-iat האחרון גם כשאינו מעיד על הארכיון.
      expect(s.latestIatOf(_id), 5);
    });

    test('אסימון לגרסה אחרת או למזהה אחר → אין סימון', () {
      final s = store();
      s.recordInstall(
        _id,
        _artifactA,
        sidecarToken: _token(version: '1.0.1', iat: 5),
      );
      expect(marksOf(s), isEmpty);
      s.recordInstall(_id, _artifactA, sidecarToken: _token(uid: 'b', iat: 6));
      expect(marksOf(s), isEmpty);
      expect(s.latestIatOf(_id), 5);
    });

    test('בלי אסימון → ארכיון נרשם, אין סימון', () {
      final s = store();
      s.recordInstall(_id, _artifactA);
      expect(s.artifactOf(_id), _artifactA);
      expect(marksOf(s), isEmpty);
    });

    test('התקנה מחדש מחליפה את הרשומה הקודמת', () {
      final s = store();
      s.recordInstall(_id, _artifactA, sidecarToken: _token(iat: 5));
      s.recordInstall(_id, PluginArtifact(version: '1.0.0', sha256: _shaB));
      expect(marksOf(s), isEmpty);
      expect(s.tokenOf(_id), isNull);
    });

    test('אסימון לוואי ישן מה-iat האחרון → נדחה', () {
      final s = store();
      s.recordInstall(_id, _artifactA, sidecarToken: _token(iat: 10));
      s.recordInstall(
        _id,
        _artifactA,
        sidecarToken: _token(verified: false, iat: 9),
      );
      expect(marksOf(s), isEmpty);
      expect(s.latestIatOf(_id), 10);
    });

    test('אסימון יעד מהחנות נקלט כשהוא מעיד על הארכיון שהותקן', () {
      final s = store();
      s.recordInstall(
        _id,
        _artifactA,
        storeToken: _token(verified: false, ai: true, iat: 3),
      );
      expect(marksOf(s), {_id: const PluginInstalledMark('1.0.0', _ai)});
      s.recordInstall(
        _id,
        PluginArtifact(version: '1.0.0', sha256: _shaB),
        storeToken: _token(iat: 4),
      );
      expect(marksOf(s), isEmpty);
    });

    test('לוואי ויעד יחד → החדש מביניהם', () {
      final s = store();
      s.recordInstall(
        _id,
        _artifactA,
        sidecarToken: _token(verified: false, ai: true, iat: 3),
        storeToken: _token(iat: 4),
      );
      expect(marksOf(s), {_id: markA});
    });
  });

  group('forget', () {
    test('הסרה מוחקת ארכיון ואסימון ושומרת את ה-iat האחרון', () {
      final s = store();
      s.recordInstall(_id, _artifactA, sidecarToken: _token(iat: 7));
      s.forget(_id);
      expect(marksOf(s), isEmpty);
      expect(s.artifactOf(_id), isNull);
      expect(s.latestIatOf(_id), 7);
      // התקנה ידנית אחרת אחרי ההסרה אינה יורשת סימון.
      s.recordInstall(_id, PluginArtifact(version: '1.0.0', sha256: _shaB));
      expect(marksOf(s), isEmpty);
      // ואסימון ישן יותר מזה שכבר נראה אינו מסמן גם את הארכיון המקורי.
      s.recordInstall(_id, _artifactA, sidecarToken: _token(iat: 6));
      expect(marksOf(s), isEmpty);
    });
  });

  group('applyOnlineCheck', () {
    PluginTrustStore installed({int iat = 5}) {
      final s = store();
      s.recordInstall(_id, _artifactA, sidecarToken: _token(iat: iat));
      return s;
    }

    test('אסימון תקף ותואם נשמר', () {
      final s = store()..recordInstall(_id, _artifactA);
      s.applyOnlineCheck(
        checked: {_id},
        present: {_id: PluginStoreTokens(trustToken: _token(iat: 5))},
      );
      expect(marksOf(s), {_id: markA});
    });

    test('ביטול בחנות: אסימון חדש "לא מאומת" מסיר את הסימון', () {
      final s = installed();
      s.applyOnlineCheck(
        checked: {_id},
        present: {
          _id: PluginStoreTokens(trustToken: _token(verified: false, iat: 6)),
        },
      );
      expect(marksOf(s), isEmpty);
    });

    test('אסימון ישן מתשובה שמורה אינו דורס חדש ממנו', () {
      final s = store()..recordInstall(_id, _artifactA);
      s.applyOnlineCheck(
        checked: {_id},
        present: {
          _id: PluginStoreTokens(trustToken: _token(verified: false, iat: 20)),
        },
      );
      expect(marksOf(s), isEmpty);
      final revoked = s.tokenOf(_id);
      s.applyOnlineCheck(
        checked: {_id},
        present: {_id: PluginStoreTokens(trustToken: _token(iat: 10))},
      );
      expect(s.tokenOf(_id), revoked);
      expect(marksOf(s), isEmpty);
      expect(s.latestIatOf(_id), 20);
    });

    test('אסימון תואם אחרי שנראה iat חדש יותר לגרסה אחרת → אין סימון', () {
      final s = installed(iat: 5);
      s.applyOnlineCheck(
        checked: {_id},
        present: {
          _id: PluginStoreTokens(
            trustToken: _token(iat: 5),
            targetTrustToken: _token(version: '2.0.0', sha: _shaB, iat: 8),
          ),
        },
      );
      expect(s.latestIatOf(_id), 8);
      expect(marksOf(s), isEmpty);
    });

    test('התוסף בתשובה בלי אסימון שמיש → האסימון נמחק', () {
      for (final token in [
        null,
        'garbage',
        _token(sha: _shaB, iat: 6),
      ]) {
        final s = installed();
        s.applyOnlineCheck(
          checked: {_id},
          present: {_id: PluginStoreTokens(trustToken: token)},
        );
        expect(marksOf(s), isEmpty, reason: token);
        expect(s.tokenOf(_id), isNull);
        expect(s.isAbsentFromStore(_id), isFalse);
      }
    });

    test('התוסף נעדר מהתשובה → האסימון נמחק והוא מסומן כנעדר', () {
      final s = installed();
      s.applyOnlineCheck(checked: {_id}, present: const {});
      expect(marksOf(s), isEmpty);
      expect(s.isAbsentFromStore(_id), isTrue);
      expect(s.latestIatOf(_id), 5);
    });

    test('נעדר ואז אסימון לוואי ישן → נדחה; חדש ממנו → נקלט', () {
      final s = installed();
      s.applyOnlineCheck(checked: {_id}, present: const {});
      s.recordInstall(_id, _artifactA, sidecarToken: _token(iat: 5));
      expect(marksOf(s), isEmpty);
      s.recordInstall(_id, _artifactA, sidecarToken: _token(iat: 6));
      expect(marksOf(s), {_id: markA});
      expect(s.isAbsentFromStore(_id), isFalse);
    });

    test('נעדר ואז חוזר עם אסימון תואם → הסימון חוזר', () {
      final s = installed();
      s.applyOnlineCheck(checked: {_id}, present: const {});
      s.applyOnlineCheck(
        checked: {_id},
        present: {_id: PluginStoreTokens(trustToken: _token(iat: 5))},
      );
      expect(marksOf(s), {_id: markA});
    });

    test('תוסף שלא נבדק אינו משתנה', () {
      final s = installed();
      writes.clear();
      s.applyOnlineCheck(checked: const {}, present: const {});
      expect(marksOf(s), {_id: markA});
      expect(writes, isEmpty);
    });

    test('התקנה ישנה בלי ארכיון רשום → אין סימון גם עם אסימון', () {
      final s = store();
      s.applyOnlineCheck(
        checked: {_id},
        present: {_id: PluginStoreTokens(trustToken: _token(iat: 5))},
      );
      expect(marksOf(s), isEmpty);
      expect(s.artifactOf(_id), isNull);
      expect(s.latestIatOf(_id), 5);
    });
  });

  group('שמירה וטעינה', () {
    test('נטען מחדש עם אותם סימנים, ואסימון מאומת מחדש', () {
      final s = store();
      s.recordInstall(_id, _artifactA, sidecarToken: _token(ai: true, iat: 5));
      s.applyOnlineCheck(checked: {'org.gone'}, present: const {});
      final reloaded = store(writes.last);
      expect(reloaded.marks, s.marks);
      expect(reloaded.latestIatOf(_id), 5);
      expect(reloaded.isAbsentFromStore('org.gone'), isTrue);
    });

    test('בוליאנים שמורים ואסימון מזויף אינם מסמנים', () {
      final forged = jsonEncode({
        'v': 2,
        'installed': {
          _id: {
            ..._artifactA.toJson(),
            'token': '${_token(iat: 5)}x',
            'isVerified': true,
          },
        },
      });
      expect(store(forged).marks, isEmpty);
      expect(store(forged).artifactOf(_id), _artifactA);
    });

    test('רשומות בפורמט ישן או פגום נקראות כריקות', () {
      for (final raw in [
        '{"org.a":{"isVerified":true,"aiTorahContent":false,"iat":5}}',
        'not json',
        '[]',
        '',
      ]) {
        final s = store(raw);
        expect(s.marks, isEmpty, reason: raw);
        expect(s.artifactOf(_id), isNull);
      }
    });
  });
}
