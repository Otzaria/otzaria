import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_action.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// מקור הנתונים היחיד של מסך הקיצורים: לאיזה נושא שייכת כל פעולה, האייקון,
/// ההסבר ומילות החיפוש. כל מפתח בסיסי ב-[ShortcutValidator] מופיע כאן פעם אחת.
abstract final class ShortcutCatalog {
  static const String _fixedTitle = 'קיצורים קבועים, אי אפשר לשנות';

  static const List<ShortcutTopic> topics = [
    ShortcutTopic(
      id: 'move',
      title: 'דפים, פרקים וקטעים',
      hint: 'מעבר לדף, לפרק או לקטע הבא והקודם',
      icon: FluentIcons.book_open_24_regular,
      sections: [
        ShortcutSection(
          title: 'מכל מקום בספר',
          actions: [
            ShortcutAction(
              'key-shortcut-next-toc',
              FluentIcons.chevron_double_right_20_regular,
              keywords: ['עמוד', 'לדפדף', 'כותרת', 'ניווט'],
            ),
            ShortcutAction(
              'key-shortcut-prev-toc',
              FluentIcons.chevron_double_left_20_regular,
              keywords: ['עמוד', 'לדפדף', 'כותרת', 'ניווט'],
            ),
            ShortcutAction(
              'key-shortcut-next-segment',
              FluentIcons.arrow_down_24_regular,
              keywords: ['פסקה', 'גלילה', 'ניווט'],
            ),
            ShortcutAction(
              'key-shortcut-prev-segment',
              FluentIcons.arrow_up_24_regular,
              keywords: ['פסקה', 'גלילה', 'ניווט'],
            ),
          ],
        ),
        ShortcutSection(
          title: 'רק באזור הקריאה',
          actions: [
            ShortcutAction(
              ShortcutValidator.nextTocReaderKey,
              FluentIcons.chevron_double_right_20_regular,
              keywords: [
                'מעבר לכותרת הבאה כשהספר בפוקוס',
                'עמוד',
                'לדפדף',
                'חץ',
                'ניווט',
                'דף/פרק הבא באזור הקריאה',
              ],
            ),
            ShortcutAction(
              ShortcutValidator.prevTocReaderKey,
              FluentIcons.chevron_double_left_20_regular,
              keywords: [
                'מעבר לכותרת הקודמת כשהספר בפוקוס',
                'עמוד',
                'לדפדף',
                'חץ',
                'ניווט',
                'דף/פרק הקודם באזור הקריאה',
              ],
            ),
            ShortcutAction(
              ShortcutValidator.nextSegmentReaderKey,
              FluentIcons.arrow_down_24_regular,
              keywords: [
                'מעבר לקטע הבא כשהספר בפוקוס',
                'פסקה',
                'חץ',
                'ניווט',
                'קטע הבא באזור הקריאה',
              ],
            ),
            ShortcutAction(
              ShortcutValidator.prevSegmentReaderKey,
              FluentIcons.arrow_up_24_regular,
              keywords: [
                'מעבר לקטע הקודם כשהספר בפוקוס',
                'פסקה',
                'חץ',
                'ניווט',
                'קטע הקודם באזור הקריאה',
              ],
            ),
          ],
        ),
        ShortcutSection(
          title: _fixedTitle,
          fixed: [
            FixedShortcut(
              id: 'fixed:next-heading',
              label: 'הכותרת העליונה הבאה',
              icon: FluentIcons.text_header_1_24_regular,
              note: 'פועל רק כשספר פתוח',
              keysLabel: 'ALT + 1',
              combos: {'alt+1'},
            ),
            FixedShortcut(
              id: 'fixed:prev-heading',
              label: 'הכותרת העליונה הקודמת',
              icon: FluentIcons.text_header_1_24_regular,
              note: 'פועל רק כשספר פתוח',
              keysLabel: 'ALT + SHIFT + 1',
              combos: {'shift+alt+1'},
            ),
          ],
        ),
      ],
    ),
    ShortcutTopic(
      id: 'place',
      title: 'קפיצה וגלילה',
      hint: 'עמוד לפי מספר, חזרה למיקום קודם, גלילה אוטומטית',
      icon: FluentIcons.document_page_number_24_regular,
      sections: [
        ShortcutSection(
          actions: [
            ShortcutAction(
              ShortcutValidator.goToPdfPageKey,
              FluentIcons.document_page_number_24_regular,
              keywords: ['לקפוץ', 'דף', 'מספר'],
            ),
            ShortcutAction(
              ShortcutValidator.previousPdfLocationKey,
              FluentIcons.arrow_left_24_regular,
              keywords: ['אחורה', 'לחזור'],
            ),
            ShortcutAction(
              ShortcutValidator.nextPdfLocationKey,
              FluentIcons.arrow_right_24_regular,
            ),
            ShortcutAction(
              ShortcutValidator.toggleAutoScrollKey,
              FluentIcons.arrow_autofit_height_24_regular,
              subtitle: 'מתחיל מהמיקום של הסמן; הזזת הסמן קובעת כיוון ומהירות',
              keywords: ['גלילה אוטומטית בלי גלגלת, גם במשטח מגע'],
            ),
          ],
        ),
      ],
    ),
    ShortcutTopic(
      id: 'display',
      title: 'גודל ותצוגה',
      hint: 'הגדלה והקטנה, PDF או טקסט, מסך מלא',
      icon: FluentIcons.zoom_in_24_regular,
      sections: [
        ShortcutSection(
          actions: [
            ShortcutAction(
              ShortcutValidator.zoomInKey,
              FluentIcons.zoom_in_24_regular,
              keywords: [
                'זום',
                'להגדיל',
                'אותיות',
                'גופן',
                'גדול',
                'הגדלה',
                'הקטנה',
                'pdf',
                'zoom',
              ],
            ),
            ShortcutAction(
              ShortcutValidator.zoomOutKey,
              FluentIcons.zoom_out_24_regular,
              keywords: [
                'זום',
                'להקטין',
                'אותיות',
                'גופן',
                'קטן',
                'הגדלה',
                'הקטנה',
                'pdf',
                'zoom',
              ],
            ),
            ShortcutAction(
              ShortcutValidator.zoomResetKey,
              FluentIcons.arrow_reset_24_regular,
              keywords: [
                'זום',
                'אותיות',
                'גופן',
                'רגיל',
                'הגדלה',
                'הקטנה',
                'pdf',
                'zoom',
              ],
            ),
            ShortcutAction(
              ShortcutValidator.fitPdfViewKey,
              FluentIcons.page_fit_24_regular,
              keywords: ['זום', 'רוחב', 'zoom', 'התאמה'],
            ),
            ShortcutAction(
              ShortcutValidator.togglePdfViewKey,
              OtzariaIcons.book_pdf_24_regular,
              keywords: [
                'להחליף',
                'מהדורה',
                'החלפת מצב תצוגה PDF/טקסט',
                'החלפה',
              ],
            ),
          ],
        ),
        ShortcutSection(
          title: _fixedTitle,
          fixed: [
            FixedShortcut(
              id: 'fixed:fullscreen',
              label: 'מסך מלא',
              icon: FluentIcons.full_screen_maximize_24_regular,
              keysLabel: 'F11',
              combos: {'f11'},
              keywords: ['מעבר בין כרטיסיות ומסך מלא'],
            ),
            FixedShortcut(
              id: 'fixed:exit-fullscreen',
              label: 'יציאה ממסך מלא',
              icon: FluentIcons.full_screen_minimize_24_regular,
              keysLabel: 'ESC',
              combos: {'escape'},
            ),
            FixedShortcut(
              id: 'fixed:fullscreen-toolbar',
              label: 'הסתרת סרגל הכלים במסך מלא',
              icon: FluentIcons.panel_top_contract_20_regular,
              keysLabel: 'F9',
              combos: {'f9'},
              rule: FixedShortcutRule.yields,
            ),
          ],
        ),
      ],
    ),
    ShortcutTopic(
      id: 'panes',
      title: 'מפרשים וחלוניות',
      hint: 'פתיחה וסגירה של המפרשים ושל חלונית הניווט',
      icon: FluentIcons.panel_right_24_regular,
      sections: [
        ShortcutSection(
          actions: [
            ShortcutAction(
              'key-shortcut-toggle-commentators-pane',
              FluentIcons.panel_right_24_regular,
              keywords: ['רשי', 'תוספות', 'פירוש', 'פתיחה', 'סגירה'],
            ),
            ShortcutAction(
              'key-shortcut-open-commentators-tab',
              FluentIcons.open_24_regular,
              keywords: [
                'רשי',
                'תוספות',
                'פירוש',
                'טאב',
                'כרטיסייה',
                'פתיחת כרטיסיית מפרשים',
                'פתיחה',
              ],
            ),
            ShortcutAction(
              ShortcutValidator.toggleAllCommentariesKey,
              FluentIcons.arrow_expand_all_24_regular,
              keywords: [
                'פירוש',
                'פתח הכל',
                'לפתוח',
                'לסגור',
                'הרחבת/כיווץ כל המפרשים',
                'פתיחה',
                'סגירה',
                'הרחבה',
                'כיווץ',
              ],
            ),
            ShortcutAction(
              'key-shortcut-toggle-nav-pane',
              FluentIcons.panel_left_24_regular,
              keywords: ['תוכן עניינים', 'סרגל צד', 'פתיחה', 'סגירה'],
            ),
          ],
        ),
      ],
    ),
    ShortcutTopic(
      id: 'search',
      title: 'חיפוש ואיתור',
      hint: 'חיפוש בספר ובכל הספרים, איתור, התוצאה הבאה',
      icon: OtzariaIcons.search_24_regular,
      sections: [
        ShortcutSection(
          actions: [
            ShortcutAction(
              ShortcutValidator.currentWindowSearchKey,
              OtzariaIcons.search_in_book_24_regular,
              subtitle: 'משמש לחיפוש מהיר במסכי ספרים פתוחים',
              keywords: ['לחפש', 'מילה', 'למצוא'],
            ),
            ShortcutAction(
              ShortcutValidator.findNextKey,
              FluentIcons.arrow_down_24_regular,
              keywords: ['לחפש'],
            ),
            ShortcutAction(
              ShortcutValidator.findPreviousKey,
              FluentIcons.arrow_up_24_regular,
              keywords: ['לחפש'],
            ),
            ShortcutAction(
              'key-shortcut-open-new-search',
              OtzariaIcons.search_in_library_24_regular,
              keywords: ['לחפש', 'מאגר'],
            ),
            ShortcutAction(
              ShortcutValidator.openAdvancedSearchKey,
              FluentIcons.search_info_24_regular,
              iconScale: 1.2,
              keywords: ['לחפש', 'מאגר'],
            ),
            ShortcutAction(
              'key-shortcut-open-find-ref',
              OtzariaIcons.search_24_regular,
              keywords: ['מראה מקום', 'לאתר', 'פתיחת ספר'],
            ),
          ],
        ),
      ],
    ),
    ShortcutTopic(
      id: 'tabs',
      title: 'כרטיסיות',
      hint: 'סגירה, פתיחה מחדש ומעבר בין ספרים פתוחים',
      icon: FluentIcons.tabs_24_regular,
      sections: [
        ShortcutSection(
          actions: [
            ShortcutAction(
              'key-shortcut-close-tab',
              FluentIcons.dismiss_circle_24_regular,
              keywords: ['לסגור', 'טאב', 'כרטיסייה', 'סגירה', 'סגירת ספר'],
            ),
            ShortcutAction(
              'key-shortcut-close-all-tabs',
              FluentIcons.dismiss_24_regular,
              keywords: [
                'לסגור',
                'טאבים',
                'כרטיסיות',
                'סגור הכל',
                'סגירה',
                'כרטיסייה',
              ],
            ),
            ShortcutAction(
              'key-shortcut-restore-closed-tab',
              FluentIcons.arrow_undo_24_regular,
              keywords: [
                'לשחזר',
                'טאב',
                'סגרתי בטעות',
                'שחזור',
                'פתיחת כרטיסייה אחרונה שנסגרה',
                'פתיחה',
              ],
            ),
            ShortcutAction(
              ShortcutValidator.lastViewedTabKey,
              FluentIcons.arrow_swap_24_regular,
              subtitle: 'מעבר לכרטיסייה שהייתה פעילה לפני הנוכחית',
              keywords: ['טאב אחרון', 'כרטיסייה קודמת', 'מעבר בין ספרים'],
            ),
            ShortcutAction(
              'key-shortcut-search-tabs',
              FluentIcons.tab_desktop_search_24_regular,
              keywords: [
                'טאבים',
                'ספרים פתוחים',
                'כרטיסייה',
                'מעבר בין ספרים',
                'לחפש',
              ],
            ),
          ],
        ),
        ShortcutSection(
          title: _fixedTitle,
          fixed: [
            FixedShortcut(
              id: 'fixed:next-tab',
              label: 'הכרטיסייה הבאה',
              icon: FluentIcons.arrow_next_24_regular,
              note: 'פועל רק כשספר פתוח',
              keysLabel: 'CTRL + TAB',
              combos: {'ctrl+tab'},
              keywords: [
                'כרטיסייה',
                'מעבר בין ספרים',
                'טאב',
                'מעבר בין כרטיסיות ומסך מלא',
              ],
            ),
            FixedShortcut(
              id: 'fixed:prev-tab',
              label: 'הכרטיסייה הקודמת',
              icon: FluentIcons.arrow_previous_24_regular,
              note: 'פועל רק כשספר פתוח',
              keysLabel: 'CTRL + SHIFT + TAB',
              combos: {'ctrl+shift+tab'},
              keywords: [
                'כרטיסייה',
                'מעבר בין ספרים',
                'טאב',
                'מעבר בין כרטיסיות ומסך מלא',
              ],
            ),
            FixedShortcut(
              id: 'fixed:tab-by-position',
              label: 'מעבר לכרטיסייה לפי מיקומה',
              icon: FluentIcons.number_symbol_24_regular,
              note: 'פועל רק כשספר פתוח',
              keysLabel: 'CTRL + 1–8',
              combos: {
                'ctrl+1',
                'ctrl+2',
                'ctrl+3',
                'ctrl+4',
                'ctrl+5',
                'ctrl+6',
                'ctrl+7',
                'ctrl+8',
              },
              rule: FixedShortcutRule.yields,
              keywords: ['מעבר בין ספרים', 'טאב', 'מעבר בין כרטיסיות ומסך מלא'],
            ),
            FixedShortcut(
              id: 'fixed:last-tab',
              label: 'הכרטיסייה האחרונה',
              icon: FluentIcons.tabs_24_regular,
              note: 'פועל רק כשספר פתוח',
              keysLabel: 'CTRL + 9',
              combos: {'ctrl+9'},
              rule: FixedShortcutRule.yields,
              keywords: ['מעבר בין ספרים', 'טאב', 'מעבר בין כרטיסיות ומסך מלא'],
            ),
          ],
        ),
      ],
    ),
    ShortcutTopic(
      id: 'marks',
      title: 'סימניות, הערות והיסטוריה',
      hint: 'הוספת סימניה או הערה, ומה שפתחת בעבר',
      icon: FluentIcons.bookmark_24_regular,
      sections: [
        ShortcutSection(
          actions: [
            ShortcutAction(
              ShortcutValidator.addBookmarkKey,
              FluentIcons.bookmark_24_regular,
              keywords: ['סימנייה', 'הוספה', 'להוסיף'],
            ),
            ShortcutAction(
              'key-shortcut-save-group-bookmark',
              FluentIcons.bookmark_multiple_24_regular,
              keywords: [
                'סימנייה',
                'סימניה מרוכזת',
                'סימניות',
                'ספרים פתוחים',
                'שמירת סימניה מרוכזת',
              ],
            ),
            ShortcutAction(
              'key-shortcut-open-bookmarks',
              FluentIcons.bookmark_24_regular,
              keywords: ['סימנייה', 'סימניה'],
            ),
            ShortcutAction(
              ShortcutValidator.addNoteKey,
              FluentIcons.note_add_24_regular,
              keywords: ['הערה אישית', 'לכתוב', 'להוסיף'],
            ),
            ShortcutAction(
              'key-shortcut-open-tool-notes',
              FluentIcons.note_24_regular,
              keywords: ['כלים', 'פתיחה'],
            ),
            ShortcutAction(
              'key-shortcut-open-history',
              FluentIcons.history_24_regular,
              keywords: ['ספרים אחרונים'],
            ),
          ],
        ),
      ],
    ),
    ShortcutTopic(
      id: 'share',
      title: 'קישורים, הדפסה ודיווח',
      hint: 'העתקת קישור, הדפסה, דיווח על טעות או תקלה',
      icon: OtzariaIcons.link_24_regular,
      sections: [
        ShortcutSection(
          actions: [
            ShortcutAction(
              ShortcutValidator.copyBookLinkKey,
              OtzariaIcons.link_24_regular,
              keywords: [
                'deep link',
                'שיתוף',
                'העתקת קישור ישיר לספר',
                'העתקה',
                'להעתיק',
              ],
            ),
            ShortcutAction(
              ShortcutValidator.copySectionLinkKey,
              FluentIcons.link_multiple_24_regular,
              subtitle: 'בטקסט — מקטע; ב-PDF — עמוד',
              keywords: [
                'שיתוף',
                'העתקת קישור למקטע / לעמוד',
                'העתקה',
                'להעתיק',
              ],
            ),
            ShortcutAction(
              ShortcutValidator.copySectionMarkLinkKey,
              FluentIcons.document_one_page_24_regular,
              keywords: [
                'שיתוף',
                'הדגשה',
                'העתקת קישור עם הדגשת המקטע',
                'העתקה',
                'להעתיק',
              ],
            ),
            ShortcutAction(
              ShortcutValidator.copyTextMarkLinkKey,
              FluentIcons.highlight_24_regular,
              keywords: [
                'שיתוף',
                'הדגשה',
                'העתקת קישור עם הדגשת הטקסט',
                'העתקה',
                'להעתיק',
              ],
            ),
            ShortcutAction(
              ShortcutValidator.printKey,
              FluentIcons.print_24_regular,
              keywords: ['להדפיס'],
            ),
            ShortcutAction(
              ShortcutValidator.reportErrorKey,
              FluentIcons.error_circle_24_regular,
              subtitle: 'פועל כשיש טקסט מסומן או קטע נבחר',
              keywords: ['שגיאה', 'תיקון', 'לדווח'],
            ),
            ShortcutAction(
              ShortcutValidator.openAppReportKey,
              FluentIcons.bug_24_regular,
              keywords: ['באג', 'לדווח', 'פתיחת טופס דיווח על תקלה בתוכנה'],
            ),
          ],
        ),
      ],
    ),
    ShortcutTopic(
      id: 'screens',
      title: 'מסכים וחלונות',
      hint: 'ספרייה, עיון, הגדרות, שולחן עבודה, חלון חדש',
      icon: FluentIcons.window_new_24_regular,
      sections: [
        ShortcutSection(
          actions: [
            ShortcutAction(
              'key-shortcut-open-library-browser',
              FluentIcons.library_24_regular,
              keywords: ['ספריה'],
            ),
            ShortcutAction(
              ShortcutValidator.openLibraryHomeKey,
              FluentIcons.home_24_regular,
              subtitle: 'חזרה לשורש הספרייה, ניקוי החיפוש וכיווץ הקטגוריות',
              keywords: ['ספריה'],
            ),
            ShortcutAction(
              'key-shortcut-open-reading-screen',
              OtzariaIcons.otzaria_icon_2_page_24_regular,
              keywords: ['קריאה'],
            ),
            ShortcutAction(
              'key-shortcut-open-more',
              FluentIcons.apps_24_regular,
            ),
            ShortcutAction(
              'key-shortcut-open-settings',
              FluentIcons.settings_24_regular,
            ),
            ShortcutAction(
              ShortcutValidator.openShortcutsListKey,
              FluentIcons.keyboard_24_regular,
              keywords: [
                'פתיחת רשימת קיצורי המקשים בהגדרות',
                'קיצורים',
                'רשימה',
              ],
            ),
            ShortcutAction(
              'key-shortcut-switch-workspace',
              FluentIcons.grid_24_regular,
              keywords: ['workspace'],
            ),
            ShortcutAction(
              ShortcutValidator.openNewWindowKey,
              FluentIcons.window_new_24_regular,
              keywords: ['חלונות', 'פתיחה'],
            ),
            ShortcutAction(
              ShortcutValidator.refreshBookKey,
              FluentIcons.arrow_sync_24_regular,
              subtitle: 'טוען מחדש ספר אישי פתוח אחרי שינוי בקובץ שלו, ובספרייה את כל הספרייה',
              keywords: ['לרענן'],
            ),
          ],
        ),
        ShortcutSection(
          title: _fixedTitle,
          fixed: [
            FixedShortcut(
              id: 'fixed:developer-tools',
              label: 'כלי בדיקה למפתחים',
              icon: FluentIcons.wrench_24_regular,
              keysLabel: 'CTRL + SHIFT + I',
              combos: {'ctrl+shift+i'},
            ),
          ],
        ),
      ],
    ),
    ShortcutTopic(
      id: 'calendar',
      title: 'לוח שנה ושמור וזכור',
      hint: 'פתיחה, זמני היום, אירועים, סינון',
      icon: OtzariaIcons.calendar_24_regular,
      sections: [
        ShortcutSection(
          actions: [
            ShortcutAction(
              'key-shortcut-open-tool-calendar',
              OtzariaIcons.calendar_24_regular,
              keywords: ['זמנים', 'תאריך', 'כלים', 'פתיחה'],
            ),
            ShortcutAction(
              'key-shortcut-calendar-today',
              FluentIcons.calendar_today_24_regular,
              keywords: ['תאריך', 'מעבר להיום בלוח שנה'],
            ),
            ShortcutAction(
              'key-shortcut-calendar-toggle-times',
              FluentIcons.clock_24_regular,
              keywords: ['זמנים', 'פתיחה/סגירה זמני היום בלוח שנה'],
            ),
            ShortcutAction(
              'key-shortcut-calendar-toggle-events',
              OtzariaIcons.calendar_24_regular,
              keywords: ['פתיחה/סגירה אירועים בלוח שנה'],
            ),
            ShortcutAction(
              'key-shortcut-calendar-create-event',
              FluentIcons.calendar_add_24_regular,
              keywords: ['תזכורת', 'יצירה', 'יצירת אירוע בלוח שנה'],
            ),
            ShortcutAction(
              'key-shortcut-calendar-toggle-view',
              FluentIcons.calendar_multiple_24_regular,
              keywords: ['שבוע', 'חודש', 'תצוגה', 'מעבר בין תצוגות לוח שנה'],
            ),
            ShortcutAction(
              'key-shortcut-open-tool-shamor-zachor',
              FluentIcons.checkmark_circle_24_regular,
              keywords: ['כלים', 'פתיחה'],
            ),
            ShortcutAction(
              'key-shortcut-shamor-zachor-cycle-filter',
              FluentIcons.filter_24_regular,
              keywords: ['סינון', 'מעבר בין סינונים בשמור וזכור', 'לסנן'],
            ),
          ],
        ),
        ShortcutSection(
          title: _fixedTitle,
          fixed: [
            FixedShortcut(
              id: 'fixed:calendar-settings',
              label: 'הגדרות לוח השנה',
              icon: FluentIcons.settings_24_regular,
              keysLabel: 'CTRL + SHIFT + ,',
              combos: {'ctrl+shift+comma'},
              rule: FixedShortcutRule.localOnly,
              note: 'פועל רק בלוח השנה',
            ),
          ],
        ),
      ],
    ),
    ShortcutTopic(
      id: 'tools',
      title: 'כלים ותיקון קוראים',
      hint: 'מילון, ראשי תיבות, גימטריה, מדות, עמודי התיקון',
      icon: FluentIcons.apps_24_regular,
      sections: [
        ShortcutSection(
          actions: [
            ShortcutAction(
              'key-shortcut-open-tool-aramaic-dictionary',
              FluentIcons.translate_24_regular,
              keywords: ['כלים', 'פתיחה'],
            ),
            ShortcutAction(
              'key-shortcut-open-tool-acronyms-dictionary',
              FluentIcons.text_quote_24_regular,
              keywords: ['רת', 'מילון', 'כלים', 'פתיחה'],
            ),
            ShortcutAction(
              'key-shortcut-open-tool-gematria',
              FluentIcons.calculator_24_regular,
              keywords: ['כלים', 'פתיחה'],
            ),
            ShortcutAction(
              'key-shortcut-open-tool-measurements',
              FluentIcons.ruler_24_regular,
              keywords: ['מידות', 'כלים', 'פתיחה'],
            ),
            ShortcutAction(
              ShortcutValidator.tikkunNextPageKey,
              FluentIcons.arrow_next_24_regular,
            ),
            ShortcutAction(
              ShortcutValidator.tikkunPrevPageKey,
              FluentIcons.arrow_previous_24_regular,
            ),
          ],
        ),
      ],
    ),
  ];

  static final List<FixedShortcut> fixed = [
    for (final topic in topics) ...topic.fixed,
  ];

  static final Map<String, ShortcutTopic> _topicById = {
    for (final topic in topics) ...{
      for (final action in topic.actions) action.key: topic,
      for (final shortcut in topic.fixed) shortcut.id: topic,
    },
  };

  /// הנושא של פעולה או של קיצור קבוע; null לתוספים ולקיצורים דינמיים.
  static ShortcutTopic? topicOf(String id) => _topicById[id];

  static final Map<String, FixedShortcut> _fixedByKeystroke = {
    for (final shortcut in fixed)
      for (final combo in shortcut.combos)
        for (final keystroke in ShortcutHelper.keystrokesOf(combo))
          keystroke: shortcut,
  };

  /// הקיצור הקבוע שאותה הקשה כמו [combo] מפעילה, אם יש.
  static FixedShortcut? fixedFor(String combo) =>
      ShortcutHelper.keystrokesOf(combo)
          .map((keystroke) => _fixedByKeystroke[keystroke])
          .nonNulls
          .firstOrNull;

  /// פעולה שהפלטפורמה אינה תומכת בה לא מוצגת, והצירוף שלה פנוי.
  static bool isAvailable(String key) =>
      key != ShortcutValidator.openNewWindowKey ||
      RunnerWindowChannel.canOpenWindows;
}
