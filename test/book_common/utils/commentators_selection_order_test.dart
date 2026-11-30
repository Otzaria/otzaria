import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/utils/commentator_group_builder.dart';

void main() {
  final groups = [
    CommentatorGroup(title: 'חז"ל', commentators: ['חז"ל']),
    CommentatorGroup(title: 'ראשונים', commentators: ['רש"י', 'רמב"ן']),
    CommentatorGroup(title: 'אחרונים', commentators: ['מהרש"א']),
  ];

  test('מיון הבחירה משתמש בסדר קבוצות הדורות הקיימות', () {
    expect(
      sortSelectedCommentatorsByEra(
        ['מהרש"א', 'רמב"ן', 'חז"ל', 'רש"י'],
        groups,
      ),
      ['חז"ל', 'רש"י', 'רמב"ן', 'מהרש"א'],
    );
  });

  test('המיון שומר על חברי הבחירה ואינו מוסיף מפרש מהמטא־נתונים', () {
    final selected = ['מהרש"א', 'רש"י'];
    final sorted = sortSelectedCommentatorsByEra(selected, groups);
    expect(sorted, ['רש"י', 'מהרש"א']);
    expect(selected, ['מהרש"א', 'רש"י']);
    expect(groups[1].commentators, ['רש"י', 'רמב"ן']);
  });

  test('מפרשים לא מסווגים נשמרים בסוף בסדר הבחירה שלהם', () {
    expect(
      sortSelectedCommentatorsByEra(
        ['לא מסווג ב', 'מהרש"א', 'לא מסווג א', 'רש"י'],
        groups,
      ),
      ['רש"י', 'מהרש"א', 'לא מסווג ב', 'לא מסווג א'],
    );
  });

  test('כפילויות בבחירה אינן נמחקות ואינן משנות חברות', () {
    expect(
      sortSelectedCommentatorsByEra(
        ['לא מסווג', 'מהרש"א', 'רש"י', 'מהרש"א', 'לא מסווג'],
        groups,
      ),
      ['רש"י', 'מהרש"א', 'מהרש"א', 'לא מסווג', 'לא מסווג'],
    );
  });

  test('בחירה ריקה מפורשת נשארת ריקה', () {
    expect(sortSelectedCommentatorsByEra([], groups), isEmpty);
  });

  test('בהעדר קבוצות נשמר סדר הבחירה', () {
    expect(
      sortSelectedCommentatorsByEra(['ב', 'א'], const []),
      ['ב', 'א'],
    );
  });

  test('מפרש כפול במטא־נתונים משתמש במיקום הראשון', () {
    expect(
      sortSelectedCommentatorsByEra(
        ['ג', 'ב', 'א'],
        [
          CommentatorGroup(title: 'מוקדם', commentators: ['א', 'ב']),
          CommentatorGroup(title: 'מאוחר', commentators: ['ג', 'א']),
        ],
      ),
      ['א', 'ב', 'ג'],
    );
  });

  test('קדימות הבסיס וההערות הצמודות נשמרות לפי בונה הקבוצות', () {
    final orderedGroups = buildCommentatorGroups(
      {
        'ראשונים': ['רמב"ן', 'רש"י'],
        'מפרשים נוספים': ['הערות על רש"י'],
      },
      ['רמב"ן', 'רש"י', 'הערות על רש"י'],
      baseCommentators: ['רש"י'],
    );
    expect(
      sortSelectedCommentatorsByEra(
        ['רמב"ן', 'הערות על רש"י', 'רש"י'],
        orderedGroups,
      ),
      ['רש"י', 'הערות על רש"י', 'רמב"ן'],
    );
  });
}
