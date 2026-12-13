import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';

import '../helpers/memory_settings_cache.dart';

Category _category(String title, {Category? parent}) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 0,
    subCategories: [],
    books: [],
    parent: parent,
  );
  parent?.subCategories.add(category);
  return category;
}

void main() {
  group('isTalmudBavliBook', () {
    test('זיהוי לפי categoryPath', () {
      expect(
        isTalmudBavliBook(
          TextBook(title: 'ברכות', categoryPath: 'תלמוד בבלי/סדר זרעים'),
        ),
        isTrue,
      );
      expect(
        isTalmudBavliBook(
          TextBook(title: 'ברכות', categoryPath: 'משנה/סדר זרעים'),
        ),
        isFalse,
      );
    });

    test('זיהוי לפי עץ הקטגוריות', () {
      final root = _category('תלמוד בבלי');
      final seder = _category('סדר זרעים', parent: root);
      expect(
        isTalmudBavliBook(TextBook(title: 'ברכות', category: seder)),
        isTrue,
      );

      final otherRoot = _category('הלכה');
      expect(
        isTalmudBavliBook(
          TextBook(
            title: 'ברכות',
            category: _category('ברכות', parent: otherRoot),
          ),
        ),
        isFalse,
      );
    });

    test('מפרשים תחת שורש תלמוד בבלי — אינם מסכתות', () {
      final root = _category('תלמוד בבלי');
      final rishonim = _category('ראשונים', parent: root);
      expect(
        isTalmudBavliBook(TextBook(title: 'רשב"א', category: rishonim)),
        isFalse,
      );
      expect(
        isTalmudBavliBook(
          TextBook(title: 'רש"י', categoryPath: 'תלמוד בבלי/ראשונים'),
        ),
        isFalse,
      );
    });

    test('PDF בקטגוריית השורש תלמוד בבלי (מסכתות סרוקות) — מסכת', () {
      expect(
        isTalmudBavliBook(
          PdfBook(
            title: 'ברכות',
            path: r'C:\books\תלמוד בבלי\ברכות.pdf',
            category: _category('תלמוד בבלי'),
          ),
        ),
        isTrue,
      );
    });

    test('PDF ללא קטגוריה — זיהוי לפי נתיב הקובץ', () {
      expect(
        isTalmudBavliBook(
          PdfBook(title: 'ברכות', path: r'C:\books\תלמוד בבלי\ברכות.pdf'),
        ),
        isTrue,
      );
      expect(
        isTalmudBavliBook(
          PdfBook(title: 'ברכות', path: r'C:\books\הלכה\ברכות.pdf'),
        ),
        isFalse,
      );
      // קובץ בתת-תיקייה של תלמוד בבלי אינו מסכת.
      expect(
        isTalmudBavliBook(
          PdfBook(title: 'רש"י', path: r'C:\books\תלמוד בבלי\מפרשים\רשי.pdf'),
        ),
        isFalse,
      );
    });
  });

  group('findTextBookByExactCategory', () {
    Library buildLibrary() {
      final bavliRoot = _category('תלמוד בבלי');
      final seder = _category('סדר זרעים', parent: bavliRoot);
      final otherRoot = _category('הלכה');
      final otherCat = _category('ענייני ברכות', parent: otherRoot);
      seder.books.add(
        TextBook(title: 'ברכות', category: seder, categoryId: 10),
      );
      otherCat.books.add(
        TextBook(title: 'ברכות', category: otherCat, categoryId: 20),
      );
      return Library(categories: [bavliRoot, otherRoot]);
    }

    test('התאמת categoryId מדויקת מבחינה בין ספרים בעלי שם זהה', () {
      final library = buildLibrary();
      final bavli = findTextBookByExactCategory(library, 'ברכות', 10);
      expect(bavli, isNotNull);
      expect(isTalmudBavliBook(bavli!), isTrue);

      final other = findTextBookByExactCategory(library, 'ברכות', 20);
      expect(other, isNotNull);
      expect(isTalmudBavliBook(other!), isFalse);
    });

    test('ללא categoryId או בהיעדר התאמה — null (אין נפילה לכותרת)', () {
      final library = buildLibrary();
      expect(findTextBookByExactCategory(library, 'ברכות', null), isNull);
      expect(findTextBookByExactCategory(library, 'ברכות', 99), isNull);
    });
  });
  test(
    'buildLinkTargetTab פותח את המקור עם המפרשים שהתבקשו (issue #4993)',
    () async {
      await Settings.init(cacheProvider: MemorySettingsCache());
      final tab = await buildLinkTargetTab(
        Link(
          heRef: 'משנה מכות א א',
          index1: 1,
          path2: 'משנה מכות',
          index2: 3,
          connectionType: LinkTypes.source,
        ),
        commentators: const [
          'תוספות יום טוב על משנה מכות',
          'ברטנורא',
          'תוספות יום טוב על משנה מכות',
        ],
      );
      expect(tab, isA<TextBookTab>());
      final textTab = tab as TextBookTab;
      expect(textTab.index, 2);
      expect(textTab.commentators, [
        'תוספות יום טוב על משנה מכות',
        'ברטנורא',
      ]);
    },
  );
}
