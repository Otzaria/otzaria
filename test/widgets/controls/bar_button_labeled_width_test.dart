import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';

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

  testWidgets('ריווח נגישות מקפל את הכפתור ומותיר אותו פעיל בתפריט', (
    tester,
  ) async {
    const label = 'שולחן ערוך';
    const tooltip = 'פתח את שולחן ערוך באותו סימן';
    const buttonKey = ValueKey('paired-book');
    var activations = 0;
    void activate() => activations++;

    Widget toolbar(double width) => MaterialApp(
      locale: const Locale('he', 'IL'),
      supportedLocales: const [Locale('he', 'IL')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(materialTapTargetSize: MaterialTapTargetSize.padded),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: MediaQuery(
              data: const MediaQueryData(
                boldText: true,
                textScaler: TextScaler.linear(1.3),
                letterSpacingOverride: 4,
                wordSpacingOverride: 8,
              ),
              child: Builder(
                builder: (context) => ResponsiveActionBar(
                  alwaysInMenu: const [
                    ActionButtonData(
                      widget: SizedBox.shrink(),
                      tooltip: 'קבוע',
                    ),
                  ],
                  actions: [
                    ActionButtonData(
                      widget: BarButton.icon(
                        key: buttonKey,
                        tooltip: tooltip,
                        label: label,
                        icon: FluentIcons.book_open_24_regular,
                        onPressed: activate,
                      ),
                      tooltip: tooltip,
                      icon: FluentIcons.book_open_24_regular,
                      actionId: ToolbarActionId.companionBook,
                      toolbarWidth: BarButton.labeledToolbarWidth(
                        context,
                        label,
                        compact: false,
                      ),
                      onPressed: activate,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(toolbar(600));
    await tester.pumpAndSettle();
    final button = find.byKey(buttonKey);
    final more = find.byType(AppPopupMenuButton<ActionButtonData>);
    final requiredWidth =
        tester.getSize(button).width + tester.getSize(more).width;

    await tester.pumpWidget(toolbar(requiredWidth - 1));
    expect(tester.takeException(), isNull);
    expect(button, findsNothing);
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.text(tooltip));
    await tester.pumpAndSettle();
    expect(activations, 1);
  });
}
