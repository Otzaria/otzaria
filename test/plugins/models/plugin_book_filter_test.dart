import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_book_filter.dart';

PluginBookFilter _parse(Map<String, dynamic> json) =>
    PluginBookFilter.parse(json, fail: FormatException.new);

PluginFilterBook _book({
  String type = 'text',
  String source = 'library',
  String? uid,
  String? category,
}) => PluginFilterBook(
  type: type,
  source: source,
  uid: () => uid,
  categoryPath: () => category,
);

void main() {
  group('פענוח', () {
    test('בלי שדות או עם רשימות ריקות — אין הגבלה, גם במקום לא ידוע', () {
      for (final json in [
        <String, dynamic>{},
        {'bookTypes': [], 'bookSources': [], 'bookUids': []},
        {'bookCategories': <String>[], 'bookUids': null},
      ]) {
        final filter = _parse(json);
        expect(filter.isEmpty, isTrue);
        expect(filter.toJson(), isEmpty);
        expect(filter.allows(null), isTrue);
        expect(filter.allows(_book()), isTrue);
      }
    });

    test('ערכים מנורמלים, ו-toJson נקרא חזרה לאותו מסנן', () {
      final filter = _parse({
        'bookTypes': [' DOCX'],
        'bookSources': ['User '],
        'bookUids': [' id:5 '],
        'bookCategories': ['תנ״ך, תורה', '/הלכה/'],
      });
      const expected = {
        'bookTypes': ['docx'],
        'bookSources': ['user'],
        'bookUids': ['id:5'],
        'bookCategories': ['/תנ"ך/תורה', '/הלכה'],
      };
      expect(filter.toJson(), expected);
      expect(_parse(filter.toJson()).toJson(), expected);
    });

    test('ערך פגום נדחה ואינו מסתיר את הפריט בשקט', () {
      for (final json in [
        {'bookUids': 'id:5'},
        {
          'bookUids': [5],
        },
        {
          'bookUids': [' '],
        },
        {
          'bookUids': ['id:5', 'id:5 '],
        },
        {
          'bookUids': ['id:\n5'],
        },
        {
          'bookUids': [
            for (var i = 0; i <= PluginBookFilter.maxUids; i++) 'id:$i',
          ],
        },
        {
          'bookCategories': ['/'],
        },
        {
          'bookCategories': [''],
        },
        {
          // אותה תיקייה בשתי כתיבות.
          'bookCategories': ['/תנ"ך', '/תנ״ך'],
        },
        {
          'bookCategories': ['א' * (PluginBookFilter.maxCategoryLength + 1)],
        },
      ]) {
        expect(() => _parse(json), throwsFormatException, reason: '$json');
      }
    });

    test('שדה שאינו נתמך במקום הזה נדחה, אבל לא רשימה חסרה', () {
      PluginBookFilter scoped(Map<String, dynamic> json) =>
          PluginBookFilter.parse(
            json,
            fail: FormatException.new,
            supported: PluginFilterSearchScope.supportedFields,
          );
      expect(
        () => scoped({
          'bookTypes': ['pdf'],
        }),
        throwsFormatException,
      );
      expect(scoped({'bookTypes': null}).isEmpty, isTrue);
    });
  });

  group('ספר', () {
    test('קטגוריה כוללת את תתי-הקטגוריות, ולא שם שרק מתחיל כמוה', () {
      final filter = _parse({
        'bookCategories': ['/תנ"ך/תורה', '/הלכה'],
      });
      for (final (path, shown) in [
        ('/תנ"ך/תורה', true),
        ('/תנ״ך/תורה/ראשונים', true),
        ('/הלכה/שולחן ערוך', true),
        ('/תנ"ך', false),
        ('/תנ"ך/תורה שלמה', false),
        ('/ראשונים/הלכה', false),
        (null, false),
      ]) {
        expect(filter.allows(_book(category: path)), shown, reason: '$path');
      }
    });

    test('bookUids מבדיל בין ספר רשמי לספר אישי עם אותו מספר', () {
      final filter = _parse({
        'bookUids': ['id:5', 'ext:hb:77'],
      });
      expect(filter.allows(_book(uid: 'id:5')), isTrue);
      expect(filter.allows(_book(uid: 'ext:hb:77')), isTrue);
      expect(filter.allows(_book(uid: 'uid:5')), isFalse);
      expect(filter.allows(_book(uid: 'id:55')), isFalse);
      expect(filter.allows(_book()), isFalse);
    });

    test('כל המסננים מצטברים (AND)', () {
      final filter = _parse({
        'bookTypes': ['pdf'],
        'bookSources': ['library'],
        'bookUids': ['id:5'],
        'bookCategories': ['/הלכה'],
      });
      expect(
        filter.allows(_book(type: 'pdf', uid: 'id:5', category: '/הלכה/טור')),
        isTrue,
      );
      for (final other in [
        _book(uid: 'id:5', category: '/הלכה'),
        _book(type: 'pdf', source: 'user', uid: 'id:5', category: '/הלכה'),
        _book(type: 'pdf', uid: 'id:6', category: '/הלכה'),
        _book(type: 'pdf', uid: 'id:5', category: '/תנ"ך'),
      ]) {
        expect(filter.allows(other), isFalse);
      }
    });

    test('מזהה וקטגוריה נפתרים רק כשמסנן כלשהו צריך אותם', () {
      var resolved = 0;
      String count() => '${++resolved}';
      final book = PluginFilterBook(
        type: 'text',
        source: 'library',
        uid: count,
        categoryPath: count,
      );
      _parse({}).allows(book);
      _parse({
        'bookTypes': ['text'],
      }).allows(book);
      expect(resolved, 0);
      final byUid = _parse({
        'bookUids': ['id:5'],
      });
      byUid.allows(book);
      byUid.allows(book);
      expect(resolved, 1);
    });
  });

  group('היקף חיפוש', () {
    final library = Library(categories: []);
    Category shelf(Category parent, String title) {
      final category = Category(
        title: title,
        description: '',
        shortDescription: '',
        order: 1,
        subCategories: [],
        books: [],
        parent: parent,
      );
      parent.subCategories.add(category);
      return category;
    }

    final halachaShelf = shelf(library, 'הלכה');
    final rambam = shelf(halachaShelf, 'רמב"ם');
    final tur = shelf(halachaShelf, 'טור');
    shelf(library, 'תנ"ך');
    rambam.books.addAll([
      TextBook(id: 7, title: 'משנה תורה', category: rambam),
      TextBook(id: 77, title: 'ספר המצוות', category: rambam),
      TextBook(
        id: 7,
        title: 'ספר אישי',
        category: rambam,
        source: BookSource.user,
      ),
    ]);
    tur.books.add(TextBook(id: 8, title: 'טור', category: tur));
    bool shown(Map<String, dynamic> json, List<String> facets) =>
        _parse(json).allows(PluginFilterSearchScope(facets, library: library));
    const halacha = {
      'bookCategories': ['/הלכה'],
    };

    test('רק כשכל מה שנבחר נמצא בתוך הקטגוריות', () {
      expect(shown(halacha, ['/הלכה']), isTrue);
      expect(shown(halacha, ['/הלכה/טור', '/הלכה/רמב"ם/id:7']), isTrue);
      expect(shown(halacha, ['/הלכה', '/תנ"ך']), isFalse);
      expect(shown(halacha, ['/']), isFalse);
      expect(shown(halacha, []), isFalse);
      expect(shown({}, []), isTrue);
    });

    test('ממדי סינון (תקופה, מחבר, ספרי יסוד) אינם קטגוריה', () {
      expect(shown(halacha, ['/הלכה', '/era/ראשונים', '/base']), isTrue);
      expect(shown(halacha, ['/base']), isFalse);
      expect(
        shown(
          {
            'bookCategories': ['/base'],
          },
          ['/base'],
        ),
        isFalse,
      );
    });

    test('ספר מסוים מזוהה לפי מזהה הספר בקטלוג', () {
      const book = {
        'bookUids': ['id:7'],
      };
      expect(shown(book, ['/הלכה/רמב"ם/id:7']), isTrue);
      expect(shown(book, ['/הלכה/רמב"ם/id:77']), isFalse);
      expect(shown(book, ['/הלכה/רמב"ם/uid:7']), isFalse);
      expect(shown(book, ['/הלכה/רמב"ם']), isFalse);
      expect(shown(book, ['/הלכה/רמב"ם/id:7', '/הלכה/טור/id:8']), isFalse);
    });

    test('סוג ומקור אינם ידועים בהיקף חיפוש', () {
      expect(
        shown(
          {
            'bookTypes': ['text'],
          },
          ['/הלכה'],
        ),
        isFalse,
      );
    });
  });
}
