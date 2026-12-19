import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/file/file_hidden_utils.dart';
import 'package:path/path.dart' as path;

void main() {
  group('isHiddenOrSystem - name-based detection', () {
    test('מזהה קובץ שמתחיל בנקודה כמוסתר', () {
      expect(
        isHiddenOrSystem(path.join('books', '.hidden_notes.txt')),
        isTrue,
      );
    });

    test(r'מזהה קובץ שמתחיל ב-$ כמוסתר', () {
      expect(
        isHiddenOrSystem(path.join('books', r'$RECYCLE.BIN')),
        isTrue,
      );
    });

    test(r'מזהה קובץ נעילה זמני של Word (~$) כמוסתר', () {
      expect(
        isHiddenOrSystem(path.join('books', r'~$מ נישואין מפילין.docx')),
        isTrue,
      );
    });

    test(r'לא מזהה קובץ שמכיל ~ באמצע השם כמוסתר', () {
      expect(
        isHiddenOrSystem(path.join('books', r'ספר~גרסה.docx')),
        isFalse,
      );
    });

    test('קובץ רגיל (txt, pdf, docx) אינו מזוהה כמוסתר', () {
      for (final extension in ['txt', 'pdf', 'docx']) {
        expect(
          isHiddenOrSystem(path.join('books', 'my_book.$extension')),
          isFalse,
          reason: extension,
        );
      }
    });
  });

  group('hasHiddenOrSystemWindowsAttributes', () {
    test('מזהה את מאפייני hidden ו-system', () {
      expect(hasHiddenOrSystemWindowsAttributes(0x2), isTrue);
      expect(hasHiddenOrSystemWindowsAttributes(0x4), isTrue);
      expect(hasHiddenOrSystemWindowsAttributes(0x6), isTrue);
    });

    test('דוחה מאפיינים רגילים וערך מאפיינים לא תקין', () {
      expect(hasHiddenOrSystemWindowsAttributes(0), isFalse);
      expect(hasHiddenOrSystemWindowsAttributes(0x20), isFalse);
      expect(hasHiddenOrSystemWindowsAttributes(0xFFFFFFFF), isFalse);
    });
  });
}
