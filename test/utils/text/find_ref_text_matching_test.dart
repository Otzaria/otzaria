import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/text/find_ref_text_matching.dart';

void main() {
  group('hebrewTokenAlternatives', () {
    test('"סעי" v"סע" הם קיצורי "סעיף"', () {
      expect(hebrewTokenAlternatives('סעי'), ['סעי', 'סעיף']);
      expect(hebrewTokenAlternatives('סע'), ['סע', 'סעיף']);
      expect(isStructureWord('סעי'), isTrue);
      expect(isStructureWord('סע'), isTrue);
    });

    test('"סק" נשאר מילת מבנה בלבד', () {
      expect(hebrewTokenAlternatives('סק'), ['סק']);
    });

    test('הסדר ההפוך כולל אות סופית ("כז" ← "זך")', () {
      expect(hebrewTokenAlternatives('כז'), ['כז', 'זכ', 'זך']);
      expect(hebrewTokenAlternatives('כו'), isNot(contains('זך')));
      expect(hebrewTokenAlternatives('טל'), ['טל', 'לט']);
    });

    test('כתיב מקובל של מספרים', () {
      expect(hebrewTokenAlternatives('יז'), contains('טוב'));
      expect(hebrewTokenAlternatives('שמד'), contains('שדמ'));
      expect(hebrewTokenAlternatives('י'), ['י', 'יוד']);
      expect(hebrewTokenAlternatives('יוד'), ['יוד']);
    });
  });

  group('findRefHeadingTokens', () {
    test('מספר סודר אחרי מילת יחידה מוסיף את המספר', () {
      expect(findRefHeadingTokens('חלק ראשון'), ['חלק', 'א', 'ראשון']);
      expect(findRefHeadingTokens('שער השלישי'), ['שער', 'ג', 'השלישי']);
      expect(findRefHeadingTokens('ספר פרק שנייה'), [
        'ספר',
        'פרק',
        'ב',
        'שנייה',
      ]);
    });

    test('מספר סודר שלא אחרי מילת יחידה לא מורחב', () {
      for (final text in ['פרשת שמיני', 'מעשר שני', 'יום ראשון']) {
        expect(findRefHeadingTokens(text), text.split(' '), reason: text);
      }
    });
  });

  test('findRefOrdinalsAsNumerals מחליף רק אחרי מילת יחידה', () {
    expect(findRefOrdinalsAsNumerals(['חלק', 'ראשון']), ['חלק', 'א']);
    expect(findRefOrdinalsAsNumerals(['פרק', 'השלישית']), ['פרק', 'ג']);
    expect(findRefOrdinalsAsNumerals(['פרשת', 'שמיני']), ['פרשת', 'שמיני']);
    expect(findRefOrdinalsAsNumerals(['ראשון']), ['ראשון']);
  });
}
