import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Holds the existing root selection while a mouse press is being resolved
/// into an ordinary click or a native drag. It does not enter the gesture arena.
class NativeDragSelectionController {
  NativeDragSelectionController({required this.onSelectionGesture});

  final VoidCallback onSelectionGesture;
  final Set<_DeferredSelectable> _selectables = {};
  final List<SelectionEvent> _pending = [];
  _DeferredSelectable? _held;
  bool _dragging = false;
  int _releaseGeneration = 0;

  bool get isHolding => _held != null;
  bool get isDragging => isHolding && _dragging;

  bool begin() {
    finish();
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

  /// Replay only an ordinary click. A drag or cancellation retains the range
  /// that was present before Flutter's initial mouse selection events.
  void finish({bool applyPending = false}) {
    final held = _held;
    final pending = List<SelectionEvent>.of(_pending);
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

  /// Raw listeners run before the recognizers finish routing this pointer.
  /// Retain the hold through their cancel/end callbacks, then release it.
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
        // Keep Flutter's word/paragraph and keyboard selection paths. In
        // particular, the original recognizer retains its consecutive tap count.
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

  static NativeDragSelectionController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NativeDragSelectionScope>()
          ?.controller;

  @override
  bool updateShouldNotify(NativeDragSelectionScope oldWidget) =>
      controller != oldWidget.controller;
}

/// A SelectableRegion with the same recognizers and selection implementation.
/// Only the public registrar boundary is decorated; the root delegate itself
/// retains its actual range, geometry, child indexes and selected content.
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
  SelectableRegionState createState() =>
      _DragPreservingSelectableRegionState();
}

class _DragPreservingSelectableRegionState extends SelectableRegionState {
  NativeDragSelectionController? _controller;
  _DeferredSelectable? _registered;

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

/// Preserves SelectionArea's Material defaults and its public state/key API.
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
  @override
  Widget build(BuildContext context) {
    // SelectionArea builds this public widget in the pinned Flutter SDK.
    // Keep its key so SelectionAreaState.selectableRegion remains authoritative.
    final region = super.build(context) as SelectableRegion;
    return DragPreservingSelectableRegion(
      key: region.key,
      focusNode: region.focusNode,
      selectionControls: region.selectionControls,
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
  void removeListener(VoidCallback listener) => delegate.removeListener(listener);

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
    // The SelectionContainer owns the delegate and disposes it itself.
  }
}
