import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';

// issue #7004: תת-התפריט "קישורים" של עמוד PDF הציג את אותה כתובת כמה פעמים,
// בעוד שבספרי טקסט היא מאוחדת (#6596). הנתונים כמו בספרייה v41: בברכות שורה
// 111 יש שני קישורי סמ"ג לשתי שורות יעד עם אותה כתובת.
Link _link(
  int sourceLine,
  int targetLine, {
  String heRef = 'ספר מצוות גדול, עשין, יט, א',
  String path2 = 'ספר מצוות גדול',
  String connectionType = 'reference',
  int? start,
}) => Link(
  heRef: heRef,
  index1: sourceLine,
  path2: path2,
  index2: targetLine,
  connectionType: connectionType,
  start: start,
  end: start == null ? null : start + 3,
);

void main() {
  test('כתובת כפולה באותה שורת מקור מוצגת פעם אחת בתפריט העמוד', () {
    final first = _link(111, 500);
    final second = _link(111, 501);
    final content = pdfPageMenuContent(
      [first, second],
      startLine: 105,
      endLine: 120,
    );

    expect(content.links, [same(first)]);
  });

  test('שורות מקור שונות נשארות נפרדות, כמו בתפריט קטע בספר טקסט', () {
    final onLine111 = _link(111, 500);
    final onLine119 = _link(119, 500);
    final content = pdfPageMenuContent(
      [onLine111, onLine119],
      startLine: 105,
      endLine: 120,
    );

    expect(content.links, [same(onLine111), same(onLine119)]);
  });

  test('מפרשים עוברים לרשימת המפרשים וקישורי מילה אינם בתפריט', () {
    final reference = _link(111, 500);
    final content = pdfPageMenuContent(
      [
        _link(110, 3, path2: 'רש"י על ברכות', connectionType: 'commentary'),
        _link(112, 3, path2: 'תוספות על ברכות', connectionType: 'commentary'),
        _link(110, 4, path2: 'רש"י על ברכות', connectionType: 'commentary'),
        reference,
        _link(113, 9, heRef: 'טור, אורח חיים, נא, א', path2: 'טור', start: 4),
      ],
      startLine: 105,
      endLine: 120,
    );

    expect(content.commentators, ['רש"י על ברכות', 'תוספות על ברכות']);
    expect(content.links, [same(reference)]);
  });
}
