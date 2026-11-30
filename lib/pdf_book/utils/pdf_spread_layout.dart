/// עוזרים טהורים לחישוב טווח עמודי ספירייד בתצוגת PDF.
library;

import 'dart:math';
import 'dart:ui';

/// העמוד הראשון (1-מבוסס) של השורה — עמוד או כפולה — שקצה החלון העליון נופל בה.
/// null אם אין עמודים. נקרא בכל פריים, ולכן החיפוש בינארי על ראשי העמודים.
int? pdfTopmostVisiblePage(Rect visibleRect, List<Rect> pageRects) {
  if (pageRects.isEmpty) return null;
  final top = visibleRect.top + 0.5;
  var low = 0, high = pageRects.length;
  while (low < high) {
    final mid = (low + high) >> 1;
    if (pageRects[mid].top <= top) {
      low = mid + 1;
    } else {
      high = mid;
    }
  }
  if (low == 0) return 1;
  // השורה (עמוד או כפולה) שראשה מעל קצה החלון. גובה השורה הוא של העמוד
  // הגבוה בה, כי בכפולה התחתית של כל עמוד שונה.
  final rowTop = pageRects[low - 1].top;
  var first = low - 1;
  var rowBottom = pageRects[first].bottom;
  while (first > 0 && pageRects[first - 1].top == rowTop) {
    first--;
    rowBottom = max(rowBottom, pageRects[first].bottom);
  }
  if (rowBottom > top) return first + 1;
  return low < pageRects.length ? low + 1 : pageRects.length;
}

/// העמוד בעל השטח הנראה הגדול ביותר; בשוויון נשארים בעמוד הנוכחי.
/// עיגון לראש דף נשמר גם כשהדף קצר מהחלון.
int? pdfDominantVisiblePage(
  Rect visibleRect,
  List<Rect> pageRects, {
  int? currentPage,
}) {
  final first = pdfTopmostVisiblePage(visibleRect, pageRects);
  if (first == null) return null;
  if (pageRects[first - 1].top >= visibleRect.top - 0.5) return first;
  var best = first;
  var bestArea = 0.0;
  for (
    var i = first - 1;
    i < pageRects.length && pageRects[i].top < visibleRect.bottom;
    i++
  ) {
    final visible = pageRects[i].intersect(visibleRect);
    if (visible.isEmpty) continue;
    final area = visible.width * visible.height;
    if (area > bestArea || (area == bestArea && i + 1 == currentPage)) {
      best = i + 1;
      bestArea = area;
    }
  }
  return best;
}

/// מחזיר את עמוד ההתחלה של הספירייד שמכיל את [pageNumber].
/// עם [coverPage] — עמוד 1 עומד לבדו והזוגות הם (2,3), (4,5);
/// בלעדיו הזוגות מתחילים מהעמוד הראשון — (1,2), (3,4).
int pdfSpreadStartPage(int pageNumber, {bool coverPage = true}) {
  if (pageNumber <= 1) return 1;
  if (coverPage) return pageNumber.isEven ? pageNumber : pageNumber - 1;
  return pageNumber.isOdd ? pageNumber : pageNumber - 1;
}

/// מחזיר את טווח עמודי הספירייד עבור עמוד נתון:
/// [startPage] (כולל) ו-[endPageExclusive] (לא כולל).
///
/// בתצוגה רגילה ([bookView] = false) — תמיד עמוד אחד.
/// בתצוגת ספר ([bookView] = true) — שני עמודים, למעט עמוד 1 העומד לבדו
/// כש-[coverPage] פעיל.
///
/// כש-[totalPages] מסופק, [endPageExclusive] מוגבל ל-[totalPages] + 1 —
/// כך שספירייד אחרון במסמך עם מספר עמודים זוגי לא יפנה לעמוד שאינו קיים.
({int startPage, int endPageExclusive}) pdfSpreadPageRange(
  int pageNumber, {
  required bool bookView,
  bool coverPage = true,
  int? totalPages,
}) {
  final int startPage;
  final int rawEnd;
  if (!bookView) {
    startPage = pageNumber;
    rawEnd = pageNumber + 1;
  } else {
    startPage = pdfSpreadStartPage(pageNumber, coverPage: coverPage);
    rawEnd = coverPage && startPage == 1 ? 2 : startPage + 2;
  }
  if (totalPages == null) {
    return (startPage: startPage, endPageExclusive: rawEnd);
  }
  final maxExclusive = totalPages + 1;
  final endExclusive = rawEnd > maxExclusive ? maxExclusive : rawEnd;
  return (startPage: startPage, endPageExclusive: endExclusive);
}

/// ממיר גבולות טווח PDF לטווח שורות; [endPageExclusive] הוא העמוד הראשון
/// שאחרי הטווח, ולכן בספירייד 200–201 נפתר גם גבול עמוד 202.
Future<({int start, int? end})?> pdfTextLineRangeForPageRange({
  required int startPage,
  required int endPageExclusive,
  required Future<int?> Function(int pageNumber) resolveTextIndex,
  bool Function()? isActive,
}) async {
  final startIndex = await resolveTextIndex(startPage);
  if (startIndex == null) return null;
  if (isActive != null && !isActive()) {
    return (start: startIndex + 1, end: null);
  }
  final endIndex = await resolveTextIndex(endPageExclusive);
  return (start: startIndex + 1, end: endIndex);
}

/// עמוד היעד של דפדוף קדימה בתצוגת ספר: העמוד הראשון (הימני) של הזוג הבא.
/// אחרי הכריכה (עמוד 1) הזוג הבא מתחיל בעמוד 2. מחזיר null כשאין זוג הבא.
int? pdfNextSpreadFocusPage(
  int currentPage,
  int totalPages, {
  bool coverPage = true,
}) {
  final spreadStart = pdfSpreadStartPage(currentPage, coverPage: coverPage);
  final next = coverPage && spreadStart == 1 ? 2 : spreadStart + 2;
  return next > totalPages ? null : next;
}

/// עמוד היעד של דפדוף אחורה בתצוגת ספר: העמוד השני (השמאלי) של הזוג הקודם —
/// העמוד האחרון שנקרא לפני הזוג הנוכחי. מחזיר null כשאין זוג קודם.
int? pdfPreviousSpreadFocusPage(int currentPage, {bool coverPage = true}) {
  final spreadStart = pdfSpreadStartPage(currentPage, coverPage: coverPage);
  return spreadStart <= 1 ? null : spreadStart - 1;
}

/// המפריד בין שתי כותרות הספירייד בכותרת תצוגה משולבת.
const String kSpreadTitleSeparator = ' — ';

/// משלב שתי כותרות לכותרת תצוגה אחת.
/// אם אחת ריקה — מחזיר את השנייה. אם הן זהות — מחזיר אחת.
/// אחרת — משלב עם מקף ארוך.
String pdfCombineSpreadTitles(String first, String second) {
  if (first.isEmpty) return second;
  if (second.isEmpty || second == first) return first;
  return '$first$kSpreadTitleSeparator$second';
}

/// מפצל כותרת תצוגה משולבת (מ-[pdfCombineSpreadTitles]) לשני חלקיה, כשכל אחד
/// מהם כותרת הקיימת ב-[known]. עובר על כל מופעי המפריד ובוחר את הפיצול הראשון
/// ששני חלקיו מוכרים — כך כותרת ראשונה שמכילה בעצמה מקף ארוך לא מתפצלת במקום
/// הלא נכון. מחזיר null אם אין פיצול תקף (כותרת עמוד יחיד או לא מוכרת).
({String first, String second})? pdfSplitSpreadTitleByKnown(
  String combined,
  Set<String> known,
) {
  var idx = combined.indexOf(kSpreadTitleSeparator);
  while (idx >= 0) {
    final first = combined.substring(0, idx);
    final second = combined.substring(idx + kSpreadTitleSeparator.length);
    if (known.contains(first) && known.contains(second)) {
      return (first: first, second: second);
    }
    idx = combined.indexOf(kSpreadTitleSeparator, idx + 1);
  }
  return null;
}

/// מרכז-Y של יעד הניווט בתצוגת ספר: משמר את מיקום הגלילה היחסי בתוך הזוג
/// (0 = ראש, 1 = תחתית) במעבר בין זוגות.
///
/// מקור יחיד — הן הניווט בפועל והן הצילום המורכב מראש חייבים אותו ערך, אחרת
/// מוצג הבדל בין האנימציה לתצוגה החיה בסיומה.
double spreadTargetCenterY({
  required Rect currentSpreadRect,
  required Rect newSpreadRect,
  required Rect visibleRect,
}) {
  final visibleHeight = min(visibleRect.height, currentSpreadRect.height);
  final currentScrollableExtent = max(
    currentSpreadRect.height - visibleHeight,
    0.0,
  );

  var relativeScroll = 0.0;
  if (currentScrollableExtent > 0) {
    final currentScrollTop = (visibleRect.top - currentSpreadRect.top).clamp(
      0.0,
      currentScrollableExtent,
    );
    relativeScroll = currentScrollTop / currentScrollableExtent;
  }

  final newScrollableExtent = max(newSpreadRect.height - visibleHeight, 0.0);
  return newSpreadRect.top +
      relativeScroll * newScrollableExtent +
      visibleHeight / 2;
}
