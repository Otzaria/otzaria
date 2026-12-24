import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

// הביטוי שהיה בשימוש עד עכשיו — הפלט חייב להישאר זהה לו בכל קלט.
final RegExp _reference = RegExp(
  r'[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF\u034F\uFB1E]',
);

String _expected(String text) => text.replaceAll(_reference, '');

void main() {
  group('removeSearchInvisibles', () {
    test('כל יחידת UTF-16 בתחילה, באמצע ובסוף — כמו הביטוי', () {
      for (var c = 0; c <= 0xFFFF; c++) {
        final unit = String.fromCharCode(c);
        for (final text in [
          unit,
          'א$unitב',
          '$unitשלום',
          'שלום$unit',
          '$unit$unitא$unit',
        ]) {
          expect(
            removeSearchInvisibles(text),
            _expected(text),
            reason: 'U+${c.toRadixString(16)}',
          );
        }
      }
    });

    test('זוגות surrogate, ריצות של תווים שקופים ומחרוזת ריקה', () {
      const samples = [
        '',
        '\u200B',
        '\u200E\u200F\u202A\u202B\u202C\u202D\u202E',
        'בְּ\u034Fרֵא\uFB1Eשִׁית',
        '\uFEFFשלום\u2066עולם\u2069',
        'a\u{1F600}\u200Bb\u{10FFFF}',
        '\uD800\u200B\uDC00',
        'שלום עולם — בלי תווים שקופים',
      ];
      for (final text in samples) {
        expect(removeSearchInvisibles(text), _expected(text), reason: text);
      }
    });

    test('בלי תו שקוף מוחזרת אותה מחרוזת', () {
      const text = 'וַיֹּאמֶר אֱלֹהִים יְהִי אוֹר';
      expect(identical(removeSearchInvisibles(text), text), isTrue);
    });
  });
}
