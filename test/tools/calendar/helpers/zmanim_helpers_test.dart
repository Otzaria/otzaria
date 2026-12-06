// טסטים ל-calculateDailyTimes: וידוא שהמפתחות שברישום מוחזרים בפועל,
// יחסי הזמנים נכונים, וזמנים תלויי-יום (תענית) מופיעים רק כשרלוונטי.

import 'package:flutter_test/flutter_test.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart';
import 'package:otzaria/tools/calendar/models/calendar_location.dart';
import 'package:otzaria/tools/calendar/models/zman_definition.dart';

void main() {
  setUpAll(() {
    tz.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Jerusalem'));
  });

  // אמצע יוני — בקיץ ההפרש בין שעות שוות לזמניות בולט (היום ארוך מ-12
  // שעות), ולכן קצה טוב להבחנה בין שיטות החישוב.
  final summerDate = DateTime(2026, 6, 15);
  const city = 'ירושלים';

  group('מנחה קטנה 90 במעלות', () {
    final definition = kZmanimRegistry.singleWhere(
      (definition) => definition.id == 'minchaKetana90Degrees',
    );

    test('מחושבת לפי 9.5 שעות זמניות בין קצוות 19.8 מעלות', () {
      final date = DateTime(2026, 10, 9);
      final context = buildZmanimCalendarContext(date, city)!;
      final cal = context.zmanimCalendar;
      final dawn = cal.getAlos19Point8Degrees()!;
      final dusk = cal.getTzais19Point8Degrees()!;
      final expected = dawn.add(
        Duration(
          milliseconds: (dusk.difference(dawn).inMilliseconds / 12 * 9.5)
              .toInt(),
        ),
      );
      final computed = definition.compute(
        ZmanComputeContext(
          cal: cal,
          jewishCalendar: JewishCalendar.fromDateTime(date),
          city: city,
          date: date,
        ),
      );

      expect(computed, expected);
      expect(computed, isNot(cal.getMinchaKetana16Point1Degrees()));
      expect(
        calculateDailyTimes(date, city)[definition.id],
        formatZmanTime(expected, context.tzLocation),
      );
      expect(definition.defaultEnabled, isFalse);
      expect(
        kZmanimRegistry
            .singleWhere((d) => d.id == 'minchaKetana16point1')
            .subtitle,
        '72 דק׳ (מעלות)',
      );
    });

    for (final date in [DateTime(2026, 5, 21), DateTime(2026, 6, 21)]) {
      test('מושמט בלונדון כשאין צאת 19.8 מעלות ב-$date', () {
        final context = buildZmanimCalendarContext(date, 'לונדון')!;
        expect(context.zmanimCalendar.getTzais19Point8Degrees(), isNull);

        final times = calculateDailyTimes(date, 'לונדון');
        expect(times['minchaKetanaGRA'], isNotNull);
        expect(times, isNot(contains(definition.id)));
        expect(
          calculateDailyTimes(date, 'לונדון', only: {definition.id}),
          isEmpty,
        );
      });
    }
  });

  group('הדלקת נרות — דקות לפי עיר', () {
    test('קורא את מספר הדקות מטבלת הערים המקומית', () {
      expect(getCandleLightingMinutes('אופקים'), 20);
      expect(getCandleLightingMinutes('ביתר עילית'), 40);
      expect(getCandleLightingMinutes('בני ברק'), 30);
      expect(getCandleLightingMinutes('רכסים'), 25);
      expect(getCandleLightingMinutes('ברוקלין'), 18);
    });

    test('כולל ערים חדשות מהטבלה בנתוני המיקום', () {
      expect(getCityData('חריש'), isNotNull);
      expect(getCityData('מירון'), isNotNull);
      expect(getCityData('רמת בית שמש'), isNotNull);
      expect(getCityData('ברוקלין'), isNotNull);
    });

    test('רשימת בחירת הערים כוללת ערים חדשות מהטבלה', () {
      final cityNames = getCalendarCityNames();

      expect(cityNames, contains('חריש'));
      expect(cityNames, contains('מירון'));
      expect(cityNames, contains('רמת בית שמש'));
      expect(cityNames, contains('ברוקלין'));
    });

    test('ערי ארצות הברית מקבלות 18 דק׳ כברירת מחדל', () {
      expect(getCityCountry('ליקווד'), 'ארצות הברית');
      expect(getCandleLightingMinutes('ליקווד'), 18);
      expect(getCandleLightingMinutes('שיקגו'), 18);
      expect(getCandleLightingMinutes('מאנסי'), 18);
      expect(getCandleLightingMinutes('מאנראו'), 18);
      // מחוץ לרשימת המדינות עם ברירת מחדל — נשאר 30
      expect(getCandleLightingMinutes('עיר שאינה קיימת'), 30);
    });

    test('מאנסי ומאנראו קיימות ברשימת הערים', () {
      expect(getCityData('מאנסי'), isNotNull);
      expect(getCityData('מאנראו'), isNotNull);
      expect(getCalendarCityNames(), containsAll(['מאנסי', 'מאנראו']));
    });

    test('אנטוורפן שבבלגיה קיימת בלוח עם 18 דק׳ (issue #6649)', () {
      expect(getCityCountry('אנטוורפן'), 'בלגיה');
      expect(getCityData('אנטוורפן')?['timezone'], 'Europe/Brussels');
      expect(getCalendarCityNames(), contains('אנטוורפן'));
      expect(getCandleLightingMinutes('אנטוורפן'), 18);
    });

    test('מפחית מהשקיעה את מספר הדקות של העיר', () {
      final context = buildZmanimCalendarContext(
        DateTime(2026, 7, 3),
        'אופקים',
      )!;
      final sunset = context.zmanimCalendar.getSunset()!;
      final candleLighting = calculateCandleLightingTime(
        context.zmanimCalendar,
        'אופקים',
      )!;

      expect(sunset.difference(candleLighting), const Duration(minutes: 20));
    });
  });

  group('צאת הכוכבים בעלזא', () {
    final definition = kZmanimRegistry.singleWhere((d) => d.id == 'tzeitBelz');

    for (final date in [summerDate, DateTime(2026, 12, 15)]) {
      test('50 דקות שוות אחרי השקיעה ב-$date', () {
        final context = buildZmanimCalendarContext(date, city)!;
        final sunset = context.zmanimCalendar.getSunset()!;
        final expected = sunset.add(const Duration(minutes: 50));

        expect(
          calculateDailyTimes(date, city)[definition.id],
          formatZmanTime(expected, context.tzLocation),
        );
      });
    }

    test('מוצג רק בזמנים נוספים, בשם "צאת הכוכבים בעלזא"', () {
      expect(definition.defaultEnabled, isFalse);
      expect('${definition.title} ${definition.subtitle}', 'צאת הכוכבים בעלזא');
      expect(definition.explanation, contains('50 דקות שוות'));
    });
  });

  group('calculateDailyTimes — מפתחות עיקריים', () {
    test('מחזיר את כל וריאנטי עלות השחר (מעלות / שוות / זמניות, 72/90)', () {
      final times = calculateDailyTimes(summerDate, city);

      expect(times['alos72Degrees'], isNotNull);
      expect(times['alos90Degrees'], isNotNull);
      expect(times['alos72Shavos'], isNotNull);
      expect(times['alos90Shavos'], isNotNull);
      expect(times['alos72Zmanis'], isNotNull);
      expect(times['alos90Zmanis'], isNotNull);
    });

    test('מחזיר את משיכיר 10.2° (זמן ציצית ותפילין)', () {
      final times = calculateDailyTimes(summerDate, city);
      expect(times['misheyakir10point2'], isNotNull);
      expect(times['misheyakir10point2'], isNot(equals('')));
    });

    test('מחזיר את ר"ת בדקות שוות ובמעלות', () {
      final times = calculateDailyTimes(summerDate, city);
      expect(times['rt72Shavos'], isNotNull);
      expect(times['rt72Degrees'], isNotNull);
    });

    test('מחזיר את שקיעה מישורית (sea level) לצד שקיעה רגילה', () {
      final times = calculateDailyTimes(summerDate, city);

      expect(times['sunset'], isNotNull);
      expect(times['seaLevelSunset'], isNotNull);
      // בירושלים (754 מ׳) — השקיעה המתוקנת-גובה מאוחרת מהמישורית.
      expect(
        times['seaLevelSunset']!.compareTo(times['sunset']!),
        lessThan(0),
        reason: 'שקיעה מישורית צריכה להיות מוקדמת משקיעה מתוקנת-גובה',
      );
    });
  });

  group('calculateDailyTimesForCoordinates', () {
    test('מחשב זמנים לקואורדינטות בלי זמני קידוש לבנה תלויי-עיר', () {
      final times = calculateDailyTimesForCoordinates(
        summerDate,
        latitude: 43.6532,
        longitude: -79.3832,
        timeZoneId: 'America/Toronto',
      );

      expect(times['sunrise'], isNotNull);
      expect(times['sunset'], isNotNull);
      expect(times.keys, isNot(contains('tchilasKidushLevana3')));
      expect(times.keys, isNot(contains('sofKidushLevana15')));
    });
  });

  group('calculateDailyTimes — פורמט וחוקיות', () {
    test('כל הזמנים בפורמט HH:MM עם סימן שניות (למעט קידוש לבנה)', () {
      final times = calculateDailyTimes(summerDate, city);
      // כל זמן עטוף ב-LTR isolate ומסתיים בסימן שניות: נקודה (0–29) או
      // נקודותיים (30–59).
      final pattern = RegExp(r'^\u2066?\d{2}:\d{2}[.:]\u2069?$');
      // קידוש לבנה מוצג עם ליל-שבוע ותאריך עברי, לא כ-HH:MM בלבד.
      const hebrewDateKeys = {
        'tchilasKidushLevana3',
        'tchilasKidushLevana7',
        'sofKidushLevanaMoldos',
        'sofKidushLevana15',
      };
      for (final entry in times.entries) {
        if (hebrewDateKeys.contains(entry.key)) continue;
        expect(
          pattern.hasMatch(entry.value),
          isTrue,
          reason: 'הזמן ${entry.key} = "${entry.value}" אינו בפורמט HH:MM',
        );
      }
    });

    test('עלות זמניות מוקדם מעלות שוות בקיץ (היום ארוך מ-12 שעות)', () {
      final times = calculateDailyTimes(summerDate, city);
      final shavos72 = times['alos72Shavos']!;
      final zmanis72 = times['alos72Zmanis']!;
      expect(
        zmanis72.compareTo(shavos72),
        lessThan(0),
        reason:
            'בקיץ עלות 72 זמניות מוקדם מ-72 שוות. '
            'zmanis=$zmanis72 shavos=$shavos72',
      );
    });

    test('עלות 90 מוקדם מעלות 72 (בכל השיטות)', () {
      final times = calculateDailyTimes(summerDate, city);
      expect(
        times['alos90Shavos']!.compareTo(times['alos72Shavos']!),
        lessThan(0),
      );
      expect(
        times['alos90Zmanis']!.compareTo(times['alos72Zmanis']!),
        lessThan(0),
      );
      expect(
        times['alos90Degrees']!.compareTo(times['alos72Degrees']!),
        lessThan(0),
      );
    });

    test('ר"ת מאוחר מהשקיעה', () {
      final times = calculateDailyTimes(summerDate, city);
      expect(times['rt72Degrees']!.compareTo(times['sunset']!), greaterThan(0));
      expect(times['rt72Shavos']!.compareTo(times['sunset']!), greaterThan(0));
    });
  });

  group('calculateDailyTimes — יציאת הצום (תלוי-יום)', () {
    // י"ז בתמוז 5786 = 2026-07-02 (תענית קלה).
    final fastDate = DateTime(2026, 7, 2);

    test('בתאריך תענית — מחזיר את וריאנטי יציאת הצום', () {
      final times = calculateDailyTimes(fastDate, city);
      expect(times['fastEndTikLenient'], isNotNull);
      expect(times['fastEnd18Minutes'], isNotNull);
      expect(times['fastEndTikStringent'], isNotNull);
      expect(times['fastEnd22Minutes'], isNotNull);
    });

    test('סדר הזמנים: קולא לפני חומרא; 18 דק׳ זהה בין השיטות', () {
      final times = calculateDailyTimes(fastDate, city);
      final tikLenient = times['fastEndTikLenient']!; // 13.5 דק׳
      final fastEnd18 = times['fastEnd18Minutes']!; // 18 דק׳
      final tikStringent = times['fastEndTikStringent']!; // 18 דק׳
      final fastEnd22 = times['fastEnd22Minutes']!; // 22 דק׳

      expect(tikLenient.compareTo(fastEnd18), lessThan(0));
      expect(fastEnd18, equals(tikStringent));
      expect(tikStringent.compareTo(fastEnd22), lessThan(0));
    });

    test('ביום רגיל (לא תענית) — זמני יציאת הצום לא קיימים', () {
      final times = calculateDailyTimes(summerDate, city);
      expect(times['fastEndTikLenient'], isNull);
      expect(times['fastEnd18Minutes'], isNull);
    });
  });

  group('calculateDailyTimes — קידוש לבנה', () {
    test('זמני קידוש לבנה זמינים בכל יום (לא תלויי-יום)', () {
      final times = calculateDailyTimes(summerDate, city);
      expect(times['tchilasKidushLevana3'], isNotNull);
      expect(times['sofKidushLevanaMoldos'], isNotNull);
    });

    test('הערך כולל ליל-שבוע, יום-חודש עברי ושעה', () {
      final times = calculateDailyTimes(summerDate, city);
      final value = times['tchilasKidushLevana3']!;
      // למשל: "ליל שני ט"ו לחודש 20:02"
      expect(value, startsWith('ליל '));
      expect(value, matches(RegExp(r'לחודש \u2066?\d{2}:\d{2}[.:]\u2069?$')));
    });

    int hourOf(String label) => int.parse(
      RegExp(r'(\d{2}):\d{2}[.:]?\u2069?$').firstMatch(label)!.group(1)!,
    );

    test('השעה מותאמת לאזור הזמן של העיר — לא זהה בין ערים', () {
      // לפני התיקון כל הערים קיבלו את אותה שעה (זמן ירושלים), כי הרגע
      // (מולד+ימים) הוצג בלי המרת timezone.
      final jerusalem = calculateDailyTimes(
        summerDate,
        'ירושלים',
      )['tchilasKidushLevana3']!;
      final newYork = calculateDailyTimes(
        summerDate,
        'ניו יורק',
      )['tchilasKidushLevana3']!;
      expect(
        jerusalem,
        isNot(equals(newYork)),
        reason: 'ירושלים=$jerusalem ניו יורק=$newYork',
      );
    });

    test('זמן שנופל ביום נדחה לשעת לילה (לא בין 07:00 ל-17:00)', () {
      // קידוש לבנה אינו נאמר ביום; רגע שנופל בשעות היום נדחה לצאת הכוכבים
      // (תחילה) או לעלות השחר (סוף). הדוגמה מהדיווח: 2026-06-15 הציג קודם
      // "ליל שני ט"ז לחודש 12:24" — שעת יום.
      final times = calculateDailyTimes(summerDate, city);
      for (final key in const [
        'tchilasKidushLevana3',
        'tchilasKidushLevana7',
        'sofKidushLevanaMoldos',
        'sofKidushLevana15',
      ]) {
        final value = times[key];
        if (value == null) continue;
        final hour = hourOf(value);
        expect(
          hour < 7 || hour >= 17,
          isTrue,
          reason: '$key = "$value" — שעת יום, היה צריך להידחות ללילה',
        );
      }
    });
  });

  group('isClockTime — אבחנת מפתח מיון', () {
    test('שעת-שעון HH:MM מזוהה כברת-מיון כרונולוגי', () {
      expect(isClockTime('02:37'), isTrue);
      expect(isClockTime('20:00'), isTrue);
      expect(isClockTime('9:05'), isTrue);
    });

    test('מחרוזת תאריך עברי (קידוש לבנה) אינה שעת-שעון', () {
      expect(isClockTime('ליל שבת ט״ז לחודש 02:37'), isFalse);
      expect(isClockTime('ליל שני ד׳ לחודש 20:00'), isFalse);
      expect(isClockTime('—'), isFalse);
      expect(isClockTime(''), isFalse);
    });

    test('מיון מעורב: שעות-שעון לפי שעה, ואחריהן זמני תאריך עברי', () {
      // מדמה את ה-comparator של הלוח/הטבלה: שעות-שעון תחילה (כרונולוגית),
      // וזמני קידוש לבנה אחריהן בסדר יציב — לא לפי המחרוזת הלקסיקוגרפית.
      final order = {'a': 0, 'kl1': 1, 'b': 2, 'kl2': 3};
      final items = [
        ('kl2', 'ליל שבת ט״ז לחודש 02:37'),
        ('b', '20:00'),
        ('kl1', 'ליל שני ד׳ לחודש 21:00'),
        ('a', '06:30'),
      ];
      items.sort((x, y) {
        final xc = isClockTime(x.$2);
        final yc = isClockTime(y.$2);
        if (xc && yc) return x.$2.compareTo(y.$2);
        if (xc != yc) return xc ? -1 : 1;
        return order[x.$1]!.compareTo(order[y.$1]!);
      });
      expect(items.map((e) => e.$1).toList(), ['a', 'b', 'kl1', 'kl2']);
    });
  });

  group('secondsMarker — סימן שניות', () {
    test('שניות 0–29 → נקודה (.)', () {
      expect(secondsMarker(DateTime(2026, 5, 31, 19, 43, 0)), '.');
      expect(secondsMarker(DateTime(2026, 5, 31, 19, 43, 29)), '.');
    });

    test('שניות 30–59 → נקודותיים (:)', () {
      expect(secondsMarker(DateTime(2026, 5, 31, 19, 43, 30)), ':');
      expect(secondsMarker(DateTime(2026, 5, 31, 19, 43, 58)), ':');
    });
  });

  group('formatZmanTime — פורמט HH:MM עם סימן שניות (ללא עיגול)', () {
    // הזמן עטוף ב-LTR isolate (\u2066…\u2069) לתצוגה תקינה ב-RTL.
    test('שקיעה 19:43:58 → "19:43:" (דקה נחתכת, נקודותיים כי 58≥30)', () {
      final jerusalem = tz.getLocation('Asia/Jerusalem');
      final t = tz.TZDateTime(jerusalem, 2026, 5, 31, 19, 43, 58);
      expect(formatZmanTime(t, jerusalem), '\u206619:43:\u2069');
    });

    test('שקיעה מישורית 19:39:10 → "19:39." (נקודה כי 10<30)', () {
      final jerusalem = tz.getLocation('Asia/Jerusalem');
      final t = tz.TZDateTime(jerusalem, 2026, 5, 31, 19, 39, 10);
      expect(formatZmanTime(t, jerusalem), '\u206619:39.\u2069');
    });
  });

  group('zmanTimeForDisplay — שעון 12 שעות', () {
    test('בשעון 24 שעות הטקסט חוזר כמו שהוא', () {
      expect(
        zmanTimeForDisplay('\u206619:43:\u2069', twelveHourClock: false),
        '\u206619:43:\u2069',
      );
    });

    test('ממיר ל-h:mm עם AM/PM ושומר על סימן השניות', () {
      String display(String time) =>
          zmanTimeForDisplay(time, twelveHourClock: true);
      expect(display('\u206619:43:\u2069'), '\u20667:43:\u200E\u00A0PM\u2069');
      expect(display('\u206605:02.\u2069'), '\u20665:02.\u200E\u00A0AM\u2069');
      expect(display('\u206600:15.\u2069'), '\u206612:15.\u200E\u00A0AM\u2069');
      expect(display('\u206612:30:\u2069'), '\u206612:30:\u200E\u00A0PM\u2069');
    });

    test('ממיר גם שעה שבתוך תווית, ולא נוגע בטקסט שאינו שעה', () {
      expect(
        zmanTimeForDisplay(
          'ליל שני ט״ו לחודש \u206620:02.\u2069',
          twelveHourClock: true,
        ),
        'ליל שני ט״ו לחודש \u20668:02.\u200E\u00A0PM\u2069',
      );
      expect(zmanTimeForDisplay('—', twelveHourClock: true), '—');
      // כרטיס זוגי מפצל כותרת מערך ברווח האחרון — ה-AM/PM לא יוצר רווח חדש.
      const pairLabel = 'מג"א \u206609:05.\u2069';
      expect(
        zmanTimeForDisplay(pairLabel, twelveHourClock: true).lastIndexOf(' '),
        pairLabel.lastIndexOf(' '),
      );
      expect(zmanTimeForDisplay('--:--', twelveHourClock: true), '--:--');
    });
  });

  group('isClockTime — סובלנות לעטיפה ולסימן השניות', () {
    test('מזהה שעת-שעון עם/בלי עטיפת isolate וסימן שניות', () {
      expect(isClockTime('19:43.'), isTrue);
      expect(isClockTime('19:43:'), isTrue);
      expect(isClockTime('19:43'), isTrue);
      expect(isClockTime('\u206619:43:\u2069'), isTrue);
      expect(isClockTime('\u206619:39.\u2069'), isTrue);
    });
  });

  group('calculateDailyTimes — חצות לילה אסטרונומי', () {
    test('מחזיר ערך תקין לחצות לילה', () {
      final times = calculateDailyTimes(summerDate, city);
      expect(times['chatzosLayla'], isNotNull);
      expect(
        times['chatzosLayla'],
        matches(RegExp(r'^\u2066?\d{2}:\d{2}[.:]\u2069?$')),
      );
    });

    test('חצות לילה סביב חצות (00:00-02:00 בקיץ ירושלים)', () {
      final times = calculateDailyTimes(summerDate, city);
      final hour = int.parse(
        RegExp(r'(\d{2}):').firstMatch(times['chatzosLayla']!)!.group(1)!,
      );
      expect(
        hour,
        anyOf(equals(0), equals(1)),
        reason:
            'חצות לילה בקיץ בין 00:00 ל-02:00 '
            '(התקבל: ${times['chatzosLayla']})',
      );
    });
  });
  group('calculateDailyTimes — חישוב חלקי (only)', () {
    // ערב שבת, יום בספירת העומר ויום רגיל — מכסים isRelevant ואת זמן העומר.
    final dates = [
      DateTime(2026, 5, 1),
      DateTime(2026, 4, 20),
      summerDate,
      DateTime(2026, 12, 21),
    ];

    test('מחשב רק את הזמנים שהתבקשו', () {
      for (final date in dates) {
        final times = calculateDailyTimes(
          date,
          city,
          only: const {'sunrise', 'sunset'},
        );
        expect(times.keys.toSet(), {'sunrise', 'sunset'}, reason: '$date');
      }
    });

    test('הערכים זהים לחישוב המלא', () {
      for (final date in dates) {
        final full = calculateDailyTimes(date, city);
        for (final only in const [
          {'sunrise', 'sunset'},
          {'omerCounting', 'candleLighting', 'sunset'},
        ]) {
          final partial = calculateDailyTimes(date, city, only: only);
          expect(partial, {
            for (final id in only)
              if (full[id] != null) id: full[id],
          }, reason: '$date $only');
        }
      }
    });
  });

  group('מוצאי שבת ויום טוב — רלוונטיות', () {
    ZmanDefinition byId(String id) =>
        kZmanimRegistry.singleWhere((d) => d.id == id);
    final motzei = byId('motzeiShabbos');
    final candleLighting = byId('candleLighting');

    JewishCalendar day(
      int year,
      int month,
      int dayOfMonth,
      int dayOfWeek, {
      bool inIsrael = true,
    }) {
      final jc = JewishCalendar.initDate(year, month, dayOfMonth)
        ..inIsrael = inIsrael;
      expect(jc.getDayOfWeek(), dayOfWeek, reason: '$year/$month/$dayOfMonth');
      return jc;
    }

    bool isMotzei(JewishCalendar jc) =>
        motzei.isRelevant!(jc) || byId('motzeiYomTov').isRelevant!(jc);
    bool hasCandles(JewishCalendar jc) => candleLighting.isRelevant!(jc);

    const nissan = JewishDate.NISSAN;
    const sivan = JewishDate.SIVAN;
    const tishrei = JewishDate.TISHREI;

    test('מזהי שבת ויו״ט נשמרים ומופיעים בימים נפרדים', () {
      for (final suffix in ['', 'ChazonIsh']) {
        final shabbos = byId('motzeiShabbos$suffix');
        final yomTov = byId('motzeiYomTov$suffix');
        final saturday = day(5786, sivan, 7, 7);
        final festival = day(5786, nissan, 21, 4);
        expect(shabbos.isRelevant!(saturday), isTrue);
        expect(yomTov.isRelevant!(saturday), isFalse);
        expect(shabbos.isRelevant!(festival), isFalse);
        expect(yomTov.isRelevant!(festival), isTrue);
        expect(kDefaultEnabledZmanim, containsAll([shabbos.id, yomTov.id]));
      }
    });

    test('ברירת המחדל כוללת נץ גם בערים בחו״ל', () {
      for (final city in ['ניו יורק', 'לונדון', 'ברוקלין']) {
        final times = calculateDailyTimes(
          DateTime(2026, 10, 15),
          city,
          only: kDefaultEnabledZmanim,
        );
        expect(times['sunrise'], isNotNull, reason: city);
      }
    });

    test('יום טוב ביום שישי — המוצאי רק במוצאי השבת שאחריו', () {
      expect(isMotzei(day(5786, sivan, 6, 6)), isFalse);
      expect(isMotzei(day(5786, sivan, 7, 7)), isTrue);
    });

    test('ראש השנה — רק ביום השני', () {
      expect(isMotzei(day(5786, tishrei, 1, 3)), isFalse);
      expect(isMotzei(day(5786, tishrei, 2, 4)), isTrue);
      // ראש השנה שחל בשבת
      expect(isMotzei(day(5787, tishrei, 1, 7)), isFalse);
      expect(isMotzei(day(5787, tishrei, 2, 1)), isTrue);
    });

    test('יום טוב ראשון בחו"ל — לא מוצאי', () {
      expect(isMotzei(day(5786, nissan, 15, 5)), isTrue);
      expect(isMotzei(day(5786, nissan, 15, 5, inIsrael: false)), isFalse);
      expect(isMotzei(day(5786, nissan, 16, 6, inIsrael: false)), isFalse);
      expect(isMotzei(day(5786, nissan, 17, 7, inIsrael: false)), isTrue);
    });

    test('שבת שאחריה יום טוב — לא מוצאי', () {
      expect(isMotzei(day(5785, nissan, 14, 7)), isFalse);
      // שביעי של פסח בשבת: בארץ מוצאי, בחו"ל רק אחרי אחרון של פסח
      expect(isMotzei(day(5785, nissan, 21, 7)), isTrue);
      expect(isMotzei(day(5785, nissan, 21, 7, inIsrael: false)), isFalse);
      expect(isMotzei(day(5785, nissan, 22, 1, inIsrael: false)), isTrue);
    });

    test('יום כיפור', () {
      expect(isMotzei(day(5786, tishrei, 10, 5)), isTrue);
      expect(isMotzei(day(5785, tishrei, 10, 7)), isTrue);
    });

    test('שמיני עצרת ושמחת תורה', () {
      expect(isMotzei(day(5786, tishrei, 22, 3)), isTrue);
      expect(isMotzei(day(5786, tishrei, 22, 3, inIsrael: false)), isFalse);
      expect(isMotzei(day(5786, tishrei, 23, 4, inIsrael: false)), isTrue);
      // שמחת תורה בחו"ל ביום שישי
      expect(isMotzei(day(5785, tishrei, 23, 6, inIsrael: false)), isFalse);
      expect(isMotzei(day(5785, tishrei, 24, 7, inIsrael: false)), isTrue);
    });

    test('בשלוש שנים: מוצאי בדיוק כשמחר מותר במלאכה', () {
      for (final inIsrael in [true, false]) {
        for (int i = 0; i < 3 * 366; i++) {
          JewishCalendar at(int offset) =>
              JewishCalendar.fromDateTime(DateTime(2024, 9, 1 + i + offset))
                ..inIsrael = inIsrael;
          final today = at(0);
          expect(
            isMotzei(today),
            today.isAssurBemelacha() && !at(1).isAssurBemelacha(),
            reason:
                '${today.getJewishYear()}/${today.getJewishMonth()}/'
                '${today.getJewishDayOfMonth()} inIsrael=$inIsrael',
          );
        }
      }
    });

    test('הדלקת נרות — לא לפני השקיעה בשבת שלפני יום טוב', () {
      expect(hasCandles(day(5786, nissan, 14, 4)), isTrue);
      expect(hasCandles(day(5785, nissan, 14, 7)), isFalse);
      // יום טוב ביום שישי: מדליקים לשבת מאש קיימת לפני השקיעה
      expect(hasCandles(day(5786, sivan, 6, 6)), isTrue);
      // לפני יום טוב שני מדליקים אחרי צאת הכוכבים, לא בזמן ההדלקה
      expect(hasCandles(day(5786, tishrei, 1, 3)), isFalse);
    });
  });
}
