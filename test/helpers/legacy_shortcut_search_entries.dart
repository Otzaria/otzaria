/// הכותרות ומילות המפתח של פריטי החיפוש שהיו במסך הקיצורים הקודם. כל אחת
/// מהן צריכה להמשיך למצוא את הפעולה שלה.
const List<({String target, String title, List<String> keywords})>
legacyShortcutSearchEntries = [
  (
    target: 'key-shortcut-open-library-browser',
    title: 'קיצור לספרייה',
    keywords: ['ספרייה', 'ctrl+l', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-library-home',
    title: 'קיצור לבית הספרייה',
    keywords: ['בית', 'ספרייה', 'שורש', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-go-to-pdf-page',
    title: 'קיצור לעבור לעמוד (PDF)',
    keywords: ['עמוד', 'דף', 'מספר', 'pdf', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-find-ref',
    title: 'קיצור לאיתור',
    keywords: ['איתור', 'ctrl+o', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-reading-screen',
    title: 'קיצור לעיון',
    keywords: ['עיון', 'ctrl+r', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-new-search',
    title: 'קיצור לחיפוש חדש בכל הספרים',
    keywords: ['חיפוש', 'ctrl+shift+f', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-advanced-search',
    title: 'קיצור לחיפוש מתקדם',
    keywords: ['חיפוש', 'מתקדם', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-app-report',
    title: 'קיצור לדיווח על תקלה',
    keywords: ['דיווח', 'תקלה', 'באג', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-settings',
    title: 'קיצור להגדרות',
    keywords: ['הגדרות', 'ctrl+comma', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-shortcuts-list',
    title: 'קיצור לרשימת קיצורי המקשים',
    keywords: ['קיצורים', 'רשימה', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-more',
    title: 'קיצור לכלים',
    keywords: ['כלים', 'ctrl+m', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-bookmarks',
    title: 'קיצור לסימניות',
    keywords: ['סימניות', 'ctrl+shift+b', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-history',
    title: 'קיצור להיסטוריה',
    keywords: ['היסטוריה', 'ctrl+h', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-switch-workspace',
    title: 'קיצור להחלף שולחן עבודה',
    keywords: ['שולחן עבודה', 'workspace', 'ctrl+k', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-search-current-window',
    title: 'קיצור לחיפוש בספר הפתוח',
    keywords: ['חיפוש', 'בספר', 'ctrl+f', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-print',
    title: 'קיצור להדפסה',
    keywords: ['הדפסה', 'ctrl+p', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-add-bookmark',
    title: 'קיצור להוסף סימניה',
    keywords: ['סימניה', 'הוסף סימניה', 'ctrl+b', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-save-group-bookmark',
    title: 'קיצור לשמירת סימניה מרוכזת',
    keywords: ['סימניה מרוכזת', 'סימניות', 'ספרים פתוחים', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-add-note',
    title: 'קיצור להוספת הערה',
    keywords: ['הערה', 'אישית', 'ctrl+n', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-toggle-autoscroll',
    title: 'קיצור לגלילה אוטומטית',
    keywords: ['גלילה', 'אוטומטית', 'משטח מגע', 'alt+s', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-close-tab',
    title: 'קיצור לסגור ספר נוכחי',
    keywords: ['סגור ספר', 'ctrl+w', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-close-all-tabs',
    title: 'קיצור לסגור כל הספרים',
    keywords: ['סגור הכל', 'ctrl+shift+w', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-last-viewed-tab',
    title: 'קיצור לחזרה לכרטיסייה האחרונה שנצפתה',
    keywords: ['חזרה', 'כרטיסייה קודמת', 'טאב אחרון', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-restore-closed-tab',
    title: 'קיצור לפתיחת כרטיסייה אחרונה שנסגרה',
    keywords: ['שחזור', 'כרטיסייה', 'ctrl+shift+t', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-toggle-nav-pane',
    title: 'קיצור לפתח/סגור חלונית ניווט',
    keywords: ['ניווט', 'חלונית', 'ctrl+shift+l', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-toggle-commentators-pane',
    title: 'קיצור לפתח/סגור חלונית מפרשים',
    keywords: ['מפרשים', 'חלונית', 'ctrl+shift+c', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-commentators-tab',
    title: 'קיצור לפתיחת כרטיסיית מפרשים',
    keywords: ['מפרשים', 'כרטיסייה', 'טאב', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-toggle-all-commentaries',
    title: 'קיצור להרחבת/כיווץ כל המפרשים',
    keywords: ['מפרשים', 'הרחב', 'כווץ', 'פתח הכל', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-toggle-pdf-view',
    title: 'קיצור להחלפת מצב תצוגה PDF/טקסט',
    keywords: ['PDF', 'טקסט', 'תצוגה', 'מקלדת', 'ctrl+shift+p'],
  ),
  (
    target: 'key-shortcut-prev-toc',
    title: 'קיצור לדף/פרק הקודם',
    keywords: ['דף', 'פרק', 'ניווט', 'קודם', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-next-toc',
    title: 'קיצור לדף/פרק הבא',
    keywords: ['דף', 'פרק', 'ניווט', 'הבא', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-prev-segment',
    title: 'קיצור לקטע הקודם',
    keywords: ['קטע', 'ניווט', 'קודם', 'גלילה', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-next-segment',
    title: 'קיצור לקטע הבא',
    keywords: ['קטע', 'ניווט', 'הבא', 'גלילה', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-prev-toc-reader',
    title: 'קיצור לדף/פרק הקודם באזור הקריאה',
    keywords: ['דף', 'פרק', 'ניווט', 'קודם', 'חץ', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-next-toc-reader',
    title: 'קיצור לדף/פרק הבא באזור הקריאה',
    keywords: ['דף', 'פרק', 'ניווט', 'הבא', 'חץ', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-prev-segment-reader',
    title: 'קיצור לקטע הקודם באזור הקריאה',
    keywords: ['קטע', 'ניווט', 'קודם', 'חץ', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-next-segment-reader',
    title: 'קיצור לקטע הבא באזור הקריאה',
    keywords: ['קטע', 'ניווט', 'הבא', 'חץ', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-calendar-toggle-times',
    title: 'קיצור לפתיחה/סגירה זמני היום בלוח שנה',
    keywords: ['לוח שנה', 'זמנים', 'זמני היום', 'מקלדת', 'ctrl+t'],
  ),
  (
    target: 'key-shortcut-calendar-toggle-events',
    title: 'קיצור לפתיחה/סגירה אירועים בלוח שנה',
    keywords: ['לוח שנה', 'אירועים', 'מקלדת', 'ctrl+e'],
  ),
  (
    target: 'key-shortcut-calendar-today',
    title: 'קיצור למעבר להיום בלוח שנה',
    keywords: ['לוח שנה', 'היום', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-calendar-create-event',
    title: 'קיצור ליצירת אירוע בלוח שנה',
    keywords: ['לוח שנה', 'אירוע', 'יצירה', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-calendar-toggle-view',
    title: 'קיצור למעבר בין תצוגות לוח שנה',
    keywords: ['לוח שנה', 'תצוגה', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-shamor-zachor-cycle-filter',
    title: 'קיצור למעבר בין סינונים בשמור וזכור',
    keywords: ['שמור וזכור', 'סינון', 'מקלדת', 'ctrl+s'],
  ),
  (
    target: 'key-shortcut-open-tool-calendar',
    title: 'קיצור לפתיחת לוח שנה',
    keywords: ['לוח שנה', 'כלים', 'פתיחה', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-tool-shamor-zachor',
    title: 'קיצור לפתיחת שמור וזכור',
    keywords: ['שמור וזכור', 'כלים', 'פתיחה', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-tool-measurements',
    title: 'קיצור לפתיחת מדות ושיעורים',
    keywords: ['מדות', 'שיעורים', 'כלים', 'פתיחה', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-tool-notes',
    title: 'קיצור לפתיחת הערות אישיות',
    keywords: ['הערות', 'אישיות', 'כלים', 'פתיחה', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-tool-gematria',
    title: 'קיצור לפתיחת גימטריה',
    keywords: ['גימטריה', 'כלים', 'פתיחה', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-tool-aramaic-dictionary',
    title: 'קיצור לפתיחת מילון ארמי-עברי',
    keywords: ['מילון', 'ארמי', 'עברי', 'כלים', 'פתיחה', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-open-tool-acronyms-dictionary',
    title: 'קיצור לפתיחת ראשי תיבות',
    keywords: ['ראשי תיבות', 'מילון', 'כלים', 'פתיחה', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-copy-book-link',
    title: 'קיצור להעתקת קישור ישיר לספר',
    keywords: ['קישור', 'העתק', 'ספר', 'deep link', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-zoom-in',
    title: 'הגדלת הטקסט / התצוגה',
    keywords: ['זום', 'הגדלה', 'הקטנה', 'גופן', 'pdf', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-zoom-out',
    title: 'הקטנת הטקסט / התצוגה',
    keywords: ['זום', 'הגדלה', 'הקטנה', 'גופן', 'pdf', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-zoom-reset',
    title: 'איפוס גודל הטקסט / התצוגה',
    keywords: ['זום', 'הגדלה', 'הקטנה', 'גופן', 'pdf', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-copy-section-link',
    title: 'קיצור להעתקת קישור למקטע / לעמוד',
    keywords: ['קישור', 'העתק', 'מקטע', 'עמוד', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-copy-section-mark-link',
    title: 'קיצור להעתקת קישור עם הדגשת המקטע',
    keywords: ['קישור', 'העתק', 'הדגשה', 'מקטע', 'מקלדת'],
  ),
  (
    target: 'key-shortcut-copy-text-mark-link',
    title: 'קיצור להעתקת קישור עם הדגשת הטקסט',
    keywords: ['קישור', 'העתק', 'הדגשה', 'טקסט', 'מקלדת'],
  ),
  (target: 'fixed:next-tab', title: 'קיצורים קבועים', keywords: ['ctrl+tab']),
  (
    target: 'fixed:tab-by-position',
    title: 'קיצורים קבועים',
    keywords: ['ctrl+1'],
  ),
  (target: 'fixed:last-tab', title: 'קיצורים קבועים', keywords: ['ctrl+9']),
  (target: 'fixed:next-heading', title: 'קיצורים קבועים', keywords: ['alt+1']),
  (target: 'fixed:fullscreen', title: 'קיצורים קבועים', keywords: ['f11']),
  (target: 'fixed:next-tab', title: 'קיצורים קבועים', keywords: ['כרטיסייה']),
  (target: 'fixed:next-heading', title: 'קיצורים קבועים', keywords: ['כותרת']),
  (target: 'fixed:next-tab', title: 'קיצורים קבועים', keywords: ['מקלדת']),
];
