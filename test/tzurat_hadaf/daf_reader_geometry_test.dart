import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';

void main() {
  test('Hebrew spreads: first slot is right, cover alone on the left, final blank preserved', () {
    expect(dafSpread(0, 6, DafBookLayout.cover), [null, 0]);
    expect(dafSpread(1, 6, DafBookLayout.cover), [1, 2]);
    expect(dafSpread(2, 6, DafBookLayout.cover), [1, 2]);
    expect(dafSpread(5, 6, DafBookLayout.cover), [5, null]);
    expect(dafSpread(0, 5, DafBookLayout.pairs), [0, 1]);
    expect(dafSpread(4, 5, DafBookLayout.pairs), [4, null]);
    expect(dafSpread(3, 6, DafBookLayout.single), [3]);
  });
  test('a book whose first page is on the right opens with a full spread', () {
    List<int?> spread(int page, int length, DafBookLayout mode) =>
        dafSpread(page, length, mode, firstSide: DafFirstSide.right);
    expect(spread(0, 5, DafBookLayout.cover), [0, 1]);
    expect(spread(1, 5, DafBookLayout.cover), [0, 1]);
    expect(spread(2, 5, DafBookLayout.cover), [2, 3]);
    expect(spread(4, 5, DafBookLayout.cover), [4, null]);
    expect(spread(0, 5, DafBookLayout.pairs), [0, 1]);
    expect(spread(3, 5, DafBookLayout.single), [3]);
  });
  test('fit a tall page fully into the height, center small content and constrain zoomed panning', () {
    final g = DafReaderGeometry(
      viewport: const Size(800, 500),
      aspect: 1.5,
      columns: 1,
    );
    expect(g.fitPage, lessThan(1));
    expect(g.scene.height * g.fitPage, closeTo(500, .001));
    final t = g.constrain(const Offset(-100, -100), g.fitPage);
    expect(t.dx, greaterThan(0));
    expect(t.dy, closeTo(0, .001));
    expect(g.constrain(const Offset(100, 100), 3), Offset.zero);
    expect(
      g.constrain(const Offset(-10000, -10000), 3),
      Offset(800 - g.scene.width * 3, 500 - g.scene.height * 3),
    );
  });
}
