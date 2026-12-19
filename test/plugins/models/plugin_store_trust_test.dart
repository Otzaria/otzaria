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

  group('PluginArtifact.fromJson', () {
    const sha =
        '232ab389e58342b612da22a14ff53f30bcc2c21da9bb7dd13f42c9174f222787';

    test('גרסה ו-SHA-256 תקינים', () {
      expect(
        PluginArtifact.fromJson({'version': '1.0.0', 'sha256': sha}),
        const PluginArtifact(version: '1.0.0', sha256: sha),
      );
    });

    test('קלט פגום → null', () {
      for (final json in <Object?>[
        null,
        'x',
        {'version': '1.0.0'},
        {'version': '', 'sha256': sha},
        {'version': '1.0.0', 'sha256': sha.toUpperCase()},
        {'version': '1.0.0', 'sha256': sha.substring(2)},
      ]) {
        expect(PluginArtifact.fromJson(json), isNull, reason: '$json');
      }
    });
  });
}
