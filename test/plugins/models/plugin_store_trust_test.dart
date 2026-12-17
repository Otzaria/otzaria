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

  group('מפת האמון השמורה', () {
    test('נשמרת ונקראת בחזרה, בלי רשומות ברירת מחדל', () {
      final encoded = encodePluginTrustMap({
        'org.a': const PluginStoreTrust(isVerified: true),
        'org.b': const PluginStoreTrust(aiTorahContent: true),
        'org.c': const PluginStoreTrust(),
      });
      expect(decodePluginTrustMap(encoded), {
        'org.a': const PluginStoreTrust(isVerified: true),
        'org.b': const PluginStoreTrust(aiTorahContent: true),
      });
    });

    test('קלט פגום נקרא כמפה ריקה', () {
      for (final raw in [
        null,
        '',
        'not json',
        '[]',
        '{"": {"isVerified": true}}',
      ]) {
        expect(decodePluginTrustMap(raw), isEmpty, reason: '$raw');
      }
    });
  });
}
