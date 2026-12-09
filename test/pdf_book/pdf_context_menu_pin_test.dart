import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/pdf_book/utils/pdf_context_menu_builders.dart';
import 'package:otzaria/text_book/utils/reader_menu_entries.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

import '../test_helpers/context_menu_description.dart';

/// מקבע את תפריט ההקשר של ספר PDF, פריט אחר פריט כולל אייקונים, כדי שאיחוד
/// הקוד שלו עם תפריט ספרי הטקסט לא ישנה אותו בלי שנדע (issue #7004).
void main() {
  Link link(String heRef, int index2) => Link(
    heRef: heRef,
    index1: 1,
    path2: 'C:/otzaria/Otzaria/library/ספר היעד.txt',
    index2: index2,
    connectionType: 'link',
  );

  List<String> menu({
    String? selectedText,
    bool hasTextSelection = false,
    bool hasRelevantCommentators = true,
    bool canSelectCommentators = true,
    List<Link>? links,
    bool showOpenLinksPaneEntry = true,
  }) => describeContextMenu(
    buildPdfContextMenuEntries(
      commentatorChildren: const [
        AppContextMenuEntry(label: 'רש"י'),
        AppContextMenuEntry(label: 'תוספות'),
      ],
      hasRelevantCommentators: hasRelevantCommentators,
      canSelectCommentators: canSelectCommentators,
      linksEntry: buildPdfLinksContextMenuEntry(
        relevantLinks: links ?? [link('בראשית א:א', 1), link('שמות ב:ב', 2)],
        showOpenLinksPaneEntry: showOpenLinksPaneEntry,
        onOpenLinksPane: () {},
        onOpenLink: (_) {},
      ),
      hasTextSelection: hasTextSelection,
      selection: selectedText == null
          ? null
          : ReaderMenuSelection(selectedText),
      canCopySelection: hasTextSelection,
      onSearchInBook: () {},
      onSearchAllBooks: () {},
      onCopySelection: () {},
      onAddBookmark: () {},
      onAddNote: () {},
    ),
    withIcons: true,
  );

  // הקודים בסוגריים משולשים הם האייקונים; במירכאות — רמז הכלי של הפעולה.
  test('עם מפרשים וקישורים בעמוד ובלי בחירה', () {
    expect(menu(), [
      '[חיפוש "חיפוש בכל הספרים" <f4d3> (disabled) | העתקה "null" <f32c> (disabled) | הערה "הוסף הערה אישית" <f56f>]',
      '---',
      'חיפוש בספר <f690>',
      'מפרשים <e001>',
      '  רש"י',
      '  תוספות',
      'קישורים <e027>',
      '  פתח קישורים בחלונית צד',
      '  ---',
      '  ספר היעד, בראשית א:א',
      '  ספר היעד, שמות ב:ב',
      '---',
      'הוסף סימניה לעמוד זה <f1e9>',
    ]);
  });

  test('עם בחירה, בעמוד בלי מפרשים ובלי קישורים', () {
    expect(
      menu(
        selectedText: 'בראשית ברא',
        hasTextSelection: true,
        hasRelevantCommentators: false,
        canSelectCommentators: false,
        links: const [],
        showOpenLinksPaneEntry: false,
      ),
      [
        '[חיפוש "חיפוש "בראשית ברא" בכל הספרים" <f4d3> | העתקה "null" <f32c> | הערה "הוסף הערה אישית" <f56f>]',
        '---',
        'חיפוש בספר <f690>',
        'מפרשים <e001> (disabled)',
        '  רש"י',
        '  תוספות',
        'קישורים <e027> (disabled)',
        '---',
        'הוסף סימניה לעמוד זה <f1e9>',
      ],
    );
  });
}
