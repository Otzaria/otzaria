import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_trust_token.dart';
import 'package:pinenacl/ed25519.dart' as ed;

import 'plugin_trust_token_test_support.dart';

// וקטור שהאתר הפיק (src/lib/pluginTrustToken.js) בזרע הבדיקה 1..32.
const _vectorPublicKey = 'ebVWLo/mVPlAeLES6KmLp5AfhTrmlb7X4OORC60ElmQ=';
const _vectorUid = 'org.example.test-plugin';
const _vectorToken =
    'eyJ2IjoxLCJ1aWQiOiJvcmcuZXhhbXBsZS50ZXN0LXBsdWdpbiIsImlzVmVyaWZpZWQiOnRydWUsImFpVG9yYWhDb250ZW50IjpmYWxzZSwiaWF0IjoxNzY2MDAwMDAwfQ'
    '.umWT9emkm74bwbwtJ-s7KfQVG754hTpVN-OCmN_QVQG4I3em0bYUM2VhfcnnZMPYyuIEtTcDTLNj47k3aKOkBA';
const _vectorAiUid = 'org.example.ai-plugin';
const _vectorAiToken =
    'eyJ2IjoxLCJ1aWQiOiJvcmcuZXhhbXBsZS5haS1wbHVnaW4iLCJpc1ZlcmlmaWVkIjpmYWxzZSwiYWlUb3JhaENvbnRlbnQiOnRydWUsImlhdCI6MTcwMDAwMDAwMH0'
    '.DD8_4hbqPLyfE4KlcFAlap1MEqAzpp-EUkCylouAlud8zGJx3QQxccIKbg5WiYmb17K_vwj0aNqs4R2ggnjfBw';

PluginTrustRecord? _verify(String? token, {String uid = 'org.a'}) =>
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

    test('האסימון של האתר מאומת ומפוענח', () {
      expect(
        PluginTrustToken.verify(
          _vectorToken,
          pluginId: _vectorUid,
          publicKey: _vectorPublicKey,
        ),
        const PluginTrustRecord(
          PluginStoreTrust(isVerified: true),
          iat: 1766000000,
        ),
      );
      expect(
        PluginTrustToken.verify(
          _vectorAiToken,
          pluginId: _vectorAiUid,
          publicKey: _vectorPublicKey,
        ),
        const PluginTrustRecord(
          PluginStoreTrust(aiTorahContent: true),
          iat: 1700000000,
        ),
      );
    });

    test('החתימה בטסטים זהה בייט לבייט לחתימת האתר', () {
      expect(
        signTestTrustToken(uid: _vectorUid, isVerified: true, iat: 1766000000),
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
  });

  group('דחייה', () {
    final valid = signTestTrustToken(uid: 'org.a', isVerified: true, iat: 5);

    test('אסימון תקף מתקבל', () {
      expect(
        _verify(valid),
        const PluginTrustRecord(PluginStoreTrust(isVerified: true), iat: 5),
      );
    });

    test('payload ששונה אחרי החתימה', () {
      final signature = valid.split('.')[1];
      final forged = base64Url
          .encode(
            utf8.encode(
              '{"v":1,"uid":"org.a","isVerified":true,'
              '"aiTorahContent":true,"iat":5}',
            ),
          )
          .replaceAll('=', '');
      expect(_verify('$forged.$signature'), isNull);
    });

    test('uid שאינו מזהה המניפסט', () {
      expect(_verify(valid, uid: 'org.b'), isNull);
    });

    test('מפתח אחר', () {
      final otherKey = ed.SigningKey.fromSeed(
        Uint8List.fromList(List<int>.filled(32, 7)),
      );
      expect(
        _verify(signTestTrustToken(uid: 'org.a', iat: 5, key: otherKey)),
        isNull,
      );
    });

    test('גרסה לא מוכרת', () {
      expect(_verify(signTestTrustToken(uid: 'org.a', iat: 5, v: 2)), isNull);
      expect(
        _verify(
          signTestTrustPayload(
            '{"v":"1","uid":"org.a","isVerified":true,'
            '"aiTorahContent":false,"iat":5}',
          ),
        ),
        isNull,
      );
    });

    test('שדות חסרים או מסוג שגוי', () {
      for (final payload in [
        '{"v":1,"uid":"org.a","isVerified":true,"aiTorahContent":false}',
        '{"v":1,"uid":"org.a","isVerified":"true","aiTorahContent":false,"iat":5}',
        '{"v":1,"uid":"org.a","isVerified":true,"aiTorahContent":false,"iat":-1}',
        '{"v":1,"uid":"org.a","isVerified":true,"aiTorahContent":false,"iat":5.5}',
        '[1]',
        'not json',
      ]) {
        expect(_verify(signTestTrustPayload(payload)), isNull, reason: payload);
      }
    });

    test('ארוך מ-1024 תווים', () {
      final longUid = 'org.${'a' * 800}';
      final token = signTestTrustToken(uid: longUid, iat: 5);
      expect(token.length, greaterThan(PluginTrustToken.maxLength));
      expect(_verify(token, uid: longUid), isNull);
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

    Future<PluginTrustRecord?> read(String archive, {String uid = 'org.a'}) =>
        PluginTrustToken.readSidecar(
          archive,
          pluginId: uid,
          publicKey: testTrustPublicKey,
        );

    test('נקרא ליד הארכיון, גם עם BOM ושורה חדשה', () async {
      final archive = '${dir.path}/a-1.0.0.otzplugin';
      final token = signTestTrustToken(uid: 'org.a', isVerified: true, iat: 9);
      await File('$archive.otztrust').writeAsString('﻿$token\r\n');
      expect(
        await read(archive),
        const PluginTrustRecord(PluginStoreTrust(isVerified: true), iat: 9),
      );
    });

    test('אין קובץ, קובץ גדול או אסימון פגום → null', () async {
      final archive = '${dir.path}/a.otzplugin';
      expect(await read(archive), isNull);
      await File('$archive.otztrust').writeAsString('x' * 5000);
      expect(await read(archive), isNull);
      await File('$archive.otztrust').writeAsString('garbage');
      expect(await read(archive), isNull);
    });
  });
}
