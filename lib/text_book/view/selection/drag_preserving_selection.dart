import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/widgets/selection/touch_selection_handles.dart';

/// שומר את טווח הבחירה החי עד שהלחיצה מזוהה כקליק או כגרירה למערכת ההפעלה.
class NativeDragSelectionController {
  NativeDragSelectionController({required this.onSelectionGesture});

  final VoidCallback onSelectionGesture;
  final Set<_DeferredSelectable> _selectables = {};
  final List<SelectionEvent> _pending = [];
  _DeferredSelectable? _held;
  bool _dragging = false;
  int _releaseGeneration = 0;

  bool get hasSelectionRegion => _selectables.isNotEmpty;
  bool get isHolding => _held != null;
  bool get isDragging => isHolding && _dragging;

  bool begin() {
    final selected = _selectables.where(
      (selectable) => selectable.value.status == SelectionStatus.uncollapsed,
    );
    if (selected.length != 1) return false;
    _held = selected.single;
    return true;
  }

  void markDragging() {
    if (!isHolding) return;
    _dragging = true;
    _pending.clear();
  }

  /// מחיל את אירועי הבחירה שהושהו רק אם הלחיצה הסתיימה בקליק.
  void finish({bool applyPending = false}) {
    final held = _held;
    final pending = applyPending
        ? List<SelectionEvent>.of(_pending)
        : const <SelectionEvent>[];
    _held = null;
    _dragging = false;
    _pending.clear();
    _releaseGeneration++;
    if (applyPending && held != null && _selectables.contains(held)) {
      for (final event in pending) {
        held.delegate.dispatchSelectionEvent(event);
      }
    }
  }

  /// משחרר את הטווח לאחר שגם מזהי המחוות קיבלו את האירוע.
  void finishAfterPointerEvent() {
    final generation = ++_releaseGeneration;
    scheduleMicrotask(() {
      if (generation == _releaseGeneration) finish();
    });
  }

  void _attach(_DeferredSelectable selectable) {
    _selectables.add(selectable);
  }

  void _detach(_DeferredSelectable selectable) {
    _selectables.remove(selectable);
    if (identical(_held, selectable)) {
      finish();
      onSelectionGesture();
    }
  }

  SelectionResult _dispatch(
    _DeferredSelectable selectable,
    SelectionEvent event,
  ) {
    if (!identical(_held, selectable)) {
      return selectable.delegate.dispatchSelectionEvent(event);
    }
    switch (event.type) {
      case SelectionEventType.clear:
      case SelectionEventType.startEdgeUpdate:
      case SelectionEventType.endEdgeUpdate:
        if (!_dragging) _pending.add(event);
        return event.type == SelectionEventType.clear
            ? SelectionResult.none
            : SelectionResult.end;
      case SelectionEventType.selectAll:
      case SelectionEventType.selectWord:
      case SelectionEventType.selectParagraph:
      case SelectionEventType.granularlyExtendSelection:
      case SelectionEventType.directionallyExtendSelection:
        // בחירת מילה, פסקה או הרחבה במקלדת מסיימות את ההשהיה.
        finish(applyPending: true);
        onSelectionGesture();
        return selectable.delegate.dispatchSelectionEvent(event);
    }
  }
}

class NativeDragSelectionScope extends InheritedWidget {
  const NativeDragSelectionScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final NativeDragSelectionController controller;

  static NativeDragSelectionController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<NativeDragSelectionScope>()
      ?.controller;

  @override
  bool updateShouldNotify(NativeDragSelectionScope oldWidget) =>
      controller != oldWidget.controller;
}

/// משהה אירועים בממשק הרישום של Flutter כדי לשמור על טווח הבחירה המקורי.
class DragPreservingSelectableRegion extends SelectableRegion {
  const DragPreservingSelectableRegion({
    super.key,
    super.focusNode,
    required super.selectionControls,
    super.contextMenuBuilder,
    super.magnifierConfiguration,
    super.onSelectionChanged,
    required super.child,
  });

  @override
  SelectableRegionState createState() => _DragPreservingSelectableRegionState();
}

class _DragPreservingSelectableRegionState extends SelectableRegionState {
  NativeDragSelectionController? _controller;
  _DeferredSelectable? _registered;

  @override
  Widget build(BuildContext context) {
    final child = super.build(context);
    final controls = widget.selectionControls;
    if (controls is! WindowsTouchSelectionControls) return child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (controls.handlePointerDown(event)) hideToolbar();
      },
      child: child,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = NativeDragSelectionScope.maybeOf(context);
    if (identical(next, _controller)) return;
    final registered = _registered;
    if (registered != null) _controller?._detach(registered);
    _controller = next;
    if (registered != null) {
      registered.controller = next;
      next?._attach(registered);
    }
  }

  @override
  void add(Selectable selectable) {
    final registered = _DeferredSelectable(selectable, _controller);
    _registered = registered;
    _controller?._attach(registered);
    super.add(registered);
  }

  @override
  void remove(Selectable selectable) {
    final registered = _registered!;
    assert(identical(registered.delegate, selectable));
    _controller?._detach(registered);
    super.remove(registered);
    _registered = null;
  }

  @override
  void dispose() {
    final registered = _registered;
    if (registered != null) _controller?._detach(registered);
    super.dispose();
  }
}

/// מחבר את שימור הבחירה ל־SelectionArea עם ברירות המחדל של Material.
class DragPreservingSelectionArea extends SelectionArea {
  const DragPreservingSelectionArea({
    super.key,
    super.focusNode,
    super.selectionControls,
    super.contextMenuBuilder,
    super.magnifierConfiguration,
    super.onSelectionChanged,
    required super.child,
  });

  @override
  SelectionAreaState createState() => _DragPreservingSelectionAreaState();
}

class _DragPreservingSelectionAreaState extends SelectionAreaState {
  late final _windowsTouchControls = WindowsTouchSelectionControls();

  @override
  Widget build(BuildContext context) {
    // אותו מפתח דרוש ל־SelectionAreaState.selectableRegion של Flutter.
    final region = super.build(context) as SelectableRegion;
    return DragPreservingSelectableRegion(
      key: region.key,
      focusNode: region.focusNode,
      selectionControls:
          widget.selectionControls == null &&
              Theme.of(context).platform == TargetPlatform.windows
          ? _windowsTouchControls
          : region.selectionControls,
      contextMenuBuilder: region.contextMenuBuilder,
      magnifierConfiguration: region.magnifierConfiguration,
      onSelectionChanged: region.onSelectionChanged,
      child: region.child,
    );
  }
}

class _DeferredSelectable with Selectable {
  _DeferredSelectable(this.delegate, this.controller);

  final Selectable delegate;
  NativeDragSelectionController? controller;

  @override
  SelectionGeometry get value => delegate.value;

  @override
  void addListener(VoidCallback listener) => delegate.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      delegate.removeListener(listener);

  @override
  SelectionResult dispatchSelectionEvent(SelectionEvent event) =>
      controller?._dispatch(this, event) ??
      delegate.dispatchSelectionEvent(event);

  @override
  SelectedContent? getSelectedContent() => delegate.getSelectedContent();

  @override
  SelectedContentRange? getSelection() => delegate.getSelection();

  @override
  int get contentLength => delegate.contentLength;

  @override
  Size get size => delegate.size;

  @override
  List<Rect> get boundingBoxes => delegate.boundingBoxes;

  @override
  Matrix4 getTransformTo(RenderObject? ancestor) =>
      delegate.getTransformTo(ancestor);

  @override
  void pushHandleLayers(LayerLink? startHandle, LayerLink? endHandle) =>
      delegate.pushHandleLayers(startHandle, endHandle);

  @override
  void dispose() {
    // SelectionContainer אחראי לשחרור ה־delegate.
  }
}
