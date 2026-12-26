// "עבור למפרש" ברשימת בחירת המפרשים (#8126, הדרך של #1172): כפתור נפרד ליד
// מפרש מסומן בלבד, מושבת עם הסבר כשאין לו קטע בפסקה, והסימון לא משתנה.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/widgets/lists/commentators_selection_panel.dart';

void main() {
  const rashba = 'חידושי הרשב"א על בבא בתרא';
  const pneiYehoshua = 'פני יהושע על בבא בתרא';
  const ritva = 'חידושי הריטב"א על בבא בתרא';
  const groups = [
    CommentatorGroup(title: 'ראשונים', commentators: [rashba, ritva]),
    CommentatorGroup(title: 'אחרונים', commentators: [pneiYehoshua]),
  ];

  late List<String> jumps;
  late List<List<String>> selectionChanges;

  Future<void> pumpPanel(
    WidgetTester tester, {
    List<String> selected = const [rashba, pneiYehoshua],
    Set<String> jumpTargets = const {rashba, pneiYehoshua},
    bool withJump = true,
  }) async {
    jumps = [];
    selectionChanges = [];
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: CommentatorsSelectionPanel(
              groups: groups,
              selectedCommentators: selected,
              onSelectionChanged: selectionChanges.add,
              bookTitle: 'בבא בתרא',
              onJumpToCommentator: withJump ? jumps.add : null,
              jumpTargets: jumpTargets,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder jumpButton(String tooltip) => find.ancestor(
    of: find.byTooltip(tooltip),
    matching: find.byType(IconButton),
  );

  testWidgets(
    'לחיצה על "עבור ל..." ליד מפרש מסומן קופצת אליו בלי לשנות סימון',
    (
      tester,
    ) async {
      await pumpPanel(tester);

      final button = jumpButton('עבור ל$pneiYehoshua');
      expect(button, findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(jumps, [pneiYehoshua]);
      expect(selectionChanges, isEmpty);
    },
  );

  testWidgets('למפרש שאינו מסומן אין כפתור מעבר', (tester) async {
    await pumpPanel(tester);

    expect(find.byTooltip('עבור ל$ritva'), findsNothing);
    expect(find.byTooltip('אין ל$ritva קטע בפסקה זו'), findsNothing);
  });

  testWidgets('מפרש מסומן בלי קטע בפסקה — הכפתור מושבת עם הסבר', (
    tester,
  ) async {
    await pumpPanel(tester, jumpTargets: const {rashba});

    final button = jumpButton('אין ל$pneiYehoshua קטע בפסקה זו');
    expect(button, findsOneWidget);
    expect(tester.widget<IconButton>(button).onPressed, isNull);
    await tester.tap(button, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(jumps, isEmpty);
  });

  testWidgets('בלי יעד גלילה (PDF וכדומה) — אין כפתור מעבר', (tester) async {
    await pumpPanel(tester, withJump: false);

    expect(find.byTooltip('עבור ל$rashba'), findsNothing);
    expect(find.byTooltip('עבור ל$pneiYehoshua'), findsNothing);
  });

  testWidgets('הכפתור נגיש במקלדת: Tab מגיע אליו ו-Enter קופץ', (tester) async {
    await pumpPanel(tester, selected: const [pneiYehoshua]);

    final button = jumpButton('עבור ל$pneiYehoshua');
    final focusNode = Focus.of(
      tester.element(
        find.descendant(of: button, matching: find.byType(Icon)),
      ),
    );
    var reached = false;
    for (var i = 0; i < 40 && !reached; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      reached = focusNode.hasPrimaryFocus;
    }
    expect(reached, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(jumps, [pneiYehoshua]);
  });
}
