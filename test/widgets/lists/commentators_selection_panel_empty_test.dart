// פאנל בחירת המפרשים כשאף מפרש אינו מוצג: הודעה במקום רשימה ריקה (#7927).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/lists/commentators_selection_panel.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

void main() {
  // הצורה האמיתית של "נודע ביהודה מהדורא תניינא" (ספרייה 44, 4,957 שורות):
  // מפרש יחיד עם קישור COMMENTARY אחד, ולכן הוא "נדיר" (computeRareCommentators).
  const rashi = 'רש"י על קידושין';
  const groups = [
    CommentatorGroup(title: 'ראשונים', commentators: [rashi]),
  ];

  Future<void> pumpPanel(
    WidgetTester tester, {
    Set<String> rare = const {rashi},
    Set<String> lineRelevant = const {},
    Set<String> selectedTypeChips = const {},
    Map<String, Set<String>> commentatorsByType = const {},
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: CommentatorsSelectionPanel(
              groups: groups,
              selectedCommentators: const [],
              onSelectionChanged: (_) {},
              bookTitle: 'נודע ביהודה מהדורא תניינא',
              rareCommentators: rare,
              lineRelevantCommentators: lineRelevant,
              typeChipKeys: const ['COMMENTARY', 'OTHER'],
              selectedTypeChips: selectedTypeChips,
              commentatorsByType: commentatorsByType,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('כל המפרשים נדירים ואינם בשורה הנוכחית — מוצגת הודעה', (
    tester,
  ) async {
    await pumpPanel(tester);

    expect(find.widgetWithText(NavTreeTile, rashi), findsNothing);
    expect(find.byType(OtzariaEmptyState), findsOneWidget);
    expect(find.text('אין מפרשים לשורה זו'), findsOneWidget);
    // הודעה פשוטה בלבד, בלי שורת הסבר שנייה (Y-PLONI, #7952).
    expect(
      tester.widget<OtzariaEmptyState>(find.byType(OtzariaEmptyState)).message,
      isNull,
    );
  });

  testWidgets('מפרש נדיר מוצג בשורה שיש בה קישור ממנו, בלי הודעה', (
    tester,
  ) async {
    await pumpPanel(tester, lineRelevant: const {rashi});

    expect(find.widgetWithText(NavTreeTile, rashi), findsOneWidget);
    expect(find.byType(OtzariaEmptyState), findsNothing);
  });

  testWidgets('צ׳יפ סוג שמסנן את כל המפרשים — "לא נמצאו מפרשים תואמים"', (
    tester,
  ) async {
    await pumpPanel(
      tester,
      rare: const {},
      selectedTypeChips: const {'OTHER'},
      commentatorsByType: const {
        'COMMENTARY': {rashi},
        'OTHER': {'ספר אחר'},
      },
    );

    expect(find.widgetWithText(NavTreeTile, rashi), findsNothing);
    expect(find.text('לא נמצאו מפרשים תואמים'), findsOneWidget);
  });

  testWidgets('צ׳יפ דור שמסנן את כל המפרשים — "לא נמצאו מפרשים תואמים"', (
    tester,
  ) async {
    await pumpPanel(tester, rare: const {});
    expect(find.widgetWithText(NavTreeTile, rashi), findsOneWidget);

    await tester.tap(find.text('על נודע ביהודה מהדורא תניינא'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(NavTreeTile, rashi), findsNothing);
    expect(find.text('לא נמצאו מפרשים תואמים'), findsOneWidget);
  });
}
