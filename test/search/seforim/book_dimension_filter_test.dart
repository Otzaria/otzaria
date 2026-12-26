import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria_search/seforim_db.dart' show noteIdBase;

/// סינון לפי תקופה, מחבר ו"ספרי יסוד": OR בתוך ממד ו-AND בין ממדים.
void main() {
  CatalogBook book(int id, List<String> facets) =>
      CatalogBook(TextBook(id: id, title: 'ספר $id'), 'id:$id', facets);
  final catalog = BookCatalog({
    1: book(1, ['/הלכה/א', '/era/ראשונים', '/author/רמבם', '/base']),
    2: book(2, ['/הלכה/ב', '/era/ראשונים', '/author/רשי']),
    3: book(3, ['/הלכה/ג', '/era/אחרונים', '/author/רמבם']),
    4: book(4, ['/מוסר/ד', '/era/ראשונים', '/author/רמבם']),
  });
  Set<int> booksOf(List<String> facets) => {
    for (final id in catalog.booksFor(facets)!)
      if (id < noteIdBase) id,
  };

  test('תקופה ומחבר יחד: רק ספרים שמתאימים לשניהם', () {
    expect(booksOf(['/', '/era/ראשונים', '/author/רמבם']), {1, 4});
    expect(booksOf(['/הלכה', '/era/ראשונים', '/author/רמבם']), {1});
    expect(booksOf(['/', '/base', '/author/רמבם']), {1});
  });

  test('שני ערכים באותו ממד: כל אחד מהם מספיק', () {
    expect(booksOf(['/', '/author/רמבם', '/author/רשי']), {1, 2, 3, 4});
    expect(
      booksOf(['/', '/author/רמבם', '/author/רשי', '/era/ראשונים']),
      {1, 2, 4},
    );
  });
}
