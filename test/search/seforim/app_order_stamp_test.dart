import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';

void main() {
  test('app order stamp hash is fixed across runs (not Object.hashAll)', () {
    // FNV-1a of an empty list is the offset basis; a fixed list has a fixed value.
    expect(stableOrderHash(const []), 'cbf29ce484222325');
    expect(stableOrderHash(const [1, 2, 3]), stableOrderHash(const [1, 2, 3]));
    expect(stableOrderHash(const [1, 2, 3]), isNot(stableOrderHash(const [1, 3, 2])));
    expect(stableOrderHash(const [5, 4503599627370501]), '97d935fe38142b35');
  });
}
