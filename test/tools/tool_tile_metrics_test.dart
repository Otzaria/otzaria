import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/view/tool_tile_metrics.dart';

void main() {
  // רוחב הרשת בחלונית ברוחב ברירת המחדל: 440 פחות 16 מכל צד.
  const defaultGrid = 408.0;

  test('הלוח המלא של תשעה כלים מסודר 3×3', () {
    expect(ToolTileMetrics.columnsFor(defaultGrid), 4);
    expect(ToolTileMetrics.balancedColumnsFor(defaultGrid, 9), 3);
  });

  test('עמודה יורדת רק כשהשורה האחרונה מתמלאת יותר', () {
    expect(
      [
        for (var count = 1; count <= 9; count++)
          ToolTileMetrics.balancedColumnsFor(defaultGrid, count),
      ],
      [3, 3, 3, 4, 3, 3, 4, 4, 3],
    );
  });

  test('בשורה האחרונה אין יותר תאים ריקים מברשת הרגילה, בכל רוחב', () {
    int empty(int columns, int count) => (columns - count % columns) % columns;
    for (var width = 240.0; width <= 1200; width += 7) {
      final regular = ToolTileMetrics.columnsFor(width);
      for (var count = 0; count <= 40; count++) {
        final columns = ToolTileMetrics.balancedColumnsFor(width, count);
        expect(columns, inInclusiveRange(2, regular));
        expect(
          empty(columns, count),
          lessThanOrEqualTo(empty(regular, count)),
          reason: '$width × $count',
        );
      }
    }
  });

  test('גובה השורה מספיק לתווית הגדולה ולא קטן כשהחלונית מתרחבת', () {
    var previous = 0.0;
    for (var width = 240.0; width <= 1200; width += 7) {
      final extent = ToolTileMetrics.balancedRowExtentFor(width);
      expect(extent, greaterThanOrEqualTo(104));
      expect(extent, greaterThanOrEqualTo(previous));
      previous = extent;
    }
  });
}
