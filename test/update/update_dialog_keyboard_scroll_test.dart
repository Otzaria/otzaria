// issue #7878: בחלון העדכון המיקוד יושב על "עדכן כעת", והחיצים רק עברו בין
// הכפתורים — יומן שינויים ארוך לא נגלל במקלדת.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/update/hebrew_update_widgets.dart';
import 'package:otzaria/update/updat_compat.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/input_dialog.dart';

// המדווח ב-Windows; בדסקטופ החיצים מעבירים מיקוד בין כפתורים.
final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);

void main() {
  Future<ScrollPosition> openDialog(
    WidgetTester tester, {
    FocusNode? openerFocus,
  }) async {
    await tester.binding.setSurfaceSize(const Size(900, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final changelog = [
      for (var i = 1; i <= 120; i++) '- שינוי מספר $i ביומן השינויים',
    ].join('\n');
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              focusNode: openerFocus,
              onPressed: () => hebrewDefaultDialog(
                context: context,
                latestVersion: '0.10.2',
                appVersion: '0.10.1',
                status: UpdatStatus.availableWithChangelog,
                changelog: changelog,
                checkForUpdate: () {},
                openDialog: () {},
                startUpdate: () {},
                launchInstaller: () async {},
                dismissUpdate: () {},
              ),
              child: const Text('פתח'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('פתח'));
    await tester.pumpAndSettle();
    final body = find.byType(MarkdownBody);
    expect(body, findsOneWidget);
    final position = tester
        .state<ScrollableState>(
          find.ancestor(of: body, matching: find.byType(Scrollable)).first,
        )
        .position;
    expect(position.maxScrollExtent, greaterThan(500));
    return position;
  }

  String? focusedButton() => primaryFocus?.context
      ?.findAncestorWidgetOfExactType<ActionButton>()
      ?.text;

  testWidgets('החיצים גוללים את יומן השינויים כשהמיקוד על הכפתור', (
    tester,
  ) async {
    final position = await openDialog(tester);
    // ברירת המחדל לא משתנה: המיקוד על "עדכן כעת".
    expect(focusedButton(), 'עדכן כעת');
    expect(position.pixels, 0);

    Future<double> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      return position.pixels;
    }

    final afterDown = await press(LogicalKeyboardKey.arrowDown);
    expect(afterDown, greaterThan(0), reason: 'חץ למטה לא גלל את היומן');
    final afterPageDown = await press(LogicalKeyboardKey.pageDown);
    expect(afterPageDown, greaterThan(afterDown));
    expect(await press(LogicalKeyboardKey.arrowUp), lessThan(afterPageDown));
    expect(await press(LogicalKeyboardKey.end), position.maxScrollExtent);
    expect(await press(LogicalKeyboardKey.home), 0);
    // המיקוד נשאר על הכפתור, ו-Enter מפעיל אותו כמו קודם.
    expect(focusedButton(), 'עדכן כעת');
  }, variant: _desktop);

  testWidgets('חיצים לצדדים ו-Tab לא גוללים, ו-Tab עובר בין הכפתורים', (
    tester,
  ) async {
    final position = await openDialog(tester);
    expect(focusedButton(), 'עדכן כעת');
    for (final key in [
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(position.pixels, 0, reason: '$key גלל את היומן');
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusedButton(), 'מאוחר יותר');
    expect(position.pixels, 0);
  }, variant: _desktop);

  testWidgets('שינוי גודל משאיר את המיקוד והגלילה בחלון העדכון', (
    tester,
  ) async {
    final opener = FocusNode();
    addTearDown(opener.dispose);
    final focus = FocusRepository.current;
    addTearDown(focus.resetForTesting);
    final position = await openDialog(tester, openerFocus: opener);
    focus.setScreenRestorer(
      restore: opener.requestFocus,
      canRestore: () => opener.canRequestFocus,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusedButton(), 'מאוחר יותר');

    await tester.binding.setSurfaceSize(const Size(800, 500));
    focus.scheduleRestoreDebounced();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(focusedButton(), 'מאוחר יותר');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));

    // סגירה אחרי בקשת שחזור ובטרם רץ ה-callback.
    focus.scheduleRestore();
    Navigator.of(tester.element(find.byType(MarkdownBody))).pop(false);
    await tester.pumpAndSettle();
    expect(opener.hasPrimaryFocus, isTrue);
  }, variant: _desktop);

  testWidgets('שחזור במקסום מכבד דיאלוג קלט מעל חלון העדכון', (
    tester,
  ) async {
    final position = await openDialog(tester);
    final focus = FocusRepository.current;
    final changelog = find.byType(MarkdownBody);
    final input = showInputDialog(
      context: tester.element(changelog),
      title: 'אימות',
      labelText: 'סיסמה',
    );
    await tester.pumpAndSettle();

    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.focusNode.hasPrimaryFocus, isTrue);
    focus.scheduleRestore();
    await tester.pumpAndSettle();
    expect(editable.focusNode.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(position.pixels, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(await input, isNull);
    expect(focusedButton(), 'עדכן כעת');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
  }, variant: _desktop);
}
