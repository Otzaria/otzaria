import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/pdf_book/utils/pdf_context_menu_builders.dart';
import 'package:otzaria/text_book/utils/reader_menu_entries.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

import '../test_helpers/context_menu_description.dart';
import '../test_helpers/book_bookmark_guard.dart';

/// מקבע את תפריט ההקשר של ספר PDF: פריטים, סדר, אייקונים, רמזים, והפעולה
/// שכל פריט מפעיל.
void main() {
  Link link(String heRef, int index2) => Link(
    heRef: heRef,
    index1: 1,
    path2: 'C:/otzaria/Otzaria/library/ספר היעד.txt',
    index2: index2,
    connectionType: 'link',
  );

  const fluent = 'FluentSystemIcons-Regular fluentui_system_icons';
  const otzaria = 'OtzariaIcons otzaria_icons';
  final calls = <String>[];

  List<AppContextMenuEntry> entries({
    String? selectedText,
    bool hasTextSelection = false,
    bool hasRelevantCommentators = true,
    bool canSelectCommentators = true,
    List<Link>? links,
    bool showOpenLinksPaneEntry = true,
  }) => buildPdfContextMenuEntries(
    commentatorChildrenBuilder: () => const [
      AppContextMenuEntry(label: 'רש"י'),
      AppContextMenuEntry(label: 'תוספות'),
    ],
    hasRelevantCommentators: hasRelevantCommentators,
    canSelectCommentators: canSelectCommentators,
    linksEntry: buildPdfLinksContextMenuEntry(
      relevantLinks: links ?? [link('בראשית א:א', 1), link('שמות ב:ב', 2)],
      showOpenLinksPaneEntry: showOpenLinksPaneEntry,
      onOpenLinksPane: () => calls.add('links pane'),
      onOpenLink: (link) => calls.add('link ${link.heRef}'),
    ),
    hasTextSelection: hasTextSelection,
    selection: selectedText == null ? null : ReaderMenuSelection(selectedText),
    canCopySelection: hasTextSelection,
    onSearchInBook: () => calls.add('search in book'),
    onSearchAllBooks: () => calls.add('search all books'),
    onCopySelection: () => calls.add('copy'),
    onAddBookmark: () => calls.add('bookmark'),
    onAddNote: () => calls.add('note'),
  );

  setUp(calls.clear);

  // בסוגריים משולשים: האייקון והגופן שלו; במירכאות: רמז הכלי של הפעולה.
  test('עם מפרשים וקישורים בעמוד ובלי בחירה', () {
    expect(describeContextMenu(entries(), withIcons: true), [
      '[חיפוש "חיפוש בכל הספרים" <f4d3 $fluent> (disabled) | העתקה "null" <f32c $fluent> (disabled) | הערה "הוסף הערה אישית" <f56f $fluent>]',
      '---',
      'חיפוש בספר <f690 $fluent>',
      'מפרשים <e001 $otzaria>',
      '  רש"י',
      '  תוספות',
      'קישורים <e027 $otzaria>',
      '  פתח קישורים בחלונית צד',
      '  ---',
      '  ספר היעד, בראשית א:א',
      '  ספר היעד, שמות ב:ב',
      '---',
      'הוסף סימניה לעמוד זה <f1e9 $fluent>',
    ]);
  });

  test('עם בחירה, בעמוד בלי מפרשים ובלי קישורים', () {
    expect(
      describeContextMenu(
        entries(
          selectedText: 'בראשית ברא',
          hasTextSelection: true,
          hasRelevantCommentators: false,
          canSelectCommentators: false,
          links: const [],
          showOpenLinksPaneEntry: false,
        ),
        withIcons: true,
      ),
      [
        '[חיפוש "חיפוש "בראשית ברא" בכל הספרים" <f4d3 $fluent> | העתקה "null" <f32c $fluent> | הערה "הוסף הערה אישית" <f56f $fluent>]',
        '---',
        'חיפוש בספר <f690 $fluent>',
        'מפרשים <e001 $otzaria> (disabled)',
        '  רש"י',
        '  תוספות',
        'קישורים <e027 $otzaria> (disabled)',
        '---',
        'הוסף סימניה לעמוד זה <f1e9 $fluent>',
      ],
    );
  });

  test('בלי קישורים, תת־התפריט נשאר עם פריט החלונית והמפריד', () {
    expect(describeContextMenu(entries(links: const [])), [
      '[חיפוש (disabled) | העתקה (disabled) | הערה]',
      '---',
      'חיפוש בספר',
      'מפרשים',
      '  רש"י',
      '  תוספות',
      'קישורים (disabled)',
      '  פתח קישורים בחלונית צד',
      '  ---',
      '---',
      'הוסף סימניה לעמוד זה',
    ]);
  });

  // החלטת מתחזקים ב-PR #8022: סימניית הספר (פתיחה במקום האחרון) לא נכנסת
  // לתפריט הקליק הימני; הסימניה שבתפריט נשארת למיקום קבוע.
  for (final selected in [false, true]) {
    test('#8022 אין סימניית ספר בתפריט, בחירה: $selected', () {
      final menu = describeContextMenu(
        entries(
          selectedText: selected ? 'בראשית ברא' : null,
          hasTextSelection: selected,
        ),
        withIcons: true,
      );
      expect(bookBookmarkMenuLines(menu), isEmpty);
      expect(menu, contains(startsWith('הוסף סימניה לעמוד זה')));
    });
  }

  test('כל פריט מפעיל את הפעולה שלו', () {
    final menu = entries(selectedText: 'בראשית ברא', hasTextSelection: true);
    for (final action in menu.first.iconRowActions!) {
      action.onTap!();
    }
    for (final entry in menu.skip(1)) {
      entry.onTap?.call();
      for (final child in entry.childrenBuilder?.call() ?? const []) {
        child.onTap?.call();
      }
    }
    expect(calls, [
      'search all books',
      'copy',
      'note',
      'search in book',
      'links pane',
      'link בראשית א:א',
      'link שמות ב:ב',
      'bookmark',
    ]);
  });
}
