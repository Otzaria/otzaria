import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/view/grid_items.dart';

SliverConstraints _constraints({bool rtl = false}) => SliverConstraints(
  axisDirection: AxisDirection.down,
  growthDirection: GrowthDirection.forward,
  userScrollDirection: ScrollDirection.idle,
  scrollOffset: 0,
  precedingScrollExtent: 0,
  overlap: 0,
  remainingPaintExtent: 600,
  crossAxisExtent: 600,
  crossAxisDirection: rtl ? AxisDirection.left : AxisDirection.right,
  viewportMainAxisExtent: 600,
  remainingCacheExtent: 600,
  cacheOrigin: 0,
);

void main() {
  const grid = LibraryBandedGridDelegate(
    crossAxisCount: 2,
    restCrossAxisCount: 5,
    bandCount: 3,
    bandExtent: 90,
    restExtent: 288,
    spacing: 12,
  );

  test('books start on a fresh row after a partial category row', () {
    final layout = grid.getLayout(_constraints());
    expect(layout.getGeometryForChildIndex(2).scrollOffset, 102);
    expect(layout.getGeometryForChildIndex(3).scrollOffset, 204);
    expect(layout.getGeometryForChildIndex(7).scrollOffset, 204);
    expect(layout.getGeometryForChildIndex(8).scrollOffset, 504);
    expect(layout.getGeometryForChildIndex(2).crossAxisExtent, 294);
    expect(layout.getGeometryForChildIndex(3).crossAxisExtent, 110.4);
    expect(grid.scrollOffsetOf(8), 504);
  });

  for (final rtl in [false, true]) {
    test('each band keeps its own width and direction: rtl=$rtl', () {
      final layout = grid.getLayout(_constraints(rtl: rtl));
      final category = layout.getGeometryForChildIndex(0);
      final firstBook = layout.getGeometryForChildIndex(3);
      final lastBook = layout.getGeometryForChildIndex(7);
      expect(category.crossAxisOffset, rtl ? 306 : 0);
      expect(firstBook.crossAxisOffset, closeTo(rtl ? 489.6 : 0, 0.001));
      expect(lastBook.crossAxisOffset, closeTo(rtl ? 0 : 489.6, 0.001));
      expect(firstBook.mainAxisExtent, 288);
    });
  }

  test('visible index bounds use book columns after the category band', () {
    final layout = grid.getLayout(_constraints());
    expect(layout.getMinChildIndexForScrollOffset(0), 0);
    expect(layout.getMinChildIndexForScrollOffset(102), 2);
    expect(layout.getMinChildIndexForScrollOffset(204), 3);
    expect(layout.getMinChildIndexForScrollOffset(504), 8);
    expect(layout.getMaxChildIndexForScrollOffset(204), 2);
    expect(layout.getMaxChildIndexForScrollOffset(204.1), 7);
    expect(layout.getMaxChildIndexForScrollOffset(504.1), 12);
  });

  test('scroll extent ends at the last actual category or book', () {
    final layout = grid.getLayout(_constraints());
    expect(layout.computeMaxScrollOffset(0), 0);
    expect(layout.computeMaxScrollOffset(3), 192);
    expect(layout.computeMaxScrollOffset(4), 492);
    expect(layout.computeMaxScrollOffset(8), 492);
    expect(layout.computeMaxScrollOffset(9), 792);
  });

  test('without categories the first book row starts at zero', () {
    const books = LibraryBandedGridDelegate(
      crossAxisCount: 2,
      restCrossAxisCount: 5,
      bandCount: 0,
      bandExtent: 90,
      restExtent: 288,
      spacing: 12,
    );
    final layout = books.getLayout(_constraints());
    expect(layout.getMinChildIndexForScrollOffset(0), 0);
    expect(layout.getGeometryForChildIndex(0).scrollOffset, 0);
    expect(layout.getGeometryForChildIndex(5).scrollOffset, 300);
    expect(layout.computeMaxScrollOffset(6), 588);
  });

  test('omitted book column count preserves the existing two-band layout', () {
    const original = LibraryBandedGridDelegate(
      crossAxisCount: 2,
      bandCount: 3,
      bandExtent: 90,
      restExtent: 288,
      spacing: 12,
    );
    final layout = original.getLayout(_constraints());
    expect(layout.getGeometryForChildIndex(3).crossAxisExtent, 294);
    expect(layout.getGeometryForChildIndex(5).scrollOffset, 504);
    expect(layout.getMaxChildIndexForScrollOffset(204.1), 4);
    expect(grid.shouldRelayout(original), isTrue);
    expect(original.shouldRelayout(original), isFalse);
  });
}
