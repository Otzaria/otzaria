import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/commentators_tab_screen.dart';

/// רשימת שורות שסופרת כמה שורות נקראו.
class _CountingLines extends ListBase<String> {
  _CountingLines(this._lines);

  final List<String> _lines;
  int reads = 0;

  @override
  int get length => _lines.length;

  @override
  set length(int value) => throw UnsupportedError('read only');

  @override
  String operator [](int index) {
    reads++;
    return _lines[index];
  }

  @override
  void operator []=(int index, String value) =>
      throw UnsupportedError('read only');
}

void main() {
  test(
    'קטע של שורה אחת עד סוף הפרק: בלי תגיות, שורה לכל שורת מקור (#7094)',
    () {
      final content = ['<b>א</b>  ב', '', 'ג <i>ד</i>'];
      expect(sectionFullText(content, 0, 2), 'א ב\nג ד');
      expect(sectionFullText(content, 2, 99), 'ג ד');
    },
  );

  test('קטע ארוך נחתך אחרי maxChars, בגבול מילה (#7094)', () {
    final content = [List.filled(100, 'מילה').join(' ')];
    final text = sectionFullText(content, 0, 0, maxChars: 50);
    expect(text.endsWith('…'), isTrue);
    expect(text.length, lessThanOrEqualTo(51));
    expect(text.substring(0, text.length - 1).endsWith('מילה'), isTrue);
    // בדיוק maxChars ואחריו עוד שורה — עדיין נחתך.
    expect(sectionFullText(['אבגדה', 'ו'], 0, 1, maxChars: 5), 'אבגדה…');
  });

  test('קטע של אלפי שורות לא קורא שורות אחרי החיתוך (#7094)', () {
    // עץ הקטעים נבנה מחדש בכל ריענון; קטע אחרון שנמשך עד סוף ספר גדול
    // לא יכול לנקות את כל השורות בכל בנייה.
    final lines = _CountingLines(
      List.generate(20000, (i) => '<b>שורה $i</b> ${'מילה ' * 30}'),
    );
    final text = sectionFullText(lines, 0, lines.length - 1);
    expect(text.endsWith('…'), isTrue);
    expect(text.length, lessThanOrEqualTo(2001));
    expect(lines.reads, lessThan(100));
  });
}
