import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/view/toc_filter.dart';

TocEntry _book(List<(String, int)> titles) {
  final root = TocEntry(text: 'תלמוד בבלי חולין', index: 0, level: 1);
  root.children = [
    for (final (text, index) in titles)
      TocEntry(text: text, index: index, level: 2, parent: root),
  ];
  return root;
}

List<String> _titles(TocEntry book, String query) => [
  for (final entry in flattenToc(filterTocEntriesForSearch([book], query)))
    if (entry.level > 1) entry.text,
];

void main() {
  // "עמוד" נקרא כמספר עברי (ע+מ+ו+ד = 120), ולכן "עמוד ב" מוצא את דף קכ:.
  test('"עמוד ב" alone does not bring daf 120', () {
    final book = _book([
      ('דף ה.', 8),
      ('דף ה:', 9),
      ('דף קכ.', 238),
      ('דף קכ:', 239),
    ]);
    expect(_titles(book, 'עמוד ב'), isNot(contains('דף קכ:')));
    expect(_titles(book, 'עמוד א'), isNot(contains('דף קכ.')));
  });

  test('"דף קכ עמוד ב" still finds daf 120b', () {
    final book = _book([('דף קכ.', 238), ('דף קכ:', 239)]);
    expect(_titles(book, 'דף קכ עמוד ב'), ['דף קכ:']);
  });
}
