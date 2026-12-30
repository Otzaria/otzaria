import 'dart:math' as math;
import 'dart:ui' show clampDouble, lerpDouble;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/library/models/library_tree_rows.dart';
import 'package:otzaria/library/view/library_branch_surface.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/layout/app_card.dart';

/// מקומה של שורה במגירה שבתנועה.
typedef LibraryDrawerSlot = (LibraryDrawerMotion motion, int ordinal);

/// שורה ברשימת העץ. [index] הוא מקומה בעץ בלי מגירות שנסגרות, ‎-1 לשורה
/// שבתוכן; [slots] הן המגירות שבתנועה שהיא בתוכן, מהפנימית החוצה.
typedef LibraryTreeEntry = ({
  LibraryTreeRow row,
  int index,
  Key key,
  List<LibraryDrawerSlot> slots,
});

/// סגירה מאמצע התיקייה: השורות שלפני [first] יורדות מיד, חוץ מהכותרות
/// [headers]; [cut] הוא מה שהוסתר מראש השורה [first].
typedef LibraryDrawerStart = ({Set<Key> headers, Key first, double cut});

/// המגירות שנפתחות ונסגרות כרגע בעץ הספרייה. השורות נשארות פריטים של הרשימה,
/// ו-[LibraryDrawerSlice] חותך אותן, ולכן התוכן אינו מוחלף בסוף התנועה.
class LibraryDrawerMotions {
  LibraryDrawerMotions({required this.vsync, required this.onRowsChanged});

  final TickerProvider vsync;

  /// תנועה הסתיימה ויש לבנות את העץ מחדש.
  final VoidCallback onRowsChanged;

  final _byPath = <String, LibraryDrawerMotion>{};

  bool get isEmpty => _byPath.isEmpty;

  /// תיקיות שכבר סגורות אבל השורות שלהן עוד מוצגות.
  Iterable<String> get closingPaths => [
    for (final MapEntry(:key, :value) in _byPath.entries)
      if (value._isClosing) key,
  ];

  /// [visibleExtent] הוא המקום בתצוגה שמתחת לשורת התיקייה; null כשהיא אינה
  /// נראית, ואז אין תנועה.
  void toggle(
    BuildContext context,
    String path, {
    required bool isOpening,
    required double? visibleExtent,
    LibraryDrawerStart? start,
  }) {
    final duration = AppMotion.duration(
      context,
      isOpening ? AppTokens.animNormal : AppTokens.animFast,
    );
    if (duration == Duration.zero || visibleExtent == null) {
      _byPath.remove(path)?._finish();
      return;
    }
    final motion = _byPath[path] ??= LibraryDrawerMotion._(
      vsync,
      isOpen: !isOpening,
      visibleExtent: visibleExtent,
    );
    motion._start = start;
    motion._run(isOpening, duration).then((_) {
      if (motion._isDone) return;
      _byPath.remove(path);
      motion._finish();
      if (!isOpening || motion._isTruncated) onRowsChanged();
    });
  }

  /// מסיים את כל התנועות מיד; אחרי זה יש לבנות את העץ מחדש.
  void finish() {
    for (final motion in _byPath.values) {
      motion._finish();
    }
    _byPath.clear();
  }

  /// [rows] כולל גם את התוכן של [closingPaths].
  List<LibraryTreeEntry> entriesOf(List<LibraryTreeRow> rows) {
    final entries = <LibraryTreeEntry>[];
    final waiting = Map.of(_byPath);
    final open = <LibraryDrawerMotion>[];
    final keys = <Object>{};
    var index = 0;
    for (final (position, row) in rows.indexed) {
      while (open.isNotEmpty && row.level < open.last._level) {
        open.removeLast()._end(rows[position - 1]);
      }
      final isLeaving = open.any((motion) => motion._isClosing);
      final id = row.category?.path ?? identityHashCode(row.book);
      var copy = 0;
      while (!keys.add((row.parentPath, row.kind, id, copy))) {
        copy++;
      }
      final key = ValueKey((row.parentPath, row.kind, id, copy));
      var isAbove = false;
      for (final motion in open) {
        if (motion._skipsTo(key)) isAbove = true;
        if (motion._keepsHeader(key)) {
          isAbove = false;
          row.isBranchStart = true;
        }
      }
      final full = open.where((motion) => motion._count >= motion._limit);
      if (!isAbove && full.isEmpty) {
        entries.add((
          row: row,
          index: isLeaving ? -1 : index,
          key: key,
          slots: [
            for (final motion in open.reversed) (motion, motion._count++),
          ],
        ));
      } else {
        for (final motion in full) {
          motion._isTruncated = true;
        }
      }
      if (!isLeaving) index++;
      if (row.opensBranch) {
        final motion = waiting.remove(row.category!.path);
        if (motion != null) open.add(motion.._begin(row.level + 1));
      }
    }
    while (open.isNotEmpty) {
      open.removeLast()._end(rows.last);
    }
    return entries;
  }
}

/// תנועה של מגירה אחת. הגובה נמדד מתחתית שורת התיקייה.
class LibraryDrawerMotion {
  LibraryDrawerMotion._(
    TickerProvider vsync, {
    required bool isOpen,
    required this.visibleExtent,
  }) : _controller = AnimationController(vsync: vsync, value: isOpen ? 1 : 0);

  final AnimationController _controller;
  final double visibleExtent;

  bool _isClosing = false;
  bool _isDone = false;

  /// יש במגירה שורות שלא נבנו כי הן מתחת לתצוגה.
  bool _isTruncated = false;

  LibraryDrawerStart? _start;

  /// עוד לא הגיעה השורה הראשונה של [_start].
  bool _isSkipping = false;
  int? _cutOrdinal;

  int _level = 1;
  bool _isGroupEnd = false;

  /// כמה מגירות חיצוניות מסתיימות יחד עם המגירה.
  int _outerClosed = 0;

  int _count = 0;
  final _heights = <double>[];

  TickerFuture _run(bool isOpening, Duration duration) {
    _isClosing = !isOpening;
    return isOpening
        ? _controller.animateTo(
            1,
            duration: duration,
            curve: AppTokens.curveEnter,
          )
        : _controller.animateBack(
            0,
            duration: duration,
            curve: AppTokens.curveExit,
          );
  }

  void _finish() {
    if (_isDone) return;
    _isDone = true;
    _controller.dispose();
  }

  void _begin(int level) {
    _level = level;
    _count = 0;
    _isTruncated = false;
    _isSkipping = _start != null;
    _cutOrdinal = null;
  }

  bool _skipsTo(Key key) {
    if (_isSkipping && key == _start!.first) {
      _isSkipping = false;
      _cutOrdinal = _count;
    }
    return _isSkipping;
  }

  bool _keepsHeader(Key key) => _isSkipping && _start!.headers.contains(key);

  /// מה שנחתך מראש השורה, כי היה מוסתר כשהתיקייה נסגרה.
  double _cutOf(int ordinal) => ordinal == _cutOrdinal ? _start!.cut : 0;

  void _end(LibraryTreeRow last) {
    _isGroupEnd = last.isGroupEnd;
    _outerClosed = last.closedBranches - (last.level - _level + 1);
  }

  /// הגובה המרבי של התנועה: עד שהקצה התחתון של המגירה יוצא מהתצוגה.
  double get _maxExtent =>
      visibleExtent +
      2 * (AppTokens.spaceXS + _level * kLibraryDrawerClosing) +
      AppTokens.radius;

  int get _limit => (_maxExtent / kLibraryInnerRowHeight).ceil() + 1;

  double get _groupGap => _isGroupEnd ? AppTokens.spaceXS : 0;

  /// מה ששורת התיקייה מציגה מתחתיה כשהיא סגורה, ובמגירה פתוחה עובר לסופה.
  double get _closedExtent {
    final edges = _groupGap + _outerClosed * kLibraryDrawerClosing;
    return edges > 0 ? edges : AppCard.sectionSpacing;
  }

  double get _extent => lerpDouble(
    _closedExtent,
    math.min(_offsetOf(_count), _maxExtent),
    _controller.value,
  )!;

  double _offsetOf(int ordinal) {
    var offset = 0.0;
    for (final height in _heights.take(ordinal)) {
      offset += height;
    }
    return offset;
  }

  void _measure(int ordinal, double height) {
    while (_heights.length <= ordinal) {
      _heights.add(0);
    }
    _heights[ordinal] = height;
  }

  LibraryBranchPainter _painter(LibraryBranchStyle style) =>
      LibraryBranchPainter(
        style: style,
        level: _level,
        isGroupStart: false,
        isGroupEnd: _isGroupEnd,
        isBranchStart: true,
        closedBranches: _outerClosed + 1,
      );
}

/// החלק הגלוי של שורה במגירות שבתנועה, עם הקטע שלה מהמסגרת הנעה.
/// נמצא תמיד סביב השורה, כדי שמצבה יישמר כשהתנועה מתחילה ומסתיימת.
class LibraryDrawerSlice extends SingleChildRenderObjectWidget {
  const LibraryDrawerSlice({
    super.key,
    required this.slots,
    required Widget super.child,
  });

  final List<LibraryDrawerSlot> slots;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderDrawerSlice(slots, libraryBranchStyleOf(context));

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderDrawerSlice)
      ..slots = slots
      ..style = libraryBranchStyleOf(context);
  }
}

class _RenderDrawerSlice extends RenderProxyBox {
  _RenderDrawerSlice(this._slots, this._style);

  List<LibraryDrawerSlot> _slots;
  set slots(List<LibraryDrawerSlot> value) {
    if (_slots.isEmpty && value.isEmpty) return;
    if (attached) _unlisten();
    _slots = value;
    if (attached) _listen();
    markNeedsLayout();
  }

  LibraryBranchStyle _style;
  set style(LibraryBranchStyle value) {
    if (_style == value) return;
    _style = value;
    markNeedsPaint();
  }

  Iterable<LibraryDrawerSlot> get _moving =>
      _slots.where((slot) => !slot.$1._isDone);

  void _listen() {
    for (final (motion, _) in _moving) {
      motion._controller.addListener(markNeedsLayout);
    }
  }

  void _unlisten() {
    for (final (motion, _) in _slots) {
      motion._controller.removeListener(markNeedsLayout);
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listen();
  }

  @override
  void detach() {
    _unlisten();
    super.detach();
  }

  @override
  void performLayout() {
    final child = this.child!..layout(constraints, parentUsesSize: true);
    var height = child.size.height;
    for (final (motion, ordinal) in _moving) {
      height = math.max(0, height - motion._cutOf(ordinal));
      motion._measure(ordinal, height);
      height = clampDouble(
        motion._extent - motion._offsetOf(ordinal),
        0,
        height,
      );
    }
    size = constraints.constrain(Size(child.size.width, height));
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      !_moving.any((slot) => slot.$1._isClosing) &&
      super.hitTest(result, position: position);

  @override
  Rect? describeApproximatePaintClip(RenderObject child) =>
      _moving.isEmpty ? null : Offset.zero & size;

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (!size.isEmpty) super.visitChildrenForSemantics(visitor);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!size.isEmpty) _paintWithin(_moving.toList(), context, offset);
  }

  /// מצייר את המגירה החיצונית שב-[slots], ובתוכה את השאר.
  void _paintWithin(
    List<LibraryDrawerSlot> slots,
    PaintingContext context,
    Offset offset,
  ) {
    if (slots.isEmpty) {
      super.paint(context, offset);
      return;
    }
    final (motion, ordinal) = slots.removeLast();
    final painter = motion._painter(_style);
    final drawerTop = Offset(0, -motion._offsetOf(ordinal));
    final drawerSize = Size(size.width, motion._extent - motion._groupGap);

    void paintDrawer(void Function(Canvas canvas) paint) {
      final canvas = context.canvas
        ..save()
        ..translate(offset.dx, offset.dy)
        ..clipRect(
          Rect.fromLTWH(0, 0, size.width, size.height + _style.overlap),
          doAntiAlias: false,
        )
        ..translate(0, drawerTop.dy);
      paint(canvas);
      canvas.restore();
    }

    paintDrawer((canvas) => painter.paint(canvas, drawerSize));
    final interior = painter.drawerInterior(drawerSize);
    if (interior == null) return;
    context.pushClipRRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      interior.shift(drawerTop),
      (context, offset) => _paintWithin(
        slots,
        context,
        offset - Offset(0, motion._cutOf(ordinal)),
      ),
    );
    final cover = 1 - clampDouble(motion._controller.value, 0, 1);
    paintDrawer((canvas) => painter.paintCover(canvas, drawerSize, cover));
  }
}
