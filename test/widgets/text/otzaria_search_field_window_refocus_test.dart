import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderEditable;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';

import '../../test_helpers/second_test_view.dart';

/// issue #5127: חזרה לחלון אוצריא (Alt+Tab) בחרה את כל הטקסט בשדה החיפוש,
/// והסמן לא חזר למקום שבו הפסיקו להקליד.
void main() {
  late TextEditingController controller;
  late FocusNode focusNode;

  Future<void> pumpField(
    WidgetTester tester, {
    SecondTestView? secondView,
  }) async {
    controller = TextEditingController();
    focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);
    final previous = tester.binding.lifecycleState;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        previous ?? AppLifecycleState.detached,
      ),
    );
    final app = MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            Directionality(
              textDirection: TextDirection.rtl,
              child: OtzariaSearchField(
                controller: controller,
                focusNode: focusNode,
                hintText: 'חיפוש',
              ),
            ),
            const Focus(child: Text('אחר')),
          ],
        ),
      ),
    );
    if (secondView == null) {
      await tester.pumpWidget(app);
    } else {
      await tester.pumpWidget(
        ViewCollection(
          views: [
            View(view: tester.view, child: app),
            View(
              view: secondView,
              child: const MaterialApp(
                home: Scaffold(
                  body: Focus(autofocus: true, child: Text('חלון שני')),
                ),
              ),
            ),
          ],
        ),
        wrapWithView: false,
      );
    }
    focusNode.requestFocus();
    await tester.pump();
    controller.value = const TextEditingValue(
      text: 'שלום עולם',
      selection: TextSelection.collapsed(offset: 4),
    );
    await tester.pump();
  }

  void reportViewFocus(
    WidgetTester tester,
    ViewFocusState state, {
    int? viewId,
  }) => tester.binding.handleViewFocusChanged(
    ViewFocusEvent(
      viewId: viewId ?? tester.view.viewId,
      state: state,
      direction: ViewFocusDirection.undefined,
    ),
  );

  for (final resumeFirst in [false, true]) {
    testWidgets('חזרה לחלון משאירה את הסמן במקומו'
        '${resumeFirst ? ' (resumed לפני הפוקוס)' : ''}', (tester) async {
      await pumpField(tester);

      reportViewFocus(tester, ViewFocusState.unfocused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(focusNode.hasFocus, isFalse);

      if (resumeFirst) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        reportViewFocus(tester, ViewFocusState.focused);
      } else {
        reportViewFocus(tester, ViewFocusState.focused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await tester.pump();
      await tester.pump();

      expect(focusNode.hasFocus, isTrue);
      expect(controller.selection, const TextSelection.collapsed(offset: 4));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  for (final focusBothViewsBeforeFrame in [false, true]) {
    testWidgets('חזרה מחלון נוסף משאירה את הבחירה'
        '${focusBothViewsBeforeFrame ? ' כשהאירועים מתקבלים יחד' : ''}', (
      tester,
    ) async {
      final secondView = SecondTestView(tester.view);
      await pumpField(tester, secondView: secondView);
      controller.selection = const TextSelection(
        baseOffset: 7,
        extentOffset: 4,
      );

      reportViewFocus(tester, ViewFocusState.unfocused);
      if (!focusBothViewsBeforeFrame) await tester.pump();
      reportViewFocus(
        tester,
        ViewFocusState.focused,
        viewId: secondView.viewId,
      );
      await tester.pump();
      expect(
        Focus.of(tester.element(find.text('חלון שני'))).hasPrimaryFocus,
        isTrue,
      );

      reportViewFocus(
        tester,
        ViewFocusState.unfocused,
        viewId: secondView.viewId,
      );
      reportViewFocus(tester, ViewFocusState.focused);
      await tester.pump();
      await tester.pump();

      expect(focusNode.hasPrimaryFocus, isTrue);
      expect(
        controller.selection,
        const TextSelection(baseOffset: 7, extentOffset: 4),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('לחיצת עכבר אחרי הפעלת החלון ממקמת את הסמן', (tester) async {
    await pumpField(tester);
    final editable = tester.state<EditableTextState>(find.byType(EditableText));
    final RenderEditable render = editable.renderEditable;
    final tapPosition = render.localToGlobal(
      render.getLocalRectForCaret(const TextPosition(offset: 7)).center,
    );
    reportViewFocus(tester, ViewFocusState.unfocused);
    await tester.pump();

    reportViewFocus(tester, ViewFocusState.focused);
    await tester.idle();
    await tester.tapAt(tapPosition, kind: PointerDeviceKind.mouse);
    final clicked = controller.selection;
    expect(clicked.isCollapsed, isTrue);
    expect(clicked.extentOffset, isNot(4));
    await tester.pump();

    expect(controller.selection, clicked);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('הקלדה אחרי הפעלת החלון ממשיכה מהמקום הקודם', (tester) async {
    await pumpField(tester);
    reportViewFocus(tester, ViewFocusState.unfocused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    reportViewFocus(tester, ViewFocusState.focused);
    await tester.idle();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'שלום! עולם',
        selection: TextSelection.collapsed(offset: 5),
      ),
    );
    await tester.pump();

    expect(controller.text, 'שלום! עולם');
    expect(controller.selection, const TextSelection.collapsed(offset: 5));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'מעבר לשדה מתוך החלון עדיין בוחר את כל הטקסט',
    (tester) async {
      await pumpField(tester);

      focusNode.unfocus();
      await tester.pump();
      focusNode.requestFocus();
      await tester.pump();
      await tester.pump();

      expect(
        controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 9),
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
  );

  testWidgets('חזרה לחלון עם פוקוס ברכיב אחר — מיקוד מאוחר בוחר הכול כרגיל', (
    tester,
  ) async {
    await pumpField(tester);
    final other = Focus.of(tester.element(find.text('אחר')));

    reportViewFocus(tester, ViewFocusState.unfocused);
    await tester.pump();
    // החלון הופעל בלחיצה על רכיב אחר.
    reportViewFocus(tester, ViewFocusState.focused);
    other.requestFocus();
    await tester.pump();
    expect(focusNode.hasFocus, isFalse);

    focusNode.requestFocus();
    await tester.pump();
    await tester.pump();

    expect(
      controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 9),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('חזרה לחלון אחרי שינוי הטקסט מבחוץ — סמן חוקי', (tester) async {
    await pumpField(tester);

    reportViewFocus(tester, ViewFocusState.unfocused);
    await tester.pump();
    controller.text = 'אב';
    reportViewFocus(tester, ViewFocusState.focused);
    await tester.pump();
    await tester.pump();

    expect(focusNode.hasFocus, isTrue);
    final selection = controller.selection;
    expect(selection.isValid, isTrue);
    expect(selection.end, lessThanOrEqualTo(2));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('בחירה חדשה מהבקר נשמרת בחזרה לחלון', (tester) async {
    await pumpField(tester);
    reportViewFocus(tester, ViewFocusState.unfocused);
    await tester.pump();
    controller.value = const TextEditingValue(
      text: 'אב',
      selection: TextSelection.collapsed(offset: 1),
    );

    reportViewFocus(tester, ViewFocusState.focused);
    await tester.pump();
    await tester.pump();

    expect(focusNode.hasPrimaryFocus, isTrue);
    expect(controller.selection, const TextSelection.collapsed(offset: 1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
