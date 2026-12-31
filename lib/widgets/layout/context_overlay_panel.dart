// lib/widgets/layout/context_overlay_panel.dart
//
// ContextOverlayPanel — פאנל הגדרות overlay שצף מעל התוכן
//
// רכיב behavior/layout שמשתמש ב-FloatingPanel כמעטפת עיצובית.
// מטרתו לאחד את ההתנהגות של פאנלי הגדרות בלוח שנה, ספריה, וגימטריה.
//
// **מאפיינים:**
// • פתיחה וסגירה באנימציית slide מהצד
// • scrim לחיץ לסגירה
// • גובה מלא של אזור התוכן, או גובה התוכן ([ContextOverlayPanel.fitContentHeight])
// • רקע חלונית (navPanelBackground), כמו AppTopBar
// • תמיכה בימין/שמאל
//
// **שימוש:**
// ```dart
// Stack(
//   children: [
//     MainContent(),
//     ContextOverlayPanel(
//       isOpen: isSettingsPanelOpen,
//       onClose: () => setState(() => isSettingsPanelOpen = false),
//       child: MySettingsContent(),
//     ),
//   ],
// )
// ```

import 'dart:async';
import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart' show HitTestResult;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/utils/ui/editable_focus.dart';
import 'package:otzaria/widgets/layout/floating_panel.dart';
import 'package:otzaria/widgets/layout/panel_scrollable_content.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:otzaria/widgets/misc/escape_layers.dart';
import 'package:otzaria/widgets/misc/page_keys.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';

class ContextOverlayPanel extends StatefulWidget {
  /// האם הפאנל פתוח
  final bool isOpen;

  /// callback לסגירת הפאנל
  final VoidCallback onClose;

  /// פעולת ESC במקום [onClose], לתוכן שחוזר קודם מעמוד משנה.
  final VoidCallback? onEscape;

  /// תוכן הפאנל
  final Widget child;

  /// רוחב הפאנל ([SidePaneSpecs.overlayPanelWidth]).
  final double width;

  /// יישור הפאנל (ברירת מחדל: start - ימין בעברית)
  final AlignmentDirectional alignment;

  /// צבע רקע (ברירת מחדל: AppSurfaces.navPanelBackground)
  final Color? backgroundColor;

  /// ריפוד פנימי אחיד לתוכן הפאנל
  final EdgeInsetsGeometry contentPadding;

  /// האם לדחות את בניית התוכן לפריים שאחרי פתיחת הפאנל.
  ///
  /// שימושי כאשר התוכן כבד, ורוצים שהמעטפת והאנימציה יופיעו מיד
  /// בלי לחכות לסיום build/layout של כל התוכן.
  final bool deferChildBuildOnOpen;

  /// האם לשמור את התוכן חי גם אחרי סגירת הפאנל.
  ///
  /// כאשר `true`, עלות הבנייה משולמת רק בפתיחה הראשונה.
  final bool preserveChildStateOnClose;

  /// רוחב מינימלי לגרירה
  final double minWidth;

  /// רוחב מקסימלי לגרירה
  final double? maxWidth;

  /// כותרת אופציונלית שתוצג בראש הפאנל (headlineMedium, מודגש)
  ///
  /// כשמוגדרת עם [scrollable]=false, `child` צריך להיות `Expanded(...)`.
  /// כשמוגדרת עם [scrollable]=true, `child` הוא ה-content ישירות.
  final String? title;

  /// האם לעטוף את [child] ב-[PanelScrollableContent] אוטומטית.
  ///
  /// כש-true: ה-Scrollbar יושב בתוך [contentPadding] הקיים (ללא תוספת),
  /// והתוכן מקבל את ה-padding האופקי מבפנים.
  /// כש-false (ברירת מחדל): ה-child אחראי לניהול הגלילה שלו.
  final bool scrollable;

  /// האם הפאנל נגמר היכן שהתוכן נגמר (עד הגובה המלא), ולא ממלא את הגובה.
  /// החלפת הערך בפאנל פתוח מונפשת.
  final bool fitContentHeight;

  const ContextOverlayPanel({
    super.key,
    required this.isOpen,
    required this.onClose,
    this.onEscape,
    required this.child,
    this.width = SidePaneSpecs.overlayPanelWidth,
    this.alignment = AlignmentDirectional.centerEnd,
    this.backgroundColor,
    this.contentPadding = const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 16),
    this.deferChildBuildOnOpen = false,
    this.preserveChildStateOnClose = false,
    this.minWidth = 200,
    this.maxWidth,
    this.title,
    this.scrollable = false,
    this.fitContentHeight = false,
  });

  @override
  State<ContextOverlayPanel> createState() => _ContextOverlayPanelState();
}

class _ContextOverlayPanelState extends State<ContextOverlayPanel> {
  /// פאנלים פתוחים לפי סדר פתיחה; ESC סוגר את האחרון שנראה על המסך.
  static final List<_ContextOverlayPanelState> _openPanels = [];

  final FocusNode _focusNode = FocusNode(
    debugLabel: 'context_overlay_panel',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final GlobalKey _panelKey = GlobalKey();

  /// הרכיב שהיה ממוקד כשהפאנל נפתח; אליו חוזרים כשהוא נסגר.
  FocusNode? _focusBeforeOpen;
  Timer? _disposeChildTimer;
  bool _isDeferredBuildScheduled = false;
  late bool _shouldBuildChild;
  late double _currentWidth;

  /// מתחלף בכל בנייה מחדש של התוכן, כדי שהפאנל ייפתח מיד בגובה הנכון ולא
  /// יגדל אליו מאפס.
  int _contentGeneration = 0;

  /// הוחלף [ContextOverlayPanel.fitContentHeight] והגובה בדרך לערך החדש.
  bool _heightModeChanging = false;

  @override
  void initState() {
    super.initState();
    _currentWidth = widget.width;
    if (widget.isOpen) _registerOpen();
    _shouldBuildChild = widget.isOpen && !widget.deferChildBuildOnOpen;
    if (widget.isOpen && widget.deferChildBuildOnOpen) {
      _scheduleDeferredChildBuild();
    }
  }

  @override
  void didUpdateWidget(covariant ContextOverlayPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.fitContentHeight != oldWidget.fitContentHeight) {
      _heightModeChanging = true;
    }
    if (widget.isOpen && !oldWidget.isOpen) {
      _focusBeforeOpen = FocusManager.instance.primaryFocus;
      _registerOpen();
    }
    if (!widget.isOpen && oldWidget.isOpen) {
      _unregisterOpen();
      // שדה בפאנל שנשאר ממוקד היה ממשיך לקלוט הקלדות כשהפאנל מוסתר.
      if (_focusNode.hasFocus) _releaseFocus();
    }

    if (widget.isOpen) {
      _disposeChildTimer?.cancel();
      if (_shouldBuildChild) {
        return;
      }
      if (widget.deferChildBuildOnOpen) {
        _scheduleDeferredChildBuild();
      } else {
        setState(_startBuildingChild);
      }
      return;
    }

    if (widget.preserveChildStateOnClose) {
      return;
    }

    if (!oldWidget.isOpen || !_shouldBuildChild) {
      return;
    }

    _disposeChildTimer?.cancel();
    _disposeChildTimer = Timer(
      AppMotion.duration(context, AppTokens.animPanelSlide),
      () {
        if (!mounted || widget.isOpen) {
          return;
        }
        setState(() {
          _shouldBuildChild = false;
        });
      },
    );
  }

  @override
  void dispose() {
    _unregisterOpen();
    _disposeChildTimer?.cancel();
    _focusNode.dispose();
    super.dispose();
  }

  void _releaseFocus() {
    // הצומת העוטף ולא הממוקד: אחרת scope שבתוך הפאנל נשאר בהיסטוריה, והפוקוס
    // קופץ לשדה הקודם ופותח מקלדת וירטואלית.
    _focusNode.unfocus();
    // אחרי הפריים, ורק כשאיש לא ביקש פוקוס: בחירת ספר בפאנל מחליפה כרטיסייה.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => scheduleMicrotask(() {
        if (mounted &&
            !widget.isOpen &&
            FocusManager.instance.primaryFocus is FocusScopeNode) {
          restoreFocusTo(_focusBeforeOpen);
        }
      }),
    );
  }

  void _registerOpen() {
    _openPanels.remove(this);
    _openPanels.add(this);
    EscapeLayers.add(_handleEarlyKeyEvent, below: true);
  }

  void _unregisterOpen() {
    if (!_openPanels.remove(this)) return;
    if (_openPanels.isEmpty) {
      EscapeLayers.remove(_handleEarlyKeyEvent);
    }
  }

  static bool _isEscapeDown(KeyEvent event) =>
      event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape;

  /// ESC כשהפוקוס מחוץ לפאנל (למשל בספר שמתחתיו): נבלע לפני עץ הפוקוס, כדי
  /// שלא ינקה הדגשה או יצא ממסך מלא במקום לסגור את הפאנל.
  static KeyEventResult _handleEarlyKeyEvent(KeyEvent event) {
    if (!_isEscapeDown(event)) return KeyEventResult.ignored;
    for (final panel in _openPanels.reversed.toList()) {
      if (!panel._isTopmostOnScreen()) continue;
      // פוקוס בתוך הפאנל: הצאצאים (תפריט פתוח, חיפוש) קודמים, ואז [_onKeyEvent].
      if (panel._focusNode.hasFocus) return KeyEventResult.ignored;
      // שדה קלט מחוץ לפאנל (למשל עריכת מספר עמוד) מטפל ב-ESC בעצמו.
      if (isEditableTextFocusTarget()) {
        return KeyEventResult.ignored;
      }
      (panel.widget.onEscape ?? panel.widget.onClose)();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (!widget.isOpen) return KeyEventResult.ignored;
    if (!_isEscapeDown(event)) return handlePageKeys(context, event);
    (widget.onEscape ?? widget.onClose)();
    return KeyEventResult.handled;
  }

  /// פאנל בעמוד/טאב שאינו מוצג, או מתחת לדיאלוג, אינו מקבל פגיעה במרכזו.
  bool _isTopmostOnScreen() {
    if (!mounted || !(ModalRoute.isCurrentOf(context) ?? true)) return false;
    // פאנל בחלון שאינו פעיל לא בולע ESC של החלון הפעיל.
    if (!AppWindowKeys.isActiveWindow(context)) return false;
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

  void _scheduleDeferredChildBuild() {
    if (_shouldBuildChild || _isDeferredBuildScheduled) {
      return;
    }

    _isDeferredBuildScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isDeferredBuildScheduled = false;
      if (!mounted || !widget.isOpen || _shouldBuildChild) {
        return;
      }
      setState(_startBuildingChild);
    });
  }

  void _startBuildingChild() {
    _shouldBuildChild = true;
    _contentGeneration++;
  }

  Widget _withHeight(BuildContext context, Widget content) {
    final fit = widget.fitContentHeight;
    // רק החלפה ותוכן שהשתנה מונפשים; שינוי גודל החלון חייב לעקוב מיד. לא
    // Duration.zero: ב-AnimatedSize הוא נכשל ב-assert בזמן הפריסה.
    final animate = (fit || _heightModeChanging) && !AppMotion.reduced(context);
    return AnimatedSize(
      key: ValueKey(_contentGeneration),
      duration: animate
          ? AppTokens.animNormal
          : const Duration(milliseconds: 1),
      curve: AppTokens.curveEnter,
      alignment: Alignment.topCenter,
      onEnd: _heightModeChanging
          ? () => setState(() => _heightModeChanging = false)
          : null,
      child: fit ? content : SizedBox(height: double.infinity, child: content),
    );
  }

  /// הצד הפיזי שבו יושב הפאנל, לפי הכיווניות: `centerEnd` הוא שמאל ב-RTL
  /// וימין ב-LTR.
  bool _isLeft(BuildContext context) =>
      widget.alignment.resolve(Directionality.of(context)) ==
      // ui-lint: allow UIL-021 — הצד הפיזי כבר מחושב מהכיווניות ב־_isLeft (q10 Q17 A)
      Alignment.centerLeft;

  /// כותרת הפאנל עם כפתור סגירה (X) בקצה
  Widget _buildTitleBar(BuildContext context, EdgeInsets horizontal) {
    return Padding(
      // ui-lint: allow UIL-021 — הצד הפיזי כבר מחושב מהכיווניות ב־_isLeft (q10 Q17 A)
      padding: EdgeInsets.only(
        left: horizontal.left,
        right: horizontal.right,
        bottom: 8,
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Center(
            // מקום לכפתור הסגירה משני הצדדים, כדי שכותרת ארוכה תישבר ולא תעלה עליו.
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kMinInteractiveDimension,
              ),
              child: Text(
                widget.title!,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: AppIconButton(
              icon: const Icon(FluentIcons.dismiss_24_regular),
              size: AppIconButtonSize.medium,
              tooltip: context.settingsText('סגור'),
              onPressed: widget.onClose,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChildWithTitle(BuildContext context, EdgeInsets horizontal) {
    return Column(
      children: [
        _buildTitleBar(context, horizontal),
        widget.child,
      ],
    );
  }

  /// בונה את אזור התוכן עם [PanelScrollableContent].
  /// ה-padding האנכי נשאר בחוץ; האופקי עובר לתוך ה-ScrollView.
  Widget _buildScrollableContent(BuildContext context) {
    final resolved = widget.contentPadding.resolve(Directionality.of(context));
    final verticalPadding = EdgeInsets.only(
      top: resolved.top,
      bottom: resolved.bottom,
    );
    // ui-lint: allow UIL-021 — הצד הפיזי כבר מחושב מהכיווניות ב־_isLeft (q10 Q17 A)
    final horizontalPadding = EdgeInsets.only(
      left: resolved.left,
      right: resolved.right,
    );

    // הפס בקצה החיצוני, הרחק מהידית שבקצה הפנימי: פאנל בשמאל → פס בשמאל
    // (חריג מתועד מהימין הקבוע, q10 Q17), פאנל בימין → פס בימין.
    final scrollableChild = PanelScrollableContent(
      padding: horizontalPadding,
      scrollbarSide: _isLeft(context)
          ? ScrollbarOrientation.left
          : ScrollbarOrientation.right,
      child: widget.child,
    );

    return Padding(
      padding: verticalPadding,
      child: widget.title != null
          ? Column(
              children: [
                // כותרת בלבד (ה-child עצמו יופיע בתוך PanelScrollableContent)
                _buildTitleBar(context, horizontalPadding),
                Expanded(child: scrollableChild),
              ],
            )
          : scrollableChild,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focusNode,
      // תוכן שנשמר חי, או נמצא באנימציית סגירה, אינו תחנת Tab.
      descendantsAreFocusable: widget.isOpen,
      onKeyEvent: _onKeyEvent,
      child: LayoutBuilder(
        builder: (context, constraints) => _buildPanel(context, constraints),
      ),
    );
  }

  Widget _buildPanel(BuildContext context, BoxConstraints constraints) {
    final cs = Theme.of(context).colorScheme;
    final effectiveBackgroundColor =
        widget.backgroundColor ?? AppSurfaces.navPanelBackground(context);
    final isLeft = _isLeft(context);
    final showHandle = widget.isOpen;
    final overhang = showHandle ? kPaneHandleInnerReach : 0.0;
    // בחלון צר מצמצמים את הרוחב כדי להשאיר שוליים משני הצדדים
    const sideMargin = 10.0;
    final maxPanelWidth = (constraints.maxWidth - sideMargin * 2).clamp(
      0.0,
      double.infinity,
    );
    final effectiveWidth = _currentWidth > maxPanelWidth
        ? maxPanelWidth
        : _currentWidth;
    // בחלון צר מ-minWidth הטווח היה מתהפך ו-clamp היה זורק בזמן גרירה
    final dragMaxWidth = widget.maxWidth ?? maxPanelWidth;
    final effectiveDragMax = dragMaxWidth < widget.minWidth
        ? widget.minWidth
        : dragMaxWidth;
    // בחלון צר הידית (שיוצאת החוצה מקצה הפאנל) לא תצא מהחלון: בלי הגבלה שטח
    // הלחיצה שלה נחתך, ובמגע לא נשאר בו כמעט כלום. כמו handleInset ב-
    // AdaptiveSidePane.
    final handleEdge = sideMargin + effectiveWidth - overhang;
    final handleEdgeMax = constraints.maxWidth - handleHitSize(context);
    final handleInset = handleEdge < handleEdgeMax
        ? handleEdge
        : (handleEdgeMax < 0 ? 0.0 : handleEdgeMax);

    return IgnorePointer(
      ignoring: !widget.isOpen,
      child: Stack(
        children: [
          // ── scrim ──────────────────────────────────────────────────────
          Positioned.fill(
            child: GestureDetector(
              onTap: widget.onClose,
              child: AnimatedOpacity(
                duration: AppMotion.duration(
                  context,
                  AppTokens.animPanelOpacity,
                ),
                opacity: widget.isOpen ? 1.0 : 0.0,
                child: ColoredBox(color: AppSurfaces.scrim(cs)),
              ),
            ),
          ),
          // ── הפאנל ──────────────────────────────────────────────────────
          Positioned.fill(
            child: CustomMultiChildLayout(
              delegate: _PanelLayoutDelegate(
                isLeft: isLeft,
                panelInset: sideMargin,
                handleInset: handleInset,
              ),
              children: [
                LayoutId(
                  id: _PanelSlot.panel,
                  child: AnimatedOpacity(
                    duration: AppMotion.duration(
                      context,
                      AppTokens.animPanelOpacity,
                    ),
                    opacity: widget.isOpen ? 1.0 : 0.0,
                    child: AnimatedSlide(
                      duration: AppMotion.duration(
                        context,
                        AppTokens.animPanelSlide,
                      ),
                      curve: Curves.easeInOut,
                      offset: widget.isOpen
                          ? Offset.zero
                          : (isLeft ? const Offset(-1, 0) : const Offset(1, 0)),
                      child: FloatingPanel(
                        key: _panelKey,
                        color: effectiveBackgroundColor,
                        // הידית נמשכת לכל הגובה: בקבוצה אחת איתה Tab מדלג בין השורות.
                        child: FocusTraversalGroup(
                          child: SizedBox(
                            width: effectiveWidth,
                            child: _withHeight(
                              context,
                              SafeArea(
                                child: widget.scrollable
                                    ? (_shouldBuildChild
                                          ? _buildScrollableContent(context)
                                          : const SizedBox.shrink())
                                    : Padding(
                                        padding: widget.contentPadding,
                                        child: _shouldBuildChild
                                            ? (widget.title != null
                                                  ? _buildChildWithTitle(
                                                      context,
                                                      EdgeInsets.zero,
                                                    )
                                                  : widget.child)
                                            : const SizedBox.shrink(),
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // ── הוו גרירה (מעל ה-scrim) ────────────────────────────────────
                if (showHandle)
                  LayoutId(
                    id: _PanelSlot.handle,
                    child: ResizableDragHandle(
                      isVertical: true,
                      showDivider: false,
                      invertSemanticDirection: !isLeft,
                      gripOffset: paneHandleGripOffset(
                        context,
                        paneOnRight: !isLeft,
                      ),
                      // רוחב שמור גדול מהחלון: מוצג חתוך, והערך הפנימי חייב להתאים למה
                      // שנראה, אחרת הגרירה הראשונה לא עושה כלום (אזור מת).
                      onDragStart: () {
                        if (_currentWidth > effectiveWidth) {
                          setState(() => _currentWidth = effectiveWidth);
                        }
                      },
                      onDragDelta: (delta) {
                        final d = isLeft ? delta : -delta;
                        setState(() {
                          _currentWidth = (_currentWidth + d).clamp(
                            widget.minWidth,
                            effectiveDragMax,
                          );
                        });
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

enum _PanelSlot { panel, handle }

/// ממקם את הפאנל בראש האזור, ואת ידית הרוחב לאורך הגובה שהפאנל תפס בפועל.
class _PanelLayoutDelegate extends MultiChildLayoutDelegate {
  _PanelLayoutDelegate({
    required this.isLeft,
    required this.panelInset,
    required this.handleInset,
  });

  static const double _top = 10;
  static const double _bottom = 12;

  final bool isLeft;
  final double panelInset;
  final double handleInset;

  @override
  void performLayout(Size size) {
    final maxHeight = math.max(0.0, size.height - _top - _bottom);
    void place(_PanelSlot slot, Size child, double inset) => positionChild(
      slot,
      Offset(isLeft ? inset : size.width - inset - child.width, _top),
    );

    final panel = layoutChild(
      _PanelSlot.panel,
      BoxConstraints(
        maxWidth: size.width,
        maxHeight: maxHeight,
      ),
    );
    place(_PanelSlot.panel, panel, panelInset);
    if (!hasChild(_PanelSlot.handle)) return;
    final handle = layoutChild(
      _PanelSlot.handle,
      BoxConstraints(
        maxWidth: size.width,
        minHeight: panel.height,
        maxHeight: panel.height,
      ),
    );
    place(_PanelSlot.handle, handle, handleInset);
  }

  @override
  bool shouldRelayout(_PanelLayoutDelegate oldDelegate) =>
      isLeft != oldDelegate.isLeft ||
      panelInset != oldDelegate.panelInset ||
      handleInset != oldDelegate.handleInset;
}
