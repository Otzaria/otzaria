import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/lists/items_list_view.dart';
import 'package:otzaria/widgets/lists/list_icon_badge.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

class _Book {
  final String title;
  const _Book(this.title);
}

class _Item {
  final String ref;
  final String group;
  const _Item(this.ref, this.group);
  _Book get book => _Book(ref);
}

ThemeData _theme({required bool compact}) => AppThemeData.light(
  AppThemeData.createColorScheme(AppSeedColors.defaultLight, Brightness.light),
  compactMenuMode: compact,
);

final _items = [
  for (var i = 0; i < 40; i++) _Item('ספר $i', 'קבוצה ${i ~/ 8}'),
];

/// הרשימה בתוך דיאלוג ההיסטוריה (גדול, ריפוד panelPadding) בחלון 1024×600.
Future<void> _pump(WidgetTester tester, {required bool compact}) async {
  await tester.binding.setSurfaceSize(const Size(1024, 600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      themeAnimationDuration: Duration.zero,
      theme: _theme(compact: compact),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Builder(
            builder: (context) => AppDialogFrame(
              title: 'היסטוריה',
              icon: Icons.history,
              size: AppDialogSize.large,
              padding: EdgeInsets.all(AppDensity.of(context).panelPadding),
              child: ItemsListView(
                items: _items,
                onItemTap: (_, _, _) {},
                onDelete: (_, _) {},
                onClearAll: (_) {},
                hintText: 'חיפוש',
                emptyText: 'ריק',
                notFoundText: 'לא נמצא',
                clearAllText: 'נקה',
                subtitleBuilder: (item) => 'תיאור',
                leadingIconBuilder: (item) => const Icon(Icons.book),
                groupKeyBuilder: (item) => (item as _Item).group,
                groupTitleBuilder: (item) => (item as _Item).group,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Finder _row(String title) =>
    find.ancestor(of: find.text(title), matching: find.byType(InkWell)).first;

int _visibleRows(WidgetTester tester) {
  final list = tester.getRect(find.byType(ScrollablePositionedList));
  return find
      .byType(ListIconBadge)
      .evaluate()
      .map((e) => tester.getRect(find.byWidget(e.widget)))
      .where((r) => r.top >= list.top && r.bottom <= list.bottom)
      .length;
}

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    group('צפיפות בהיסטוריה ובסימניות (${platform.name})', () {
      testWidgets('רגיל: המידות של היום', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        await _pump(tester, compact: false);
        final rowPadding = tester
            .widget<Padding>(
              find
                  .descendant(of: _row('ספר 0'), matching: find.byType(Padding))
                  .first,
            )
            .padding;
        expect(
          rowPadding,
          const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        );
        expect(tester.getSize(find.byType(ListIconBadge).first).width, 40);
        // כותרת קבוצה: 16 מעל ו-8 מתחת.
        final header = tester.widget<Padding>(
          find
              .ancestor(
                of: find.text('קבוצה 0'),
                matching: find.byType(Padding),
              )
              .first,
        );
        expect(header.padding, const EdgeInsets.only(top: 16, bottom: 8));
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('מצומצם: שורות נמוכות יותר, ויותר שורות נראות', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        await _pump(tester, compact: false);
        final regularHeight = tester.getSize(_row('ספר 0')).height;
        final regularVisible = _visibleRows(tester);
        await _pump(tester, compact: true);
        final compactHeight = tester.getSize(_row('ספר 0')).height;
        expect(compactHeight, lessThan(regularHeight));
        expect(tester.getSize(find.byType(ListIconBadge).first).width, 32);
        final header = tester.widget<Padding>(
          find
              .ancestor(
                of: find.text('קבוצה 0'),
                matching: find.byType(Padding),
              )
              .first,
        );
        expect(header.padding, const EdgeInsets.only(top: 8, bottom: 4));
        // הכותרת בגודל הרגיל.
        expect(find.text('קבוצה 0'), findsOneWidget);
        final compactVisible = _visibleRows(tester);
        expect(compactVisible, greaterThan(regularVisible));
        debugPrint(
          'history rows 1024x600 (${platform.name}): row '
          '$regularHeight -> $compactHeight, visible '
          '$regularVisible -> $compactVisible',
        );
        debugDefaultTargetPlatformOverride = null;
      });
    });
  }
}
