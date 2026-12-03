import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';

/// issue #5127: חזרה לחלון אוצריא (Alt+Tab) בחרה את כל הטקסט בשדה החיפוש,
/// והסמן לא חזר למקום שבו הפסיקו להקליד.
void main() {
  late TextEditingController controller;
  late FocusNode focusNode;

  Future<void> pumpField(WidgetTester tester) async {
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
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              OtzariaSearchField(
                controller: controller,
                focusNode: focusNode,
                hintText: 'חיפוש',
              ),
              const Focus(child: Text('אחר')),
            ],
          ),
        ),
      ),
    );
    focusNode.requestFocus();
    await tester.pump();
    controller.value = const TextEditingValue(
      text: 'שלום עולם',
      selection: TextSelection.collapsed(offset: 4),
    );
    await tester.pump();
  }

  void reportViewFocus(WidgetTester tester, ViewFocusState state) =>
      tester.binding.handleViewFocusChanged(
        ViewFocusEvent(
          viewId: tester.view.viewId,
          state: state,
          direction: ViewFocusDirection.undefined,
        ),
      );

  for (final resumeFirst in [false, true]) {
    testWidgets(
      'חזרה לחלון משאירה את הסמן במקומו'
      '${resumeFirst ? ' (resumed לפני הפוקוס)' : ''}',
      (tester) async {
        await pumpField(tester);

        reportViewFocus(tester, ViewFocusState.unfocused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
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
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets('מעבר לשדה מתוך החלון עדיין בוחר את כל הטקסט', (tester) async {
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
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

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
}
