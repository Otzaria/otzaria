import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/book_version.dart';

/// 'נוסחאות נוספות' מתוך ספר פתוח פותח את המהדורה באותו מיקום — אלא אם אין
/// בה נוסח שם. מהדורה חלקית מכילה רק טווח שורות אחד של הספר.
void main() {
  // מגן אברהם, דפוס דיהרנפורט 1692 בספרייה v41: רק הקדמת בן המחבר, שורות 3–7
  // (מתחילה בשורה 0, כי שורות 0–2 הן כותרות), מתוך 7110 שורות (issue #7281).
  const dyhernfurth = BookVersionInfo(
    versionTitle: 'Dyhernfurth, 1692',
    heVersionTitle: 'דפוס דיהרנפורט, 1692',
    hasContent: true,
    startLine: 0,
    endLine: 7,
  );

  // חובות הלבבות, דפוס אמשטרדם 1768: רק ההוספות שבסוף הספר (issue #6976).
  const amsterdam = BookVersionInfo(
    versionTitle: 'Amsterdam, 1768',
    hasContent: true,
    startLine: 2432,
    endLine: 2472,
  );

  test('אחרי סוף נוסח המהדורה — נפתחת בתחילת הנוסח ולא על שורות ריקות', () {
    expect(dyhernfurth.lineToOpenAt(500), 0);
    expect(dyhernfurth.lineToOpenAt(8), 0);
  });

  test('בתוך טווח הנוסח — נפתחת באותו מיקום', () {
    expect(dyhernfurth.lineToOpenAt(5), 5);
    expect(dyhernfurth.lineToOpenAt(7), 7);
    expect(amsterdam.lineToOpenAt(2450), 2450);
  });

  test('לפני תחילת נוסח המהדורה — נפתחת בתחילתו (#6976)', () {
    expect(amsterdam.lineToOpenAt(100), 2432);
  });

  test('בלי סוף ידוע (מאגר ישן) — רק תחילת הנוסח נבדקת', () {
    const full = BookVersionInfo(versionTitle: 'Full', hasContent: true);
    expect(full.lineToOpenAt(6000), 6000);
  });
}
