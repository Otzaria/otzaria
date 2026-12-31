part of 'context_menu_region.dart';

/// תחנה שהמקלדת עוצרת בה: פעולה, תת־תפריט, או שורה אופקית של פעולות.
class _KbNode {
  const _KbNode.action(VoidCallback this.activate)
    : open = null,
      controller = null,
      rowItems = null;

  const _KbNode.submenu({
    required VoidCallback this.open,
    required MenuController this.controller,
  }) : activate = null,
       rowItems = null;

  const _KbNode.row(List<_KbNode?> this.rowItems)
    : activate = null,
      open = null,
      controller = null;

  final VoidCallback? activate;
  final VoidCallback? open;
  final MenuController? controller;
  final List<_KbNode?>? rowItems;

  bool get isSubmenu => open != null;
}

/// ניווט מקלדת בתפריט שאינו מחזיק פוקוס, כדי לא לאבד את בחירת הטקסט במקור.
///
/// כל תחנה מזוהה במחרוזת: רמה ואינדקס מופרדים ב-`/` (`3/1` הוא הפריט השני
/// בתת־התפריט של הפריט הרביעי), ופעולה בשורה אופקית מסומנת ב-`#` (`0#2`).
class _MenuKeyboard {
  _MenuKeyboard({required this.isRtl});

  final bool Function() isRtl;
  final _levels = <String, List<_KbNode?>>{};
  final _openers = <String, VoidCallback>{};

  /// מזהה ההדגשה של התחנה הפעילה, כולל אינדקס פעולה בשורה.
  final highlight = ValueNotifier<String?>(null);
  String? _id;
  int? _row;
  bool _disposed = false;

  String? get activeId => _id;

  void dispose() {
    _disposed = true;
    highlight.dispose();
  }

  void reset() {
    _levels.clear();
    _openers.clear();
    _id = null;
    _row = null;
    if (!_disposed) highlight.value = null;
  }

  void beginLevel(String level, int length) {
    _levels[level] = List.filled(length, null);
  }

  void register(String id, _KbNode? node) {
    final (level, index) = _split(id);
    final nodes = _levels[level];
    if (nodes != null && index < nodes.length) nodes[index] = node;
  }

  void setOpener(String id, VoidCallback opener) => _openers[id] = opener;

  /// מסיר רק את הפותח שנרשם על ידי הקורא, לא פותח חדש שהחליף אותו.
  void clearOpener(String id, VoidCallback opener) {
    if (_openers[id] == opener) _openers.remove(id);
  }

  VoidCallback? opener(String id) => _openers[id];

  bool handleKey(LogicalKeyboardKey key, {required bool isRepeat}) {
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveVertical(down: true);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _moveVertical(down: false);
    } else if (key == LogicalKeyboardKey.home) {
      _jumpToEdge(last: false);
    } else if (key == LogicalKeyboardKey.end) {
      _jumpToEdge(last: true);
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      // חץ בצד הסוף של כיוון הקריאה פותח תת־תפריט ומתקדם בשורה; הנגדי סוגר.
      final towardEnd = isRtl()
          ? key == LogicalKeyboardKey.arrowLeft
          : key == LogicalKeyboardKey.arrowRight;
      towardEnd ? _forward() : _backward();
    } else if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      // נבלעים גם בלי שורה מודגשת, כדי שלא יפעילו את הרכיב שמאחורי התפריט.
      if (!isRepeat) _activate();
    } else {
      return false;
    }
    return true;
  }

  /// מחזיר את הסמן לפריט שפותח תת־תפריט שנסגר, למשל אחרי Escape או ריחוף.
  void syncWithOpenSubmenus({Set<MenuController> closing = const {}}) {
    while (true) {
      final id = _id;
      if (id == null) break;
      final level = _split(id).$1;
      if (level.isEmpty) break;
      final opener = _openerNode(level)?.controller;
      if (opener != null && opener.isOpen && !closing.contains(opener)) break;
      _moveToOpener(level);
    }
    _publish();
  }

  void _moveVertical({required bool down}) {
    syncWithOpenSubmenus();
    final id = _id;
    if (down && id != null && _row != null) {
      final item = _nodeAt(id, _row);
      if (item != null && item.isSubmenu) {
        _openAndEnter(item, '$id#$_row');
        return;
      }
    }
    final level = id == null ? '' : _split(id).$1;
    final nodes = _levels[level];
    if (nodes == null || nodes.isEmpty) return;
    final length = nodes.length;
    var index = id == null ? (down ? -1 : 0) : _split(id).$2;
    for (var step = 0; step < length; step++) {
      index = (index + (down ? 1 : -1)) % length;
      if (nodes[index] != null) {
        _select(level, index);
        return;
      }
    }
  }

  void _jumpToEdge({required bool last}) {
    syncWithOpenSubmenus();
    final level = _id == null ? '' : _split(_id!).$1;
    final nodes = _levels[level];
    if (nodes == null) return;
    final index = last
        ? nodes.lastIndexWhere((node) => node != null)
        : nodes.indexWhere((node) => node != null);
    if (index >= 0) _select(level, index);
  }

  void _forward() {
    syncWithOpenSubmenus();
    final id = _id;
    final node = id == null ? null : _nodeAt(id, null);
    if (id == null || node == null) return;
    if (node.rowItems != null) {
      _moveInRow(node.rowItems!, 1);
    } else if (node.isSubmenu) {
      _openAndEnter(node, id);
    }
  }

  void _backward() {
    syncWithOpenSubmenus();
    final id = _id;
    if (id == null) return;
    final level = _split(id).$1;
    if (level.isNotEmpty) {
      _openerNode(level)?.controller?.close();
      _moveToOpener(level);
      _publish();
      return;
    }
    final items = _nodeAt(id, null)?.rowItems;
    if (items != null) _moveInRow(items, -1);
  }

  void _activate() {
    syncWithOpenSubmenus();
    final id = _id;
    final node = id == null ? null : _nodeAt(id, _row);
    if (id == null || node == null) return;
    if (node.isSubmenu) {
      _openAndEnter(node, _row == null ? id : '$id#$_row');
    } else {
      node.activate?.call();
    }
  }

  /// הסמן נכנס לשורה (בעכבר): החץ הבא ממשיך ממנה. ההדגשה נשארת לעכבר.
  void pointerEntered(String id) {
    final hash = id.lastIndexOf('#');
    final slash = id.lastIndexOf('/');
    final isRowItem = hash > slash;
    final rowId = isRowItem ? id.substring(0, hash) : id;
    final row = isRowItem ? int.parse(id.substring(hash + 1)) : null;
    if (_nodeAt(rowId, row) == null) return;
    _id = rowId;
    _row = row;
    if (!_disposed) highlight.value = null;
  }

  void _select(String level, int index) {
    final nodes = _levels[level]!;
    for (final (i, node) in nodes.indexed) {
      if (i != index) _closeSubmenus(node);
    }
    _id = _join(level, index);
    _row = nodes[index]?.rowItems?.indexWhere((item) => item != null);
    _publish();
  }

  void _moveInRow(List<_KbNode?> items, int step) {
    var row = (_row ?? 0) + step;
    while (row >= 0 && row < items.length && items[row] == null) {
      row += step;
    }
    if (row < 0 || row >= items.length) return;
    for (final item in items) {
      _closeSubmenus(item);
    }
    _row = row;
    _publish();
  }

  void _openAndEnter(_KbNode node, String level) {
    node.open!();
    if (!_enter(level)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed && _levels.isNotEmpty) _enter(level);
      });
    }
  }

  bool _enter(String level) {
    final nodes = _levels[level];
    final first = nodes?.indexWhere((node) => node != null) ?? -1;
    if (first < 0) return false;
    _select(level, first);
    return true;
  }

  void _closeSubmenus(_KbNode? node) {
    node?.controller?.close();
    for (final item in node?.rowItems ?? const <_KbNode?>[]) {
      item?.controller?.close();
    }
  }

  void _publish() {
    if (_disposed) return;
    final id = _id;
    highlight.value = id == null ? null : (_row == null ? id : '$id#$_row');
  }

  _KbNode? _nodeAt(String id, int? row) {
    final (level, index) = _split(id);
    final node = _levels[level]?.elementAtOrNull(index);
    return row == null ? node : node?.rowItems?.elementAtOrNull(row);
  }

  /// הצומת שפותח את תת־התפריט שמפתח הרמה שלו הוא [level].
  _KbNode? _openerNode(String level) {
    final (parent, index, row) = _parseLevel(level);
    final node = _levels[parent]?.elementAtOrNull(index);
    return row == null ? node : node?.rowItems?.elementAtOrNull(row);
  }

  void _moveToOpener(String level) {
    final (parent, index, row) = _parseLevel(level);
    _id = _join(parent, index);
    _row = row;
  }

  static (String, int, int?) _parseLevel(String level) {
    final slash = level.lastIndexOf('/');
    final parent = slash < 0 ? '' : level.substring(0, slash);
    final segment = level.substring(slash + 1);
    final hash = segment.indexOf('#');
    if (hash < 0) return (parent, int.parse(segment), null);
    return (
      parent,
      int.parse(segment.substring(0, hash)),
      int.parse(segment.substring(hash + 1)),
    );
  }

  static (String, int) _split(String id) {
    final slash = id.lastIndexOf('/');
    return (
      slash < 0 ? '' : id.substring(0, slash),
      int.parse(id.substring(slash + 1)),
    );
  }

  static String _join(String level, int index) =>
      level.isEmpty ? '$index' : '$level/$index';
}

/// מסמן את השורה הפעילה במקלדת, ומגלגל אותה לתצוגה כשהיא נבחרת.
class _KbHighlight extends StatefulWidget {
  const _KbHighlight({
    required this.keyboard,
    required this.id,
    required this.borderRadius,
    required this.child,
  });

  final _MenuKeyboard keyboard;
  final String id;
  final BorderRadius borderRadius;
  final Widget child;

  @override
  State<_KbHighlight> createState() => _KbHighlightState();
}

class _KbHighlightState extends State<_KbHighlight> {
  Color _highlightColor(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return scheme.onSurface.withValues(alpha: 0.08);
  }

  bool _active = false;

  static bool _isActive(String id, String? active) =>
      active != null && (active == id || active.startsWith('$id/'));

  @override
  void initState() {
    super.initState();
    _active = _isActive(widget.id, widget.keyboard.highlight.value);
    widget.keyboard.highlight.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(_KbHighlight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keyboard != widget.keyboard) {
      oldWidget.keyboard.highlight.removeListener(_onChanged);
      widget.keyboard.highlight.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    widget.keyboard.highlight.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    final active = _isActive(widget.id, widget.keyboard.highlight.value);
    if (active == _active) return;
    setState(() => _active = active);
    if (active && widget.keyboard.highlight.value == widget.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.findRenderObject()?.showOnScreen();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // המבנה קבוע גם כשאין הדגשה, כדי שמצב הילד (תת־תפריט פתוח) לא יאבד.
    return MouseRegion(
      opaque: false,
      onEnter: (_) => widget.keyboard.pointerEntered(widget.id),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                key: ValueKey('menu-keyboard-highlight:${widget.id}'),
                decoration: BoxDecoration(
                  color: _active
                      ? _highlightColor(context)
                      : Colors.transparent,
                  borderRadius: widget.borderRadius,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// בולע את המשך הלחיצה על [keys] עד השחרור. לתפריט שנסגר במקש שעדיין לחוץ:
/// בלי זה החזרה הבאה מפעילה את הרכיב שהפוקוס חוזר אליו.
void holdMenuKeysUntilRelease(Iterable<LogicalKeyboardKey> keys) =>
    _KeyboardMenuOpener.holdUntilRelease(keys);

/// פתיחת תפריט ההקשר מהמקלדת: מקש התפריט או Shift+F10.
abstract final class _KeyboardMenuOpener {
  static final _regions = <ContextMenuRegionState>{};
  static final _held = <LogicalKeyboardKey>{};
  static Offset? _pointer;
  static int? _pointerView;

  static void attach(ContextMenuRegionState region) {
    if (_regions.isEmpty) {
      FocusManager.instance.addEarlyKeyEventHandler(_onKey);
      GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    }
    _regions.add(region);
  }

  static void detach(ContextMenuRegionState region) {
    if (!_regions.remove(region) || _regions.isNotEmpty) return;
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    _pointer = null;
  }

  /// מקשים שהפעילו פריט וסגרו את התפריט: ההמשך של אותה לחיצה (חזרות ושחרור)
  /// נבלע, ולא מופעל בטעות על הרכיב שהפוקוס חוזר אליו.
  static void holdUntilRelease(Iterable<LogicalKeyboardKey> keys) {
    if (keys.isEmpty) return;
    final wasEmpty = _held.isEmpty;
    _held.addAll(keys);
    if (wasEmpty) FocusManager.instance.addEarlyKeyEventHandler(_onHeldKey);
  }

  static KeyEventResult _onHeldKey(KeyEvent event) {
    if (!_held.contains(event.logicalKey)) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) {
      if (event is KeyUpEvent) _release(event.logicalKey);
      return KeyEventResult.handled;
    }
    _release(event.logicalKey);
    return KeyEventResult.ignored;
  }

  static void _release(LogicalKeyboardKey key) {
    _held.remove(key);
    if (_held.isEmpty) {
      FocusManager.instance.removeEarlyKeyEventHandler(_onHeldKey);
    }
  }

  static void _onPointer(PointerEvent event) {
    if (event is PointerSignalEvent) return;
    final pending = ContextMenuRegionState._pendingMenu;
    if (pending != null &&
        event is PointerDownEvent &&
        !identical(pending.trigger, event.original ?? event)) {
      pending.region._cancelPendingMenu();
    }
    _pointer = event.position;
    _pointerView = event.viewId;
  }

  static bool _isMenuKey(KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.contextMenu) return true;
    final keyboard = HardwareKeyboard.instance;
    return event.logicalKey == LogicalKeyboardKey.f10 &&
        keyboard.isShiftPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isMetaPressed;
  }

  static KeyEventResult _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final pending = ContextMenuRegionState._pendingMenu?.region;
    final menuKey = _isMenuKey(event);
    if (pending?._isActiveWindow == true &&
        (menuKey || event.logicalKey == LogicalKeyboardKey.escape)) {
      pending!._cancelPendingMenu();
      return KeyEventResult.handled;
    }
    if (!menuKey) return KeyEventResult.ignored;
    // FocusManager משותף לכל החלונות: רק אזורים בחלון הפעיל נכללים.
    final active = [
      for (final region in _regions)
        if (region._isActiveWindow) region,
    ];
    final open = active.where((region) => region._isMenuOpen).toList();
    if (open.isNotEmpty) {
      for (final region in open) {
        region._closeContextMenu();
      }
      return KeyEventResult.handled;
    }
    final target = _resolveTarget(active);
    if (target == null) return KeyEventResult.ignored;
    return target.$1._openFromKeyboard(target.$2)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  /// האזור שייפתח ונקודת הפתיחה. סדר העדיפויות:
  /// 1. אזור שמכיל את הפוקוס, ליד הרכיב הממוקד.
  /// 2. פוקוס אמיתי של רכיב אחר (שדה טקסט, כפתור): לא נפתח דבר.
  /// 3. תחילת הבחירה הנוכחית, אם יש.
  /// 4. אזור יחיד מתחת לצומת הממוקד.
  /// 5. האזור שמתחת למצביע.
  /// 6. האזור שבמרכז השטח הנראה, כדי שמשתמש מקלדת בלי עכבר יקבל תפריט.
  static (ContextMenuRegionState, Offset)? _resolveTarget(
    List<ContextMenuRegionState> active,
  ) {
    final candidates = [
      for (final region in active)
        if (region._isCurrent && _visibleRect(region) != null) region,
    ];
    final focus = FocusManager.instance.primaryFocus;
    final focusContext = focus?.context;
    final hasFocus =
        focus != null && focusContext != null && focusContext.mounted;
    if (hasFocus) {
      final region = focusContext
          .findAncestorStateOfType<ContextMenuRegionState>();
      if (region != null && candidates.contains(region)) {
        return (region, _anchorOf(focus.rect));
      }
      if (_hasForeignFocus(focusContext)) return null;
    }
    if (candidates.isEmpty) return null;

    final selection = _selectionStart(
      candidates,
      hasFocus ? focusContext : null,
    );
    final selected = selection == null
        ? null
        : _innermostAt(candidates, selection);
    if (selected != null) return (selected, selection!);

    final below = hasFocus
        ? [
            for (final region in candidates)
              if (_isBelow(region, focusContext)) region,
          ]
        : const <ContextMenuRegionState>[];
    final pool = below.isEmpty ? candidates : below;
    if (below.length == 1) {
      return (below.single, _anchorOf(_visibleRect(below.single)!));
    }
    final pointer = _pointer;
    final underPointer = pointer == null
        ? null
        : _innermostAt([
            for (final region in pool)
              if (View.maybeOf(region.context)?.viewId == _pointerView) region,
          ], pointer);
    if (underPointer != null) return (underPointer, pointer!);

    final reference = hasFocus && !focus.rect.isEmpty
        ? focus.rect.intersect(_viewRect(pool.first))
        : _viewRect(pool.first);
    final center = reference.isEmpty
        ? _viewRect(pool.first).center
        : reference.center;
    ContextMenuRegionState? best;
    var bestDistance = double.infinity;
    for (final region in pool) {
      final distance = (_visibleRect(region)!.center - center).distanceSquared;
      if (distance < bestDistance) {
        best = region;
        bestDistance = distance;
      }
    }
    return (best!, _anchorOf(_visibleRect(best)!));
  }

  /// רכיב ממוקד שמטפל בעצמו במקשים: שדה טקסט, או רכיב שמגיב ל-Enter.
  static bool _hasForeignFocus(BuildContext context) =>
      context.findAncestorWidgetOfExactType<EditableText>() != null ||
      (Actions.maybeFind<ActivateIntent>(
            context,
          )?.isEnabled(const ActivateIntent()) ??
          false);

  /// תחילת הבחירה הנוכחית ב-SelectableRegion, מעט מעל התחתית של השורה.
  static Offset? _selectionStart(
    List<ContextMenuRegionState> candidates,
    BuildContext? focusContext,
  ) {
    final states = <SelectableRegionState>{
      ?focusContext?.findAncestorStateOfType<SelectableRegionState>(),
      for (final region in candidates)
        ?region.context.findAncestorStateOfType<SelectableRegionState>(),
    };
    for (final state in states) {
      final box = state.context.findRenderObject();
      final List<TextSelectionPoint> points;
      try {
        points = state.selectionEndpoints;
      } on TypeError {
        // ב-Flutter ה-getter מפעיל null assertion כשאין קצוות בחירה.
        continue;
      }
      if (box is! RenderBox || !box.attached || points.isEmpty) continue;
      final point = box.localToGlobal(points.first.point) - const Offset(0, 6);
      if (_viewRect(candidates.first).contains(point)) return point;
    }
    return null;
  }

  static ContextMenuRegionState? _innermostAt(
    Iterable<ContextMenuRegionState> regions,
    Offset point,
  ) {
    ContextMenuRegionState? best;
    var bestArea = double.infinity;
    for (final region in regions) {
      final rect = _globalRect(region);
      if (rect != null &&
          rect.contains(point) &&
          rect.width * rect.height < bestArea) {
        best = region;
        bestArea = rect.width * rect.height;
      }
    }
    return best;
  }

  static Offset _anchorOf(Rect rect) =>
      rect.height > 160 ? rect.topCenter + const Offset(0, 24) : rect.center;

  static Rect _viewRect(ContextMenuRegionState region) {
    final view = View.maybeOf(region.context);
    return view == null
        ? Rect.largest
        : Offset.zero & (view.physicalSize / view.devicePixelRatio);
  }

  static Rect? _globalRect(ContextMenuRegionState region) {
    final box = region.context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  /// החלק של האזור שנראה בחלון, או null כשהוא מחוץ לו.
  static Rect? _visibleRect(ContextMenuRegionState region) {
    final rect = _globalRect(region)?.intersect(_viewRect(region));
    return rect == null || rect.width <= 0 || rect.height <= 0 ? null : rect;
  }

  static bool _isBelow(ContextMenuRegionState region, BuildContext ancestor) {
    var found = false;
    region.context.visitAncestorElements((element) {
      found = identical(element, ancestor);
      return !found;
    });
    return found;
  }
}
