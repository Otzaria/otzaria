import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/library_breadcrumb_bar.dart';

Category _category(String title, {Category? parent}) {
  final c = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 999,
    subCategories: [],
    books: [],
    parent: parent,
  );
  parent?.subCategories.add(c);
  return c;
}

/// בונה שרשרת קטגוריות מקוננות לפי הכותרות ומחזיר אותן מהעליונה לתחתונה.
List<Category> _chain(List<String> titles) {
  final library = Library(categories: []);
  Category parent = library;
  final result = <Category>[];
  for (final title in titles) {
    parent = _category(title, parent: parent);
    result.add(parent);
  }
  return result;
}

Widget _wrap(Widget child) {
  return MaterialApp(
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  testWidgets('מציג את כל הנתיב כשהשרשרת קצרה', (tester) async {
    final chain = _chain(['תנך', 'תורה', 'בראשית']);
    await tester.pumpWidget(
      _wrap(
        LibraryBreadcrumbBar(
          chain: chain,
          onNavigate: (_) {},
          onNavigateHome: () {},
        ),
      ),
    );

    expect(find.text('תנך'), findsOneWidget);
    expect(find.text('תורה'), findsOneWidget);
    expect(find.text('בראשית'), findsOneWidget);
    expect(find.text('…'), findsNothing);
  });

  testWidgets('לחיצה על קטע ביניים מנווטת אליו', (tester) async {
    final chain = _chain(['תנך', 'תורה', 'בראשית']);
    Category? navigated;
    var homeTapped = false;
    await tester.pumpWidget(
      _wrap(
        LibraryBreadcrumbBar(
          chain: chain,
          onNavigate: (c) => navigated = c,
          onNavigateHome: () => homeTapped = true,
        ),
      ),
    );

    await tester.tap(find.text('תורה'));
    expect(navigated, same(chain[1]));

    await tester.tap(find.byType(Tooltip));
    expect(homeTapped, isTrue);
  });

  testWidgets('הקטע הנוכחי אינו לחיץ', (tester) async {
    final chain = _chain(['תנך', 'תורה']);
    Category? navigated;
    await tester.pumpWidget(
      _wrap(
        LibraryBreadcrumbBar(
          chain: chain,
          onNavigate: (c) => navigated = c,
          onNavigateHome: () {},
        ),
      ),
    );

    await tester.tap(find.text('תורה'), warnIfMissed: false);
    expect(navigated, isNull);
  });

  const longTitles = [
    'ראשונים',
    'מפרשי התלמוד',
    'חידושי הרמב"ן',
    'מסכת בבא קמא',
    'מסכת בבא מציעא',
    'מסכת בבא בתרא',
  ];

  Future<void> pumpAtWidth(WidgetTester tester, double width) async {
    tester.view.physicalSize = Size(width, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _wrap(
        LibraryBreadcrumbBar(
          chain: _chain(longTitles),
          onNavigate: (_) {},
          onNavigateHome: () {},
        ),
      ),
    );
  }

  testWidgets('במסך צר שרשרת ארוכה מתקצרת ל"…" ושומרת ראש ושני קטעי זנב', (
    tester,
  ) async {
    await pumpAtWidth(tester, 500);

    expect(find.text(longTitles[0]), findsOneWidget);
    expect(find.text('…'), findsOneWidget);
    expect(find.text(longTitles[4]), findsOneWidget);
    expect(find.text(longTitles[5]), findsOneWidget);
    expect(find.text(longTitles[1]), findsNothing);
    expect(find.text(longTitles[2]), findsNothing);
    expect(find.text(longTitles[3]), findsNothing);
  });

  testWidgets('במסך רחב אותה שרשרת מוצגת במלואה', (tester) async {
    await pumpAtWidth(tester, 6000);

    for (final title in longTitles) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text('…'), findsNothing);
  });

  testWidgets('ככל שהמסך רחב יותר מוצגים יותר קטעים, בתקרת שליש מהרוחב', (
    tester,
  ) async {
    var previousShown = 0;
    for (final width in [500.0, 1000.0, 1500.0, 2000.0, 2500.0, 6000.0]) {
      await pumpAtWidth(tester, width);
      final shown = longTitles
          .where((t) => find.text(t).evaluate().isNotEmpty)
          .length;
      expect(shown, greaterThanOrEqualTo(previousShown), reason: '$width');
      previousShown = shown;
      // שני קטעי זנב הם המינימום שמוצג תמיד, גם אם הוא חורג מהשליש.
      if (shown > 3) {
        final bar = tester.getSize(find.byType(Row).first);
        expect(
          bar.width,
          lessThanOrEqualTo(width * LibraryBreadcrumbBar.maxWidthFraction),
          reason: '$width',
        );
      }
    }
    expect(previousShown, longTitles.length);
  });
}
