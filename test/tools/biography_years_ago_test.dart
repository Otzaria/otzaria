import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';

void main() {
  final now = DateTime(2026, 12, 7);
  String? ago(String gregorian) =>
      LifeEvent(gregorian: gregorian).yearsAgo(now);

  test('לפני כמה שנים, בניסוח עברי לפי המספר', () {
    expect(ago('1488'), 'לפני כ-538 שנה');
    expect(ago('2016'), 'לפני כ-10 שנים');
    expect(ago('2024'), 'לפני כשנתיים');
    expect(ago('2025'), 'לפני כשנה');
  });

  test('אין שנה 0: מ-1 לפנה"ס עד 2026 עברו 2026 שנה', () {
    expect(ago('-1'), 'לפני כ-2026 שנה');
  });

  test('שנה לא מוכרת, עתידית או שנה זו — בלי ניסוח', () {
    expect(ago('2026'), isNull);
    expect(ago('2030'), isNull);
    expect(ago('1135/1138'), isNull);
    // שנה שנויה במחלוקת אינה מוצגת כעובדה (#8012).
    expect(ago('1316 (או: 1306)'), isNull);
    expect(ago('0'), isNull);
    expect(const LifeEvent(hebrew: 'ה\'רמ"ח').yearsAgo(now), isNull);
  });
}
