import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';

import 'plugin_trust_token_test_support.dart';

const _id = 'org.a';
const _verified = PluginStoreTrust(isVerified: true);
const _ai = PluginStoreTrust(aiTorahContent: true);
const _installPath = '/installed/org.a/.release-original';
const _checked = {_id: (version: '1.0.0', installPath: _installPath)};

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

  const markA = PluginInstalledMark('1.0.0', _verified, _installPath);

  group('recordInstall', () {
    test('אסימון לוואי שמעיד על הארכיון שהותקן → סימון', () async {
      final s = store();
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(iat: 5),
      );
      expect(s.marks, {_id: markA});
      expect(s.latestIatOf(_id), 5);
      expect(writes, hasLength(1));
    });

    test('ZIP אחר באותו מזהה וגרסה (SHA אחר) → אין סימון', () async {
      final s = store();
      await s.recordInstall(
        _id,
        PluginArtifact(version: '1.0.0', sha256: _shaB),
        installPath: _installPath,
        sidecarToken: _token(iat: 5),
      );
      expect(s.marks, isEmpty);
      expect(s.tokenOf(_id), isNull);
      // אסימון תקף מעלה את ה-iat האחרון גם כשאינו מעיד על הארכיון.
      expect(s.latestIatOf(_id), 5);
    });

    test('אסימון לגרסה אחרת או למזהה אחר → אין סימון', () async {
      final s = store();
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(version: '1.0.1', iat: 5),
      );
      expect(s.marks, isEmpty);
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(uid: 'b', iat: 6),
      );
      expect(s.marks, isEmpty);
      expect(s.latestIatOf(_id), 5);
    });

    test('בלי אסימון → ארכיון נרשם, אין סימון', () async {
      final s = store();
      await s.recordInstall(_id, _artifactA, installPath: _installPath);
      expect(s.artifactOf(_id), _artifactA);
      expect(s.marks, isEmpty);
    });

    test('התקנה מחדש מחליפה את הרשומה הקודמת', () async {
      final s = store();
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(iat: 5),
      );
      await s.recordInstall(
        _id,
        PluginArtifact(version: '1.0.0', sha256: _shaB),
        installPath: _installPath,
      );
      expect(s.marks, isEmpty);
      expect(s.tokenOf(_id), isNull);
    });

    test('אסימון לוואי ישן מה-iat האחרון → נדחה', () async {
      final s = store();
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(iat: 10),
      );
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(verified: false, iat: 9),
      );
      expect(s.marks, isEmpty);
      expect(s.latestIatOf(_id), 10);
    });

    test('אסימון יעד מהחנות נקלט כשהוא מעיד על הארכיון שהותקן', () async {
      final s = store();
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        storeToken: _token(verified: false, ai: true, iat: 3),
      );
      expect(s.marks, {
        _id: const PluginInstalledMark('1.0.0', _ai, _installPath),
      });
      await s.recordInstall(
        _id,
        PluginArtifact(version: '1.0.0', sha256: _shaB),
        installPath: _installPath,
        storeToken: _token(iat: 4),
      );
      expect(s.marks, isEmpty);
    });

    test('לוואי ויעד יחד → החדש מביניהם', () async {
      final s = store();
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(verified: false, ai: true, iat: 3),
        storeToken: _token(iat: 4),
      );
      expect(s.marks, {_id: markA});
    });
  });

  group('forget', () {
    test('הסרה מוחקת ארכיון ואסימון ושומרת את ה-iat האחרון', () async {
      final s = store();
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(iat: 7),
      );
      await s.forget(_id);
      expect(s.marks, isEmpty);
      expect(s.artifactOf(_id), isNull);
      expect(s.latestIatOf(_id), 7);
      // התקנה ידנית אחרת אחרי ההסרה אינה יורשת סימון.
      await s.recordInstall(
        _id,
        PluginArtifact(version: '1.0.0', sha256: _shaB),
        installPath: _installPath,
      );
      expect(s.marks, isEmpty);
      // ואסימון ישן יותר מזה שכבר נראה אינו מסמן גם את הארכיון המקורי.
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(iat: 6),
      );
      expect(s.marks, isEmpty);
    });
  });

  group('applyOnlineCheck', () {
    Future<PluginTrustStore> installed({int iat = 5}) async {
      final s = store();
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(iat: iat),
      );
      return s;
    }

    Future<void> check(
      PluginTrustStore s,
      Map<String, PluginStoreTokens> present, {
      Map<String, ({String version, String installPath})> checked = _checked,
    }) => s.applyOnlineCheck(checked: checked, present: present);

    test('אסימון תקף ותואם נשמר', () async {
      final s = store();
      await s.recordInstall(_id, _artifactA, installPath: _installPath);
      await check(s, {_id: PluginStoreTokens(trustToken: _token(iat: 5))});
      expect(s.marks, {_id: markA});
    });

    test('ביטול בחנות: אסימון חדש "לא מאומת" מסיר את הסימון', () async {
      final s = await installed();
      await check(s, {
        _id: PluginStoreTokens(trustToken: _token(verified: false, iat: 6)),
      });
      expect(s.marks, isEmpty);
    });

    test('אסימון ישן מתשובה שמורה אינו דורס חדש ממנו', () async {
      final s = store();
      await s.recordInstall(_id, _artifactA, installPath: _installPath);
      await check(s, {
        _id: PluginStoreTokens(trustToken: _token(verified: false, iat: 20)),
      });
      expect(s.marks, isEmpty);
      final revoked = s.tokenOf(_id);
      await check(s, {_id: PluginStoreTokens(trustToken: _token(iat: 10))});
      expect(s.tokenOf(_id), revoked);
      expect(s.marks, isEmpty);
      expect(s.latestIatOf(_id), 20);
    });

    test('אסימון ישן לארכיון אחר באותה גרסה אינו מוחק אסימון חדש', () async {
      final s = await installed(iat: 20);
      final latest = s.tokenOf(_id);
      await check(s, {
        _id: PluginStoreTokens(trustToken: _token(sha: _shaB, iat: 10)),
      });
      expect(s.tokenOf(_id), latest);
      expect(s.marks, {_id: markA});
      expect(s.latestIatOf(_id), 20);
    });

    test(
      'אסימון תואם אחרי שנראה iat חדש יותר לגרסה אחרת → אין סימון',
      () async {
        final s = await installed(iat: 5);
        await check(s, {
          _id: PluginStoreTokens(
            trustToken: _token(iat: 5),
            targetTrustToken: _token(version: '2.0.0', sha: _shaB, iat: 8),
          ),
        });
        expect(s.latestIatOf(_id), 8);
        expect(s.marks, isEmpty);
      },
    );

    test('התוסף בתשובה בלי אסימון שמיש → האסימון נמחק', () async {
      for (final token in [null, 'garbage', _token(sha: _shaB, iat: 6)]) {
        final s = await installed();
        await check(s, {_id: PluginStoreTokens(trustToken: token)});
        expect(s.marks, isEmpty, reason: token);
        expect(s.tokenOf(_id), isNull);
        expect(s.isAbsentFromStore(_id), isFalse);
      }
    });

    test('התוסף נעדר מהתשובה → האסימון נמחק והוא מסומן כנעדר', () async {
      final s = await installed();
      await check(s, const {});
      expect(s.marks, isEmpty);
      expect(s.isAbsentFromStore(_id), isTrue);
      expect(s.latestIatOf(_id), 5);
    });

    test('נעדר ואז אסימון לוואי ישן → נדחה; חדש ממנו → נקלט', () async {
      final s = await installed();
      await check(s, const {});
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(iat: 5),
      );
      expect(s.marks, isEmpty);
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(iat: 6),
      );
      expect(s.marks, {_id: markA});
      expect(s.isAbsentFromStore(_id), isFalse);
    });

    test('נעדר ואז תשובה שמורה עם אותו iat → נשאר נעדר ובלי סימון', () async {
      final s = await installed();
      await check(s, const {});
      await check(s, {_id: PluginStoreTokens(trustToken: _token(iat: 5))});
      expect(s.marks, isEmpty);
      expect(s.isAbsentFromStore(_id), isTrue);
      expect(s.tokenOf(_id), isNull);
    });

    test('נעדר ואז אסימון יעד באותו iat בעדכון → אין סימון', () async {
      final s = await installed();
      await check(s, const {});
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        storeToken: _token(iat: 5),
      );
      expect(s.marks, isEmpty);
    });

    test('נעדר ואז חוזר עם iat חדש יותר → הסימון חוזר', () async {
      final s = await installed();
      await check(s, const {});
      await check(s, {_id: PluginStoreTokens(trustToken: _token(iat: 6))});
      expect(s.marks, {_id: markA});
      expect(s.isAbsentFromStore(_id), isFalse);
    });

    test('גרסה אחרת הותקנה בזמן הבדיקה → התשובה אינה נוגעת בה', () async {
      final shaV2 = testSha('v2');
      final s = store();
      await s.recordInstall(
        _id,
        PluginArtifact(version: '2.0.0', sha256: shaV2),
        installPath: _installPath,
        sidecarToken: _token(version: '2.0.0', sha: shaV2, iat: 5),
      );
      await check(s, {_id: PluginStoreTokens(trustToken: _token(iat: 5))});
      expect(s.marks, {
        _id: const PluginInstalledMark('2.0.0', _verified, _installPath),
      });
      await check(s, const {});
      expect(s.marks, {
        _id: const PluginInstalledMark('2.0.0', _verified, _installPath),
      });
      expect(s.isAbsentFromStore(_id), isFalse);
    });

    test('החלפה באותה גרסה אינה מקבלת תשובה להתקנה הישנה', () async {
      final s = await installed();
      const replacementPath = '/installed/org.a/.release-replacement';
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: replacementPath,
        sidecarToken: _token(iat: 6),
      );
      await check(s, const {});
      expect(s.marks, {
        _id: const PluginInstalledMark('1.0.0', _verified, replacementPath),
      });
      expect(s.isAbsentFromStore(_id), isFalse);
    });

    test('תוסף שלא נבדק אינו משתנה', () async {
      final s = await installed();
      writes.clear();
      await check(s, const {}, checked: const {});
      expect(s.marks, {_id: markA});
      expect(writes, isEmpty);
    });

    test('התקנה ישנה בלי ארכיון רשום → אין סימון גם עם אסימון', () async {
      final s = store();
      await check(s, {_id: PluginStoreTokens(trustToken: _token(iat: 5))});
      expect(s.marks, isEmpty);
      expect(s.artifactOf(_id), isNull);
      expect(s.latestIatOf(_id), 5);
    });

    test('התקנה בלי ארכיון רשום מוחזרת להשוואה מול ארכיון החנות', () async {
      final s = store();
      final unrecorded = await s.applyOnlineCheck(
        checked: _checked,
        present: {_id: PluginStoreTokens(trustToken: _token(iat: 5))},
      );
      final install = unrecorded.single;
      expect(install.pluginId, _id);
      expect(install.installPath, _installPath);
      expect(install.claim.artifact, _artifactA);

      await s.recordInstall(
        _id,
        _artifactA,
        installPath: install.installPath,
        storeToken: install.token,
      );
      expect(s.marks, {_id: markA});
    });

    test(
      'בלי ארכיון רשום: אין השוואה בלי סימון, לגרסה אחרת או בלי אסימון',
      () async {
        for (final token in [
          _token(verified: false, iat: 5),
          _token(version: '2.0.0', iat: 5),
          null,
        ]) {
          final unrecorded = await store().applyOnlineCheck(
            checked: _checked,
            present: {_id: PluginStoreTokens(trustToken: token)},
          );
          expect(unrecorded, isEmpty);
        }
      },
    );

    test(
      'התקנה שנמצאה שונה מהארכיון אינה מושווית שוב, גם אחרי טעינה',
      () async {
        final present = {_id: PluginStoreTokens(trustToken: _token(iat: 5))};
        final s = store();
        final unrecorded = await s.applyOnlineCheck(
          checked: _checked,
          present: present,
        );
        await s.recordMismatch(unrecorded.single);
        expect(s.marks, isEmpty);

        final reloaded = store(writes.last);
        expect(
          await reloaded.applyOnlineCheck(checked: _checked, present: present),
          isEmpty,
        );
        expect(
          await reloaded.applyOnlineCheck(
            checked: const {_id: (version: '1.0.0', installPath: '/other')},
            present: present,
          ),
          hasLength(1),
        );
      },
    );
  });

  group('שמירה וטעינה', () {
    test('נטען מחדש עם אותם סימנים, ואסימון מאומת מחדש', () async {
      final s = store();
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(ai: true, iat: 5),
      );
      await s.applyOnlineCheck(
        checked: const {'org.gone': (version: '1.0.0', installPath: '/gone')},
        present: const {},
      );
      final reloaded = store(writes.last);
      expect(reloaded.marks, isEmpty, reason: 'עד שהטעינה מסתיימת');
      expect(await reloaded.load(), isTrue);
      expect(reloaded.marks, s.marks);
      expect(reloaded.latestIatOf(_id), 5);
      expect(reloaded.isAbsentFromStore('org.gone'), isTrue);
    });

    test('הטעינה מודיעה על השינוי כשיש רשומות', () async {
      final s = store();
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(iat: 5),
      );
      final reloaded = store(writes.last);
      final notified = reloaded.changes.first;
      await reloaded.load();
      await notified;
      expect(reloaded.marks, {_id: markA});
    });

    test('האימות בטעינה רץ דרך המאמת שהוזרק, פעם אחת', () async {
      final s = store();
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(iat: 5),
      );
      final raw = writes.last;
      var calls = 0;
      final reloaded = PluginTrustStore(
        reader: () => raw,
        writer: (_) async {},
        publicKey: testTrustPublicKey,
        verifier: (tokens, key) async {
          calls++;
          return PluginTrustStore.verifyInline(tokens, key);
        },
      );
      await Future.wait([reloaded.load(), reloaded.load()]);
      expect(calls, 1);
      expect(reloaded.marks, {_id: markA});
    });

    test('הגדרות שאינן זמינות → לא נטען ולא נשמר, ונטען אחר כך', () async {
      final s = store();
      await s.recordInstall(
        _id,
        _artifactA,
        installPath: _installPath,
        sidecarToken: _token(iat: 9),
      );
      final raw = writes.last;
      var available = false;
      final saved = <String>[];
      final late = PluginTrustStore(
        reader: () => available ? raw : throw StateError('not ready'),
        writer: (json) async => saved.add(json),
        publicKey: testTrustPublicKey,
      );
      expect(await late.load(), isFalse);
      await late.forget('org.other');
      await late.recordInstall(
        'org.other',
        _artifactA,
        installPath: _installPath,
      );
      expect(saved, isEmpty);

      available = true;
      expect(await late.load(), isTrue);
      expect(late.latestIatOf(_id), 9);
      expect(late.marks, {_id: markA});
    });

    test('בוליאנים שמורים ואסימון מזויף אינם מסמנים', () async {
      final forged = jsonEncode({
        'v': 2,
        'installed': {
          _id: {
            ..._artifactA.toJson(),
            'installPath': _installPath,
            'token': '${_token(iat: 5)}x',
            'isVerified': true,
          },
        },
      });
      final s = store(forged);
      await s.load();
      expect(s.marks, isEmpty);
      expect(s.artifactOf(_id), _artifactA);
    });

    test(
      'רשומה בלי נתיב התקנה מאבדת את הסימון ושומרת את קדימות האסימון',
      () async {
        final s = store(
          jsonEncode({
            'v': 2,
            'installed': {
              _id: {..._artifactA.toJson(), 'token': _token(iat: 5)},
            },
            'latestIat': {_id: 5},
          }),
        );
        expect(await s.load(), isTrue);
        expect(s.marks, isEmpty);
        expect(s.latestIatOf(_id), 5);
      },
    );

    test('רשומות בפורמט ישן או פגום נקראות כריקות', () async {
      for (final raw in [
        '{"org.a":{"isVerified":true,"aiTorahContent":false,"iat":5}}',
        'not json',
        '[]',
        '',
      ]) {
        final s = store(raw);
        expect(await s.load(), isTrue);
        expect(s.marks, isEmpty, reason: raw);
        expect(s.artifactOf(_id), isNull);
      }
    });
  });
}
