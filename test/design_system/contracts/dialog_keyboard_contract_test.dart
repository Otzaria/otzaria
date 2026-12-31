import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/lists/marked_list_row.dart';
import 'package:otzaria/widgets/misc/keyboard_dialog_navigation.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;

import 'contract_harness.dart';

void main() {
  group('DialogKeyboardNavigator', () {
    late int confirms;
    late int presses;
    late FocusNode inner;
    late FocusNode singleLine;
    late FocusNode multiLine;
    late FocusNode button;
    late TextEditingController ltrText;

    setUp(() {
      confirms = 0;
      presses = 0;
      inner = FocusNode();
      singleLine = FocusNode();
      multiLine = FocusNode();
      button = FocusNode();
      ltrText = TextEditingController(text: 'abc');
    });

    tearDown(() {
      inner.dispose();
      singleLine.dispose();
      multiLine.dispose();
      button.dispose();
      ltrText.dispose();
    });

    /// פותח דיאלוג עם הנווט, שדה חד־שורתי, שדה רב־שורתי, כפתור ורכיב שאינו
    /// מגיב ל-Enter, וממקד את [focus].
    Future<DialogOutcome<Object>> open(
      WidgetTester tester, {
      required FocusNode Function() focus,
      bool handleEnterKey = true,
      bool barrierDismissible = true,
    }) async {
      final outcome = await openDialog<Object>(
        tester,
        (context) => showDialog<Object>(
          context: context,
          barrierDismissible: barrierDismissible,
          builder: (_) => DialogKeyboardNavigator(
            onConfirm: () => confirms++,
            handleEnterKey: handleEnterKey,
            dismissResult: 'נסגר',
            child: Material(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Focus(focusNode: inner, child: const Text('פנימי')),
                  TextField(focusNode: singleLine),
                  TextField(focusNode: multiLine, maxLines: 3),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: TextField(controller: ltrText),
                  ),
                  TextButton(
                    focusNode: button,
                    onPressed: () => presses++,
                    child: const Text('כפתור'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      focus().requestFocus();
      await tester.pump();
      return outcome;
    }

    testWidgets('Enter בשדה חד־שורתי מפעיל את onConfirm', (tester) async {
      await open(tester, focus: () => singleLine);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(confirms, 1);
    });

    testWidgets('handleEnterKey=false: Enter בשדה חד־שורתי עובר לשדה', (
      tester,
    ) async {
      await open(tester, focus: () => singleLine, handleEnterKey: false);
      final handled = await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(handled, isFalse);
      expect(confirms, 0);
    });

    testWidgets('Enter בשדה רב־שורתי לא נבלע (מוסיף שורה)', (tester) async {
      final outcome = await open(tester, focus: () => multiLine);
      final handled = await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(handled, isFalse, reason: 'המקש ממשיך לשדה ומוסיף שורה');
      expect(confirms, 0);
      expect(outcome.closed, isFalse);
    });

    testWidgets('Enter על כפתור ממוקד מפעיל את הכפתור ולא את onConfirm', (
      tester,
    ) async {
      await open(tester, focus: () => button);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect((presses, confirms), (1, 0));
    });

    testWidgets('Enter על רכיב שאינו מגיב ל-Enter מפעיל את onConfirm', (
      tester,
    ) async {
      await open(tester, focus: () => inner);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      expect(confirms, 1);
    });

    for (final modifier in [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.metaLeft,
    ]) {
      for (final inField in [true, false]) {
        testWidgets(
          '${modifier.debugName}+Enter אינו מאשר (${inField ? 'שדה' : 'רכיב'})',
          (tester) async {
            await open(tester, focus: () => inField ? singleLine : inner);
            for (final key in [
              LogicalKeyboardKey.enter,
              LogicalKeyboardKey.numpadEnter,
            ]) {
              await tester.sendKeyDownEvent(modifier);
              final handled = await tester.sendKeyEvent(key);
              await tester.sendKeyUpEvent(modifier);
              expect(confirms, 0);
              // מקש שחוזר למערכת מגיע לשדה כ-onSubmitted ב-Windows ובלינוקס.
              expect(handled, inField);
            }
          },
        );
      }
    }

    testWidgets('Ctrl+Enter שהוגדר סביב הדיאלוג פועל פעם אחת', (tester) async {
      var sends = 0;
      await showInApp<void>(
        tester,
        CallbackShortcuts(
          bindings: {
            const SingleActivator(
              LogicalKeyboardKey.enter,
              control: true,
            ): () =>
                sends++,
          },
          child: AppDialogFrame(
            title: 'טופס',
            icon: Icons.edit,
            onConfirm: () => confirms++,
            child: const TextField(autofocus: true),
          ),
        ),
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect((sends, confirms), (1, 0));
    });

    testWidgets('Enter באמצע הרכבת טקסט ב-IME עובר לשדה ואינו מאשר', (
      tester,
    ) async {
      await open(tester, focus: () => singleLine);
      final field = tester.widget<TextField>(find.byType(TextField).first);
      final editable = tester.state<EditableTextState>(
        find.descendant(
          of: find.byWidget(field),
          matching: find.byType(EditableText),
        ),
      );
      const composing = TextEditingValue(
        text: 'nihon',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      );
      editable.updateEditingValue(composing);
      await tester.pump();
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.enter), isFalse);
      expect(confirms, 0);
      editable.updateEditingValue(
        composing.copyWith(composing: TextRange.empty),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(confirms, 1);
    });

    testWidgets('חיצים מגיעים לשדה הטקסט', (tester) async {
      await open(tester, focus: () => singleLine);
      await tester.tap(find.byType(TextField).at(2));
      await tester.pump();
      ltrText.selection = const TextSelection.collapsed(offset: 3);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(ltrText.selection, const TextSelection.collapsed(offset: 2));
    });

    testWidgets('Escape סוגר עם dismissResult גם כשהרקע לא סוגר', (
      tester,
    ) async {
      final outcome = await open(
        tester,
        focus: () => singleLine,
        barrierDismissible: false,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(outcome.closed, isTrue);
      expect(outcome.value, 'נסגר');
    });
  });

  group('AppDialog — מקלדת', () {
    testWidgets('twoActions: Enter מחזיר true', (tester) async {
      final outcome = await showInApp<bool>(
        tester,
        const AppDialog.twoActions(title: 'כותרת', content: 'תוכן'),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(outcome.closed, isTrue);
      expect(outcome.value, isTrue);
    });

    testWidgets('twoActions: Escape מחזיר false', (tester) async {
      final outcome = await showInApp<bool>(
        tester,
        const AppDialog.twoActions(title: 'כותרת', content: 'תוכן'),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(outcome.closed, isTrue);
      expect(outcome.value, isFalse);
    });

    testWidgets('warning: Enter מחזיר false (הביטול ממוקד)', (tester) async {
      final outcome = await showInApp<bool>(
        tester,
        const AppDialog.warning(title: 'כותרת', content: 'תוכן'),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(outcome.value, isFalse);
    });

    testWidgets('warning: חץ ואז Enter מחזיר true', (tester) async {
      final outcome = await showInApp<bool>(
        tester,
        const AppDialog.warning(title: 'כותרת', content: 'תוכן'),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(outcome.value, isTrue);
    });

    testWidgets('twoActions עם handleEnterKey=false: Enter לא סוגר', (
      tester,
    ) async {
      final outcome = await showInApp<bool>(
        tester,
        const AppDialog.twoActions(
          title: 'כותרת',
          content: 'תוכן',
          handleEnterKey: false,
        ),
      );
      // הפוקוס על כפתור האישור; Enter עובר ל-Shortcuts של האפליקציה ומפעיל אותו.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(outcome.value, isTrue);
    });
  });

  group('AppDialog — Enter לפי הפוקוס', () {
    testWidgets('twoActions: Enter על "ביטול" מחזיר false', (tester) async {
      final outcome = await showInApp<bool>(
        tester,
        const AppDialog.twoActions(title: 'כותרת', content: 'תוכן'),
      );
      Focus.of(tester.element(find.text('ביטול'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(outcome.closed, isTrue);
      expect(outcome.value, isFalse);
    });

    testWidgets('customContent: Enter על תיבת סימון מסמן ולא סוגר', (
      tester,
    ) async {
      var checked = false;
      final checkboxFocus = FocusNode();
      addTearDown(checkboxFocus.dispose);
      final outcome = await showInApp<bool>(
        tester,
        StatefulBuilder(
          builder: (context, setState) => AppDialog.twoActions(
            title: 'כותרת',
            content: '',
            customContent: Checkbox(
              focusNode: checkboxFocus,
              value: checked,
              onChanged: (v) => setState(() => checked = v!),
            ),
          ),
        ),
      );
      checkboxFocus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(checked, isTrue);
      expect(outcome.closed, isFalse);
    });

    testWidgets('customContent: Enter בשדה רב־שורתי לא סוגר', (tester) async {
      final outcome = await showInApp<bool>(
        tester,
        const AppDialog.twoActions(
          title: 'כותרת',
          content: '',
          customContent: TextField(maxLines: 4),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      final handled = await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(handled, isFalse);
      expect(outcome.closed, isFalse);
    });

    testWidgets('customContent: Enter בשדה חד־שורתי מאשר', (tester) async {
      final outcome = await showInApp<bool>(
        tester,
        const AppDialog.twoActions(
          title: 'כותרת',
          content: '',
          customContent: TextField(),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(outcome.value, isTrue);
    });
  });

  group('שינויים שלא נשמרו (isDirty)', () {
    late ValueNotifier<bool> dirty;

    setUp(() => dirty = ValueNotifier(true));
    tearDown(() => dirty.dispose());

    // ל-X צריך medium: ב-small אין X (DD-07).
    Future<DialogOutcome<bool>> open(
      WidgetTester tester, {
      AppDialogSize size = AppDialogSize.small,
    }) => openDialog<bool>(
      tester,
      (context) => showTwoActionsDialog(
        context: context,
        title: 'עריכה',
        content: 'תוכן',
        isDirty: dirty,
        size: size,
      ),
    );

    Future<void> answer(WidgetTester tester, String button) async {
      expect(find.text('לסגור בלי לשמור?'), findsOneWidget);
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
    }

    final exits = <String, Future<void> Function(WidgetTester)>{
      'Escape': (t) => t.sendKeyEvent(LogicalKeyboardKey.escape),
      'ביטול': (t) => t.tap(find.text('ביטול')),
      'X': (t) => t.tap(find.byTooltip('סגור')),
      'לחיצה בחוץ': (t) => t.tapAt(const Offset(5, 5)),
      'חזרה': (t) => t.binding.handlePopRoute(),
    };

    for (final MapEntry(key: name, value: exit) in exits.entries) {
      testWidgets('$name שואל, "המשך לערוך" משאיר פתוח', (tester) async {
        final outcome = await open(
          tester,
          size: name == 'X' ? AppDialogSize.medium : AppDialogSize.small,
        );
        await exit(tester);
        await tester.pumpAndSettle();
        await answer(tester, 'המשך לערוך');
        expect(outcome.closed, isFalse);
        expect(find.text('עריכה'), findsOneWidget);
      });

      testWidgets('$name שואל, "סגור בלי לשמור" סוגר', (tester) async {
        final outcome = await open(
          tester,
          size: name == 'X' ? AppDialogSize.medium : AppDialogSize.small,
        );
        await exit(tester);
        await tester.pumpAndSettle();
        await answer(tester, 'סגור בלי לשמור');
        expect(outcome.closed, isTrue);
        expect(outcome.value, isNot(isTrue));
      });
    }

    testWidgets('בלי שינויים Escape סוגר בלי לשאול', (tester) async {
      dirty.value = false;
      final outcome = await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('לסגור בלי לשמור?'), findsNothing);
      expect(outcome.closed, isTrue);
      expect(outcome.value, isFalse);
    });

    testWidgets('אישור סוגר בלי לשאול', (tester) async {
      final outcome = await open(tester);
      await tester.tap(find.text('אישור'));
      await tester.pumpAndSettle();
      expect(find.text('לסגור בלי לשמור?'), findsNothing);
      expect(outcome.value, isTrue);
    });

    testWidgets('AppDialogFrame: Escape שואל', (tester) async {
      final outcome = await showInApp<void>(
        tester,
        AppDialogFrame(
          title: 'טופס',
          icon: Icons.edit,
          isDirty: dirty,
          confirmDiscard: confirmDiscardChanges,
          child: const Focus(autofocus: true, child: Text('גוף')),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await answer(tester, 'סגור בלי לשמור');
      expect(outcome.closed, isTrue);
    });

    testWidgets('AppDialogFrame: X שואל', (tester) async {
      final outcome = await showInApp<void>(
        tester,
        AppDialogFrame(
          title: 'טופס',
          icon: Icons.edit,
          isDirty: dirty,
          confirmDiscard: confirmDiscardChanges,
          child: const Text('גוף'),
        ),
      );
      await tester.tap(find.byTooltip('סגור'));
      await tester.pumpAndSettle();
      await answer(tester, 'המשך לערוך');
      expect(outcome.closed, isFalse);
    });
  });

  group('onDismissRequest: שאלת סגירה של הטופס עצמו', () {
    final exits = <String, Future<void> Function(WidgetTester)>{
      'Escape': (t) => t.sendKeyEvent(LogicalKeyboardKey.escape),
      'X': (t) => t.tap(find.byTooltip('סגור')),
      'לחיצה בחוץ': (t) => t.tapAt(const Offset(5, 5)),
      'חזרה': (t) => t.binding.handlePopRoute(),
    };

    for (final MapEntry(key: name, value: exit) in exits.entries) {
      testWidgets('$name קורא לו ולא סוגר', (tester) async {
        var requests = 0;
        final outcome = await showInApp<void>(
          tester,
          AppDialogFrame(
            title: 'עורך',
            icon: Icons.edit,
            onDismissRequest: () => requests++,
            child: const Focus(autofocus: true, child: Text('גוף')),
          ),
        );
        await exit(tester);
        await tester.pumpAndSettle();
        expect(requests, 1);
        expect(outcome.closed, isFalse);
        expect(find.text('לסגור בלי לשמור?'), findsNothing);
      });
    }

    testWidgets('הקורא סוגר ב-Navigator.pop', (tester) async {
      final outcome = await openDialog<void>(
        tester,
        (context) => showDialog<void>(
          context: context,
          builder: (dialogContext) => AppDialogFrame(
            title: 'עורך',
            icon: Icons.edit,
            onDismissRequest: () => Navigator.of(dialogContext).pop(),
            child: const Focus(autofocus: true, child: Text('גוף')),
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(outcome.closed, isTrue);
    });
  });

  group('סגירת החלון: confirmWindowClose (q11 Q3)', () {
    late ValueNotifier<bool> dirty;

    setUp(() => dirty = ValueNotifier(true));
    tearDown(() => dirty.dispose());

    Future<DialogOutcome<bool>> open(WidgetTester tester) => openDialog<bool>(
      tester,
      (context) => showTwoActionsDialog(
        context: context,
        title: 'עריכה',
        content: 'תוכן',
        isDirty: dirty,
      ),
    );

    /// מבקש סגירת חלון ומחזיר את התשובה, אחרי שהשאלה (אם יש) נענתה.
    Future<bool?> closeWindow(
      WidgetTester tester, {
      String? answer,
      AppWindowKeys? window,
    }) async {
      bool? allowed;
      unawaited(
        DialogDismissGuard.confirmWindowClose(
          window: window,
        ).then((value) => allowed = value),
      );
      await tester.pumpAndSettle();
      if (answer != null) {
        expect(find.text('לסגור בלי לשמור?'), findsOneWidget);
        await tester.tap(find.text(answer));
        await tester.pumpAndSettle();
      } else {
        expect(find.text('לסגור בלי לשמור?'), findsNothing);
      }
      return allowed;
    }

    testWidgets('שינויים: "המשך לערוך" עוצר את הסגירה ומשאיר את הדיאלוג', (
      tester,
    ) async {
      final outcome = await open(tester);
      expect(await closeWindow(tester, answer: 'המשך לערוך'), isFalse);
      expect(outcome.closed, isFalse);
      expect(find.text('עריכה'), findsOneWidget);
    });

    testWidgets('שינויים: "סגור בלי לשמור" סוגר את הדיאלוג ומתיר', (
      tester,
    ) async {
      final outcome = await open(tester);
      expect(await closeWindow(tester, answer: 'סגור בלי לשמור'), isTrue);
      expect(outcome.closed, isTrue);
      expect(outcome.value, isNot(isTrue));
    });

    testWidgets('בלי שינויים: מתיר בלי לשאול, והדיאלוג לא נוגע', (
      tester,
    ) async {
      dirty.value = false;
      final outcome = await open(tester);
      expect(await closeWindow(tester), isTrue);
      expect(outcome.closed, isFalse);
    });

    testWidgets('דיאלוג בחלון אחר אינו נשאל בסגירת החלון הזה', (tester) async {
      await open(tester);
      final other = AppWindowKeys(id: const AppWindowId('window-view-9'));
      expect(await closeWindow(tester, window: other), isTrue);
      expect(find.text('עריכה'), findsOneWidget);
    });

    testWidgets('תפריט מעל הדיאלוג נסגר, והשאלה נפתחת מעל הדיאלוג', (
      tester,
    ) async {
      final outcome = await open(tester);
      final context = tester.element(find.text('תוכן'));
      unawaited(
        showMenu<void>(
          context: context,
          position: const RelativeRect.fromLTRB(10, 10, 10, 10),
          items: const [PopupMenuItem(child: Text('פריט'))],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('פריט'), findsOneWidget);
      expect(await closeWindow(tester, answer: 'סגור בלי לשמור'), isTrue);
      expect(find.text('פריט'), findsNothing);
      expect(outcome.closed, isTrue);
    });

    testWidgets('Escape שכבר שואל: סגירת החלון מחכה לאותה שאלה', (
      tester,
    ) async {
      final outcome = await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(await closeWindow(tester, answer: 'סגור בלי לשמור'), isTrue);
      expect(outcome.closed, isTrue);
    });

    for (final closes in [true, false]) {
      testWidgets(
        'onDismissRequest: סגירת החלון ממתינה לשאלת הטופס '
        '(${closes ? 'נסגר' : 'נשאר'})',
        (tester) async {
          var requests = 0;
          late BuildContext dialogContext;
          final outcome = await openDialog<void>(
            tester,
            (context) => showDialog<void>(
              context: context,
              builder: (context) {
                dialogContext = context;
                return AppDialogFrame(
                  title: 'עורך',
                  icon: Icons.edit,
                  onDismissRequest: () async {
                    requests++;
                    await Future<void>.delayed(Duration.zero);
                    if (closes && dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  },
                  child: const Text('גוף'),
                );
              },
            ),
          );
          expect(await closeWindow(tester), closes);
          expect(requests, 1);
          expect(outcome.closed, closes);
        },
      );
    }
  });

  group('AppDialogFrame — מקלדת', () {
    const focusedBody = Focus(autofocus: true, child: Text('גוף'));

    testWidgets('בלי onConfirm Enter לא סוגר ו-Escape סוגר', (tester) async {
      final outcome = await showInApp<void>(
        tester,
        const AppDialogFrame(
          title: 'רשימה',
          icon: Icons.list,
          child: focusedBody,
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(outcome.closed, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(outcome.closed, isTrue);
    });

    for (final handleEnterKey in [false, true]) {
      testWidgets('onConfirm עם handleEnterKey=$handleEnterKey', (
        tester,
      ) async {
        var confirms = 0;
        await showInApp<void>(
          tester,
          AppDialogFrame(
            title: 'רשימה',
            icon: Icons.list,
            onConfirm: () => confirms++,
            handleEnterKey: handleEnterKey,
            child: focusedBody,
          ),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        expect(confirms, handleEnterKey ? 1 : 0);
      });
    }

    testWidgets('closeEnabled=false: Escape לא סוגר', (tester) async {
      final outcome = await showInApp<void>(
        tester,
        const AppDialogFrame(
          title: 'רשימה',
          icon: Icons.list,
          closeEnabled: false,
          child: focusedBody,
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(outcome.closed, isFalse);
    });
  });

  group('דיאלוג שנפתח בלי רכיב ממוקד', () {
    late int confirms;
    setUp(() => confirms = 0);

    Future<DialogOutcome<Object>> open(
      WidgetTester tester, {
      Widget child = const Text('גוף'),
      bool barrierDismissible = false,
    }) async {
      final outcome = await openDialog<Object>(
        tester,
        (context) => showDialog<Object>(
          context: context,
          barrierDismissible: barrierDismissible,
          builder: (_) => AppDialogFrame(
            title: 'שאלה',
            icon: Icons.list,
            dismissResult: 'נסגר',
            onConfirm: () => confirms++,
            child: child,
          ),
        ),
      );
      return outcome;
    }

    for (final barrierDismissible in [false, true]) {
      testWidgets('Escape סוגר (barrierDismissible=$barrierDismissible)', (
        tester,
      ) async {
        final outcome = await open(
          tester,
          barrierDismissible: barrierDismissible,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(outcome.closed, isTrue);
        expect(outcome.value, 'נסגר');
      });
    }

    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
    ]) {
      testWidgets('${key.keyLabel} מאשר פעם אחת', (tester) async {
        await open(tester);
        await tester.sendKeyEvent(key);
        expect(confirms, 1);
      });
    }

    testWidgets('אחרי לחיצה שמוציאה את המיקוד מהשדה Escape סוגר', (
      tester,
    ) async {
      final outcome = await open(
        tester,
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [Text('גוף'), TextField(autofocus: true)],
        ),
      );
      final field = tester.state<EditableTextState>(find.byType(EditableText));
      field.widget.focusNode.unfocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(outcome.closed, isTrue);
    });

    testWidgets('שדה עם autofocus שנבנה מאוחר עדיין מקבל את המיקוד', (
      tester,
    ) async {
      final loaded = ValueNotifier(false);
      addTearDown(loaded.dispose);
      await open(
        tester,
        child: ValueListenableBuilder<bool>(
          valueListenable: loaded,
          builder: (_, value, _) =>
              value ? const TextField(autofocus: true) : const Text('טוען'),
        ),
      );
      loaded.value = true;
      await tester.pumpAndSettle();
      final field = tester.state<EditableTextState>(find.byType(EditableText));
      expect(field.widget.focusNode.hasPrimaryFocus, isTrue);
    });

    testWidgets('דיאלוג מעליו: המקשים שייכים לעליון בלבד', (tester) async {
      final lower = await open(tester);
      var upperClosed = false;
      unawaited(
        showDialog<void>(
          context: tester.element(find.text('גוף')),
          barrierDismissible: false,
          builder: (_) => const AppDialogFrame(
            title: 'עליון',
            icon: Icons.list,
            child: Text('גוף עליון'),
          ),
        ).then((_) => upperClosed = true),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(confirms, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect((upperClosed, lower.closed), (true, false));
    });

    testWidgets('דיאלוג בחלון שאינו פעיל אינו מגיב', (tester) async {
      final window = _FakeWindow();
      final other = AppWindowKeys(id: const AppWindowId('window-view-9'));
      final outcome = await showInApp<void>(
        tester,
        AppWindowScope(
          controller: window,
          geometry: window,
          keys: other,
          child: AppDialogFrame(
            title: 'שאלה',
            icon: Icons.list,
            onConfirm: () => confirms++,
            child: const Text('גוף'),
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(confirms, 0);
      expect(outcome.closed, isFalse);
    });
  });

  group('החזקת מקש מהשכבה הקודמת', () {
    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
      LogicalKeyboardKey.space,
    ]) {
      testWidgets('${key.debugName}: אינה לוחצת על הכפתור הממוקד', (
        tester,
      ) async {
        final opener = FocusNode();
        addTearDown(opener.dispose);
        bool? answer;
        await pumpInApp(
          tester,
          Builder(
            builder: (context) => TextButton(
              focusNode: opener,
              onPressed: () async => answer = await showTwoActionsDialog(
                context: context,
                title: 'שאלה',
                content: 'תוכן',
              ),
              child: const Text('פתח'),
            ),
          ),
        );
        opener.requestFocus();
        await tester.pump();
        await tester.sendKeyDownEvent(key);
        await tester.pumpAndSettle();
        expect(find.text('שאלה'), findsOneWidget);
        await tester.sendKeyRepeatEvent(key);
        await tester.pumpAndSettle();
        expect(answer, isNull);
        expect(find.text('שאלה'), findsOneWidget);
        await tester.sendKeyUpEvent(key);
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(answer, isTrue);
      });
    }

    testWidgets('Escape: נסגרת שכבה אחת בלבד', (tester) async {
      final lower = await showInApp<bool>(
        tester,
        const AppDialog.twoActions(title: 'תחתון', content: 'גוף תחתון'),
      );
      unawaited(
        showTwoActionsDialog(
          context: tester.element(find.text('גוף תחתון')),
          title: 'עליון',
          content: 'תוכן',
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('עליון'), findsNothing);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(lower.closed, isFalse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(lower.closed, isTrue);
    });

    testWidgets('בשדה טקסט החזקת רווח ו-Enter מגיעה לשדה', (tester) async {
      await showInApp<bool>(
        tester,
        const AppDialog.twoActions(
          title: 'כותרת',
          customContent: TextField(maxLines: 3),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      for (final key in [LogicalKeyboardKey.space, LogicalKeyboardKey.enter]) {
        await tester.sendKeyDownEvent(key);
        expect(await tester.sendKeyRepeatEvent(key), isFalse);
        await tester.sendKeyUpEvent(key);
      }
    });
  });

  testWidgets('החזקת Enter לתוך דיאלוג קלט אינה מאשרת אותו', (tester) async {
    final outcome = await openDialog<String>(
      tester,
      (context) => showInputDialog(
        context: context,
        title: 'שינוי שם',
        labelText: 'שם',
        initialValue: 'ישן',
      ),
    );
    // מקש שחוזר למערכת מגיע לשדה כ-onSubmitted ב-Windows ובלינוקס.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter),
      isTrue,
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(outcome.closed, isFalse);
  });

  group('SelectionDialog — מקלדת', () {
    const items = [
      SelectionItem(label: 'אלף', value: 1),
      SelectionItem(label: 'בית', value: 2),
    ];

    testWidgets('לחיצה על פריט מחזירה את ערכו', (tester) async {
      final outcome = await showInApp<int>(
        tester,
        const SelectionDialog<int>(title: 'בחירה', items: items),
      );
      await tester.tap(find.text('בית'));
      await tester.pumpAndSettle();
      expect(outcome.value, 2);
    });

    testWidgets('Enter בשדה החיפוש לא סוגר', (tester) async {
      final outcome = await showInApp<int>(
        tester,
        const SelectionDialog<int>(title: 'בחירה', items: items),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(outcome.closed, isFalse);
    });

    final many = [
      for (var i = 0; i < 100; i++) SelectionItem(label: 'פריט $i', value: i),
    ];

    String? markedLabel(WidgetTester tester) {
      final marked = find.byWidgetPredicate(
        (widget) => widget is MarkedListRow && widget.isMarked,
      );
      if (marked.evaluate().isEmpty) return null;
      return tester
          .widget<Text>(
            find.descendant(of: marked, matching: find.byType(Text)).first,
          )
          .data;
    }

    void expectInView(WidgetTester tester, String label) {
      final list = tester.getRect(find.byType(SuperListView));
      final row = tester.getRect(find.widgetWithText(ListTile, label));
      expect(row.top, greaterThanOrEqualTo(list.top - 0.1), reason: label);
      expect(row.bottom, lessThanOrEqualTo(list.bottom + 0.1), reason: label);
    }

    Future<void> press(
      WidgetTester tester,
      LogicalKeyboardKey key, [
      int times = 1,
    ]) async {
      for (var i = 0; i < times; i++) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }
    }

    testWidgets('חיצים מהשדה מסמנים שורה גלויה, ו-Enter בוחר אותה', (
      tester,
    ) async {
      final outcome = await showInApp<int>(
        tester,
        SelectionDialog<int>(title: 'בחירה', items: many),
      );
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(markedLabel(tester), 'פריט 0');
      await press(tester, LogicalKeyboardKey.arrowDown, 24);
      expect(markedLabel(tester), 'פריט 24');
      expectInView(tester, 'פריט 24');
      await press(tester, LogicalKeyboardKey.arrowUp, 23);
      expect(markedLabel(tester), 'פריט 1');
      expectInView(tester, 'פריט 1');
      await press(tester, LogicalKeyboardKey.pageDown);
      final afterPage = markedLabel(tester)!;
      expect(int.parse(afterPage.split(' ').last), greaterThan(2));
      expectInView(tester, afterPage);

      await press(tester, LogicalKeyboardKey.numpadEnter);
      expect(outcome.closed, isTrue);
      expect('פריט ${outcome.value}', afterPage);
    });

    testWidgets('Enter בלי סימון בוחר רק התאמה יחידה', (tester) async {
      final outcome = await showInApp<int>(
        tester,
        SelectionDialog<int>(title: 'בחירה', items: many),
      );
      await tester.enterText(find.byType(TextField), 'פריט 9');
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.enter);
      expect(outcome.closed, isFalse, reason: 'כמה התאמות');

      await tester.enterText(find.byType(TextField), 'אין כזה');
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(outcome.closed, isFalse, reason: 'אין התאמות');

      await tester.enterText(find.byType(TextField), 'פריט 97');
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.enter);
      expect(outcome.value, 97);
    });

    testWidgets('סינון שומר על הפריט המסומן כל עוד הוא מוצג', (tester) async {
      await showInApp<int>(
        tester,
        SelectionDialog<int>(title: 'בחירה', items: many),
      );
      await press(tester, LogicalKeyboardKey.arrowDown, 13);
      expect(markedLabel(tester), 'פריט 12');
      await tester.enterText(find.byType(TextField), '2');
      await tester.pumpAndSettle();
      expect(markedLabel(tester), 'פריט 12');
      await tester.enterText(find.byType(TextField), '25');
      await tester.pumpAndSettle();
      expect(markedLabel(tester), isNull);
    });

    testWidgets('פריט מושבת מדולג ואינו נבחר', (tester) async {
      final outcome = await showInApp<int>(
        tester,
        const SelectionDialog<int>(
          title: 'בחירה',
          items: [
            SelectionItem(label: 'אלף', value: 1, enabled: false),
            SelectionItem(label: 'בית', value: 2),
            SelectionItem(label: 'גימל', value: 3, enabled: false),
            SelectionItem(label: 'דלת', value: 4),
          ],
        ),
      );
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(markedLabel(tester), 'בית');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(markedLabel(tester), 'דלת');
      await tester.tap(find.text('גימל'));
      await tester.pumpAndSettle();
      expect(outcome.closed, isFalse);
      await press(tester, LogicalKeyboardKey.enter);
      expect(outcome.value, 4);
    });

    testWidgets('Tab: מהשדה לשורה המסומנת ומשם לביטול, וחזרה', (tester) async {
      final outcome = await showInApp<int>(
        tester,
        SelectionDialog<int>(
          title: 'בחירה',
          items: many,
          initialValue: 60,
        ),
      );
      expectInView(tester, 'פריט 60');
      final field = FocusManager.instance.primaryFocus;
      bool focused(String text) =>
          Focus.of(tester.element(find.text(text))).hasPrimaryFocus;

      await press(tester, LogicalKeyboardKey.tab);
      expect(focused('פריט 60'), isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(field!.hasFocus, isTrue);
      expect(markedLabel(tester), 'פריט 61');
      await press(tester, LogicalKeyboardKey.tab);
      expect(focused('פריט 61'), isTrue);
      await press(tester, LogicalKeyboardKey.tab);
      expect(focused('ביטול'), isTrue);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await press(tester, LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(focused('פריט 61'), isTrue);
      expect(markedLabel(tester), 'פריט 61');
      await press(tester, LogicalKeyboardKey.enter);
      expect(outcome.value, 61);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('Enter על פריט ממוקד בוחר אותו', (tester) async {
      final outcome = await showInApp<int>(
        tester,
        const SelectionDialog<int>(title: 'בחירה', items: items),
      );
      Focus.of(tester.element(find.text('בית'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(outcome.closed, isTrue);
      expect(outcome.value, 2);
    });

    testWidgets('Escape סוגר גם כשהרקע לא סוגר', (tester) async {
      final outcome = await openDialog<int>(
        tester,
        (context) => showSelectionDialog<int>(
          context: context,
          title: 'בחירה',
          items: items,
          barrierDismissible: false,
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(outcome.closed, isTrue);
      expect(outcome.value, isNull);
    });
  });

  group('גלילת גוף לקריאה בלבד', () {
    ScrollPosition bodyOf(WidgetTester tester, Finder within) => tester
        .stateList<ScrollableState>(
          find.descendant(of: within, matching: find.byType(Scrollable)),
        )
        .firstWhere((s) => s.position.axis == Axis.vertical)
        .position;

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    final longText = List.filled(120, 'שורה ארוכה').join('\n');

    testWidgets('הודעת טקסט ארוכה נגללת, ו-Enter נשאר של הכפתור הממוקד', (
      tester,
    ) async {
      final outcome = await openDialog<bool>(
        tester,
        (context) => showWarningDialog(
          context: context,
          title: 'אזהרה',
          content: longText,
        ),
      );
      final body = bodyOf(tester, find.byType(AppDialogFrame));
      await press(tester, LogicalKeyboardKey.arrowDown);
      final line = body.pixels;
      expect(line, greaterThan(0));
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(body.pixels, greaterThan(line * 2));
      await press(tester, LogicalKeyboardKey.end);
      expect(body.pixels, body.maxScrollExtent);
      await press(tester, LogicalKeyboardKey.home);
      expect(body.pixels, 0);
      await press(tester, LogicalKeyboardKey.enter);
      expect(outcome.value, isFalse);
    });

    testWidgets('הודעה קצרה: חיצים ממשיכים לעבור בין הכפתורים', (tester) async {
      await showInApp<bool>(
        tester,
        const AppDialog.twoActions(title: 'כותרת', content: 'תוכן'),
      );
      expect(
        await tester.sendKeyEvent(LogicalKeyboardKey.home),
        isFalse,
      );
    });

    testWidgets('שדה חיפוש מעל הגוף: Home ו-End נשארים לשדה', (tester) async {
      await showInApp<void>(
        tester,
        AppDialogFrame(
          title: 'רשימה',
          icon: Icons.list,
          scrollBodyWithKeys: true,
          height: 400,
          child: Column(
            children: [
              const TextField(autofocus: true),
              Expanded(
                child: ListView(
                  children: [for (var i = 0; i < 80; i++) Text('שורה $i')],
                ),
              ),
            ],
          ),
        ),
      );
      final body = bodyOf(tester, find.byType(ListView));
      await press(tester, LogicalKeyboardKey.end);
      expect(body.pixels, 0);
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(body.pixels, greaterThan(0));
    });
  });
}

class _FakeWindow extends Fake
    implements AppWindowController, AppWindowGeometry {}
