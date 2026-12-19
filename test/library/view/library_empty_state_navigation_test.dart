import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/view/library_browser.dart';

void main() {
  group('libraryEmptyStateAction — לחצני "חזור"/"בית" במצב "אין תוצאות"', () {
    test('חיפוש בתת-תיקייה — הטקסט נשמר ומורץ מחדש בהיקף הרחב יותר', () {
      expect(
        libraryEmptyStateAction(hasSearchText: true, inSubCategory: true),
        LibraryEmptyStateAction.navigateKeepingSearch,
      );
    });

    test('חיפוש בתיקייה הראשית — אין היקף רחב יותר, החיפוש מתאפס', () {
      expect(
        libraryEmptyStateAction(hasSearchText: true, inSubCategory: false),
        LibraryEmptyStateAction.resetSearch,
      );
    });

    test('תיקייה ריקה בלי חיפוש — ניווט רגיל, אין מה לשמר או לאפס', () {
      expect(
        libraryEmptyStateAction(hasSearchText: false, inSubCategory: true),
        LibraryEmptyStateAction.navigate,
      );
      expect(
        libraryEmptyStateAction(hasSearchText: false, inSubCategory: false),
        LibraryEmptyStateAction.navigate,
      );
    });
  });
}
