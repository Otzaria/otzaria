// ידית "הצג מפרשים" חייבת להיות צומת נגישות משלה. בלי container, כשההורה
// אוסף את ההערות של ילדיו לצומת שלו (כמו אזור הקריאה בקורא הטקסט), התווית,
// התפקיד והלחיצה של הידית נוחתים על כל האזור: Narrator מקריא את אזור הקריאה
// כלחצן "הצג מפרשים", והפעלתו פותחת את החלונית.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/navigation/panel_tab_header.dart';

void main() {
  testWidgets('הידית היא צומת משלה גם בתוך הורה שממזג הערות', (tester) async {
    tester.view.physicalSize = const Size(900, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Semantics(
              container: true,
              child: Stack(
                children: [
                  ListView(
                    children: [for (var i = 0; i < 30; i++) Text('שורה $i')],
                  ),
                  PositionedPanelOpenHandle(onTap: () => taps++),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    final node = tester.getSemantics(find.byType(PanelOpenHandle));
    final data = node.getSemanticsData();
    expect(data.label, 'הצג מפרשים');
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    expect(node.rect.height, 80, reason: 'הצומת בגודל הידית, לא כל האזור');
    expect(node.rect.width, lessThanOrEqualTo(48));

    final pane = tester.getSemantics(find.byType(Stack).first);
    expect(pane.getSemanticsData().label, isNot(contains('הצג מפרשים')));
    expect(pane.getSemanticsData().flagsCollection.isButton, isFalse);
    expect(pane.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);

    tester.semantics.tap(find.semantics.byLabel('הצג מפרשים'));
    expect(taps, 1);
    semantics.dispose();
  });
}
