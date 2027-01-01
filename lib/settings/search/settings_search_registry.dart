import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_tokens.dart';

/// פותח יעד חיפוש, עם בדיקת תוקף שמלווה גם המשך ניווט אסינכרוני.
typedef SettingsSectionOpener = void Function(
  String section, {
  bool Function()? isCurrent,
});

/// בקשת ניווט לתוצאת חיפוש — נשלחת מ-SearchResults אל מסך ההגדרות.
class SettingsSearchNavigationRequest {
  final SettingsTab tab;
  final String? cardId;
  final String? expandSection;
  final String entryId;

  SettingsSearchNavigationRequest({
    required this.tab,
    required this.cardId,
    required this.expandSection,
    required this.entryId,
  });
}

/// רישום מרכזי של אנכורי כרטיסים + ניהול בקשות ניווט והדגשה.
///
/// - כל SettingsAnchor מרשם את ה-GlobalKey שלו במפה לפי cardId.
/// - תוצאות חיפוש שולחות navigateToEntry → מתעדכן _pendingRequest.
/// - מסך ההגדרות מאזין ומעביר ל-tab המתאים, ואז קורא scrollAndHighlight.
/// - SettingsAnchor מאזין ל-notifier של הכרטיס ומפעיל אנימציית הבזק.
class SettingsSearchRegistry extends ChangeNotifier {
  SettingsSearchRegistry._();

  static final _perWindow = Expando<SettingsSearchRegistry>();

  static SettingsSearchRegistry forWindow(AppWindowKeys keys) =>
      _perWindow[keys] ??= SettingsSearchRegistry._();

  /// הרישום של החלון ש-[context] יושב בו.
  static SettingsSearchRegistry of(BuildContext context) =>
      forWindow(AppWindowKeys.of(context));

  /// הרישום של החלון הנוכחי.
  @visibleForTesting
  static SettingsSearchRegistry get instance =>
      forWindow(AppWindowKeys.current);

  final Map<String, List<GlobalKey>> _anchors = {};
  final Map<GlobalKey, VoidCallback> _anchorFlashes = {};
  final Map<String, ValueNotifier<bool>> _flashNotifiers = {};
  final Map<String, SettingsSectionOpener> _sectionOpeners = {};
  final Set<String> _selfScrollingCards = {};

  SettingsSearchNavigationRequest? _pendingRequest;
  SettingsSearchNavigationRequest? get pendingRequest => _pendingRequest;

  /// רישום אנכור על ידי SettingsAnchor (קריאה מ-initState).
  void registerAnchor(String cardId, GlobalKey key, {VoidCallback? onFlash}) {
    final anchors = _anchors.putIfAbsent(cardId, () => []);
    if (!anchors.contains(key)) anchors.add(key);
    if (onFlash != null) _anchorFlashes[key] = onFlash;
    _flashNotifiers.putIfAbsent(cardId, () => ValueNotifier<bool>(false));
  }

  /// הסרת רישום (מ-dispose).
  void unregisterAnchor(String cardId, GlobalKey key) {
    final anchors = _anchors[cardId];
    anchors?.remove(key);
    if (anchors?.isEmpty == true) _anchors.remove(cardId);
    _anchorFlashes.remove(key);
  }

  /// Lets the card [cardId] open the part of it that a result's
  /// `expandSection` names, when that part is not on the page itself.
  ///
  /// With [scrollsItself], [open] scrolls straight to the part, so the card is
  /// not scrolled to first.
  void registerSectionOpener(
    String cardId,
    SettingsSectionOpener open, {
    bool scrollsItself = false,
  }) {
    _sectionOpeners[cardId] = open;
    scrollsItself
        ? _selfScrollingCards.add(cardId)
        : _selfScrollingCards.remove(cardId);
  }

  void unregisterSectionOpener(String cardId, SettingsSectionOpener open) {
    if (_sectionOpeners[cardId] != open) return;
    _sectionOpeners.remove(cardId);
    _selfScrollingCards.remove(cardId);
  }

  /// מציין שזה הזמן להבזיק על cardId נתון (מאזינים ב-SettingsAnchor).
  ValueListenable<bool> flashNotifierFor(String cardId) {
    return _flashNotifiers.putIfAbsent(
      cardId,
      () => ValueNotifier<bool>(false),
    );
  }

  /// בקשת ניווט לתוצאת חיפוש.
  /// מסך ההגדרות יזהה את הבקשה, יעבור לטאב, ולאחר טעינת הטאב יקרא
  /// scrollAndHighlight כדי להשלים את הניווט.
  void navigateToEntry(SettingsSearchEntry entry) {
    _pendingRequest = SettingsSearchNavigationRequest(
      tab: entry.tab,
      cardId: entry.cardId,
      expandSection: entry.expandSection,
      entryId: entry.id,
    );
    notifyListeners();
  }

  /// סימון שהבקשה הנוכחית נצרכה (כדי לא לעבד אותה שוב).
  void consumePendingRequest() {
    _pendingRequest = null;
  }

  bool _isWithin(BuildContext context, BuildContext? within) {
    if (!context.mounted || within?.mounted == false) return false;
    if (within == null || identical(context, within)) return true;
    var found = false;
    context.visitAncestorElements((element) {
      found = identical(element, within);
      return !found;
    });
    return found;
  }

  GlobalKey? _anchorFor(String cardId, BuildContext? within) {
    for (final key in _anchors[cardId]?.reversed ?? <GlobalKey>[]) {
      final context = key.currentContext;
      if (context != null && _isWithin(context, within)) return key;
    }
    return null;
  }

  /// גלילה והבזק; אם העוגן טרם נבנה, ממתין עד כ־720ms.
  /// [within] מגביל לכרטיס בחלון נתון, ללא פתיחת תת־סעיפים.
  Future<void> scrollAndHighlight(
    String cardId, {
    String? section,
    bool Function()? isCurrent,
    BuildContext? within,
  }) async {
    GlobalKey? anchor;
    BuildContext? ctx;
    for (var attempt = 0; attempt < 12; attempt++) {
      if (isCurrent?.call() == false || within?.mounted == false) return;
      anchor = _anchorFor(cardId, within);
      ctx = anchor?.currentContext;
      if (ctx != null && ctx.mounted) break;
      await Future.delayed(const Duration(milliseconds: 60));
    }
    if (ctx == null || !ctx.mounted || isCurrent?.call() == false) return;

    if (section != null &&
        within == null &&
        _selfScrollingCards.contains(cardId)) {
      _sectionOpeners[cardId]?.call(section, isCurrent: isCurrent);
      return;
    }

    await Scrollable.ensureVisible(
      ctx,
      duration: AppMotion.duration(ctx, AppTokens.animPanelSlide),
      curve: Curves.easeOutCubic,
      alignment: 0.05,
    );
    if (!ctx.mounted || (within != null && !within.mounted)) return;
    if (!_isWithin(ctx, within) ||
        isCurrent?.call() == false ||
        _anchors[cardId]?.contains(anchor) != true) {
      return;
    }
    if (within != null) {
      // בקשה מחלון מסוים אינה מפעילה מאזינים או פותחי סעיפים בחלון אחר.
      _anchorFlashes[anchor]?.call();
      return;
    }

    final openSection = _sectionOpeners[cardId];
    if (section != null && openSection != null) {
      openSection(section, isCurrent: isCurrent);
      return;
    }

    final notifier = _flashNotifiers[cardId];
    if (notifier != null) {
      notifier.value = true;
      await Future.delayed(const Duration(milliseconds: 1400));
      notifier.value = false;
    }
  }
}
