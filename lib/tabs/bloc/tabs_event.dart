import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:otzaria/plugins/services/plugin_tab_info.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';

abstract class TabsEvent extends Equatable {
  const TabsEvent();

  @override
  List<Object?> get props => [];
}

class AddTab extends TabsEvent {
  final OpenedTab tab;
  // אם true – הטאב נכנס סמוך לטאב הנוכחי (cross-reference מתוך ספר פתוח).
  // אחרת – נוסף בסוף רשימת הטאבים, כברירת מחדל לפתיחת ספר חדש.
  final bool insertAdjacent;

  /// מיקום מפורש ברצועה, למשל בהעברה מחלון אחר.
  final int? index;

  /// מוסיף אחרי המקור בעת ההכנסה. אם המקור נסגר, העותק לא ייפתח.
  final OpenedTab? insertAfter;

  /// פתיחה ברקע ("פתח בכרטיסייה חדשה"): הטאב נוסף אך המשתמש נשאר על הנוכחי.
  final bool inBackground;

  const AddTab(
    this.tab, {
    this.insertAdjacent = false,
    this.inBackground = false,
    this.index,
    this.insertAfter,
  }) : assert(index == null || insertAfter == null);

  @override
  List<Object?> get props => [
    tab,
    insertAdjacent,
    inBackground,
    index,
    insertAfter,
  ];
}

class OpenOrFocusTab extends TabsEvent {
  final OpenedTab tab;
  final String? targetTitle;
  final bool insertAdjacent;

  /// נווט לחלונית החיה הזו בלבד. אם נסגרה, אין לפתוח כרטיסייה במקומה.
  final OpenedTab? targetPane;

  /// רשומת היסטוריה ממוקדת לפי מקום הקריאה, גם כשכותרות המקומות זהות.
  final bool matchHistorySlot;

  /// מנווט את הטאב הממוחזר למיקום הנכנס כשנבחר יעד מפורש בסימניה או קישור.
  final bool navigateToPositionIfReused;

  /// עם [navigateToPositionIfReused]: ממחזר רק טאב שעומד באותה כותרת מיקום,
  /// ואחרת נפתח טאב חדש כדי לא להזיז מקום קריאה בספר פתוח (#6798).
  final bool reuseOnlyAtSameLocation;

  /// מאפשר למקד לפי זהות הספר גם כשאין יעד גלילה ידוע.
  final bool matchBookOnly;

  /// פתיחה ברקע: תמיד טאב חדש (בלי מיקוד טאב קיים), והמשתמש נשאר על הנוכחי.
  final bool inBackground;

  const OpenOrFocusTab(
    this.tab, {
    this.targetTitle,
    this.targetPane,
    this.insertAdjacent = false,
    this.navigateToPositionIfReused = false,
    this.reuseOnlyAtSameLocation = false,
    this.matchBookOnly = false,
    this.matchHistorySlot = false,
    this.inBackground = false,
  });

  @override
  List<Object?> get props => [
    tab,
    targetTitle,
    targetPane,
    insertAdjacent,
    navigateToPositionIfReused,
    reuseOnlyAtSameLocation,
    matchBookOnly,
    matchHistorySlot,
    inBackground,
  ];
}

/// החלפת טאב או חלונית בטאב אחר באותו מיקום (סיום רזולוציה, טעינה מחדש).
class ReplaceTab extends TabsEvent {
  final OpenedTab oldTab;
  final OpenedTab newTab;

  const ReplaceTab({required this.oldTab, required this.newTab});

  @override
  List<Object?> get props => [oldTab, newTab];
}

class ReplaceAllTabs extends TabsEvent {
  final List<OpenedTab> tabs;
  final int currentTabIndex;

  /// צד החלונית הפעילה בטאב שב-[currentTabIndex] (`'right'`/`'left'`),
  /// או `null` כשאין — ואז החלונית הפעילה נופלת ל-`panes.first`.
  final String? activePane;

  const ReplaceAllTabs(this.tabs, this.currentTabIndex, {this.activePane});

  @override
  List<Object?> get props => [tabs, currentTabIndex, activePane];
}

class SaveTabs extends TabsEvent {
  const SaveTabs();

  @override
  List<Object?> get props => [];
}

class RemoveTab extends TabsEvent {
  final OpenedTab tab;

  const RemoveTab(this.tab);

  @override
  List<Object?> get props => [tab];
}

/// סגירה של כרטיסיות התוספים [pluginIds], שהמשתמש השבית או הסיר (#7883) —
/// גם מוצמדות, וגם חלונית בטאב מפוצל (האחות נשארת).
///
/// שונה מ-[RemoveTab]: הסגירה לא נרשמת בהיסטוריית הסגירות (Ctrl+Shift+T), כי
/// היא לא סגירה של המשתמש, וגם רשומות ישנות של אותם תוספים יוצאות מההיסטוריה —
/// אחרת השחזור היה מחזיר כרטיסייה של תוסף מושבת.
///
/// [seq] — הרשומה האחרונה ביומן סגירות התוספים שהגיזום הזה מכסה
/// (`TabsBloc.pluginClosureSeq`).
class PrunePluginTabs extends TabsEvent {
  final Set<String> pluginIds;
  final int? seq;

  const PrunePluginTabs(this.pluginIds, {this.seq});

  @override
  List<Object?> get props => [pluginIds, seq];
}

/// סגירת קבוצת כרטיסיות בפעולה אחת (בחירה מרובה בשורת הכרטיסיות).
class RemoveTabs extends TabsEvent {
  final List<OpenedTab> tabs;

  const RemoveTabs(this.tabs);

  @override
  List<Object?> get props => [tabs];
}

/// צירוף/הסרה של כרטיסיה מהבחירה המרובה (Ctrl/Cmd+לחיצה).
class ToggleTabSelection extends TabsEvent {
  final OpenedTab tab;

  const ToggleTabSelection(this.tab);

  @override
  List<Object?> get props => [tab];
}

/// בחירת טווח מהכרטיסיה הפעילה עד [tab] (Shift+לחיצה).
class SelectTabRange extends TabsEvent {
  final OpenedTab tab;

  const SelectTabRange(this.tab);

  @override
  List<Object?> get props => [tab];
}

class ClearTabSelection extends TabsEvent {
  const ClearTabSelection();
}

class CloseCurrentTab extends TabsEvent {
  const CloseCurrentTab();

  @override
  List<Object?> get props => [];
}

class RestoreLastClosedTab extends TabsEvent {
  const RestoreLastClosedTab();

  @override
  List<Object?> get props => [];
}

/// משחזר כרטיסיה מסוימת מרשימת הנסגרות לאחרונה, לפי המופע שנשמר בה
/// (`TabsBloc.recentlyClosedTabs`).
class RestoreClosedTab extends TabsEvent {
  final OpenedTab tab;

  const RestoreClosedTab(this.tab);

  @override
  List<Object?> get props => [tab];
}

/// מנקה את רשימת הכרטיסיות שנסגרו לאחרונה
/// (`TabsBloc.recentlyClosedTabs`) ומשחרר את המופעים השמורים בה.
class ClearRecentlyClosedTabs extends TabsEvent {
  const ClearRecentlyClosedTabs();

  @override
  List<Object?> get props => [];
}

class SetCurrentTab extends TabsEvent {
  final int index;

  /// חלונית בכרטיסייה המשולבת שתהפוך לפעילה; `null` משאיר את הקיימת.
  final OpenedTab? pane;

  /// יעד יציב כאשר המיקום עשוי להשתנות עד שהאירוע מטופל.
  final String? targetTabId;

  const SetCurrentTab(this.index, {this.pane, this.targetTabId});

  @override
  List<Object?> get props => [index, pane, targetTabId];
}

class CloseAllTabs extends TabsEvent {}

/// חלון שהוחזר לשימוש מאמץ כרטיסיה שנגררה אליו, במקום כל מה שהיה בו.
///
/// ⚠️ **אירוע אחד, ולא [CloseAllTabs] ואחריו [AddTab]:** במצב הביניים של אפס
/// כרטיסיות `ReadingScreen` מציג את מסך הפתיחה במקום את הכרטיסיה שנגררה.
///
/// הכרטיסיות המוצמדות נשמרות, בדיוק כמו ב-[CloseAllTabs].
class AdoptTab extends TabsEvent {
  const AdoptTab(this.tab);

  final OpenedTab tab;

  @override
  List<Object?> get props => [tab];
}

class CloseOtherTabs extends TabsEvent {
  final OpenedTab keepTab;

  /// הכרטיסיות שנבדקו באישור הסגירה, לפני שהרשימה יכלה להשתנות.
  final Set<OpenedTab>? confirmedTabs;

  const CloseOtherTabs(this.keepTab, {this.confirmedTabs});

  @override
  List<Object?> get props => [keepTab, confirmedTabs];
}

class CloneTab extends TabsEvent {
  final OpenedTab tab;

  const CloneTab(this.tab);

  @override
  List<Object?> get props => [tab];
}

class MoveTab extends TabsEvent {
  final OpenedTab tab;
  final int newIndex;

  const MoveTab(this.tab, this.newIndex);

  @override
  List<Object?> get props => [tab, newIndex];
}

class NavigateToLastViewedTab extends TabsEvent {}

class NavigateToNextTab extends TabsEvent {}

class NavigateToPreviousTab extends TabsEvent {}

class LoadTabs extends TabsEvent {}

/// ממפה נתיבי קבצים של הטאבים הפתוחים מתיקיית ספרייה ישנה לחדשה, אחרי
/// העברת מיקום הספרייה, כדי שספרי PDF/DOCX פתוחים ייטענו מהמיקום החדש.
///
/// [completer] מאפשר להמתין לסיום ה-handler (עדכון הזיכרון + שמירה ל-Hive)
/// לפני שממשיכים לרענון, כדי שלא ייווצר race שבו שמירת הטאבים בעת ה-dispose
/// תדרוס את המיפוי עם הנתיב הישן. מוחרג מ-props (לא משפיע על שוויון האירוע).
class RemapBookPaths extends TabsEvent {
  final String fromDir;
  final String toDir;
  final Completer<void>? completer;

  const RemapBookPaths(this.fromDir, this.toDir, {this.completer});

  @override
  List<Object?> get props => [fromDir, toDir];
}

/// אחרי בניית הקטלוג: טאבים ששוחזרו בכותרת ספר שהקטלוג תיקן נבנים מחדש.
class RefreshCatalogTitles extends TabsEvent {
  const RefreshCatalogTitles();

  @override
  List<Object?> get props => [];
}

/// שינוי כותרת של טאב פתוח (גם חלונית בתוך טאב מפוצל) בלי להחליף אותו.
class RenameTab extends TabsEvent {
  final OpenedTab tab;
  final String title;

  const RenameTab(this.tab, this.title);

  @override
  List<Object?> get props => [tab, title];
}

/// כותרת וטולטיפ שתוסף קבע לכרטיסיה שלו (`ui.setTabInfo`).
class SetPluginTabInfo extends TabsEvent {
  final ToolTab tab;
  final PluginTabInfoUpdate update;

  const SetPluginTabInfo(this.tab, this.update);

  @override
  List<Object?> get props => [tab, update];
}

class TogglePinTab extends TabsEvent {
  final OpenedTab tab;

  /// בחירה מרובה ש-[tab] בתוכה: כולן מקבלות את המצב החדש של [tab].
  final List<OpenedTab> group;

  const TogglePinTab(this.tab, {this.group = const []});

  @override
  List<Object?> get props => [tab, group];
}

/// מיזוג שני טאבים פתוחים לטאב אחד המציג אותם זה לצד זה.
///
/// שניהם יוצאים משורת הכרטיסיות והטאב המפוצל נכנס במקומם, בלי לשכפל אותם —
/// כך מיקום הקריאה בכל אחד מהם נשמר.
class CreateCombinedTab extends TabsEvent {
  /// הטאב שיוצג בחלונית הראשונה (הימנית ב-RTL).
  final OpenedTab rightTab;

  /// הטאב שיוצג בחלונית השנייה (השמאלית ב-RTL).
  final OpenedTab leftTab;

  const CreateCombinedTab({required this.rightTab, required this.leftTab});

  @override
  List<Object?> get props => [rightTab, leftTab];
}

/// פתיחת [tab] כחלונית נוספת בטאב הנוכחי, במקום ככרטיסייה חדשה.
///
/// הטאב הנוכחי נשאר במקומו כחלונית הימנית (ב-RTL) והחדש נכנס לצידו.
class OpenTabInSidePane extends TabsEvent {
  final OpenedTab tab;

  /// בפתיחה מתוך קריאה, הטאב חייב להישאר פעיל עד לפיצול.
  final OpenedTab? fromTab;

  /// The current tab's share of the width.
  final double splitRatio;

  const OpenTabInSidePane(this.tab, {this.fromTab, this.splitRatio = 0.5});

  @override
  List<Object?> get props => [tab, fromTab, splitRatio];
}

/// פירוק טאב מפוצל לשתי כרטיסיות עצמאיות.
class ExpandCombinedTab extends TabsEvent {
  final int tabIndex;
  const ExpandCombinedTab(this.tabIndex);

  @override
  List<Object?> get props => [tabIndex];
}

/// חלקה של החלונית הראשונה מרוחב הטאב המפוצל הנוכחי.
class UpdateSplitRatio extends TabsEvent {
  final double ratio;

  const UpdateSplitRatio(this.ratio);

  @override
  List<Object?> get props => [ratio];
}

/// החלפת הצדדים בטאב מפוצל.
class SwapSideBySideTabs extends TabsEvent {
  /// הטאב שצדדיו יוחלפו. `null` = הטאב הפעיל.
  final int? tabIndex;

  const SwapSideBySideTabs({this.tabIndex});

  @override
  List<Object?> get props => [tabIndex];
}

/// סימון החלונית שהמשתמש עובד בה בטאב הנוכחי.
///
/// נשלח בלחיצה בתוך חלונית. הפוקוס, ניווט מסימניה ושכבת התוספים נגזרים ממנה —
/// בלעדיה כל חלוניות הטאב נחשבו "בחזית" והתחרו על פוקוס המקלדת.
///
/// החלונית עצמה ולא נתיבה: נתיב מתיישן בכל שינוי מבנה.
class SetActivePane extends TabsEvent {
  final OpenedTab pane;

  const SetActivePane(this.pane);

  @override
  List<Object?> get props => [pane];
}

/// סגירת חלונית אחת מטאב מפוצל; אחותה נשארת ככרטיסייה רגילה במקומו.
class ClosePane extends TabsEvent {
  /// החלונית עצמה ולא מיקומה: מיקום מתיישן בכל שינוי בשורת הכרטיסיות.
  final OpenedTab pane;

  const ClosePane(this.pane);

  @override
  List<Object?> get props => [pane];
}

/// הוצאת חלונית מטאב מפוצל חזרה לשורת הכרטיסיות, במיקום ההכנסה שנבחר.
///
/// אחות החלונית תופסת את מקום הטאב המפוצל, והחלונית עצמה — בזהותה, כדי
/// לשמר את מצב הקריאה — נכנסת ככרטיסייה עצמאית ב-[insertIndex].
class DetachPane extends TabsEvent {
  /// החלונית עצמה ולא מיקומה: מיקום מתיישן בכל שינוי בשורת הכרטיסיות.
  final OpenedTab pane;

  /// מיקום ההכנסה בשורת הכרטיסיות (0 עד אורך הרשימה).
  final int insertIndex;

  const DetachPane(this.pane, {required this.insertIndex});

  @override
  List<Object?> get props => [pane, insertIndex];
}
