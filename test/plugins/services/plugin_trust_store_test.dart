import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';

const _verified = PluginStoreTrust(isVerified: true);
const _ai = PluginStoreTrust(aiTorahContent: true);

void main() {
  late List<String> writes;
  PluginTrustStore store([Map<String, PluginTrustRecord>? stored]) {
    writes = [];
    return PluginTrustStore(
      reader: () => stored == null ? null : encodePluginTrustRecords(stored),
      writer: (json) async => writes.add(json),
    );
  }

  group('offer (אסימון מקובץ לוואי)', () {
    test('נשמר כשאין רשומה', () {
      final s = store();
      expect(
        s.offer('org.a', const PluginTrustRecord(_verified, iat: 5)),
        isTrue,
      );
      expect(s.marks, {'org.a': _verified});
      expect(decodePluginTrustRecords(writes.single), s.records);
    });

    test('ה-iat הגבוה גובר; ישן או שווה נדחים', () {
      final s = store({'org.a': const PluginTrustRecord(_ai, iat: 10)});
      expect(
        s.offer('org.a', const PluginTrustRecord(_verified, iat: 9)),
        isFalse,
      );
      expect(
        s.offer('org.a', const PluginTrustRecord(_verified, iat: 10)),
        isFalse,
      );
      expect(s.marks, {'org.a': _ai});
      expect(writes, isEmpty);
      expect(
        s.offer('org.a', const PluginTrustRecord(_verified, iat: 11)),
        isTrue,
      );
      expect(s.marks, {'org.a': _verified});
    });

    test('אסימון "לא מאומת" חדש מבטל סימון ישן', () {
      final s = store({'org.a': const PluginTrustRecord(_verified, iat: 10)});
      s.offer('org.a', const PluginTrustRecord(PluginStoreTrust(), iat: 20));
      expect(s.marks, isEmpty);
      expect(s.records['org.a']!.iat, 20);
    });
  });

  group('applyOnlineCheck', () {
    test('קובע לתוספים שנבדקו גם מול iat גבוה יותר, ולא נוגע באחרים', () {
      final s = store({
        'org.a': const PluginTrustRecord(_verified, iat: 900),
        'org.b': const PluginTrustRecord(_ai, iat: 1),
      });
      s.applyOnlineCheck({
        'org.a': const PluginTrustRecord(PluginStoreTrust(), iat: 100),
      });
      expect(s.marks, {'org.b': _ai});
      expect(s.records['org.a']!.iat, 100);
    });

    test('בלי שינוי אין כתיבה ואין הודעה', () async {
      final s = store({'org.a': const PluginTrustRecord(_verified, iat: 1)});
      var notified = 0;
      final sub = s.changes.listen((_) => notified++);
      addTearDown(sub.cancel);
      s.applyOnlineCheck({'org.a': const PluginTrustRecord(_verified, iat: 1)});
      await pumpEventQueue();
      expect(writes, isEmpty);
      expect(notified, 0);
    });
  });

  test('הקריאה מההגדרות עצלה', () {
    var reads = 0;
    final s = PluginTrustStore(
      reader: () {
        reads++;
        return null;
      },
      writer: (_) async {},
    );
    expect(reads, 0);
    s.records;
    s.marks;
    expect(reads, 1);
  });
}
