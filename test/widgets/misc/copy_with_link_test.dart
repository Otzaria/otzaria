import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/utils/book_link_builder.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/widgets/misc/direct_link_menu_entries.dart';

/// "העתק עם קישור" (#7632): הטקסט המסומן יחד עם קישור למקטע שלו.
void main() {
  group('CopyUtils.withLink', () {
    const link = 'otzaria://open/book/12?index=4';

    test('טקסט פשוט: הטקסט ואחריו הקישור בשורה נפרדת', () {
      final result = CopyUtils.withLink((
        plainText: 'בראשית ברא\n',
        htmlText: 'בראשית ברא',
      ), link);
      expect(result.plainText, 'בראשית ברא\n$link');
    });

    test('HTML: כל שורה עטופה בקישור, ושורה ריקה נשארת ריקה', () {
      final result = CopyUtils.withLink((
        plainText: 'א\n\nב',
        htmlText: '<b>א</b>\n\nב',
      ), link);
      expect(
        result.htmlText,
        '<a href="$link"><b>א</b></a>\n\n<a href="$link">ב</a>',
      );
    });

    test('קישור עם & ומרכאות מקודד בתוך המאפיין', () {
      final result = CopyUtils.withLink((
        plainText: 'א',
        htmlText: 'א',
      ), 'otzaria://open/book/1?source=user&index=2"x');
      expect(
        result.htmlText,
        '<a href="otzaria://open/book/1?source=user&amp;index=2&quot;x">א</a>',
      );
    });
  });

  group('תת-התפריט "קישור"', () {
    List<String> labels(List<dynamic> actions) =>
        actions.map((a) => a.label as String).toList();

    test(
      'עם טקסט מסומן ופעולה — "העתק עם קישור" אחרון ומעביר את קישור המקטע',
      () async {
        String? copied;
        final actions = buildDirectLinkSubmenuActions(
          bookId: 12,
          index: 4,
          selectedText: 'בראשית',
          onCopyWithLink: (link) async => copied = link,
        );
        expect(labels(actions).last, 'העתק עם קישור');
        actions.last.onTap!();
        await Future<void>.delayed(Duration.zero);
        expect(copied, buildSectionLink(12, 4));
      },
    );

    test('בלי טקסט מסומן או בלי פעולה — אין "העתק עם קישור"', () {
      final noText = buildDirectLinkSubmenuActions(
        bookId: 12,
        index: 4,
        selectedText: '  ',
        onCopyWithLink: (_) async {},
      );
      final noAction = buildDirectLinkSubmenuActions(
        bookId: 12,
        index: 4,
        selectedText: 'בראשית',
      );
      expect(labels(noText), isNot(contains('העתק עם קישור')));
      expect(labels(noAction), isNot(contains('העתק עם קישור')));
    });
  });

  test('writeSelectedTextCopy עם link כותב את הטקסט עם הקישור', () async {
    final copies = <({String plainText, String htmlText})>[];
    debugSelectedTextCopyHandler = copies.add;
    addTearDown(() => debugSelectedTextCopyHandler = null);
    const link = 'otzaria://open/book/12?index=4';

    await writeSelectedTextCopy(
      (plainText: 'בראשית', htmlText: 'בראשית'),
      fontFamily: 'Arial',
      fontSize: 20,
      link: link,
    );

    expect(copies.single.plainText, 'בראשית\n$link');
    expect(copies.single.htmlText, '<a href="$link">בראשית</a>');
  });
}
