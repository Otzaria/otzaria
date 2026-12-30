import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/view/fixed_page_unavailable.dart';

void main() {
  Widget host(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets(
    'חזרה לטקסט מפעילה את הלשונית; בלי מנגנון עדכון אין כפתור עדכון',
    (
      tester,
    ) async {
      var back = 0;
      await tester.pumpWidget(
        host(
          FixedPageUnavailable(
            title: FixedPageUnavailable.missingDataTitle,
            onBackToText: () => back++,
            offerLibraryUpdate: true,
          ),
        ),
      );
      expect(find.text(FixedPageUnavailable.missingDataTitle), findsOneWidget);
      expect(find.text('עדכון ספרייה'), findsNothing);
      await tester.tap(find.text('חזרה לטקסט'));
      expect(back, 1);
    },
  );

  testWidgets('בלי לשונית אין כפתור חזרה', (tester) async {
    await tester.pumpWidget(
      host(
        const FixedPageUnavailable(
          title: FixedPageUnavailable.noFixedPageTitle,
        ),
      ),
    );
    expect(find.text(FixedPageUnavailable.noFixedPageTitle), findsOneWidget);
    expect(find.text('חזרה לטקסט'), findsNothing);
  });
}
