import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/initial_links_cover.dart';

/// אזור הטקסט בזמן ההמתנה לציוני המפרשים בפתיחה (issue #6610).
void main() {
  Future<({FocusNode focus, List<String> taps})> pumpCover(
    WidgetTester tester, {
    required bool awaiting,
  }) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    final taps = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: InitialLinksCover(
            awaiting: awaiting,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => taps.add('text'),
              child: Focus(
                focusNode: focus,
                autofocus: true,
                child: const SizedBox.expand(key: ValueKey('reader-text')),
              ),
            ),
          ),
        ),
      ),
    );
    return (focus: focus, taps: taps);
  }

  testWidgets('בזמן ההמתנה הטקסט נפרס, אבל אינו מקבל לחיצות ופוקוס', (
    tester,
  ) async {
    final rig = await pumpCover(tester, awaiting: true);

    // נפרס בגודל מלא — מיקום הקריאה והשורות הנראות מדווחים כרגיל.
    expect(
      tester.getSize(find.byKey(const ValueKey('reader-text'))),
      tester.view.physicalSize / tester.view.devicePixelRatio,
    );
    await tester.tapAt(tester.getCenter(find.byType(InitialLinksCover)));
    expect(rig.taps, isEmpty, reason: 'טקסט מוסתר קיבל לחיצה');
    expect(rig.focus.hasFocus, isFalse, reason: 'טקסט מוסתר קיבל פוקוס');
    expect(find.text('טוען את הספר'), findsOneWidget);
  });

  testWidgets('בסיום ההמתנה הטקסט מוצג באותו מצב, ומקבל לחיצות ופוקוס', (
    tester,
  ) async {
    final rig = await pumpCover(tester, awaiting: true);
    final element = tester.element(find.byKey(const ValueKey('reader-text')));

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: InitialLinksCover(
            awaiting: false,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => rig.taps.add('text'),
              child: Focus(
                focusNode: rig.focus,
                autofocus: true,
                child: const SizedBox.expand(key: ValueKey('reader-text')),
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      tester.element(find.byKey(const ValueKey('reader-text'))),
      same(element),
      reason: 'הטקסט נבנה מחדש בסיום ההמתנה',
    );
    expect(find.text('טוען את הספר'), findsNothing);
    await tester.tapAt(tester.getCenter(find.byType(InitialLinksCover)));
    expect(rig.taps, ['text']);
    rig.focus.requestFocus();
    await tester.pump();
    expect(rig.focus.hasFocus, isTrue);
  });
}
