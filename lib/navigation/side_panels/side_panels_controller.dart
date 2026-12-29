import 'package:flutter/widgets.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/search/models/search_configuration.dart'
    show SearchMode;
import 'package:otzaria/tabs/models/searching_tab.dart';

/// החלוניות שנפתחות מסרגל הניווט ומעל אזור התוכן. בכל חלון מוצגת אחת בלבד.
enum SidePanel { library, findRef, search, tools, extensions }

/// מה חלונית החיפוש מתבקשת לעשות; בלי ערכים זהו חיפוש חדש.
@immutable
class SearchPanelRequest {
  const SearchPanelRequest({
    this.existingTab,
    this.editTab,
    this.initialSearchMode,
  });

  /// כרטיסיית חיפוש ריקה שהחיפוש ממלא.
  final SearchingTab? existingTab;

  /// כרטיסיית תוצאות שהחיפוש שלה נערך במקומו.
  final SearchingTab? editTab;

  final SearchMode? initialSearchMode;
}

/// איזו חלונית פתוחה בחלון, ולפי איזו בקשה. מופע אחד לכל [AppWindowKeys].
class SidePanelsController extends ChangeNotifier {
  SidePanelsController._();

  static final _perWindow = Expando<SidePanelsController>();

  static SidePanelsController forWindow(AppWindowKeys keys) =>
      _perWindow[keys] ??= SidePanelsController._();

  /// הבקר של החלון ש-[context] יושב בו.
  static SidePanelsController of(BuildContext context) =>
      forWindow(AppWindowKeys.of(context));

  /// הבקר של החלון הנוכחי, למי שאין לו `BuildContext`.
  static SidePanelsController get current => forWindow(AppWindowKeys.current);

  SidePanel? _panel;
  SearchPanelRequest _searchRequest = const SearchPanelRequest();
  int _session = 0;

  /// נקרא לפני כל פתיחה; false מבטל אותה (דיאלוג פתוח שאינו מוכן להיסגר).
  bool Function()? beforeOpen;

  /// תוכן עם עמוד משנה חוזר בו שלב אחד ומחזיר true; נקבע מחדש בכל פתיחה.
  bool Function()? contentBack;

  /// החלונית הפתוחה, או null.
  SidePanel? get panel => _panel;

  bool get isOpen => _panel != null;

  bool shows(SidePanel panel) => _panel == panel;

  SearchPanelRequest get searchRequest => _searchRequest;

  /// משתנה בכל פתיחה, כדי שתוכן החלונית ייבנה מחדש ולא ימשיך את הקודם.
  int get session => _session;

  /// פותח את [panel] במקום החלונית הפתוחה. אם היא כבר פתוחה — אין שינוי.
  void open(SidePanel panel) {
    if (_panel == panel) return;
    _show(panel, const SearchPanelRequest());
  }

  /// פותח את החיפוש לפי [request], גם אם חיפוש אחר כבר פתוח.
  void openSearch([SearchPanelRequest request = const SearchPanelRequest()]) =>
      _show(SidePanel.search, request);

  void toggle(SidePanel panel) => _panel == panel ? close() : open(panel);

  /// "חזור" של המערכת: עמוד משנה בחלונית נסגר לפני החלונית עצמה.
  void back() {
    if (contentBack?.call() ?? false) return;
    close();
  }

  void close() {
    if (_panel == null) return;
    _panel = null;
    notifyListeners();
  }

  void _show(SidePanel panel, SearchPanelRequest request) {
    if (beforeOpen?.call() == false) return;
    _panel = panel;
    contentBack = null;
    _searchRequest = request;
    _session++;
    notifyListeners();
  }
}

/// נמצא מעל תוכן של חלונית, כדי שהוא יוכל לסגור אותה ולדעת אם היא עוד פתוחה.
/// הרכיבים שמוצגים גם כדיאלוג וגם בחלונית פונים ל-[closeSurface].
class SidePanelScope extends InheritedWidget {
  const SidePanelScope({
    super.key,
    required this.controller,
    required this.session,
    required super.child,
  });

  final SidePanelsController controller;

  /// ה-[SidePanelsController.session] שהתוכן נבנה עבורו.
  final int session;

  /// null כשהרכיב אינו בתוך חלונית. בלי רישום תלות: קבוע לחיי התוכן.
  static SidePanelScope? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SidePanelScope>();

  /// false מרגע הסגירה, גם בזמן שהחלונית עוד מחליקה החוצה.
  bool get isOpen => controller.isOpen && controller.session == session;

  void close() {
    if (isOpen) controller.close();
  }

  /// סוגר את מה שמציג את [context]: החלונית, או הדיאלוג עם [result].
  static void closeSurface<T extends Object?>(
    BuildContext context, [
    T? result,
  ]) {
    final scope = maybeOf(context);
    if (scope != null) {
      scope.close();
    } else {
      Navigator.of(context).pop(result);
    }
  }

  /// כמו [closeSurface], לסגירה אחרי `await` שבו ה-context עלול להתנתק.
  static VoidCallback closerOf(BuildContext context) =>
      maybeOf(context)?.close ?? Navigator.of(context).pop;

  /// האם מה שמציג את [context] פתוח, ואין מעליו דיאלוג או תפריט.
  static bool isSurfaceActive(BuildContext context) {
    if (!context.mounted) return false;
    if (maybeOf(context) case final scope? when !scope.isOpen) return false;
    return ModalRoute.of(context)?.isCurrent ?? true;
  }

  @override
  bool updateShouldNotify(SidePanelScope oldWidget) =>
      controller != oldWidget.controller || session != oldWidget.session;
}
