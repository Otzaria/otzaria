import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';
import 'package:otzaria/widgets/lists/items_list_view.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

class _Book {
  final String title;
  const _Book(this.title);
}

class _Item {
  final String ref;
  final String? workspaceName;
  final String? title;
  const _Item(this.ref, {this.workspaceName, this.title});
  _Book get book => _Book(title ?? ref);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // בדסקטופ החיפוש מקבל פוקוס בפתיחה, והחיצים פועלים מיד.
  final desktop = TargetPlatformVariant.only(TargetPlatform.windows);

  const items = [
    _Item('שבת עד:', workspaceName: 'גמרא'),
    _Item('ברכות ב.', workspaceName: 'גמרא'),
    _Item('הלכות שבת', workspaceName: 'הלכה'),
  ];

  Widget buildWidget({
    List<dynamic> testItems = items,
    bool Function(dynamic)? additionalFilter,
    String Function(dynamic)? searchKeyBuilder,
    void Function(BuildContext, dynamic, int)? onItemTap,
    String? Function(dynamic)? subtitleBuilder,
    double? width,
    void Function(dynamic item, int newIndex)? onReorder,
    TextDirection? direction,
    String? Function(dynamic)? groupKeyBuilder,
    bool reorderEdgeLine = false,
  }) {
    Widget child = ItemsListView(
      items: testItems,
      onItemTap: onItemTap ?? (_, _, _) {},
      onReorder: onReorder,
      reorderEdgeLine: reorderEdgeLine,
      groupKeyBuilder: groupKeyBuilder,
      groupTitleBuilder: groupKeyBuilder,
      hintText: 'חיפוש...',
      emptyText: 'ריק',
      notFoundText: 'לא נמצא',
      additionalFilter: additionalFilter,
      searchKeyBuilder: searchKeyBuilder,
      subtitleBuilder: subtitleBuilder,
    );
    if (direction != null) {
      child = Directionality(textDirection: direction, child: child);
    }
    if (width != null) {
      child = Center(
        child: SizedBox(width: width, child: child),
      );
    }
    return MaterialApp(
      home: Scaffold(body: child),
    );
  }

  double yOf(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  group('ItemsListView', () {
    testWidgets('מציג את כל הפריטים כשאין additionalFilter', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildWidget());
      await tester.pump();

      expect(find.text('שבת עד:'), findsOneWidget);
      expect(find.text('ברכות ב.'), findsOneWidget);
      expect(find.text('הלכות שבת'), findsOneWidget);
    });

    testWidgets('additionalFilter מסנן פריטים לפי תנאי', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        buildWidget(
          additionalFilter: (item) => item.workspaceName == 'גמרא',
        ),
      );
      await tester.pump();

      expect(find.text('שבת עד:'), findsOneWidget);
      expect(find.text('ברכות ב.'), findsOneWidget);
      expect(find.text('הלכות שבת'), findsNothing);
    });

    testWidgets(
      'additionalFilter שמחזיר false לכל הפריטים מציג את הודעת המצב הריק '
      '(לא "לא נמצא")',
      (tester) async {
        // הסינון לא מטעמי חיפוש המשתמש, אלא בגלל שאין פריטים תואמים. לכן צריך
        // להציג את emptyText (למשל "אין סימניות בספר זה") ולא את notFoundText
        // שמיועד לחיפוש שלא הניב תוצאות.
        await tester.binding.setSurfaceSize(const Size(800, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          buildWidget(
            additionalFilter: (_) => false,
          ),
        );
        await tester.pump();

        expect(find.text('ריק'), findsOneWidget);
        expect(find.text('לא נמצא'), findsNothing);
        expect(find.text('שבת עד:'), findsNothing);
        // שדה החיפוש נשאר במקומו, כדי שהחלונית לא תקפוץ בין לשוניות.
        expect(find.byType(TextField), findsOneWidget);
      },
    );

    testWidgets(
      'additionalFilter משאיר פריטים אבל חיפוש לא מניב תוצאות - מציג "לא נמצא"',
      (tester) async {
        // וידוא ש-notFoundText עדיין מופיע כשהמשתמש מקליד חיפוש שאינו תואם, גם
        // בנוכחות additionalFilter.
        await tester.binding.setSurfaceSize(const Size(800, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          buildWidget(
            additionalFilter: (item) => item.workspaceName == 'גמרא',
          ),
        );
        await tester.pump();

        await tester.enterText(find.byType(TextField).first, 'אין-כזה-טקסט');
        await tester.pump();

        expect(find.text('לא נמצא'), findsOneWidget);
        expect(find.text('ריק'), findsNothing);
      },
    );

    testWidgets('searchKeyBuilder מאפשר חיפוש לפי workspaceName', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        buildWidget(
          searchKeyBuilder: (item) =>
              '${item.ref as String} ${item.workspaceName as String? ?? ''}',
        ),
      );
      await tester.pump();

      await tester.enterText(find.byType(TextField).first, 'הלכה');
      await tester.pump();

      expect(find.text('הלכות שבת'), findsOneWidget);
      expect(find.text('שבת עד:'), findsNothing);
      expect(find.text('ברכות ב.'), findsNothing);
    });

    testWidgets('ללא searchKeyBuilder - workspaceName לא נכלל בחיפוש', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildWidget());
      await tester.pump();

      // 'גמרא' מופיע רק ב-workspaceName, לא ב-ref
      await tester.enterText(find.byType(TextField).first, 'גמרא');
      await tester.pump();

      expect(find.text('לא נמצא'), findsOneWidget);
      expect(find.text('שבת עד:'), findsNothing);
      expect(find.text('ברכות ב.'), findsNothing);
    });

    testWidgets('additionalFilter ו-searchKeyBuilder פועלים יחדיו', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        buildWidget(
          additionalFilter: (item) => item.workspaceName == 'גמרא',
          searchKeyBuilder: (item) =>
              '${item.ref as String} ${item.workspaceName as String? ?? ''}',
        ),
      );
      await tester.pump();

      // additionalFilter לגמרא בלבד
      expect(find.text('שבת עד:'), findsOneWidget);
      expect(find.text('ברכות ב.'), findsOneWidget);
      expect(find.text('הלכות שבת'), findsNothing);

      // חיפוש טקסט על גבי הסינון
      await tester.enterText(find.byType(TextField).first, 'שבת');
      await tester.pump();

      expect(find.text('שבת עד:'), findsOneWidget);
      expect(find.text('ברכות ב.'), findsNothing);
      expect(find.text('הלכות שבת'), findsNothing);
    });

    group('groupKeyBuilder ו-groupTitleBuilder', () {
      Widget buildGrouped({
        required List<_Item> testItems,
        String? Function(dynamic)? groupKeyBuilder,
        String? Function(dynamic)? groupTitleBuilder,
        Comparator<dynamic>? itemSortComparator,
        void Function(BuildContext, dynamic, int)? onItemTap,
      }) {
        return MaterialApp(
          home: Scaffold(
            body: ItemsListView(
              items: testItems,
              onItemTap: onItemTap ?? (_, _, _) {},
              hintText: 'חיפוש',
              emptyText: 'ריק',
              notFoundText: 'לא נמצא',
              groupKeyBuilder: groupKeyBuilder,
              groupTitleBuilder: groupTitleBuilder,
              itemSortComparator: itemSortComparator,
            ),
          ),
        );
      }

      const interleaved = [
        _Item('שבת עד:', workspaceName: 'גמרא'),
        _Item('הלכות שבת', workspaceName: 'הלכה'),
        _Item('ברכות ב.', workspaceName: 'גמרא'),
      ];

      void expectGrouped(WidgetTester tester) {
        expect(yOf(tester, 'שבת עד:'), lessThan(yOf(tester, 'ברכות ב.')));
        expect(yOf(tester, 'ברכות ב.'), lessThan(yOf(tester, 'הלכות שבת')));
      }

      testWidgets('groupKeyBuilder מקבץ פריטים מעורבבים לפי מפתח', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(800, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          buildGrouped(
            testItems: interleaved,
            groupKeyBuilder: (item) => (item as _Item).workspaceName,
          ),
        );
        await tester.pump();

        expectGrouped(tester);
      });

      testWidgets('groupTitleBuilder מציג כותרת מעל כל קבוצה', (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          buildGrouped(
            testItems: items,
            groupKeyBuilder: (item) => (item as _Item).workspaceName,
            groupTitleBuilder: (item) => (item as _Item).workspaceName,
          ),
        );
        await tester.pump();

        expect(find.text('גמרא'), findsOneWidget);
        expect(find.text('הלכה'), findsOneWidget);
      });

      testWidgets('groupTitleBuilder שמחזיר null לא מציג כותרת', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(800, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          buildGrouped(
            testItems: interleaved,
            groupKeyBuilder: (item) => (item as _Item).workspaceName,
            groupTitleBuilder: (_) => null,
          ),
        );
        await tester.pump();

        expectGrouped(tester);
        expect(find.byType(CompactListHeader), findsNothing);
        expect(find.text('גמרא'), findsNothing);
        expect(find.text('הלכה'), findsNothing);
      });

      testWidgets('פריטים עם אותו groupKey תחת כותרת אחת', (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        const allGemara = [
          _Item('שבת עד:', workspaceName: 'גמרא'),
          _Item('ברכות ב.', workspaceName: 'גמרא'),
          _Item('ברכות ג.', workspaceName: 'גמרא'),
        ];

        await tester.pumpWidget(
          buildGrouped(
            testItems: allGemara,
            groupKeyBuilder: (item) => (item as _Item).workspaceName,
            groupTitleBuilder: (item) => (item as _Item).workspaceName,
          ),
        );
        await tester.pump();

        expect(find.byType(CompactListHeader), findsOneWidget);
      });
    });

    group('itemSortComparator', () {
      testWidgets('ממיין פריטים לפי הקריטריון לפני הצגה', (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        const unsorted = [
          _Item('ג-שלישי'),
          _Item('א-ראשון'),
          _Item('ב-שני'),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ItemsListView(
                items: unsorted,
                onItemTap: (_, _, _) {},
                hintText: 'חיפוש',
                emptyText: 'ריק',
                notFoundText: 'לא נמצא',
                itemSortComparator: (a, b) =>
                    (a.ref as String).compareTo(b.ref as String),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('א-ראשון'), findsOneWidget);
        expect(find.text('ב-שני'), findsOneWidget);
        expect(find.text('ג-שלישי'), findsOneWidget);
        // הסדר על המסך הוא סדר המיון, ולא סדר הקלט (ג, א, ב).
        final first = tester.getTopLeft(find.text('א-ראשון')).dy;
        final second = tester.getTopLeft(find.text('ב-שני')).dy;
        final third = tester.getTopLeft(find.text('ג-שלישי')).dy;
        expect(first, lessThan(second));
        expect(second, lessThan(third));
      });

      testWidgets('שומר את originalIndex אחרי מיון', (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        // לפני מיון: index 0='ג', 1='א', 2='ב'
        const unsorted = [
          _Item('ג-שלישי'),
          _Item('א-ראשון'),
          _Item('ב-שני'),
        ];

        int? tappedIndex;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ItemsListView(
                items: unsorted,
                onItemTap: (_, _, i) => tappedIndex = i,
                hintText: 'חיפוש',
                emptyText: 'ריק',
                notFoundText: 'לא נמצא',
                itemSortComparator: (a, b) =>
                    (a.ref as String).compareTo(b.ref as String),
              ),
            ),
          ),
        );
        await tester.pump();

        // אחרי מיון: א-ראשון (originalIndex=1) מופיע ראשון
        await tester.tap(find.text('א-ראשון'));
        await tester.pump();

        expect(
          tappedIndex,
          1,
          reason: 'originalIndex צריך להיות 1 (מיקום לפני מיון), לא 0',
        );
      });
    });

    testWidgets(
      'onItemTap מקבל את originalIndex הנכון גם כשאותו אובייקט מופיע פעמיים',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final duplicate = _Item('כפול', workspaceName: 'בדיקה');
        int? tappedIndex;

        await tester.pumpWidget(
          buildWidget(
            testItems: [duplicate, duplicate, const _Item('אחר')],
            onItemTap: (_, _, originalIndex) => tappedIndex = originalIndex,
          ),
        );
        await tester.pump();

        await tester.tap(find.text('כפול').last);
        await tester.pump();

        expect(
          tappedIndex,
          1,
          reason:
              'כאשר אותו מופע מופיע יותר מפעם אחת, indexOf(item) תמיד מחזיר את ההופעה הראשונה. '
              'הווידג׳ט צריך לשמר את האינדקס המקורי של הרשומה שסוננה.',
        );
      },
    );
  });

  group('ItemsListView — פריסת ref ו-subtitle', () {
    // ref ו-subtitle מוצגים זה מתחת לזה (Column) בכל גודל מסך — בלי זה,
    // ב-Row(ref|subtitle|delete) ה-subtitle בלי הגבלת רוחב חוטף את כל המקום
    // של ref וטקסט ארוך מתקפל לתו-לשורה.
    const longRef = 'חזון איש, יורה דעה, סימן יב, סעיף ג';
    const subtitleText = 'שולחן עבודה 1';

    testWidgets('מסך רחב: subtitle מתחת ל-ref (Column)', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 768));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        buildWidget(
          testItems: [const _Item(longRef)],
          subtitleBuilder: (_) => subtitleText,
        ),
      );
      await tester.pump();

      final refBottom = tester.getBottomLeft(find.text(longRef)).dy;
      final subtitleTop = tester.getTopLeft(find.text(subtitleText)).dy;
      expect(
        subtitleTop,
        greaterThanOrEqualTo(refBottom),
        reason:
            'גם במסך רחב subtitle מוצג מתחת ל-ref כדי שלא ייאסף לרוחב '
            'ויקצץ את ref לכמה שורות',
      );
    });

    testWidgets('מסך צר: subtitle מתחת ל-ref (y גדול יותר)', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        buildWidget(
          testItems: [const _Item(longRef)],
          subtitleBuilder: (_) => subtitleText,
          width: 360,
        ),
      );
      await tester.pump();

      final refBottom = tester.getBottomLeft(find.text(longRef)).dy;
      final subtitleTop = tester.getTopLeft(find.text(subtitleText)).dy;
      expect(
        subtitleTop,
        greaterThanOrEqualTo(refBottom),
        reason: 'subtitle צריך להופיע מתחת ל-ref בפריסת מסך צר',
      );
    });

    testWidgets('מסך צר: ref ארוך תופס רוחב מלא ולא מתקפל לתו-לשורה', (
      tester,
    ) async {
      // בלי 2 השורות, מקום ה-Expanded של ref מצטמצם ל~30 פיקסל ועלול לקרוס.
      // אנו מוודאים שהוא מקבל לפחות 200 פיקסל רוחב.
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        buildWidget(
          testItems: [const _Item(longRef)],
          subtitleBuilder: (_) => subtitleText,
          width: 360,
        ),
      );
      await tester.pump();

      final refWidth = tester.getSize(find.text(longRef)).width;
      expect(
        refWidth,
        greaterThan(200),
        reason:
            'במסך צר ל-ref צריך להיות רוחב סביר; בלי הפריסה הדו-שורתית '
            'ה-Row היה דוחס אותו לרוחב של תו אחד.',
      );
    });

    testWidgets('מסך צר ללא subtitle: ref ממשיך להיות מוצג בשורה אחת', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        buildWidget(
          testItems: [const _Item(longRef)],
          // ללא subtitleBuilder אין שורה שנייה כלל
          width: 360,
        ),
      );
      await tester.pump();

      expect(find.text(longRef), findsOneWidget);
      expect(find.text(subtitleText), findsNothing);
    });
  });

  group('ItemsListView — חיפוש גמיש ודירוג', () {
    Widget buildSearchable(
      List<dynamic> testItems, {
      bool grouped = false,
      bool groupWhileSearching = true,
      List<String>? Function(dynamic)? aliases,
      bool Function(dynamic)? additionalFilter,
      void Function(int originalIndex)? onTap,
    }) {
      return MaterialApp(
        home: Scaffold(
          body: ItemsListView(
            items: testItems,
            onItemTap: (_, _, index) => onTap?.call(index),
            hintText: 'חיפוש...',
            emptyText: 'ריק',
            notFoundText: 'לא נמצא',
            groupKeyBuilder: grouped
                ? (item) => (item as _Item).workspaceName
                : null,
            groupTitleBuilder: grouped
                ? (item) => 'קבוצה ${(item as _Item).workspaceName}'
                : null,
            groupWhileSearching: groupWhileSearching,
            additionalFilter: additionalFilter,
            searchAliasesBuilder: aliases,
            searchTitleBuilder: (item) => (item as _Item).book.title,
          ),
        ),
      );
    }

    double y(WidgetTester tester, String text) =>
        tester.getTopLeft(find.text(text)).dy;

    Future<void> search(WidgetTester tester, String query) async {
      await tester.enterText(find.byType(TextField), query);
      await tester.pump();
    }

    const ranked = [
      _Item('משנה ברכות א', workspaceName: 'א'),
      _Item('ברכות ב', workspaceName: 'ב'),
      _Item('שבת ב', workspaceName: 'א'),
    ];

    testWidgets('כתיב חלופי בכותרת בלבד ומילולי לפניו', (tester) async {
      await tester.pumpWidget(
        buildSearchable(const [
          _Item('שורש א'),
          _Item('ספר השרש א'),
          _Item('משנה תורה הלכות שורש', title: 'משנה תורה'),
        ]),
      );
      await search(tester, 'שרש');
      expect(find.text('משנה תורה הלכות שורש'), findsNothing);
      expect(y(tester, 'ספר השרש א'), lessThan(y(tester, 'שורש א')));
    });

    testWidgets('מפתחות מתעדכנים כשה-builder משתנה עם אותה רשימה', (
      tester,
    ) async {
      await tester.pumpWidget(buildWidget(searchKeyBuilder: (_) => 'ראשון'));
      await search(tester, 'ראשון');
      expect(find.text('שבת עד:'), findsOneWidget);
      await tester.pumpWidget(buildWidget(searchKeyBuilder: (_) => 'שני'));
      await tester.pump();
      expect(find.text('שבת עד:'), findsNothing);
      await search(tester, 'שני');
      expect(find.text('שבת עד:'), findsOneWidget);
    });

    testWidgets('כינויים שנוספו והוסרו מתעדכנים בלי להחליף items', (
      tester,
    ) async {
      List<String>? aliases;
      Widget build() => buildSearchable(ranked, aliases: (_) => aliases);
      await tester.pumpWidget(build());
      await search(tester, 'כינוי');
      expect(find.text('ברכות ב'), findsNothing);
      aliases = ['כינוי'];
      await tester.pumpWidget(build());
      await tester.pump();
      expect(find.text('ברכות ב'), findsOneWidget);
      aliases.clear();
      await tester.pumpWidget(build());
      await tester.pump();
      expect(find.text('ברכות ב'), findsNothing);
    });

    testWidgets('שאילתה ריקה — סדר הקלט וכותרות הקבוצות', (tester) async {
      await tester.pumpWidget(buildSearchable(ranked, grouped: true));
      await tester.pump();

      expect(y(tester, 'משנה ברכות א'), lessThan(y(tester, 'ברכות ב')));
      expect(find.text('קבוצה א'), findsOneWidget);
      expect(find.text('קבוצה ב'), findsOneWidget);
    });

    testWidgets('התאמה מתחילת המפתח מעל פריט חדש יותר', (tester) async {
      await tester.pumpWidget(buildSearchable(ranked));
      await search(tester, 'ברכות');

      expect(y(tester, 'ברכות ב'), lessThan(y(tester, 'משנה ברכות א')));
      expect(find.text('שבת ב'), findsNothing);
    });

    testWidgets('שוויון בדרגה — הסדר המקורי נשמר', (tester) async {
      await tester.pumpWidget(
        buildSearchable(const [_Item('ברכות ג'), _Item('ברכות ב')]),
      );
      await search(tester, 'ברכות');

      expect(y(tester, 'ברכות ג'), lessThan(y(tester, 'ברכות ב')));
    });

    testWidgets('groupWhileSearching: false מסתיר כותרות בזמן חיפוש בלבד', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildSearchable(ranked, grouped: true, groupWhileSearching: false),
      );
      await tester.pump();
      expect(find.text('קבוצה א'), findsOneWidget);

      await search(tester, 'ברכות');
      expect(find.text('קבוצה א'), findsNothing);
      expect(find.text('קבוצה ב'), findsNothing);
      expect(y(tester, 'ברכות ב'), lessThan(y(tester, 'משנה ברכות א')));

      await search(tester, '');
      expect(find.text('קבוצה א'), findsOneWidget);
      expect(y(tester, 'משנה ברכות א'), lessThan(y(tester, 'ברכות ב')));
    });

    testWidgets('חצים ו-Enter עוברים לפי הסדר החזותי', (tester) async {
      int? tapped;
      // הדירוג: 0, 1, 2; הקיבוץ מציג 0, 2 (קבוצה א) ואז 1.
      await tester.pumpWidget(
        buildSearchable(
          const [
            _Item('ברכות ב', workspaceName: 'א'),
            _Item('ברכות ג', workspaceName: 'ב'),
            _Item('משנה ברכות', workspaceName: 'א'),
          ],
          grouped: true,
          onTap: (index) => tapped = index,
        ),
      );
      await tester.pump();
      await search(tester, 'ברכות');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(tapped, 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(tapped, 2);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(tapped, 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(tapped, 2);

      await search(tester, 'ברכות ג');
      tapped = null;
      // בלי שורה מסומנת Enter פותח את התוצאה הראשונה של החיפוש.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(tapped, 1);
    });

    testWidgets('PageDown ו-PageUp משדה החיפוש מזיזים את הסימון במסך', (
      tester,
    ) async {
      int? tapped;
      await tester.pumpWidget(
        buildSearchable(
          [for (var i = 0; i < 100; i++) _Item('ספר $i')],
          onTap: (index) => tapped = index,
        ),
      );
      await tester.pump();
      await search(tester, 'ספר');
      Future<int?> openAfter(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        return tapped;
      }

      final first = (await openAfter(LogicalKeyboardKey.pageDown))!;
      expect(first, greaterThan(3));
      final second = (await openAfter(LogicalKeyboardKey.pageDown))!;
      expect(second, greaterThan(first + 3));
      expect(find.text('ספר $second'), findsOneWidget);
      expect(await openAfter(LogicalKeyboardKey.pageUp), lessThan(second));
      for (var i = 0; i < 40; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pumpAndSettle();
      }
      expect(await openAfter(LogicalKeyboardKey.pageDown), 99);
    });

    testWidgets('הבחירה נשמרת כשהסינון משנה את סדר הקבוצות', (
      tester,
    ) async {
      int? tapped;
      Widget build({bool filtered = false}) => buildSearchable(
        ranked,
        grouped: true,
        additionalFilter: filtered ? (item) => item != ranked.first : null,
        onTap: (index) => tapped = index,
      );
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);

      await tester.pumpWidget(build(filtered: true));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(tapped, 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(tapped, 1);
    }, variant: desktop);

    testWidgets('הבחירה מתאפסת לאחר שהסינון מרוקן את הרשימה', (tester) async {
      int? tapped;
      Widget build({bool empty = false}) => buildWidget(
        additionalFilter: empty ? (_) => false : null,
        onItemTap: (_, _, index) => tapped = index,
      );
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpWidget(build(empty: true));
      await tester.pumpWidget(build());
      await tester.showKeyboard(find.byType(TextField));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(tapped, isNull);
    }, variant: desktop);

    testWidgets('Down באחרונה מחזיר אותה לתצוגה גם כשהמסך במנוחה', (
      tester,
    ) async {
      EditableText.debugDeterministicCursor = true;
      addTearDown(() => EditableText.debugDeterministicCursor = false);
      int? tapped;
      await tester.pumpWidget(
        buildSearchable(
          List.generate(20, (index) => _Item('ספר $index')),
          onTap: (index) => tapped = index,
        ),
      );
      await tester.pumpAndSettle();
      for (var index = 0; index < 20; index++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(tapped, 19);

      // גלילה בלי שינוי הבחירה או איבוד המיקוד בשדה החיפוש.
      final list = tester.widget<ScrollablePositionedList>(
        find.byType(ScrollablePositionedList),
      );
      list.itemScrollController!.jumpTo(index: 0);
      await tester.pumpAndSettle();
      // ממתינים לסיום הבהוב הסמן, כדי שרק הניווט יוכל לתזמן פריים
      // שיריץ את בדיקת הנראות.
      for (var tick = 0; tick < 20; tick++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
      );
      expect(find.text('ספר 19').hitTestable(), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pumpAndSettle();
      expect(find.text('ספר 19').hitTestable(), findsOneWidget);
      tapped = null;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(tapped, 19);
    }, variant: desktop);

    testWidgets('סינון שמסיר את הבחירה מאפס אותה ומאפשר ניווט מחדש', (
      tester,
    ) async {
      int? tapped;
      Widget build({bool filtered = false}) => buildWidget(
        additionalFilter: filtered ? (item) => item.ref != 'הלכות שבת' : null,
        onItemTap: (_, _, index) => tapped = index,
      );
      await tester.pumpWidget(build());
      await tester.pump();
      for (var index = 0; index < 3; index++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(tapped, 2);

      await tester.pumpWidget(build(filtered: true));
      await tester.pump();
      expect(tester.takeException(), isNull);
      tapped = null;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(tapped, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(tapped, 0);
    }, variant: desktop);

    testWidgets('חצי מקלדת לא מריצים מחדש סינון ומפתחות חיפוש', (
      tester,
    ) async {
      var filterCalls = 0;
      var searchKeyCalls = 0;
      var subtitleCalls = 0;
      final manyItems = List<dynamic>.generate(
        80,
        (index) => _Item('ספר $index', workspaceName: 'קבוצה'),
      );

      await tester.pumpWidget(
        buildWidget(
          testItems: manyItems,
          additionalFilter: (_) {
            filterCalls++;
            return true;
          },
          searchKeyBuilder: (item) {
            searchKeyCalls++;
            return (item as _Item).ref;
          },
          subtitleBuilder: (_) {
            subtitleCalls++;
            return 'תיאור';
          },
        ),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, 'ספר');
      await tester.pump();

      final filterCallsBeforeArrows = filterCalls;
      final searchKeyCallsBeforeArrows = searchKeyCalls;
      final subtitleCallsBeforeArrows = subtitleCalls;

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();

      expect(filterCalls, filterCallsBeforeArrows);
      expect(searchKeyCalls, searchKeyCallsBeforeArrows);
      expect(subtitleCalls, subtitleCallsBeforeArrows);
    });

    testWidgets('Enter אחרי חץ ראשון פותח את התוצאה העליונה', (tester) async {
      int? tapped;
      await tester.pumpWidget(
        buildSearchable(
          ranked,
          grouped: true,
          groupWhileSearching: false,
          onTap: (index) => tapped = index,
        ),
      );
      await tester.pump();
      await search(tester, 'ברכות');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(tapped, 1);
    });

    testWidgets('פריט נמצא לפי כינוי, מתחת להתאמה מילולית', (tester) async {
      await tester.pumpWidget(
        buildSearchable(
          const [_Item('משנה תורה הלכות שבת'), _Item('רמבם על המשנה')],
          aliases: (item) =>
              (item as _Item).ref.startsWith('משנה תורה') ? ['רמבם'] : null,
        ),
      );
      await search(tester, 'רמבם');

      expect(find.text('משנה תורה הלכות שבת'), findsOneWidget);
      expect(
        y(tester, 'רמבם על המשנה'),
        lessThan(y(tester, 'משנה תורה הלכות שבת')),
      );
    });
  });

  group('סידור ידני', () {
    testWidgets('בלי onReorder (היסטוריה, סימניות) אין ידית גרירה', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildWidget());
      await tester.pump();

      expect(find.byType(CompactListRow), findsNWidgets(3));
      expect(
        find.byIcon(FluentIcons.re_order_dots_vertical_24_regular),
        findsNothing,
      );
    });

    testWidgets('בלי onReorder הריווח של הרשימה לא השתנה: 8 מכל צד', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildWidget());
      await tester.pump();

      final list = tester.getRect(find.byType(ScrollablePositionedList));
      final row = tester.getRect(find.byType(CompactListRow).first);
      expect(row.left - list.left, 8);
      expect(list.right - row.right, 8);
      expect(row.top - list.top, 8);
    });

    for (final direction in TextDirection.values) {
      group(direction.name, () {
        final dots = find.byIcon(FluentIcons.re_order_dots_vertical_24_regular);

        Future<Rect> pumpList(
          WidgetTester tester, {
          void Function(dynamic item, int newIndex)? onReorder,
          List<dynamic> testItems = items,
          String? Function(dynamic)? groupKeyBuilder,
          bool reorderEdgeLine = false,
        }) async {
          await tester.binding.setSurfaceSize(const Size(800, 600));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await tester.pumpWidget(
            buildWidget(
              direction: direction,
              onReorder: onReorder,
              testItems: testItems,
              groupKeyBuilder: groupKeyBuilder,
              reorderEdgeLine: reorderEdgeLine,
            ),
          );
          await tester.pump();
          return tester.getRect(find.byType(ScrollablePositionedList));
        }

        /// המרחק מקצה ההתחלה של הרשימה (ימין ב-RTL, שמאל ב-LTR).
        double fromStart(Rect list, double x) =>
            direction == TextDirection.rtl ? list.right - x : x - list.left;

        /// הקצה של השורה בצד ההתחלה, והקצה שלה בצד הסוף.
        (double, double) edgesOf(Rect list, Rect r) =>
            direction == TextDirection.rtl
            ? (list.right - r.right, r.left - list.left)
            : (r.left - list.left, list.right - r.right);

        List<Rect> rowRects(WidgetTester tester) => [
          for (final e in find.byType(CompactListRow).evaluate())
            tester.getRect(find.byWidget(e.widget)),
        ];

        for (final line in [false, true]) {
          // בלי קו: 1, תיבת הנקודות (16), 1, והרקע ב-18. מתחת לקו של
          // החלונית (1) הכול זז פנימה ב-1.
          final lineWidth = line ? 1.0 : 0.0;
          testWidgets(
            'מהקצה${line ? ' (מתחת לקו של החלונית)' : ''}: ריווח נקי, '
            'הנקודות, אותו ריווח נקי, ורק אז הרקע של השורה; בסוף 8',
            (tester) async {
              final list = await pumpList(
                tester,
                onReorder: (_, _) {},
                reorderEdgeLine: line,
              );
              expect(dots, findsNWidgets(3));
              final rows = rowRects(tester);
              for (var i = 0; i < 3; i++) {
                final icon = tester.getRect(dots.at(i));
                expect(tester.getSize(dots.at(i)).width, 16);
                final iconStart = fromStart(
                  list,
                  direction == TextDirection.rtl ? icon.right : icon.left,
                );
                expect(iconStart, lineWidth + 1, reason: 'שורה $i');
                final (start, end) = edgesOf(list, rows[i]);
                expect(start, lineWidth + 18, reason: 'שורה $i');
                expect(end, 8, reason: 'שורה $i');
                // הדיו של שש הנקודות בתיבה: 4.67 עד 11.33. הריווח הנקי מהקצה
                // (או מהקו) לנקודות שווה לריווח הנקי מהנקודות לרקע, וגדול
                // מ-3.67 שהיה מתחת לקו.
                final outer = iconStart + 4.67 - lineWidth;
                final inner = start - (iconStart + 11.33);
                expect(outer, closeTo(inner, 0.01), reason: 'שורה $i');
                expect(outer, greaterThan(5));
                expect(tester.getCenter(dots.at(i)).dy, rows[i].center.dy);
              }
            },
          );
        }

        testWidgets('בחיפוש הידיות נעלמות והשורות לא זזות', (tester) async {
          final list = await pumpList(tester, onReorder: (_, _) {});
          final before = tester.getRect(find.text('הלכות שבת'));
          final rowBefore = tester.getRect(
            find.ancestor(
              of: find.text('הלכות שבת'),
              matching: find.byType(CompactListRow),
            ),
          );
          await tester.enterText(find.byType(TextField).first, 'הלכות');
          await tester.pump();
          expect(dots, findsNothing);
          final rowAfter = tester.getRect(
            find.ancestor(
              of: find.text('הלכות שבת'),
              matching: find.byType(CompactListRow),
            ),
          );
          expect(edgesOf(list, rowAfter), edgesOf(list, rowBefore));
          expect(
            tester.getRect(find.text('הלכות שבת')).width,
            before.width,
          );
          expect(
            fromStart(
              list,
              direction == TextDirection.rtl
                  ? tester.getRect(find.text('הלכות שבת')).right
                  : tester.getRect(find.text('הלכות שבת')).left,
            ),
            fromStart(
              list,
              direction == TextDirection.rtl ? before.right : before.left,
            ),
          );
        });

        testWidgets('כותרת קבוצה מתיישרת עם התוכן של השורות', (tester) async {
          final list = await pumpList(
            tester,
            onReorder: (_, _) {},
            groupKeyBuilder: (item) => (item as _Item).workspaceName,
          );
          final header = tester.getRect(find.text('גמרא'));
          final title = tester.getRect(find.text('שבת עד:'));
          double startOf(Rect r) => fromStart(
            list,
            direction == TextDirection.rtl ? r.right : r.left,
          );
          expect(startOf(header), startOf(title));
          final (start, _) = edgesOf(list, rowRects(tester).first);
          expect(start, 18);
        });

        testWidgets('שורה אחת: אין ידית, והשורה 8 מהקצה כמו בלי סידור', (
          tester,
        ) async {
          final list = await pumpList(
            tester,
            onReorder: (_, _) {},
            testItems: [items.first],
          );
          expect(dots, findsNothing);
          expect(edgesOf(list, rowRects(tester).single), (8.0, 8.0));
        });

        testWidgets('גרירה שמתחילה ברווח שלפני השורה, בקצה הרשימה', (
          tester,
        ) async {
          final moves = <(Object?, int)>[];
          final list = await pumpList(
            tester,
            onReorder: (item, i) => moves.add(((item as _Item).ref, i)),
          );
          final from = tester.getRect(find.byType(CompactListRow).at(2));
          final startX = direction == TextDirection.rtl
              ? list.right - 1
              : list.left + 1;
          final gesture = await tester.startGesture(
            Offset(startX, from.center.dy),
            kind: PointerDeviceKind.mouse,
          );
          await tester.pump(const Duration(milliseconds: 60));
          await gesture.moveBy(const Offset(0, -10));
          await tester.pump();
          await gesture.moveTo(tester.getCenter(find.text('שבת עד:')));
          await tester.pump();
          await gesture.up();
          await tester.pumpAndSettle();

          expect(moves, [('הלכות שבת', 0)]);
        });

        testWidgets(
          'גרירה ליד הקצה גוללת את הרשימה, והקו עובר לשורה שמתחת לסמן (#8467)',
          (tester) async {
            final moves = <(Object?, int)>[];
            final many = [for (var i = 0; i < 60; i++) _Item('פריט $i')];
            final list = await pumpList(
              tester,
              testItems: many,
              onReorder: (item, i) => moves.add(((item as _Item).ref, i)),
            );
            final x = direction == TextDirection.rtl
                ? list.right - 1
                : list.left + 1;
            double topOf(String text) => find.text(text).evaluate().isEmpty
                ? double.negativeInfinity
                : tester.getTopLeft(find.text(text)).dy;
            // השורה שהקו מסמן: הרקע של יעד הגרירה, עם קו עליון או תחתון.
            String? marked() {
              for (final e in find.byType(DecoratedBox).evaluate()) {
                final d = (e.widget as DecoratedBox).decoration;
                if (d is! BoxDecoration || d.border == null) continue;
                final rows = find.descendant(
                  of: find.byWidget(e.widget),
                  matching: find.byType(CompactListRow),
                );
                if (rows.evaluate().isEmpty) continue;
                for (final item in many) {
                  if (find
                      .descendant(of: rows.first, matching: find.text(item.ref))
                      .evaluate()
                      .isNotEmpty) {
                    return item.ref;
                  }
                }
              }
              return null;
            }

            String? underPointer(double y) {
              for (final item in many) {
                // לא הכותרת שבמשוב הגרירה.
                final f = find.descendant(
                  of: find.byType(CompactListRow),
                  matching: find.text(item.ref),
                );
                if (f.evaluate().isEmpty) continue;
                final row = tester.getRect(
                  find.ancestor(of: f, matching: find.byType(CompactListRow)),
                );
                if (y >= row.top && y < row.bottom) return item.ref;
              }
              return null;
            }

            final gesture = await tester.startGesture(
              Offset(x, tester.getCenter(find.text('פריט 0')).dy),
              kind: PointerDeviceKind.mouse,
            );
            await tester.pump(const Duration(milliseconds: 60));
            await gesture.moveBy(const Offset(0, 10));
            await tester.pump();
            final before = topOf('פריט 5');
            final nearBottom = list.bottom - 6;
            await gesture.moveTo(Offset(list.center.dx, nearBottom));
            for (var i = 0; i < 20; i++) {
              await tester.pump(const Duration(milliseconds: 16));
            }
            expect(topOf('פריט 5'), lessThan(before), reason: 'לא נגלל');
            // היעד נבדק אחרי הפריים שבו השורות זזו, והקו נבנה בפריים הבא.
            await tester.pump();
            expect(marked(), isNotNull);
            expect(marked(), underPointer(nearBottom));

            // מחוץ לאזור הקצה הגלילה נעצרת מיד.
            await gesture.moveTo(list.center);
            await tester.pump();
            final atMiddle = topOf('פריט 30');
            for (var i = 0; i < 20; i++) {
              await tester.pump(const Duration(milliseconds: 16));
            }
            expect(topOf('פריט 30'), atMiddle);

            // חזרה לקצה, עד סוף הרשימה: הגלילה נעצרת שם.
            await gesture.moveTo(Offset(list.center.dx, nearBottom));
            for (var i = 0; i < 1000; i++) {
              await tester.pump(const Duration(milliseconds: 16));
            }
            expect(find.text('פריט 59'), findsOneWidget);
            await tester.pump();
            // בסוף הרשימה הסמן ברווח שאחרי השורה האחרונה: אין יעד ואין קו.
            expect(marked(), underPointer(nearBottom));
            final last = tester.getCenter(
              find.descendant(
                of: find.byType(CompactListRow),
                matching: find.text('פריט 59'),
              ),
            );
            await gesture.moveTo(Offset(list.center.dx, last.dy));
            await tester.pump();
            await tester.pump();
            expect(marked(), 'פריט 59');
            await gesture.up();
            await tester.pump();
            final afterDrop = topOf('פריט 59');
            for (var i = 0; i < 20; i++) {
              await tester.pump(const Duration(milliseconds: 16));
            }
            expect(topOf('פריט 59'), afterDrop);
            await tester.pumpAndSettle();
            expect(moves, [('פריט 0', 59)]);
            expect(tester.takeException(), isNull);
          },
        );

        testWidgets('גלגלת העכבר גוללת בזמן גרירה, והקו עוקב (#8467)', (
          tester,
        ) async {
          final many = [for (var i = 0; i < 60; i++) _Item('פריט $i')];
          final list = await pumpList(
            tester,
            testItems: many,
            onReorder: (_, _) {},
          );
          final x = direction == TextDirection.rtl
              ? list.right - 1
              : list.left + 1;
          final gesture = await tester.startGesture(
            Offset(x, tester.getCenter(find.text('פריט 0')).dy),
            kind: PointerDeviceKind.mouse,
          );
          await tester.pump(const Duration(milliseconds: 60));
          await gesture.moveBy(const Offset(0, 10));
          await tester.pump();
          await gesture.moveTo(list.center);
          await tester.pump();
          final before = tester.getTopLeft(find.text('פריט 10')).dy;
          final pointer = TestPointer(99, PointerDeviceKind.mouse);
          await tester.sendEventToBinding(
            pointer.hover(list.center),
          );
          await tester.sendEventToBinding(pointer.scroll(const Offset(0, 120)));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 16));
          expect(tester.getTopLeft(find.text('פריט 10')).dy, lessThan(before));
          // הקו על השורה שמתחת לסמן אחרי הגלילה.
          final marks = find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).border != null,
          );
          expect(marks, findsOneWidget);
          final mark = tester.getRect(marks);
          expect(
            mark.top <= list.center.dy && mark.bottom > list.center.dy,
            isTrue,
            reason: '$mark',
          );
          await gesture.up();
          await tester.pumpAndSettle();
        });

        group('גלילה אוטומטית: מקרי קצה (#8467)', () {
          final many = [for (var i = 0; i < 60; i++) _Item('פריט $i')];
          double topOf(WidgetTester tester, String text) =>
              find.text(text).evaluate().isEmpty
              ? double.negativeInfinity
              : tester.getTopLeft(find.text(text).first).dy;
          Future<TestGesture> dragFrom(
            WidgetTester tester,
            Rect list,
            String ref,
          ) async {
            final x = direction == TextDirection.rtl
                ? list.right - 1
                : list.left + 1;
            final gesture = await tester.startGesture(
              Offset(x, tester.getCenter(find.text(ref)).dy),
              kind: PointerDeviceKind.mouse,
            );
            await tester.pump(const Duration(milliseconds: 60));
            await gesture.moveBy(const Offset(0, 10));
            await tester.pump();
            return gesture;
          }

          Future<void> frames(WidgetTester tester, int n) async {
            for (var i = 0; i < n; i++) {
              await tester.pump(const Duration(milliseconds: 16));
            }
          }

          testWidgets(
            'הרשימה נהרסת באמצע גלילה: אין חריגה, ואין גלילה אחר כך',
            (
              tester,
            ) async {
              final list = await pumpList(
                tester,
                testItems: many,
                onReorder: (_, _) {},
              );
              final gesture = await dragFrom(tester, list, 'פריט 0');
              await gesture.moveTo(Offset(list.center.dx, list.bottom - 6));
              await frames(tester, 10);
              await tester.pumpWidget(const SizedBox());
              await frames(tester, 10);
              await gesture.moveBy(const Offset(0, -3));
              await frames(tester, 5);
              await gesture.up();
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
            },
          );

          testWidgets('יציאה מהצד של הרשימה עוצרת את הגלילה', (
            tester,
          ) async {
            final list = await pumpList(
              tester,
              testItems: many,
              onReorder: (_, _) {},
            );
            final scrollable = tester.state<ScrollableState>(
              find
                  .descendant(
                    of: find.byType(ScrollablePositionedList),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            );
            final gesture = await dragFrom(tester, list, 'פריט 0');
            final y = list.bottom - 6;
            await gesture.moveTo(Offset(list.center.dx, y));
            await frames(tester, 10);
            expect(scrollable.position.pixels, greaterThan(0));
            await gesture.moveTo(Offset(list.left - 1, y));
            final offset = scrollable.position.pixels;
            await frames(tester, 10);
            expect(scrollable.position.pixels, offset);
            await gesture.up();
            await tester.pumpAndSettle();
          });

          testWidgets('ביטול הגרירה (pointer cancel) עוצר את הגלילה מיד', (
            tester,
          ) async {
            final moves = <int>[];
            final list = await pumpList(
              tester,
              testItems: many,
              onReorder: (_, i) => moves.add(i),
            );
            final gesture = await dragFrom(tester, list, 'פריט 0');
            await gesture.moveTo(Offset(list.center.dx, list.bottom - 6));
            await frames(tester, 10);
            await gesture.cancel();
            await tester.pump();
            final at = topOf(tester, 'פריט 20');
            await frames(tester, 30);
            expect(topOf(tester, 'פריט 20'), at);
            expect(moves, isEmpty);
            expect(tester.takeException(), isNull);
          });

          testWidgets('שחרור בקצה וגרירה חדשה מיד באמצע: אין גלילה שנשארה', (
            tester,
          ) async {
            final list = await pumpList(
              tester,
              testItems: many,
              onReorder: (_, _) {},
            );
            final g1 = await dragFrom(tester, list, 'פריט 0');
            await g1.moveTo(Offset(list.center.dx, list.bottom - 6));
            await frames(tester, 5);
            await g1.up();
            // בלי פריים באמצע: גרירה חדשה מיד.
            final visible = find
                .descendant(
                  of: find.byType(CompactListRow),
                  matching: find.textContaining('פריט '),
                )
                .evaluate()
                .map((e) => (e.widget as Text).data!)
                .toList();
            final mid = visible[visible.length ~/ 2];
            final g2 = await dragFrom(tester, list, mid);
            await g2.moveTo(list.center);
            await tester.pump();
            final at = topOf(tester, mid);
            await frames(tester, 30);
            expect(topOf(tester, mid), at);
            await g2.up();
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          });

          testWidgets('גלילה למעלה: מסוף הרשימה לראש, שחרור על השורה הראשונה', (
            tester,
          ) async {
            final moves = <(Object?, int)>[];
            final list = await pumpList(
              tester,
              testItems: many,
              onReorder: (item, i) => moves.add(((item as _Item).ref, i)),
            );
            final wheel = TestPointer(98, PointerDeviceKind.mouse);
            await tester.sendEventToBinding(wheel.hover(list.center));
            for (var i = 0; i < 40; i++) {
              await tester.sendEventToBinding(
                wheel.scroll(const Offset(0, 400)),
              );
              await tester.pump();
            }
            await tester.pumpAndSettle();
            expect(find.text('פריט 59'), findsOneWidget);
            expect(find.text('פריט 0'), findsNothing);
            final gesture = await dragFrom(tester, list, 'פריט 59');
            await gesture.moveTo(Offset(list.center.dx, list.top + 4));
            await frames(tester, 1000);
            expect(find.text('פריט 0'), findsWidgets);
            final first = tester.getCenter(
              find.descendant(
                of: find.byType(CompactListRow),
                matching: find.text('פריט 0'),
              ),
            );
            await gesture.moveTo(Offset(list.center.dx, first.dy));
            await tester.pump();
            await tester.pump();
            await gesture.up();
            await tester.pumpAndSettle();
            expect(moves, [('פריט 59', 0)]);
            expect(tester.takeException(), isNull);
          });
        });

        testWidgets('אזור הידית: מקצה הרשימה עד 12 פיקסלים לתוך השורה (30)', (
          tester,
        ) async {
          final list = await pumpList(tester, onReorder: (_, _) {});
          final row = tester.getRect(find.byType(CompactListRow).first);
          final handleBox = tester.renderObject(
            find
                .ancestor(
                  of: dots.first,
                  matching: find.byWidgetPredicate(
                    (w) =>
                        w is MouseRegion && w.cursor == SystemMouseCursors.grab,
                  ),
                )
                .first,
          ) as RenderBox;
          bool onHandle(double distanceFromListStart) {
            final x = direction == TextDirection.rtl
                ? list.right - distanceFromListStart
                : list.left + distanceFromListStart;
            final result = HitTestResult();
            tester.binding.hitTestInView(
              result,
              Offset(x, row.center.dy),
              tester.view.viewId,
            );
            return result.path.any((e) => identical(e.target, handleBox));
          }

          expect(onHandle(0.5), isTrue);
          expect(onHandle(18 + 11.5), isTrue);
          // מכאן האייקון של השורה, והוא לא מכוסה.
          expect(onHandle(18 + 12.5), isFalse);
        });
      });
    }
  });

  group('ItemsListView — מקלדת על השורה המסומנת', () {
    final many = [for (var i = 0; i < 40; i++) _Item('פריט $i')];
    final log = <String>[];

    Widget list({FocusNode? searchFocus}) {
      log.clear();
      return MaterialApp(
        home: Scaffold(
          body: ItemsListView(
            items: many,
            onItemTap: (_, item, _) => log.add('פתח ${item.ref}'),
            searchFocusNode: searchFocus,
            hintText: 'חיפוש...',
            emptyText: 'ריק',
            notFoundText: 'לא נמצא',
            actionsBuilder: (_, item) => [
              CompactRowAction(
                icon: Icons.delete,
                tooltip: 'מחק',
                onPressed: () => log.add('מחק ${item.ref}'),
              ),
            ],
          ),
        ),
      );
    }

    String? markedRef(WidgetTester tester) => tester
        .widgetList<CompactListRow>(find.byType(CompactListRow))
        .where((row) => row.isMarked)
        .map((row) => (row.title as Text).data)
        .singleOrNull;

    String? focusedRef() {
      final row = FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<CompactListRow>();
      return (row?.title as Text?)?.data;
    }

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    testWidgets('לוח הספרות: Enter ברשימה הממוקדת פותח את המסומן פעם אחת', (
      tester,
    ) async {
      await tester.pumpWidget(list());
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowDown);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.numpadEnter);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.numpadEnter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.numpadEnter);
      expect(log, ['פתח פריט 1']);
    }, variant: TargetPlatformVariant.mobile());

    testWidgets('חיצים עם מקש צירוף אינם מזיזים את הסימון', (tester) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      await tester.pumpWidget(list(searchFocus: node));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'פריט');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(markedRef(tester), 'פריט 0');
      for (final modifier in [
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.altLeft,
        LogicalKeyboardKey.metaLeft,
      ]) {
        await tester.sendKeyDownEvent(modifier);
        await press(tester, LogicalKeyboardKey.arrowDown);
        await tester.sendKeyUpEvent(modifier);
        expect(markedRef(tester), 'פריט 0', reason: modifier.keyLabel);
      }
      expect(node.hasFocus, isTrue);
    }, variant: desktop);

    testWidgets('Tab מהשדה נוחת על השורה המסומנת וממנה לפעולות שלה', (
      tester,
    ) async {
      await tester.pumpWidget(list());
      await tester.pumpAndSettle();
      for (var i = 0; i < 30; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      }
      await tester.pumpAndSettle();
      expect(markedRef(tester), 'פריט 29');

      await press(tester, LogicalKeyboardKey.tab);
      expect(focusedRef(), 'פריט 29');
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.enter);
      expect(log, ['מחק פריט 29']);
      await press(tester, LogicalKeyboardKey.tab);
      expect(focusedRef(), 'פריט 30');
    }, variant: desktop);

    testWidgets('חץ משורה שהפוקוס הגיע אליה ב-Tab ממשיך ממנה', (tester) async {
      await tester.pumpWidget(list());
      await tester.pumpAndSettle();
      for (var i = 0; i < 20 && focusedRef() != 'פריט 4'; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(markedRef(tester), 'פריט 4');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(markedRef(tester), 'פריט 5');
      await press(tester, LogicalKeyboardKey.enter);
      expect(log, ['פתח פריט 5']);
    }, variant: desktop);

    for (final shiftF10 in [false, true]) {
      testWidgets(
        '${shiftF10 ? 'Shift+F10' : 'מקש התפריט'} בשדה פותח את תפריט המסומן',
        (tester) async {
          await tester.pumpWidget(list());
          await tester.pumpAndSettle();
          Future<void> menuKey() async {
            if (shiftF10) {
              await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
            }
            await tester.sendKeyEvent(
              shiftF10
                  ? LogicalKeyboardKey.f10
                  : LogicalKeyboardKey.contextMenu,
            );
            if (shiftF10) {
              await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
            }
            await tester.pumpAndSettle();
          }

          await menuKey();
          expect(find.text('מחק'), findsNothing, reason: 'אין שורה מסומנת');
          await press(tester, LogicalKeyboardKey.arrowDown);
          await press(tester, LogicalKeyboardKey.arrowDown);
          await menuKey();
          expect(find.text('מחק'), findsOneWidget);
          await press(tester, LogicalKeyboardKey.arrowDown);
          await press(tester, LogicalKeyboardKey.enter);
          expect(log, ['מחק פריט 1']);
          expect(markedRef(tester), 'פריט 1');
        },
        variant: desktop,
      );
    }
  });
}
