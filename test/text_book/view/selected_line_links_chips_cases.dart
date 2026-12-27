part of 'selected_line_links_view_test.dart';

void _chipRowTests() {
  group('שתי שורות צ׳יפים - סוג מול דור', () {
    setUp(_seedEras);
    tearDown(CommentaryService.clearEraCache);

    testWidgets('שני הצירים קיימים — שתי קבוצות, כל מפתח בקבוצה שלו', (
      tester,
    ) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'EIN_MISHPAT'),
          _link(title: 'אחרונים א', type: 'REFERENCE'),
        ],
      );

      expect(_chipRowCount(tester), 2);
      expect(_rowLabelsAt(tester, 0), ['עין משפט']);
      expect(_rowLabelsAt(tester, 1), ['אחרונים']);
    });

    testWidgets('יש רוחב לשני הצירים — שורה אחת, הסוגים מימין והדורות משמאל', (
      tester,
    ) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'EIN_MISHPAT'),
          _link(title: 'אחרונים א', type: 'REFERENCE'),
        ],
      );

      final eras = tester.getRect(find.byKey(linkEraChipsRowKey));
      final types = tester.getRect(find.byKey(linkTypeChipsRowKey));
      expect(eras.right, lessThanOrEqualTo(types.left));
      expect(eras.center.dy, moreOrLessEquals(types.center.dy, epsilon: 1));
    });

    testWidgets('אין רוחב לשני הצירים — שתי שורות, הסוגים מעל הדורות', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'SIFREI_MITZVOT'),
          _link(title: 'ראשונים ב', type: 'MESORAT_HASHAS'),
          _link(title: 'ראשונים ג', type: 'QUOTATION'),
          _link(title: 'חז"ל א', type: 'REFERENCE'),
          _link(title: 'אחרונים א', type: 'REFERENCE'),
          _link(title: 'זמננו א', type: 'REFERENCE'),
        ],
      );

      final eras = tester.getRect(find.byKey(linkEraChipsRowKey));
      final types = tester.getRect(find.byKey(linkTypeChipsRowKey));
      expect(types.bottom, lessThanOrEqualTo(eras.top));
    });

    testWidgets('פאנל צר — אין overflow ושני הצירים מוצגים', (tester) async {
      await tester.binding.setSurfaceSize(const Size(160, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'SIFREI_MITZVOT'),
          _link(title: 'ראשונים ב', type: 'MESORAT_HASHAS'),
          _link(title: 'אחרונים א', type: 'REFERENCE'),
        ],
      );

      expect(tester.takeException(), isNull);
      expect(_chipRowCount(tester), 2);
    });

    testWidgets('רק צ׳יפי סוג — שורה אחת בלבד', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'EIN_MISHPAT'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
        ],
      );

      expect(_chipRowCount(tester), 1);
      expect(_rowLabelsAt(tester, 0), ['עין משפט', 'ציטוט']);
    });

    testWidgets('רק צ׳יפי דור — שורה אחת בלבד', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'אחרונים א', type: 'REFERENCE'),
        ],
      );

      expect(_chipRowCount(tester), 1);
      expect(_rowLabelsAt(tester, 0), ['ראשונים', 'אחרונים']);
    });

    testWidgets('צ׳יפ יחיד — אין שורות כלל', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'OTHER'),
        ],
      );

      expect(_chipRowCount(tester), 0);
      expect(find.byType(Chip), findsNothing);
    });

    testWidgets('הסדר בתוך כל שורה נשמר כסדר buildLinkChipKeys', (
      tester,
    ) async {
      final links = [
        _link(title: 'אחרונים א', type: 'REFERENCE'),
        _link(title: 'ראשונים ב', type: 'QUOTATION'),
        _link(title: 'ראשונים א', type: 'EIN_MISHPAT'),
        _link(title: 'בראשית', type: 'REFERENCE'),
      ];
      await _pumpView(tester, links: links);

      final expected = splitChipKeysByAxis(buildLinkChipKeys(links));
      String label(String key) => CommentaryService.chipKeyLabel(key);

      expect(_rowLabelsAt(tester, 0), expected.types.map(label).toList());
      expect(_rowLabelsAt(tester, 1), expected.eras.map(label).toList());
    });

    testWidgets('רגרסיה: לחיצה בשורת הסוגים אינה מוחקת בחירת דור', (
      tester,
    ) async {
      final bloc = await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'EIN_MISHPAT'),
          _link(title: 'ראשונים ב', type: 'QUOTATION'),
          _link(title: 'אחרונים א', type: 'REFERENCE'),
        ],
        selectedLinkTypes: const {'ERA:ACHARONIM'},
      );

      await tester.tap(find.widgetWithText(Chip, 'ציטוט'));
      await tester.pumpAndSettle();

      expect(
        bloc.receivedEvents.whereType<UpdateLinkTypeFilter>().last.linkTypes,
        {'ERA:ACHARONIM', 'QUOTATION'},
      );
    });

    testWidgets('רגרסיה: לחיצה בשורת הדורות אינה מוחקת בחירת סוג', (
      tester,
    ) async {
      final bloc = await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'EIN_MISHPAT'),
          _link(title: 'אחרונים א', type: 'REFERENCE'),
          _link(title: 'ראשונים ב', type: 'REFERENCE'),
        ],
        selectedLinkTypes: const {'EIN_MISHPAT'},
      );

      await tester.tap(find.widgetWithText(Chip, 'אחרונים'));
      await tester.pumpAndSettle();

      expect(
        bloc.receivedEvents.whereType<UpdateLinkTypeFilter>().last.linkTypes,
        {'EIN_MISHPAT', 'ERA:ACHARONIM'},
      );
    });

    testWidgets('רגרסיה: הסרת צ׳יפ בשורה אחת אינה נוגעת בשורה השנייה', (
      tester,
    ) async {
      final bloc = await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'EIN_MISHPAT'),
          _link(title: 'אחרונים א', type: 'REFERENCE'),
        ],
        selectedLinkTypes: const {'EIN_MISHPAT', 'ERA:ACHARONIM'},
      );

      await tester.tap(find.widgetWithText(Chip, 'עין משפט'));
      await tester.pumpAndSettle();

      expect(
        bloc.receivedEvents.whereType<UpdateLinkTypeFilter>().last.linkTypes,
        {'ERA:ACHARONIM'},
      );
    });
  });

  // עובי המפריד בין פריטי הרשימה — כעובי ה-Divider בפאנל המפרשים
  // (`Divider(height: 1)`, שברירת המחדל שלו thickness 0 = hairline).
  group('מפריד בין פריטי הרשימה', () {
    setUp(_seedEras);
    tearDown(CommentaryService.clearEraCache);

    Future<void> pumpTwo(WidgetTester tester) => _pumpView(
      tester,
      links: [
        _link(title: 'ראשונים א', type: 'REFERENCE'),
        _link(title: 'אחרונים א', type: 'QUOTATION'),
      ],
    ).then((_) {});

    Border shapeOf(WidgetTester tester, int index) =>
        tester
                .widgetList<ExpansionTile>(find.byType(ExpansionTile))
                .elementAt(index)
                .shape!
            as Border;

    testWidgets('גבול תחתון בלבד — אין קו כפול בין שני פריטים פתוחים', (
      tester,
    ) async {
      await pumpTwo(tester);

      for (var index = 0; index < 2; index++) {
        final border = shapeOf(tester, index);
        expect(border.top.style, BorderStyle.none, reason: 'פריט $index');
        expect(border.bottom.style, BorderStyle.solid, reason: 'פריט $index');
      }
    });

    testWidgets('עובי המפריד הוא hairline, כמו Divider במפרשים', (
      tester,
    ) async {
      await pumpTwo(tester);

      // Divider(height: 1) חסר thickness => DividerTheme.thickness ?? 0.0.
      final dividerThickness =
          DividerTheme.of(tester.element(find.byType(SelectedLineLinksView)))
              .thickness ??
          0.0;
      expect(shapeOf(tester, 0).bottom.width, dividerThickness);
    });

    testWidgets('המפריד בצבע המפריד של הנושא ולא בצבע מקודד', (tester) async {
      await pumpTwo(tester);

      final dividerColor = Theme.of(
        tester.element(find.byType(SelectedLineLinksView)),
      ).dividerColor;
      expect(shapeOf(tester, 0).bottom.color, dividerColor);
    });

    testWidgets('הרחבת פריט אינה מוסיפה גבול עליון', (tester) async {
      await pumpTwo(tester);

      await tester.tap(find.text('ראשונים א'));
      await tester.pumpAndSettle();

      expect(shapeOf(tester, 0).top.style, BorderStyle.none);
    });
  });

  // הפאנל יורש את רקע המסך, בדיוק כמו פאנל בחירת המפרשים. צביעת surface
  // מקומית יצרה שני גוונים בתוך אותו פאנל (ובמצב כהה — פער גדול מכך).
  group('רקע הרשימה', () {
    setUp(_seedEras);
    tearDown(CommentaryService.clearEraCache);

    testWidgets('פריטי הרשימה אינם צובעים רקע משלהם', (tester) async {
      await _pumpView(
        tester,
        links: [
          _link(title: 'ראשונים א', type: 'REFERENCE'),
          _link(title: 'אחרונים א', type: 'QUOTATION'),
        ],
      );

      final tiles = tester.widgetList<ExpansionTile>(
        find.byType(ExpansionTile),
      );
      expect(tiles, hasLength(2));
      for (final tile in tiles) {
        expect(tile.backgroundColor, isNull);
        expect(tile.collapsedBackgroundColor, isNull);
      }
    });

    testWidgets('הרשימה אינה עטופה ב-Container צבוע', (tester) async {
      await _pumpView(
        tester,
        links: [_link(title: 'ראשונים א', type: 'REFERENCE')],
      );

      final colored = tester
          .widgetList<Container>(find.byType(Container))
          .where((container) => container.color != null);
      expect(colored, isEmpty);
    });

    testWidgets('גם מסך "אין קישורים" בלי רקע צבוע', (tester) async {
      await _pumpView(tester, links: const []);

      expect(find.text('לא נמצאו קישורים לקטע הנבחר'), findsOneWidget);
      final colored = tester
          .widgetList<Container>(find.byType(Container))
          .where((container) => container.color != null);
      expect(colored, isEmpty);
    });
  });

  group('CommentaryService.linkChipKey', () {
    setUp(_seedEras);
    tearDown(CommentaryService.clearEraCache);

    test('קישור לבראשית מקובץ תחת "תורה שבכתב" ולא תחת "לא מסווג"', () {
      final key = CommentaryService.linkChipKey(
        _link(title: 'בראשית', type: 'REFERENCE'),
      );

      expect(key, 'ERA:TORAHSHEBICHTAV');
      expect(CommentaryService.chipKeyLabel(key), 'תורה שבכתב');
    });

    test('סוג ייעודי אינו מושפע מדור ספר היעד', () {
      expect(
        CommentaryService.linkChipKey(
          _link(title: 'בראשית', type: 'EIN_MISHPAT'),
        ),
        'EIN_MISHPAT',
      );
    });
  });

  group('buildEraPreloadSignature', () {
    test('עולה בכל ניקוי מטמון', () {
      final before = CommentaryService.eraCacheVersion;
      CommentaryService.clearEraCache();
      expect(CommentaryService.eraCacheVersion, before + 1);
    });

    test('אותן כותרות אחרי clearEraCache מקבלות חתימה שונה', () {
      const titles = {'בראשית', 'ראשונים א'};
      final before = buildEraPreloadSignature(titles);
      CommentaryService.clearEraCache();
      expect(buildEraPreloadSignature(titles), isNot(before));
    });

    test('אותן כותרות בסדר שונה מקבלות חתימה זהה', () {
      expect(
        buildEraPreloadSignature({'ב', 'א'}),
        buildEraPreloadSignature({'א', 'ב'}),
      );
    });
  });

  group('CommentaryService.chipKeyLabel', () {
    test('מתרגם מפתחות דור וסוגי קישור כאחד, ללא מספרים', () {
      expect(CommentaryService.chipKeyLabel('ERA:RISHONIM'), 'ראשונים');
      expect(CommentaryService.chipKeyLabel('ERA:ACHARONIM'), 'אחרונים');
      expect(CommentaryService.chipKeyLabel('ERA:MODERN'), 'מחברי זמננו');
      expect(CommentaryService.chipKeyLabel('EIN_MISHPAT'), 'עין משפט');
      expect(CommentaryService.chipKeyLabel('MYSTERY_TYPE'), 'MYSTERY_TYPE');
    });

    test('מפתח דור לא-מוכר אינו קורס ונופל לתווית הגולמית', () {
      expect(CommentaryService.chipKeyLabel('ERA:BOGUS'), 'ERA:BOGUS');
    });

    test('דור "other" נקרא "ספרים נוספים" בפאנל הקישורים', () {
      expect(CommentaryService.chipKeyLabel('ERA:OTHER'), 'ספרים נוספים');
      expect(CommentaryEra.other.linkPanelName, 'ספרים נוספים');
    });

    test('פאנל המפרשים ממשיך להשתמש ב"שאר מפרשים"', () {
      expect(CommentaryEra.other.hebrewName, 'שאר מפרשים');
      for (final era in CommentaryEra.values) {
        if (era == CommentaryEra.other) continue;
        expect(era.linkPanelName, era.hebrewName, reason: era.name);
      }
    });
  });
}
