import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show HitTestResult;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:otzaria/widgets/misc/escape_layers.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/overlay_scroll_anchor.dart';
import 'package:otzaria/widgets/misc/scroll_pixel_snap.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';
import 'package:otzaria/theme/app_shadows.dart';
import 'package:otzaria/theme/app_surfaces.dart';

/// חלונית צפה עם תצוגה מקדימה של מפרש, שנפתחת בריחוף או בלחיצה על עוגן-מילה,
/// או לצד פריט בתפריט הקשר ([showBesideMenuItem]).
///
/// ממוקמת ליד נקודת הריחוף/הלחיצה, מוגבלת ברוחב ובגובה (4 שורות), נסגרת כשהסמן
/// עוזב אותה או בהקשה מחוצה לה — ונשארת פתוחה כשהסמן נכנס לתוכה (לסימון
/// והעתקה). לחיצה בתוך החלונית מקבעת אותה: היא נשארת פתוחה גם כשהסמן יוצא,
/// עד הקשה במקום אחר בדף, וזזה יחד עם גלילת התוכן שעליו נפתחה.
/// לחיצה על הכותרת פותחת את היעד. מוצגת חלונית אחת בכל רגע בכל חלון.
class LinkPreviewOverlay {
  LinkPreviewOverlay._();

  /// חלונות שמוצגת בהם חלונית — כדי שקריאה עם מזהה תמצא אותה מכל חלון.
  static final Set<_PreviewSlot> _liveSlots = {};

  /// מקפיצה תצוגה מקדימה של [link] ליד [globalPosition]. סוגרת חלונית קודמת.
  /// [onDismissed] נקרא כשהחלונית נסגרת (גם בהחלפה בחלונית אחרת).
  /// [onOpen] — לחיצה על כותרת החלונית (פתיחת היעד); הסגירה באחריות הקורא.
  /// [onReportTarget] — כפתור "דווח על יעד הקישור" בכותרת (#7631).
  /// [hoverMode] — חלונית שנפתחה מריחוף: בלי מחסום-הקשות מאחוריה (שלא תחסום
  /// את הלחיצה הבאה), והסגירה מתוזמנת דרך [scheduleHide] כשהסמן עוזב את העוגן.
  /// [removeNikud]/[removePunctuation] — מסלול תאימות; העדיפו [displayProfile].
  /// גוף התצוגה גולל, ולכן הפס יושב בשולי החלונית, כמו ב-[showContent] עם
  /// contentScrolls (#7500).
  static void show(
    BuildContext context, {
    required Link link,
    required Offset globalPosition,
    VoidCallback? onDismissed,
    VoidCallback? onOpen,
    VoidCallback? onReportTarget,
    bool hoverMode = false,
    TextDisplayProfile? displayProfile,
    bool? removeNikud,
    bool? removePunctuation,
    double? maxFontSize,
  }) {
    late final Object? token;
    token = _show(
      context,
      contentBuilder: (_) => LinkHoverPreviewContent(
        link: link,
        maxContentLines: 4,
        compact: true,
        onOpen: onOpen,
        onReportTarget: onReportTarget == null
            ? null
            : () {
                final slot = token == null ? null : _slotFor(token, null);
                if (slot == null) return;
                _dismissSlot(slot);
                if (context.mounted) onReportTarget();
              },
        displayProfile: displayProfile,
        removeNikud: removeNikud,
        removePunctuation: removePunctuation,
        maxFontSize: maxFontSize,
      ),
      anchorPosition: globalPosition,
      style: const _PanelStyle.floating(contentScrolls: true),
      onDismissed: onDismissed,
      hoverMode: hoverMode,
    );
  }

  /// מציגה תוכן כללי באותה חלונית המשמשת תצוגות מקדימות של קישורים.
  ///
  /// [contentScrolls] — התוכן הוא אזור גלילה אחד: החלונית לא מרווחת אותו
  /// בצד הפס, כדי שהפס ישב בשוליה ולא בתוך הריווח, צמוד לטקסט (#7500). את
  /// הריווח הזה התוכן מחיל בתוך אזור הגלילה שלו, לפי [scrollPaddingOf].
  static void showContent(
    BuildContext context, {
    required WidgetBuilder contentBuilder,
    bool contentScrolls = false,
    DeferredAppSelectionActionBuilder? deferredSelectionAction,
    required Offset globalPosition,
    VoidCallback? onDismissed,
    bool hoverMode = false,
  }) {
    _show(
      context,
      contentBuilder: contentBuilder,
      deferredSelectionAction: deferredSelectionAction,
      anchorPosition: globalPosition,
      style: _PanelStyle.floating(contentScrolls: contentScrolls),
      onDismissed: onDismissed,
      hoverMode: hoverMode,
    );
  }

  /// הריווח שתוכן של [showContent] מחיל בתוך אזור הגלילה שלו, בצד הפס;
  /// אפס מחוץ לחלונית כזו.
  static EdgeInsets scrollPaddingOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ScrollPadding>()?.padding ??
      EdgeInsets.zero;

  /// מציגה תצוגה מקדימה צמודה לפריט תפריט שמלבנו הגלובלי [itemGlobalRect].
  ///
  /// לחיצה בתוך החלונית מקבעת אותה במקום — אותו עץ widgets, בלי בנייה מחדש —
  /// ומפעילה את [onPinned] (סגירת התפריט שמתחת). כך גרירה לסימון טקסט אינה
  /// נקטעת. [touchTriggered] — נפתחה בלחיצה ארוכה במגע: מחסום סוגר מאחוריה,
  /// שגם חוסם את התפריט שמתחת כדי שיישאר פתוח. [scrollAnchor] — עוגן בדף
  /// שהחלונית המקובעת תזוז איתו בגלילה. מחזירה מזהה חלונית ל[dismiss] ממוקד.
  /// גוף התצוגה גולל, ולכן החלונית לא מרווחת אותו בצד הפס, כמו ב-[show];
  /// [contentBuilder] מחיל את הריווח הזה לפי [scrollPaddingOf] (#7500).
  /// [maxSize] — חלונית גדולה מהרגיל; היא מצטמצמת לרוחב שפנוי לצד הפריט.
  static Object? showBesideMenuItem(
    BuildContext context, {
    required WidgetBuilder contentBuilder,
    required Rect itemGlobalRect,
    required double minWidth,
    Size? maxSize,
    bool touchTriggered = false,
    OverlayScrollAnchor? scrollAnchor,
    VoidCallback? onPinned,
    VoidCallback? onDismissed,
  }) {
    return _show(
      context,
      contentBuilder: contentBuilder,
      anchorPosition: itemGlobalRect.topLeft,
      anchorRect: itemGlobalRect,
      style: _PanelStyle.besideMenuItem(
        minWidth: minWidth,
        maxSize: maxSize ?? _PanelStyle.menuPreviewSize,
      ),
      onDismissed: onDismissed,
      onPinned: onPinned,
      hoverMode: !touchTriggered,
      barrierBlocksBelow: touchTriggered,
      scrollAnchor: scrollAnchor,
      scrollOnPinOnly: true,
      // הנקודה מכוסה בתפריט הפתוח — לכידה כאן הייתה עוגנת בתפריט עצמו.
      captureScrollAnchor: false,
    );
  }

  static Object? _show(
    BuildContext context, {
    required WidgetBuilder contentBuilder,
    DeferredAppSelectionActionBuilder? deferredSelectionAction,
    required Offset anchorPosition,
    Rect? anchorRect,
    _PanelStyle style = const _PanelStyle.floating(),
    VoidCallback? onDismissed,
    VoidCallback? onPinned,
    bool hoverMode = false,
    bool barrierBlocksBelow = false,
    OverlayScrollAnchor? scrollAnchor,
    bool scrollOnPinOnly = false,
    bool captureScrollAnchor = true,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return null;
    final slot = AppWindowKeys.of(context)._previewSlot;
    // חלונית מקובעת נסגרת רק בלחיצה — ריחוף על עוגן אחר לא מחליף אותה.
    if (hoverMode && (slot.activePanel?._pinned ?? false)) return null;
    _dismissSlot(slot);
    // לכידת עוגן הגלילה חייבת להקדים את הוספת החלונית ל-overlay, אחרת
    // ה-hit-test יפגע בחלונית עצמה במקום בשורת הטקסט שמתחתיה.
    final anchor = captureScrollAnchor
        ? (scrollAnchor ?? OverlayScrollAnchor.capture(context, anchorPosition))
        : scrollAnchor;
    final token = Object();
    slot
      ..token = token
      ..onDismissed = onDismissed;
    Widget buildPanel(BuildContext _) => _LinkPreviewPanel(
      slot: slot,
      contentBuilder: contentBuilder,
      deferredSelectionAction: deferredSelectionAction,
      anchorPosition: anchorPosition,
      anchorRect: anchorRect,
      style: style,
      onDismiss: () => _dismissSlot(slot),
      onPinned: onPinned,
      hoverMode: hoverMode,
      barrierBlocksBelow: barrierBlocksBelow,
      scrollAnchor: anchor,
      scrollOnPinOnly: scrollOnPinOnly,
    );
    _liveSlots.add(slot);
    final layer = context.findAncestorStateOfType<_LinkPreviewLayerState>();
    if (layer != null) {
      slot.remove = layer._show(buildPanel);
    } else {
      final entry = OverlayEntry(builder: buildPanel);
      slot.remove = entry.remove;
      overlay.insert(entry);
    }
    return token;
  }

  /// מזהה חלונית או מפתחות חלון; בלי מזהה — [window] או החלון הפעיל.
  static _PreviewSlot? _slotFor(Object? token, AppWindowKeys? window) {
    if (token == null) return (window ?? AppWindowKeys.current)._previewSlot;
    if (token is AppWindowKeys) return token._previewSlot;
    for (final slot in _liveSlots) {
      if (identical(slot.token, token)) return slot;
    }
    return null;
  }

  /// מתזמנת סגירה קרובה (הסמן עזב את העוגן). כניסת הסמן לחלונית מבטלת אותה.
  static void scheduleHide([Object? token]) {
    _slotFor(token, null)?.activePanel?._scheduleHide();
  }

  /// מבטלת סגירה מתוזמנת (הסמן חזר לעוגן בזמן שהחלונית פתוחה).
  static void cancelScheduledHide([Object? token]) {
    _slotFor(token, null)?.activePanel?._cancelHide();
  }

  /// סוגרת את החלונית. [token] — סוגר רק אם היא עדיין המוצגת (ולא הוחלפה).
  static void dismiss({Object? token, AppWindowKeys? window}) {
    final slot = _slotFor(token, window);
    if (slot != null) _dismissSlot(slot);
  }

  static void _dismissSlot(_PreviewSlot slot) {
    slot.remove?.call();
    slot.remove = null;
    slot.token = null;
    _liveSlots.remove(slot);
    final onDismissed = slot.onDismissed;
    slot.onDismissed = null;
    onDismissed?.call();
  }
}

/// חלוניות שנפתחות מתוך [child] מוצגות מתחת ל-tooltips שלו שנפתחו אחריהן,
/// ולא מעליהם כמו רשומה עצמאית ב-overlay.
class LinkPreviewLayer extends StatefulWidget {
  const LinkPreviewLayer({super.key, required this.child});

  final Widget child;

  @override
  State<LinkPreviewLayer> createState() => _LinkPreviewLayerState();
}

class _LinkPreviewLayerState extends State<LinkPreviewLayer> {
  final _portal = OverlayPortalController(debugLabel: 'linkPreviewLayer');
  WidgetBuilder? _builder;

  /// מחזירה את פעולת ההסרה של החלונית.
  VoidCallback _show(WidgetBuilder builder) {
    setState(() => _builder = builder);
    _portal.show();
    return () {
      if (!identical(_builder, builder)) return;
      _builder = null;
      // שורה שנגללה החוצה סוגרת את החלונית שלה בזמן בניית הפריים.
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _hideIfEmpty());
      } else {
        _hideIfEmpty();
      }
    };
  }

  void _hideIfEmpty() {
    if (mounted && _builder == null) _portal.hide();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      // צומת סמנטיקה נפרד מהתוכן: עוגן overlay שמתמזג עם עוגן של tooltip
      // נשמט, והבלון נשלח בלי אב — Windows קורס.
      Positioned.fill(
        child: Semantics(
          container: true,
          child: OverlayPortal(
            controller: _portal,
            overlayChildBuilder: (context) {
              final builder = _builder;
              if (builder == null) return const SizedBox.shrink();
              // גלילה בחלונית אינה גלילה של התוכן שמתחתיה.
              return NotificationListener<Notification>(
                key: ObjectKey(builder),
                onNotification: (_) => true,
                child: Builder(builder: builder),
              );
            },
            child: const SizedBox.expand(),
          ),
        ),
      ),
      widget.child,
    ],
  );
}

/// החלונית המוצגת בחלון אחד — חלונית מקובעת בחלון אחד אינה חוסמת ריחוף באחר.
class _PreviewSlot {
  VoidCallback? remove;
  Object? token;
  VoidCallback? onDismissed;
  _LinkPreviewPanelState? activePanel;
}

final _previewSlots = Expando<_PreviewSlot>();

extension on AppWindowKeys {
  _PreviewSlot get _previewSlot => _previewSlots[this] ??= _PreviewSlot();
}

/// עיצוב ומידות של חלונית התצוגה המקדימה: חלונית צפה ליד מילה, על משטח
/// מוגבה כמו תפריט ו-tooltip, או חלונית צמודה לפריט בתפריט הקשר — עם מסגרת,
/// כהמשך שלו.
class _PanelStyle {
  const _PanelStyle.floating({this.contentScrolls = false})
    : maxWidth = 420,
      maxHeight = null,
      minWidth = 0,
      anchorGap = 10,
      padding = const EdgeInsets.symmetric(
        horizontal: AppTokens.spaceMD,
        vertical: AppTokens.spaceSMD,
      ),
      _inMenu = false;

  _PanelStyle.besideMenuItem({required this.minWidth, required Size maxSize})
    : maxWidth = maxSize.width,
      maxHeight = maxSize.height,
      anchorGap = 0,
      padding = const EdgeInsets.all(AppTokens.spaceSMD),
      contentScrolls = true,
      _inMenu = true;

  /// הגודל המרבי של תצוגה לצד פריט בתפריט.
  static const Size menuPreviewSize = Size(380, 360);

  final double maxWidth;

  /// `null` — גובה חופשי; אחרת התוכן גולל בתוכו את גופו, והכותרת נשארת.
  final double? maxHeight;
  final double minWidth;
  final double anchorGap;
  final EdgeInsets padding;

  /// התוכן הוא אזור גלילה אחד; ראה [LinkPreviewOverlay.showContent].
  final bool contentScrolls;
  final bool _inMenu;

  Color color(ColorScheme colorScheme) =>
      _inMenu ? colorScheme.surfaceContainer : colorScheme.surfaceContainerHigh;

  ShapeBorder shape(BuildContext context) => _inMenu
      ? RoundedRectangleBorder(
          borderRadius: AppTokens.borderRadiusAll,
          side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        )
      : AppSurfaces.raisedShape(context);
}

class _ScrollPadding extends InheritedWidget {
  const _ScrollPadding({required this.padding, required super.child});

  final EdgeInsets padding;

  @override
  bool updateShouldNotify(_ScrollPadding oldWidget) =>
      padding != oldWidget.padding;
}

/// תוכן תצוגה מקדימה להערה המוטמעת בגוף הספר.
/// [removeNikud]/[removePunctuation] — מסלול תאימות; העדיפו [displayProfile].
class InlineBookNotePreviewContent extends StatelessWidget {
  final String content;
  final TextDisplayProfile? displayProfile;
  final bool? removeNikud;
  final bool? removePunctuation;

  /// גודל הטקסט שעליו נפתחה החלונית; ראה [previewFontSize].
  final double? maxFontSize;

  /// לחיצה על עוגן-קישור (`otzaria://anchor`) שבגוף ההערה.
  final void Function(String url)? onAnchorTap;

  const InlineBookNotePreviewContent({
    super.key,
    required this.content,
    this.displayProfile,
    this.removeNikud,
    this.removePunctuation,
    this.maxFontSize,
    this.onAnchorTap,
  });

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      builder: (context, settings) => ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 220),
        child: SingleChildScrollView(
          padding: LinkPreviewOverlay.scrollPaddingOf(context),
          child: ScrollPixelSnap(
            child: SmartTextWidget(
              text: content,
              settings: RenderSettings.fromProfile(
                displayProfile ??
                    commentaryProfileFromLegacyFlags(
                      settings,
                      removeNikud: removeNikud,
                      removePunctuation: removePunctuation,
                    ),
                fontSize: previewFontSize(settings, maxFontSize),
                fontFamily: settings.commentatorsFontFamily,
                fontWeight: settings.commentatorsFontBold
                    ? FontWeight.bold
                    : null,
                lineHeight: settings.lineHeight,
              ),
              onAnchorTap: onAnchorTap,
            ),
          ),
        ),
      ),
    );
  }
}

class _LinkPreviewPanel extends StatefulWidget {
  final _PreviewSlot slot;
  final WidgetBuilder contentBuilder;
  final DeferredAppSelectionActionBuilder? deferredSelectionAction;
  final Offset anchorPosition;

  /// כשמסופק — החלונית מוצבת לצד המלבן (פריט תפריט) ולא ליד נקודה.
  final Rect? anchorRect;
  final _PanelStyle style;
  final VoidCallback onDismiss;
  final VoidCallback? onPinned;
  final bool hoverMode;

  /// מחסום הסגירה חוסם גם את מה שמתחתיו (תפריט פתוח), כדי שהקשה מחוץ
  /// לחלונית תסגור רק אותה.
  final bool barrierBlocksBelow;
  final OverlayScrollAnchor? scrollAnchor;

  /// בתצוגה שצמודה לתפריט העוגן נדרש רק לאחר קיבוע: התפריט עצמו קבוע
  /// במקומו בזמן הריחוף.
  final bool scrollOnPinOnly;

  const _LinkPreviewPanel({
    required this.slot,
    required this.contentBuilder,
    this.deferredSelectionAction,
    required this.anchorPosition,
    required this.onDismiss,
    this.anchorRect,
    this.style = const _PanelStyle.floating(),
    this.onPinned,
    this.hoverMode = false,
    this.barrierBlocksBelow = false,
    this.scrollAnchor,
    this.scrollOnPinOnly = false,
  });

  @override
  State<_LinkPreviewPanel> createState() => _LinkPreviewPanelState();
}

class _LinkPreviewPanelState extends State<_LinkPreviewPanel> {
  static const double _screenPadding = 8;
  static const Duration _hideDelay = Duration(milliseconds: 250);

  final GlobalKey _panelKey = GlobalKey();
  Offset _offset = const Offset(_screenPadding, _screenPadding);
  bool _visible = false;
  Timer? _hideTimer;
  bool _pinned = false;

  /// מיקום העוגן בזמן הפתיחה — הפרש ממנו בזמן גלילה מזיז את החלונית.
  Offset? _anchorBaseline;
  Offset _scrollDelta = Offset.zero;
  bool _scrollUpdateScheduled = false;
  bool _tracksScroll = false;

  @override
  void initState() {
    super.initState();
    widget.slot.activePanel = this;
    EscapeLayers.add(_onKeyEvent);
    if (!widget.scrollOnPinOnly) _startTrackingScroll();
    // מיקום דו-שלבי: בנייה סמויה למדידת הגודל, ואז הצמדה לנקודת הלחיצה.
    WidgetsBinding.instance.addPostFrameCallback((_) => _reposition());
  }

  @override
  void dispose() {
    EscapeLayers.remove(_onKeyEvent);
    if (identical(widget.slot.activePanel, this)) {
      widget.slot.activePanel = null;
    }
    if (_tracksScroll) widget.scrollAnchor?.removeListener(_onScrollChanged);
    _hideTimer?.cancel();
    super.dispose();
  }

  KeyEventResult _onKeyEvent(KeyEvent event) {
    if (!const SingleActivator(
          LogicalKeyboardKey.escape,
          includeRepeats: false,
        ).accepts(event, HardwareKeyboard.instance) ||
        !_visible ||
        // תצוגת ריחוף שצמודה לפריט היא טפל לתפריט או לרשימה, והם הנסגרים.
        (widget.hoverMode && !_pinned && widget.anchorRect != null) ||
        !AppWindowKeys.isActiveWindow(context) ||
        !_isTopmostOnScreen()) {
      return KeyEventResult.ignored;
    }
    widget.onDismiss();
    return KeyEventResult.handled;
  }

  /// חלונית שמתחת לדיאלוג אינה מקבלת פגיעה במרכזה.
  bool _isTopmostOnScreen() {
    final box = _panelKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      box.localToGlobal(box.size.center(Offset.zero)),
      View.of(context).viewId,
    );
    return result.path.any((entry) => identical(entry.target, box));
  }

  /// הודעת גלילה מגיעה בזמן layout — העדכון נדחה לסוף הפריים, שם המיקומים
  /// כבר סופיים ומותר לעדכן את ה-overlay.
  void _onScrollChanged() {
    if (_scrollUpdateScheduled) return;
    _scrollUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollUpdateScheduled = false;
      if (!mounted) return;
      final baseline = _anchorBaseline;
      if (baseline == null) return;
      final current = widget.scrollAnchor?.currentGlobalPosition();
      if (current == null) {
        // השורה שהחלונית עוגנה אליה כבר אינה חיה (נגללה רחוק) — סוגרים.
        widget.onDismiss();
        return;
      }
      final delta = current - baseline;
      if (delta != _scrollDelta) {
        setState(() => _scrollDelta = delta);
      }
    });
  }

  void _cancelHide() {
    _hideTimer?.cancel();
    _hideTimer = null;
  }

  void _scheduleHide() {
    if (_pinned) return;
    _hideTimer?.cancel();
    _hideTimer = Timer(_hideDelay, widget.onDismiss);
  }

  void _startTrackingScroll() {
    if (_tracksScroll) return;
    _tracksScroll = true;
    _anchorBaseline = widget.scrollAnchor?.currentGlobalPosition();
    widget.scrollAnchor?.addListener(_onScrollChanged);
  }

  /// לחיצה בתוך החלונית מקבעת אותה — נשארת עד הקשה במקום אחר בדף.
  void _pin() {
    _cancelHide();
    if (_pinned) return;
    setState(() => _pinned = true);
    _startTrackingScroll();
    widget.onPinned?.call();
  }

  static double _maxOffset(double available, double extent) =>
      (available - extent - _screenPadding)
          .clamp(_screenPadding, double.infinity)
          .toDouble();

  void _reposition() {
    final panelBox = _panelKey.currentContext?.findRenderObject();
    final overlayBox = Overlay.maybeOf(
      context,
      rootOverlay: true,
    )?.context.findRenderObject();
    if (panelBox is! RenderBox ||
        !panelBox.hasSize ||
        overlayBox is! RenderBox ||
        !overlayBox.hasSize) {
      return;
    }
    final panelSize = panelBox.size;
    final overlaySize = overlayBox.size;
    final anchorRect = widget.anchorRect;

    setState(() {
      // חלונית מקובעת שתוכנה גדל (פרישת "…") אינה קופצת מעל העוגן: נשארת
      // במקומה וגדלה כלפי מטה, ונדחפת למעלה רק כמידת הצורך כדי להיכנס למסך.
      if (_pinned && _visible) {
        _offset = Offset(
          _offset.dx.clamp(
            _screenPadding,
            _maxOffset(overlaySize.width, panelSize.width),
          ),
          _offset.dy.clamp(
            _screenPadding,
            _maxOffset(overlaySize.height, panelSize.height),
          ),
        );
        return;
      }
      _offset = anchorRect != null
          ? _offsetBesideRect(
              overlayBox.globalToLocal(anchorRect.topLeft) & anchorRect.size,
              panelSize,
              overlaySize,
            )
          : _offsetNearPoint(
              overlayBox.globalToLocal(widget.anchorPosition),
              panelSize,
              overlaySize,
            );
      _visible = true;
    });
  }

  Offset _offsetNearPoint(Offset anchor, Size panelSize, Size overlaySize) {
    final gap = widget.style.anchorGap;
    // אנכית: מתחת לנקודה, ואם אין מקום — מעליה.
    double top = anchor.dy + gap;
    if (top + panelSize.height > overlaySize.height - _screenPadding) {
      top = anchor.dy - gap - panelSize.height;
    }
    // אופקית (RTL): הצמדת קצה ימני לנקודה, ואז חיתוך לגבולות המסך.
    final left = anchor.dx - panelSize.width;
    return Offset(
      left.clamp(
        _screenPadding,
        _maxOffset(overlaySize.width, panelSize.width),
      ),
      top.clamp(
        _screenPadding,
        _maxOffset(overlaySize.height, panelSize.height),
      ),
    );
  }

  Offset _offsetBesideRect(Rect itemRect, Size panelSize, Size overlaySize) {
    final gap = widget.style.anchorGap;
    // העדפת צד: שמאלית לפריט (המשך כיוון הפתיחה הטבעי ב-RTL), אחרת ימינה,
    // ואם אין מקום מלא באף צד — הצמדה לקצה המסך בצד המרווח יותר.
    final leftCandidate = itemRect.left - gap - panelSize.width;
    final rightCandidate = itemRect.right + gap;
    final double dx;
    if (leftCandidate >= _screenPadding) {
      dx = leftCandidate;
    } else if (rightCandidate + panelSize.width <=
        overlaySize.width - _screenPadding) {
      dx = rightCandidate;
    } else {
      final spaceLeft = itemRect.left;
      final spaceRight = overlaySize.width - itemRect.right;
      dx = spaceLeft > spaceRight
          ? _screenPadding
          : _maxOffset(overlaySize.width, panelSize.width);
    }
    return Offset(
      dx,
      itemRect.top.clamp(
        _screenPadding,
        _maxOffset(overlaySize.height, panelSize.height),
      ),
    );
  }

  Widget _buildPanelChild(double maxWidth, double maxHeight) {
    final style = widget.style;
    Widget child = AppSelectionArea(
      deferredActionBuilder: widget.deferredSelectionAction,
      child: Builder(builder: widget.contentBuilder),
    );
    var padding = style.padding;
    if (style.contentScrolls) {
      // הפס בשולי החלונית: הריווח בצד שלו (הימין הפיזי, כמו
      // EdgeScrollbarBehavior.right) עובר לתוך אזור הגלילה, ולפס אין רצועה
      // משלו — הריווח הזה הוא המרווח בינו לבין הטקסט.
      child = _ScrollPadding(
        padding: EdgeInsets.zero.copyWith(right: padding.right),
        // הפס גלוי גם בלי תנועה, כדי שייראה שיש המשך לתוכן שנחתך.
        child: ScrollbarTheme(
          data: ScrollbarTheme.of(context).copyWith(
            thumbVisibility: const WidgetStatePropertyAll(true),
          ),
          child: ScrollConfiguration(
            behavior: const EdgeScrollbarBehavior.right(reserveGutter: false),
            child: child,
          ),
        ),
      );
      padding = padding.copyWith(right: 0);
    }
    final content = Padding(padding: padding, child: child);
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: style.minWidth.clamp(0.0, maxWidth),
        maxWidth: maxWidth,
        maxHeight: maxHeight,
      ),
      child: content,
    );
  }

  /// חלונית רחבה מהרגיל לא מכסה את הפריט: היא מצטמצמת למקום שלצידו.
  double _maxStyleWidth(double screenWidth) {
    final anchor = widget.anchorRect;
    final width = widget.style.maxWidth;
    if (anchor == null) return width;
    final beside =
        math.max(anchor.left, screenWidth - anchor.right) -
        widget.style.anchorGap -
        _screenPadding;
    return math.min(
      width,
      math.max(_PanelStyle.menuPreviewSize.width, beside),
    );
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    final screenSize = MediaQuery.of(context).size;
    final maxWidth = (screenSize.width - _screenPadding * 2)
        .clamp(0.0, _maxStyleWidth(screenSize.width))
        .toDouble();
    final styleMaxHeight = style.maxHeight;
    final maxHeight = styleMaxHeight == null
        ? double.infinity
        : (screenSize.height - _screenPadding * 2)
              .clamp(0.0, styleMaxHeight)
              .toDouble();
    final colorScheme = Theme.of(context).colorScheme;
    final position = _offset + _scrollDelta;

    return Stack(
      children: [
        // מחסום שקוף — הקשה מחוץ לחלונית סוגרת (גם במגע, שאין בו onExit).
        // בריחוף אין מחסום עד לקיבוע: הוא היה בולע את הלחיצה הבאה; הסגירה
        // נעשית ביציאת הסמן מהעוגן/מהחלונית (scheduleHide).
        if (!widget.hoverMode || _pinned)
          Positioned.fill(
            key: const ValueKey('link-preview-barrier'),
            child: GestureDetector(
              behavior: widget.barrierBlocksBelow && !_pinned
                  ? HitTestBehavior.opaque
                  : HitTestBehavior.translucent,
              onTap: widget.onDismiss,
              onSecondaryTapDown: (_) => widget.onDismiss(),
            ),
          ),
        // המפתחות שומרים את אלמנט החלונית כשהמחסום נכנס לפניה בקיבוע; אחרת
        // מד-הגודל נוצר מחדש ומפספס גדילה שבאותו פריים (פרישת "…").
        Positioned(
          key: const ValueKey('link-preview-panel'),
          left: position.dx,
          top: position.dy,
          // בזמן המדידה הראשונית (טרם _visible) החלונית יושבת בפינה ב-hit-test
          // ומכסה את נקודת הריחוף — היה גונב את ה-hover מהעוגן ומזניק לולאת
          // סגירה-פתיחה (הבהוב). IgnorePointer מוציא אותה מ-hit-test עד שמוצבה.
          child: IgnorePointer(
            ignoring: !_visible,
            child: Opacity(
              opacity: _visible ? 1 : 0,
              child: MouseRegion(
                onEnter: (_) => _cancelHide(),
                onExit: (_) => _scheduleHide(),
                // התוכן נטען אסינכרונית (FutureBuilder); כשהוא מגיע החלונית גדלה
                // אחרי המדידה הראשונית ועלולה לחרוג מהמסך — שינוי גודל מפעיל
                // מיקום מחדש (בסוף הפריים, כי עדכון overlay אסור בזמן layout).
                child: NotificationListener<SizeChangedLayoutNotification>(
                  onNotification: (_) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _reposition();
                    });
                    return true;
                  },
                  child: SizeChangedLayoutNotifier(
                    child: Listener(
                      onPointerDown: (_) => _pin(),
                      child: Material(
                        key: _panelKey,
                        elevation: AppTokens.elevation2,
                        shadowColor: AppShadows.color(colorScheme),
                        color: style.color(colorScheme),
                        shape: style.shape(context),
                        clipBehavior: Clip.antiAlias,
                        child: _buildPanelChild(maxWidth, maxHeight),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
