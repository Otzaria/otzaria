import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_trust_token.dart';
import 'package:pinenacl/ed25519.dart' as ed;

import 'plugin_trust_token_test_support.dart';

// וקטור v2 שהאתר הפיק בזרע הבדיקה 1..32 (trust-token-vector-v2.json).
const _vectorPublicKey = 'ebVWLo/mVPlAeLES6KmLp5AfhTrmlb7X4OORC60ElmQ=';
const _vectorUid = 'com.example.vector';
const _vectorVersion = '1.2.0';
const _vectorArchive = 'otzaria trust vector archive v2\n';
const _vectorSha =
    '232ab389e58342b612da22a14ff53f30bcc2c21da9bb7dd13f42c9174f222787';
const _vectorToken =
    'eyJ2IjoyLCJ1aWQiOiJjb20uZXhhbXBsZS52ZWN0b3IiLCJ2ZXJzaW9uIjoiMS4yLjAiLCJzaGEyNTYiOiIyMzJhYjM4OWU1ODM0MmI2MTJkYTIyYTE0ZmY1M2YzMGJjYzJjMjFkYTliYjdkZDEzZjQyYzkxNzRmMjIyNzg3IiwiaXNWZXJpZmllZCI6dHJ1ZSwiYWlUb3JhaENvbnRlbnQiOmZhbHNlLCJpYXQiOjE3NjU5MDAwMDB9'
    '.BhI_ZIgrkefdKTS66T1Xt2a5NwkXWuhV6-aHp1YX4ZqSy-0mRsc5C9UYaNsBfksDbiEUlNAG5_nERuGA2DdaAw';
// אסימון v1 שהאתר הפיק באותו זרע; לקוח v2 דוחה אותו.
const _v1Token =
    'eyJ2IjoxLCJ1aWQiOiJvcmcuZXhhbXBsZS50ZXN0LXBsdWdpbiIsImlzVmVyaWZpZWQiOnRydWUsImFpVG9yYWhDb250ZW50IjpmYWxzZSwiaWF0IjoxNzY2MDAwMDAwfQ'
    '.umWT9emkm74bwbwtJ-s7KfQVG754hTpVN-OCmN_QVQG4I3em0bYUM2VhfcnnZMPYyuIEtTcDTLNj47k3aKOkBA';

final _sha = testSha('a');

PluginTrustClaim? _verify(String? token, {String uid = 'org.a'}) =>
    PluginTrustToken.verify(
      token,
      pluginId: uid,
      publicKey: testTrustPublicKey,
    );

void main() {
  group('וקטור האתר', () {
    test('זרע הבדיקה של האתר זהה לזה של הטסטים', () {
      expect(testTrustPublicKey, _vectorPublicKey);
    });

    test('ה-SHA-256 שבווקטור הוא של בתי הארכיון', () {
      expect(
        sha256.convert(utf8.encode(_vectorArchive)).toString(),
        _vectorSha,
      );
    });

    test('האסימון של האתר מאומת ומפוענח', () {
      expect(
        PluginTrustToken.verify(
          _vectorToken,
          pluginId: _vectorUid,
          publicKey: _vectorPublicKey,
        ),
        const PluginTrustClaim(
          uid: _vectorUid,
          artifact: PluginArtifact(
            version: _vectorVersion,
            sha256: _vectorSha,
          ),
          trust: PluginStoreTrust(isVerified: true),
          iat: 1765900000,
        ),
      );
    });

    test('החתימה בטסטים זהה בייט לבייט לחתימת האתר', () {
      expect(
        signTestTrustToken(
          uid: _vectorUid,
          version: _vectorVersion,
          sha256: _vectorSha,
          isVerified: true,
          iat: 1765900000,
        ),
        _vectorToken,
      );
    });

    test('המפתח המוצמד אינו מפתח הבדיקה', () {
      expect(
        PluginTrustToken.verify(_vectorToken, pluginId: _vectorUid),
        isNull,
      );
      expect(base64.decode(PluginTrustToken.pinnedPublicKey).length, 32);
    });

    test('אסימון v1 נדחה', () {
      expect(
        PluginTrustToken.verify(
          _v1Token,
          pluginId: 'org.example.test-plugin',
          publicKey: _vectorPublicKey,
        ),
        isNull,
      );
    });
  });

  group('דחייה', () {
    final valid = signTestTrustToken(
      uid: 'org.a',
      sha256: _sha,
      isVerified: true,
      iat: 5,
    );

    test('אסימון תקף מתקבל', () {
      expect(
        _verify(valid),
        PluginTrustClaim(
          uid: 'org.a',
          artifact: PluginArtifact(version: '1.0.0', sha256: _sha),
          trust: const PluginStoreTrust(isVerified: true),
          iat: 5,
        ),
      );
    });

    test('payload ששונה אחרי החתימה', () {
      final signature = valid.split('.')[1];
      for (final tampered in [
        '{"v":2,"uid":"org.a","version":"1.0.0","sha256":"$_sha",'
            '"isVerified":true,"aiTorahContent":true,"iat":5}',
        '{"v":2,"uid":"org.a","version":"1.0.1","sha256":"$_sha",'
            '"isVerified":true,"aiTorahContent":false,"iat":5}',
        '{"v":2,"uid":"org.a","version":"1.0.0","sha256":"${testSha('b')}",'
            '"isVerified":true,"aiTorahContent":false,"iat":5}',
      ]) {
        final forged = base64Url
            .encode(utf8.encode(tampered))
            .replaceAll('=', '');
        expect(_verify('$forged.$signature'), isNull, reason: tampered);
      }
    });

    test('uid שאינו מזהה המניפסט', () {
      expect(_verify(valid, uid: 'org.b'), isNull);
    });

    test('מפתח אחר', () {
      final otherKey = ed.SigningKey.fromSeed(
        Uint8List.fromList(List<int>.filled(32, 7)),
      );
      expect(
        _verify(
          signTestTrustToken(uid: 'org.a', sha256: _sha, iat: 5, key: otherKey),
        ),
        isNull,
      );
    });

    test('גרסת אסימון אחרת', () {
      for (final v in [1, 3]) {
        expect(
          _verify(signTestTrustToken(uid: 'org.a', sha256: _sha, iat: 5, v: v)),
          isNull,
        );
      }
      expect(
        _verify(
          signTestTrustPayload(
            '{"v":"2","uid":"org.a","version":"1.0.0","sha256":"$_sha",'
            '"isVerified":true,"aiTorahContent":false,"iat":5}',
          ),
        ),
        isNull,
      );
    });

    test('שדות חסרים או מסוג שגוי', () {
      String payload({
        Object? version = '"1.0.0"',
        Object? sha = '"SHA"',
        Object? verified = 'true',
        Object? iat = '5',
      }) =>
          '{"v":2,"uid":"org.a","version":$version,"sha256":$sha,'
                  '"isVerified":$verified,"aiTorahContent":false,"iat":$iat}'
              .replaceFirst('SHA', _sha);
      for (final p in [
        payload(version: 'null'),
        payload(version: '""'),
        payload(version: '1'),
        payload(sha: 'null'),
        payload(sha: '"${_sha.toUpperCase()}"'),
        payload(sha: '"${_sha.substring(1)}"'),
        payload(verified: '"true"'),
        payload(iat: '-1'),
        payload(iat: '5.5'),
        '{"v":2,"uid":"org.a","version":"1.0.0","isVerified":true,'
            '"aiTorahContent":false,"iat":5}',
        '[1]',
        'not json',
      ]) {
        expect(_verify(signTestTrustPayload(p)), isNull, reason: p);
      }
    });

    test('ארוך מ-1024 תווים', () {
      final longVersion = '1.0.0-${'a' * 700}';
      final token = signTestTrustToken(
        uid: 'org.a',
        version: longVersion,
        sha256: _sha,
        iat: 5,
      );
      expect(token.length, greaterThan(PluginTrustToken.maxLength));
      expect(_verify(token), isNull);
    });

    test('base64 עם ריפוד, base64 רגיל ומבנה שבור', () {
      final [payload, signature] = valid.split('.');
      final paddedSignature = base64Url.encode(
        base64Url.decode(base64Url.normalize(signature)),
      );
      expect(paddedSignature, endsWith('='));
      expect(_verify('$payload.$paddedSignature'), isNull);
      expect(
        _verify('$payload.${signature.replaceAll('-', '+')}x'),
        isNull,
      );
      expect(_verify(payload), isNull);
      expect(_verify('$valid.extra'), isNull);
      expect(_verify(''), isNull);
      expect(_verify(null), isNull);
    });
  });

  group('קובץ לוואי', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('otztrust'));
    tearDown(() => dir.delete(recursive: true));

    test('נקרא ליד הארכיון, גם עם BOM ושורה חדשה', () async {
      final archive = '${dir.path}/a-1.0.0.otzplugin';
      final token = signTestTrustToken(uid: 'org.a', sha256: _sha, iat: 9);
      await File('$archive.otztrust').writeAsString('﻿$token\r\n');
      expect(await PluginTrustToken.readSidecar(archive), token);
    });

    test('אין קובץ, קובץ גדול או ריק → null', () async {
      final archive = '${dir.path}/a.otzplugin';
      expect(await PluginTrustToken.readSidecar(archive), isNull);
      await File('$archive.otztrust').writeAsString('x' * 5000);
      expect(await PluginTrustToken.readSidecar(archive), isNull);
      await File('$archive.otztrust').writeAsString(' \n');
      expect(await PluginTrustToken.readSidecar(archive), isNull);
    });
  });
}
