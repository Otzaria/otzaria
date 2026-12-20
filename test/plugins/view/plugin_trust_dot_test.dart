import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/view/widgets/plugin_trust_dot.dart';
import 'package:otzaria/theme/theme_exports.dart';

void main() {
  final theme = ThemeData(colorSchemeSeed: Colors.blue);

  Future<void> pumpDot(WidgetTester tester, PluginTrustMark mark) =>
      tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Center(child: PluginTrustDot(mark: mark)),
          ),
        ),
      );

  Color dotColor(WidgetTester tester) =>
      (tester
                  .widget<DecoratedBox>(
                    find.descendant(
                      of: find.byType(PluginTrustDot),
                      matching: find.byType(DecoratedBox),
                    ),
                  )
                  .decoration
              as BoxDecoration)
          .color!;

  testWidgets('מאומת: נקודה בצבע הסימון, עם tooltip ותווית נגישות', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpDot(tester, PluginTrustMark.verified);
    // ירוק גם בזרע כחול, ולא tertiary של הזרע (DD-33).
    final verified = AppSurfaceColors.fromScheme(theme.colorScheme)
        .verifiedMark;
    expect(dotColor(tester), verified);
    expect(verified, isNot(theme.colorScheme.tertiary));
    expect(
      find.byTooltip(
        'התוסף פותח על ידי מפתחים עצמאיים ללא קשר לאוצריא, אבל עבר בדיקה ואישור על ידי צוות אוצריא.',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        'התוסף פותח על ידי מפתחים עצמאיים ללא קשר לאוצריא, אבל עבר בדיקה ואישור על ידי צוות אוצריא.',
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('תוכן מבינה מלאכותית שלא אומת: נקודה בצבע השגיאה', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpDot(tester, PluginTrustMark.aiUnverified);
    expect(
      dotColor(tester),
      AppSurfaces.pluginAiContentMark(theme.colorScheme),
    );
    expect(dotColor(tester), theme.colorScheme.error);
    const label = 'תוכן תורני שנכתב בבינה מלאכותית ולא אומת';
    expect(find.byTooltip(label), findsOneWidget);
    expect(find.bySemanticsLabel(label), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('בלי סימון אין נקודה', (tester) async {
    await pumpDot(tester, PluginTrustMark.none);
    expect(find.byType(Tooltip), findsNothing);
    expect(
      find.descendant(
        of: find.byType(PluginTrustDot),
        matching: find.byType(DecoratedBox),
      ),
      findsNothing,
    );
  });
}
