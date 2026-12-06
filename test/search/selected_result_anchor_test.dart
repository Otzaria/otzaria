import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/view/selected_result_anchor.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart';

void main() {
  for (final userScrolled in [false, true]) {
    testWidgets('עיגון כרטיס שנותק לאחר הצרה (גלילה: $userScrolled)', (
      tester,
    ) async {
      const selectedIndex = 6;
      final selectedKey = GlobalKey();
      final scroll = ScrollController();
      final list = ListController();
      final anchor = SelectedResultAnchor(scroll);
      final width = ValueNotifier(500.0);
      final built = <int>{};
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        anchor.dispose();
        list.dispose();
        scroll.dispose();
        width.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: ValueListenableBuilder(
              valueListenable: width,
              builder: (context, width, _) => SizedBox(
                width: width,
                height: 340,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    anchor.onWidth(constraints.maxWidth);
                    return SuperListView.builder(
                      controller: scroll,
                      listController: list,
                      padding: const EdgeInsets.all(16),
                      itemCount: 100,
                      itemBuilder: (context, index) {
                        built.add(index);
                        return SizedBox(
                          key: index == selectedIndex ? selectedKey : null,
                          height: index == 0 && width < 400 ? 1200 : 40,
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      final selected = find.byKey(selectedKey);
      final before = tester.getTopLeft(selected).dy;
      final original = selectedKey.currentContext!.findRenderObject()!;
      anchor.keep(
        (
          list: list,
          index: selectedIndex,
          findRenderObject: () =>
              selectedKey.currentContext?.findRenderObject(),
          isCurrent: () => true,
        ),
        isCurrent: () => true,
      );

      width.value = 300;
      await tester.pump();
      expect(original.attached, isFalse);
      expect(selected, findsNothing);

      if (userScrolled) scroll.jumpTo(64);
      await tester.pumpAndSettle();
      if (userScrolled) {
        expect(scroll.offset, 64);
        expect(selected, findsNothing);
      } else {
        expect(tester.getTopLeft(selected).dy, closeTo(before, 1));
      }
      expect(built, isNot(contains(99)));
    });
  }
}
