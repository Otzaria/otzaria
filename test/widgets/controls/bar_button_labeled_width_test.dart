import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';

// issue #7967: הסרגל מחליט מה נכנס לפי הרוחב המוצהר של כל כפתור. כפתור
// "ביאור הלכה" הצהיר 132 קבוע, אבל כשהוא נבחר (בן הזוג פתוח) התווית מודגשת
// ורחבה יותר — והשורה גלשה ב-9.4 פיקסלים בטור הצר של התצוגה המשולבת.
void main() {
  for (final compact in [false, true]) {
    for (final selected in [false, true]) {
      for (final label in ['ביאור הלכה', 'שולחן ערוך', 'טור']) {
        testWidgets(
          'הרוחב המוצהר = הרוחב בפועל: "$label" compact=$compact '
          'selected=$selected',
          (tester) async {
            late double declared;
            await tester.pumpWidget(
              MaterialApp(
                home: Directionality(
                  textDirection: TextDirection.rtl,
                  child: Scaffold(
                    body: Center(
                      child: Builder(
                        builder: (context) {
                          declared = BarButton.labeledToolbarWidth(
                            context,
                            label,
                            compact: compact,
                            selected: selected,
                          );
                          return BarButton.icon(
                            key: const ValueKey('button'),
                            tooltip: label,
                            icon: FluentIcons.split_vertical_24_regular,
                            label: label,
                            selected: selected,
                            compact: compact,
                            onPressed: () {},
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final actual = tester
                .getSize(find.byKey(const ValueKey('button')))
                .width;
            expect(declared, greaterThanOrEqualTo(actual));
            expect(declared - actual, lessThan(1.0));
          },
        );
      }
    }
  }
}
