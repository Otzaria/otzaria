import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/commentators_menu.dart';
import 'package:otzaria/text_book/utils/commentators_context_menu.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

void main() {
  for (final rejectFirstPick in [false, true]) {
    testWidgets(
      rejectFirstPick
          ? 'בחירה שסוננה לא מסומנת ולא דורסת שינוי חיצוני בתפריט שנשאר פתוח'
          : 'בחירת מפרשים ברצף לא סוגרת את התת-תפריט',
      (tester) async {
        const first = 'רש"י';
        const second = 'רמב"ן';
        const outsideParagraph = 'תוספות';
        final key = GlobalKey<AppContextMenuRegionState>();
        final active = <String>{};
        final cache = ParagraphCommentatorsCache();
        addTearDown(cache.dispose);
        late List<String> requested;
        late List<AppContextMenuEntry> menuItems;

        await tester.pumpWidget(
          MaterialApp(
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: AppContextMenuRegion(
                  key: key,
                  menuBuilder: (_, _) {
                    final selection = CommentatorsMenuSelection(
                      () => active,
                      onSelectionAdjusted:
                          cache.notifyCommentatorSelectionAdjusted,
                    );
                    return [
                      AppContextMenuEntry(
                        label: 'מפרשים',
                        childrenRefreshStream: cache.changes,
                        childrenBuilder: () =>
                            menuItems = buildCommentatorsContextMenuChildren(
                              getActiveCommentators: () => selection.current,
                              availableCommentators: const [first, second],
                              commentatorGroups: const [],
                              onCommentatorsChanged:
                                  (updated, {required isAdding}) {
                                    selection.record(updated);
                                    requested = updated;
                                    scheduleMicrotask(() {
                                      active
                                        ..clear()
                                        ..addAll(
                                          updated.where(
                                            (title) =>
                                                !rejectFirstPick ||
                                                title != first,
                                          ),
                                        );
                                    });
                                  },
                            ),
                      ),
                    ];
                  },
                  child: const SizedBox(width: 300, height: 300),
                ),
              ),
            ),
          ),
        );
        await key.currentState!.showMenu();
        await tester.pumpAndSettle();
        await tester.tap(find.text('מפרשים'));
        await tester.pumpAndSettle();

        await tester.tap(find.text(first));
        await tester.pumpAndSettle();
        expect(
          menuItems.singleWhere((entry) => entry.label == first).isSelected,
          !rejectFirstPick,
        );
        if (rejectFirstPick) active.add(outsideParagraph);

        await tester.tap(find.text(second));
        await tester.pumpAndSettle();
        expect(find.text(second), findsOneWidget);
        expect(
          menuItems.singleWhere((entry) => entry.label == second).isSelected,
          isTrue,
        );
        expect(requested.toSet(), {
          rejectFirstPick ? outsideParagraph : first,
          second,
        });
        expect(active, requested.toSet());

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text(second), findsNothing);
        expect(find.text('מפרשים'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('מפרשים'), findsNothing);
      },
    );
  }
}
