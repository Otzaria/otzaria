import 'dart:async';

import 'package:flutter/material.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/misc/overlay_scroll_anchor.dart';

/// מציג תצוגה מקדימה לצד [child] כשהסמן שוהה עליו: פריט בתפריט הקשר (מפרשים,
/// קישורים) או שורת ספר בספרייה.
class HoverPreviewRegion extends StatefulWidget {
  const HoverPreviewRegion({
    super.key,
    required this.previewBuilder,
    required this.child,
    this.minWidth = 0,
    this.maxSize,
    this.openOnLongPress = true,
    this.hideOnPress = false,
    this.pinScrollAnchor,
    this.onPinned,
  });

  final WidgetBuilder previewBuilder;
  final Widget child;
  final double minWidth;

  /// ראו [LinkPreviewOverlay.showBesideMenuItem].
  final Size? maxSize;

  /// כבוי כשלחיצה ארוכה על [child] כבר פותחת תפריט.
  final bool openOnLongPress;

  /// לחיצה על [child] סוגרת את התצוגה, כדי שלא תסתיר את התפריט שנפתח ממנה.
  final bool hideOnPress;

  /// העוגן בדף שהתצוגה המקובעת זזה איתו בגלילה.
  final OverlayScrollAnchor? Function()? pinScrollAnchor;

  /// לחיצה בתוך התצוגה קיבעה אותה.
  final VoidCallback? onPinned;

  @override
  State<HoverPreviewRegion> createState() => _HoverPreviewRegionState();
}

/// אזור בתוך [HoverPreviewRegion] שיש לו רמז משלו: שהייה עליו סוגרת את
/// התצוגה, כדי שלא יוצגו שניהם יחד. מעבר מעליו בדרך אל התצוגה אינו סוגר.
class HoverPreviewExclusion extends StatelessWidget {
  const HoverPreviewExclusion({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final region = context.findAncestorStateOfType<_HoverPreviewRegionState>();
    if (region == null) return child;
    return MouseRegion(
      onEnter: (_) => region._enterExclusion(),
      onExit: (_) {
        if (region.mounted) region._exitExclusion();
      },
      child: child,
    );
  }
}

class _HoverPreviewRegionState extends State<HoverPreviewRegion> {
  static const Duration _showDelay = Duration(milliseconds: 400);

  /// די למעבר איטי מעל כפתור בדרך מהשורה אל התצוגה שלצידה.
  static const Duration _exclusionDelay = Duration(milliseconds: 350);

  Timer? _showTimer;
  Timer? _exclusionTimer;
  Object? _panelToken;
  bool _pinned = false;

  @override
  void dispose() {
    _showTimer?.cancel();
    _exclusionTimer?.cancel();
    if (!_pinned && _panelToken != null) {
      LinkPreviewOverlay.dismiss(token: _panelToken);
    }
    super.dispose();
  }

  void _scheduleShow() {
    if (_panelToken != null) {
      LinkPreviewOverlay.cancelScheduledHide(_panelToken);
      return;
    }
    _showTimer?.cancel();
    _showTimer = Timer(_showDelay, () {
      if (mounted) _showPreview();
    });
  }

  void _scheduleHide() {
    _showTimer?.cancel();
    _showTimer = null;
    if (_panelToken != null) LinkPreviewOverlay.scheduleHide(_panelToken);
  }

  void _enterExclusion() {
    _showTimer?.cancel();
    _showTimer = null;
    _exclusionTimer?.cancel();
    _exclusionTimer = Timer(_exclusionDelay, _hideNow);
  }

  void _exitExclusion() {
    _exclusionTimer?.cancel();
    _exclusionTimer = null;
    _scheduleShow();
  }

  void _hideNow() {
    _showTimer?.cancel();
    _showTimer = null;
    _exclusionTimer?.cancel();
    _exclusionTimer = null;
    if (_panelToken != null) LinkPreviewOverlay.dismiss(token: _panelToken);
  }

  Rect? _itemGlobalRect() {
    final itemRenderObject = context.findRenderObject();
    if (itemRenderObject is! RenderBox || !itemRenderObject.hasSize) {
      return null;
    }
    return MatrixUtils.transformRect(
      itemRenderObject.getTransformTo(null),
      Offset.zero & itemRenderObject.size,
    );
  }

  void _showPreview({bool touchTriggered = false}) {
    final itemRect = _itemGlobalRect();
    if (itemRect == null) return;
    _panelToken = LinkPreviewOverlay.showBesideMenuItem(
      context,
      contentBuilder: widget.previewBuilder,
      itemGlobalRect: itemRect,
      minWidth: widget.minWidth,
      maxSize: widget.maxSize,
      touchTriggered: touchTriggered,
      scrollAnchor: widget.pinScrollAnchor?.call(),
      onPinned: () {
        _pinned = true;
        widget.onPinned?.call();
      },
      onDismissed: () {
        _panelToken = null;
        _pinned = false;
      },
    );
  }

  void _handleLongPress() {
    if (_panelToken != null) return;
    _showTimer?.cancel();
    _showTimer = null;
    _showPreview(touchTriggered: true);
  }

  @override
  Widget build(BuildContext context) {
    Widget child = MouseRegion(
      onEnter: (_) => _scheduleShow(),
      onExit: (_) => _scheduleHide(),
      child: widget.child,
    );
    if (widget.hideOnPress) {
      child = Listener(onPointerDown: (_) => _hideNow(), child: child);
    }
    if (!widget.openOnLongPress) return child;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: _handleLongPress,
      child: child,
    );
  }
}
