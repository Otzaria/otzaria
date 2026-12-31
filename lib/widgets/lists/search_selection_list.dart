import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/lists/marked_list_row.dart';
import 'package:otzaria/widgets/lists/reveal_list_item.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show ListController, SuperListView;

/// שדה חיפוש ומתחתיו רשימה עצלה לבחירה, לדיאלוגי בחירה. הפוקוס נשאר בשדה:
/// - חיצים ו-PageUp/PageDown מזיזים את הסימון, בדילוג על פריטים מושבתים.
/// - Enter מפעיל את המסומן. בלי סימון — רק כשנשארה התאמה אחת.
/// - Tab עובר לשורה המסומנת, ומשם לכפתורי הדיאלוג.
class SearchSelectionList<T> extends StatefulWidget {
  const SearchSelectionList({
    super.key,
    required this.items,
    required this.controller,
    required this.hintText,
    required this.itemBuilder,
    required this.onActivate,
    required this.emptyBuilder,
    this.focusNode,
    this.isEnabled,
    this.isSelected,
    this.separatorBuilder,
    this.listWrapper,
  });

  /// הפריטים אחרי הסינון.
  final List<T> items;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hintText;
  final Widget Function(BuildContext context, T item) itemBuilder;

  /// אותה פעולה של לחיצה על השורה.
  final ValueChanged<T> onActivate;
  final WidgetBuilder emptyBuilder;
  final bool Function(T item)? isEnabled;

  /// הפריט הנבחר: מוצג בפתיחה, והניווט מתחיל ממנו.
  final bool Function(T item)? isSelected;
  final Widget Function(BuildContext context)? separatorBuilder;
  final Widget Function(Widget list)? listWrapper;

  @override
  State<SearchSelectionList<T>> createState() => _SearchSelectionListState<T>();
}

class _SearchSelectionListState<T> extends State<SearchSelectionList<T>> {
  final _scroll = ScrollController();
  final _list = ListController();
  final _ownFocusNode = FocusNode();
  FocusNode get _field => widget.focusNode ?? _ownFocusNode;

  /// השורה המסומנת; ‎-1 — אין סימון.
  int _marked = -1;

  bool _enabled(int index) =>
      widget.isEnabled?.call(widget.items[index]) ?? true;

  /// השורה היחידה שעוצרת ב-Tab, כדי שהכפתורים יהיו במרחק לחיצה.
  int get _tabStop {
    if (_marked >= 0) return _marked;
    final isSelected = widget.isSelected;
    final selected = isSelected == null
        ? -1
        : widget.items.indexWhere(isSelected);
    return selected >= 0 && _enabled(selected) ? selected : _next(-1, 1);
  }

  @override
  void initState() {
    super.initState();
    if (_tabStop > 0) _reveal(_tabStop);
  }

  @override
  void didUpdateWidget(SearchSelectionList<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_marked < 0 || identical(oldWidget.items, widget.items)) return;
    _marked = widget.items.indexOf(oldWidget.items[_marked]);
    if (_marked >= 0) _reveal(_marked);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _list.dispose();
    _ownFocusNode.dispose();
    super.dispose();
  }

  /// הפריט הפעיל הבא מ-[from] בכיוון [step]; ‎-1 כשאין.
  int _next(int from, int step) {
    for (
      var index = from + step;
      index >= 0 && index < widget.items.length;
      index += step
    ) {
      if (_enabled(index)) return index;
    }
    return -1;
  }

  void _mark(int index) {
    if (index == _marked) return;
    setState(() => _marked = index);
  }

  void _reveal(int index) {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted || !_list.isAttached || index >= widget.items.length) {
          return;
        }
        final range = _list.visibleRange;
        if (range != null && index >= range.first && index <= range.last) {
          revealListItem(_list, _scroll, index);
        } else {
          _list.jumpToItem(
            index: index,
            scrollController: _scroll,
            alignment: 0.5,
          );
        }
      })
      ..ensureVisualUpdate();
  }

  void _activateFromField() {
    if (_marked >= 0) {
      widget.onActivate(widget.items[_marked]);
      return;
    }
    final only = _next(-1, 1);
    if (only >= 0 && _next(only, 1) < 0) widget.onActivate(widget.items[only]);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent ||
        !ShortcutHelper.hasNoModifiers ||
        widget.controller.value.composing.isValid) {
      return KeyEventResult.ignored;
    }
    final inField = _field.hasFocus;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (!inField) return KeyEventResult.ignored;
      if (event is KeyDownEvent) _activateFromField();
      return KeyEventResult.handled;
    }
    final start = _marked < 0 ? _tabStop - 1 : _marked;
    final page = math.max(1, _visibleRows - 1);
    final int? target = switch (key) {
      LogicalKeyboardKey.arrowDown => _next(start, 1),
      LogicalKeyboardKey.arrowUp => _marked < 0 ? -1 : _next(_marked, -1),
      LogicalKeyboardKey.pageDown => _nearest(start + page),
      LogicalKeyboardKey.pageUp when _marked >= 0 => _nearest(_marked - page),
      LogicalKeyboardKey.home when !inField => _nearest(0),
      LogicalKeyboardKey.end when !inField => _nearest(widget.items.length - 1),
      _ => null,
    };
    if (target == null) return KeyEventResult.ignored;
    if (!inField) _field.requestFocus();
    if (target >= 0) {
      _mark(target);
      _reveal(target);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _mark(-1);
    }
    return KeyEventResult.handled;
  }

  int get _visibleRows {
    final range = _list.isAttached ? _list.visibleRange : null;
    return range == null ? 1 : range.last - range.first + 1;
  }

  /// הפריט הפעיל הקרוב ל-[index], אחרי הצמדה לקצות הרשימה.
  int _nearest(int index) {
    if (widget.items.isEmpty) return -1;
    final clamped = index.clamp(0, widget.items.length - 1);
    if (_enabled(clamped)) return clamped;
    final before = _next(clamped, -1);
    return before >= 0 ? before : _next(clamped, 1);
  }

  Widget _buildRow(BuildContext context, int index) {
    final cs = Theme.of(context).colorScheme;
    final isMarked = index == _marked;
    return MarkedListRow(
      isMarked: isMarked,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        descendantsAreTraversable: index == _tabStop,
        onFocusChange: (focused) {
          if (focused) _mark(index);
        },
        child: Material(
          color: isMarked ? AppSurfaces.focusedRow(cs) : Colors.transparent,
          borderRadius: AppTokens.borderRadiusAll,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: isMarked
                ? AppSurfaces.focusRingDecoration(cs)
                : const BoxDecoration(),
            child: widget.itemBuilder(context, widget.items[index]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final separator = widget.separatorBuilder;
    final Widget body;
    if (widget.items.isEmpty) {
      body = widget.emptyBuilder(context);
    } else {
      final list = SuperListView.builder(
        controller: _scroll,
        listController: _list,
        itemCount: widget.items.length,
        itemBuilder: (context, index) => separator == null || index == 0
            ? _buildRow(context, index)
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [separator(context), _buildRow(context, index)],
              ),
      );
      body = widget.listWrapper?.call(list) ?? list;
    }
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OtzariaSearchField(
            controller: widget.controller,
            focusNode: _field,
            hintText: widget.hintText,
            autofocus: true,
            onSubmitted: (_) => _activateFromField(),
          ),
          const SizedBox(height: AppTokens.spaceSM),
          // לחיצה ברשימה משאירה את הפוקוס, וכך את החיצים, בשדה.
          Expanded(child: TextFieldTapRegion(child: body)),
        ],
      ),
    );
  }
}
