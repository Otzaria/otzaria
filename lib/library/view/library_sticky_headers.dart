import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/library/view/library_branch_surface.dart';
import 'package:otzaria/library/view/library_drawer_motion.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

/// כמה כותרות נשארות דבוקות יחד לכל היותר.
const int _kMaxPinned = 3;

/// הגובה הקטן ביותר של מגירה מתחת לכותרת דבוקה: ראש וסוף מעוגלים.
const double _kMinDrawer =
    AppTokens.space2XS + 2 * AppTokens.radius + AppTokens.spaceXS;

/// גובה הצל, והמרחק שבו הוא מתחזק ונחלש.
const double _kEdge = AppShadows.scrollEdgeExtent;

/// תיקייה פתוחה בעץ; [item] הוא שורת הכותרת ו-[lastItem] סוף התוכן.
class LibraryStickyFolder {
  LibraryStickyFolder._({
    required this.item,
    required this.key,
    required this.level,
    required this.parent,
    required this.gap,
  });

  final int item;
  final Key key;
  final int level;
  final LibraryStickyFolder? parent;

  /// הרווח שבראש הפריט, מעל השורה עצמה.
  final double gap;

  late final int lastItem;

  /// מה שמתחת לסוף התיקייה באותו פריט: סופי התיקיות שמכילות אותה.
  late final double outerExtent;
}

/// מקום הכותרת ביחס לראש הרשימה. [natural] הוא מקומה בגלילה רגילה.
typedef _Placement = ({
  LibraryStickyFolder folder,
  RenderBox child,
  double natural,
  double end,
  double top,
  double height,
  double seat,
});

extension on _Placement {
  bool get isStuck => top > natural + 0.01;
  double get bottom => top + height;
}

/// סגירה של תיקייה שכותרתה דבוקה: הכותרת חוזרת לרשימה ב-[itemTop], והשורות
/// שהיו מעל התצוגה יורדות, כך שמה שרואים אינו זז.
typedef LibraryStickyFold = ({
  Key key,
  double itemTop,
  double restingTop,
  double visibleExtent,
  LibraryDrawerStart? start,
});

/// בוחר אילו כותרות של עץ הספרייה מוכנות סמוך לראש הרשימה. המיקום שלהן
/// מחושב בזמן הציור, מאותה פריסה של הרשימה, ולכן אין ביניהן פיגור.
class LibraryStickyHeaders extends ChangeNotifier {
  LibraryStickyHeaders() {
    list.itemPositions.addListener(refresh);
  }

  /// הבקר של רשימת העץ.
  final list = ListController();

  List<LibraryTreeEntry> _entries = const [];

  /// לכל פריט: התיקייה הפתוחה שהוא כותרתה, ואם אינו כותרת — זו שמכילה אותו.
  List<LibraryStickyFolder?> _folderOf = const [];
  Map<Key, LibraryStickyFolder> _byKey = const {};

  Set<Key> _near = {};
  int? _expected;

  /// כותרת שנסגרת: העותק שלה ממשיך להיות מוצג עד סוף התנועה.
  Key? held;

  double? _topHeight;
  double? _innerHeight;
  double _viewport = double.infinity;

  List<_Placement> _placements = const [];

  /// הכותרות שיש להן עותק מוכן, לפי הסדר בעץ.
  List<LibraryStickyFolder> get _folders => [
    for (final key in _near) ?_byKey[key],
  ]..sort((a, b) => a.item.compareTo(b.item));

  void setEntries(List<LibraryTreeEntry> entries) {
    _entries = entries;
    final folderOf = <LibraryStickyFolder?>[];
    final byKey = <Key, LibraryStickyFolder>{};
    final open = <LibraryStickyFolder>[];

    void closeTo(int level) {
      while (open.isNotEmpty && open.last.level >= level) {
        final folder = open.removeLast();
        final last = entries[folderOf.length - 1].row;
        final outer = last.closedBranches - (last.level - folder.level);
        folder
          ..lastItem = folderOf.length - 1
          ..outerExtent =
              math.max(0, outer) * kLibraryDrawerClosing +
              (last.isGroupEnd ? AppTokens.spaceXS : 0);
      }
    }

    for (final (item, entry) in entries.indexed) {
      final row = entry.row;
      closeTo(row.level);
      if (row.opensBranch) {
        final folder = LibraryStickyFolder._(
          item: item,
          key: entry.key,
          level: row.level,
          parent: open.lastOrNull,
          gap: row.isBranchStart ? kLibraryDrawerTop : 0,
        );
        open.add(folder);
        byKey[entry.key] = folder;
      }
      folderOf.add(open.lastOrNull);
    }
    closeTo(0);
    _folderOf = folderOf;
    _byKey = byKey;
    if (!byKey.containsKey(held)) held = null;
    if (_expected case final item?) _near.addAll(_keysAround(item));
  }

  // ── אילו כותרות מוכנות ──────────────────────────────────────────────────

  /// הרשימה עומדת לקפוץ אל [item]: הכותרות שסביבו מוכנות כבר באותו פריים.
  void expect(int item) {
    _expected = item;
    _near = {..._near, ..._keysAround(item)};
    notifyListeners();
  }

  /// היעד יכול לעמוד בכל מקום בתצוגה, ולכן נלקחות גם השורות שמעליו.
  Set<Key> _keysAround(int item) {
    if (item < 0 || item >= _entries.length) return const {};
    final rows = _viewport.isFinite
        ? (_viewport / kLibraryInnerRowHeight).ceil()
        : 24;
    return {..._keysBetween(item - rows, item + rows), _entries[item].key};
  }

  Set<Key> _keysBetween(int first, int last) {
    final from = first.clamp(0, _folderOf.length - 1);
    return {
      for (var folder = _folderOf[from]; folder != null; folder = folder.parent)
        folder.key,
      for (final folder in _folderOf.getRange(
        from,
        math.min(last + 1, _folderOf.length),
      ))
        ?folder?.key,
    };
  }

  /// מעדכן אילו כותרות קרובות לראש הרשימה, עם שורה אחת לכל צד.
  void refresh() {
    final position = list.scrollPosition;
    if (_entries.isEmpty ||
        position == null ||
        !position.hasPixels ||
        list.isLocked ||
        list.numberOfItems != _entries.length) {
      return;
    }
    int itemAt(double offset) => offset <= AppTokens.spaceXS
        ? 0
        : list.indexForScrollOffset(offset) ?? _entries.length - 1;

    final pixels = position.pixels;
    _expected = null;
    _near = _keysBetween(
      itemAt(pixels - kMinInteractiveDimension),
      itemAt(pixels + _slot(_kMaxPinned) + kMinInteractiveDimension),
    );
    notifyListeners();
  }

  // ── מידות ───────────────────────────────────────────────────────────────

  /// הגובה המזערי של שורה במגע; משמש רק עד שכותרת נמדדה.
  double minRowHeight = 0;

  double get _top =>
      _topHeight ?? math.max(minRowHeight, kLibraryTopFolderHeight);
  double get _inner =>
      _innerHeight ?? math.max(minRowHeight, kLibraryInnerRowHeight);

  void _measure(LibraryStickyFolder folder, double height) {
    if (folder.level == 0) {
      _topHeight = height;
    } else {
      _innerHeight = height;
    }
  }

  /// המקום של כותרת ברמה [level] כשכל הכותרות שמעליה דבוקות.
  double _slot(int level) => level == 0
      ? 0
      : _top + kLibraryDrawerTop + (level - 1) * (_inner + kLibraryDrawerTop);

  /// כמה כותרות נכנסות בשליש מגובה הרשימה.
  int get _pinned {
    var count = 1;
    while (count < _kMaxPinned && _slot(count) + _inner <= _viewport / 3) {
      count++;
    }
    return count;
  }

  /// הגובה שהכותרות הדבוקות מכסות מעל שורה ברמה [level].
  double insetOf(int level) =>
      _slot(level) - _slot(math.max(0, level - _pinned));

  /// תחתית הכותרת הדבוקה התחתונה.
  double get stackExtent => [
    for (final placement in _placements)
      if (placement.isStuck) placement.bottom,
  ].fold(0, math.max);

  /// הכותרת של [item] דבוקה ונראית במלואה, ולא נדחפה מעל הרשימה או מתחת
  /// לכותרת שמעליה.
  bool isStuckInView(int item) {
    var covered = 0.0;
    for (final placement in _placements) {
      if (!placement.isStuck) continue;
      if (placement.folder.item == item) return placement.top > covered - 0.5;
      covered = math.max(covered, placement.bottom);
    }
    return false;
  }

  /// גולל את [item] אל מתחת לכותרות הדבוקות ולצל שלהן, אם הם מכסים אותו.
  void uncover(int item) {
    final position = list.scrollPosition;
    if (position == null || item < 0 || item >= _entries.length) return;
    final top = list.estimateOffsetToReveal(item, 0) - position.pixels;
    final covered = insetOf(_entries[item].row.level) + _kEdge - top;
    if (covered < 0.5) return;
    expect(item);
    position.jumpTo(
      math.max(position.minScrollExtent, position.pixels - covered),
    );
  }

  // ── סגירה של כותרת דבוקה ────────────────────────────────────────────────

  /// null כשהכותרת של [item] אינה דבוקה.
  LibraryStickyFold? foldOf(int item) {
    final header = _placements.firstWhereOrNull(
      (placement) => placement.folder.item == item && placement.isStuck,
    );
    final position = list.scrollPosition;
    if (header == null || position == null) return null;
    final folder = header.folder;

    // הכותרות שדבוקות בתוך התיקייה נשארות, ומתחתן השורה הראשונה שנראית.
    final headers = <Key>{};
    var bottom = header.bottom;
    var lastHeader = item;
    for (final placement in _placements) {
      final inner = placement.folder;
      if (inner.item > item &&
          inner.item <= folder.lastItem &&
          placement.isStuck &&
          (placement.top - bottom - kLibraryDrawerTop).abs() < 0.5) {
        headers.add(inner.key);
        bottom = placement.bottom;
        lastHeader = inner.item;
      }
    }
    final offset = position.pixels + bottom;
    final first = math.max(
      lastHeader + 1,
      list.indexForScrollOffset(offset) ?? _entries.length,
    );
    return (
      key: folder.key,
      itemTop: header.top - folder.gap,
      restingTop: insetOf(folder.level) - folder.gap,
      visibleExtent: _viewport - header.bottom,
      start: first > folder.lastItem
          ? null
          : (
              headers: headers,
              first: _entries[first].key,
              cut: math.max(
                0.0,
                offset - list.estimateOffsetToReveal(first, 0),
              ),
            ),
    );
  }

  @override
  void dispose() {
    list.itemPositions.removeListener(refresh);
    list.dispose();
    super.dispose();
  }
}

/// רשימת העץ ([child]) ומעליה הכותרות הדבוקות: עותקים של שורות הרשימה,
/// שמצוירים רק כשהשורה עצמה כבר נגללה מעבר למקומם.
class LibraryStickyTree extends StatefulWidget {
  const LibraryStickyTree({
    super.key,
    required this.headers,
    required this.headerBuilder,
    required this.child,
  });

  final LibraryStickyHeaders headers;
  final Widget Function(int item) headerBuilder;
  final Widget child;

  @override
  State<LibraryStickyTree> createState() => _LibraryStickyTreeState();
}

class _LibraryStickyTreeState extends State<LibraryStickyTree> {
  List<LibraryStickyFolder> _folders = const [];

  @override
  void initState() {
    super.initState();
    widget.headers.addListener(_onHeadersChanged);
  }

  @override
  void dispose() {
    widget.headers.removeListener(_onHeadersChanged);
    super.dispose();
  }

  void _onHeadersChanged() {
    if (!listEquals(widget.headers._folders, _folders)) setState(() {});
  }

  bool _onScroll(ScrollUpdateNotification notification) {
    if (notification.depth == 0) widget.headers.refresh();
    return false;
  }

  @override
  Widget build(BuildContext context) {
    _folders = widget.headers._folders;
    return _StickyLayout(
      headers: widget.headers,
      folders: _folders,
      style: libraryBranchStyleOf(context),
      scheme: Theme.of(context).colorScheme,
      children: [
        NotificationListener<ScrollUpdateNotification>(
          onNotification: _onScroll,
          child: widget.child,
        ),
        for (final folder in _folders)
          RepaintBoundary(
            key: folder.key,
            // השורה שברשימה היא שמקבלת Tab.
            child: ExcludeFocus(child: widget.headerBuilder(folder.item)),
          ),
      ],
    );
  }
}

class _StickyLayout extends MultiChildRenderObjectWidget {
  const _StickyLayout({
    required this.headers,
    required this.folders,
    required this.style,
    required this.scheme,
    required super.children,
  });

  final LibraryStickyHeaders headers;
  final List<LibraryStickyFolder> folders;
  final LibraryBranchStyle style;
  final ColorScheme scheme;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderStickyLayout(headers, folders, style, scheme);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderStickyLayout renderObject,
  ) {
    renderObject
      ..folders = folders
      ..style = style
      ..scheme = scheme
      ..markNeedsLayout();
  }
}

class _StickyParentData extends ContainerBoxParentData<RenderBox> {}

/// הילד הראשון הוא הרשימה, והשאר הם העותקים של [folders] לפי הסדר.
class _RenderStickyLayout extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _StickyParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _StickyParentData> {
  _RenderStickyLayout(this.headers, this.folders, this.style, this.scheme);

  final LibraryStickyHeaders headers;
  List<LibraryStickyFolder> folders;
  LibraryBranchStyle style;
  ColorScheme scheme;

  static const double _padding = AppTokens.spaceMD;

  /// הבקר של הרשימה מודיע גם על תיקון מיקום בזמן הפריסה, שאין לו אירוע גלילה.
  late final _repaint = Listenable.merge([headers, headers.list]);

  double _rootSeat = 0;

  @override
  bool get isRepaintBoundary => true;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _StickyParentData) {
      child.parentData = _StickyParentData();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _repaint.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _repaint.removeListener(markNeedsPaint);
    headers._placements = const [];
    super.detach();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    headers._viewport = size.height;
    final list = firstChild!..layout(BoxConstraints.tight(size));
    final width = BoxConstraints.tightFor(
      width: math.max(0, size.width - 2 * _padding),
    );
    var child = childAfter(list);
    for (final folder in folders) {
      child!.layout(width, parentUsesSize: true);
      headers._measure(folder, child.size.height);
      child = childAfter(child);
    }
  }

  /// מחשב את המקום של כל כותרת מהפריסה הנוכחית של הרשימה.
  List<_Placement> _place() {
    final list = headers.list;
    final position = list.scrollPosition;
    _rootSeat = 0;
    if (position == null ||
        !position.hasPixels ||
        list.numberOfItems != headers._entries.length) {
      return const [];
    }
    double topOf(int item) =>
        list.estimateOffsetToReveal(item, 0) - position.pixels;

    final measured = <(LibraryStickyFolder, RenderBox, double, double)>[];
    var child = childAfter(firstChild!);
    for (final folder in folders) {
      final last = folder.lastItem;
      measured.add((
        folder,
        child!,
        topOf(folder.item) + folder.gap,
        topOf(last) + list.extentForIndex(last).$1 - folder.outerExtent,
      ));
      child = childAfter(child);
    }

    // כשיש יותר רמות ממה שנכנס, הפנימית שעולה דוחפת את החיצונית החוצה.
    final pinned = headers._pinned;
    final pushes = <int, double>{};
    for (final (folder, _, natural, end) in measured) {
      final level = folder.level;
      if (level < pinned) continue;
      final previous = headers._slot(level - pinned);
      final step = headers._slot(level - pinned + 1) - previous;
      final seat = headers._slot(level) - previous;
      pushes[level] =
          (pushes[level] ?? 0) +
          (seat - natural).clamp(0.0, step) -
          (seat - end).clamp(0.0, step);
    }
    var shift = 0.0;
    pushes.forEach((level, push) {
      if (push > 0) {
        shift = math.max(shift, headers._slot(level - pinned) + push);
      }
    });

    final seats = <LibraryStickyFolder?, double>{};
    final tops = <double>[];
    for (final (folder, child, natural, end) in measured) {
      final slot = headers._slot(folder.level) - shift;
      // כותרת שנסגרת כבר הוחזרה לרשימה במקום שבו נראתה.
      final top = folder.key == headers.held
          ? natural
          : math.max(
              natural,
              math.min(slot, end - _kMinDrawer - child.size.height),
            );
      tops.add(top);
      final seat = 1 - ((top - slot).abs() / _kEdge).clamp(0.0, 1.0);
      seats[folder.parent] = math.max(seats[folder.parent] ?? 0, seat);
    }
    _rootSeat = seats[null] ?? 0;
    return [
      for (final (index, (folder, child, natural, end)) in measured.indexed)
        (
          folder: folder,
          child: child,
          natural: natural,
          end: end,
          top: tops[index],
          height: child.size.height,
          seat: seats[folder] ?? 0,
        ),
    ]..sort((a, b) => a.folder.level.compareTo(b.folder.level));
  }

  bool _isShown(_Placement placement) =>
      (placement.isStuck || placement.folder.key == headers.held) &&
      placement.bottom > 0;

  @override
  void paint(PaintingContext context, Offset offset) {
    final placements = headers._placements = _place();
    for (final placement in placements) {
      (placement.child.parentData! as _StickyParentData).offset = Offset(
        _padding,
        placement.top,
      );
    }
    context.paintChild(firstChild!, offset);
    context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      _paintHeaders,
    );
  }

  void _paintHeaders(PaintingContext context, Offset offset) {
    final pixels = headers.list.scrollPosition?.pixels ?? 0;
    _paintEdge(
      context.canvas,
      Rect.fromLTWH(offset.dx, offset.dy, size.width, _kEdge),
      style.sunken,
      (pixels / _kEdge).clamp(0.0, 1.0) * (1 - _rootSeat),
    );
    // ההורה מצויר אחרי הילד: כותרת שנדחפת החוצה נחתכת מתחתיו.
    for (final placement in headers._placements.reversed) {
      if (!_isShown(placement)) continue;
      final origin = offset + Offset(_padding, placement.top);
      if (placement.folder.level == 0) {
        // מאחורי הפינות המעוגלות של הכרטיס.
        context.canvas.drawRect(
          origin & placement.child.size,
          Paint()..color = style.sunken,
        );
      }
      context.paintChild(placement.child, origin);
      if (placement.isStuck) {
        _paintDrawerTop(
          context.canvas,
          origin + Offset(0, placement.height),
          placement,
        );
      }
    }
  }

  /// ראש המגירה נשאר צמוד לכותרת, והשורות נכנסות מתחתיו.
  void _paintDrawerTop(Canvas canvas, Offset origin, _Placement placement) {
    const reach = 2 * _kEdge;
    final extent = placement.end - placement.bottom;
    final level = placement.folder.level + 1;
    final drawer = Size(placement.child.size.width, math.min(extent, reach));
    final painter = LibraryBranchPainter(
      style: style,
      level: level,
      isGroupStart: false,
      isGroupEnd: false,
      isBranchStart: true,
      closedBranches: extent <= reach ? 1 : 0,
    );
    final interior = painter.drawerInterior(drawer);
    if (interior == null) return;

    canvas
      ..save()
      ..translate(origin.dx, origin.dy)
      ..save()
      ..clipRRect(interior);
    _paintEdge(
      canvas,
      Rect.fromLTWH(interior.left, interior.top, interior.width, _kEdge),
      level.isOdd ? style.sunken : style.card,
      ((placement.top - placement.natural) / _kEdge).clamp(0.0, 1.0) *
          (1 - placement.seat) *
          ((extent - AppTokens.radius) / _kEdge).clamp(0.0, 1.0),
    );
    final band = Rect.fromLTWH(
      0,
      0,
      drawer.width,
      AppTokens.space2XS + AppTokens.radius,
    );
    canvas
      ..restore()
      ..clipRect(band, doAntiAlias: false)
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          // רחב מהרצועה: שפה מוחלקת בדיוק בגבולה הייתה מותירה סדק.
          ..addRect(band.inflate(AppTokens.radius))
          ..addRRect(interior),
      );
    painter.paint(canvas, drawer);
    canvas.restore();
  }

  void _paintEdge(Canvas canvas, Rect rect, Color surface, double strength) =>
      AppShadows.paintScrollEdge(
        canvas,
        rect,
        scheme: scheme,
        surface: surface,
        strength: strength,
      );

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final list = firstChild!;
    for (final placement in headers._placements) {
      if (!_isShown(placement)) continue;
      final isHit = result.addWithPaintOffset(
        offset: Offset(_padding, placement.top),
        position: position,
        hitTest: (result, position) =>
            placement.child.hitTest(result, position: position),
      );
      // ראש המגירה שמתחת לכותרת מצויר מעל השורות, ולכן גם הוא חוסם.
      final isDrawerTop =
          placement.isStuck &&
          position.dy >= placement.bottom &&
          position.dy < placement.bottom + kLibraryDrawerTop;
      if (!isHit && !isDrawerTop) continue;
      // בשוליים של הרשימה אין שורות: כך הגלגלת והגרירה מגיעות לגלילה שלה,
      // והשורה שמתחת לכותרת אינה מקבלת כלום.
      result.addWithPaintOffset(
        offset: Offset(position.dx - _padding / 2, 0),
        position: position,
        hitTest: (result, position) => list.hitTest(result, position: position),
      );
      return true;
    }
    return list.hitTest(result, position: position);
  }

  /// לקורא מסך קיימות רק השורות שברשימה.
  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) =>
      visitor(firstChild!);
}
