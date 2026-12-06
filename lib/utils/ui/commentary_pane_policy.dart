/// קובע אם פאנל המפרשים צריך להיפתח אוטומטית בפתיחת ספר.
///
/// [settingEnabled] - הגדרת "פתיחת פאנל המפרשים בפתיחת ספר".
/// [isSupportedMode] - האם המצב תומך בפאנל צד: ב-PDF תמיד true; בטקסט רק
///   במצב "מפרשים בצד" (showSplitView). במצב "מפרשים מתחת"/"צורת הדף" → false.
/// [selectedCommentators] - המפרשים הנבחרים (ברירת מחדל או בחירה פר-ספר).
/// [availableCommentators] - המפרשים שיש באמת לספר הזה; null כל עוד הרשימה
///   לא נטענה. פותחים רק כשאחד הנבחרים נמצא בה (issue #6650), כך שספר בלי
///   מפרשים, או שאף נבחר אינו זמין בו, לא פותח חלונית ריקה.
/// [alreadyAutoOpened] - הפאנל כבר נפתח אוטומטית בטעינה זו (פתיחה פעם אחת בלבד,
///   כדי לא להיאבק עם סגירה ידנית של המשתמש).
/// [paneAlreadyOpen] - הפאנל כבר פתוח (למשל על "קישורים"/"הערות"). במצב כזה
///   לא פותחים אוטומטית, כדי לא לדרוס את הטאב שהמשתמש כבר רואה.
bool shouldAutoOpenCommentaryPane({
  required bool settingEnabled,
  required bool isSupportedMode,
  required Iterable<String> selectedCommentators,
  required Iterable<String>? availableCommentators,
  required bool alreadyAutoOpened,
  required bool paneAlreadyOpen,
}) {
  if (alreadyAutoOpened) return false;
  if (paneAlreadyOpen) return false;
  if (!settingEnabled) return false;
  if (!isSupportedMode) return false;
  if (availableCommentators == null) return false;
  return selectedCommentators.any(availableCommentators.contains);
}
