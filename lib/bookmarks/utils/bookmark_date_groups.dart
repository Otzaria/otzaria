import 'package:otzaria/utils/calendar_days.dart';

/// קיבוץ של סימניות והיסטוריה לפי תאריך. השבוע מתחיל ביום ראשון (מנהג ישראלי).
/// הגבולות נשמרים כל עוד היום והיסטי אזור הזמן שלהם לא השתנו.
class BookmarkDateGroups {
  BookmarkDateGroups({this.periodCount = 7});

  /// כמה תקופות מוצגות, מ"היום" והלאה. כל השאר — "ישן יותר".
  final int periodCount;

  static const _keys = [
    '1_today',
    '2_yesterday',
    '3_this_week',
    '4_last_week',
    '5_this_month',
    '6_prev_month',
    '7_this_year',
  ];

  static const _labels = {
    '1_today': 'היום',
    '2_yesterday': 'אתמול',
    '3_this_week': 'השבוע',
    '4_last_week': 'שבוע שעבר',
    '5_this_month': 'החודש',
    '6_prev_month': 'חודש קודם',
    '7_this_year': 'השנה',
    '8_older': 'ישן יותר',
  };

  List<DateTime> _starts = const [];
  List<Duration> _offsets = const [];

  /// תחילת כל תקופה ב-[_keys], מהחדשה לישנה.
  List<DateTime> periodStarts(DateTime now) {
    if (_starts.isNotEmpty) {
      final today = _starts.first;
      if (today.year == now.year &&
          today.month == now.month &&
          today.day == now.day &&
          _offsetsUnchanged()) {
        return _starts;
      }
    }
    final today = DateTime(now.year, now.month, now.day);
    // ראשון=weekday 7 → 7%7=0, שני=1, ..., שבת=6
    final startOfThisWeek = addCalendarDays(today, -(today.weekday % 7));
    _starts = [
      today,
      addCalendarDays(today, -1),
      startOfThisWeek,
      addCalendarDays(startOfThisWeek, -7),
      DateTime(now.year, now.month, 1),
      now.month == 1
          ? DateTime(now.year - 1, 12, 1)
          : DateTime(now.year, now.month - 1, 1),
      DateTime(now.year, 1, 1),
    ];
    _offsets = [for (final start in _starts) start.timeZoneOffset];
    return _starts;
  }

  bool _offsetsUnchanged() {
    // ההיסט ב-DateTime ישן מחושב מחדש; גם גבול היסטורי יכול לשנות היסט לבדו.
    for (var i = 0; i < _starts.length; i++) {
      if (_starts[i].timeZoneOffset != _offsets[i]) return false;
    }
    return true;
  }

  String keyFor(DateTime? date, {DateTime? now}) {
    if (date == null) return '8_older';
    final starts = periodStarts(now ?? DateTime.now());
    final d = DateTime(date.year, date.month, date.day);
    for (var i = 0; i < periodCount; i++) {
      if (!d.isBefore(starts[i])) return _keys[i];
    }
    return '8_older';
  }

  String labelFor(DateTime? date, {DateTime? now}) =>
      _labels[keyFor(date, now: now)]!;
}
