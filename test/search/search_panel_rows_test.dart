import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/view/search_panel_rows.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../test_helpers/memory_cache_provider.dart';

import '../helpers/key_chords.dart';

Future<void> _pump(WidgetTester tester, Widget row) => tester.pumpWidget(
  MaterialApp(
    builder: (context, child) =>
        Directionality(textDirection: TextDirection.rtl, child: child!),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topRight,
        child: SizedBox(width: 440, child: row),
      ),
    ),
  ),
);

void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets('תפריט הבחירה ברוחב תוכנו, וצמוד לערך שבסוף השורה', (
    tester,
  ) async {
    final picked = <int>[];
    await _pump(
      tester,
      SearchChoiceRow<int>(
        title: 'צריך למצוא',
        value: 1,
        choices: const [
          SearchChoice(1, 'כל המילים', 'כולן'),
          SearchChoice(2, 'רוב המילים', 'יותר ממחצית'),
        ],
        onSelected: picked.add,
      ),
    );
    final row = tester.getRect(find.byType(SearchPanelRow));
    final value = tester.getRect(find.byType(SearchPanelValue));

    // כל השורה נלחצת, לא רק הערך.
    await tester.tap(find.text('צריך למצוא'));
    await tester.pumpAndSettle();
    final menu = tester.getRect(
      find
          .ancestor(
            of: find.text('יותר ממחצית'),
            matching: find.byType(SingleChildScrollView),
          )
          .first,
    );
    expect(menu.width, lessThan(row.width * 0.75));
    expect(menu.left, moreOrLessEquals(value.left, epsilon: 2));

    await tester.tap(find.text('רוב המילים'));
    await tester.pumpAndSettle();
    expect(picked, [2]);
  });

  testWidgets('כניסה לשדה המספר בוחרת אותו, וההקלדה מחליפה אותו', (
    tester,
  ) async {
    final sent = <int>[];
    await _pump(
      tester,
      SearchStepperRow(
        title: 'מרווח',
        value: 12,
        min: 0,
        max: 30,
        onChanged: sent.add,
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    final field = tester.state<EditableTextState>(find.byType(EditableText));
    expect(
      field.textEditingValue.selection,
      const TextSelection(baseOffset: 0, extentOffset: 2),
    );

    // לחיצה נוספת בשדה שכבר במיקוד מציבה סמן כרגיל.
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(field.textEditingValue.selection.isCollapsed, isTrue);
  });

  testWidgets('חץ חשוף משנה את המספר, וחץ עם צירוף נשאר לשדה', (tester) async {
    final sent = <int>[];
    await _pump(
      tester,
      SearchStepperRow(
        title: 'מרווח',
        value: 12,
        min: 0,
        max: 30,
        onChanged: sent.add,
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();

    for (final modifier in const [
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.metaLeft,
    ]) {
      await tester.sendKeyChord(LogicalKeyboardKey.arrowUp, [modifier]);
    }
    expect(sent, isEmpty);

    await tester.sendKeyChord(
      LogicalKeyboardKey.arrowUp,
      const [],
      repeats: 1,
    );
    expect(sent, [13, 14]);
  });
}
