import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/utils/toc_section_range.dart';

void main() {
  final root = TocEntry(text: 'ספר', index: 0, level: 1);
  final first = TocEntry(text: 'פרק ראשון', index: 1, level: 2, parent: root);
  final child = TocEntry(text: 'סעיף', index: 3, level: 3, parent: first);
  final second = TocEntry(text: 'פרק שני', index: 5, level: 2, parent: root);
  root.children = [first, second];
  first.children = [child];
  const content = [
    '<h1>ספר</h1>',
    '<h2>פרק ראשון</h2>',
    'פסקה ראשונה',
    '<h3>סעיף</h3>',
    'פסקה אחרונה בפרק',
    '<h2>פרק שני</h2>',
    'סוף הספר',
  ];

  ({int start, int end})? range(int index) => headingSectionRange(
    tableOfContents: [root],
    content: content,
    index: index,
  );

  test('כותרת כוללת את תתי הכותרות עד לפני הפרק הבא', () {
    expect(range(1), (start: 1, end: 4));
  });

  test('כותרת משנה נעצרת גם בכותרת ברמה גבוהה יותר', () {
    expect(range(3), (start: 3, end: 4));
  });

  test('הפרק האחרון כולל את השורה האחרונה בספר', () {
    expect(range(5), (start: 5, end: 6));
  });

  test('שם הספר וטקסט רגיל אינם בוחרים טווח', () {
    expect(range(0), isNull);
    expect(range(2), isNull);
    expect(range(4), isNull);
  });

  test('אינדקס מחוץ לתוכן אינו יוצר טווח', () {
    expect(range(-1), isNull);
    expect(range(content.length), isNull);
  });

  test('תוכן שנראה ככותרת בלי ערך תוכן עניינים נשאר פסקה', () {
    expect(
      headingSectionRange(
        tableOfContents: const [],
        content: content,
        index: 1,
      ),
      isNull,
    );
  });

  test('ערך תוכן עניינים על פסקה רגילה אינו כותרת תוכן', () {
    expect(
      headingSectionRange(
        tableOfContents: [TocEntry(text: 'כינוי', index: 2, level: 2)],
        content: content,
        index: 2,
      ),
      isNull,
    );
  });

  test('כותרת עמומה באותו אינדקס אינה מנחשת את הרמה', () {
    expect(
      headingSectionRange(
        tableOfContents: [
          TocEntry(text: 'א', index: 1, level: 2),
          TocEntry(text: 'ב', index: 1, level: 3),
        ],
        content: content,
        index: 1,
      ),
      isNull,
    );
  });

  test('רווחים, attributes ואותיות גדולות בתגית נשמרים', () {
    expect(
      headingSectionRange(
        tableOfContents: [TocEntry(text: 'פרק', index: 0, level: 2)],
        content: const ['  <H2 class="title">פרק</H2>', 'טקסט'],
        index: 0,
      ),
      (start: 0, end: 1),
    );
  });

  test('הגבול הקרוב נבחר גם ברשימת תוכן עניינים לא ממוינת', () {
    expect(
      headingSectionRange(
        tableOfContents: [
          TocEntry(text: 'רחוק', index: 5, level: 2),
          TocEntry(text: 'כאן', index: 1, level: 2),
          TocEntry(text: 'קרוב', index: 3, level: 2),
        ],
        content: content,
        index: 1,
      ),
      (start: 1, end: 2),
    );
  });

  test('כותרות סמוכות יוצרות טווח של שורה אחת', () {
    expect(
      headingSectionRange(
        tableOfContents: [
          TocEntry(text: 'א', index: 0, level: 2),
          TocEntry(text: 'ב', index: 1, level: 2),
        ],
        content: const ['<h2>א</h2>', '<h2>ב</h2>'],
        index: 0,
      ),
      (start: 0, end: 0),
    );
  });

  test('טווח שכבר נבחר ניתן לשחזור מבני בלי לטעון את תוכנו מחדש', () {
    expect(
      tocSectionRange(
        tableOfContents: [root],
        contentLength: content.length,
        index: 1,
      ),
      (start: 1, end: 4),
    );
    expect(
      headingSectionRange(
        tableOfContents: [root],
        content: List<String>.filled(content.length, ''),
        index: 1,
      ),
      isNull,
      reason: 'יצירת בחירה חדשה עדיין דורשת כותרת מקור אמיתית',
    );
  });

  test('פרק ארוך אינו נחתך בחלון הטעינה או ב־3000 שורות', () {
    final longContent = List<String>.filled(4005, 'תוכן');
    longContent[0] = '<h2>פרק ארוך</h2>';
    longContent[4003] = '<h2>פרק הבא</h2>';
    expect(
      headingSectionRange(
        tableOfContents: [
          TocEntry(text: 'פרק ארוך', index: 0, level: 2),
          TocEntry(text: 'פרק הבא', index: 4003, level: 2),
        ],
        content: longContent,
        index: 0,
      ),
      (start: 0, end: 4002),
    );
  });
}
