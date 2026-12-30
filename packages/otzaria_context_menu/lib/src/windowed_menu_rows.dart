part of 'context_menu_region.dart';

/// מעל מספר זה נבנות בתת־תפריט רק השורות שליד התצוגה; השאר הן שני מרווחים.
const int _kWindowedRowsThreshold = 60;

/// גובה המפריד של תת־תפריט: ריפוד 4+4 וקו של 1.
const double _kSubmenuDividerExtent = 9;
const Widget _submenuDivider = Padding(
  padding: EdgeInsets.symmetric(vertical: 4),
  child: Divider(height: 1),
);

/// לבדיקות בלבד: בונה את כל השורות, כמו לפני חלון השורות.
@visibleForTesting
bool debugBuildAllMenuRows = false;

/// שורות עלה פשוטות ומפרידים בלבד: לכל השורות אותו גובה ורוחב לפי התווית.
bool _canWindowRows(List<AppContextMenuEntry> entries) =>
    entries.length > _kWindowedRowsThreshold &&
    !debugBuildAllMenuRows &&
    entries.every(
      (e) =>
          e.isDivider ||
          (e.children == null &&
              e.childrenBuilder == null &&
              e.colorRowActions == null &&
              e.trailing == null &&
              !e.isSelected &&
              (e.labelWidget == null || e.labelFuture != null)),
    );

class _WindowedMenuRows extends StatefulWidget {
  const _WindowedMenuRows({
    required this.entries,
    required this.metrics,
    required this.keyboard,
    required this.kbLevel,
    required this.buildRow,
    required this.buildTemplate,
  });

  final List<AppContextMenuEntry> entries;
  final AppMenuMetrics metrics;
  final _MenuKeyboard keyboard;
  final String kbLevel;
  final Widget Function(int index) buildRow;

  /// שורה שאינה מוצגת, לגובה ולרוחב של המרווחים.
  final Widget Function(AppContextMenuEntry entry, String label) buildTemplate;

  @override
  State<_WindowedMenuRows> createState() => _WindowedMenuRowsState();
}

class _WindowedMenuRowsState extends State<_WindowedMenuRows> {
  int _start = 0;
  int? _end;
  var _labels = <String>[];
  List<double>? _widths;
  var _leavesBefore = <int>[0];
  final _pending = <int>{};
  ScrollableState? _scrollable;
  TextScaler? _textScaler;
  double? _screenHeight;

  int get _count => widget.entries.length;

  @override
  void initState() {
    super.initState();
    widget.keyboard.highlight.addListener(_onHighlight);
    _reset();
  }

  @override
  void didUpdateWidget(_WindowedMenuRows oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.entries, widget.entries)) return;
    _reset();
    // רענון שקיצר את הרשימה: אותו מספר שורות בנויות, בתוך הרשימה החדשה.
    if (_end! > _count) {
      _start = max(0, _count - (_end! - _start));
      _end = _count;
    }
    SchedulerBinding.instance.addPostFrameCallback((_) => _move());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable != _scrollable) {
      _scrollable?.position.removeListener(_onScroll);
      _scrollable = scrollable?..position.addListener(_onScroll);
    }
    final textScaler = MediaQuery.textScalerOf(context);
    if (textScaler != _textScaler) _widths = null;
    _textScaler = textScaler;
    final screenHeight = MediaQuery.sizeOf(context).height;
    _end ??= (2 * screenHeight / widget.metrics.itemHeight).ceil();
    // חלון שהוגדל: התצוגה תגדל בפריים הזה, בלי אירוע גלילה.
    if (screenHeight > (_screenHeight ?? screenHeight)) {
      _move(view: screenHeight);
    }
    _screenHeight = screenHeight;
  }

  @override
  void dispose() {
    widget.keyboard.highlight.removeListener(_onHighlight);
    _scrollable?.position.removeListener(_onScroll);
    super.dispose();
  }

  void _reset() {
    final entries = widget.entries;
    _labels = [for (final e in entries) e.label ?? ''];
    _widths = null;
    _pending.clear();
    _leavesBefore = [0];
    for (final e in entries) {
      _leavesBefore.add(_leavesBefore.last + (e.isDivider ? 0 : 1));
    }
    for (final (i, entry) in entries.indexed) {
      entry.labelFuture?.then((label) {
        if (!mounted || !identical(entries, widget.entries)) return;
        _labels[i] = label;
        if (_pending.isEmpty) {
          SchedulerBinding.instance.scheduleFrameCallback((_) => _measure());
        }
        _pending.add(i);
      }, onError: (_) {});
    }
  }

  // תווית שהגיעה משנה את רוחב התפריט באותו פריים שבו השורה הבנויה מתעדכנת.
  void _measure() {
    final widths = _widths;
    if (!mounted || widths == null || _pending.isEmpty) return;
    final indices = _pending.toList();
    _pending.clear();
    final measured = measureAppMenuLabelWidths(widget.metrics, [
      for (final i in indices) _labels[i],
    ], _textScaler!);
    for (final (k, i) in indices.indexed) {
      widths[i] = measured[k];
    }
    setState(() {});
  }

  /// השורה בעלת התווית הרחבה ביותר, עם סמל ובלעדיו.
  Iterable<int> _widest() {
    final widths = _widths ??= measureAppMenuLabelWidths(
      widget.metrics,
      _labels,
      _textScaler!,
    );
    final best = <bool, int>{};
    for (final (i, e) in widget.entries.indexed) {
      final b = best[e.icon != null];
      if (!e.isDivider && (b == null || widths[i] > widths[b])) {
        best[e.icon != null] = i;
      }
    }
    return best.values;
  }

  double _offsetOf(int index, double rowHeight) =>
      _leavesBefore[index] * rowHeight +
      (index - _leavesBefore[index]) * _kSubmenuDividerExtent;

  /// גובה שורה, ההיסט של ראש התצוגה והגובה שלה, אחרי פריסה.
  (double, double, double)? _geometry() {
    final box = context.findRenderObject();
    final viewport = _scrollable?.context.findRenderObject();
    final leaves = _leavesBefore.last;
    if (box is! RenderBox || viewport is! RenderBox || leaves == 0) return null;
    if (!box.hasSize || !viewport.hasSize) return null;
    final dividers = _count - leaves;
    final rowHeight =
        (box.size.height - dividers * _kSubmenuDividerExtent) / leaves;
    final top = -box.localToGlobal(Offset.zero, ancestor: viewport).dy;
    return (rowHeight, top, viewport.size.height);
  }

  int _indexAt(double y, double rowHeight) {
    var low = 0, high = _count;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_offsetOf(mid + 1, rowHeight) <= y) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  void _onScroll() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _move());
    } else {
      _move();
    }
  }

  /// מזיז את החלון כך שיכלול מסך מעל ומסך מתחת לתצוגה.
  /// עם [view] (גובה התצוגה שתהיה) - לפני build, ולכן בלי setState.
  void _move({double? view}) {
    if (!mounted) return;
    final geometry = _geometry();
    if (geometry == null) return;
    final (rowHeight, top, laidOut) = geometry;
    final viewHeight = view ?? laidOut;
    final center = top + viewHeight / 2;
    final needed = (
      _indexAt(center - viewHeight, rowHeight),
      _indexAt(center + viewHeight, rowHeight) + 1,
    );
    if (needed.$1 >= _start && needed.$2 <= _end!) return;
    void apply() {
      _start = _indexAt(center - 1.5 * viewHeight, rowHeight);
      _end = min(_count, _indexAt(center + 1.5 * viewHeight, rowHeight) + 1);
    }

    view == null ? setState(apply) : apply();
  }

  // שורה מוסתרת שנבחרה במקלדת נבנית ונגללת לתצוגה, כמו _KbHighlight.
  void _onHighlight() {
    final id = widget.keyboard.highlight.value;
    final prefix = '${widget.kbLevel}/';
    if (id == null || !id.startsWith(prefix)) return;
    final index = int.tryParse(id.substring(prefix.length));
    if (index == null || (index >= _start && index < _end!)) return;
    // משאירים את השורות הנראות עד שמיקום הגלילה משתנה בפועל.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          widget.keyboard.highlight.value != id ||
          index >= _count) {
        return;
      }
      final geometry = _geometry();
      if (geometry == null) return;
      final rowHeight = geometry.$1;
      context.findRenderObject()!.showOnScreen(
        rect: Rect.fromLTWH(0, _offsetOf(index, rowHeight), 1, rowHeight),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final end = min(_end!, _count);
    final template = Stack(
      children: [
        for (final i in _widest())
          widget.buildTemplate(widget.entries[i], _labels[i]),
      ],
    );
    Widget spacer(String key, int from, int to) => _RowsSpacer(
      key: ValueKey(key),
      rows: _leavesBefore[to] - _leavesBefore[from],
      dividers: (to - from) - (_leavesBefore[to] - _leavesBefore[from]),
      child: template,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_start > 0) spacer('above', 0, _start),
        for (var i = _start; i < end; i++)
          KeyedSubtree(key: ValueKey(i), child: widget.buildRow(i)),
        if (end < _count) spacer('below', end, _count),
      ],
    );
  }
}

/// מקום של [rows] שורות ו-[dividers] מפרידים, ברוחב השורה [child], שאינה
/// מצוירת, אינה נלחצת ואינה נקראת.
class _RowsSpacer extends SingleChildRenderObjectWidget {
  const _RowsSpacer({
    super.key,
    required this.rows,
    required this.dividers,
    required super.child,
  });

  final int rows;
  final int dividers;

  @override
  _RenderRowsSpacer createRenderObject(BuildContext context) =>
      _RenderRowsSpacer(rows, dividers);

  @override
  void updateRenderObject(BuildContext context, _RenderRowsSpacer spacer) {
    spacer
      ..rows = rows
      ..dividers = dividers
      ..markNeedsLayout();
  }
}

class _RenderRowsSpacer extends RenderProxyBox {
  _RenderRowsSpacer(this.rows, this.dividers);

  int rows;
  int dividers;

  double _height(double rowHeight) =>
      rows * rowHeight + dividers * _kSubmenuDividerExtent;

  @override
  void performLayout() {
    child!.layout(constraints.loosen(), parentUsesSize: true);
    size = constraints.constrain(
      Size(child!.size.width, _height(child!.size.height)),
    );
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final row = child!.getDryLayout(constraints.loosen());
    return constraints.constrain(Size(row.width, _height(row.height)));
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _height(child!.getMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _height(child!.getMaxIntrinsicHeight(width));

  @override
  void paint(PaintingContext context, Offset offset) {}

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => false;

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {}
}
