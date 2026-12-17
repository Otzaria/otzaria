import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';

void main() {
  group('PluginStoreTrust.mark', () {
    test('מאומת → ירוק, גם כשהתוכן נכתב בבינה מלאכותית', () {
      expect(
        const PluginStoreTrust(isVerified: true).mark,
        PluginTrustMark.verified,
      );
      expect(
        const PluginStoreTrust(isVerified: true, aiTorahContent: true).mark,
        PluginTrustMark.verified,
      );
    });

    test('תוכן תורני מבינה מלאכותית ולא מאומת → אדום', () {
      expect(
        const PluginStoreTrust(aiTorahContent: true).mark,
        PluginTrustMark.aiUnverified,
      );
    });

    test('בלי סימון → אין נקודה', () {
      expect(const PluginStoreTrust().mark, PluginTrustMark.none);
    });
  });

  test('fromJson מקבל רק true מפורש', () {
    for (final value in <Object?>['true', 1, null, 'yes', false]) {
      final trust = PluginStoreTrust.fromJson({
        'isVerified': value,
        'aiTorahContent': value,
      });
      expect(trust.isDefault, isTrue, reason: '$value');
    }
    expect(PluginStoreTrust.fromJson('not a map').isDefault, isTrue);
  });

  group('רשומות האמון השמורות', () {
    test('נשמרות ונקראות בחזרה, כולל רשומת "לא מאומת" עם iat', () {
      final records = {
        'org.a': const PluginTrustRecord(
          PluginStoreTrust(isVerified: true),
          iat: 10,
        ),
        'org.b': const PluginTrustRecord(
          PluginStoreTrust(aiTorahContent: true),
          iat: 20,
        ),
        'org.c': const PluginTrustRecord(PluginStoreTrust(), iat: 30),
      };
      expect(
        decodePluginTrustRecords(encodePluginTrustRecords(records)),
        records,
      );
    });

    test('רשומה ישנה בלי iat נקראת כ-iat 0', () {
      expect(decodePluginTrustRecords('{"org.a": {"isVerified": true}}'), {
        'org.a': const PluginTrustRecord(
          PluginStoreTrust(isVerified: true),
          iat: 0,
        ),
      });
    });

    test('קלט פגום נקרא כמפה ריקה', () {
      for (final raw in [
        null,
        '',
        'not json',
        '[]',
        '{"": {"isVerified": true}}',
        '{"org.a": 5}',
      ]) {
        expect(decodePluginTrustRecords(raw), isEmpty, reason: '$raw');
      }
    });
  });
}
