import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';

/// השורות של תפריטי שורת הכותרת (היסטוריה, סימניות, שולחנות עבודה) מגיבות
/// לצפיפות, וברגיל המידות לא משתנות.
void main() {
  Future<void> pump(WidgetTester tester, {required bool compact}) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeData.light(
          AppThemeData.createColorScheme(
            AppSeedColors.defaultLight,
            Brightness.light,
          ),
          compactMenuMode: compact,
        ),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 368,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const CompactListHeader(title: 'היום'),
                    CompactListRow(
                      icon: const Icon(FluentIcons.book_24_regular),
                      title: const Text('בראשית'),
                      onTap: () {},
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: AppTokens.spaceSM),
                      child: CompactListFooter(
                        icon: FluentIcons.add_24_regular,
                        text: 'שולחן עבודה חדש',
                        onPressed: () {},
                      ),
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

  double heightOf(WidgetTester tester, Type type) =>
      tester.getSize(find.byType(type)).height;

  testWidgets('במחשב: נמוך יותר במצומצם, וברגיל כמו קודם', (tester) async {
    await pump(tester, compact: false);
    final header = heightOf(tester, CompactListHeader);
    expect(heightOf(tester, CompactListRow), 44);
    expect(heightOf(tester, CompactListFooter), 56);

    await pump(tester, compact: true);
    expect(heightOf(tester, CompactListRow), 40);
    expect(heightOf(tester, CompactListFooter), 48);
    expect(heightOf(tester, CompactListHeader), header - 6);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'במגע השורה לא נמוכה יותר',
    (tester) async {
      await pump(tester, compact: true);
      expect(heightOf(tester, CompactListRow), CompactListRow.minHeight);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
