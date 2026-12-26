import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/title_bar_flyout.dart';
import 'package:otzaria/widgets/dialogs/dialog_panel_scope.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';
import 'package:otzaria/widgets/lists/items_list_view.dart';

void main() {
  test('רוחב העמודה הנעוצה לפי רוחב החלון', () {
    expect(titleBarFlyoutDockWidth(700), isNull);
    expect(titleBarFlyoutDockWidth(1000), 290);
    expect(titleBarFlyoutDockWidth(1400), 340);
  });

  test('החלונית הצפה מיושרת לקצה הימני של הכפתור ונשארת בתוך החלון', () {
    const size = Size(1280, 720);
    Offset position(double? anchor) => TitleBarFlyoutLayout(
      anchorRight: anchor,
      top: 40,
    ).getPositionForChild(size, const Size(kTitleBarFlyoutWidth, 600));

    expect(position(null), const Offset(448, 40));
    expect(position(800), const Offset(416, 40));
    expect(position(1274).dx, 1280 - kTitleBarFlyoutWidth - 8);
    expect(position(10).dx, 8);
  });

  testWidgets('בתצוגה צפופה: שורה אחת לפריט ובלי כפתור מחיקה גורפת', (
    tester,
  ) async {
    final opened = <Object?>[];
    Future<void> pump({required bool compact}) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DialogPanelScope(
            close: () {},
            compactList: compact,
            child: ItemsListView(
              items: const ['ברכות', 'שבת'],
              titleBuilder: (item) => item as String,
              searchKeyBuilder: (item) => item as String,
              trailingTextBuilder: (_) => '07:05',
              onItemTap: (_, item, _) => opened.add(item),
              onDelete: null,
              onClearAll: (_) {},
              hintText: 'חיפוש',
              emptyText: 'ריק',
              notFoundText: 'לא נמצא',
              clearAllText: 'מחק הכול',
            ),
          ),
        ),
      ),
    );

    await pump(compact: true);
    expect(find.byType(CompactListRow), findsNWidgets(2));
    expect(find.text('07:05'), findsNWidgets(2));
    expect(find.text('מחק הכול'), findsNothing);
    await tester.tap(find.text('שבת'));
    expect(opened, ['שבת']);

    await pump(compact: false);
    expect(find.byType(CompactListRow), findsNothing);
    expect(find.text('מחק הכול'), findsOneWidget);
  });

  testWidgets('חלונית צפה: הגובה לפי התוכן, ועד המקסימום', (tester) async {
    Future<double> heightFor(int count) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 500),
                child: DialogPanelScope(
                  close: () {},
                  compactList: true,
                  shrinkToContent: true,
                  child: ItemsListView(
                    key: ValueKey(count),
                    items: [for (var i = 0; i < count; i++) 'ספר $i'],
                    titleBuilder: (item) => item as String,
                    searchKeyBuilder: (item) => item as String,
                    onItemTap: (_, _, _) {},
                    onDelete: null,
                    onClearAll: (_) {},
                    hintText: 'חיפוש',
                    emptyText: 'ריק',
                    notFoundText: 'לא נמצא',
                    clearAllText: '',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.getSize(find.byType(ItemsListView)).height;
    }

    expect(await heightFor(0), lessThan(200));
    expect(await heightFor(2), lessThan(200));
    expect(await heightFor(40), 500);
  });
}
