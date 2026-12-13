import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/commentators_menu.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

void main() {
  testWidgets('בחירת מפרשים ברצף לא סוגרת את התת-תפריט', (
    tester,
  ) async {
    final key = GlobalKey<AppContextMenuRegionState>();
    final active = <String>{};
    final selection = CommentatorsMenuSelection(() => active);

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: AppContextMenuRegion(
              key: key,
              menuBuilder: (_, _) => [
                AppContextMenuEntry(
                  label: 'מפרשים',
                  childrenBuilder: () => buildCommentatorsContextMenuChildren(
                    getActiveCommentators: () => selection.current,
                    availableCommentators: const ['רש"י', 'רמב"ן'],
                    commentatorGroups: const [],
                    onCommentatorsChanged: (updated, {required isAdding}) {
                      selection.record(updated);
                      active
                        ..clear()
                        ..addAll(updated);
                    },
                  ),
                ),
              ],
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

    await tester.tap(find.text('רש"י'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('רמב"ן'));
    await tester.pumpAndSettle();
    expect(find.text('רמב"ן'), findsOneWidget);
    expect(active, {'רש"י', 'רמב"ן'});
  });
}
