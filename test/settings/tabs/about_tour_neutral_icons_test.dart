import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/tabs/about_settings_tab.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/tour/widgets/tour_tooltip_card.dart';

/// issue #7730: הניצוץ (sparkle) מזוהה עם בינה מלאכותית. מתחת לציטוט "זה
/// הכותב ספרים ומשאילן לאחרים" ובכרטיס הסיור המודרך הוא אינו קשור לעניין,
/// ולכן מוצג שם סמל ניטרלי.
void main() {
  testWidgets('אודות: המפריד שמעל "זה הכותב ספרים" אינו ניצוץ', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AboutSettingsTab())),
    );
    final quote = find.text('זֶה הַכּוֹתֵב סְפָרִים וּמַשְׁאִילָן לַאֲחֵרִים');
    await tester.ensureVisible(quote);
    await tester.pumpAndSettle();

    expect(quote, findsOneWidget);
    expect(find.byIcon(FluentIcons.sparkle_24_regular), findsNothing);
    expect(find.byIcon(OtzariaIcons.book_24_regular), findsOneWidget);
  });

  testWidgets('כרטיס הסיור המודרך: סמל ההדרכה אינו ניצוץ', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: TourTooltipCard(
              title: 'ספרייה',
              body: 'גוף ההסבר',
              currentIndex: 0,
              totalSteps: 3,
              isLastStep: false,
              isWelcomeStep: false,
              onNext: () {},
              onSkip: () {},
              onToggleAutoPlay: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(FluentIcons.sparkle_24_regular), findsNothing);
    expect(find.byIcon(FluentIcons.lightbulb_24_regular), findsOneWidget);
  });
}
