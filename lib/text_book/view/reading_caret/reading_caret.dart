import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/shortcuts/configured_shortcut_scope.dart';
import 'package:otzaria/shortcuts/keyboard_shortcuts.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_render.dart';
import 'package:otzaria/widgets/text/rtl_selection_shortcuts.dart';

import 'reading_caret_geometry.dart';

final _movementKeys = {
  LogicalKeyboardKey.arrowLeft,
  LogicalKeyboardKey.arrowRight,
  LogicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.arrowDown,
  LogicalKeyboardKey.home,
  LogicalKeyboardKey.end,
};

/// A local list target. The reader translates it through its existing source
/// line / item controller; no display index is written to a book's state.
class ReadingCaretRevealTarget {
  const ReadingCaretRevealTarget(this.item, {this.sourceLine});

  final int item;
  final int? sourceLine;
}

/// Marks a reader list item without introducing another selection area.
class ReadingCaretItem extends InheritedWidget {
  const ReadingCaretItem({
    super.key,
    required this.index,
    required this.identity,
    required super.child,
  });

  final int index;
  final Object identity;

  @override
  bool updateShouldNotify(ReadingCaretItem oldWidget) => false;
}

/// Connects both existing reader focus nodes and the existing selection
/// callback. It does not copy text, request focus or replace selection guards.
class ReadingCaretController extends ChangeNotifier {
  _ReadingCaretRegionState? _region;
  ValueChanged<SelectedContent?>? _selectionChanged;
  (int?, int?, String?)? _lastSelection;
  SelectedContent? _unreportedSelection;

  ValueChanged<SelectedContent?> bindSelectionChanged(
    ValueChanged<SelectedContent?> callback,
  ) {
    _selectionChanged = callback;
    return _onNativeSelectionChanged;
  }

  void _onNativeSelectionChanged(SelectedContent? content) {
    final region = _region;
    if ((region?._dispatching ?? false) || region?._ownerResetToken != null) {
      return;
    }
    if ((content == null || content.plainText.isEmpty) &&
        (region?._canRestoreSelectionAfterLayout ?? false)) {
      region!._selectionChanged();
      return;
    }
    // Native readers distinguish an empty selection from a cleared selection,
    // notably while preserving a selection for a secondary click. Keep that
    // callback and its focus/copy guards exactly as they are.
    _lastSelection = null;
    _unreportedSelection = null;
    _region?._ownsSelectionEndpoints = false;
    _selectionChanged?.call(content);
    _region?._selectionChanged();
  }

  void _publishSelection() {
    final region = _region;
    final delegate = region?._delegate;
    if (delegate == null) return;
    final range = delegate.getSelection();
    final content = delegate.getSelectedContent();
    final text = content?.plainText;
    final normalized = text == null || text.isEmpty ? null : text;
    final stamp = (range?.startOffset, range?.endOffset, normalized);
    if (_lastSelection == stamp) return;
    _lastSelection = stamp;
    _unreportedSelection = normalized == null ? null : content;
    final owner = region!._selectionRegion;
    if (owner != null) trackRtlSelectionInRegion(owner, normalized);
    _selectionChanged?.call(normalized == null ? null : content);
  }

  void _publishUnreportedNativeChange() {
    final previous = _unreportedSelection;
    final region = _region;
    if (previous == null || region == null) return;
    final content = region._delegate?.getSelectedContent();
    if (content?.plainText == previous.plainText) return;
    // Public dispatch does not update SelectableRegion's native callback cache.
    // A subsequent native clear may therefore emit no callback. Fill only that
    // gap after the transaction, retaining its raw empty-versus-null meaning.
    _unreportedSelection = null;
    _lastSelection = null;
    region._ownsSelectionEndpoints = false;
    final owner = region._selectionRegion;
    if (owner != null) trackRtlSelectionInRegion(owner, content?.plainText);
    _selectionChanged?.call(content);
  }

  KeyEventResult onKeyEvent(FocusNode node, KeyEvent event) =>
      _region?._onKeyEvent(node, event) ?? KeyEventResult.ignored;

  void _changed() => notifyListeners();

  @override
  void dispose() {
    _region?._disconnectController();
    _region = null;
    _selectionChanged = null;
    super.dispose();
  }
}

/// Lives directly inside the reader's existing SelectionArea/SelectableRegion.
/// All movement updates that same public SelectionContainerDelegate.
class ReadingCaretRegion extends StatefulWidget {
  const ReadingCaretRegion({
    super.key,
    required this.controller,
    required this.enabled,
    required this.owner,
    required this.selectionFocusNode,
    required this.navigationFocusNode,
    required this.itemCount,
    required this.revealTarget,
    this.adjacentItem,
    this.claimConfiguredShortcut,
    this.initialSourceLine,
    required this.child,
  });

  final ReadingCaretController controller;
  final bool enabled;
  final Object owner;
  final FocusNode selectionFocusNode;
  final FocusNode navigationFocusNode;
  final int itemCount;
  final Future<void> Function(ReadingCaretRevealTarget target)? revealTarget;

  /// Resolves content items when a reader's list also contains group headers.
  /// Other readers keep their existing sequential item order.
  final int? Function(int item, bool forward)? adjacentItem;
  final ConfiguredShortcutClaim? Function(KeyDownEvent event)?
  claimConfiguredShortcut;
  final int? initialSourceLine;
  final Widget child;

  @override
  State<ReadingCaretRegion> createState() => _ReadingCaretRegionState();
}

class _Paragraph {
  const _Paragraph(
    this.context,
    this.render,
    this.item,
    this.identity,
    this.at,
  );

  final BuildContext context;
  final RenderParagraph render;
  final int item;
  final Object identity;
  final int at;
}

class _Anchor {
  _Anchor(this.paragraph, this.position) : layoutText = paragraph.render.text {
    var ancestor = paragraph.render.parent;
    while (ancestor != null) {
      if (ancestor is RenderReaderParagraphLines) {
        if (!identical(ancestor.paragraph, paragraph.render)) break;
        final point = position.selectionPoint;
        final hit = point == null ? null : ancestor.locate(point);
        final range = hit?.lineRange;
        if (hit != null && range != null && range.end <= position.text.length) {
          sourceLine = hit.lineIndex;
          column = hit.column;
          sourceText = position.text.substring(range.start, range.end);
        }
        break;
      }
      if (ancestor is RenderReaderLineBlock) {
        sourceLine = ancestor.lineIndex;
        column = position.position.offset;
        sourceText = position.text;
        break;
      }
      ancestor = ancestor.parent;
    }
  }

  final _Paragraph paragraph;
  final ReadingCaretPosition position;
  final InlineSpan layoutText;
  int? sourceLine;
  int? column;
  String? sourceText;
}

class _PointerPlacement {
  _PointerPlacement(this.pointer, this.point, this.time, this.paragraph);

  final int pointer;
  final Offset point;
  final Duration time;
  final _Paragraph paragraph;
}

class _ReadingCaretRegionState extends State<ReadingCaretRegion>
    with WidgetsBindingObserver {
  SelectionContainerDelegate? _delegate;
  SelectableRegionState? _selectionRegion;
  final _geometry = <RenderParagraph, ReadingCaretGeometry>{};
  final _blockedKeys = <LogicalKeyboardKey>{};
  final _shortcutKeys = <LogicalKeyboardKey, ConfiguredShortcutClaim>{};
  final _caretKeys = <LogicalKeyboardKey>{};
  FocusOnKeyEventCallback? _previousSelectionKeyHandler;
  FocusOnKeyEventCallback? _selectionKeyHandler;
  _Anchor? _base;
  _Anchor? _extent;
  _PointerPlacement? _pointer;
  Offset? _lastDownPoint;
  Duration? _lastDownTime;
  Timer? _blink;
  bool _blinkVisible = true;
  bool _focusActive = false;
  bool _tickerEnabled = true;
  bool _resumed = true;
  bool _routeCurrent = true;
  bool _reduceMotion = false;
  bool _dispatching = false;
  bool _ownsSelectionEndpoints = false;
  bool _clearPrecededLayoutChange = false;
  int _selectionSyncVersion = 0;
  bool _connected = true;
  int _generation = 0;
  Object? _ownerResetToken;
  bool _revealing = false;
  double? _preferredX;

  bool get _ownsFocus {
    final focus = FocusManager.instance.primaryFocus;
    return identical(focus, widget.selectionFocusNode) ||
        identical(focus, widget.navigationFocusNode);
  }

  bool get _active =>
      _connected &&
      widget.enabled &&
      _ownerResetToken == null &&
      _ownsFocus &&
      _tickerEnabled &&
      _resumed &&
      _routeCurrent;

  @override
  void initState() {
    super.initState();
    widget.controller._region = this;
    WidgetsBinding.instance.addObserver(this);
    _resumed =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    FocusManager.instance.addListener(_focusChanged);
    _connectFocusNode();
  }

  void _connectFocusNode() {
    _previousSelectionKeyHandler = widget.selectionFocusNode.onKeyEvent;
    _selectionKeyHandler = (node, event) {
      final result = _onKeyEvent(node, event);
      return result != KeyEventResult.ignored
          ? result
          : _previousSelectionKeyHandler?.call(node, event) ??
                KeyEventResult.ignored;
    };
    widget.selectionFocusNode.onKeyEvent = _selectionKeyHandler;
  }

  void _restoreFocusNode(FocusNode node) {
    if (identical(node.onKeyEvent, _selectionKeyHandler)) {
      node.onKeyEvent = _previousSelectionKeyHandler;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final registrar = SelectionContainer.maybeOf(context);
    final delegate = registrar is SelectionContainerDelegate ? registrar : null;
    if (!identical(delegate, _delegate)) {
      _delegate?.removeListener(_selectionChanged);
      _delegate = delegate;
      _delegate?.addListener(_selectionChanged);
      _selectionRegion = context
          .findAncestorStateOfType<SelectableRegionState>();
      _invalidateOwner();
    }
    final ticker = TickerMode.valuesOf(context).enabled;
    if (ticker != _tickerEnabled) _suspendHeldKeys();
    _tickerEnabled = ticker;
    final routeCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    if (routeCurrent != _routeCurrent) _suspendHeldKeys();
    _routeCurrent = routeCurrent;
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _scheduleRefresh();
  }

  @override
  void didUpdateWidget(ReadingCaretRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller._region = null;
      widget.controller._region = this;
    }
    if (oldWidget.selectionFocusNode != widget.selectionFocusNode) {
      _restoreFocusNode(oldWidget.selectionFocusNode);
      _connectFocusNode();
    }
    if (oldWidget.owner != widget.owner) {
      final clearSelection =
          oldWidget.enabled || widget.enabled || _extent != null;
      _invalidateOwner();
      if (clearSelection) _resetSelectionForOwner();
    }
    if (oldWidget.enabled != widget.enabled ||
        oldWidget.navigationFocusNode != widget.navigationFocusNode) {
      _suspendHeldKeys();
    }
    _scheduleRefresh();
  }

  void _invalidateOwner() {
    _suspendHeldKeys();
    _ownerResetToken = null;
    _revealing = false;
    _base = _extent = null;
    _ownsSelectionEndpoints = false;
    _clearPrecededLayoutChange = false;
    _pointer = null;
    _preferredX = null;
    _geometry.clear();
    widget.controller._lastSelection = null;
    widget.controller._unreportedSelection = null;
  }

  void _resetSelectionForOwner() {
    final token = Object();
    _ownerResetToken = token;
    final owner = widget.owner;
    final delegate = _delegate;
    final region = _selectionRegion;
    // A reused SelectionArea can still hold the previous tab's collapsed range.
    // Clear it outside build before adopting geometry for the new owner. The
    // token is a separate generation: focus changes must not cancel this reset.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_connected ||
          !identical(_ownerResetToken, token) ||
          owner != widget.owner ||
          !identical(delegate, _delegate) ||
          !identical(region, _selectionRegion)) {
        return;
      }
      _dispatching = true;
      try {
        region?.clearSelection();
      } finally {
        _dispatching = false;
        _ownerResetToken = null;
      }
      widget.controller._publishSelection();
      if (_active) _initializeVisiblePosition();
      _refreshBlink(reset: true);
    });
  }

  void _suspendHeldKeys({bool focusEntering = false}) {
    if (!focusEntering) {
      _generation++;
      _pointer = null;
      _revealing = false;
    }
    _shortcutKeys.clear();
    _caretKeys.clear();
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    _blockedKeys
      ..removeWhere((key) => !pressed.contains(key))
      ..addAll(pressed.where(_movementKeys.contains));
  }

  void _focusChanged() {
    if (!mounted) return;
    final active = _active;
    if (active != _focusActive) {
      _suspendHeldKeys(focusEntering: active);
      _focusActive = active;
      if (active) _scheduleRefresh();
      _selectionChanged();
    }
    _refreshBlink();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _focusChanged();
  }

  void _scheduleRefresh() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_connected) return;
      _geometry.removeWhere((_, value) => !value.isCurrent);
      final extent = _extent;
      if (extent != null &&
          extent.position.paragraph.attached &&
          !extent.position.isValid) {
        _base = _extent = null;
        _ownsSelectionEndpoints = false;
        _preferredX = null;
        _generation++;
        _revealing = false;
      }
      if (_active) {
        if (_canRestoreSelectionAfterLayout) {
          _selectionChanged();
        } else if (_delegate?.value.hasSelection ?? false) {
          _synchronizeSelectionAnchors();
        } else if (_extent == null) {
          _initializeVisiblePosition();
        }
      }
      _focusActive = _active;
      _refreshBlink();
    });
  }

  List<_Paragraph> _paragraphs() {
    final result = <_Paragraph>[];
    final counts = <int, int>{};
    void visit(Element element, int item, Object identity) {
      final childWidget = element.widget;
      if (childWidget is ReadingCaretRegion ||
          childWidget is SelectionArea ||
          childWidget is SelectableRegion ||
          childWidget is EditableText ||
          childWidget is ButtonStyleButton ||
          childWidget is IconButton ||
          childWidget is InkResponse) {
        return;
      }
      if (childWidget is ReadingCaretItem) {
        item = childWidget.index;
        identity = childWidget.identity;
      }
      if (element is RenderObjectElement) {
        final render = element.renderObject;
        if (render is RenderParagraph &&
            render.attached &&
            render.hasSize &&
            render.registrar != null &&
            render.text.toPlainText().isNotEmpty) {
          final at = counts.update(
            item,
            (value) => value + 1,
            ifAbsent: () => 0,
          );
          result.add(_Paragraph(element, render, item, identity, at));
        }
      }
      element.visitChildElements((child) => visit(child, item, identity));
    }

    context.visitChildElements((element) => visit(element, 0, widget.owner));
    result.sort((a, b) {
      final item = a.item.compareTo(b.item);
      return item == 0 ? a.at.compareTo(b.at) : item;
    });
    return result;
  }

  ReadingCaretGeometry _layout(RenderParagraph paragraph) {
    final cached = _geometry[paragraph];
    if (cached != null && cached.isCurrent) return cached;
    if (_geometry.length >= 4) _geometry.clear();
    return _geometry[paragraph] = ReadingCaretGeometry(paragraph);
  }

  Rect? get _viewport {
    final root = context.findRenderObject();
    if (root is! RenderBox || !root.attached || !root.hasSize) return null;
    var bounds = MatrixUtils.transformRect(
      root.getTransformTo(null),
      Offset.zero & root.size,
    );
    RenderObject? ancestor = root.parent;
    while (ancestor != null) {
      if (ancestor is RenderAbstractViewport && ancestor is RenderBox) {
        bounds = bounds.intersect(
          MatrixUtils.transformRect(
            ancestor.getTransformTo(null),
            ancestor.paintBounds,
          ),
        );
      }
      ancestor = ancestor.parent;
    }
    return bounds;
  }

  void _initializeVisiblePosition() {
    final viewport = _viewport;
    if (viewport == null) return;
    final paragraphs = _paragraphs();
    _Anchor? first;
    for (final paragraph in paragraphs) {
      final bounds = MatrixUtils.transformRect(
        paragraph.render.getTransformTo(null),
        Offset.zero & paragraph.render.size,
      );
      if (!viewport.overlaps(bounds)) continue;
      final geometry = _layout(paragraph.render);
      for (final stop in geometry.stops) {
        final rect = stop.globalRect;
        if (rect == null || !viewport.overlaps(rect)) continue;
        final anchor = _Anchor(paragraph, stop);
        first ??= _Anchor(
          paragraph,
          geometry.edge(geometry.rowOf(stop), start: true)!,
        );
        if (widget.initialSourceLine != null &&
            anchor.sourceLine == widget.initialSourceLine &&
            anchor.column == 0) {
          _extent = _base = anchor;
          return;
        }
        if (widget.initialSourceLine == null) {
          _extent = _base = first;
          return;
        }
      }
    }
    _extent = _base = first;
  }

  _Anchor? _anchorAtGlobal(Offset point, [List<_Paragraph>? paragraphs]) {
    _Paragraph? best;
    var distance = double.infinity;
    for (final candidate in paragraphs ?? _paragraphs()) {
      final box = candidate.render;
      final local = box.globalToLocal(point);
      final bounds = Offset.zero & box.size;
      final dx = local.dx < 0
          ? -local.dx
          : local.dx > bounds.right
          ? local.dx - bounds.right
          : 0.0;
      final dy = local.dy < 0
          ? -local.dy
          : local.dy > bounds.bottom
          ? local.dy - bounds.bottom
          : 0.0;
      final score = dy * dy * 100 + dx * dx;
      if (score < distance) {
        distance = score;
        best = candidate;
      }
    }
    if (best == null) return null;
    final position = _layout(best.render).closest(point);
    return position == null ? null : _Anchor(best, position);
  }

  void _adoptSelection() {
    final delegate = _delegate;
    if (delegate == null || !delegate.value.hasSelection) return;
    final paragraphs = _paragraphs();
    _Anchor? fromPoint(SelectionPoint? point) {
      if (point == null) return null;
      final global = MatrixUtils.transformPoint(
        delegate.getTransformTo(null),
        point.localPosition - Offset(0, point.lineHeight / 2),
      );
      return _anchorAtGlobal(global, paragraphs);
    }

    _base = fromPoint(delegate.value.startSelectionPoint) ?? _base;
    _extent = fromPoint(delegate.value.endSelectionPoint) ?? _extent;
  }

  void _synchronizeSelectionAnchors() {
    if (!_ownsSelectionEndpoints) {
      _adoptSelection();
      return;
    }
    // A selection ending at offset zero in the next paragraph has no selected
    // glyph there. Flutter may report the previous paragraph's trailing edge
    // for that same range. Retain the explicit caret position and affinity;
    // only native interaction may replace it with the delegate's endpoint.
    final paragraphs = _paragraphs();
    _base = _restore(_base, paragraphs) ?? _base;
    _extent = _restore(_extent, paragraphs) ?? _extent;
  }

  bool get _ownedLayoutChanged {
    if (!_ownsSelectionEndpoints) return false;
    for (final anchor in [_base, _extent]) {
      if (anchor == null || !anchor.position.isValid) continue;
      if (anchor.layoutText.compareTo(anchor.paragraph.render.text) ==
          RenderComparison.layout) {
        return true;
      }
    }
    return false;
  }

  bool get _canRestoreSelectionAfterLayout =>
      _active && !_clearPrecededLayoutChange && _ownedLayoutChanged;

  void _restoreSelectionAfterLayout() {
    if (!_canRestoreSelectionAfterLayout) return;
    final paragraphs = _paragraphs();
    final base = _restore(_base, paragraphs);
    final extent = _restore(_extent, paragraphs);
    if (base == null ||
        extent == null ||
        base.position.selectionPoint == null ||
        extent.position.selectionPoint == null) {
      return;
    }
    // A font/style layout replaces RenderParagraph's selectable fragments.
    // Restore the actual range in their completed registration transaction,
    // using the same source/item identities and the same public delegate.
    _place(extent, extend: true, replayBase: base);
  }

  void _selectionChanged() {
    if (!_connected ||
        _dispatching ||
        _ownerResetToken != null ||
        (!widget.enabled && widget.controller._unreportedSelection == null)) {
      return;
    }
    final delegate = _delegate;
    if (_ownsSelectionEndpoints &&
        !(delegate?.value.hasSelection ?? false) &&
        !_ownedLayoutChanged) {
      // A native clear that happened before a later style rebuild remains a
      // clear. It must not be mistaken for fragment replacement in that build.
      _clearPrecededLayoutChange = true;
    }
    final owner = widget.owner;
    final generation = _generation;
    final version = ++_selectionSyncVersion;
    // A scrollable updates its child registry in a post-frame callback. Its
    // geometry notification can precede completion of the child's range.
    // Observe the completed transaction, and never republish a native event.
    scheduleMicrotask(() {
      if (!mounted ||
          !_connected ||
          _ownerResetToken != null ||
          (!widget.enabled && widget.controller._unreportedSelection == null) ||
          !identical(delegate, _delegate) ||
          owner != widget.owner ||
          generation != _generation ||
          version != _selectionSyncVersion) {
        return;
      }
      _restoreSelectionAfterLayout();
      if (!mounted || !_connected || generation != _generation) return;
      widget.controller._publishUnreportedNativeChange();
      if (!mounted || !_connected || generation != _generation) return;
      if (widget.enabled && (delegate?.value.hasSelection ?? false)) {
        _synchronizeSelectionAnchors();
        _clearPrecededLayoutChange = false;
      } else if (_active && _pointer == null && !_ownsSelectionEndpoints) {
        // Native focus loss clears the selection. Returning to the reader
        // still resumes at its valid caret; only the selection base collapses.
        _base = _extent;
        _preferredX = null;
      }
      _refreshBlink(reset: true);
    });
  }

  _Anchor? _restore(_Anchor? anchor, List<_Paragraph> paragraphs) {
    if (anchor == null) return null;
    for (final paragraph in paragraphs) {
      if (identical(paragraph.render, anchor.position.paragraph) &&
          paragraph.item == anchor.paragraph.item &&
          paragraph.identity == anchor.paragraph.identity &&
          paragraph.at == anchor.paragraph.at &&
          anchor.position.isValid) {
        final candidate = _Anchor(paragraph, anchor.position);
        if (anchor.sourceLine == null ||
            candidate.sourceLine == anchor.sourceLine) {
          return candidate;
        }
      }
      if (paragraph.item == anchor.paragraph.item &&
          paragraph.identity == anchor.paragraph.identity &&
          paragraph.at == anchor.paragraph.at &&
          paragraph.render.text.toPlainText() == anchor.position.text) {
        final candidate = _Anchor(
          paragraph,
          ReadingCaretPosition(paragraph.render, anchor.position.position),
        );
        if (anchor.sourceLine == null ||
            candidate.sourceLine == anchor.sourceLine) {
          return candidate;
        }
      }
      final sourceLine = anchor.sourceLine;
      if (sourceLine == null) continue;
      RenderObject? parent = paragraph.render.parent;
      while (parent != null) {
        TextRange? range;
        if (parent is RenderReaderParagraphLines &&
            identical(parent.paragraph, paragraph.render)) {
          range = parent.rangeForLine(sourceLine);
        }
        if (parent is RenderReaderLineBlock && parent.lineIndex == sourceLine) {
          range = TextRange(
            start: 0,
            end: paragraph.render.text.toPlainText().length,
          );
        }
        if (range != null) {
          final text = paragraph.render.text.toPlainText();
          if (range.end <= text.length &&
              text.substring(range.start, range.end) == anchor.sourceText) {
            return _Anchor(
              paragraph,
              ReadingCaretPosition(
                paragraph.render,
                TextPosition(
                  offset: range.start + anchor.column!,
                  affinity: anchor.position.position.affinity,
                ),
              ),
            );
          }
          break;
        }
        if (parent is RenderReaderParagraphLines ||
            parent is RenderReaderLineBlock) {
          break;
        }
        parent = parent.parent;
      }
    }
    return null;
  }

  void _place(
    _Anchor target, {
    required bool extend,
    _Anchor? replayBase,
  }) {
    final delegate = _delegate;
    final point = target.position.selectionPoint;
    if (delegate == null || point == null || !_active) return;
    _selectionSyncVersion++;
    _dispatching = true;
    try {
      if (replayBase != null || !extend || !delegate.value.hasSelection) {
        final start =
            replayBase?.position.selectionPoint ??
            (extend ? _extent?.position.selectionPoint ?? point : point);
        delegate.dispatchSelectionEvent(const ClearSelectionEvent());
        delegate.dispatchSelectionEvent(
          SelectionEdgeUpdateEvent.forStart(globalPosition: start),
        );
        _base = replayBase ?? (extend ? _extent ?? target : target);
      }
      delegate.dispatchSelectionEvent(
        SelectionEdgeUpdateEvent.forEnd(globalPosition: point),
      );
      _extent = target;
      _ownsSelectionEndpoints = true;
      _clearPrecededLayoutChange = false;
    } finally {
      _dispatching = false;
    }
    widget.controller._publishSelection();
    _refreshBlink(reset: true);
    unawaited(_ensureVisible(target));
  }

  Future<void> _ensureVisible(_Anchor anchor) async {
    if (!_active || !anchor.paragraph.context.mounted) return;
    final rect = anchor.position.globalRect;
    final viewport = _viewport;
    if (rect == null ||
        viewport == null ||
        viewport.contains(rect.topLeft) && viewport.contains(rect.bottomLeft)) {
      return;
    }
    final scrollable = Scrollable.maybeOf(anchor.paragraph.context);
    if (scrollable == null || !scrollable.position.hasContentDimensions) return;
    final box = anchor.position.paragraph;
    final local = anchor.position.localRect;
    if (local == null) return;
    final renderViewport = RenderAbstractViewport.maybeOf(box);
    if (renderViewport == null) return;
    final reveal = renderViewport.getOffsetToReveal(
      box,
      rect.top < viewport.top ? 0 : 1,
      rect: local,
    );
    final position = scrollable.position;
    position.jumpTo(
      reveal.offset.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    if (_ownsFocus &&
        event is KeyDownEvent &&
        (key == LogicalKeyboardKey.escape ||
            key == LogicalKeyboardKey.keyA &&
                (keyboard.isControlPressed || keyboard.isMetaPressed))) {
      _ownsSelectionEndpoints = false;
    }
    if (!_movementKeys.contains(key)) return KeyEventResult.ignored;
    if (event is KeyUpEvent) {
      final blocked = _blockedKeys.remove(key);
      final shortcut = _shortcutKeys.remove(key);
      shortcut?.onHeldEvent?.call(event);
      final caret = _caretKeys.remove(key);
      final handled = blocked || shortcut != null || caret;
      return handled && _ownsFocus
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (!_ownsFocus) return KeyEventResult.ignored;
    if (_blockedKeys.contains(key)) return KeyEventResult.handled;
    if (!_active) return KeyEventResult.ignored;
    final heldShortcut = _shortcutKeys[key];
    if (heldShortcut != null) {
      heldShortcut.onHeldEvent?.call(event);
      return KeyEventResult.handled;
    }
    if (!_caretKeys.contains(key) && event is KeyDownEvent) {
      if (KeyboardShortcuts.handleConfiguredShortcut(context, event)) {
        _shortcutKeys[key] = const ConfiguredShortcutClaim();
        return KeyEventResult.handled;
      }
      final claim =
          widget.claimConfiguredShortcut?.call(event) ??
          ConfiguredShortcutScope.claim(context, event);
      if (claim != null) {
        _shortcutKeys[key] = claim;
        return KeyEventResult.handled;
      }
    }
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      _ownsSelectionEndpoints = false;
      return KeyEventResult.ignored;
    }
    final paragraphs = _paragraphs();
    if (_extent == null) _initializeVisiblePosition();
    final restored = _restore(_extent, paragraphs);
    if (restored == null) {
      if (_extent != null && widget.revealTarget != null) {
        _caretKeys.add(key);
        _reveal(
          _extent!.paragraph.item,
          key,
          keyboard.isShiftPressed,
          restore: _extent,
        );
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    _extent = restored;
    _caretKeys.add(key);
    if (_revealing) return KeyEventResult.handled;
    final extend = keyboard.isShiftPressed;
    final geometry = _layout(restored.position.paragraph);
    final left = key == LogicalKeyboardKey.arrowLeft;
    final horizontal = left || key == LogicalKeyboardKey.arrowRight;
    final down = key == LogicalKeyboardKey.arrowDown;
    final vertical = down || key == LogicalKeyboardKey.arrowUp;
    final forward = horizontal
        ? left == (geometry.textDirection == TextDirection.rtl)
        : down;
    final range = _delegate?.getSelection();
    if (!extend &&
        (horizontal || vertical) &&
        range != null &&
        range.startOffset != range.endOffset) {
      final base = _restore(_base, paragraphs);
      final before = range.startOffset <= range.endOffset;
      var edge = forward == before ? restored : base;
      if (horizontal &&
          base != null &&
          identical(base.position.paragraph, restored.position.paragraph)) {
        final baseRect = base.position.localRect;
        final extentRect = restored.position.localRect;
        if (baseRect != null &&
            extentRect != null &&
            (baseRect.top - extentRect.top).abs() < 0.5) {
          // A Latin run inside an RTL paragraph still collapses toward the
          // physical arrow. Keep the existing policy for different rows.
          final baseIsLeft = baseRect.left <= extentRect.left;
          edge = left == baseIsLeft ? base : restored;
        }
      }
      if (edge != null) _place(edge, extend: false);
      _preferredX = null;
      return KeyEventResult.handled;
    }
    ReadingCaretPosition? next;
    if (horizontal) {
      _preferredX = null;
      next = geometry.horizontal(restored.position, left: left);
    } else if (vertical) {
      _preferredX ??= restored.position.globalRect?.left;
      final row = geometry.adjacentRow(restored.position, forward: down);
      if (_preferredX != null) next = geometry.nearestColumn(row, _preferredX!);
    } else {
      _preferredX = null;
      next = geometry.edge(
        geometry.rowOf(restored.position),
        start: key == LogicalKeyboardKey.home,
      );
    }
    if (next != null) {
      _place(_Anchor(restored.paragraph, next), extend: extend);
      return KeyEventResult.handled;
    }
    if (!horizontal && !vertical) return KeyEventResult.handled;
    final at = paragraphs.indexWhere(
      (p) => identical(p.render, restored.position.paragraph),
    );
    final adjacent = at + (forward ? 1 : -1);
    final nextItem = widget.adjacentItem == null
        ? restored.paragraph.item + (forward ? 1 : -1)
        : widget.adjacentItem!(restored.paragraph.item, forward);
    if (adjacent >= 0 &&
        adjacent < paragraphs.length &&
        (paragraphs[adjacent].item == restored.paragraph.item ||
            paragraphs[adjacent].item == nextItem)) {
      final paragraph = paragraphs[adjacent];
      final layout = _layout(paragraph.render);
      final edge = forward ? layout.first : layout.last;
      if (edge != null) {
        final target = vertical && _preferredX != null
            ? layout.nearestColumn(layout.rowOf(edge), _preferredX!) ?? edge
            : edge;
        _place(_Anchor(paragraph, target), extend: extend);
        return KeyEventResult.handled;
      }
    }
    if (nextItem != null) {
      _reveal(nextItem, key, extend, forward: forward);
    }
    return KeyEventResult.handled;
  }

  void _reveal(
    int item,
    LogicalKeyboardKey key,
    bool extend, {
    _Anchor? restore,
    bool forward = true,
  }) {
    final reveal = widget.revealTarget;
    if (_revealing || reveal == null || item < 0 || item >= widget.itemCount) {
      return;
    }
    final generation = ++_generation;
    final owner = widget.owner;
    final sourceLine = restore?.sourceLine;
    _revealing = true;
    unawaited(() async {
      try {
        await reveal(ReadingCaretRevealTarget(item, sourceLine: sourceLine));
        for (var attempt = 0; attempt < 30; attempt++) {
          if (!mounted ||
              !_active ||
              generation != _generation ||
              owner != widget.owner) {
            return;
          }
          final paragraphs = _paragraphs();
          if (restore != null) {
            final anchor = _restore(restore, paragraphs);
            if (anchor != null) {
              _place(anchor, extend: extend);
              return;
            }
          } else {
            final targets = paragraphs.where((p) => p.item == item).toList();
            for (final paragraph in forward ? targets : targets.reversed) {
              final layout = _layout(paragraph.render);
              final edge = forward ? layout.first : layout.last;
              if (edge == null) continue;
              final target = _preferredX == null
                  ? edge
                  : layout.nearestColumn(layout.rowOf(edge), _preferredX!) ??
                        edge;
              _place(_Anchor(paragraph, target), extend: extend);
              return;
            }
          }
          await Future<void>.delayed(const Duration(milliseconds: 16));
          if (!mounted) return;
          WidgetsBinding.instance.scheduleFrame();
          await WidgetsBinding.instance.endOfFrame;
        }
      } catch (error) {
        // The reader owns load/error presentation. A failed reveal must leave
        // the existing selection in place instead of selecting another item.
        debugPrint('Reading caret reveal failed: $error');
      } finally {
        if (mounted && generation == _generation) {
          _revealing = false;
          _refreshBlink();
        }
      }
    }());
  }

  void _pointerDown(PointerDownEvent event) {
    if (widget.enabled) _ownsSelectionEndpoints = false;
    if (!widget.enabled ||
        event.buttons != kPrimaryButton ||
        _pointer != null) {
      _pointer = null;
      return;
    }
    _generation++;
    _revealing = false;
    final repeated =
        _lastDownTime != null &&
        event.timeStamp - _lastDownTime! < kDoubleTapTimeout &&
        (_lastDownPoint! - event.position).distance < kDoubleTapSlop;
    _lastDownTime = event.timeStamp;
    _lastDownPoint = event.position;
    if (repeated) return;
    final hit = BoxHitTestResult();
    final root = context.findRenderObject();
    if (root is! RenderBox ||
        !root.hitTest(hit, position: root.globalToLocal(event.position))) {
      return;
    }
    final paragraphs = _paragraphs();
    for (final entry in hit.path) {
      final matches = paragraphs.where(
        (p) => identical(p.render, entry.target),
      );
      if (matches.isEmpty) continue;
      final paragraph = matches.first;
      final position = paragraph.render.getPositionForOffset(
        paragraph.render.globalToLocal(event.position),
      );
      final span = paragraph.render.text.getSpanForPosition(position);
      if (span is TextSpan && span.recognizer != null ||
          span is PlaceholderSpan) {
        return;
      }
      _pointer = _PointerPlacement(
        event.pointer,
        event.position,
        event.timeStamp,
        paragraph,
      );
      return;
    }
  }

  void _pointerMove(PointerMoveEvent event) {
    final pointer = _pointer;
    if (pointer != null &&
        (event.position - pointer.point).distance > kTouchSlop) {
      _pointer = null;
    }
  }

  void _pointerUp(PointerUpEvent event) {
    final pointer = _pointer;
    _pointer = null;
    if (pointer == null ||
        pointer.pointer != event.pointer ||
        event.timeStamp - pointer.time >= kLongPressTimeout) {
      return;
    }
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_active ||
          generation != _generation ||
          !pointer.paragraph.context.mounted) {
        return;
      }
      final range = _delegate?.getSelection();
      if (range != null && range.startOffset != range.endOffset) return;
      final position = _layout(pointer.paragraph.render)
          .closest(event.position);
      if (position != null) {
        _preferredX = null;
        _place(_Anchor(pointer.paragraph, position), extend: false);
      }
    });
  }

  Rect? get _caretRect {
    if (!_active || !_blinkVisible) return null;
    final extent = _extent;
    final global = extent?.position.globalRect;
    final viewport = _viewport;
    final root = context.findRenderObject();
    if (global == null ||
        viewport == null ||
        !viewport.overlaps(global) ||
        root is! RenderBox) {
      return null;
    }
    final top = root.globalToLocal(global.topLeft);
    final bottom = root.globalToLocal(global.bottomLeft);
    return Rect.fromLTWH(top.dx, top.dy, 1.5, bottom.dy - top.dy);
  }

  void _refreshBlink({bool reset = false}) {
    if (!_connected || !mounted) return;
    if (reset) _blinkVisible = true;
    final rect = _extent?.position.globalRect;
    final visible =
        _active && rect != null && (_viewport?.overlaps(rect) ?? false);
    if (!visible || _reduceMotion) {
      _blink?.cancel();
      _blink = null;
      _blinkVisible = true;
    } else {
      _blink ??= Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (!mounted || !_active) {
          _refreshBlink();
          return;
        }
        _blinkVisible = !_blinkVisible;
        widget.controller._changed();
      });
    }
    widget.controller._changed();
  }

  void _disconnectController() {
    _connected = false;
    _generation++;
    _blink?.cancel();
    _blink = null;
  }

  @override
  void dispose() {
    _disconnectController();
    _restoreFocusNode(widget.selectionFocusNode);
    _delegate?.removeListener(_selectionChanged);
    FocusManager.instance.removeListener(_focusChanged);
    WidgetsBinding.instance.removeObserver(this);
    if (identical(widget.controller._region, this)) {
      widget.controller._region = null;
    }
    _geometry.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: (_) {
          _refreshBlink();
          return false;
        },
        child: NotificationListener<SizeChangedLayoutNotification>(
          onNotification: (_) {
            _scheduleRefresh();
            return false;
          },
          child: SizeChangedLayoutNotifier(
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                RepaintBoundary(
                  child: Listener(
                    onPointerDown: _pointerDown,
                    onPointerMove: _pointerMove,
                    onPointerUp: _pointerUp,
                    onPointerCancel: (_) => _pointer = null,
                    child: widget.child,
                  ),
                ),
                if (widget.enabled)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        key: const ValueKey('reading-caret'),
                        painter: ReadingCaretPainter(
                          controller: widget.controller,
                          caretRect: () => _caretRect,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
}

/// A repaint-only overlay. The text subtree is not rebuilt for blink ticks.
class ReadingCaretPainter extends CustomPainter {
  ReadingCaretPainter({
    required ReadingCaretController controller,
    required this._caretRect,
    required this.color,
  }) : super(repaint: controller);

  final Rect? Function() _caretRect;
  final Color color;
  Rect? get caretRect => _caretRect();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = caretRect;
    if (rect == null) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(rect, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(ReadingCaretPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate._caretRect != _caretRect;
}
