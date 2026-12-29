import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/view/library_panel.dart';

/// מיקוד אוטומטי של שדה החיפוש בפתיחת חלונית הספרייה — שולחני בלבד.
void main() {
  group('shouldAutofocusLibrarySearch', () {
    test('במובייל השדה אינו ממוקד — המקלדת לא נפתחת בכל כניסה', () {
      expect(shouldAutofocusLibrarySearch(TargetPlatform.android), isFalse);
      expect(shouldAutofocusLibrarySearch(TargetPlatform.iOS), isFalse);
    });

    test('בשולחני השדה ממוקד — המשתמש מקליד מיד', () {
      expect(shouldAutofocusLibrarySearch(TargetPlatform.windows), isTrue);
      expect(shouldAutofocusLibrarySearch(TargetPlatform.linux), isTrue);
      expect(shouldAutofocusLibrarySearch(TargetPlatform.macOS), isTrue);
    });
  });
}
