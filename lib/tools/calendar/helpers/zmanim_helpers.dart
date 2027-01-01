import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/tools/calendar/models/calendar_location.dart';
import 'package:otzaria/tools/calendar/models/zman_definition.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_time_format.dart';
import 'package:timezone/timezone.dart' as tz;

export 'package:otzaria/tools/calendar/helpers/zmanim_time_format.dart';

part 'zmanim_registry.dart';

class ZmanimCalendarContext {
  final ComplexZmanimCalendar zmanimCalendar;
  final tz.Location tzLocation;

  const ZmanimCalendarContext({
    required this.zmanimCalendar,
    required this.tzLocation,
  });
}

ZmanimCalendarContext? buildZmanimCalendarContext(DateTime date, String city) {
  final cityData = getCityData(city);
  if (cityData == null) return null;

  return buildZmanimCalendarContextForCoordinates(
    date,
    name: city,
    latitude: (cityData['lat'] as num).toDouble(),
    longitude: (cityData['lng'] as num).toDouble(),
    elevation: (cityData['elevation'] as num).toDouble(),
    timeZoneId: cityData['timezone'] as String? ?? 'Asia/Jerusalem',
  );
}

/// בונה הקשר חישוב לקואורדינטות שרירותיות (מקום שאינו ברשימת הערים).
/// [timeZoneId] חייב להיות מזהה IANA חוקי (זורק אם לא).
ZmanimCalendarContext buildZmanimCalendarContextForCoordinates(
  DateTime date, {
  required double latitude,
  required double longitude,
  double elevation = 0,
  String timeZoneId = 'Asia/Jerusalem',
  String name = '',
}) {
  final location = GeoLocation();
  location.setLocationName(name);
  location.setLatitude(latitude: latitude);
  location.setLongitude(longitude: longitude);
  location.setElevation(elevation > 0 ? elevation : 0);

  final tzLocation = tz.getLocation(timeZoneId);
  final tzDateTime = tz.TZDateTime(
    tzLocation,
    date.year,
    date.month,
    date.day,
    date.hour,
    date.minute,
    date.second,
    date.millisecond,
    date.microsecond,
  );
  location.setDateTime(tzDateTime);

  return ZmanimCalendarContext(
    zmanimCalendar: ComplexZmanimCalendar.intGeoLocation(location),
    tzLocation: tzLocation,
  );
}

/// מחשב את כל הזמנים ההלכתיים הרלוונטיים ליום נתון ועיר נתונה, לפי
/// ה-[kZmanimRegistry]. הרישום הוא מקור-האמת היחיד — כל זמן מחושב פעם
/// אחת מתוך פונקציית החישוב שלו, ונשמר תחת מזהה ההגדרה.
/// [only] מגביל את החישוב למזהים אלה בלבד (כ-100 זמנים בחישוב מלא).
Map<String, String> calculateDailyTimes(
  DateTime date,
  String city, {
  Set<String>? only,
}) => _timeLabels(calculateDailyZmanim(date, city, only: only));

/// אותו חישוב של [calculateDailyTimes], עם הרגע המלא להתראות. חצות הלילה
/// נשאר בלילה שאחרי [date], גם כשבתצוגת השעון הוא כבר ביום האזרחי הבא.
Map<String, CalculatedZman> calculateDailyZmanim(
  DateTime date,
  String city, {
  Set<String>? only,
}) {
  final context = buildZmanimCalendarContext(date, city);
  if (context == null) return {};
  return _computeDailyZmanim(
    context: context,
    date: date,
    city: city,
    inIsrael: isCityInIsrael(city),
    only: only,
  );
}

/// זמני היום לקואורדינטות שרירותיות — מקום שאינו ברשימת הערים.
/// זמנים תלויי-עיר מחושבים עם ברירות מחדל: קידוש לבנה מושמט (אין נתוני
/// עיר) והדלקת נרות לפי ברירת המחדל (30 דק').
Map<String, String> calculateDailyTimesForCoordinates(
  DateTime date, {
  required double latitude,
  required double longitude,
  double elevation = 0,
  String timeZoneId = 'Asia/Jerusalem',
  bool inIsrael = false,
}) {
  final context = buildZmanimCalendarContextForCoordinates(
    date,
    latitude: latitude,
    longitude: longitude,
    elevation: elevation,
    timeZoneId: timeZoneId,
  );
  return _timeLabels(
    _computeDailyZmanim(
      context: context,
      date: date,
      city: '',
      inIsrael: inIsrael,
    ),
  );
}

Map<String, String> _timeLabels(Map<String, CalculatedZman> times) => {
  for (final entry in times.entries) entry.key: entry.value.label,
};

Map<String, CalculatedZman> _computeDailyZmanim({
  required ZmanimCalendarContext context,
  required DateTime date,
  required String city,
  required bool inIsrael,
  Set<String>? only,
}) {
  final zmanimCalendar = context.zmanimCalendar;
  final tzLocation = context.tzLocation;

  final jewishCalendar = JewishCalendar.fromDateTime(date);
  jewishCalendar.inIsrael = inIsrael;

  final ctx = ZmanComputeContext(
    cal: zmanimCalendar,
    jewishCalendar: jewishCalendar,
    city: city,
    date: date,
  );

  final times = <String, CalculatedZman>{};
  for (final def in kZmanimRegistry) {
    if (only != null && !only.contains(def.id)) continue;
    if (def.isRelevant != null && !def.isRelevant!(jewishCalendar)) continue;
    DateTime? dt;
    try {
      dt = def.compute(ctx);
    } catch (_) {
      dt = null; // חישובים מסוימים זורקים בתאריכים חריגים (קידוש לבנה)
    }
    if (dt != null) {
      if (def.showHebrewDate) {
        final label = formatKidushLevanaNight(
          dt,
          city,
          pushToTzais: def.moladPushToTzais,
        );
        if (label != null) {
          times[def.id] = CalculatedZman(label: label);
        }
      } else {
        times[def.id] = CalculatedZman(
          label: formatZmanTime(dt, tzLocation),
          instant: dt,
        );
      }
    }
  }

  // ספירת העומר מוצגת ככפתור ייעודי (לא ככרטיס זמן), ולכן מחושבת בנפרד.
  if ((only == null || only.contains('omerCounting')) &&
      jewishCalendar.getDayOfOmer() != -1) {
    final omer = zmanimCalendar.getTzais();
    if (omer != null) {
      times['omerCounting'] = CalculatedZman(
        label: formatZmanTime(omer, tzLocation),
        instant: omer,
      );
    }
  }

  return times;
}

/// מעצב זמן קידוש לבנה כתאריך עברי לילי בזמן המקומי של העיר, למשל
/// "ליל שני ט"ו לחודש 20:02".
///
/// [rawMolad] הוא הרגע הגולמי (מולד + ימים) כפי שמחזירה kosher_dart דרך
/// `JewishCalendar` — DateTime נאיבי בזמן ירושלים סטנדרטי (GMT+2 קבוע, ללא
/// שעון קיץ). הפונקציה:
///   1. ממירה אותו ל-instant מוחלט ולזמן המקומי של העיר (תיקון אזור הזמן —
///      אחרת כל הערים היו מקבלות אותה שעה).
///   2. דוחה אותו לזמן לילי אם הוא נופל ביום (קידוש לבנה אינו נאמר ביום):
///      ל[pushToTzais] true → צאת הכוכבים (תחילת הזמן), false → עלות השחר
///      (סוף הזמן).
///   3. קובעת את ליל-השבוע ויום-החודש העברי לפי השעה בפועל (קידום ליום העברי
///      הבא רק אם הרגע חל אחרי השקיעה).
///
/// מחזירה null אם נתוני העיר או זמני היום אינם זמינים.
String? formatKidushLevanaNight(
  DateTime rawMolad,
  String city, {
  required bool pushToTzais,
}) {
  final cityData = getCityData(city);
  if (cityData == null) return null;
  final tzId = cityData['timezone'] as String? ?? 'Asia/Jerusalem';
  final tzLocation = tz.getLocation(tzId);

  // הרגע מבוטא בזמן ירושלים סטנדרטי (GMT+2) — ממירים ל-instant ואז לזמן העיר.
  final rawInstant = DateTime.utc(
    rawMolad.year,
    rawMolad.month,
    rawMolad.day,
    rawMolad.hour,
    rawMolad.minute,
    rawMolad.second,
  ).subtract(const Duration(hours: 2));
  final localMoment = tz.TZDateTime.from(rawInstant, tzLocation);

  // בונים לוח זמנים ליום (האזרחי) שבו הרגע נופל בעיר, לחישוב עלות/צאת/שקיעה.
  final dayContext = buildZmanimCalendarContext(
    DateTime(localMoment.year, localMoment.month, localMoment.day),
    city,
  );
  final cal = dayContext?.zmanimCalendar;
  final alos = cal?.getAlosHashachar();
  final tzais = cal?.getTzais();
  final sunset = cal?.getSunset();

  tz.TZDateTime chosen = localMoment;
  tz.TZDateTime? sunsetLocal;
  if (alos != null && tzais != null && sunset != null) {
    final alosLocal = tz.TZDateTime.from(alos, tzLocation);
    final tzaisLocal = tz.TZDateTime.from(tzais, tzLocation);
    sunsetLocal = tz.TZDateTime.from(sunset, tzLocation);
    // אם הרגע נופל בשעות היום (בין עלות השחר לצאת הכוכבים) — דוחים אותו.
    if (rawInstant.isAfter(alosLocal.toUtc()) &&
        rawInstant.isBefore(tzaisLocal.toUtc())) {
      chosen = pushToTzais ? tzaisLocal : alosLocal;
    }
  }

  // הרגע שייך ליום העברי הבא רק אם הוא חל אחרי שקיעת אותו יום אזרחי.
  final isNight = sunsetLocal != null && chosen.isAfter(sunsetLocal);
  return formatHebrewNightLabel(chosen, advanceToNextDay: isNight);
}

// ===========================================================================
// פונקציות חישוב מותאמות (שאינן קריאה ישירה ל-kosher_dart)
// ===========================================================================

/// זמן הדלקת נרות — מספר הדקות לפני השקיעה משתנה לפי מנהג העיר.
DateTime? calculateCandleLightingTime(
  ComplexZmanimCalendar zmanimCalendar,
  String city,
) {
  final sunset = zmanimCalendar.getSunset();
  if (sunset == null) return null;
  final minutesBefore = getCandleLightingMinutes(city);
  return sunset.subtract(Duration(minutes: minutesBefore));
}

// ===========================================================================
// פונקציות עזר לרלוונטיות (תלות-יום) של זמנים
// ===========================================================================

bool _isErevPesach(JewishCalendar jc) =>
    jc.getYomTovIndex() == JewishCalendar.EREV_PESACH;

// ב-JewishCalendar הימים ממוספרים 1=ראשון..7=שבת, כך שיום שישי = 6.
bool _isErevShabbosOrYomTov(JewishCalendar jc) =>
    jc.getDayOfWeek() == 6 || (jc.isErevYomTov() && jc.getDayOfWeek() != 7);

bool _isMotzeiShabbos(JewishCalendar jc) =>
    jc.isAssurBemelacha() &&
    jc.getDayOfWeek() == 7 &&
    !jc.isTomorrowShabbosOrYomTov();

bool _isMotzeiYomTov(JewishCalendar jc) =>
    jc.isAssurBemelacha() &&
    jc.isYomTov() &&
    jc.getDayOfWeek() != 7 &&
    !jc.isTomorrowShabbosOrYomTov();

bool _isTaanisNotYomKippur(JewishCalendar jc) =>
    jc.isTaanis() && jc.getYomTovIndex() != JewishCalendar.YOM_KIPPUR;

// ===========================================================================
// רישום הזמנים המרכזי — מקור-האמת היחיד לחישוב, תצוגה והסבר.
// כל הגדרה היא זמן בודד (שורה נפרדת בטבלה + מתג). שתי הגדרות עם אותו
// pairId מוצגות יחד ככרטיס אחד בלוח (כותרת משותפת + תווית לכל ערך).
// הקטגוריות מסודרות לפי סדר הזמנים ביום.
// ===========================================================================

/// סט מזהי הזמנים המוצגים כברירת מחדל (לפני שהמשתמש משנה העדפות).
Set<String> get kDefaultEnabledZmanim => kZmanimRegistry
    .where((def) => def.defaultEnabled)
    .map((def) => def.id)
    .toSet();
