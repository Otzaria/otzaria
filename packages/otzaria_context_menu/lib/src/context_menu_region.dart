import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'menu_metrics.dart';
import 'menu_placement.dart';
import 'menu_models.dart';
import 'menu_presentation.dart';
import 'menu_rows.dart';
import 'menu_visuals.dart';
import 'submenu_button.dart';

part 'context_menu_gestures.dart';
part 'context_menu_entries.dart';
part 'context_menu_rows.dart';
part 'lazy_submenu_button.dart';
part 'menu_keyboard.dart';
part 'windowed_menu_rows.dart';

/// המחווה הראשונה באצבע באזור, לפני שנבחר טקסט.
enum TouchLongPressBehavior { openMenu, selectText }

class ContextMenuRegion extends StatefulWidget {
  final MenuPresentation presentation;
  final MenuEscapeRegistrar registerEscape;

  /// האם האזור יושב בחלון הפעיל. מקשים מגיעים לכל החלונות, ולכן פתיחה
  /// מהמקלדת נבדקת מולו. ברירת המחדל: תמיד פעיל.
  final bool Function(BuildContext context)? isActiveWindow;
  final void Function(BuildContext context, Offset position)? onMenuOpening;
  final MenuPreviewWrapper? previewWrapper;
  final VoidCallback? onMenuClosed;
  final Widget child;
  final List<AppContextMenuEntry> Function(BuildContext, Offset) menuBuilder;
  final Future<bool> Function(Offset)? prepareMenu;
  final Map<String, GlobalKey>? menuItemKeysByLabel;

  final GestureTapDownCallback? onSecondaryTapDown;

  /// נקרא כשהסמן נכנס לאזור. משמש לטעינה מקדימה של תוכן שהתפריט יצטרך —
  /// כך הוא נבנה עם נתונים מוכנים במקום להציג "טוען…".
  final VoidCallback? onHoverEnter;

  /// האם לחיצה ארוכה במגע או בעט פותחת את תפריט ההקשר.
  final bool openOnLongPress;

  /// מאפשר ל-SelectionArea העוטף להתחיל בחירה בהחזקה באצבע.
  /// מחוות התפריט על בחירה קיימת ועל עט נשמרות בשני המצבים.
  final TouchLongPressBehavior touchLongPressBehavior;

  final bool Function(Offset globalPosition)?
  shouldPreserveSelectionOnSecondaryTap;

  const ContextMenuRegion({
    super.key,
    required this.child,
    required this.menuBuilder,
    this.prepareMenu,
    required this.presentation,
    required this.registerEscape,
    this.isActiveWindow,
    this.onMenuOpening,
    this.previewWrapper,
    this.onMenuClosed,
    this.menuItemKeysByLabel,
    this.onSecondaryTapDown,
    this.onHoverEnter,
    this.shouldPreserveSelectionOnSecondaryTap,
    this.openOnLongPress = true,
    this.touchLongPressBehavior = TouchLongPressBehavior.openMenu,
  });

  @override
  State<ContextMenuRegion> createState() => ContextMenuRegionState();
}

class ContextMenuRegionState extends State<ContextMenuRegion> {
  static const double _contextMenuScreenPadding = 8;
  static const double _contextMenuMaxWidth = 320;

  // ה-Listener של אזור מקונן רץ לפני של העוטף; התפריט הקרוב ביותר גובר.
  static PointerEvent? _menuOpenedForEvent;
  static ({ContextMenuRegionState region, PointerEvent? trigger})? _pendingMenu;

  int _openRequest = 0;

  bool _isMenuOpen = false;
  bool _isMenuVisible = false;
  OverlayEntry? _menuOverlayEntry;
  // נקודת הנגיעה (בקואורדינטות ה-overlay) כשהתפריט נפתח באצבע; אחרת null.
  // התפריט נפתח לצד האצבע ולא מתחתיה, כדי שהיא לא תכסה את הפריטים.
  Offset? _fingerAnchor;

  // סוג ההתקן של הנגיעה האחרונה באזור: onLongPressStart לא מדווח אותו.
  PointerDeviceKind? _lastPointerKind;
  final GlobalKey _menuPanelKey = GlobalKey();
  Offset? _currentMenuOffset;
  // מיקום והצגה בלבד: הפאנל עצמו לא נבנה מחדש כשהוא רק זז או מוצג.
  final _placement = ValueNotifier<int>(0);
  Size? _menuBuiltForOverlay;
  double? _menuAnchorX;

  VoidCallback? _unregisterEscape;
  final _swallowedKeys = <LogicalKeyboardKey>{};
  late final _keyboard = _MenuKeyboard(
    isRtl: () => Directionality.of(context) == TextDirection.rtl,
  );

  MenuPresentation get presentation => widget.presentation;

  bool get _isCurrent => mounted && (ModalRoute.isCurrentOf(context) ?? true);

  bool get _isActiveWindow =>
      mounted && (widget.isActiveWindow?.call(context) ?? true);

  @override
  void initState() {
    super.initState();
    _KeyboardMenuOpener.attach(this);
  }

  @override
  void didUpdateWidget(ContextMenuRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isMenuOpen && oldWidget.registerEscape != widget.registerEscape) {
      _unregisterEscape?.call();
      _unregisterEscape = widget.registerEscape(_handleKey);
    }
    if (oldWidget.presentation != widget.presentation) _rebuildOpenMenu();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rebuildOpenMenu();
  }

  void _rebuildOpenMenu() {
    if (_menuOverlayEntry == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _menuOverlayEntry?.markNeedsBuild();
    });
  }

  @visibleForTesting
  String? get debugKeyboardActiveId => _keyboard.activeId;

  final _submenuControllers = <MenuController, int>{};

  @visibleForTesting
  int get debugTrackedSubmenuControllerCount => _submenuControllers.length;

  @override
  void dispose() {
    _cancelPendingMenu();
    _KeyboardMenuOpener.detach(this);
    _keyboard.dispose();
    _removeContextMenuOverlay();
    _placement.dispose();
    super.dispose();
  }

  static bool _isNavigationKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.arrowUp ||
      key == LogicalKeyboardKey.arrowDown ||
      key == LogicalKeyboardKey.arrowLeft ||
      key == LogicalKeyboardKey.arrowRight ||
      key == LogicalKeyboardKey.home ||
      key == LogicalKeyboardKey.end ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.space;

  // התפריט אינו מקבל פוקוס (כדי לשמור את הבחירה), לכן המקשים נתפסים לפני עץ
  // הפוקוס ונבלעים — Escape שלא ינקה גם הדגשה/בחירה או יצא ממסך מלא, וחיצים
  // שלא יגללו את הקורא שמאחור.
  KeyEventResult _handleKey(KeyEvent event) {
    if (!(ModalRoute.isCurrentOf(context) ?? true)) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) _handleEscape();
      return KeyEventResult.handled;
    }
    if (!_isNavigationKey(key)) return KeyEventResult.ignored;
    if (event is KeyUpEvent) {
      return _swallowedKeys.remove(key)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isShiftPressed ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    // נרשם לפני הפעולה: פעולה שסוגרת את התפריט מעבירה אותו להמשך הנבלע.
    _swallowedKeys.add(key);
    _keyboard.handleKey(key, isRepeat: event is KeyRepeatEvent);
    return KeyEventResult.handled;
  }

  void _handleEscape() {
    final openSubmenus = _submenuControllers.entries
        .where((entry) => entry.key.isOpen)
        .toList();
    if (openSubmenus.isEmpty) {
      _closeContextMenu();
      return;
    }
    final deepest = openSubmenus
        .map((entry) => entry.value)
        .reduce((a, b) => a > b ? a : b);
    final closing = {
      for (final entry in openSubmenus)
        if (entry.value == deepest) entry.key,
    };
    for (final controller in closing) {
      controller.close();
    }
    _keyboard.syncWithOpenSubmenus(closing: closing);
  }

  void _notifyMenuTarget(Offset globalPosition) {
    final box = context.findRenderObject();
    widget.onSecondaryTapDown?.call(
      TapDownDetails(
        globalPosition: globalPosition,
        localPosition: box is RenderBox && box.hasSize
            ? box.globalToLocal(globalPosition)
            : globalPosition,
      ),
    );
  }

  bool _openFromKeyboard(Offset globalPosition) {
    _notifyMenuTarget(globalPosition);
    _openContextMenu(globalPosition);
    return _isMenuOpen || identical(_pendingMenu?.region, this);
  }

  void _removeContextMenuOverlay() {
    final hadOpenMenu = _menuOverlayEntry != null;
    _unregisterEscape?.call();
    _unregisterEscape = null;
    _submenuControllers.clear();
    _keyboard.reset();
    _KeyboardMenuOpener.holdUntilRelease(_swallowedKeys);
    _swallowedKeys.clear();
    final overlayEntry = _menuOverlayEntry;
    _menuOverlayEntry = null;
    // OverlayEntry is a Listenable; removing it from the overlay does not
    // dispose the entry or its listeners.
    overlayEntry?.remove();
    overlayEntry?.dispose();
    _currentMenuOffset = null;
    _menuAnchorX = null;
    _fingerAnchor = null;
    _isMenuVisible = false;
    if (hadOpenMenu) widget.onMenuClosed?.call();
  }

  void _cancelPendingMenu() {
    if (!identical(_pendingMenu?.region, this)) return;
    _pendingMenu = null;
    _openRequest++;
  }

  void _closeContextMenu() {
    _cancelPendingMenu();
    _removeContextMenuOverlay();
    if (_isMenuOpen && mounted) {
      setState(() => _isMenuOpen = false);
    }
  }

  Future<void> showMenu() async {
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return;
    }
    await _openContextMenu(
      renderObject.localToGlobal(renderObject.size.center(Offset.zero)),
    );
  }

  /// פתיחה מפעולת נגישות מכינה את היעד כמו פתיחה מהמקלדת.
  Future<void> showMenuFromSemantics() async {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final position = box.localToGlobal(box.size.center(Offset.zero));
    _notifyMenuTarget(position);
    await _openContextMenu(position);
  }

  Future<void> openMenuAt(Offset globalPosition, {PointerDeviceKind? kind}) =>
      _openContextMenu(globalPosition, kind: kind);

  double _resolveContextMenuMaxWidth(double overlayWidth) {
    // On very narrow windows, the available viewport takes precedence over
    // the normal menu minimum. Do not render a menu wider than its overlay.
    final availableWidth = overlayWidth - (_contextMenuScreenPadding * 2);
    return availableWidth.clamp(0.0, _contextMenuMaxWidth).toDouble();
  }

  bool _isPointerInsideMenu(Offset globalPosition) {
    final renderObject = _menuPanelKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return false;
    }

    final menuRect = MatrixUtils.transformRect(
      renderObject.getTransformTo(null),
      Offset.zero & renderObject.size,
    );
    return menuRect.contains(globalPosition);
  }

  (Offset, bool) _calculateMenuOffset(
    RenderBox overlayRenderBox,
    Offset overlayPosition,
    List<AppContextMenuEntry> entries,
    AppMenuMetrics metrics,
  ) {
    final estimatedHeight =
        entries.fold<double>(
          metrics.menuPadding.vertical,
          (sum, entry) =>
              sum +
              (entry.deferredEntry != null
                  ? 0
                  : entry.isDivider
                  ? metrics.dividerHeight
                  // שורת אייקונים גבוהה מפריט רגיל (אייקון + כיתוב + ריפודים).
                  : entry.iconRowActions != null
                  ? metrics.iconSize + 28
                  : metrics.itemHeight),
        ) +
        8;
    if (_fingerAnchor != null) {
      // הרוחב עוד לא ידוע (התפריט נמדד אחרי הבנייה הראשונה) — מעריכים במקסימום.
      final placement = placeMenuAwayFromFinger(
        overlay: overlayRenderBox.size,
        anchor: overlayPosition,
        panel: Size(
          _resolveContextMenuMaxWidth(overlayRenderBox.size.width),
          estimatedHeight,
        ),
        isRtl: Directionality.of(context) == TextDirection.rtl,
        screenPadding: _contextMenuScreenPadding,
      );
      return (
        placement.topLeft,
        placement.side == TouchMenuSide.above ||
            (placement.side == TouchMenuSide.fallback &&
                placement.topLeft.dy < overlayPosition.dy),
      );
    }
    final spaceAbove = overlayPosition.dy;
    final spaceBelow = overlayRenderBox.size.height - overlayPosition.dy;
    final shouldOpenAbove =
        spaceBelow < estimatedHeight && spaceAbove > spaceBelow;
    final maxAnchorX = (overlayRenderBox.size.width - _contextMenuScreenPadding)
        .clamp(_contextMenuScreenPadding, double.infinity)
        .toDouble();
    final dx = overlayPosition.dx
        .clamp(_contextMenuScreenPadding, maxAnchorX)
        .toDouble();
    final rawDy = shouldOpenAbove
        ? overlayPosition.dy - estimatedHeight
        : overlayPosition.dy;
    final maxDy =
        (overlayRenderBox.size.height -
                metrics.itemHeight -
                _contextMenuScreenPadding)
            .clamp(_contextMenuScreenPadding, double.infinity)
            .toDouble();
    final dy = rawDy.clamp(_contextMenuScreenPadding, maxDy).toDouble();

    return (Offset(dx, dy), shouldOpenAbove);
  }

  /// כשהתפריט נפתח כלפי מעלה, שורת האייקונים (שמטבעה בראש) מתרחקת מהעכבר.
  /// מעבירים אותה לתחתית כדי שתישאר צמודה לעכבר — כמו ב-Windows 11.
  List<AppContextMenuEntry> _iconRowAtBottom(
    List<AppContextMenuEntry> entries,
  ) {
    final index = entries.indexWhere((e) => e.iconRowActions != null);
    if (index < 0) return entries;
    final iconRow = entries[index];
    final rest = [
      for (var i = 0; i < entries.length; i++)
        if (i != index && !(i == index + 1 && entries[i].isDivider)) entries[i],
    ];
    final normalized = _normalizeEntries(rest);
    if (normalized.isEmpty) return [iconRow];
    return [...normalized, const AppContextMenuEntry.divider(), iconRow];
  }

  void _repositionContextMenuWithinOverlay(Size overlaySize) {
    final renderObject = _menuPanelKey.currentContext?.findRenderObject();
    final currentOffset = _currentMenuOffset;
    if (renderObject is! RenderBox ||
        !renderObject.hasSize ||
        currentOffset == null ||
        _menuOverlayEntry == null) {
      return;
    }

    final panelSize = renderObject.size;
    final finger = _fingerAnchor;
    if (finger != null) {
      _currentMenuOffset = placeMenuAwayFromFinger(
        overlay: overlaySize,
        anchor: finger,
        panel: panelSize,
        isRtl: Directionality.of(context) == TextDirection.rtl,
        screenPadding: _contextMenuScreenPadding,
      ).topLeft;
      _isMenuVisible = true;
      _showPlacement(overlaySize);
      return;
    }
    final maxDx =
        (overlaySize.width - panelSize.width - _contextMenuScreenPadding)
            .clamp(_contextMenuScreenPadding, double.infinity)
            .toDouble();
    final maxDy =
        (overlaySize.height - panelSize.height - _contextMenuScreenPadding)
            .clamp(_contextMenuScreenPadding, double.infinity)
            .toDouble();

    // Anchor toward the opener's reading direction, flipping only when
    // there is insufficient room. RTL grows left; LTR grows right.
    final anchorX = _menuAnchorX ?? currentOffset.dx;
    final leftDx = anchorX - panelSize.width;
    final rightDx = anchorX;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final targetDx = isRtl
        ? (leftDx >= _contextMenuScreenPadding ? leftDx : rightDx)
        : (rightDx + panelSize.width <=
                  overlaySize.width - _contextMenuScreenPadding
              ? rightDx
              : leftDx);

    final adjustedOffset = Offset(
      targetDx.clamp(_contextMenuScreenPadding, maxDx).toDouble(),
      currentOffset.dy.clamp(_contextMenuScreenPadding, maxDy).toDouble(),
    );

    _currentMenuOffset = adjustedOffset;
    _isMenuVisible = true;
    _showPlacement(overlaySize);
  }

  // המידות המרביות של הפאנל נקבעות לפי גודל החלון; אם השתנה מאז הבנייה
  // (חלון שהוקטן בזמן שהתפריט פתוח), הפאנל נבנה מחדש כמו קודם.
  void _showPlacement(Size overlaySize) {
    if (overlaySize == _menuBuiltForOverlay) {
      _placement.value++;
    } else {
      _menuOverlayEntry?.markNeedsBuild();
    }
  }

  Future<void> _openContextMenu(
    Offset globalPosition, {
    PointerEvent? trigger,
    PointerDeviceKind? kind,
  }) async {
    _pendingMenu?.region._cancelPendingMenu();
    final request = ++_openRequest;
    final prepare = widget.prepareMenu;
    if (prepare != null) {
      _menuOpenedForEvent = trigger;
      _pendingMenu = (region: this, trigger: trigger);
      final bool ready;
      try {
        ready = await prepare(globalPosition);
      } finally {
        if (request == _openRequest) _pendingMenu = null;
      }
      if (!ready ||
          request != _openRequest ||
          !_isCurrent ||
          !_isActiveWindow) {
        return;
      }
    }
    if (!mounted) return;
    final entries = _normalizeEntries(
      widget.menuBuilder(context, globalPosition),
    );
    if (entries.isEmpty) return;
    _menuOpenedForEvent = trigger;

    // Release old menu resources before capturing the new scroll anchor.
    _removeContextMenuOverlay();
    widget.onMenuOpening?.call(context, globalPosition);

    final overlay = Overlay.of(context, rootOverlay: true);
    final overlayRenderObject = overlay.context.findRenderObject();
    if (overlayRenderObject is! RenderBox || !overlayRenderObject.hasSize) {
      return;
    }

    final overlayPosition = overlayRenderObject.globalToLocal(globalPosition);
    if (!overlayPosition.dx.isFinite || !overlayPosition.dy.isFinite) return;
    _menuAnchorX = overlayPosition.dx;
    _fingerAnchor = kind == PointerDeviceKind.touch ? overlayPosition : null;
    final metrics = presentation.metrics;
    final (menuOffset, openAbove) = _calculateMenuOffset(
      overlayRenderObject,
      overlayPosition,
      entries,
      metrics,
    );
    final orderedEntries = openAbove ? _iconRowAtBottom(entries) : entries;
    final submenuControllers = <AppContextMenuEntry, MenuController>{
      for (final entry in orderedEntries)
        if (((entry.children != null && entry.children!.isNotEmpty) ||
                entry.childrenBuilder != null) &&
            entry.enabled)
          entry: MenuController(),
    };
    final iconRowControllers = <AppContextMenuEntry, List<MenuController>>{
      for (final entry in orderedEntries)
        if (entry.iconRowActions case final actions?)
          entry: [for (final _ in actions) MenuController()],
    };

    _currentMenuOffset = menuOffset;
    _submenuControllers.addAll({
      for (final controller in submenuControllers.values) controller: 0,
      for (final controllers in iconRowControllers.values)
        for (final controller in controllers) controller: 0,
    });

    _menuOverlayEntry = OverlayEntry(
      builder: (overlayContext) {
        final metrics = presentation.metrics;
        final menuStyle = _menuStyle(context);
        _menuBuiltForOverlay = overlayRenderObject.size;
        final maxMenuWidth = _resolveContextMenuMaxWidth(
          overlayRenderObject.size.width,
        );
        final maxMenuHeight =
            (overlayRenderObject.size.height - _contextMenuScreenPadding * 2)
                .clamp(metrics.itemHeight, double.infinity)
                .toDouble();
        return InheritedTheme.captureAll(
          context,
          Directionality(
            textDirection: Directionality.of(context),
            child: Positioned.fill(
              child: Stack(
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _closeContextMenu,
                    child: const SizedBox.expand(),
                  ),
                  Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (event) {
                      if (_isPointerInsideMenu(event.position)) {
                        return;
                      }
                      _closeContextMenu();
                    },
                    child: const SizedBox.expand(),
                  ),
                  ValueListenableBuilder<int>(
                    valueListenable: _placement,
                    builder: (context, _, panel) {
                      final offset = _currentMenuOffset ?? menuOffset;
                      return Positioned(
                        left: offset.dx,
                        top: offset.dy,
                        child: Visibility(
                          visible: _isMenuVisible,
                          maintainSize: false,
                          maintainAnimation: false,
                          maintainState: true,
                          child: panel!,
                        ),
                      );
                    },
                    // MenuAnchor מאזין לגלילה האופקית בשורת האייקונים בלבד;
                    // גלילת הפאנל צריכה לסגור גם היא את תתי־התפריטים שלה.
                    child: NotificationListener<ScrollStartNotification>(
                      onNotification: (notification) {
                        if (notification.depth == 0 &&
                            notification.metrics.axis == Axis.vertical) {
                          for (final controller
                              in iconRowControllers.values.expand(
                                (row) => row,
                              )) {
                            if (controller.isOpen) controller.close();
                          }
                        }
                        return false;
                      },
                      child: _AppContextMenuPanel(
                        presentation: presentation,
                        key: _menuPanelKey,
                        entries: orderedEntries,
                        metrics: metrics,
                        menuStyle: menuStyle,
                        maxWidth: maxMenuWidth,
                        maxHeight: maxMenuHeight,
                        buildChildren: (panelContext, panelEntries) =>
                            _buildMenuPanelChildren(
                              panelContext,
                              panelEntries,
                              metrics,
                              maxMenuWidth,
                              submenuControllers,
                              iconRowControllers,
                            ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    setState(() => _isMenuOpen = true);
    overlay.insert(_menuOverlayEntry!);
    _unregisterEscape = widget.registerEscape(_handleKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isMenuOpen) return;
      _repositionContextMenuWithinOverlay(overlayRenderObject.size);
    });
  }

  MenuStyle _menuStyle(BuildContext context) {
    final themeStyle = Theme.of(context).menuTheme.style;
    return (themeStyle ?? const MenuStyle()).copyWith(
      alignment: Alignment.topLeft,
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.deferToChild,
      // לחיצה ארוכה פותחת תפריט הקשר רק במגע/עט; בעכבר/trackpad משתמשים בלחיצה
      // ימנית (מטופלת ב-Listener למטה), אחרת החזקת הלחיצה הייתה פותחת תפריט.
      supportedDevices:
          widget.touchLongPressBehavior == TouchLongPressBehavior.openMenu
          ? const {
              PointerDeviceKind.touch,
              PointerDeviceKind.stylus,
              PointerDeviceKind.invertedStylus,
            }
          : const {PointerDeviceKind.stylus, PointerDeviceKind.invertedStylus},
      onLongPressStart: widget.openOnLongPress
          ? (details) => _openContextMenu(
              details.globalPosition,
              kind: _lastPointerKind,
            )
          : null,
      child: RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: <Type, GestureRecognizerFactory>{
          // recognizer שזוכה באופן מיידי בכפתור הימני כשיש בחירה פעילה, כדי
          // למנוע מ-SelectableRegion לשחרר את הבחירה.
          _PreserveSelectionSecondaryTapRecognizer:
              GestureRecognizerFactoryWithHandlers<
                _PreserveSelectionSecondaryTapRecognizer
              >(
                () => _PreserveSelectionSecondaryTapRecognizer(
                  shouldPreserve: (globalPosition) =>
                      widget.shouldPreserveSelectionOnSecondaryTap?.call(
                        globalPosition,
                      ) ??
                      false,
                ),
                (instance) {},
              ),
          // המקבילה ללחיצה ארוכה במגע/עט: זוכה בזירה לפני ה-deadline של
          // SelectableRegion כשההחזקה על הבחירה, ופותחת את התפריט בעצמה.
          if (widget.openOnLongPress)
            _PreserveSelectionLongPressRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  _PreserveSelectionLongPressRecognizer
                >(
                  () => _PreserveSelectionLongPressRecognizer(
                    shouldPreserve: (globalPosition) =>
                        widget.shouldPreserveSelectionOnSecondaryTap?.call(
                          globalPosition,
                        ) ??
                        false,
                    onOpenMenu: (position, kind) =>
                        _openContextMenu(position, kind: kind),
                    startScroll: _startPreservedSelectionScroll,
                  ),
                  (instance) {},
                ),
        },
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            _lastPointerKind = event.kind;
            // כל Listener מקבל עותק מותמר של האירוע; original משותף לכולם.
            final original = event.original ?? event;
            if (event.buttons == kSecondaryButton &&
                !identical(original, _menuOpenedForEvent)) {
              widget.onSecondaryTapDown?.call(
                TapDownDetails(
                  globalPosition: event.position,
                  localPosition: event.localPosition,
                ),
              );
              _clearSelectionOutsideClick(event.position);
              _openContextMenu(event.position, trigger: original);
            }
          },
          child: _wrapWithHoverEnter(widget.child),
        ),
      ),
    );
  }

  /// לחיצה ימנית מחוץ לבחירה מבטלת אותה (SelectableRegion), אבל רק בזירת
  /// המחוות, אחרי שהתפריט כבר נבנה כאן מהבחירה הישנה (issue #7928). הניקוי
  /// מוקדם לנקודת ההחלטה, כדי שהתפריט ייבנה כמו בלי בחירה.
  void _clearSelectionOutsideClick(Offset globalPosition) {
    final shouldPreserve = widget.shouldPreserveSelectionOnSecondaryTap;
    if (shouldPreserve == null || shouldPreserve(globalPosition)) return;
    context.findAncestorStateOfType<SelectableRegionState>()?.clearSelection();
  }

  ({Drag drag, Axis axis})? _startPreservedSelectionScroll(
    DragStartDetails details,
    VoidCallback onCanceled,
  ) {
    final position =
        Scrollable.maybeOf(context)?.position ??
        _descendantScrollPositionAt(details.globalPosition);
    if (position == null) return null;
    return (
      drag: position.drag(details, onCanceled),
      axis: axisDirectionToAxis(position.axisDirection),
    );
  }

  ScrollPosition? _descendantScrollPositionAt(Offset globalPosition) {
    ScrollPosition? result;
    void visit(Element element) {
      if (element case StatefulElement(state: final ScrollableState state)) {
        final renderObject = state.context.findRenderObject();
        if (renderObject is RenderBox &&
            renderObject.hasSize &&
            renderObject.size.contains(
              renderObject.globalToLocal(globalPosition),
            )) {
          result = state.position;
        }
      }
      element.visitChildren(visit);
    }

    context.visitChildElements(visit);
    return result;
  }

  Widget _wrapWithHoverEnter(Widget child) {
    final onHoverEnter = widget.onHoverEnter;
    if (onHoverEnter == null) return child;
    return MouseRegion(
      opaque: false,
      onEnter: (_) => onHoverEnter(),
      child: child,
    );
  }
}

abstract interface class AppSubmenuOpener {
  void openSubmenu([VoidCallback? afterOpen]);
}
