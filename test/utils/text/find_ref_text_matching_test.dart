import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/text/find_ref_text_matching.dart';

void main() {
  group('hebrewTokenAlternatives', () {
    test('"סעי" ו"סע" הם קיצורי "סעיף"', () {
      expect(hebrewTokenAlternatives('סעי'), ['סעי', 'סעיף']);
      expect(hebrewTokenAlternatives('סע'), ['סע', 'סעיף']);
      expect(isStructureWord('סעי'), isTrue);
      expect(isStructureWord('סע'), isTrue);
    });

    test('"סק" נשאר מילת מבנה בלבד', () {
      expect(hebrewTokenAlternatives('סק'), ['סק']);
    });

    test('הסדר ההפוך בשאילתה אינו הופך למילה באות סופית', () {
      expect(hebrewTokenAlternatives('כז'), ['כז', 'זכ']);
      expect(hebrewTokenAlternatives('מי'), ['מי', 'ימ']);
      expect(hebrewTokenAlternatives('מב'), ['מב', 'במ']);
      expect(hebrewTokenAlternatives('טל'), ['טל', 'לט']);
    });
  });

  group('findRefHeadingTokens', () {
    test('כתיב מקובל של מספר אחרי סימן מוסיף את המספר', () {
      expect(findRefHeadingTokens('סימן טו"ב'), ['סימן', 'יז', 'טוב']);
      expect(findRefHeadingTokens('סימן יוד'), ['סימן', 'י', 'יוד']);
      expect(findRefHeadingTokens('סימן שדמ'), ['סימן', 'שמד', 'שדמ']);
      expect(findRefHeadingTokens('סימן ז״ך'), ['סימן', 'כז', 'זך']);
      expect(findRefHeadingTokens('אות בם'), ['אות', 'מב', 'בם']);
      for (final text in [
        'הלכות יום טוב',
        'על יוד סימן י',
        'יוד',
        'דרך ים',
        'ודברת בם',
      ]) {
        expect(findRefHeadingTokens(text), text.split(' '), reason: text);
      }
      expect(hebrewTokenAlternatives('יז'), isNot(contains('טוב')));
      expect(hebrewTokenAlternatives('י'), ['י']);
    });

    test('מספר סודר אחרי מילת יחידה מוסיף את המספר', () {
      expect(findRefHeadingTokens('חלק ראשון'), ['חלק', 'א', 'ראשון']);
      expect(findRefHeadingTokens('שער השלישי'), ['שער', 'ג', 'השלישי']);
      expect(findRefHeadingTokens('הנר השני - פרק שלישי'), [
        'הנר',
        'נר',
        'ב',
        'השני',
        'פרק',
        'ג',
        'שלישי',
      ]);
    });

    // #7694: בתורת הבית "השער השלישי" — ה' הידיעה גם במילת היחידה.
    test('מילת יחידה עם ה\' הידיעה מוסיפה את המילה בלי ה\' ואת המספר', () {
      expect(findRefHeadingTokens('השער השלישי'), [
        'השער',
        'שער',
        'ג',
        'השלישי',
      ]);
      expect(findRefHeadingTokens('ההיכל השני'), [
        'ההיכל',
        'היכל',
        'ב',
        'השני',
      ]);
      for (final text in ['הכלל וגדרו', 'הבית שלו', 'החלק']) {
        expect(findRefHeadingTokens(text), text.split(' '), reason: text);
      }
      expect(findRefOrdinalsAsNumerals(['השער', 'השלישי']), [
        'השער',
        'השלישי',
      ]);
    });

    test('מספר סודר באמצע פסוקית אינו מורחב, אך בנתיב מלא כן', () {
      const text = 'שלא ידבר שקר חלק ראשון בדברים';
      expect(findRefHeadingTokens(text), text.split(' '));
      expect(findRefHeadingTokens('משפטי שבועות חלק ראשון', wholePath: true), [
        'משפטי',
        'שבועות',
        'חלק',
        'א',
        'ראשון',
      ]);
    });

    test('מספר סודר שלא אחרי מילת יחידה לא מורחב', () {
      for (final text in ['ספר שני', 'פרשת שמיני', 'מעשר שני', 'יום ראשון']) {
        expect(findRefHeadingTokens(text), text.split(' '), reason: text);
      }
    });
  });

  test('findRefHasLiteralToken מבחין בין מספר כתוב למספר נגזר', () {
    expect(
      findRefHasLiteralToken(findRefHeadingTokens('פרק ראשון'), 'א'),
      isFalse,
    );
    expect(
      findRefHasLiteralToken(findRefHeadingTokens('הקדמה [א]'), 'א'),
      isTrue,
    );
    expect(
      findRefHasLiteralToken(findRefHeadingTokens('סימן טו"ב'), 'יז'),
      isTrue,
    );
  });

  test('findRefOrdinalsAsNumerals מחליף רק אחרי מילת יחידה', () {
    expect(findRefOrdinalsAsNumerals(['חלק', 'ראשון']), ['חלק', 'א']);
    expect(findRefOrdinalsAsNumerals(['פרק', 'השלישית']), ['פרק', 'ג']);
    expect(findRefOrdinalsAsNumerals(['שער', 'השלישי']), ['שער', 'ג']);
    expect(findRefOrdinalsAsNumerals(['הכרך', 'השני']), ['הכרך', 'השני']);
    expect(findRefOrdinalsAsNumerals(['פרשת', 'שמיני']), ['פרשת', 'שמיני']);
    expect(findRefOrdinalsAsNumerals(['ראשון']), ['ראשון']);
    final conventional = ['סימן', 'יוד'];
    expect(findRefOrdinalsAsNumerals(conventional), same(conventional));
  });
}
