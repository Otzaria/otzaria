import 'package:flutter/foundation.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';

/// החלוניות שנפתחות מכפתורי פס הכותרת.
enum TitleBarFlyoutKind { history, bookmarks, workspaces }

/// מקשר בין מי שמבקש לפתוח חלונית (פס הכותרת, קיצורי מקלדת, תפריט מק) לבין
/// ה-`MainWindowScreen` שמציג אותה. מופרד לפי חלון, כמו
/// `ToolsLauncherController`.
class TitleBarFlyoutController {
  TitleBarFlyoutController._();

  static final TitleBarFlyoutController instance = TitleBarFlyoutController._();

  final _togglers = Expando<bool Function(TitleBarFlyoutKind)>();
  final _open = Expando<ValueNotifier<TitleBarFlyoutKind?>>();

  /// החלונית הפתוחה בחלון [keys], להדגשת הכפתור שלה.
  ValueNotifier<TitleBarFlyoutKind?> openKind(AppWindowKeys keys) =>
      _open[keys] ??= ValueNotifier(null);

  void register(
    AppWindowKeys keys,
    bool Function(TitleBarFlyoutKind) toggle,
  ) => _togglers[keys] = toggle;

  void unregister(
    AppWindowKeys keys,
    bool Function(TitleBarFlyoutKind) toggle,
  ) {
    if (_togglers[keys] == toggle) _togglers[keys] = null;
  }

  /// פותח או סוגר את [kind]. false — אין מי שיציג חלונית (חלון צר, או שהמסך
  /// הראשי אינו מורכב), ועל הקורא לפתוח דיאלוג.
  bool toggle(TitleBarFlyoutKind kind, {AppWindowKeys? windowKeys}) =>
      _togglers[windowKeys ?? AppWindowKeys.current]?.call(kind) ?? false;
}
