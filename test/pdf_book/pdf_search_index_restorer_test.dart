import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/utils/pdf_search_index_restorer.dart';

void main() {
  test('האינדקס השמור ממתין לסריקה מלאה ומוחזר פעם אחת', () {
    final restorer = PdfSearchIndexRestorer(4);
    expect(
      restorer.onSearcherUpdate(
        session: 7,
        isSearching: true,
        isSearchComplete: false,
        matchCount: 2,
      ),
      isNull,
    );
    // סריקה מעמוד אמצעי עשויה לפרסם עמודים מוקדמים מאוחר יותר.
    expect(
      restorer.onSearcherUpdate(
        session: 7,
        isSearching: true,
        isSearchComplete: false,
        matchCount: 6,
      ),
      isNull,
    );
    expect(
      restorer.onSearcherUpdate(
        session: 7,
        isSearching: false,
        isSearchComplete: true,
        matchCount: 9,
      ),
      4,
    );
    expect(
      restorer.onSearcherUpdate(
        session: 7,
        isSearching: false,
        isSearchComplete: true,
        matchCount: 9,
      ),
      isNull,
    );
  });

  test('חיפוש חדש לפני השחזור מבטל אותו — לא קופצים להתאמה של שאילתה ישנה', () {
    final restorer = PdfSearchIndexRestorer(4);
    restorer.onSearcherUpdate(
      session: 7,
      isSearching: true,
      isSearchComplete: false,
      matchCount: 1,
    );
    expect(
      restorer.onSearcherUpdate(
        session: 8,
        isSearching: true,
        isSearchComplete: false,
        matchCount: 9,
      ),
      isNull,
    );
    expect(
      restorer.onSearcherUpdate(
        session: 8,
        isSearching: false,
        isSearchComplete: true,
        matchCount: 9,
      ),
      isNull,
    );
  });

  test('חיפוש שהסתיים עם פחות התאמות — מוותרים', () {
    final restorer = PdfSearchIndexRestorer(4);
    expect(
      restorer.onSearcherUpdate(
        session: 7,
        isSearching: false,
        isSearchComplete: true,
        matchCount: 3,
      ),
      isNull,
    );
    expect(
      restorer.onSearcherUpdate(
        session: 7,
        isSearching: false,
        isSearchComplete: true,
        matchCount: 9,
      ),
      isNull,
    );
  });

  test('searcher שנבנה מחדש (טעינה חוזרת) — ה-session החדש הוא הראשון', () {
    final restorer = PdfSearchIndexRestorer(1);
    restorer.onSearcherUpdate(
      session: 7,
      isSearching: true,
      isSearchComplete: false,
      matchCount: 0,
    );
    restorer.resetSession();
    expect(
      restorer.onSearcherUpdate(
        session: 1,
        isSearching: false,
        isSearchComplete: true,
        matchCount: 3,
      ),
      1,
    );
  });

  test('המשתמש ניווט להתאמה לפני סוף הסריקה — לא חוזרים לשמורה', () {
    final restorer = PdfSearchIndexRestorer(4);
    expect(
      restorer.onSearcherUpdate(
        session: 7,
        isSearching: true,
        isSearchComplete: false,
        matchCount: 2,
      ),
      isNull,
    );
    expect(
      restorer.onSearcherUpdate(
        session: 7,
        isSearching: false,
        isSearchComplete: true,
        matchCount: 9,
        hasCurrentMatch: true,
      ),
      isNull,
    );
    expect(restorer.isPending, isFalse);
  });

  test('האינדקס השמור ממתין עד השחזור או הוויתור עליו', () {
    final restorer = PdfSearchIndexRestorer(4);
    expect(restorer.isPending, isTrue);
    restorer.onSearcherUpdate(
      session: 7,
      isSearching: true,
      isSearchComplete: false,
      matchCount: 2,
    );
    expect(restorer.isPending, isTrue);
    restorer.onSearcherUpdate(
      session: 7,
      isSearching: false,
      isSearchComplete: true,
      matchCount: 9,
    );
    expect(restorer.isPending, isFalse);
    expect(PdfSearchIndexRestorer(null).isPending, isFalse);
  });

  test('עצירה לפני סוף הסריקה אינה משחזרת אינדקס חלקי', () {
    final restorer = PdfSearchIndexRestorer(1);
    expect(
      restorer.onSearcherUpdate(
        session: 7,
        isSearching: false,
        isSearchComplete: false,
        matchCount: 3,
      ),
      isNull,
    );
    expect(restorer.isPending, isFalse);
  });

  test('בלי אינדקס שמור — לא עושה דבר', () {
    expect(
      PdfSearchIndexRestorer(
        null,
      ).onSearcherUpdate(
        session: 1,
        isSearching: false,
        isSearchComplete: true,
        matchCount: 5,
      ),
      isNull,
    );
  });
}
