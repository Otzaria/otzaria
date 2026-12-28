import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/history/view/history_screen.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_header.dart';
import 'package:otzaria/settings/l10n/chrome_directionality.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/escape_layers.dart';
import 'package:otzaria/workspaces/view/workspaces_view.dart';

/// המקום של חלוניות פס הכותרת: עמודה כשהחלונית נעוצה, ובלי רוחב כשהיא צפה
/// מתחת לכפתור שלה או סגורה. חייב להיות מורכב תמיד, גם בלי נעיצה.
class TitleBarFlyoutDock extends StatelessWidget {
  const TitleBarFlyoutDock({super.key});

  /// עד רוחב חלון זה (כולל) אין מקום לעמודה ולטקסט זה לצד זה.
  static const double _maxUndockableWindow = 760;

  /// מעל רוחב חלון זה העמודה רחבה יותר.
  static const double _maxNarrowDockWindow = 1200;

  /// רוחב העמודה לפי רוחב החלון. null — החלון צר מכדי לנעוץ.
  static double? widthFor(double windowWidth) {
    if (windowWidth <= _maxUndockableWindow) return null;
    return windowWidth > _maxNarrowDockWindow ? 340 : 290;
  }

  @override
  Widget build(BuildContext context) => _FlyoutHost(
    controller: TitleBarFlyoutController.of(context),
  );
}

class _FlyoutHost extends StatefulWidget {
  const _FlyoutHost({required this.controller});

  final TitleBarFlyoutController controller;

  @override
  State<_FlyoutHost> createState() => _FlyoutHostState();
}

class _FlyoutHostState extends State<_FlyoutHost> {
  /// התוכן עובר בין החלונית הצפה לעמודה בלי לאבד חיפוש, עריכה וגלילה.
  final _contentKey = GlobalKey(debugLabel: 'titleBarFlyoutContent');
  final _portal = OverlayPortalController();
  final _focusNode = FocusNode(
    debugLabel: 'titleBarFlyout',
    canRequestFocus: false,
    skipTraversal: true,
  );
  FocusNode? _previousFocus;
  TitleBarFlyout? _shown;
  Size? _windowSize;
  double _lastDockWidth = 0;

  TitleBarFlyoutController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    if (_controller.flyout != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onChanged();
      });
    }
  }

  @override
  void didUpdateWidget(_FlyoutHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == _controller) return;
    oldWidget.controller.removeListener(_onChanged);
    _controller.addListener(_onChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    if (_windowSize == size) return;
    _windowSize = size;
    // הכפתור זז רק בפריסה של הפריים הזה, והעיגון נמדד אחריה.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _shown != null) setState(_sync);
    });
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.isDocked = false;
    EscapeLayers.remove(_onEarlyKey);
    _focusNode.dispose();
    super.dispose();
  }

  double? get _dockWidth => _controller.isPinned
      ? TitleBarFlyoutDock.widthFor(MediaQuery.sizeOf(context).width)
      : null;

  void _onChanged() {
    final flyout = _controller.flyout;
    if (_shown == null && flyout != null) {
      _previousFocus = FocusManager.instance.primaryFocus;
    } else if (flyout == null && _shown != null) {
      final previous = _previousFocus;
      _previousFocus = null;
      if (_focusNode.hasFocus && (previous?.context?.mounted ?? false)) {
        previous!.requestFocus();
      }
    }
    setState(() {
      _shown = flyout;
      _sync();
    });
  }

  void _sync() {
    final docked = _shown != null && _dockWidth != null;
    final floating = _shown != null && !docked;
    _controller.isDocked = docked;
    if (floating) {
      EscapeLayers.add(_onEarlyKey);
      if (!_portal.isShowing) _portal.show();
    } else {
      EscapeLayers.remove(_onEarlyKey);
      if (_portal.isShowing) _portal.hide();
    }
  }

  bool get _isTopRoute => ModalRoute.isCurrentOf(context) ?? true;

  static bool _isEscape(KeyEvent event) =>
      event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape;

  /// ESC כשהפוקוס מחוץ לחלונית הצפה: נבלע לפני הספר שמתחתיה. בתוכה הצאצאים
  /// (עריכה, אישור מחיקה) קודמים, ואז [_onKeyEvent].
  KeyEventResult _onEarlyKey(KeyEvent event) {
    if (!_isEscape(event) ||
        !mounted ||
        !_isTopRoute ||
        !AppWindowKeys.isActiveWindow(context) ||
        _focusNode.hasFocus) {
      return KeyEventResult.ignored;
    }
    _controller.close();
    return KeyEventResult.handled;
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (!_isEscape(event)) return KeyEventResult.ignored;
    _controller.close();
    return KeyEventResult.handled;
  }

  void _onTapOutside(PointerDownEvent event) {
    if (_controller.isDocked || !_isTopRoute) return;
    // לחיצה בתפריט הקשר של שורה פוגעת ב-overlay שמעל המסך, ולא במסך עצמו.
    final screen = ModalRoute.of(context)?.subtreeContext?.findRenderObject();
    if (screen != null) {
      final result = HitTestResult();
      WidgetsBinding.instance.hitTestInView(
        result,
        event.position,
        View.of(context).viewId,
      );
      if (!result.path.any((entry) => identical(entry.target, screen))) return;
    }
    _controller.close();
  }

  /// הכפתור בקואורדינטות ה-overlay; null כשהוא מוסתר (מסך מלא, קריאה נקייה).
  Rect? _anchorRect(RenderBox overlay) {
    final box = _controller.anchorContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final rect =
        overlay.globalToLocal(box.localToGlobal(Offset.zero)) & box.size;
    final visible = (Offset.zero & overlay.size).overlaps(rect.deflate(1));
    return visible && !rect.isEmpty ? rect : null;
  }

  Widget _buildContent() {
    final book = _controller.bookFilter;
    final docked = _controller.isDocked;
    return TapRegion(
      key: _contentKey,
      groupId: _controller,
      onTapOutside: _onTapOutside,
      child: Focus(
        focusNode: _focusNode,
        onKeyEvent: _onKeyEvent,
        child: FocusTraversalGroup(
          child: TitleBarFlyoutScope(
            isDocked: docked,
            canPin:
                TitleBarFlyoutDock.widthFor(MediaQuery.sizeOf(context).width) !=
                null,
            child: _FlyoutSurface(
              docked: docked,
              // תוכן עברי, כמו החלוניות שבצד: RTL גם כשהכרום LTR (issue #8372).
              child: ContentDirectionality(
                child: switch (_shown!) {
                  TitleBarFlyout.history => const HistoryView(),
                  TitleBarFlyout.bookmarks => BookmarkView(
                    key: ValueKey(book == null ? null : bookIdentity(book)),
                    bookFilter: book,
                  ),
                  TitleBarFlyout.workspaces => const WorkspacesView(),
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFloating(BuildContext overlayContext) {
    final overlay = Overlay.of(context).context.findRenderObject();
    final anchor = overlay is RenderBox ? _anchorRect(overlay) : null;
    final media = MediaQuery.of(context);
    return CustomSingleChildLayout(
      delegate: _FloatingLayout(
        width: math.max(
          AppDensity.widthOf(context, _FloatingLayout.regularWidth),
          _FloatingLayout.minWidth,
        ),
        anchor: anchor,
        isRtl: Directionality.of(context) == TextDirection.rtl,
        fallbackTop: media.padding.top + AppTokens.spaceSM,
        bottomInset: math.max(media.viewInsets.bottom, media.padding.bottom),
      ),
      child: _buildContent(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final docked = _shown != null && _controller.isDocked;
    _lastDockWidth = _dockWidth ?? _lastDockWidth;
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: _buildFloating,
      child: docked
          // חלון שהוצר: העמודה נשארת לפריים אחד, עד ש-[_sync] מעביר לחלונית צפה.
          ? SizedBox(
              width: _dockWidth ?? _lastDockWidth,
              child: _buildContent(),
            )
          : const SizedBox.shrink(),
    );
  }
}

/// המשטח: חלונית מוגבהת כשהיא צפה, ועמודה עם קו בצד הטקסט כשהיא נעוצה.
/// אותו מבנה בשני המצבים, כדי שהמעבר ביניהם לא יבנה את התוכן מחדש.
class _FlyoutSurface extends StatelessWidget {
  const _FlyoutSurface({required this.docked, required this.child});

  final bool docked;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final side = BorderSide(color: cs.outlineVariant);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: docked ? 1 : 0, end: 1),
      duration: AppMotion.duration(context, AppTokens.animFast),
      builder: (context, opacity, child) =>
          Opacity(opacity: opacity, child: child),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: docked ? null : AppTokens.borderRadiusAll,
          boxShadow: docked ? null : AppShadows.floating(cs),
        ),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: docked ? null : AppTokens.borderRadiusAll,
            border: docked
                ? BorderDirectional(end: side)
                : Border.fromBorderSide(side),
          ),
          child: Material(
            color: AppSurfaces.topBarBackground(context),
            borderRadius: docked ? null : AppTokens.borderRadiusAll,
            clipBehavior: Clip.antiAlias,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// מתחת לכפתור, קצה התחלה מול קצה התחלה, בתוך גבולות החלון. בלי כפתור —
/// בפינת ההתחלה העליונה.
class _FloatingLayout extends SingleChildLayoutDelegate {
  const _FloatingLayout({
    required this.width,
    required this.anchor,
    required this.isRtl,
    required this.fallbackTop,
    required this.bottomInset,
  });

  static const double regularWidth = 384;

  /// המזערי במצומצם: בפחות מזה הלשונית האחרונה של ההיסטוריה נחתכת בקצה.
  static const double minWidth = 320;
  static const double _maxHeight = 640;
  static const double _margin = AppTokens.spaceSM;

  /// [regularWidth] לפי הצפיפות ([AppDensity.widthOf]), עד [minWidth].
  final double width;
  final Rect? anchor;
  final bool isRtl;
  final double fallbackTop;
  final double bottomInset;

  /// כפתור נמוך במסך לא ידחק את החלונית אל מחוץ לחלון.
  double _top(double windowHeight) => math.min(
    anchor == null ? fallbackTop : anchor!.bottom + AppTokens.spaceXS,
    windowHeight / 2,
  );

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final width = math.max(
      0.0,
      math.min(this.width, constraints.maxWidth - 2 * _margin),
    );
    final room =
        constraints.maxHeight -
        _top(constraints.maxHeight) -
        _margin -
        bottomInset;
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: room.clamp(0.0, _maxHeight),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final anchor = this.anchor;
    final double left;
    if (isRtl) {
      left = (anchor?.right ?? size.width - _margin) - childSize.width;
    } else {
      left = anchor?.left ?? _margin;
    }
    final maxLeft = math.max(_margin, size.width - childSize.width - _margin);
    return Offset(left.clamp(_margin, maxLeft), _top(size.height));
  }

  @override
  bool shouldRelayout(_FloatingLayout oldDelegate) =>
      width != oldDelegate.width ||
      anchor != oldDelegate.anchor ||
      isRtl != oldDelegate.isRtl ||
      fallbackTop != oldDelegate.fallbackTop ||
      bottomInset != oldDelegate.bottomInset;
}
