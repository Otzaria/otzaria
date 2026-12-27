part of 'selected_line_links_view_test.dart';

void _filteringTests() {
  group('סינון סוגי קישורים - צ׳יפים', () {
    setUp(_seedEras);
    tearDown(CommentaryService.clearEraCache);

    testWidgets('בונה צ׳יפ לכל סוג ייעודי קיים', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'EIN_MISHPAT'),
          _link(title: 'ראשונים ב', type: 'EIN_MISHPAT'),
          _link(title: 'ראשונים ג', type: 'QUOTATION'),
        ],
      );

      expect(find.widgetWithText(Chip, 'עין משפט'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'ציטוט'), findsOneWidget);
      expect(find.byType(Chip), findsNWidgets(2));
    });

    testWidgets('קישור לספר בראשית מקבל צ׳יפ "תורה שבכתב"', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'בראשית', type: 'REFERENCE'),
          _link(title: 'ראשונים א', type: 'REFERENCE'),
        ],
      );

      expect(find.widgetWithText(Chip, 'תורה שבכתב'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'עיון'), findsNothing);
      expect(find.widgetWithText(Chip, 'לא מסווג'), findsNothing);
    });

    testWidgets('REFERENCE/OTHER לספר ראשונים מקבל צ׳יפ "ראשונים"', (
      tester,
    ) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'אחרונים א', type: 'OTHER'),
        ],
      );

      expect(find.widgetWithText(Chip, 'ראשונים'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'אחרונים'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'עיון'), findsNothing);
      expect(find.widgetWithText(Chip, 'לא מסווג'), findsNothing);
    });

    testWidgets('case מעורב מקובץ לצ׳יפ אחד ולא כפול', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'ein mishpat'),
          _link(title: 'ראשונים ב', type: 'EIN_MISHPAT'),
          _link(title: 'ראשונים ג', type: 'quotation'),
        ],
      );

      expect(find.widgetWithText(Chip, 'עין משפט'), findsOneWidget);
      expect(find.byType(Chip), findsNWidgets(2));
    });

    testWidgets('סוג לא מוכר מוצג עם הערך עצמו כתווית', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'MYSTERY_TYPE'),
        ],
      );

      expect(find.widgetWithText(Chip, 'MYSTERY_TYPE'), findsOneWidget);
      expect(find.text('ראשונים א'), findsOneWidget);
      expect(find.text('ראשונים ב'), findsOneWidget);
    });

    testWidgets('הצ׳יפ הוא Chip ללא סימן וי — לא FilterChip', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
      );

      expect(find.byType(FilterChip), findsNothing);
      expect(find.byType(Chip), findsNWidgets(2));
    });

    testWidgets('סוגים ממוזגים מוצגים כצ׳יפ אחד', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'QUOTATION'),
          _link(title: 'ראשונים ב', type: 'quotation auto'),
          _link(title: 'ראשונים ג', type: 'REFERENCE'),
        ],
      );

      expect(find.widgetWithText(Chip, 'ציטוט'), findsOneWidget);
      expect(find.byType(Chip), findsNWidgets(2));
    });

    testWidgets('לחיצה על צ׳יפ סוג שולחת UpdateLinkTypeFilter עם מפתח הסוג', (
      tester,
    ) async {
      final bloc = await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
      );

      await tester.tap(find.widgetWithText(Chip, 'ציטוט'));
      await tester.pumpAndSettle();

      expect(
        bloc.receivedEvents.whereType<UpdateLinkTypeFilter>().last.linkTypes,
        {'QUOTATION'},
      );
    });

    testWidgets('לחיצה על צ׳יפ דור שולחת את מפתח הדור', (tester) async {
      final bloc = await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
      );

      await tester.tap(find.widgetWithText(Chip, 'ראשונים'));
      await tester.pumpAndSettle();

      expect(
        bloc.receivedEvents.whereType<UpdateLinkTypeFilter>().last.linkTypes,
        {'ERA:RISHONIM'},
      );
    });

    testWidgets('לחיצה על צ׳יפ מסומן מסירה אותו מהבחירה', (tester) async {
      final bloc = await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
        selectedLinkTypes: const {'QUOTATION'},
      );

      await tester.tap(find.widgetWithText(Chip, 'ציטוט'));
      await tester.pumpAndSettle();

      expect(
        bloc.receivedEvents.whereType<UpdateLinkTypeFilter>().last.linkTypes,
        isEmpty,
      );
    });

    testWidgets('לחיצה על צ׳יפ משמרת מפתח שמור שאינו קיים בקטע הנוכחי', (
      tester,
    ) async {
      final bloc = await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'EIN_MISHPAT'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
        // ERA:RISHONIM נבחר בקטע קודם ואין לו צ׳יפ כאן.
        selectedLinkTypes: const {'ERA:RISHONIM', 'EIN_MISHPAT'},
      );

      await tester.tap(find.widgetWithText(Chip, 'ציטוט'));
      await tester.pumpAndSettle();

      expect(
        bloc.receivedEvents.whereType<UpdateLinkTypeFilter>().last.linkTypes,
        {'ERA:RISHONIM', 'EIN_MISHPAT', 'QUOTATION'},
      );
    });

    testWidgets('הסרת צ׳יפ אינה מוחקת מפתח שמור שאינו בקטע', (tester) async {
      final bloc = await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'EIN_MISHPAT'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
        selectedLinkTypes: const {'ERA:RISHONIM', 'EIN_MISHPAT'},
      );

      await tester.tap(find.widgetWithText(Chip, 'עין משפט'));
      await tester.pumpAndSettle();

      expect(
        bloc.receivedEvents.whereType<UpdateLinkTypeFilter>().last.linkTypes,
        {'ERA:RISHONIM'},
      );
    });
  });

  group('סינון סוגי קישורים - הרשימה', () {
    setUp(_seedEras);
    tearDown(CommentaryService.clearEraCache);

    testWidgets('בחירה ריקה מציגה את כל הקישורים', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
      );

      expect(find.text('ראשונים א'), findsOneWidget);
      expect(find.text('ראשונים ב'), findsOneWidget);
    });

    testWidgets('אותו קטע-יעד המקושר מכמה שורות מוצג פריט אחד', (tester) async {
      Link fromLine(int index1) => Link(
        heRef: 'הפניה ראשונים א',
        index1: index1,
        path2: '/books/ראשונים א.txt',
        index2: 372,
        connectionType: 'REFERENCE',
      );

      await _pumpView(
        tester,
        links: [fromLine(91), fromLine(94), fromLine(98)],
      );

      expect(find.text('ראשונים א'), findsOneWidget);
      expect(find.byType(ExpansionTile), findsOneWidget);
    });

    testWidgets('סינון לפי צ׳יפ סוג מציג רק את הסוג הנבחר', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
        selectedLinkTypes: const {'QUOTATION'},
      );

      expect(find.text('ראשונים א'), findsNothing);
      expect(find.text('ראשונים ב'), findsOneWidget);
    });

    testWidgets('סינון לפי צ׳יפ דור מחזיר בדיוק את קישורי אותו דור', (
      tester,
    ) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'other'),
          _link(title: 'אחרונים א', type: 'RELATED'),
          _link(title: 'בראשית', type: 'REFERENCE'),
          // סוג ייעודי לספר ראשונים — לא נכנס לצ׳יפ הדור.
          _link(title: 'ראשונים ג', type: 'EIN_MISHPAT'),
        ],
        selectedLinkTypes: const {'ERA:RISHONIM'},
      );

      expect(find.text('ראשונים א'), findsOneWidget);
      expect(find.text('ראשונים ב'), findsOneWidget);
      expect(find.text('אחרונים א'), findsNothing);
      expect(find.text('בראשית'), findsNothing);
      expect(find.text('ראשונים ג'), findsNothing);
    });

    testWidgets('סינון "תורה שבכתב" מחזיר את הקישור לבראשית', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'בראשית', type: 'REFERENCE'),
          _link(title: 'ראשונים א', type: 'REFERENCE'),
        ],
        selectedLinkTypes: const {'ERA:TORAHSHEBICHTAV'},
      );

      expect(find.text('בראשית'), findsOneWidget);
      expect(find.text('ראשונים א'), findsNothing);
    });

    testWidgets('סינון מתאים גם ל-case שונה בקישור עצמו', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'ein mishpat'),
          _link(title: 'ראשונים ב', type: 'quotation'),
        ],
        selectedLinkTypes: const {'QUOTATION'},
      );

      expect(find.text('ראשונים א'), findsNothing);
      expect(find.text('ראשונים ב'), findsOneWidget);
    });

    testWidgets('סינון לפי צ׳יפ ממוזג מחזיר את כל הסוגים שמתחתיו', (
      tester,
    ) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'QUOTATION'),
          _link(title: 'ראשונים ב', type: 'quotation auto'),
          _link(title: 'ראשונים ג', type: 'QUOTATION_AUTO_TANAKH'),
          _link(title: 'ראשונים ד', type: 'REFERENCE'),
        ],
        selectedLinkTypes: const {'QUOTATION'},
      );

      expect(find.text('ראשונים א'), findsOneWidget);
      expect(find.text('ראשונים ב'), findsOneWidget);
      expect(find.text('ראשונים ג'), findsOneWidget);
      expect(find.text('ראשונים ד'), findsNothing);
    });

    testWidgets('related passage ו-RELATED נכנסים לצ׳יפ הדור', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'related passage'),
          _link(title: 'ראשונים ב', type: 'RELATED'),
          _link(title: 'ראשונים ג', type: 'EIN_MISHPAT'),
        ],
        selectedLinkTypes: const {'ERA:RISHONIM'},
      );

      expect(find.text('ראשונים א'), findsOneWidget);
      expect(find.text('ראשונים ב'), findsOneWidget);
      expect(find.text('ראשונים ג'), findsNothing);
    });

    testWidgets('בחירה שאין לה אף צ׳יפ בקטע - מציגה הכל ולא מסך ריק', (
      tester,
    ) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
        selectedLinkTypes: const {'MESORAT_HASHAS'},
      );

      expect(find.text('ראשונים א'), findsOneWidget);
      expect(find.text('ראשונים ב'), findsOneWidget);
      expect(find.text('לא נמצאו קישורים לקטע הנבחר'), findsNothing);
    });

    testWidgets('בחירה מיושנת אינה מציגה צ׳יפ כמסומן', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
        selectedLinkTypes: const {'MESORAT_HASHAS'},
      );

      final chips = tester.widgetList<Chip>(find.byType(Chip));
      expect(chips, hasLength(2));
      expect(chips.every((chip) => chip.backgroundColor == null), isTrue);
    });

    testWidgets('אין קישורים כלל - ההודעה הגנרית', (tester) async {
      await _pumpView(tester, links: const []);

      expect(find.text('לא נמצאו קישורים לקטע הנבחר'), findsOneWidget);
    });

    testWidgets('סינון שהותיר את הקטע ריק - הודעת הסינון', (tester) async {
      // הצ׳יפים נבנים מכל קישורי החלון, ולכן ניתן לבחור צ׳יפ שאין לו קישור
      // בקטע הנראה.
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'EIN_MISHPAT'),
          _link(title: 'אחרונים א', type: 'REFERENCE'),
        ],
        visibleLinks: [_link(title: 'אחרונים א', type: 'REFERENCE')],
        selectedLinkTypes: const {'EIN_MISHPAT'},
      );

      expect(find.text('לא נמצאו קישורים מהסוגים שנבחרו'), findsOneWidget);
      expect(find.text('לא נמצאו קישורים לקטע הנבחר'), findsNothing);
      expect(find.text('לא נמצאו קישורים התואמים לחיפוש'), findsNothing);
    });

    testWidgets('חיפוש ללא תוצאות - הודעת החיפוש', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
      );

      await tester.enterText(
        find.byType(TextField),
        'מחרוזת שאינה קיימת בשום קישור',
      );
      await tester.pumpAndSettle();

      expect(find.text('לא נמצאו קישורים התואמים לחיפוש'), findsOneWidget);
      expect(find.text('לא נמצאו קישורים לקטע הנבחר'), findsNothing);
      expect(find.text('לא נמצאו קישורים מהסוגים שנבחרו'), findsNothing);
    });

    testWidgets('חיפוש עם תוצאות - אין הודעת ריק', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'אחרונים א', type: 'QUOTATION'),
        ],
      );

      await tester.enterText(find.byType(TextField), 'ראשונים א');
      await tester.pumpAndSettle();

      expect(find.byType(ExpansionTile), findsOneWidget);
      expect(find.text('אחרונים א'), findsNothing);
      expect(find.text('לא נמצאו קישורים התואמים לחיפוש'), findsNothing);
    });

    testWidgets('ניקוי החיפוש מחזיר את הרשימה במקום ההודעה', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
      );

      await tester.enterText(find.byType(TextField), 'אין כזה');
      await tester.pumpAndSettle();
      expect(find.text('לא נמצאו קישורים התואמים לחיפוש'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();

      expect(find.text('לא נמצאו קישורים התואמים לחיפוש'), findsNothing);
      expect(find.text('ראשונים א'), findsOneWidget);
      expect(find.text('ראשונים ב'), findsOneWidget);
    });

    testWidgets('צ׳יפ נבחר שאינו קיים בקטע לצד צ׳יפ שכן קיים - לא מסנן הכל', (
      tester,
    ) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
        selectedLinkTypes: const {'ERA:RISHONIM', 'EIN_MISHPAT'},
      );

      expect(find.text('ראשונים א'), findsOneWidget);
      expect(find.text('ראשונים ב'), findsNothing);
    });

    testWidgets('מטמון דורות קר — אין קריסה והכל תחת "ספרים נוספים"', (
      tester,
    ) async {
      CommentaryService.clearEraCache();

      await _pumpView(
        tester,
        links: [
          _link(title: 'בראשית', type: 'REFERENCE'),
          _link(title: 'ראשונים א', type: 'OTHER'),
        ],
        selectedLinkTypes: const {'ERA:OTHER'},
      );

      expect(find.text('בראשית'), findsOneWidget);
      expect(find.text('ראשונים א'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('מטמון חם — הצ׳יפים נכונים כבר בפריים הראשון, ללא הבהוב', (
      tester,
    ) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'בראשית', type: 'REFERENCE'),
          _link(title: 'ראשונים א', type: 'OTHER'),
        ],
        settle: false,
      );

      expect(find.widgetWithText(Chip, 'תורה שבכתב'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'ראשונים'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'ספרים נוספים'), findsNothing);
    });

    testWidgets('קישור SOURCE מוצג ברשימה ומסונן ע"י הצ׳יפ שלו', (
      tester,
    ) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'SOURCE'),
          _link(title: 'ראשונים ב', type: 'REFERENCE'),
        ],
        selectedLinkTypes: const {'SOURCE'},
      );

      expect(find.widgetWithText(Chip, 'מקור'), findsOneWidget);
      expect(find.text('ראשונים א'), findsOneWidget);
      expect(find.text('ראשונים ב'), findsNothing);
    });
  });

  group('צ׳יפ "על <הספר הפתוח>"', () {
    setUp(_seedEras);
    tearDown(CommentaryService.clearEraCache);

    test('קישור לספר "על X" מקבל גם את מפתח הדור וגם את ON_BOOK', () {
      expect(
        CommentaryService.linkChipKeys(
          _link(title: 'רש"י על בבא בתרא', type: 'REFERENCE'),
          openBookTitle: 'בבא בתרא',
        ),
        {'ERA:RISHONIM', LinkTypes.onBookKey},
      );
    });

    test('ספר שאינו "על X" אינו מקבל את המפתח', () {
      expect(
        CommentaryService.linkChipKeys(
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          openBookTitle: 'בבא בתרא',
        ),
        {'ERA:RISHONIM'},
      );
    });

    test('שם ספר ריק או null אינו מוסיף את המפתח', () {
      final link = _link(title: 'רש"י על בבא בתרא', type: 'REFERENCE');

      expect(CommentaryService.linkChipKeys(link), {'ERA:RISHONIM'});
      expect(CommentaryService.linkChipKeys(link, openBookTitle: ''), {
        'ERA:RISHONIM',
      });
      expect(CommentaryService.linkChipKeys(link, openBookTitle: '   '), {
        'ERA:RISHONIM',
      });
    });

    test('המפתח שורד round-trip דרך LinkTypes.normalize', () {
      expect(LinkTypes.normalize(LinkTypes.onBookKey), LinkTypes.onBookKey);
    });

    test('התווית נבנית דינמית משם הספר הפתוח', () {
      expect(
        CommentaryService.chipKeyLabel(
          LinkTypes.onBookKey,
          openBookTitle: 'בבא בתרא',
        ),
        'על בבא בתרא',
      );
    });

    test('קישור חופף מופיע גם בצ׳יפ הדור וגם בצ׳יפ "על הספר"', () {
      // קישור יחיד: שני הצ׳יפים מגיעים ממנו בלבד.
      final keys = buildLinkChipKeys([
        _link(title: 'רש"י על בבא בתרא', type: 'REFERENCE'),
      ], openBookTitle: 'בבא בתרא');

      expect(keys, [LinkTypes.onBookKey, 'ERA:RISHONIM']);
    });

    test('הצ׳יפ אחרון שבסוגים הייעודיים ולפני צ׳יפי הדורות', () {
      final keys = buildLinkChipKeys([
        _link(title: 'ראשונים א', type: 'EIN_MISHPAT'),
        _link(title: 'ראשונים ג', type: 'REFERENCE'),
        _link(title: 'רש"י על בבא בתרא', type: 'ALT_TOC'),
        _link(title: 'ראשונים ב', type: 'SOURCE'),
      ], openBookTitle: 'בבא בתרא');

      expect(keys, [
        'SOURCE',
        'EIN_MISHPAT',
        'ALT_TOC',
        LinkTypes.onBookKey,
        'ERA:RISHONIM',
      ]);
    });

    testWidgets('הצ׳יפ מוצג עם שם הספר הפתוח', (tester) async {
      await _pumpView(
        tester,
        bookTitle: 'בבא בתרא',
        links: [
          _link(title: 'רש"י על בבא בתרא', type: 'REFERENCE'),
          _link(title: 'ראשונים א', type: 'QUOTATION'),
        ],
      );

      expect(find.widgetWithText(Chip, 'על בבא בתרא'), findsOneWidget);
    });

    testWidgets('אין קישורי "על X" — הצ׳יפ לא מוצג', (tester) async {
      await _pumpView(
        tester,
        bookTitle: 'בבא בתרא',
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
      );

      expect(find.widgetWithText(Chip, 'על בבא בתרא'), findsNothing);
    });

    testWidgets('שם ספר ריק — אין צ׳יפ ואין קריסה', (tester) async {
      await _pumpView(
        tester,
        bookTitle: '',
        links: [
          _link(title: 'רש"י על בבא בתרא', type: 'REFERENCE'),
          _link(title: 'ראשונים א', type: 'QUOTATION'),
        ],
      );

      expect(find.widgetWithText(Chip, 'על '), findsNothing);
      expect(find.widgetWithText(Chip, 'ראשונים'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('אותו קישור מופיע גם תחת צ׳יפ הדור שלו', (tester) async {
      await _pumpView(
        tester,
        bookTitle: 'בבא בתרא',
        links: [
          _link(title: 'רש"י על בבא בתרא', type: 'REFERENCE'),
          _link(title: 'ראשונים א', type: 'REFERENCE'),
        ],
        selectedLinkTypes: const {'ERA:RISHONIM'},
      );

      expect(find.text('רש"י על בבא בתרא'), findsOneWidget);
      expect(find.text('ראשונים א'), findsOneWidget);
    });

    testWidgets('בחירת "על X" בלבד מציגה רק קישורים כאלה', (tester) async {
      await _pumpView(
        tester,
        bookTitle: 'בבא בתרא',
        links: [
          _link(title: 'רש"י על בבא בתרא', type: 'REFERENCE'),
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'אחרונים א', type: 'QUOTATION'),
        ],
        selectedLinkTypes: {LinkTypes.onBookKey},
      );

      expect(find.text('רש"י על בבא בתרא'), findsOneWidget);
      expect(find.text('ראשונים א'), findsNothing);
      expect(find.text('אחרונים א'), findsNothing);
    });

    testWidgets('בחירת "על X" + דור היא איחוד ולא חיתוך', (tester) async {
      await _pumpView(
        tester,
        bookTitle: 'בבא בתרא',
        links: [
          _link(title: 'קצות החושן על בבא בתרא', type: 'REFERENCE'),
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'זמננו א', type: 'REFERENCE'),
        ],
        selectedLinkTypes: {LinkTypes.onBookKey, 'ERA:RISHONIM'},
      );

      expect(find.text('קצות החושן על בבא בתרא'), findsOneWidget);
      expect(find.text('ראשונים א'), findsOneWidget);
      expect(find.text('זמננו א'), findsNothing);
    });

    testWidgets('לחיצה על הצ׳יפ שולחת את המפתח הקבוע', (tester) async {
      final bloc = await _pumpView(
        tester,
        bookTitle: 'בבא בתרא',
        links: [
          _link(title: 'רש"י על בבא בתרא', type: 'REFERENCE'),
          _link(title: 'ראשונים א', type: 'QUOTATION'),
        ],
      );

      await tester.tap(find.widgetWithText(Chip, 'על בבא בתרא'));
      await tester.pumpAndSettle();

      expect(
        bloc.receivedEvents.whereType<UpdateLinkTypeFilter>().last.linkTypes,
        {LinkTypes.onBookKey},
      );
    });
  });

  group('יציבות הצ׳יפים בדפדוף', () {
    setUp(_seedEras);
    tearDown(CommentaryService.clearEraCache);

    test('chipSourceLinks מסנן קישורי inline ומפרשים', () {
      final inline = Link(
        heRef: 'עוגן',
        index1: 1,
        path2: '/books/ראשונים א.txt',
        index2: 1,
        connectionType: 'REFERENCE',
        start: 3,
        end: 7,
      );
      final commentary = _link(title: 'ראשונים ב', type: 'commentary');
      final reference = _link(title: 'ראשונים ג', type: 'REFERENCE');

      expect(chipSourceLinks([inline, commentary, reference]), [reference]);
    });

    testWidgets('צ׳יפ נבנה מסוג שקיים ב-links אך לא ב-visibleLinks', (
      tester,
    ) async {
      final visible = [_link(title: 'ראשונים א', type: 'EIN_MISHPAT')];

      await _pumpView(
        tester,
        links: [
          ...visible,
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
        visibleLinks: visible,
      );

      expect(find.widgetWithText(Chip, 'עין משפט'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'ציטוט'), findsOneWidget);
    });

    testWidgets('בחירה בסוג שאינו בקטע הנראה נשמרת והצ׳יפ נשאר מסומן', (
      tester,
    ) async {
      final visible = [_link(title: 'ראשונים א', type: 'EIN_MISHPAT')];

      await _pumpView(
        tester,
        links: [
          ...visible,
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
        visibleLinks: visible,
        selectedLinkTypes: const {'QUOTATION'},
      );

      final quotationChip = tester.widget<Chip>(
        find.widgetWithText(Chip, 'ציטוט'),
      );
      expect(quotationChip.backgroundColor, isNotNull);
      // הסוג הנבחר אינו בקטע הנראה — הרשימה מסוננת לריק, הצ׳יפ לא מתאפס.
      expect(find.text('ראשונים א'), findsNothing);
    });

    testWidgets('הסרת צ׳יפ נבחר אינה מוחקת בחירה שאינה בקטע הנראה', (
      tester,
    ) async {
      final visible = [_link(title: 'ראשונים א', type: 'EIN_MISHPAT')];

      final bloc = await _pumpView(
        tester,
        links: [
          ...visible,
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
        visibleLinks: visible,
        selectedLinkTypes: const {'QUOTATION', 'EIN_MISHPAT'},
      );

      await tester.tap(find.widgetWithText(Chip, 'עין משפט'));
      await tester.pumpAndSettle();

      expect(
        bloc.receivedEvents.whereType<UpdateLinkTypeFilter>().last.linkTypes,
        {'QUOTATION'},
      );
    });

    testWidgets('גלילה שמשנה רק visibleLinks אינה משנה את שורת הצ׳יפים', (
      tester,
    ) async {
      final first = _link(title: 'ראשונים א', type: 'EIN_MISHPAT');
      final second = _link(title: 'אחרונים א', type: 'QUOTATION');
      final allLinks = [first, second];

      final bloc = await _pumpView(
        tester,
        links: allLinks,
        visibleLinks: [first],
      );

      List<String> chipLabels() => tester
          .widgetList<Chip>(find.byType(Chip))
          .map((chip) => ((chip.label as Text).data)!)
          .toList();

      final before = chipLabels();

      bloc.emitState(_loadedState(links: allLinks, visibleLinks: [second]));
      await tester.pumpAndSettle();

      expect(chipLabels(), before);
    });

    testWidgets('המימוש מבוסס זהות: רשימת links חדשה עם תוכן זהה מחושבת מחדש '
        'ומחזירה את אותם צ׳יפים', (tester) async {
      final allLinks = [
        _link(title: 'ראשונים א', type: 'EIN_MISHPAT'),
        _link(title: 'אחרונים א', type: 'QUOTATION'),
      ];

      final bloc = await _pumpView(tester, links: allLinks);

      List<String> chipLabels() => tester
          .widgetList<Chip>(find.byType(Chip))
          .map((chip) => ((chip.label as Text).data)!)
          .toList();
      final before = chipLabels();

      bloc.emitState(_loadedState(links: List.of(allLinks)));
      await tester.pumpAndSettle();

      expect(chipLabels(), before);
    });
  });

  group('אות הסימון של קישור מעוגן (issue #3599)', () {
    setUp(_seedEras);
    tearDown(CommentaryService.clearEraCache);

    final anchored = Link(
      heRef: 'הפניה ראשונים א',
      index1: 1,
      path2: '/books/ראשונים א.txt',
      index2: 1,
      connectionType: 'REFERENCE',
      anchorStart: 0,
      anchorLabel: 'א',
    );
    final marker = RegExp('^${anyAnchorMarker('א')} הפניה ראשונים א\$');
    final hidden = TextDisplayLayer({
      TextDisplaySlot.root: const TextDisplayPatch(
        anchorMarkers: MarkVisibility.hide,
      ),
    });

    testWidgets('ציוני מפרשים כבויים בגוף — ההפניה בלי אות הסימון', (
      tester,
    ) async {
      await _pumpView(tester, links: [anchored], displayOverrides: hidden);

      expect(find.textContaining(marker), findsNothing);
      expect(find.text('הפניה ראשונים א'), findsOneWidget);
    });

    testWidgets('כיבוי והדלקה של ציוני המפרשים מתעדכנים ברשימה הפתוחה', (
      tester,
    ) async {
      final bloc = await _pumpView(tester, links: [anchored]);
      expect(find.textContaining(marker), findsOneWidget);

      bloc.emitState(_loadedState(links: [anchored], displayOverrides: hidden));
      await tester.pumpAndSettle();
      expect(find.textContaining(marker), findsNothing);
      expect(find.text('הפניה ראשונים א'), findsOneWidget);

      bloc.emitState(_loadedState(links: [anchored]));
      await tester.pumpAndSettle();
      expect(find.textContaining(marker), findsOneWidget);
    });
  });
}
