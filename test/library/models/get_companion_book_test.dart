import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';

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
  test('ספר שנוסף לעץ אחרי חיפוש נמצא בחיפוש הבא', () {
    final category = _category('ש"ס');
    final library = Library(categories: [category]);
    final source = TextBook(title: 'ברכות "א"');
    expect(library.getCompanionBooks(source, PdfBook), isEmpty);

    final added = PdfBook(
      title: 'ברכות  א',
      path: 'b.pdf',
      externalLibraryId: DatabaseConstants.talmudBavliPdfExternalLibraryId(
        'ברכות  א',
      ),
    );
    category.books.add(added);
    expect(library.getCompanionBooks(source, PdfBook), [added]);
    expect(library.getCompanionBook(source, PdfBook), added);
  });

  test('companion traversal preserves nested order and normalized titles', () {
    final root = _category('ספרים');
    final nested = _category('תת תיקייה', parent: root);
    final leaf = _category('עמוקה', parent: nested);
    final sibling = _category('אחרים');
    final library = Library(categories: [root, sibling]);
    final source = TextBook(title: 'ספר חדש');
    final atRoot = PdfBook(title: 'ספר חדש', path: 'root.pdf');
    final atCategory = PdfBook(title: '<ספר> חדש', path: 'category.pdf');
    final atNested = PdfBook(title: 'ספר  חדש', path: 'nested.pdf');
    final atLeaf = PdfBook(title: 'ספר ״חדש״', path: 'leaf.pdf');
    final atSibling = PdfBook(title: 'ספר חדש', path: 'sibling.pdf');
    library.books.add(atRoot);
    root.books.addAll([
      TextBook(title: 'ספר חדש'),
      PdfBook(title: 'ספר אחר', path: 'other.pdf'),
      atCategory,
    ]);
    nested.books.add(atNested);
    leaf.books.add(atLeaf);
    sibling.books.add(atSibling);
    library.offTreeBooks = [PdfBook(title: 'ספר חדש', path: 'off-tree.pdf')];

    expect(library.getCompanionBooks(source, PdfBook), [
      atRoot,
      atCategory,
      atNested,
      atLeaf,
      atSibling,
    ]);
    expect(library.getCompanionBooks(TextBook(title: 'חסר'), PdfBook), isEmpty);
    expect(library.getCompanionBooks(source, FileBook), isEmpty);

    nested.books.remove(atNested);
    expect(library.getCompanionBooks(source, PdfBook), [
      atRoot,
      atCategory,
      atLeaf,
      atSibling,
    ]);
  });

  // הבחנה זו היא הבסיס לפתיחת מסכת בבלי כ-PDF ב-find_ref: ספר המקור מזוהה
  // בעץ לפי id ומועבר עם צומת הקטגוריה שלו, כדי ש-getCompanionBook לא יבחר
  // שרירותית בין שני ספרים בעלי אותה כותרת.
  group('Library.getCompanionBook — הבחנה בין ספרים בעלי שם זהה', () {
    test('מעדיף PDF באותה קטגוריה על פני PDF בעל שם זהה בקטגוריה אחרת', () {
      final bavliRoot = _category('תלמוד בבלי');
      final seder = _category('סדר זרעים', parent: bavliRoot);
      final other = _category('אחר');

      final sourceText = TextBook(title: 'ברכות', category: seder);
      final sameCategoryPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\a\ברכות.pdf',
        category: seder,
      );
      final otherCategoryPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\b\ברכות.pdf',
        category: other,
      );
      seder.books.addAll([sourceText, sameCategoryPdf]);
      other.books.add(otherCategoryPdf);

      final library = Library(categories: [bavliRoot, other]);

      expect(
        library.getCompanionBook(sourceText, PdfBook),
        same(sameCategoryPdf),
      );
    });

    test('שני מועמדים בעלי שם זהה באותה קטגוריה — מחזיר null ולא מנחש', () {
      final bavliRoot = _category('תלמוד בבלי');
      final seder = _category('סדר זרעים', parent: bavliRoot);

      final sourceText = TextBook(title: 'ברכות', category: seder);
      final pdfA = PdfBook(
        title: 'ברכות',
        path: r'C:\a\ברכות.pdf',
        category: seder,
      );
      final pdfB = PdfBook(
        title: 'ברכות',
        path: r'C:\b\ברכות.pdf',
        category: seder,
      );
      seder.books.addAll([sourceText, pdfA, pdfB]);

      final library = Library(categories: [bavliRoot]);

      expect(library.getCompanionBook(sourceText, PdfBook), isNull);
    });

    test('בחיפוש גלובלי — מסנן התנגשות בבלי/ירושלמי', () {
      final bavli = _category('תלמוד בבלי');
      final bavliSeder = _category('סדר זרעים', parent: bavli);
      final yerushalmi = _category('תלמוד ירושלמי');
      final yerushalmiSeder = _category('סדר זרעים', parent: yerushalmi);

      // ספר המקור בבלי; ה-PDF המקביל יושב בשורש הבבלי (קטגוריה שונה מהמקור),
      // ולכן ההתאמה עוברת לחיפוש הגלובלי — שם המסנן דוחה את ה-PDF הירושלמי.
      // הירושלמי נרשם ראשון בעץ כדי שהבחירה תסתמך על המסנן ולא על סדר המעבר.
      final sourceText = TextBook(
        title: 'ברכות',
        category: bavliSeder,
        categoryPath: 'תלמוד בבלי, סדר זרעים',
      );
      final bavliPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\תלמוד בבלי\ברכות.pdf',
        category: bavli,
      );
      final yerushalmiPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\תלמוד ירושלמי\ברכות.pdf',
        category: yerushalmiSeder,
      );
      bavliSeder.books.add(sourceText);
      bavli.books.add(bavliPdf);
      yerushalmiSeder.books.add(yerushalmiPdf);

      // ירושלמי לפני בבלי בסדר הרשימה — בלי המסנן, החיפוש הגלובלי היה מחזיר
      // אותו ראשון.
      final library = Library(categories: [yerushalmi, bavli]);

      expect(library.getCompanionBook(sourceText, PdfBook), same(bavliPdf));
    });
  });

  // תיקיית ספרים אישיים בעלת אותם שמות (למשל "תלמוד בבלי" שהורדה מתוסף
  // הורדת מאגר) הפכה את הבחירה לתלוית סדר העץ: המהדורה האישית נבחרה,
  // הסימניות שלה לא התאימו לתוכן העניינים, וה-PDF נפתח בעמוד הראשון.
  group('Library.getCompanionBook — מקור הספר', () {
    test('בחיפוש גלובלי — מעדיף מהדורה מובנית על ספר אישי בשם זהה', () {
      final bavli = _category('תלמוד בבלי');
      final seder = _category('סדר זרעים', parent: bavli);
      final userRoot = _category('אישיים');
      final userBavli = _category('תלמוד בבלי', parent: userRoot);

      final sourceText = TextBook(title: 'ברכות', category: seder);
      final builtInPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\otzaria\תלמוד בבלי\ברכות.pdf',
        category: bavli,
      );
      final userPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\אישיים\תלמוד בבלי\ברכות.pdf',
        category: userBavli,
        source: BookSource.user,
      );
      seder.books.add(sourceText);
      bavli.books.add(builtInPdf);
      userBavli.books.add(userPdf);

      // האישי ראשון בעץ — בלי העדפת המקור הוא היה נבחר.
      final library = Library(categories: [userRoot, bavli]);

      expect(library.getCompanionBook(sourceText, PdfBook), same(builtInPdf));
    });

    // #8565: PDF אישי בשם זהה אינו המהדורה של ספר הספרייה; הוא מתחבר אליו
    // רק דרך גרסאות.csv (נקבע עד #8565 שהוא כן מוחזר, f3c51645d).
    test('אין מהדורה מובנית — ספר אישי בעל שם זהה אינו מוחזר', () {
      final bavli = _category('תלמוד בבלי');
      final seder = _category('סדר זרעים', parent: bavli);
      final userRoot = _category('אישיים');

      final sourceText = TextBook(title: 'ברכות', category: seder);
      final userPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\אישיים\ברכות.pdf',
        category: userRoot,
        source: BookSource.user,
      );
      seder.books.add(sourceText);
      userRoot.books.add(userPdf);

      final library = Library(categories: [bavli, userRoot]);

      expect(library.getCompanionBook(sourceText, PdfBook), isNull);
      expect(library.getUnambiguousCompanionBook(sourceText, PdfBook), isNull);
      // הכיוון ההפוך נשאר: ה-PDF האישי מקבל את הפרשנים של ספר הטקסט.
      expect(library.getCompanionBook(userPdf, TextBook), same(sourceText));
    });

    // #8565: גם לספר אישי אין PDF ממדף אחר — לא אישי ולא מסכת מצורפת, שהיא
    // המהדורה של ספר הספרייה (עד #8565 נבחר ה-PDF האישי).
    test('ספר מקור אישי — אין מלווה במדף אחר, לא אישי ולא מובנה', () {
      final bavli = _category('תלמוד בבלי');
      final userRoot = _category('אישיים');
      final userBavli = _category('תלמוד בבלי', parent: userRoot);

      final sourceText = TextBook(
        title: 'ברכות',
        category: userRoot,
        source: BookSource.user,
      );
      final builtInPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\otzaria\תלמוד בבלי\ברכות.pdf',
        category: bavli,
      );
      final userPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\אישיים\תלמוד בבלי\ברכות.pdf',
        category: userBavli,
        source: BookSource.user,
      );
      userRoot.books.add(sourceText);
      bavli.books.add(builtInPdf);
      userBavli.books.add(userPdf);

      // המובנה ראשון בעץ — בלי העדפת המקור הוא היה נבחר.
      final library = Library(categories: [bavli, userRoot]);

      expect(library.getCompanionBook(sourceText, PdfBook), isNull);
      expect(library.getCompanionBook(userPdf, TextBook), same(sourceText));
    });

    // #8565: גם באותו מדף (תיקייה אישית שמוזגה לספרייה) PDF אישי אינו
    // המהדורה של ספר הספרייה, וגם PDF רגיל במדף אחר אינו.
    test('PDF אישי באותה קטגוריה ו-PDF מובנה בקטגוריה אחרת — אין מלווה', () {
      final bavli = _category('תלמוד בבלי');
      final seder = _category('סדר זרעים', parent: bavli);
      final other = _category('אחר');

      final sourceText = TextBook(title: 'ברכות', category: seder);
      final userPdfSameCategory = PdfBook(
        title: 'ברכות',
        path: r'C:\אישיים\ברכות.pdf',
        category: seder,
        source: BookSource.user,
      );
      final builtInPdfElsewhere = PdfBook(
        title: 'ברכות',
        path: r'C:\otzaria\אחר\ברכות.pdf',
        category: other,
      );
      seder.books.addAll([sourceText, userPdfSameCategory]);
      other.books.add(builtInPdfElsewhere);

      final library = Library(categories: [bavli, other]);

      expect(library.getCompanionBook(sourceText, PdfBook), isNull);
      expect(library.getUnambiguousCompanionBook(sourceText, PdfBook), isNull);
      expect(
        library.getCompanionBook(userPdfSameCategory, TextBook),
        same(sourceText),
      );
    });

    test('שני מועמדים אישיים באותה קטגוריה — אין מלווה', () {
      final bavli = _category('תלמוד בבלי');
      final seder = _category('סדר זרעים', parent: bavli);

      final sourceText = TextBook(title: 'ברכות', category: seder);
      final userPdfA = PdfBook(
        title: 'ברכות',
        path: r'C:\אישיים\א\ברכות.pdf',
        category: seder,
        source: BookSource.user,
      );
      final userPdfB = PdfBook(
        title: 'ברכות',
        path: r'C:\אישיים\ב\ברכות.pdf',
        category: seder,
        source: BookSource.user,
      );
      seder.books.addAll([sourceText, userPdfA, userPdfB]);

      final library = Library(categories: [bavli]);

      expect(library.getCompanionBook(sourceText, PdfBook), isNull);
    });

    test('מובנה ואישי באותה קטגוריה — מחזיר את המובנה ולא מוותר', () {
      final bavli = _category('תלמוד בבלי');
      final seder = _category('סדר זרעים', parent: bavli);

      final sourceText = TextBook(title: 'ברכות', category: seder);
      final userPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\אישיים\ברכות.pdf',
        category: seder,
        source: BookSource.user,
      );
      final builtInPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\otzaria\ברכות.pdf',
        category: seder,
      );
      seder.books.addAll([sourceText, userPdf, builtInPdf]);

      final library = Library(categories: [bavli]);

      expect(library.getCompanionBook(sourceText, PdfBook), same(builtInPdf));
    });

    // הבסיס לאבחון: הודעת הכשל בפתיחת PDF מבחינה בין "אין מיקום תואם" לבין
    // כפילות שם, לפי מספר המהדורות שמוחזר כאן.
    test('getCompanionBooks מחזיר את כל המהדורות בעלות אותו שם', () {
      final bavli = _category('תלמוד בבלי');
      final seder = _category('סדר זרעים', parent: bavli);
      final userRoot = _category('אישיים');

      final sourceText = TextBook(title: 'ברכות', category: seder);
      final builtInPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\otzaria\תלמוד בבלי\ברכות.pdf',
        category: bavli,
      );
      final userPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\אישיים\ברכות.pdf',
        category: userRoot,
        source: BookSource.user,
      );
      seder.books.add(sourceText);
      bavli.books.add(builtInPdf);
      userRoot.books.add(userPdf);

      final library = Library(categories: [bavli, userRoot]);

      expect(library.getCompanionBooks(sourceText, PdfBook), [
        builtInPdf,
        userPdf,
      ]);
      // מהדורה יחידה אינה כפילות.
      expect(library.getCompanionBooks(builtInPdf, TextBook), [sourceText]);
    });

    test('getCompanionBooks מסנן התנגשות בבלי/ירושלמי', () {
      final bavli = _category('תלמוד בבלי');
      final bavliSeder = _category('סדר זרעים', parent: bavli);
      final yerushalmi = _category('תלמוד ירושלמי');

      final sourceText = TextBook(
        title: 'ברכות',
        category: bavliSeder,
        categoryPath: 'תלמוד בבלי, סדר זרעים',
      );
      final bavliPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\תלמוד בבלי\ברכות.pdf',
        category: bavli,
      );
      final yerushalmiPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\תלמוד ירושלמי\ברכות.pdf',
        category: yerushalmi,
        categoryPath: 'תלמוד ירושלמי',
      );
      bavliSeder.books.add(sourceText);
      bavli.books.add(bavliPdf);
      yerushalmi.books.add(yerushalmiPdf);

      final library = Library(categories: [bavli, yerushalmi]);

      // הירושלמי אינו מהדורה נוספת של הבבלי, ולכן אינו כפילות.
      expect(library.getCompanionBooks(sourceText, PdfBook), [bavliPdf]);
    });

    test('PDF מצורף של הבבלי (מזהה חיצוני) נחשב אותו מקור כמו ספר הטקסט', () {
      final bavli = _category('תלמוד בבלי');
      final seder = _category('סדר זרעים', parent: bavli);
      final userRoot = _category('אישיים');

      final sourceText = TextBook(title: 'ברכות', category: seder);
      final bundledPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\otzaria\תלמוד בבלי\ברכות.pdf',
        category: bavli,
        externalLibraryId: DatabaseConstants.talmudBavliPdfExternalLibraryId(
          'ברכות',
        ),
      );
      final userPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\אישיים\ברכות.pdf',
        category: userRoot,
        source: BookSource.user,
      );
      seder.books.add(sourceText);
      bavli.books.add(bundledPdf);
      userRoot.books.add(userPdf);

      // האישי ראשון בעץ — בלי זיהוי המזהה המצורף הוא היה נבחר.
      final library = Library(categories: [userRoot, bavli]);

      expect(library.getCompanionBook(sourceText, PdfBook), same(bundledPdf));
    });

    test('מ-PDF מצורף אל הטקסט — מהדורת הספרייה ולא ספר אישי בשם זהה', () {
      final bavli = _category('תלמוד בבלי');
      final seder = _category('סדר זרעים', parent: bavli);
      final userRoot = _category('אישיים');

      final bundledPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\otzaria\תלמוד בבלי\ברכות.pdf',
        category: bavli,
        externalLibraryId: DatabaseConstants.talmudBavliPdfExternalLibraryId(
          'ברכות',
        ),
      );
      final userText = TextBook(
        title: 'ברכות',
        category: userRoot,
        source: BookSource.user,
      );
      final libraryText = TextBook(title: 'ברכות', category: seder);
      bavli.books.add(bundledPdf);
      userRoot.books.add(userText);
      seder.books.add(libraryText);

      final library = Library(categories: [userRoot, bavli]);

      expect(library.getCompanionBook(bundledPdf, TextBook), same(libraryText));
    });

    test('ספר מקטלוג חיצוני — לא נבחר עבור ספר מקומי בשם זהה', () {
      final bavli = _category('תלמוד בבלי');
      final seder = _category('סדר זרעים', parent: bavli);
      final externalRoot = _category('קטלוג חיצוני');

      final sourceText = TextBook(title: 'ברכות', category: seder);
      final externalPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\external\ברכות.pdf',
        category: externalRoot,
        externalLibraryId: 'hebrewbooks',
      );
      final builtInPdf = PdfBook(
        title: 'ברכות',
        path: r'C:\otzaria\תלמוד בבלי\ברכות.pdf',
        category: bavli,
      );
      seder.books.add(sourceText);
      externalRoot.books.add(externalPdf);
      bavli.books.add(builtInPdf);

      final library = Library(categories: [externalRoot, bavli]);

      expect(library.getCompanionBook(sourceText, PdfBook), same(builtInPdf));
    });
  });
  // לחצן המהדורה המקבילה באיתור מקורות מציע מהדורה מסוימת, ולכן אינו נופל
  // למועמד הראשון לפי סדר הסריקה (#7655).
  group('Library.getUnambiguousCompanionBook', () {
    test('שני PDF מאותו מקור במדפים אחרים — null ולא הראשון בסריקה', () {
      final shelf = _category('תנ"ך');
      final first = _category('מדף א');
      final second = _category('מדף ב');
      final source = TextBook(title: 'בראשית', category: shelf);
      shelf.books.add(source);
      final a = PdfBook(title: 'בראשית', path: 'a.pdf', category: first);
      final b = PdfBook(title: 'בראשית', path: 'b.pdf', category: second);
      first.books.add(a);
      second.books.add(b);
      final library = Library(categories: [shelf, first, second]);

      expect(library.getCompanionBook(source, PdfBook), isNull);
      expect(library.getUnambiguousCompanionBook(source, PdfBook), isNull);
    });

    // #8565: PDF בשם זהה במדף אחר אינו המהדורה של ספר הטקסט (עד #8565
    // הוא הוצע, 66c64b6b0).
    test('PDF יחיד במדף אחר — אינו מוחזר', () {
      final shelf = _category('תנ"ך');
      final other = _category('סריקות');
      final source = TextBook(title: 'בראשית', category: shelf);
      shelf.books.add(source);
      final pdf = PdfBook(title: 'בראשית', path: 'a.pdf', category: other);
      other.books.add(pdf);
      final library = Library(categories: [shelf, other]);

      expect(library.getUnambiguousCompanionBook(source, PdfBook), isNull);
      expect(library.getCompanionBook(source, PdfBook), isNull);
      expect(library.getUnambiguousCompanionBook(pdf, TextBook), same(source));
    });

    test('מאותו מקור יחיד מכריע על מקור אחר', () {
      final bavli = _category('תלמוד בבלי');
      final seder = _category('סדר זרעים', parent: bavli);
      final other = _category('אישי');
      final source = TextBook(title: 'ברכות', category: seder);
      seder.books.add(source);
      final official = PdfBook(
        title: 'ברכות',
        path: 'o.pdf',
        category: bavli,
        externalLibraryId: DatabaseConstants.talmudBavliPdfExternalLibraryId(
          'ברכות',
        ),
      );
      final personal = PdfBook(
        title: 'ברכות',
        path: 'p.pdf',
        category: other,
        source: BookSource.user,
      );
      other.books.add(personal);
      bavli.books.add(official);
      final library = Library(categories: [other, bavli]);

      expect(
        library.getUnambiguousCompanionBook(source, PdfBook),
        same(official),
      );
    });

    test('שני מועמדים ממקורות אחרים בלבד — null', () {
      final shelf = _category('תנ"ך');
      final other = _category('אחרים');
      final source = TextBook(
        title: 'בראשית',
        category: shelf,
        source: BookSource.user,
      );
      shelf.books.add(source);
      other.books.addAll([
        PdfBook(
          title: 'בראשית',
          path: 'x.pdf',
          category: other,
          externalLibraryId: 'catalog-x',
        ),
        PdfBook(
          title: 'בראשית',
          path: 'y.pdf',
          category: other,
          externalLibraryId: 'catalog-y',
        ),
      ]);
      final library = Library(categories: [shelf, other]);

      expect(library.getUnambiguousCompanionBook(source, PdfBook), isNull);
    });

    test('מועמד עמום באותו מדף אינו מוכרע ממדף אחר', () {
      final shelf = _category('תנ"ך');
      final other = _category('סריקות');
      final source = TextBook(title: 'בראשית', category: shelf);
      shelf.books.addAll([
        source,
        PdfBook(title: 'בראשית', path: 'a.pdf', category: shelf),
        PdfBook(title: 'בראשית', path: 'b.pdf', category: shelf),
      ]);
      other.books.add(
        PdfBook(title: 'בראשית', path: 'c.pdf', category: other),
      );
      final library = Library(categories: [shelf, other]);

      expect(library.getUnambiguousCompanionBook(source, PdfBook), isNull);
    });

    test('עם byTitle — אותן תשובות כמו בסריקת העץ', () {
      final shelf = _category('תנ"ך');
      final scans = _category('סריקות');
      final bavli = _category('תלמוד בבלי');
      final yerushalmi = _category('תלמוד ירושלמי');
      final genesis = TextBook(title: 'בראשית', category: shelf);
      final exodus = TextBook(title: 'שמות', category: shelf);
      final berakhot = TextBook(
        title: 'ברכות',
        category: yerushalmi,
        categoryPath: 'תלמוד ירושלמי',
      );
      shelf.books.addAll([genesis, exodus]);
      yerushalmi.books.add(berakhot);
      scans.books.addAll([
        PdfBook(title: 'בראשית', path: 'a.pdf', category: scans),
        PdfBook(title: 'בראשית', path: 'b.pdf', category: scans),
        PdfBook(title: 'שמות', path: 'c.pdf', category: scans),
      ]);
      bavli.books.add(
        PdfBook(
          title: 'ברכות',
          path: 'd.pdf',
          category: bavli,
          categoryPath: 'תלמוד בבלי',
        ),
      );
      final library = Library(categories: [shelf, scans, bavli, yerushalmi]);
      final byTitle = library.booksByNormalizedTitle();

      for (final source in [genesis, exodus, berakhot]) {
        expect(
          library.getCompanionBooks(source, PdfBook, byTitle: byTitle),
          library.getCompanionBooks(source, PdfBook),
        );
        expect(
          library.getUnambiguousCompanionBook(
            source,
            PdfBook,
            byTitle: byTitle,
          ),
          library.getUnambiguousCompanionBook(source, PdfBook),
        );
      }
      final exodusPdf = scans.books.last;
      expect(
        library.getUnambiguousCompanionBook(
          exodusPdf,
          TextBook,
          byTitle: byTitle,
        ),
        same(exodus),
      );
      expect(
        library.getUnambiguousCompanionBook(exodus, PdfBook, byTitle: byTitle),
        isNull,
      );
      expect(library.getCompanionBooks(berakhot, PdfBook), isEmpty);
    });

    test('מ-PDF לטקסט: שני ספרי טקסט במדפים אחרים — null', () {
      final shelf = _category('סריקות');
      final first = _category('מדף א');
      final second = _category('מדף ב');
      final source = PdfBook(title: 'בראשית', path: 's.pdf', category: shelf);
      shelf.books.add(source);
      first.books.add(TextBook(title: 'בראשית', category: first));
      second.books.add(TextBook(title: 'בראשית', category: second));
      final library = Library(categories: [shelf, first, second]);

      expect(library.getUnambiguousCompanionBook(source, TextBook), isNull);
    });
  });

  // #8565: ספר טקסט מציע PDF רק מאותו מדף ומאותו מקור, או מסכת בבלי מצורפת.
  group('Library.getCompanionBook — רק המהדורה של הספר עצמו (#8565)', () {
    test('מסכת PDF מצורפת (מזהה talmud-pdf) במדף אחר — מוצעת', () {
      final bavli = _category('תלמוד בבלי');
      final seder = _category('סדר מועד', parent: bavli);
      final extra = _category('מסכתות נוספות', parent: bavli);
      final sourceText = TextBook(title: 'שבת', category: seder);
      final bundledPdf = PdfBook(
        title: 'שבת',
        path: r'C:\otzaria\תלמוד בבלי\שבת.pdf',
        category: extra,
        externalLibraryId: DatabaseConstants.talmudBavliPdfExternalLibraryId(
          'שבת',
        ),
      );
      seder.books.add(sourceText);
      extra.books.add(bundledPdf);
      final library = Library(categories: [bavli]);

      expect(library.getCompanionBook(sourceText, PdfBook), same(bundledPdf));
      expect(
        library.getUnambiguousCompanionBook(sourceText, PdfBook),
        same(bundledPdf),
      );
    });

    test('קטלוג הקבצים: מסכת PDF במדף "תלמוד בבלי" שבשורש — מוצעת', () {
      final bavli = _category('תלמוד בבלי');
      final seder = _category('סדר מועד', parent: bavli);
      final sourceText = TextBook(title: 'שבת', category: seder);
      final bundledPdf = PdfBook(
        title: 'שבת',
        path: r'C:\otzaria\תלמוד בבלי\שבת.pdf',
        categoryPath: 'תלמוד בבלי',
      );
      seder.books.add(sourceText);
      bavli.books.add(bundledPdf);
      final library = Library(categories: [bavli]);

      expect(library.getCompanionBook(sourceText, PdfBook), same(bundledPdf));
    });

    test('PDF אישי בתיקייה בשם "תלמוד בבלי" — אינו מסכת מצורפת', () {
      final bavli = _category('תלמוד בבלי');
      final seder = _category('סדר מועד', parent: bavli);
      final userRoot = _category('ספרים אישיים');
      final userBavli = _category('תלמוד בבלי', parent: userRoot);
      final sourceText = TextBook(title: 'שבת', category: seder);
      final userPdf = PdfBook(
        title: 'שבת',
        path: r'C:\אישיים\תלמוד בבלי\שבת.pdf',
        category: userBavli,
        categoryPath: 'ספרים אישיים, תלמוד בבלי',
      );
      seder.books.add(sourceText);
      userBavli.books.add(userPdf);
      final library = Library(categories: [bavli, userRoot]);

      expect(library.getCompanionBook(sourceText, PdfBook), isNull);
    });

    test('PDF מקטלוג חיצוני באותו מדף — אינו מוצע', () {
      final torah = _category('תורה');
      final sourceText = TextBook(title: 'בראשית', category: torah);
      final externalPdf = PdfBook(
        title: 'בראשית',
        path: r'C:\external\בראשית.pdf',
        category: torah,
        externalLibraryId: 'hb:123',
      );
      torah.books.addAll([sourceText, externalPdf]);
      final library = Library(categories: [torah]);

      expect(library.getCompanionBook(sourceText, PdfBook), isNull);
    });

    // לשונית שמורה או קישור פותחים ספר בלי צומת הקטגוריה (TextBook.fromJson).
    // המדף שלו נמצא לפי המופע שלו בעץ, כדי שה-PDF שבמדף ימשיך להיות מוצע.
    test('ספר בלי צומת קטגוריה (לשונית שמורה) — ה-PDF שבמדף שלו מוצע', () {
      final torah = _category('תורה');
      final scans = _category('סריקות');
      final catalogText = TextBook(
        id: 7,
        title: 'בראשית',
        category: torah,
        categoryId: 70,
      );
      final pdf = PdfBook(
        title: 'בראשית',
        path: r'C:\otzaria\בראשית.pdf',
        category: torah,
      );
      torah.books.addAll([catalogText, pdf]);
      scans.books.add(
        PdfBook(title: 'בראשית', path: r'C:\scans\בראשית.pdf', category: scans),
      );
      final library = Library(categories: [scans, torah]);
      final restored = TextBook.fromJson(catalogText.toJson());
      expect(restored.category, isNull);

      expect(library.getCompanionBook(restored, PdfBook), same(pdf));
      expect(library.getUnambiguousCompanionBook(restored, PdfBook), same(pdf));
      expect(
        library.getUnambiguousCompanionBook(
          restored,
          PdfBook,
          byTitle: library.booksByNormalizedTitle(),
        ),
        same(pdf),
      );
      // ספר אחר באותו שם (מזהה אחר) אינו מקבל את ה-PDF של המדף הזה.
      expect(
        library.getCompanionBook(
          TextBook(id: 8, title: 'בראשית', categoryId: 80),
          PdfBook,
        ),
        isNull,
      );
    });

    test('מהדורת PDF של הספרייה באותו מדף — מוצעת כמו קודם', () {
      final torah = _category('תורה');
      final sourceText = TextBook(title: 'בראשית', category: torah);
      final pdf = PdfBook(
        title: 'בראשית',
        path: r'C:\otzaria\בראשית.pdf',
        category: torah,
      );
      torah.books.addAll([sourceText, pdf]);
      final library = Library(categories: [torah]);

      expect(library.getCompanionBook(sourceText, PdfBook), same(pdf));
      expect(
        library.getUnambiguousCompanionBook(sourceText, PdfBook),
        same(pdf),
      );
      expect(library.getCompanionBook(pdf, TextBook), same(sourceText));
    });

    test('ספר אישי: טקסט ו-PDF אישיים באותו מדף — מלווים זה את זה', () {
      final userRoot = _category('ספרים אישיים');
      final userText = TextBook(
        title: 'חידושים',
        category: userRoot,
        source: BookSource.user,
      );
      final userPdf = PdfBook(
        title: 'חידושים',
        path: r'C:\אישיים\חידושים.pdf',
        category: userRoot,
        source: BookSource.user,
      );
      userRoot.books.addAll([userText, userPdf]);
      final library = Library(categories: [userRoot]);

      expect(library.getCompanionBook(userText, PdfBook), same(userPdf));
    });
  });
}
