import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/tab_drag_preview.dart';
import 'package:otzaria/core/windowing/tab_thumbnail_cache.dart';
import 'package:otzaria/theme/app_tokens.dart';

class TabThumbnailScope extends InheritedWidget {
  const TabThumbnailScope({
    super.key,
    required this.tab,
    required this.cache,
    this.selected = false,
    this.onActivate,
    required super.child,
  });

  final Object tab;
  final TabThumbnailCache cache;

  /// תוכן הכרטיסייה הפעילה כבר מוצג, ולכן אין לה תמונה ממוזערת.
  final bool selected;

  /// לחיצה על החלונית עוברת לכרטיסייה, כמו בשורת המשימות. כשאין — החלונית
  /// שקופה לעכבר (למשל בעמודה הצדדית, שבה היא מכסה את הכרטיסיות שמתחת).
  final VoidCallback? onActivate;

  static TabThumbnailScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TabThumbnailScope>();

  @override
  bool updateShouldNotify(TabThumbnailScope oldWidget) =>
      !identical(tab, oldWidget.tab) ||
      !identical(cache, oldWidget.cache) ||
      selected != oldWidget.selected ||
      // הפונקציה נוצרת מחדש בכל בנייה של הרצועה ומפעילה תמיד את [tab]; השוואה
      // שלה הודיעה לכל הכרטיסיות על כל שינוי ברצועה.
      (onActivate == null) != (oldWidget.onActivate == null);
}

class TabThumbnailTooltip extends StatelessWidget {
  const TabThumbnailTooltip({
    super.key,
    required this.source,
    required this.message,
    required this.triggerMode,
    this.anchorContext,
    required this.child,
  });

  final TabThumbnailScope source;
  final String message;
  final TooltipTriggerMode triggerMode;
  final BuildContext? Function()? anchorContext;
  final Widget child;

  Offset? _anchorTarget(BuildContext context) {
    final anchor = anchorContext?.call();
    final render = anchor != null && anchor.mounted
        ? anchor.findRenderObject()
        : null;
    if (render is! RenderBox || !render.hasSize) return null;

    final overlay = Overlay.maybeOf(context)?.context.findRenderObject();
    if (overlay is! RenderBox) return null;
    return render.localToGlobal(
      render.size.center(Offset.zero),
      ancestor: overlay,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = TooltipTheme.of(context);
    if (!TooltipVisibility.of(context)) return child;
    Offset? overlayAnchor;
    return RawTooltip(
      semanticsTooltip: theme.excludeFromSemantics == true ? null : message,
      triggerMode: triggerMode,
      hoverDelay: theme.waitDuration ?? Duration.zero,
      touchDelay: theme.showDuration ?? const Duration(milliseconds: 1500),
      dismissDelay: theme.exitDuration ?? const Duration(milliseconds: 100),
      enableFeedback: theme.enableFeedback ?? true,
      // חלונית שאינה שקופה לעכבר נשארת פתוחה כל עוד העכבר עליה.
      ignorePointer: source.onActivate == null,
      positionDelegate: (position) => positionDependentBox(
        size: position.overlaySize,
        childSize: position.tooltipSize,
        target: overlayAnchor ?? position.target,
        verticalOffset: theme.verticalOffset ?? AppTokens.spaceLG,
        preferBelow: theme.preferBelow ?? true,
      ),
      tooltipBuilder: (_, animation) {
        // RawTooltip בונה את התוכן ב־OverlayChildLayoutBuilder, אחרי פריסת העוגן.
        overlayAnchor = _anchorTarget(context);
        return FadeTransition(
          opacity: animation,
          child: ExcludeSemantics(
            child: _ActivatablePreview(
              tab: source.tab,
              onActivate: source.onActivate,
              child: _TabThumbnailBody(
                tab: source.tab,
                cache: source.selected ? null : source.cache,
                message: message,
              ),
            ),
          ),
        );
      },
      child: child,
    );
  }
}

/// ריחוף על החלונית מציץ בכרטיסייה באזור הקריאה ([AppWindowKeys.tabPeek]),
/// ולחיצה עוברת אליה. הלחיצה נקלטת כבר בירידת הכפתור: RawTooltip סוגר את
/// עצמו בכל ירידת מצביע, ולחיצה שהייתה מחכה לשחרור הייתה נקטעת עם הסרתו.
class _ActivatablePreview extends StatefulWidget {
  const _ActivatablePreview({
    required this.tab,
    required this.onActivate,
    required this.child,
  });

  final Object tab;
  final VoidCallback? onActivate;
  final Widget child;

  @override
  State<_ActivatablePreview> createState() => _ActivatablePreviewState();
}

class _ActivatablePreviewState extends State<_ActivatablePreview> {
  ValueNotifier<Object?>? _peek;

  void _endPeek() {
    if (identical(_peek?.value, widget.tab)) _peek!.value = null;
  }

  @override
  void dispose() {
    // MouseRegion אינו קורא ל-onExit כשהחלונית נסגרת מתחת לעכבר.
    _endPeek();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final onActivate = widget.onActivate;
    // בלי onActivate (העמודה הצדדית) החלונית שקופה לעכבר.
    if (onActivate == null) return widget.child;
    final peek = _peek = AppWindowKeys.of(context).tabPeek;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => peek.value = widget.tab,
      onExit: (_) => _endPeek(),
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (event.buttons == kPrimaryButton) onActivate();
        },
        child: widget.child,
      ),
    );
  }
}

class _TabThumbnailBody extends StatefulWidget {
  const _TabThumbnailBody({
    required this.tab,
    required this.cache,
    required this.message,
  });

  final Object tab;
  final TabThumbnailCache? cache;
  final String message;

  @override
  State<_TabThumbnailBody> createState() => _TabThumbnailBodyState();
}

class _TabThumbnailBodyState extends State<_TabThumbnailBody> {
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    _image = widget.cache?.cloneFor(widget.tab);
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final tab = widget.tab;
    final cache = widget.cache;
    if (cache == null) return;
    try {
      await cache.refresh(tab);
    } catch (_) {
      // צילום הוא תוספת לכותרת; כשל משאיר את השם המלא זמין.
      return;
    }
    if (!mounted ||
        !identical(tab, widget.tab) ||
        !identical(cache, widget.cache)) {
      return;
    }
    final image = cache.cloneFor(tab);
    if (image == null) return;
    final previous = _image;
    setState(() => _image = image);
    previous?.dispose();
  }

  @override
  void didUpdateWidget(covariant _TabThumbnailBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.tab, oldWidget.tab) ||
        !identical(widget.cache, oldWidget.cache)) {
      _image?.dispose();
      _image = widget.cache?.cloneFor(widget.tab);
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = TooltipTheme.of(context);
    final image = _image;
    return Padding(
      padding:
          theme.margin ??
          const EdgeInsets.symmetric(horizontal: AppTokens.spaceSM),
      child: DecoratedBox(
        decoration: theme.decoration ?? const BoxDecoration(),
        child: Padding(
          padding: theme.padding ?? const EdgeInsets.all(AppTokens.spaceSM),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kMiniPreviewWidth),
            child: DefaultTextStyle.merge(
              style: theme.textStyle ?? Theme.of(context).textTheme.bodySmall,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.message,
                    textAlign: theme.textAlign ?? TextAlign.center,
                  ),
                  if (image != null) ...[
                    const SizedBox(height: AppTokens.spaceSM),
                    ClipRRect(
                      borderRadius: AppTokens.borderRadiusAll,
                      child: RawImage(
                        image: image,
                        width: kMiniPreviewWidth,
                        height: math.min(
                          kMiniPreviewMaxHeight,
                          kMiniPreviewWidth * image.height / image.width,
                        ),
                        fit: BoxFit.contain,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
