import 'package:flutter/widgets.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/books.dart';

/// החלוניות שנפתחות מכפתורי פס הכותרת. בכל חלון מוצגת אחת בלבד.
enum TitleBarFlyout { history, bookmarks, workspaces }

/// איזו חלונית פתוחה בחלון, והאם היא נעוצה. מופע אחד לכל [AppWindowKeys].
class TitleBarFlyoutController extends ChangeNotifier {
  TitleBarFlyoutController._();

  static final _perWindow = Expando<TitleBarFlyoutController>();

  static TitleBarFlyoutController forWindow(AppWindowKeys keys) =>
      _perWindow[keys] ??= TitleBarFlyoutController._();

  /// הבקר של החלון ש-[context] יושב בו.
  static TitleBarFlyoutController of(BuildContext context) =>
      forWindow(AppWindowKeys.of(context));

  /// הבקר של החלון הנוכחי, למי שאין לו `BuildContext`.
  static TitleBarFlyoutController get current =>
      forWindow(AppWindowKeys.current);

  /// עד רוחב חלון זה (כולל) אין מקום לעמודה ולטקסט זה לצד זה.
  static const double _maxUndockableWindow = 760;

  /// מעל רוחב חלון זה העמודה רחבה יותר.
  static const double _maxNarrowDockWindow = 1200;

  /// רוחב העמודה הנעוצה לפי רוחב החלון. null — החלון צר מכדי לנעוץ.
  static double? dockWidthFor(double windowWidth) {
    if (windowWidth <= _maxUndockableWindow) return null;
    return windowWidth > _maxNarrowDockWindow ? 340 : 290;
  }

  /// הרוחב שהחלונית הנעוצה תופסת עכשיו בחלון ברוחב [windowWidth]; 0 כשאין.
  double dockedWidthIn(double windowWidth) =>
      _flyout != null && _isPinned ? dockWidthFor(windowWidth) ?? 0 : 0;

  final _anchorKeys = {
    for (final flyout in TitleBarFlyout.values)
      flyout: GlobalKey(debugLabel: 'titleBarFlyout.${flyout.name}'),
  };

  /// תפריט "עוד פעולות" שבטלפון, שממנו נפתחות כל החלוניות.
  final moreMenuAnchorKey = GlobalKey(debugLabel: 'titleBarFlyout.more');

  TitleBarFlyout? _flyout;
  bool _isPinned = false;
  Book? _bookFilter;
  BuildContext? _openedFrom;
  bool _newGroupRequested = false;

  /// החלונית הפתוחה, או null.
  TitleBarFlyout? get flyout => _flyout;

  /// נשמר גם במעבר בין החלוניות.
  bool get isPinned => _isPinned;

  /// האם החלונית מוצגת בפועל כעמודה. בחלון צר היא צפה גם כשהיא נעוצה.
  bool isDocked = false;

  /// הספר שהסימניות מסוננות לפיו, או null לכל הסימניות.
  Book? get bookFilter => _bookFilter;

  /// המפתח שעוטף את כפתור [flyout] בפס הכותרת.
  GlobalKey anchorKey(TitleBarFlyout flyout) => _anchorKeys[flyout]!;

  /// הכפתור שהחלונית נפתחת מתחתיו. null — אף כפתור אינו מורכב.
  BuildContext? get anchorContext {
    final openedFrom = _openedFrom;
    if (openedFrom != null && openedFrom.mounted) return openedFrom;
    return _anchorKeys[_flyout]?.currentContext ??
        moreMenuAnchorKey.currentContext;
  }

  void open(TitleBarFlyout flyout) => _show(flyout);

  void toggle(TitleBarFlyout flyout) =>
      _flyout == flyout && _bookFilter == null ? close() : _show(flyout);

  /// הסימניות של [book] בלבד, מתחת לכפתור [anchor].
  void toggleBookBookmarks(Book book, {BuildContext? anchor}) {
    final current = _bookFilter;
    if (_flyout == TitleBarFlyout.bookmarks &&
        current != null &&
        bookIdentity(current) == bookIdentity(book)) {
      close();
    } else {
      _show(TitleBarFlyout.bookmarks, bookFilter: book, openedFrom: anchor);
    }
  }

  /// פותח את הסימניות בעריכת סימנייה חדשה לכל הספרים הפתוחים.
  void openNewGroupBookmark() {
    _newGroupRequested = true;
    _show(TitleBarFlyout.bookmarks);
  }

  /// true פעם אחת אחרי [openNewGroupBookmark].
  bool takeNewGroupRequest() {
    final requested = _newGroupRequested;
    _newGroupRequested = false;
    return requested;
  }

  void togglePin() {
    _isPinned = !_isPinned;
    notifyListeners();
  }

  /// אחרי פתיחת פריט: עמודה נעוצה נשארת, וחלונית צפה נסגרת.
  void closeAfterOpening() {
    if (!isDocked) close();
  }

  void close() {
    if (_flyout == null) return;
    _flyout = null;
    _bookFilter = null;
    _openedFrom = null;
    _newGroupRequested = false;
    notifyListeners();
  }

  void _show(
    TitleBarFlyout flyout, {
    Book? bookFilter,
    BuildContext? openedFrom,
  }) {
    _flyout = flyout;
    _bookFilter = bookFilter;
    _openedFrom = openedFrom;
    notifyListeners();
  }
}
