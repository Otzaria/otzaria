import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/controls/copy_feedback.dart';

Widget _host({VoidCallback? onCopy}) => MaterialApp(
  home: Scaffold(
    body: CopyFeedbackBuilder(
      onCopy: onCopy,
      builder: (context, icon, onPressed) => IconButton(
        icon: AnimatedSwapIcon(icon),
        tooltip: 'העתק',
        onPressed: onPressed,
      ),
    ),
  ),
);

Finder _icon(IconData data) => find.byWidgetPredicate(
  (w) => w is Icon && w.icon == data,
  description: 'icon $data',
);

void main() {
  testWidgets('אחרי העתקה מוצג V וחוזר לסמל ההעתקה אחרי השהיה', (tester) async {
    var copies = 0;
    await tester.pumpWidget(_host(onCopy: () => copies++));
    expect(_icon(FluentIcons.copy_24_regular), findsOneWidget);

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(copies, 1);
    expect(_icon(FluentIcons.checkmark_24_regular), findsOneWidget);
    expect(_icon(FluentIcons.copy_24_regular), findsNothing);

    await tester.pump(copyFeedbackHold);
    await tester.pumpAndSettle();
    expect(_icon(FluentIcons.copy_24_regular), findsOneWidget);
    expect(_icon(FluentIcons.checkmark_24_regular), findsNothing);
  });

  testWidgets('לחיצה חוזרת בזמן ה־V מאריכה את ההשהיה ומעתיקה שוב', (
    tester,
  ) async {
    var copies = 0;
    await tester.pumpWidget(_host(onCopy: () => copies++));

    await tester.tap(find.byType(IconButton));
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.tap(find.byType(IconButton));
    await tester.pump(const Duration(milliseconds: 1000));
    expect(copies, 2);
    expect(_icon(FluentIcons.checkmark_24_regular), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(_icon(FluentIcons.copy_24_regular), findsOneWidget);
  });

  testWidgets('בלי onCopy הכפתור מושבת', (tester) async {
    await tester.pumpWidget(_host());
    expect(
      tester.widget<IconButton>(find.byType(IconButton)).onPressed,
      isNull,
    );
  });

  testWidgets('הסרת הכפתור בזמן ה־V לא משאירה טיימר פעיל', (tester) async {
    await tester.pumpWidget(_host(onCopy: () {}));
    await tester.tap(find.byType(IconButton));
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
  });
}
