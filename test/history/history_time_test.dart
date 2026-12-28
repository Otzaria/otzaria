import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/history/view/history_time.dart';

void main() {
  // יום שישי.
  final now = DateTime(2026, 12, 25, 12);
  String? label(DateTime? time) => historyTimeLabel(time, now: now);

  test('היום ואתמול — שעה', () {
    expect(label(DateTime(2026, 12, 25, 7, 5)), '07:05');
    expect(label(DateTime(2026, 12, 24, 23, 59)), '23:59');
  });

  test('השבוע האחרון — יום בשבוע', () {
    expect(label(DateTime(2026, 12, 20, 9)), 'יום א׳');
    expect(label(DateTime(2026, 12, 19, 9)), 'שבת');
  });

  test('ישן יותר — תאריך; בלי מועד — ללא תווית', () {
    expect(label(DateTime(2026, 12, 18, 9)), '18.12.26');
    expect(label(null), isNull);
  });
}
