import 'package:fluentui_system_icons/fluentui_system_icons.dart';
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
                  icon: FluentIcons.folder_24_regular,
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

    // PopupMenuItem מושבת מעמעם כל Icon שבתוכו (IconTheme.opacity 0.38); האייקון
    // והחץ של שורת האב חייבים להישאר בגוון של שורה רגילה.
    for (final icon in [
      FluentIcons.folder_24_regular,
      FluentIcons.chevron_left_16_regular,
      FluentIcons.chevron_right_16_regular,
    ]) {
      for (final element in find.byIcon(icon).evaluate()) {
        expect(
          IconTheme.of(element).opacity ?? 1.0,
          1.0,
          reason: 'אייקון בשורת תת-תפריט לא יעומעם',
        );
      }
    }
    expect(find.byIcon(FluentIcons.folder_24_regular), findsOneWidget);
  });
}
