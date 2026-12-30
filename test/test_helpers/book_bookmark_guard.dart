// החלטת מתחזקים ב-PR #8022 (issue #7985): סימניית הספר, שנפתחת במקום הקריאה
// האחרון, נוספת רק מ"סימניות בספר זה" ולעולם לא מתפריט הקליק הימני. הבדיקות
// שמשתמשות בעזר הזה נכשלות אם היא מופיעה בתפריט; זה מכוון. מי שרוצה להעביר
// אותה למקום אחר צריך החלטה חדשה של המתחזקים.

/// התווית של כפתור סימניית הספר ב"סימניות בספר זה".
const kBookBookmarkLabel = 'הוסף סימניה לספר (פתיחה במקום האחרון)';

/// השורות בתיאור תפריט (describeContextMenu, כולל תתי-תפריטים ורמזי כלי)
/// שמציעות סימניה לספר כולו או פתיחה במקום האחרון.
List<String> bookBookmarkMenuLines(List<String> describedMenu) => [
  for (final line in describedMenu)
    if (line.contains(kBookBookmarkLabel) ||
        line.contains('סימניה לספר') ||
        line.contains('סימנייה לספר') ||
        line.contains('מקום האחרון') ||
        line.contains('מקום הקריאה האחרון'))
      line,
];
