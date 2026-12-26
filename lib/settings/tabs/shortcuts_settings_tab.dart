import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/settings/dialogs/list_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/services/plugin_shortcut_registry.dart';
import 'package:otzaria/plugins/utils/plugin_icon_resolver.dart';
import 'package:otzaria/settings/engine/settings_engine_exports.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/search/settings_search_registry.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/settings/shortcuts/dynamic_shortcut_dialog.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/view/custom_shortcut_dialog.dart';
import 'package:otzaria/shortcuts/view/shortcut_dropdown_tile.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/settings/widgets/settings_tab_scroll_view.dart';

/// טאב קיצורי מקלדת — מוצג רק בדסקטופ.
class ShortcutsSettingsTab extends StatefulWidget {
  const ShortcutsSettingsTab({super.key});

  static const availableActionsCardId = 'shortcuts.available';

  /// פריטי חיפוש בהגדרות. נסרק על-ידי tool/generate_search_index.dart.
  static const List<SettingsSearchEntry> searchEntries = [
    SettingsSearchEntry(
      id: 'shortcuts.reset',
      title: 'איפוס קיצורי מקשים',
      subtitle: 'החזרת כל קיצורי המקלדת לברירת המחדל',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.main',
      keywords: ['איפוס', 'ברירת מחדל', 'מקלדת'],
    ),
    // ── ניווט כללי ──
    SettingsSearchEntry(
      id: 'shortcuts.nav.library',
      title: 'קיצור לספרייה',
      subtitle: 'פתיחת מסך הספרייה',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.nav',
      expandSection: 'key-shortcut-open-library-browser',
      keywords: ['ספרייה', 'ctrl+l', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.nav.library_home',
      title: 'קיצור לבית הספרייה',
      subtitle: 'חזרה לשורש הספרייה, ניקוי החיפוש וכיווץ הקטגוריות',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.nav',
      expandSection: ShortcutValidator.openLibraryHomeKey,
      keywords: ['בית', 'ספרייה', 'שורש', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.go_to_pdf_page',
      title: 'קיצור לעבור לעמוד (PDF)',
      subtitle: 'פתיחת שדה הקלדת מספר עמוד',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.goToPdfPageKey,
      keywords: ['עמוד', 'דף', 'מספר', 'pdf', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.nav.find_ref',
      title: 'קיצור לאיתור',
      subtitle: 'פתיחת מסך איתור מהיר',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.nav',
      expandSection: 'key-shortcut-open-find-ref',
      keywords: ['איתור', 'ctrl+o', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.nav.reading',
      title: 'קיצור לעיון',
      subtitle: 'פתיחת מסך העיון בספרים',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.nav',
      expandSection: 'key-shortcut-open-reading-screen',
      keywords: ['עיון', 'ctrl+r', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.nav.search_window',
      title: 'קיצור לחיפוש חדש בכל הספרים',
      subtitle: 'פתיחת חלון חיפוש',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.nav',
      expandSection: 'key-shortcut-open-new-search',
      keywords: ['חיפוש', 'ctrl+shift+f', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.nav.advanced_search',
      title: 'קיצור לחיפוש מתקדם',
      subtitle: 'פתיחת חלון חיפוש במצב מתקדם',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.nav',
      expandSection: ShortcutValidator.openAdvancedSearchKey,
      keywords: ['חיפוש', 'מתקדם', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.nav.app_report',
      title: 'קיצור לדיווח על תקלה',
      subtitle: 'פתיחת טופס דיווח על תקלה בתוכנה',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.nav',
      expandSection: ShortcutValidator.openAppReportKey,
      keywords: ['דיווח', 'תקלה', 'באג', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.nav.settings',
      title: 'קיצור להגדרות',
      subtitle: 'פתיחת מסך ההגדרות',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.nav',
      expandSection: 'key-shortcut-open-settings',
      keywords: ['הגדרות', 'ctrl+comma', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.nav.shortcuts_list',
      title: 'קיצור לרשימת קיצורי המקשים',
      subtitle: 'פתיחת רשימת קיצורי המקשים בהגדרות',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.nav',
      expandSection: ShortcutValidator.openShortcutsListKey,
      keywords: ['קיצורים', 'רשימה', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.nav.tools',
      title: 'קיצור לכלים',
      subtitle: 'פתיחת מסך הכלים',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.nav',
      expandSection: 'key-shortcut-open-more',
      keywords: ['כלים', 'ctrl+m', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.nav.bookmarks',
      title: 'קיצור לסימניות',
      subtitle: 'פתיחת מסך הסימניות',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.nav',
      expandSection: 'key-shortcut-open-bookmarks',
      keywords: ['סימניות', 'ctrl+shift+b', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.nav.history',
      title: 'קיצור להיסטוריה',
      subtitle: 'פתיחת מסך ההיסטוריה',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.nav',
      expandSection: 'key-shortcut-open-history',
      keywords: ['היסטוריה', 'ctrl+h', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.nav.workspace',
      title: 'קיצור להחלף שולחן עבודה',
      subtitle: 'מעבר בין שולחנות עבודה',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.nav',
      expandSection: 'key-shortcut-switch-workspace',
      keywords: ['שולחן עבודה', 'workspace', 'ctrl+k', 'מקלדת'],
    ),
    // ── קיצורים קבועים ──
    SettingsSearchEntry(
      id: 'shortcuts.fixed',
      title: 'קיצורים קבועים',
      subtitle: 'מעבר בין כרטיסיות ומסך מלא',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.fixed',
      keywords: [
        'ctrl+tab',
        'ctrl+1',
        'ctrl+9',
        'alt+1',
        'f11',
        'כרטיסייה',
        'כותרת',
        'מקלדת',
      ],
    ),
    // ── תצוגת ספר ──
    SettingsSearchEntry(
      id: 'shortcuts.book.search_in_book',
      title: 'קיצור לחיפוש בספר הפתוח',
      subtitle: 'משמש לחיפוש מהיר במסכי תוכן וכלים תומכים',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.currentWindowSearchKey,
      keywords: ['חיפוש', 'בספר', 'ctrl+f', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.print',
      title: 'קיצור להדפסה',
      subtitle: 'הדפסת התוכן הנוכחי',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.printKey,
      keywords: ['הדפסה', 'ctrl+p', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.bookmark',
      title: 'קיצור להוסף סימניה',
      subtitle: 'שמירת סימניה במיקום הנוכחי',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.addBookmarkKey,
      keywords: ['סימניה', 'הוסף סימניה', 'ctrl+b', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.group_bookmark',
      title: 'קיצור לשמירת סימניה מרוכזת',
      subtitle: 'שמירת סימניה אחת לכל הספרים הפתוחים',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: 'key-shortcut-save-group-bookmark',
      keywords: ['סימניה מרוכזת', 'סימניות', 'ספרים פתוחים', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.note',
      title: 'קיצור להוספת הערה',
      subtitle: 'הוספת הערה אישית',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.addNoteKey,
      keywords: ['הערה', 'אישית', 'ctrl+n', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.marker',
      title: 'קיצור לסימון במרקר',
      subtitle: 'סימון הטקסט שנבחר בצבע ברירת המחדל',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.markerHighlightKey,
      keywords: ['מרקר', 'סימון', 'הדגשה', 'ctrl+alt+h', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.autoscroll',
      title: 'קיצור לגלילה אוטומטית',
      subtitle: 'גלילה אוטומטית בלי גלגלת, גם במשטח מגע',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.toggleAutoScrollKey,
      keywords: ['גלילה', 'אוטומטית', 'משטח מגע', 'alt+s', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.close',
      title: 'קיצור לסגור ספר נוכחי',
      subtitle: 'סגירת הספר הפתוח',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: 'key-shortcut-close-tab',
      keywords: ['סגור ספר', 'ctrl+w', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.close_all',
      title: 'קיצור לסגור כל הספרים',
      subtitle: 'סגירת כל הספרים הפתוחים',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: 'key-shortcut-close-all-tabs',
      keywords: ['סגור הכל', 'ctrl+shift+w', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.last_viewed',
      title: 'קיצור לחזרה לכרטיסייה האחרונה שנצפתה',
      subtitle: 'מעבר לכרטיסייה שהייתה פעילה לפני הנוכחית',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.lastViewedTabKey,
      keywords: ['חזרה', 'כרטיסייה קודמת', 'טאב אחרון', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.restore_closed',
      title: 'קיצור לפתיחת כרטיסייה אחרונה שנסגרה',
      subtitle: 'שחזור הכרטיסייה האחרונה שנסגרה',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: 'key-shortcut-restore-closed-tab',
      keywords: ['שחזור', 'כרטיסייה', 'ctrl+shift+t', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.toggle_nav_pane',
      title: 'קיצור לפתח/סגור חלונית ניווט',
      subtitle: 'טוגל לחלונית הניווט הצדדית',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: 'key-shortcut-toggle-nav-pane',
      keywords: ['ניווט', 'חלונית', 'ctrl+shift+l', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.toggle_commentators_pane',
      title: 'קיצור לפתח/סגור חלונית מפרשים',
      subtitle: 'טוגל לחלונית המפרשים בצד',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: 'key-shortcut-toggle-commentators-pane',
      keywords: ['מפרשים', 'חלונית', 'ctrl+shift+c', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.open_commentators_tab',
      title: 'קיצור לפתיחת כרטיסיית מפרשים',
      subtitle: 'פתיחת המפרשים בכרטיסייה נפרדת ליד הספר הנוכחי',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: 'key-shortcut-open-commentators-tab',
      keywords: ['מפרשים', 'כרטיסייה', 'טאב', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.toggle_all_commentaries',
      title: 'קיצור להרחבת/כיווץ כל המפרשים',
      subtitle: 'פתח הכל / כווץ הכל בחלונית ובכרטיסיית המפרשים',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.toggleAllCommentariesKey,
      keywords: ['מפרשים', 'הרחב', 'כווץ', 'פתח הכל', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.toggle_pdf_view',
      title: 'קיצור להחלפת מצב תצוגה PDF/טקסט',
      subtitle: 'מעבר בין תצוגת PDF לתצוגת טקסט',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.togglePdfViewKey,
      keywords: ['PDF', 'טקסט', 'תצוגה', 'מקלדת', 'ctrl+shift+p'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.prev_toc',
      title: 'קיצור לדף/פרק הקודם',
      subtitle: 'מעבר לכותרת הקודמת (דף/פרק) בספר',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: 'key-shortcut-prev-toc',
      keywords: ['דף', 'פרק', 'ניווט', 'קודם', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.next_toc',
      title: 'קיצור לדף/פרק הבא',
      subtitle: 'מעבר לכותרת הבאה (דף/פרק) בספר',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: 'key-shortcut-next-toc',
      keywords: ['דף', 'פרק', 'ניווט', 'הבא', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.prev_segment',
      title: 'קיצור לקטע הקודם',
      subtitle: 'גלילה לקטע הקודם בספר',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: 'key-shortcut-prev-segment',
      keywords: ['קטע', 'ניווט', 'קודם', 'גלילה', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.next_segment',
      title: 'קיצור לקטע הבא',
      subtitle: 'גלילה לקטע הבא בספר',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: 'key-shortcut-next-segment',
      keywords: ['קטע', 'ניווט', 'הבא', 'גלילה', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.prev_toc_reader',
      title: 'קיצור לדף/פרק הקודם באזור הקריאה',
      subtitle: 'מעבר לכותרת הקודמת כשהספר בפוקוס',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.prevTocReaderKey,
      keywords: ['דף', 'פרק', 'ניווט', 'קודם', 'חץ', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.next_toc_reader',
      title: 'קיצור לדף/פרק הבא באזור הקריאה',
      subtitle: 'מעבר לכותרת הבאה כשהספר בפוקוס',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.nextTocReaderKey,
      keywords: ['דף', 'פרק', 'ניווט', 'הבא', 'חץ', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.prev_segment_reader',
      title: 'קיצור לקטע הקודם באזור הקריאה',
      subtitle: 'מעבר לקטע הקודם כשהספר בפוקוס',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.prevSegmentReaderKey,
      keywords: ['קטע', 'ניווט', 'קודם', 'חץ', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.book.next_segment_reader',
      title: 'קיצור לקטע הבא באזור הקריאה',
      subtitle: 'מעבר לקטע הבא כשהספר בפוקוס',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.nextSegmentReaderKey,
      keywords: ['קטע', 'ניווט', 'הבא', 'חץ', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.calendar.toggle_times',
      title: 'קיצור לפתיחה/סגירה זמני היום בלוח שנה',
      subtitle: 'הצגה/הסתרה של זמני היום',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.calendar',
      expandSection: 'key-shortcut-calendar-toggle-times',
      keywords: ['לוח שנה', 'זמנים', 'זמני היום', 'מקלדת', 'ctrl+t'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.calendar.toggle_events',
      title: 'קיצור לפתיחה/סגירה אירועים בלוח שנה',
      subtitle: 'הצגה/הסתרה של אירועים',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.calendar',
      expandSection: 'key-shortcut-calendar-toggle-events',
      keywords: ['לוח שנה', 'אירועים', 'מקלדת', 'ctrl+e'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.calendar.today',
      title: 'קיצור למעבר להיום בלוח שנה',
      subtitle: 'ניווט מהיר לתאריך היום',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.calendar',
      expandSection: 'key-shortcut-calendar-today',
      keywords: ['לוח שנה', 'היום', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.calendar.create_event',
      title: 'קיצור ליצירת אירוע בלוח שנה',
      subtitle: 'פתיחת חלון יצירת אירוע',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.calendar',
      expandSection: 'key-shortcut-calendar-create-event',
      keywords: ['לוח שנה', 'אירוע', 'יצירה', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.calendar.toggle_view',
      title: 'קיצור למעבר בין תצוגות לוח שנה',
      subtitle: 'החלפה בין תצוגות שונות',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.calendar',
      expandSection: 'key-shortcut-calendar-toggle-view',
      keywords: ['לוח שנה', 'תצוגה', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.shamor_zachor.cycle_filter',
      title: 'קיצור למעבר בין סינונים בשמור וזכור',
      subtitle: 'מחזור בין הסינונים השונים',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.calendar',
      expandSection: 'key-shortcut-shamor-zachor-cycle-filter',
      keywords: ['שמור וזכור', 'סינון', 'מקלדת', 'ctrl+s'],
    ),
    // ── פתיחת כלים ──
    SettingsSearchEntry(
      id: 'shortcuts.open_tool.calendar',
      title: 'קיצור לפתיחת לוח שנה',
      subtitle: 'פתיחה מהירה של כלי לוח השנה',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.open_tools',
      expandSection: 'key-shortcut-open-tool-calendar',
      keywords: ['לוח שנה', 'כלים', 'פתיחה', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.open_tool.shamor_zachor',
      title: 'קיצור לפתיחת שמור וזכור',
      subtitle: 'פתיחה מהירה של כלי שמור וזכור',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.open_tools',
      expandSection: 'key-shortcut-open-tool-shamor-zachor',
      keywords: ['שמור וזכור', 'כלים', 'פתיחה', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.open_tool.measurements',
      title: 'קיצור לפתיחת מדות ושיעורים',
      subtitle: 'פתיחה מהירה של כלי מדות ושיעורים',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.open_tools',
      expandSection: 'key-shortcut-open-tool-measurements',
      keywords: ['מדות', 'שיעורים', 'כלים', 'פתיחה', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.open_tool.notes',
      title: 'קיצור לפתיחת הערות אישיות',
      subtitle: 'פתיחה מהירה של כלי ההערות האישיות',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.open_tools',
      expandSection: 'key-shortcut-open-tool-notes',
      keywords: ['הערות', 'אישיות', 'כלים', 'פתיחה', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.open_tool.marker',
      title: 'קיצור לפתיחת המרקר',
      subtitle: 'פתיחה מהירה של רשימת הסימונים',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.open_tools',
      expandSection: 'key-shortcut-open-tool-marker',
      keywords: ['מרקר', 'סימונים', 'כלים', 'פתיחה', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.open_tool.gematria',
      title: 'קיצור לפתיחת גימטריה',
      subtitle: 'פתיחה מהירה של כלי הגימטריה',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.open_tools',
      expandSection: 'key-shortcut-open-tool-gematria',
      keywords: ['גימטריה', 'כלים', 'פתיחה', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.open_tool.aramaic_dictionary',
      title: 'קיצור לפתיחת מילון ארמי-עברי',
      subtitle: 'פתיחה מהירה של המילון הארמי-עברי',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.open_tools',
      expandSection: 'key-shortcut-open-tool-aramaic-dictionary',
      keywords: ['מילון', 'ארמי', 'עברי', 'כלים', 'פתיחה', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.open_tool.acronyms_dictionary',
      title: 'קיצור לפתיחת ראשי תיבות',
      subtitle: 'פתיחה מהירה של מילון ראשי התיבות',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.open_tools',
      expandSection: 'key-shortcut-open-tool-acronyms-dictionary',
      keywords: ['ראשי תיבות', 'מילון', 'כלים', 'פתיחה', 'מקלדת'],
    ),
    // ── העתקת קישורים ──
    SettingsSearchEntry(
      id: 'shortcuts.copy_link.book',
      title: 'קיצור להעתקת קישור ישיר לספר',
      subtitle: 'העתקת קישור ישיר לספר המוצג',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.copy_links',
      expandSection: ShortcutValidator.copyBookLinkKey,
      keywords: ['קישור', 'העתק', 'ספר', 'deep link', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.zoom.in',
      title: 'הגדלת הטקסט / התצוגה',
      subtitle: 'בספר טקסט — גודל הגופן; ב-PDF — זום התצוגה',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.zoomInKey,
      keywords: ['זום', 'הגדלה', 'הקטנה', 'גופן', 'pdf', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.zoom.out',
      title: 'הקטנת הטקסט / התצוגה',
      subtitle: 'בספר טקסט — גודל הגופן; ב-PDF — זום התצוגה',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.zoomOutKey,
      keywords: ['זום', 'הגדלה', 'הקטנה', 'גופן', 'pdf', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.zoom.reset',
      title: 'איפוס גודל הטקסט / התצוגה',
      subtitle: 'בספר טקסט — גודל הגופן; ב-PDF — זום התצוגה',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.book',
      expandSection: ShortcutValidator.zoomResetKey,
      keywords: ['זום', 'הגדלה', 'הקטנה', 'גופן', 'pdf', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.copy_link.section',
      title: 'קיצור להעתקת קישור למקטע / לעמוד',
      subtitle: 'בטקסט — קישור למקטע הנוכחי; ב-PDF — קישור לעמוד הנוכחי',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.copy_links',
      expandSection: ShortcutValidator.copySectionLinkKey,
      keywords: ['קישור', 'העתק', 'מקטע', 'עמוד', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.copy_link.section_mark',
      title: 'קיצור להעתקת קישור עם הדגשת המקטע',
      subtitle: 'קישור שמדגיש את המקטע הנוכחי בעת הפתיחה',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.copy_links',
      expandSection: ShortcutValidator.copySectionMarkLinkKey,
      keywords: ['קישור', 'העתק', 'הדגשה', 'מקטע', 'מקלדת'],
    ),
    SettingsSearchEntry(
      id: 'shortcuts.copy_link.text_mark',
      title: 'קיצור להעתקת קישור עם הדגשת הטקסט',
      subtitle: 'קישור שמדגיש את הטקסט המסומן בעת הפתיחה',
      tab: SettingsTab.shortcuts,
      cardId: 'shortcuts.copy_links',
      expandSection: ShortcutValidator.copyTextMarkLinkKey,
      keywords: ['קישור', 'העתק', 'הדגשה', 'טקסט', 'מקלדת'],
    ),
  ];

  @override
  State<ShortcutsSettingsTab> createState() => _ShortcutsSettingsTabState();
}

class _ShortcutsSettingsTabState extends State<ShortcutsSettingsTab> {
  @override
  void initState() {
    super.initState();
    SettingsSearchRegistry.instance.registerSectionOpener(
      ShortcutsSettingsTab.availableActionsCardId,
      _openSearchAction,
    );
  }

  @override
  void dispose() {
    SettingsSearchRegistry.instance.unregisterSectionOpener(
      ShortcutsSettingsTab.availableActionsCardId,
      _openSearchAction,
    );
    super.dispose();
  }

  Future<void> _openSearchAction(
    String settingKey, {
    bool Function()? isCurrent,
  }) async {
    if (!mounted ||
        isCurrent?.call() == false ||
        !ShortcutsSettingsTab.searchEntries.any(
          (entry) => entry.expandSection == settingKey,
        )) {
      return;
    }
    if ((ShortcutValidator.getShortcutValue(settingKey) ?? '').isNotEmpty) {
      final entry = ShortcutsSettingsTab.searchEntries.firstWhere(
        (entry) => entry.expandSection == settingKey,
      );
      await SettingsSearchRegistry.instance.scrollAndHighlight(
        entry.cardId!,
        isCurrent: isCurrent,
      );
      return;
    }
    await _addShortcut(context, [settingKey], initialKey: settingKey);
  }

  /// אוסף הקיצורים הזמינים לבחירה ב-dropdown. הערך נשאר קנוני (`ctrl+X`),
  /// והתווית והסינון נגזרים דינמית כדי ש-Mac יציג `⌘` ויסתיר את השמורים.
  static final Map<String, String> _shortcutsList = _buildShortcutsList();

  static Map<String, String> _buildShortcutsList() {
    const List<String> keys = [
      'ctrl+a',
      'ctrl+b',
      'ctrl+c',
      'ctrl+d',
      'ctrl+e',
      'ctrl+f',
      'ctrl+g',
      'ctrl+h',
      'ctrl+i',
      'ctrl+j',
      'ctrl+k',
      'ctrl+l',
      'ctrl+m',
      'ctrl+n',
      'ctrl+o',
      'ctrl+p',
      'ctrl+q',
      'ctrl+r',
      'ctrl+s',
      'ctrl+t',
      'ctrl+u',
      'ctrl+v',
      'ctrl+w',
      'ctrl+x',
      'ctrl+y',
      'ctrl+z',
      'ctrl+0',
      'ctrl+1',
      'ctrl+2',
      'ctrl+3',
      'ctrl+4',
      'ctrl+5',
      'ctrl+6',
      'ctrl+7',
      'ctrl+8',
      'ctrl+9',
      'ctrl+comma',
      'ctrl+equal',
      'ctrl+minus',
      'ctrl+shift+b',
      'ctrl+shift+c',
      'ctrl+shift+e',
      'ctrl+shift+f',
      'ctrl+shift+l',
      'ctrl+shift+m',
      'ctrl+shift+n',
      'ctrl+shift+p',
      'ctrl+shift+t',
      'ctrl+shift+w',
    ];
    return {
      for (final k in keys)
        if (!ShortcutHelper.usesMacModifiers ||
            !ShortcutValidator.macReservedShortcuts.contains(k))
          k: ShortcutHelper.formatShortcutForDisplay(k),
    };
  }

  @override
  Widget build(BuildContext context) {
    return SettingsTabScrollView(
      child: ToolPanelWrapper(
        // עוטף ב-BlocBuilder כדי לרענן את רשימת הטיילים והכרטיס "הוסף קיצור"
        // מיד עם שינוי הקיצורים (פעולה זמינה -> מוגדרת ולהיפך).
        child: ListenableBuilder(
          listenable: Listenable.merge([
            PluginShortcutRegistry.instance,
            DynamicShortcutRegistry.instance,
          ]),
          builder: (context, _) => BlocBuilder<SettingsBloc, SettingsState>(
            buildWhen: (previous, current) =>
                previous.shortcuts != current.shortcuts,
            builder: (context, _) => _buildContent(context),
          ),
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    // הטעינה העצלה רושמת בוולידטור את הקיצורים לפני צילום הערכים.
    final dynamicShortcuts = DynamicShortcutRegistry.instance.shortcuts;
    final currentValues = ShortcutDropDownTile.readCurrentValues();
    final unconfiguredKeys = [
      for (final MapEntry(:key, :value) in currentValues.entries)
        if ((value ?? '').isEmpty) key,
    ];

    // קיצורי "פתיחת כלים" הם ללא ברירת מחדל, ולכן הכרטיס מוצג רק אם המשתמש
    // הגדיר קיצור לפחות לכלי אחד.
    final openToolTiles = _onlyConfigured(currentValues, [
      _ShortcutTile(
        settingKey: 'key-shortcut-open-tool-calendar',
        label: context.settingsText('פתיחת לוח שנה'),
        icon: OtzariaIcons.calendar_24_regular,
        allShortcuts: _shortcutsList,
      ),
      _ShortcutTile(
        settingKey: 'key-shortcut-open-tool-shamor-zachor',
        label: context.settingsText('פתיחת שמור וזכור'),
        icon: FluentIcons.checkmark_circle_24_regular,
        allShortcuts: _shortcutsList,
      ),
      _ShortcutTile(
        settingKey: 'key-shortcut-open-tool-measurements',
        label: context.settingsText('פתיחת מדות ושיעורים'),
        icon: FluentIcons.ruler_24_regular,
        allShortcuts: _shortcutsList,
      ),
      _ShortcutTile(
        settingKey: 'key-shortcut-open-tool-notes',
        label: context.settingsText('פתיחת הערות אישיות'),
        icon: FluentIcons.note_24_regular,
        allShortcuts: _shortcutsList,
      ),
      _ShortcutTile(
        settingKey: 'key-shortcut-open-tool-marker',
        label: context.settingsText('פתיחת המרקר'),
        icon: FluentIcons.highlight_24_regular,
        allShortcuts: _shortcutsList,
      ),
      _ShortcutTile(
        settingKey: 'key-shortcut-open-tool-gematria',
        label: context.settingsText('פתיחת גימטריה'),
        icon: FluentIcons.calculator_24_regular,
        allShortcuts: _shortcutsList,
      ),
      _ShortcutTile(
        settingKey: 'key-shortcut-open-tool-aramaic-dictionary',
        label: context.settingsText('פתיחת מילון ארמי-עברי'),
        icon: FluentIcons.translate_24_regular,
        allShortcuts: _shortcutsList,
      ),
      _ShortcutTile(
        settingKey: 'key-shortcut-open-tool-acronyms-dictionary',
        label: context.settingsText('פתיחת ראשי תיבות'),
        icon: FluentIcons.text_quote_24_regular,
        allShortcuts: _shortcutsList,
      ),
    ]);

    // קיצורי "פתיחת תוסף" אופציונליים, לכל תוסף מותקן פעיל. כמו פתיחת כלים,
    // הכרטיס מוצג רק אם הוגדר קיצור לתוסף אחד לפחות.
    final pluginState = context.watch<PluginSystemBloc>().state;
    final enabledPlugins = pluginState is PluginSystemLoaded
        ? pluginState.plugins.where((p) => p.enabled).toList()
        : const <InstalledPlugin>[];
    final openPluginTiles = _onlyConfigured(currentValues, [
      for (final plugin in enabledPlugins)
        _ShortcutTile(
          settingKey: ShortcutValidator.openPluginShortcutKey(plugin.pluginId),
          label: context.settingsText(
            'פתיחת {plugin}',
            args: {'plugin': plugin.name},
          ),
          icon:
              pluginIconFromName(plugin.manifest.toolTabIconName) ??
              FluentIcons.puzzle_piece_24_regular,
          allShortcuts: _shortcutsList,
        ),
    ]);

    final pluginShortcutTiles = _onlyConfigured(currentValues, [
      for (final entry in ShortcutValidator.pluginShortcuts.entries)
        _ShortcutTile(
          settingKey: entry.key,
          label: entry.value.label,
          icon: FluentIcons.keyboard_24_regular,
          allShortcuts: _shortcutsList,
        ),
    ]);

    // קיצורי "העתקת קישור" אופציונליים, ללא ברירת מחדל. כמו פתיחת כלים,
    // הכרטיס מוצג רק אם הוגדר קיצור לפעולה אחת לפחות.
    final copyLinkTiles = _onlyConfigured(currentValues, [
      _ShortcutTile(
        settingKey: ShortcutValidator.copyBookLinkKey,
        label: context.settingsText('העתק קישור ישיר לספר'),
        icon: OtzariaIcons.link_24_regular,
        allShortcuts: _shortcutsList,
      ),
      _ShortcutTile(
        settingKey: ShortcutValidator.copySectionLinkKey,
        label: context.settingsText('העתק קישור למקטע / לעמוד'),
        subtitle: context.settingsText('בטקסט — מקטע; ב-PDF — עמוד'),
        icon: FluentIcons.link_multiple_24_regular,
        allShortcuts: _shortcutsList,
      ),
      _ShortcutTile(
        settingKey: ShortcutValidator.copySectionMarkLinkKey,
        label: context.settingsText('העתק קישור עם הדגשת המקטע'),
        icon: FluentIcons.document_one_page_24_regular,
        allShortcuts: _shortcutsList,
      ),
      _ShortcutTile(
        settingKey: ShortcutValidator.copyTextMarkLinkKey,
        label: context.settingsText('העתק קישור עם הדגשת הטקסט'),
        icon: FluentIcons.highlight_24_regular,
        allShortcuts: _shortcutsList,
      ),
    ]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── כללי (איפוס) ──────────────────────────────────────────────
        SettingsCard(
          cardId: 'shortcuts.main',
          title: context.settingsText('כללי'),
          children: [
            SettingsActionTile.text(
              icon: FluentIcons.arrow_reset_24_regular,
              title: context.settingsText('איפוס קיצורי מקשים'),
              subtitle: context.settingsText(
                'החזר את כל קיצורי המקשים לברירת המחדל',
              ),
              actions: [
                ActionButton.ghost(
                  text: context.settingsText('איפוס'),
                  onPressed: () => _resetShortcuts(context),
                ),
              ],
            ),
          ],
        ),

        // ── ניווט כללי ────────────────────────────────────────────────
        SettingsCard(
          cardId: 'shortcuts.nav',
          title: context.settingsText('ניווט כללי'),
          children: _onlyConfigured(currentValues, [
            _ShortcutTile(
              settingKey: 'key-shortcut-open-library-browser',
              label: context.settingsText('ספרייה'),
              icon: FluentIcons.library_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.openLibraryHomeKey,
              label: context.settingsText('בית הספרייה'),
              subtitle: context.settingsText(
                'חזרה לשורש הספרייה, ניקוי החיפוש וכיווץ הקטגוריות',
              ),
              icon: FluentIcons.home_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-open-find-ref',
              label: context.settingsText('איתור'),
              icon: OtzariaIcons.search_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-open-reading-screen',
              label: context.settingsText('עיון'),
              icon: OtzariaIcons.otzaria_icon_2_page_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-open-new-search',
              label: context.settingsText('חיפוש חדש בכל הספרים'),
              icon: OtzariaIcons.search_in_library_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.openAdvancedSearchKey,
              label: context.settingsText('חיפוש מתקדם'),
              icon: FluentIcons.search_info_24_regular,
              iconScale: 1.2,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.openAppReportKey,
              label: context.settingsText('דיווח על תקלה בתוכנה'),
              icon: FluentIcons.bug_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-open-settings',
              label: context.settingsText('הגדרות'),
              icon: FluentIcons.settings_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.openShortcutsListKey,
              label: context.settingsText('רשימת קיצורי המקשים'),
              icon: FluentIcons.keyboard_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-open-more',
              label: context.settingsText('כלים'),
              icon: FluentIcons.apps_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-open-bookmarks',
              label: context.settingsText('סימניות'),
              icon: FluentIcons.bookmark_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-open-history',
              label: context.settingsText('היסטוריה'),
              icon: FluentIcons.history_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-switch-workspace',
              label: context.settingsText('החלף שולחן עבודה'),
              icon: FluentIcons.grid_24_regular,
              allShortcuts: _shortcutsList,
            ),
            if (RunnerWindowChannel.canOpenWindows)
              _ShortcutTile(
                settingKey: ShortcutValidator.openNewWindowKey,
                label: context.settingsText('חלון חדש'),
                icon: FluentIcons.window_new_24_regular,
                allShortcuts: _shortcutsList,
              ),
          ]),
        ),

        // ── קיצורים קבועים (לקריאה בלבד) ─────────────────────────────
        // מטופלים ישירות ב-KeyboardShortcuts (keyboard_shortcuts.dart); Ctrl
        // נשאר פיזי גם ב-Mac, ולכן התוויות קבועות ולא עוברות formatShortcut.
        SettingsCard(
          cardId: 'shortcuts.fixed',
          title: context.settingsText('קיצורים קבועים'),
          subtitle: context.settingsText(
            'תלוי במסך, במיקוד ובהגדרות',
          ),
          children: [
            for (final (icon, title, keys) in [
              (
                FluentIcons.arrow_next_24_regular,
                context.settingsText('הכרטיסייה הבאה'),
                'CTRL + TAB',
              ),
              (
                FluentIcons.arrow_previous_24_regular,
                context.settingsText('הכרטיסייה הקודמת'),
                'CTRL + SHIFT + TAB',
              ),
              (
                FluentIcons.number_symbol_24_regular,
                context.settingsText('מעבר לכרטיסייה לפי מיקומה'),
                'CTRL + 1–8',
              ),
              (
                FluentIcons.tabs_24_regular,
                context.settingsText('הכרטיסייה האחרונה'),
                'CTRL + 9',
              ),
              (
                FluentIcons.text_header_1_24_regular,
                context.settingsText('הכותרת העליונה הבאה'),
                'ALT + 1',
              ),
              (
                FluentIcons.text_header_1_24_regular,
                context.settingsText('הכותרת העליונה הקודמת'),
                'ALT + SHIFT + 1',
              ),
              (
                FluentIcons.full_screen_maximize_24_regular,
                context.settingsText('מסך מלא'),
                'F11',
              ),
              (
                FluentIcons.full_screen_minimize_24_regular,
                context.settingsText('יציאה ממסך מלא'),
                'ESC',
              ),
            ])
              SettingsActionTile.text(
                icon: icon,
                title: title,
                actions: [MetaChip(label: keys)],
              ),
          ],
        ),

        // ── תצוגת ספר ─────────────────────────────────────────────────
        SettingsCard(
          cardId: 'shortcuts.book',
          title: context.settingsText('תצוגת ספר'),
          children: _onlyConfigured(currentValues, [
            _ShortcutTile(
              settingKey: ShortcutValidator.currentWindowSearchKey,
              label: context.settingsText('חיפוש בספר הפתוח'),
              subtitle: context.settingsText(
                'משמש לחיפוש מהיר במסכי ספרים פתוחים',
              ),
              icon: OtzariaIcons.search_in_book_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-print',
              label: context.settingsText('הדפסה'),
              icon: FluentIcons.print_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-add-bookmark',
              label: context.settingsText('הוסף סימניה'),
              icon: FluentIcons.bookmark_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-save-group-bookmark',
              label: context.settingsText('שמור סימניה לכל הספרים הפתוחים'),
              icon: FluentIcons.bookmark_multiple_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-add-note',
              label: context.settingsText('הוספת הערה'),
              icon: FluentIcons.note_add_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.markerHighlightKey,
              label: context.settingsText('סימון הטקסט שנבחר במרקר'),
              subtitle: context.settingsText('בצבע ברירת המחדל של המרקר'),
              icon: FluentIcons.highlight_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.reportErrorKey,
              label: context.settingsText('דווח על טעות בספר'),
              subtitle: context.settingsText(
                'פועל כשיש טקסט מסומן או קטע נבחר',
              ),
              icon: FluentIcons.error_circle_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.refreshBookKey,
              label: context.settingsText('רענון ספר אישי'),
              subtitle: context.settingsText(
                'טוען מחדש ספר אישי פתוח אחרי שינוי בקובץ שלו, ובמסך הספרייה את כל הספרייה',
              ),
              icon: FluentIcons.arrow_sync_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.toggleAutoScrollKey,
              label: context.settingsText('גלילה אוטומטית (הפעלה/עצירה)'),
              subtitle: context.settingsText(
                'מתחיל מהמיקום של הסמן; הזזת הסמן קובעת כיוון ומהירות',
              ),
              icon: FluentIcons.arrow_autofit_height_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-close-tab',
              label: context.settingsText('סגור ספר נוכחי'),
              icon: FluentIcons.dismiss_circle_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-close-all-tabs',
              label: context.settingsText('סגור כל הספרים'),
              icon: FluentIcons.dismiss_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.lastViewedTabKey,
              label: context.settingsText('חזרה לכרטיסייה האחרונה שנצפתה'),
              subtitle: context.settingsText(
                'מעבר לכרטיסייה שהייתה פעילה לפני הנוכחית',
              ),
              icon: FluentIcons.arrow_swap_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-restore-closed-tab',
              label: context.settingsText('פתח כרטיסייה אחרונה שנסגרה'),
              icon: FluentIcons.arrow_undo_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-search-tabs',
              label: context.settingsText('חיפוש כרטיסיות'),
              icon: FluentIcons.chevron_down_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-toggle-nav-pane',
              label: context.settingsText('פתח/סגור חלונית ניווט'),
              icon: FluentIcons.panel_left_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-toggle-commentators-pane',
              label: context.settingsText('פתח/סגור חלונית מפרשים'),
              icon: FluentIcons.panel_right_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-toggle-pdf-view',
              label: context.settingsText('החלף מצב תצוגה (PDF/טקסט)'),
              icon: OtzariaIcons.book_pdf_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.zoomInKey,
              label: context.settingsText('הגדלת הטקסט / התצוגה'),
              icon: FluentIcons.zoom_in_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.zoomOutKey,
              label: context.settingsText('הקטנת הטקסט / התצוגה'),
              icon: FluentIcons.zoom_out_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.zoomResetKey,
              label: context.settingsText('איפוס גודל הטקסט / התצוגה'),
              icon: FluentIcons.arrow_reset_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.fitPdfViewKey,
              label: context.settingsText('התאם לרוחב / לעמוד שלם (PDF)'),
              icon: FluentIcons.page_fit_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.goToPdfPageKey,
              label: context.settingsText('עבור לעמוד (PDF)'),
              icon: FluentIcons.document_page_number_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.previousPdfLocationKey,
              label: context.settingsText('חזרה למיקום הקודם'),
              icon: FluentIcons.arrow_left_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.nextPdfLocationKey,
              label: context.settingsText('מעבר קדימה למיקום הבא'),
              icon: FluentIcons.arrow_right_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.findNextKey,
              label: context.settingsText('תוצאת החיפוש הבאה'),
              icon: FluentIcons.chevron_down_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.findPreviousKey,
              label: context.settingsText('תוצאת החיפוש הקודמת'),
              icon: FluentIcons.chevron_up_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-open-commentators-tab',
              label: context.settingsText('פתח כרטיסיית מפרשים'),
              icon: FluentIcons.open_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.toggleAllCommentariesKey,
              label: context.settingsText('הרחב/כווץ את כל המפרשים'),
              icon: FluentIcons.arrow_expand_all_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-prev-toc',
              label: context.settingsText('הדף/פרק הקודם'),
              icon: FluentIcons.chevron_double_left_20_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-next-toc',
              label: context.settingsText('הדף/פרק הבא'),
              icon: FluentIcons.chevron_double_right_20_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-prev-segment',
              label: context.settingsText('הקטע הקודם'),
              icon: FluentIcons.chevron_up_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-next-segment',
              label: context.settingsText('הקטע הבא'),
              icon: FluentIcons.chevron_down_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.prevTocReaderKey,
              label: context.settingsText('הדף/פרק הקודם (באזור הקריאה)'),
              icon: FluentIcons.chevron_double_left_20_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.nextTocReaderKey,
              label: context.settingsText('הדף/פרק הבא (באזור הקריאה)'),
              icon: FluentIcons.chevron_double_right_20_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.prevSegmentReaderKey,
              label: context.settingsText('הקטע הקודם (באזור הקריאה)'),
              icon: FluentIcons.chevron_up_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.nextSegmentReaderKey,
              label: context.settingsText('הקטע הבא (באזור הקריאה)'),
              icon: FluentIcons.chevron_down_24_regular,
              allShortcuts: _shortcutsList,
            ),
          ]),
        ),

        // ── לוח שנה ושמור וזכור ───────────────────────────────────────
        SettingsCard(
          cardId: 'shortcuts.calendar',
          title: context.settingsText('לוח שנה ושמור וזכור'),
          children: _onlyConfigured(currentValues, [
            _ShortcutTile(
              settingKey: 'key-shortcut-calendar-toggle-times',
              label: context.settingsText('לוח שנה: פתיחה/סגירה זמני היום'),
              icon: FluentIcons.clock_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-calendar-toggle-events',
              label: context.settingsText('לוח שנה: פתיחה/סגירה אירועים'),
              icon: OtzariaIcons.calendar_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-calendar-today',
              label: context.settingsText('לוח שנה: מעבר להיום'),
              icon: FluentIcons.calendar_today_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-calendar-create-event',
              label: context.settingsText('לוח שנה: יצירת אירוע'),
              icon: FluentIcons.calendar_add_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-calendar-toggle-view',
              label: context.settingsText('לוח שנה: מעבר בין תצוגות'),
              icon: FluentIcons.calendar_multiple_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: 'key-shortcut-shamor-zachor-cycle-filter',
              label: context.settingsText('שמור וזכור: מעבר בין הסינונים'),
              icon: FluentIcons.filter_24_regular,
              allShortcuts: _shortcutsList,
            ),
          ]),
        ),

        // ── תיקון קוראים ──────────────────────────────────────────────
        SettingsCard(
          title: context.settingsText('תיקון קוראים'),
          children: _onlyConfigured(currentValues, [
            _ShortcutTile(
              settingKey: ShortcutValidator.tikkunPrevPageKey,
              label: context.settingsText('תיקון קוראים: העמוד הקודם'),
              icon: FluentIcons.arrow_previous_24_regular,
              allShortcuts: _shortcutsList,
            ),
            _ShortcutTile(
              settingKey: ShortcutValidator.tikkunNextPageKey,
              label: context.settingsText('תיקון קוראים: העמוד הבא'),
              icon: FluentIcons.arrow_next_24_regular,
              allShortcuts: _shortcutsList,
            ),
          ]),
        ),

        // ── פתיחת כלים (אופציונלי) — מוצג רק כשהוגדר קיצור לכלי אחד לפחות ──
        if (openToolTiles.isNotEmpty) ...[
          SettingsCard(
            cardId: 'shortcuts.open_tools',
            title: context.settingsText('פתיחת כלים'),
            subtitle: context.settingsText(
              'קיצורים לפתיחה מהירה של כלי מתוך מסך הכלים',
            ),
            children: openToolTiles,
          ),
        ],

        // ── פתיחת תוספים (אופציונלי) — מוצג רק כשהוגדר קיצור לתוסף אחד לפחות ──
        if (openPluginTiles.isNotEmpty) ...[
          SettingsCard(
            title: context.settingsText('פתיחת תוספים'),
            subtitle: context.settingsText(
              'קיצורים לפתיחה מהירה של תוסף מותקן',
            ),
            children: openPluginTiles,
          ),
        ],

        // ── העתקת קישורים (אופציונלי) — מוצג רק כשהוגדר קיצור אחד לפחות ──
        if (copyLinkTiles.isNotEmpty) ...[
          SettingsCard(
            cardId: 'shortcuts.copy_links',
            title: context.settingsText('העתקת קישורים'),
            subtitle: context.settingsText(
              'קיצורים להעתקת קישור ישיר לספר, למקטע/לעמוד ולהדגשות',
            ),
            children: copyLinkTiles,
          ),
        ],

        if (pluginShortcutTiles.isNotEmpty) ...[
          SettingsCard(
            title: context.settingsText('קיצורי תוספים'),
            subtitle: context.settingsText(
              'קיצורי מקלדת שתוספים הוסיפו: פקודות שלהם או פעולות תפריט '
              'הלחיצה הימנית על טקסט',
            ),
            children: pluginShortcutTiles,
          ),
        ],

        // ── קיצורים דינמיים: פעולה + פרמטרים שהמשתמש מגדיר ──────────────
        SettingsCard(
          cardId: 'shortcuts.dynamic',
          title: context.settingsText('קיצורים דינמיים'),
          subtitle: context.settingsText(
            'קיצור לפעולה שאתה מגדיר בעצמך: שינוי ניקוד/טעמים/פיסוק בכרטיסייה, '
            'או העתקה עם תצוגה שונה',
          ),
          children: [
            for (final shortcut in dynamicShortcuts)
              SettingsActionTile.text(
                icon: FluentIcons.flash_24_regular,
                title: shortcut.describe(),
                subtitle: shortcut.key.isEmpty
                    ? context.settingsText('לא הוגדר')
                    : ShortcutHelper.formatShortcutForDisplay(shortcut.key),
                subtitleColor:
                    ShortcutValidator.hasConflict(shortcut.settingKey)
                    ? Theme.of(context).colorScheme.error
                    : null,
                actions: [
                  ActionButton.neutral(
                    text: context.settingsText('ערוך'),
                    onPressed: () => _editDynamicShortcut(context, shortcut),
                  ),
                  ActionButton.warningSoft(
                    text: context.settingsText('מחק'),
                    onPressed: () =>
                        DynamicShortcutRegistry.instance.remove(shortcut.id),
                  ),
                ],
              ),
            SettingsActionTile.text(
              icon: FluentIcons.add_24_regular,
              title: context.settingsText('הוסף קיצור דינמי'),
              actions: [
                ActionButton.recommended(
                  text: context.settingsText('הוסף'),
                  onPressed: () => _editDynamicShortcut(context, null),
                ),
              ],
            ),
          ],
        ),

        // ── פעולות זמינות להגדרת קיצור ────────────────────────────────
        if (unconfiguredKeys.isNotEmpty) ...[
          SettingsCard(
            cardId: ShortcutsSettingsTab.availableActionsCardId,
            title: context.settingsText('פעולות זמינות לקיצור'),
            subtitle: context.settingsText(
              'פעולות הקיימות באפליקציה ועדיין לא הוגדר להן קיצור מקלדת',
            ),
            children: [
              SettingsActionTile.text(
                icon: FluentIcons.add_24_regular,
                title: context.settingsText('הוסף קיצור לפעולה זמינה'),
                subtitle: context.settingsText(
                  '{count} פעולות זמינות',
                  args: {'count': unconfiguredKeys.length},
                ),
                actions: [
                  ActionButton.recommended(
                    text: context.settingsText('הוסף קיצור'),
                    onPressed: () => _addShortcut(context, unconfiguredKeys),
                  ),
                ],
              ),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _editDynamicShortcut(
    BuildContext context,
    DynamicShortcut? existing,
  ) async {
    final saved = await showDynamicShortcutDialog(context, initial: existing);
    if (saved != null) DynamicShortcutRegistry.instance.put(saved);
  }

  /// משאיר רק טיילים של קיצורים שכבר הוגדר להם ערך לא-ריק.
  /// קיצורים ללא ערך מוצגים תחת "פעולות זמינות לקיצור".
  List<Widget> _onlyConfigured(
    Map<String, String?> currentValues,
    List<Widget> tiles,
  ) {
    return [
      for (final tile in tiles)
        if (tile is! _ShortcutTile)
          tile
        else if ((ShortcutValidator.getShortcutValue(tile.settingKey) ?? '')
            .isNotEmpty)
          tile._withCurrentValues(currentValues),
    ];
  }

  Future<void> _addShortcut(
    BuildContext context,
    List<String> unconfiguredKeys, {
    String? initialKey,
  }) async {
    final settingsBloc = context.read<SettingsBloc>();

    final selectedKey =
        initialKey ??
        await showDialogUntilTornDown<String>(
          context: context,
          builder: settingsDialogBuilder(
            context,
            (_) => _PickActionDialog(actionKeys: unconfiguredKeys),
          ),
        );
    if (selectedKey == null || !context.mounted) return;

    final shortcut = await showDialogUntilTornDown<String>(
      context: context,
      builder: settingsDialogBuilder(
        context,
        (_) => CustomShortcutDialog(
          actionName: ShortcutValidator.shortcutNames[selectedKey],
        ),
      ),
    );
    if (shortcut == null || shortcut.isEmpty || !context.mounted) return;

    // חישוב קונפליקטים *לפני* שליחת UpdateShortcut: הוא אסינכרוני (ה-bloc
    // עושה await על repository.updateShortcut), ולכן checkConflicts שירוץ
    // אחריו עלול לקרוא ערכים ישנים מ-Settings ולפספס כפילות.
    final conflictingNames = <String>[];
    for (final key in ShortcutValidator.shortcutKeys) {
      if (key == selectedKey) continue;
      if (ShortcutValidator.canShareShortcut(selectedKey, key)) continue;
      final existingValue = ShortcutValidator.getShortcutValue(key) ?? '';
      if (existingValue == shortcut) {
        conflictingNames.add(ShortcutValidator.shortcutNames[key] ?? key);
      }
    }

    if (conflictingNames.isNotEmpty) {
      UiSnack.showError(
        SettingsMessages.shortcutAlreadyInUse(conflictingNames.join(', ')),
      );
      return;
    }

    settingsBloc.add(UpdateShortcut(selectedKey, shortcut));
  }

  Future<void> _resetShortcuts(BuildContext context) async {
    final confirmed = await showWarningDialog(
      context: context,
      title: context.settingsText('איפוס קיצורי מקשים?'),
      content: context.settingsText(
        'כל קיצורי המקשים המותאמים אישית יאופסו לברירת המחדל.',
      ),
      subtitle: context.settingsText('פעולה זו אינה הפיכה!'),
    );
    if (confirmed == true && context.mounted) {
      context.read<SettingsBloc>().add(ResetShortcuts());
      UiSnack.showSuccess(SettingsMessages.shortcutsReset);
    }
  }
}

// ── _ShortcutTile ─────────────────────────────────────────────────────────────
class _ShortcutTile extends StatelessWidget {
  final String settingKey;
  final String label;
  final String? subtitle;
  final IconData icon;

  /// הגדלת האייקון בתוך תא של 24px. אייקוני החיפוש של פלואנט מציירים עדשה
  /// קטנה מזו של אייקוני החיפוש של אוצריא, ולכן מוגדלים כדי שכל משפחת
  /// החיפוש תיראה בגודל של "איתור".
  final double iconScale;
  final Map<String, String> allShortcuts;
  final Map<String, String?>? currentValues;

  const _ShortcutTile({
    required this.settingKey,
    required this.label,
    this.subtitle,
    required this.icon,
    this.iconScale = 1,
    required this.allShortcuts,
    this.currentValues,
  });

  _ShortcutTile _withCurrentValues(Map<String, String?> values) =>
      _ShortcutTile(
        settingKey: settingKey,
        label: label,
        subtitle: subtitle,
        icon: icon,
        iconScale: iconScale,
        allShortcuts: allShortcuts,
        currentValues: values,
      );

  @override
  Widget build(BuildContext context) {
    return DefaultTextStyle(
      style: DefaultTextStyle.of(
        context,
      ).style.merge(AppTextStyles.settingTitle),
      child: ShortcutDropDownTile(
        settingKey: settingKey,
        title: label,
        subtitle: subtitle,
        selected: ShortcutValidator.defaultShortcuts[settingKey] ?? '',
        allShortcuts: allShortcuts,
        currentValues: currentValues,
        leading: iconScale == 1
            ? RtlIcon(icon)
            : SizedBox.square(
                dimension: 24,
                child: OverflowBox(
                  minWidth: 24 * iconScale,
                  maxWidth: 24 * iconScale,
                  minHeight: 24 * iconScale,
                  maxHeight: 24 * iconScale,
                  child: RtlIcon(icon, size: 24 * iconScale),
                ),
              ),
      ),
    );
  }
}

// ── _PickActionDialog ────────────────────────────────────────────────────────
/// דיאלוג לבחירת פעולה מתוך רשימת הפעולות הזמינות להגדרת קיצור.
/// מחזיר את ה-`settingKey` שנבחר ([ShortcutValidator.shortcutKeys]),
/// או null אם בוטל.
///
/// הקומפוננטות הקנוניות ב-`app_dialogs.dart` (SingleActionDialog וכו') בנויות
/// סביב כפתור confirm/cancel — לא מתאימות ל-picker שבו כל פריט הוא הפעולה
/// עצמה, ולכן [AppDialogFrame] בגודל small עם כפתור ביטול בלבד.
class _PickActionDialog extends StatelessWidget {
  final List<String> actionKeys;

  const _PickActionDialog({required this.actionKeys});

  @override
  Widget build(BuildContext context) {
    return AppDialogFrame(
      title: context.settingsText('בחר פעולה להוספת קיצור'),
      icon: FluentIcons.keyboard_24_regular,
      size: AppDialogSize.small,
      actions: [
        ActionButton.neutral(
          text: context.settingsText('ביטול'),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
      child: AppCard(
        child: ListView.separated(
          shrinkWrap: true,
          itemCount: actionKeys.length,
          separatorBuilder: (context, _) => Divider(
            height: 1,
            color: listDialogRowDivider(context).color,
          ),
          itemBuilder: (context, i) {
            final key = actionKeys[i];
            final name = ShortcutValidator.shortcutNames[key] ?? key;
            return ListTile(
              title: Text(name),
              trailing: const Icon(FluentIcons.chevron_right_24_regular),
              onTap: () => Navigator.of(context).pop(key),
            );
          },
        ),
      ),
    );
  }
}
