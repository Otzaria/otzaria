import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

import '../goldens/golden_harness.dart';

/// הכפתור הפנימי של שורת תת-תפריט צובע ריחוף ופוקוס בעצמו. אם גם ה-InkWell של
/// PopupMenuItem החיצוני פעיל, מתקבלת שכבה נוספת והשורה כהה משורה רגילה.
void main() {
  testWidgets('שורת תת-תפריט אינה צובעת ריחוף גם דרך PopupMenuItem החיצוני', (
    tester,
  ) async {
    final metrics = AppMenuMetrics.create(compactMenus: false);
    await tester.pumpWidget(
      MaterialApp(
        theme: goldenTheme(Brightness.light),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: AppPopupMenuButton<String>(
              itemBuilder: (context) => [
                buildAppSubmenuPopupMenuItem<String>(
                  context: context,
                  metrics: metrics,
                  label: 'שורת תת-תפריט',
                  menuChildren: [
                    buildAppPopupMenuItem<String>(
                      context,
                      const AppMenuEntry(value: 'child', label: 'ילד'),
                      metrics,
                      null,
                    ),
                  ],
                  onSelected: (_) {},
                ),
              ],
              onSelected: (_) {},
              child: const Text('פתח'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('פתח'));
    await tester.pumpAndSettle();

    final outer = tester.widget<PopupMenuItem<String>>(
      find.ancestor(
        of: find.text('שורת תת-תפריט'),
        matching: find.byWidgetPredicate((w) => w is PopupMenuItem<String>),
      ),
    );
    expect(outer.enabled, isFalse);
  });
}
