import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/settings/widgets/settings_tab_scroll_view.dart';
import 'package:otzaria/theme/theme_exports.dart';

ThemeData _theme({required bool compact}) => AppThemeData.light(
  AppThemeData.createColorScheme(AppSeedColors.defaultLight, Brightness.light),
  compactMenuMode: compact,
);

Future<void> _pump(WidgetTester tester, {required bool compact}) async {
  await tester.binding.setSurfaceSize(const Size(1024, 600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      themeAnimationDuration: Duration.zero,
      theme: _theme(compact: compact),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: PrimaryScrollController(
            controller: ScrollController(),
            child: SettingsTabScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var card = 0; card < 3; card++)
                    SettingsCard(
                      title: 'כרטיס $card',
                      subtitle: 'הסבר על הכרטיס',
                      children: [
                        for (var row = 0; row < 4; row++)
                          SettingsActionTile.text(
                            key: ValueKey('row-$card-$row'),
                            icon: Icons.settings,
                            title: 'הגדרה $row',
                            subtitle: 'הסבר קצר',
                            onTap: () {},
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

double _rowHeight(WidgetTester tester) =>
    tester.getSize(find.byKey(const ValueKey('row-0-0'))).height;

/// השורות שנראות במלואן בחלון 1024×600.
int _visibleRows(WidgetTester tester) => find
    .byType(SettingsActionTile)
    .evaluate()
    .map((e) => tester.getRect(find.byWidget(e.widget)))
    .where((r) => r.top >= 0 && r.bottom <= 600)
    .length;

EdgeInsetsGeometry _headerPadding(WidgetTester tester) => tester
    .widget<Container>(
      find
          .ancestor(of: find.text('כרטיס 0'), matching: find.byType(Container))
          .first,
    )
    .padding!;

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    final touch = platform == TargetPlatform.android;
    group('צפיפות בהגדרות (${platform.name})', () {
      testWidgets('רגיל: המידות של היום', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        await _pump(tester, compact: false);
        // שורה עם תת-כותרת: 72 במגע; בדסקטופ (VisualDensity.compact) הגופן
        // של הבדיקות מכניס את ListTile ל"מצב דחוס", 8+תוכן+8.
        expect(_rowHeight(tester), touch ? 72 : 59);
        expect(
          _headerPadding(tester),
          const EdgeInsetsDirectional.only(
            start: 16,
            end: 16,
            top: 24,
            bottom: 12,
          ),
        );
        expect(
          tester.widget<SliverPadding>(find.byType(SliverPadding)).padding,
          const EdgeInsets.all(16),
        );
        final tile = tester.widget<ListTile>(find.byType(ListTile).first);
        expect(tile.contentPadding, isNull);
        expect(tile.visualDensity, isNull);
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('מצומצם: שורות וריווחים קטנים, ויותר שורות בחלון', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        await _pump(tester, compact: false);
        final regularVisible = _visibleRows(tester);
        final regularRow = _rowHeight(tester);
        await _pump(tester, compact: true);
        // שורה עם תת-כותרת: במגע נמוכה יותר ולא מתחת ל-48; בדסקטופ 4+תוכן+4.
        if (touch) {
          expect(_rowHeight(tester), lessThan(regularRow));
          expect(_rowHeight(tester), greaterThanOrEqualTo(48));
        } else {
          expect(_rowHeight(tester), regularRow - 8);
        }
        expect(
          _headerPadding(tester),
          const EdgeInsetsDirectional.only(
            start: 12,
            end: 12,
            top: 16,
            bottom: 8,
          ),
        );
        expect(
          tester.widget<SliverPadding>(find.byType(SliverPadding)).padding,
          const EdgeInsets.all(8),
        );
        // ההסבר נשאר גלוי.
        expect(find.text('הסבר על הכרטיס'), findsWidgets);
        expect(find.text('הסבר קצר'), findsWidgets);
        final compactVisible = _visibleRows(tester);
        expect(compactVisible, greaterThan(regularVisible));
        debugPrint(
          'settings rows visible 1024x600 (${platform.name}): '
          'regular $regularVisible, compact $compactVisible',
        );
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('מצומצם: שורה בלי תת-כותרת נשארת יעד לחיצה מלא', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        await tester.pumpWidget(
          MaterialApp(
            theme: _theme(compact: true),
            home: Scaffold(
              body: SettingsCard(
                children: [
                  SettingsActionTile.text(
                    key: const ValueKey('one-line'),
                    title: 'שורה',
                    onTap: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        expect(
          tester.getSize(find.byKey(const ValueKey('one-line'))).height,
          touch ? 48 : 40,
        );
        debugDefaultTargetPlatformOverride = null;
      });
    });
  }

  testWidgets('פריסה אנכית: ריפוד השורה לפי הצפיפות', (tester) async {
    Future<EdgeInsetsGeometry> padding({required bool compact}) async {
      await tester.pumpWidget(
        MaterialApp(
          themeAnimationDuration: Duration.zero,
          theme: _theme(compact: compact),
          home: Scaffold(
            body: SettingsActionTile.text(
              title: 'שורה',
              subtitle: 'הסבר',
              stacked: true,
              actions: const [Text('פעולה')],
            ),
          ),
        ),
      );
      return tester
          .widget<Padding>(
            find
                .ancestor(of: find.text('שורה'), matching: find.byType(Padding))
                .last,
          )
          .padding;
    }

    expect(
      await padding(compact: false),
      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    );
    expect(
      await padding(compact: true),
      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    );
  });
}
