// החלפת "צפיפות ממשק" תוך כדי שימוש במסך ההגדרות (הבורר עצמו יושב שם):
// ה-State של השורות, הפוקוס, הטקסט שהוקלד והגלילה נשמרים.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/settings/widgets/settings_tab_scroll_view.dart';
import 'package:otzaria/theme/theme_exports.dart';

ThemeData _theme({required bool compact}) => AppThemeData.light(
  AppThemeData.createColorScheme(AppSeedColors.defaultLight, Brightness.light),
  compactMenuMode: compact,
);

class _Counter extends StatefulWidget {
  const _Counter({super.key});

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int taps = 0;

  @override
  Widget build(BuildContext context) => SettingsActionTile.text(
    title: 'לחיצות: $taps',
    onTap: () => setState(() => taps++),
  );
}

void main() {
  late FocusNode fieldFocus;
  late ScrollController scroll;

  setUp(() {
    fieldFocus = FocusNode();
    scroll = ScrollController();
  });
  tearDown(() {
    fieldFocus.dispose();
    scroll.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    required bool compact,
    String? title = 'כרטיס',
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        themeAnimationDuration: Duration.zero,
        theme: _theme(compact: compact),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: PrimaryScrollController(
              controller: scroll,
              child: SettingsTabScrollView(
                child: Column(
                  children: [
                    for (var i = 0; i < 6; i++)
                      SettingsCard(
                        title: title,
                        children: [
                          if (i == 1) const _Counter(key: ValueKey('counter')),
                          if (i == 1)
                            TextField(
                              key: const ValueKey('field'),
                              focusNode: fieldFocus,
                            ),
                          for (var row = 0; row < 4; row++)
                            SettingsActionTile.text(
                              title: 'שורה $i-$row',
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
    await tester.pumpAndSettle();
  }

  for (final (from, to) in [(false, true), (true, false)]) {
    for (final title in ['כרטיס', null]) {
      final name =
          '${from ? 'מצומצם' : 'רגיל'} ← ${to ? 'מצומצם' : 'רגיל'}'
          '${title == null ? ', כרטיס בלי כותרת' : ''}';

      testWidgets('[נכשל, A2-1] $name: ה-State, הטקסט והפוקוס נשמרים', (
        tester,
      ) async {
        await pump(tester, compact: from, title: title);
        await tester.tap(find.text('לחיצות: 0'));
        await tester.pump();
        await tester.enterText(find.byKey(const ValueKey('field')), 'טיוטה');
        fieldFocus.requestFocus();
        await tester.pump();
        expect(fieldFocus.hasFocus, isTrue);
        final counter = tester.state(find.byType(_Counter));

        await pump(tester, compact: to, title: title);

        expect(
          identical(tester.state(find.byType(_Counter)), counter),
          isTrue,
          reason: 'השורה נבנתה מחדש מאפס כשהצפיפות התחלפה',
        );
        expect(find.text('לחיצות: 1'), findsOneWidget);
        expect(find.text('טיוטה'), findsOneWidget);
        expect(fieldFocus.hasFocus, isTrue);
      });

      testWidgets('$name: הגלילה נשמרת', (tester) async {
        await pump(tester, compact: from, title: title);
        scroll.jumpTo(120);
        await tester.pump();
        await pump(tester, compact: to, title: title);
        expect(scroll.offset, 120);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
