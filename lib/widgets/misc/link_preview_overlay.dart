import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/overlay_scroll_anchor.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';
import 'package:otzaria/theme/app_shadows.dart';

/// תצוגה מקדימה נגללת בריחוף, בלחיצה או לצד תפריט; הכותרת פותחת את היעד.
/// לחיצה בתוכה מקבעת אותה לעוגן, עד הקשה מחוצה לה. חלונית אחת לכל חלון.
class LinkPreviewOverlay {
  LinkPreviewOverlay._();

  /// חלונות שמוצגת בהם חלונית — כדי שקריאה עם מזהה תמצא אותה מכל חלון.
  static final Set<_PreviewSlot> _liveSlots = {};

  /// מקפיצה תצוגה מקדימה של [link] ליד [globalPosition]. סוגרת חלונית קודמת.
  /// [onDismissed] נקרא כשהחלונית נסגרת (גם בהחלפה בחלונית אחרת).
  /// [onOpen] — לחיצה על כותרת החלונית (פתיחת היעד); הסגירה באחריות הקורא.
  /// [hoverMode] — חלונית שנפתחה מריחוף: בלי מחסום-הקשות מאחוריה (שלא תחסום
  /// את הלחיצה הבאה), והסגירה מתוזמנת דרך [scheduleHide] כשהסמן עוזב את העוגן.
  /// [removeNikud]/[removePunctuation] — מסלול תאימות; העדיפו [displayProfile].
  static void show(
    BuildContext context, {
    required Link link,
    required Offset globalPosition,
    VoidCallback? onDismissed,
    VoidCallback? onOpen,
    bool hoverMode = false,
    TextDisplayProfile? displayProfile,
    bool? removeNikud,
    bool? removePunctuation,
    double? maxFontSize,
  }) {
    _show(
      context,
      contentBuilder: (context) => LinkHoverPreviewContent(
        link: link,
        compact: true,
        onOpen: onOpen,
        displayProfile: displayProfile,
        removeNikud: removeNikud,
        removePunctuation: removePunctuation,
        maxFontSize: maxFontSize,
      ),
      anchorPosition: globalPosition,
      style: const _PanelStyle.floating(maxHeight: 420),
      onDismissed: onDismissed,
      hoverMode: hoverMode,
      keepWheelOnAnchor: hoverMode,
    );
  }

  /// מציגה תוכן כללי באותה חלונית המשמשת תצוגות מקדימות של קישורים.
  static void showContent(
    BuildContext context, {
    required WidgetBuilder contentBuilder,
    required Offset globalPosition,
    VoidCallback? onDismissed,
    bool hoverMode = false,
  }) {
    _show(
      context,
      contentBuilder: contentBuilder,
      anchorPosition: globalPosition,
      onDismissed: onDismissed,
      hoverMode: hoverMode,
    );
  }

  /// מציגה תצוגה מקדימה צמודה לפריט תפריט שמלבנו הגלובלי [itemGlobalRect].
  ///
  /// לחיצה בתוך החלונית מקבעת אותה במקום — אותו עץ widgets, בלי בנייה מחדש —
  /// ומפעילה את [onPinned] (סגירת התפריט שמתחת). כך גרירה לסימון טקסט אינה
  /// נקטעת. [touchTriggered] — נפתחה בלחיצה ארוכה במגע: מחסום סוגר מאחוריה,
  /// שגם חוסם את התפריט שמתחת כדי שיישאר פתוח. [scrollAnchor] — עוגן בדף
  /// שהחלונית המקובעת תזוז איתו בגלילה. מחזירה מזהה חלונית ל[dismiss] ממוקד.
  static Object? showBesideMenuItem(
    BuildContext context, {
    required WidgetBuilder contentBuilder,
    required Rect itemGlobalRect,
    required double minWidth,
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
      style: _PanelStyle.besideMenuItem(minWidth: minWidth),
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
    bool keepWheelOnAnchor = false,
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
    final entry = slot.entry = OverlayEntry(
      builder: (_) => _LinkPreviewPanel(
        slot: slot,
        contentBuilder: contentBuilder,
        anchorPosition: anchorPosition,
        anchorRect: anchorRect,
        style: style,
        onDismiss: () => _dismissSlot(slot),
        onPinned: onPinned,
        hoverMode: hoverMode,
        barrierBlocksBelow: barrierBlocksBelow,
        scrollAnchor: anchor,
        scrollOnPinOnly: scrollOnPinOnly,
        wheelReaderOverlay: keepWheelOnAnchor ? overlay : null,
      ),
    );
    _liveSlots.add(slot);
    overlay.insert(entry);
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
    slot.entry?.remove();
    slot.entry = null;
    slot.token = null;
    _liveSlots.remove(slot);
    final onDismissed = slot.onDismissed;
    slot.onDismissed = null;
    onDismissed?.call();
  }
}

/// החלונית המוצגת בחלון אחד — חלונית מקובעת בחלון אחד אינה חוסמת ריחוף באחר.
class _PreviewSlot {
  OverlayEntry? entry;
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
  const _PanelStyle.floating({this.maxHeight})
    : maxWidth = 420,
      minWidth = 0,
      anchorGap = 10,
      padding = const EdgeInsets.symmetric(
        horizontal: AppTokens.spaceMD,
        vertical: AppTokens.spaceSMD,
      ),
      _inMenu = false;

  const _PanelStyle.besideMenuItem({required this.minWidth})
    : maxWidth = 380,
      maxHeight = 360,
      anchorGap = 0,
      padding = const EdgeInsets.all(AppTokens.spaceSMD),
      _inMenu = true;

  final double maxWidth;

  /// `null` — גובה חופשי; אחרת התוכן גולל בתוכו את גופו, והכותרת נשארת.
  final double? maxHeight;
  final double minWidth;
  final double anchorGap;
  final EdgeInsets padding;
  final bool _inMenu;

  Color color(ColorScheme colorScheme) =>
      _inMenu ? colorScheme.surfaceContainer : colorScheme.surfaceContainerHigh;

  ShapeBorder shape(ColorScheme colorScheme) => RoundedRectangleBorder(
    borderRadius: AppTokens.borderRadiusAll,
    side: _inMenu
        ? BorderSide(color: colorScheme.outlineVariant)
        : BorderSide.none,
  );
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
    );
  }
}

class _LinkPreviewPanel extends StatefulWidget {
  final _PreviewSlot slot;
  final WidgetBuilder contentBuilder;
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
  final OverlayState? wheelReaderOverlay;

  const _LinkPreviewPanel({
    required this.slot,
    required this.contentBuilder,
    required this.anchorPosition,
    required this.onDismiss,
    this.anchorRect,
    this.style = const _PanelStyle.floating(),
    this.onPinned,
    this.hoverMode = false,
    this.barrierBlocksBelow = false,
    this.scrollAnchor,
    this.scrollOnPinOnly = false,
    this.wheelReaderOverlay,
  });

  @override
  State<_LinkPreviewPanel> createState() => _LinkPreviewPanelState();
}

class _LinkPreviewPanelState extends State<_LinkPreviewPanel> {
  static const double _screenPadding = 8;
  static const Duration _hideDelay = Duration(milliseconds: 250);

  final GlobalKey _panelKey = GlobalKey();
  late final _interaction = _LinkPreviewInteraction();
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
    if (!widget.scrollOnPinOnly) _startTrackingScroll();
    // מיקום דו-שלבי: בנייה סמויה למדידת הגודל, ואז הצמדה לנקודת הלחיצה.
    WidgetsBinding.instance.addPostFrameCallback((_) => _reposition());
  }

  @override
  void dispose() {
    if (identical(widget.slot.activePanel, this)) {
      widget.slot.activePanel = null;
    }
    if (_tracksScroll) widget.scrollAnchor?.removeListener(_onScrollChanged);
    _hideTimer?.cancel();
    super.dispose();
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
    final content = Padding(
      padding: style.padding,
      child: AppSelectionArea(child: Builder(builder: widget.contentBuilder)),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: style.minWidth.clamp(0.0, maxWidth),
        maxWidth: maxWidth,
        maxHeight: maxHeight,
      ),
      child: content,
    );
  }

  Widget _pointerRegion(Widget child) {
    final readerOverlay = widget.wheelReaderOverlay;
    if (readerOverlay == null) {
      return IgnorePointer(ignoring: !_visible, child: child);
    }
    return _LinkPreviewPointerRegion(
      ignoring: !_visible,
      readerOverlay: readerOverlay,
      interaction: _interaction,
      child: ScrollConfiguration(
        behavior: _interaction.scrollBehavior(ScrollConfiguration.of(context)),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    final screenSize = MediaQuery.of(context).size;
    final maxWidth = (screenSize.width - _screenPadding * 2)
        .clamp(0.0, style.maxWidth)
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
          child: _pointerRegion(
            Opacity(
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
                        shape: style.shape(colorScheme),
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

class _LinkPreviewInteraction {
  final _dragDevices = <PointerDeviceKind>{};
  bool _trackpadAllowed = false;
  bool engaged = false;

  ScrollBehavior scrollBehavior(ScrollBehavior parent) {
    _trackpadAllowed = parent.dragDevices.contains(PointerDeviceKind.trackpad);
    _dragDevices
      ..clear()
      ..addAll(parent.dragDevices);
    if (!engaged) _dragDevices.remove(PointerDeviceKind.trackpad);
    return parent.copyWith(dragDevices: _dragDevices);
  }

  void engage() {
    engaged = true;
    // ה-recognizers קוראים את הקבוצה בתחילת המחווה, גם לפני הפריים הבא.
    if (_trackpadAllowed) _dragDevices.add(PointerDeviceKind.trackpad);
  }
}

class _LinkPreviewPointerRegion extends IgnorePointer {
  const _LinkPreviewPointerRegion({
    required super.ignoring,
    required super.child,
    required this.readerOverlay,
    required this.interaction,
  });

  final OverlayState readerOverlay;
  final _LinkPreviewInteraction interaction;

  @override
  _RenderLinkPreviewPointerRegion createRenderObject(BuildContext context) =>
      _RenderLinkPreviewPointerRegion(
        ignoring: ignoring,
        readerOverlay: readerOverlay,
        interaction: interaction,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderLinkPreviewPointerRegion renderObject,
  ) {
    super.updateRenderObject(context, renderObject);
    renderObject
      ..readerOverlay = readerOverlay
      ..interaction = interaction;
  }
}

class _RenderLinkPreviewPointerRegion extends RenderIgnorePointer {
  _RenderLinkPreviewPointerRegion({
    required super.ignoring,
    required this.readerOverlay,
    required this.interaction,
  });

  OverlayState readerOverlay;
  _LinkPreviewInteraction interaction;
  final _readerPanRoutes = <int, _ReaderHitTestResult>{};
  bool _routingToReader = false;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (_routingToReader || ignoring || !size.contains(position)) return false;
    if (!interaction.engaged) result.add(BoxHitTestEntry(this, position));
    return hitTestChildren(result, position: position);
  }

  @override
  void handleEvent(PointerEvent event, HitTestEntry entry) {
    if (event is PointerDownEvent ||
        (event is PointerHoverEvent && event.delta != Offset.zero)) {
      interaction.engage();
      return;
    }
    final binding = GestureBinding.instance;
    final original = event.original ?? event;
    if (event is PointerPanZoomUpdateEvent ||
        event is PointerPanZoomEndEvent ||
        event is PointerCancelEvent) {
      final route = event is PointerPanZoomUpdateEvent
          ? _readerPanRoutes[event.pointer]
          : _readerPanRoutes.remove(event.pointer);
      if (route != null) binding.dispatchEvent(original, route);
      return;
    }
    if (interaction.engaged ||
        (event is! PointerScrollEvent && event is! PointerPanZoomStartEvent)) {
      return;
    }
    final readerHits = _hitTestReader(event.position);
    if (readerHits == null) return;
    if (event is PointerPanZoomStartEvent) {
      _readerPanRoutes[event.pointer] = readerHits;
    }
    // הנתיב המשני מוגבל ל-overlay. ה-resolver וה-arena פועלים בנתיב המקורי.
    binding.dispatchEvent(original, readerHits);
    if (event is PointerScrollEvent) {
      binding.pointerSignalResolver.register(
        event,
        (signal) => signal.respond(allowPlatformDefault: true),
      );
    }
  }

  _ReaderHitTestResult? _hitTestReader(Offset position) {
    final overlay = readerOverlay.context.findRenderObject();
    if (overlay is! RenderBox || !overlay.attached || !overlay.hasSize) {
      return null;
    }

    final readerHits = _ReaderHitTestResult();
    _routingToReader = true;
    try {
      readerHits.addWithPaintTransform(
        transform: overlay.getTransformTo(null),
        position: position,
        hitTest: (result, position) =>
            overlay.hitTest(result, position: position),
      );
    } finally {
      _routingToReader = false;
    }
    return readerHits;
  }
}

class _ReaderHitTestResult extends BoxHitTestResult {
  @override
  Iterable<HitTestEntry> get path => super.path.where((entry) {
    final target = entry.target;
    return target is! RenderObject || target.attached;
  });
}
