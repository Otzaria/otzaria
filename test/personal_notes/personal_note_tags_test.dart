import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';

Map<String, dynamic> taggedNoteJson([List<String>? tags]) => {
  'id': 'tagged-note',
  'bookId': 'ספר בדיקה',
  'lineNumber': 2,
  'lastKnownLineNumber': null,
  'status': 'located',
  'content': 'תוכן ההערה',
  'contentPlain': 'תוכן ההערה',
  'contentFormat': 'plain',
  'createdAt': '2026-01-01T00:00:00.000',
  'updatedAt': '2026-01-02T00:00:00.000',
  'tags': ?tags,
};

void main() {
  test('תגיות עוברות JSON עם רווחים אחידים וללא כפילויות', () {
    final note = PersonalNote.fromJson(
      taggedNoteJson([
        '  הלכה  ',
        'הלכה',
        'לימוד   יומי',
        'Topic',
        'topic',
        '',
        'נושא, משנה',
      ]),
    );

    expect(note.toJson()['tags'], [
      'הלכה',
      'לימוד יומי',
      'Topic',
      'נושא, משנה',
    ]);
  });

  test('הערה ישנה ללא שדה תגיות נטענת עם רשימה ריקה', () {
    expect(PersonalNote.fromJson(taggedNoteJson()).toJson()['tags'], isEmpty);
  });

  test('שכפול ושינוי מיקום משמרים את תגיות ההערה', () {
    final note = PersonalNote.fromJson(taggedNoteJson(['הלכה', 'לימוד']));
    final copy = note.copyWith(id: 'copy', lineNumber: 5);

    expect(copy.toJson()['tags'], ['הלכה', 'לימוד']);
    expect(copy.content, note.content);
    expect(copy.lineNumber, 5);
  });

  test('החלפת תגיות היא שינוי בערך ההערה', () {
    final first = PersonalNote.fromJson(taggedNoteJson(['הלכה']));
    final second = PersonalNote.fromJson(taggedNoteJson(['אגדה']));

    expect(first, isNot(second));
  });

  test('copyWith מאפשר הסרה מפורשת ומבודד את הרשימה מהקלט', () {
    final source = [' הלכה ', 'לימוד'];
    final note = PersonalNote.fromJson(taggedNoteJson()).copyWith(tags: source);
    source.clear();
    expect(note.tags, ['הלכה', 'לימוד']);
    expect(() => note.tags.add('אחר'), throwsUnsupportedError);
    expect(note.copyWith(tags: []).tags, isEmpty);
  });

  test('מפתח תגית מאחד אותיות לועזיות ורווחים בלי לשנות את התצוגה', () {
    expect(personalNoteTagKey('  Daily   Study '), 'daily study');
    expect(normalizePersonalNoteTags(['Daily Study', 'daily study']), [
      'Daily Study',
    ]);
  });
}
