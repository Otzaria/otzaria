import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/find_ref/repository/find_ref_ranking.dart';

FindRefRankKey<int> row(int id, {bool literal = false, int? tier}) =>
    FindRefRankKey<int>(
      item: id,
      normTitle: 'ספר $id',
      fuzzyBookMatch: false,
      exactMatch: false,
      startsWithMatch: false,
      titleWordMatches: const [false, false, false],
      citationMatch: true,
      bookRank: (foundationalTier: tier, eraOrder: id),
      isOfficial: true,
      orderIndex: id.toDouble(),
      specificity: 4,
      reference: 'ספר $id',
      segment: 0,
      bookId: id,
      literalParasha: literal,
    );

void main() {
  test('התאמה מילולית קודמת למפרשים בשוויון ושומרת על ספר יסוד', () {
    final query = FindRefRankQuery(['זהר', 'פרשת', 'וירא']);
    final literal = row(3, literal: true);
    expect(compareFindRefRank(literal, row(1), query), lessThan(0));
    expect(compareFindRefRank(literal, row(2), query), lessThan(0));
    expect(compareFindRefRank(row(1, tier: 1), literal, query), lessThan(0));
    final chumash = FindRefRankQuery(['פרשת', 'בשלח']);
    expect(compareFindRefRank(row(1), row(2), chumash), lessThan(0));
  });
}
