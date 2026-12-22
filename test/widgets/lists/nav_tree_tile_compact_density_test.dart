import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

/// שורות כותרת בעץ תוכן העניינים (טקסט ו-PDF) מצטמצמות במצב "מצומצם",
/// כמו שאר השורות בחלוניות (#7855). יעד הלחיצה לא יורד מהמינימום של
/// הפלטפורמה (40 בדסקטופ, 48 במגע), ובמצב רגיל הגובה לא משתנה.
void main() {
  Future<void> pump(
    WidgetTester tester, {
    required bool compact,
    required Widget tile,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeData.light(
          ColorScheme.fromSeed(seedColor: Colors.blue),
          compactMenuMode: compact,
        ),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: ListView(children: [tile]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Widget heading({required bool hasChildren}) => NavTreeTile.heading(
    key: const ValueKey('row'),
    title: 'פרק ראשון',
    level: 1,
    hasChildren: hasChildren,
    onTap: () {},
    onToggleExpand: hasChildren ? () {} : null,
  );

  double rowHeight(WidgetTester tester) =>
      tester.getSize(find.byKey(const ValueKey('row'))).height;

  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    final desktop = platform == TargetPlatform.windows;
    final regularHeights = <bool, double>{
      false: 42,
      true: desktop ? 48 : 56,
    };

    for (final hasChildren in [false, true]) {
      testWidgets(
        '${platform.name}: heading row (children: $hasChildren) is shorter in '
        'compact density, keeps the minimum tap target, regular unchanged',
        (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          try {
            await pump(
              tester,
              compact: false,
              tile: heading(hasChildren: hasChildren),
            );
            final regular = rowHeight(tester);
            expect(regular, regularHeights[hasChildren]);

            await pump(
              tester,
              compact: true,
              tile: heading(hasChildren: hasChildren),
            );
            final compactHeight = rowHeight(tester);
            final minTap = AppDensity.minTapTarget(
              tester.element(find.byKey(const ValueKey('row'))),
            );
            expect(minTap, desktop ? 40 : kMinInteractiveDimension);
            // שורה רגילה שכבר נמוכה מיעד המגע (עלה במגע, 42) לא גדלה ולא
            // יורדת; כל השאר יורדות עד יעד הלחיצה של הפלטפורמה.
            if (regular <= minTap) {
              expect(compactHeight, regular);
            } else {
              expect(compactHeight, lessThan(regular));
              expect(compactHeight, minTap);
            }

            if (hasChildren) {
              final button = find.byType(IconButton);
              final size = tester.getSize(button);
              // הכפתור נשאר בתוך השורה, ובמגע בגודלו הרגיל.
              expect(size.height, lessThanOrEqualTo(compactHeight));
              if (!desktop) {
                await pump(
                  tester,
                  compact: false,
                  tile: heading(hasChildren: true),
                );
                expect(tester.getSize(find.byType(IconButton)), size);
              }
            }
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        },
      );
    }
  }

  testWidgets('category rows (search tree, notes) follow the density too', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      Widget category() => NavTreeTile.category(
        key: const ValueKey('row'),
        title: 'תנ"ך',
        level: 0,
        hasChildren: true,
        onTap: () {},
        onToggleExpand: () {},
      );
      await pump(tester, compact: false, tile: category());
      final regular = rowHeight(tester);
      expect(regular, 48);
      await pump(tester, compact: true, tile: category());
      // ריפוד 4 במקום 8 סביב החץ (32): 40, ולא פחות מיעד הלחיצה.
      expect(rowHeight(tester), 40);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
