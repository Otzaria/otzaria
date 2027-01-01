/// גלילה ומיקום של הקורא בשורות מקור; מחוץ לתצוגה (bloc, טאבים, ניווט,
/// תוספים) אין אינדקסי פריטים — רק [LineScrollController].
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import 'package:otzaria/book_common/models/reading_history_stacks.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:otzaria/text_book/utils/reading_segment_navigation.dart';
import 'package:otzaria/text_book/utils/reading_segments.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_render.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/widgets/lists/jump_aware_item_scroll_controller.dart';
import 'package:otzaria/widgets/lists/scroll_position_reanchor.dart';

export 'package:otzaria/text_book/utils/reading_position.dart';

/// ניווט של קורא חיצוני (תוסף שמחליף את תצוגת הטקסט) — שורת מקור בלבד.
/// היעד המלא (שבר בשורה, [ReadingAnchor.viewHint]) כבר פורסם ב-[LineScrollController.position].
typedef ExternalLineNavigator = Future<void> Function(int line);

/// היעדים הקרובים בהיסטוריית הניווט של הקורא.
typedef ReadingHistoryEnds = ({ReadingAnchor? back, ReadingAnchor? forward});

/// צילום של מיקומי החזרה, מהקרוב לרחוק. כל הופעה נשמרת בנפרד.
/// [LineScrollController.goBackTo] מקבל רק צילום שעדיין שייך להיסטוריה החיה.
@immutable
class ReadingBackHistory {
  ReadingBackHistory._(
    this._owner,
    this._revision,
    Iterable<ReadingAnchor> anchors,
  ) : anchors = List<ReadingAnchor>.unmodifiable(anchors);

  final Object _owner;
  final int _revision;
  final List<ReadingAnchor> anchors;
}

/// מה שהתצוגה המחוברת מספקת: הפריסה מול התוכן הנוכחי, וגובה התצוגה.
class ReadingViewportBinding {
  const ReadingViewportBinding({
    required this.segments,
    required this.viewportExtent,
  });

  final ReadingSegments? Function() segments;
  final double Function() viewportExtent;
}

class _Target {
  _Target({
    required this.line,
    this.alignment = kReadingAnchorAlignment,
    double intraLineFraction = 0,
    this._resolveFraction,
    this.duration = Duration.zero,
    this.curve = Curves.ease,
    this.waitForAttach = false,
    this.viewHint,
  }) : _fraction = intraLineFraction;

  _Target.anchor(ReadingAnchor anchor)
    : this(
        line: anchor.line,
        alignment: anchor.alignment,
        intraLineFraction: anchor.intraLineFraction,
        viewHint: anchor.viewHint,
      );

  // יעד שמור נתחם לאורך הספר כשהתצוגה מחוברת.
  int line;
  final double alignment;
  final String? viewHint;
  double _fraction;
  double? Function(int line)? _resolveFraction;

  double get intraLineFraction {
    final resolved = _resolveFraction?.call(line);
    if (resolved != null) {
      _fraction = resolved;
      _resolveFraction = null;
    }
    return _fraction;
  }

  final Duration duration;
  final Curve curve;
  bool waitForAttach;

  _Target get instant => _Target(
    line: line,
    alignment: alignment,
    intraLineFraction: intraLineFraction,
    resolveFraction: _resolveFraction,
    viewHint: viewHint,
  );

  ReadingAnchor get anchor => ReadingAnchor(
    line: line,
    intraLineFraction: intraLineFraction,
    alignment: alignment,
    viewHint: viewHint,
  );
}

class LineScrollController {
  /// [historyEntryOf] — הכותרת של מקום (ובטור גם הסעיף, #7848); מקום חדש
  /// באותה כותרת כמו המקום האחרון בהיסטוריה מחליף אותו במקום להוסיף שורה.
  LineScrollController({
    ReadingAnchor? initialAnchor,
    this._historyEntryOf,
  }) {
    if (initialAnchor != null) {
      _pending = _Target.anchor(initialAnchor);
      _position.value = ReadingPosition.target(
        initialAnchor.line,
        intraLineFraction: initialAnchor.intraLineFraction,
        viewHint: initialAnchor.viewHint,
      );
    }
    positionsListener.itemPositions.addListener(_onItemPositions);
  }

  /// לשימוש הרשימה, פס הגלילה, [ScrollPositionReanchor] ו-ProgressiveScroll בלבד.
  @internal
  final JumpAwareItemScrollController itemController =
      JumpAwareItemScrollController();
  @internal
  final ItemPositionsListener positionsListener =
      ItemPositionsListener.create();
  @internal
  final ScrollOffsetController offsetController = ScrollOffsetController();

  /// פריטי הרשימה הבנויים — מיקום שורה בפסקה נמדד מהם ולא מוערך.
  @internal
  final ReaderItemBoxes itemBoxes = ReaderItemBoxes();

  final ValueNotifier<ReadingPosition?> _position = ValueNotifier(null);
  final ValueNotifier<int> _navigationEpoch = ValueNotifier(0);
  final ValueNotifier<ReadingHistoryEnds> _history = ValueNotifier((
    back: null,
    forward: null,
  ));
  final Object? Function(ReadingAnchor anchor)? _historyEntryOf;
  final List<ReadingAnchor> _backAnchors = [];
  final List<ReadingAnchor> _forwardAnchors = [];
  final Object _historyOwner = Object();
  int _historyRevision = 0;

  /// המיקום הנוכחי, או יעד הניווט מרגע שהתחיל ועד שנחת.
  ValueListenable<ReadingPosition?> get position => _position;

  /// משתנה בתחילת ניווט מפורש, לפני פרסום היעד; תיקוני פריסה אינם ניווט.
  ValueListenable<int> get navigationEpoch => _navigationEpoch;

  /// היעד של [goBack] ושל [goForward], או null כשאין לאן.
  ValueListenable<ReadingHistoryEnds> get history => _history;

  /// זהות הכותרת והסעיף של מקום, כשאפשר לזהות אותם בתוכן העניינים.
  Object? historyEntryFor(ReadingAnchor anchor) =>
      _historyEntryOf?.call(anchor);

  /// צילום לתפריט שנפתח כעת; ערכים זהים במיקומים שונים אינם מאוחדים.
  ReadingBackHistory get backHistory => ReadingBackHistory._(
    _historyOwner,
    _historyRevision,
    _backAnchors.reversed,
  );

  void _publishHistory() {
    _historyRevision++;
    _history.value = (
      back: _backAnchors.lastOrNull,
      forward: _forwardAnchors.lastOrNull,
    );
  }

  static void _push(List<ReadingAnchor> stack, ReadingAnchor anchor) {
    if (stack.lastOrNull == anchor) return;
    stack.add(anchor);
    if (stack.length > 50) stack.removeAt(0);
  }

  void _rememberPosition({
    ReadingAnchor? destination,
    bool keepForward = false,
  }) {
    if (_historyPaused) return;
    final anchor = captureAnchor();
    if (anchor == null || anchor == destination) return;
    final last = _backAnchors.lastOrNull;
    final entry = last == null ? null : _historyEntryOf?.call(anchor);
    if (entry != null && entry == _historyEntryOf!(last!)) {
      _backAnchors.last = anchor;
    } else {
      _push(_backAnchors, anchor);
    }
    if (!keepForward) _forwardAnchors.clear();
    _publishHistory();
  }

  /// נקודת חזרה אחת בתחילת גרירת פס גלילה, לחיצה על המסילה או גלילה במקלדת.
  /// זו גלילה ולא קפיצה, ולכן מסלול הקדימה נשמר כמו בגלגלת (issue #7279).
  void beginUserNavigation() {
    _rememberPosition(keepForward: true);
    _navigationEpoch.value++;
    _cancelRun();
  }

  bool _historyPaused = false;

  /// מריץ את [navigate] בלי נקודות חזרה, כשהניווט עובר דרך notifier ואין
  /// דרך להעביר ל-[scrollToLine] את rememberPosition.
  void withoutHistory(VoidCallback navigate) {
    _historyPaused = true;
    try {
      navigate();
    } finally {
      _historyPaused = false;
    }
  }

  /// היסטוריית הניווט לשמירה; null כשריקה.
  Map<String, Object>? historyToJson() => encodeReadingHistory(
    back: _backAnchors,
    forward: _forwardAnchors,
    at: captureAnchor,
    encode: (anchor) => anchor.toJson(),
  );

  /// ראו [decodeReadingHistory].
  void restoreHistory(Object? json, {bool asNewJump = false}) {
    final stacks = decodeReadingHistory(
      json,
      ReadingAnchor.tryFromJson,
      asNewJump: asNewJump,
    );
    if (stacks == null) return;
    _backAnchors
      ..clear()
      ..addAll(stacks.back);
    _forwardAnchors
      ..clear()
      ..addAll(stacks.forward);
    _publishHistory();
  }

  Future<void> goBack() => _travel(_backAnchors, _forwardAnchors);

  Future<void> goForward() => _travel(_forwardAnchors, _backAnchors);

  /// חוזר להופעה [index] בצילום, כמו חזרות עוקבות אך בניווט אחד.
  /// צילום מטאב אחר או מלפני שינוי בהיסטוריה לא מפעיל ניווט.
  Future<void> goBackTo(ReadingBackHistory snapshot, int index) {
    if (_disposed ||
        !identical(snapshot._owner, _historyOwner) ||
        snapshot._revision != _historyRevision ||
        index < 0 ||
        index >= snapshot.anchors.length) {
      return Future<void>.value();
    }

    final target = snapshot.anchors[index];
    var current = captureAnchor();
    for (var remaining = index + 1; remaining > 0; remaining--) {
      final next = _backAnchors.removeLast();
      if (current != null && current != next) _push(_forwardAnchors, current);
      current = next;
    }
    _publishHistory();
    return _navigate(_Target.anchor(target));
  }

  /// עובר ליעד האחרון ב-[from] ושומר את המיקום הנוכחי ב-[to], לחזרה בכיוון ההפוך.
  Future<void> _travel(List<ReadingAnchor> from, List<ReadingAnchor> to) {
    if (from.isEmpty) return Future<void>.value();
    final current = captureAnchor();
    final target = from.removeLast();
    if (current != null && current != target) _push(to, current);
    _publishHistory();
    return _navigate(_Target.anchor(target));
  }

  ReadingViewportBinding? _binding;
  ExternalLineNavigator? _external;
  _Target? _pending;
  _Target? _activeTarget;

  /// יעד שנחת על פריט שטרם נטען: ממתינים לטעינתו ומדייקים שוב.
  _Target? _awaitingLoad;
  int _token = 0;
  int _navigating = 0;
  ReadingSegments? _measuredSegments;

  /// העוגן מהמדידה האחרונה — נשמר כמספר שורה, כי הפריסה עשויה להשתנות אחריה.
  ReadingAnchor? _measuredAnchor;

  /// היעד שהניווט האחרון נחת בו. נשאר המיקום גם במדידות שאחרי הנחיתה (שינוי
  /// גובה של פריט, מפרשים שנפתחים מתחתיו) כל עוד הוא במקום שבו נחת (#7261).
  _Target? _landed;
  bool _userScrollActive = false;
  bool _disposed = false;

  bool get isAttached => _external != null || _nativeReady;

  bool get hasPendingTarget => _pending != null;

  bool get isNavigating => _navigating > 0;

  ReadingSegments? get _segments => _binding?.segments();

  bool get _nativeReady =>
      _binding != null &&
      itemController.isAttached &&
      (_segments?.isNotEmpty ?? false);

  ExternalLineNavigator? get externalNavigator => _external;

  set externalNavigator(ExternalLineNavigator? navigator) {
    _external = navigator;
    if (navigator != null) _forgetMeasured();
    final pending = _pending;
    if (navigator != null && pending != null) {
      _pending = null;
      _activeTarget = pending;
      unawaited(
        navigator(pending.line).whenComplete(() {
          if (identical(_activeTarget, pending)) _activeTarget = null;
        }),
      );
    }
  }

  void addBeforeJumpListener(VoidCallback listener) =>
      itemController.addBeforeJumpListener(listener);

  void removeBeforeJumpListener(VoidCallback listener) =>
      itemController.removeBeforeJumpListener(listener);

  /// מחבר תצוגה. תצוגה שמתחלפת חוזרת לעוגן האחרון, אלא אם ממתין ניווט.
  void attach(ReadingViewportBinding binding) {
    _binding = binding;
    final pending = _pending;
    if (pending != null) {
      pending.waitForAttach = false;
    } else if (_measuredSegments != null) {
      final anchor = _measuredAnchor;
      if (anchor != null) _pending = _Target.anchor(anchor);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _flushPending());
  }

  void detach(ReadingViewportBinding binding) {
    if (identical(_binding, binding)) _binding = null;
  }

  /// גלילה לשורת המקור [line]. בלי תצוגה מחוברת היעד נשמר ומבוצע בחיבור.
  /// [rememberPosition] false — תנועה שאינה ניווט (החזקת מקש, סנכרון), בלי
  /// נקודת חזרה. [resolveFraction] מחזיר null כל עוד שורת היעד אינה טעונה.
  /// כשהמערכת מבקשת להפחית אנימציות הגלילה קופצת ליעד (DD-21).
  Future<void> scrollToLine(
    int line, {
    double alignment = kReadingAnchorAlignment,
    double intraLineFraction = 0,
    double? Function(int line)? resolveFraction,
    Duration duration = const Duration(milliseconds: 250),
    Curve curve = Curves.ease,
    bool rememberPosition = true,
    String? viewHint,
  }) {
    final segments = _segments;
    final target = _Target(
      line: segments == null || segments.isEmpty
          ? (line < 0 ? 0 : line)
          : line.clamp(0, segments.layout.lineCount - 1).toInt(),
      alignment: alignment,
      intraLineFraction: intraLineFraction,
      resolveFraction: resolveFraction,
      duration: duration,
      curve: curve,
      viewHint: viewHint,
    );
    if (rememberPosition) _rememberPosition(destination: target.anchor);
    return _navigate(target);
  }

  Future<void> _navigate(_Target target) {
    _navigationEpoch.value++;
    _activeTarget = target;
    _landed = null;
    _awaitingLoad = null;
    _publish(
      ReadingPosition.target(
        target.line,
        intraLineFraction: target.intraLineFraction,
        viewHint: target.viewHint,
      ),
    );
    final external = _external;
    if (external != null) {
      _forgetMeasured();
      _pending = null;
      _token++;
      itemController.notifyBeforeJump();
      return external(target.line).whenComplete(() {
        if (identical(_activeTarget, target)) _activeTarget = null;
      });
    }
    if (!_nativeReady) {
      _token++;
      _pending = target;
      return Future.value();
    }
    _pending = null;
    return _run(target);
  }

  Future<void> jumpToLine(
    int line, {
    double alignment = kReadingAnchorAlignment,
    double intraLineFraction = 0,
  }) => scrollToLine(
    line,
    alignment: alignment,
    intraLineFraction: intraLineFraction,
    duration: Duration.zero,
  );

  /// היעד יבוצע רק בתצוגה הבאה שתתחבר — למשל ביציאה מצורת הדף.
  void scrollToLineOnNextAttach(
    int line, {
    double intraLineFraction = 0,
    String? viewHint,
  }) {
    final target = _Target(
      line: line,
      intraLineFraction: intraLineFraction,
      viewHint: viewHint,
      waitForAttach: true,
    );
    _rememberPosition(destination: target.anchor);
    _navigationEpoch.value++;
    _awaitingLoad = null;
    _token++;
    _publish(
      ReadingPosition.target(
        line,
        intraLineFraction: intraLineFraction,
        viewHint: viewHint,
      ),
    );
    _pending = target;
  }

  /// הרשימה נבנית כשהיא פתוחה ב-[anchor] (פתיחת טאב במקום מסוים): המקום הזה
  /// הוא יעד שנחת, כמו אחרי ניווט.
  void openedAt(ReadingAnchor anchor) {
    if (_pending != null || _activeTarget != null || _landed != null) return;
    _landed = _Target.anchor(anchor);
  }

  /// מיקום שדווח מקורא חיצוני; [viewHint] נשמר בעוגן (ראו [ReadingAnchor.viewHint]).
  void reportExternalLine(
    int line, {
    List<int>? visibleLines,
    String? viewHint,
  }) {
    if (line < 0) return;
    _activeTarget = null;
    _forgetMeasured();
    _publish(
      ReadingPosition(
        topLine: line,
        visibleLines: visibleLines ?? [line],
        viewHint: viewHint,
      ),
    );
  }

  /// המדידה האחרונה של הרשימה אינה המיקום עוד; בלי זה חיבור מחדש היה חוזר אליה.
  void _forgetMeasured() {
    _measuredSegments = null;
    _measuredAnchor = null;
    _landed = null;
  }

  /// לעטיפת רשימת הקורא: מבחין בין גלילת משתמש לבין ניווט ושינויי גובה.
  Widget trackUserScroll(Widget list) => Listener(
    onPointerDown: (_) => _cancelPendingForUserInput(),
    onPointerSignal: (_) => _cancelPendingForUserInput(),
    child: NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: list,
    ),
  );

  void _cancelPendingForUserInput() {
    if (_navigating > 0 || _pending != null || _awaitingLoad != null) {
      _cancelRun();
    }
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      // גרירה של המשתמש מבטלת ניווט שבדרך, אחרת הדיוק היה מחזיר אליו.
      if (notification.dragDetails != null && _navigating > 0) _cancelRun();
      _userScrollActive = _navigating == 0 || notification.dragDetails != null;
    } else if (notification is ScrollEndNotification) {
      _userScrollActive = false;
    } else if (notification is ScrollUpdateNotification && _navigating == 0) {
      // רק גלילה של המשתמש מוותרת על דיוק ממתין; שינוי גובה אינו גולל.
      _awaitingLoad = null;
      if ((notification.scrollDelta ?? 0) != 0) _landed = null;
    }
    return false;
  }

  void _cancelRun() {
    _token++;
    _pending = null;
    _awaitingLoad = null;
    _activeTarget = null;
    itemController.listController?.cancelPositioning();
    if (_navigating == 0 && !_disposed && _external == null && _nativeReady) {
      _measure();
    }
  }

  /// הנקודה שעל קו העוגן עכשיו.
  ReadingAnchor? captureAnchor() {
    final target = _pending ?? _activeTarget ?? _awaitingLoad;
    if (target != null) return target.anchor;
    final segments = _segments;
    if (segments == null || _external != null) {
      if (_external == null && _measuredAnchor != null) return _measuredAnchor;
      final current = _position.value;
      return current == null
          ? null
          : ReadingAnchor(
              line: current.topLine,
              intraLineFraction: current.intraLineFraction,
              viewHint: current.viewHint,
            );
    }
    final measuredSegments = _measuredSegments;
    if (_measuredAnchor != null &&
        measuredSegments != null &&
        !measuredSegments.layout.hasSameStructure(segments.layout)) {
      return _measuredAnchor;
    }
    final measured = readingAnchorFromItems(
      segments,
      positionsListener.itemPositions.value,
      measure: itemBoxes.lineExtent,
    );
    // היעד שנחת עדיין במקומו ושורה אחרת על קו 5%: העוגן של היעד (#7961).
    final landed = _landed;
    if (landed != null &&
        measured?.line != landed.line &&
        _position.value?.topLine == landed.line &&
        _holds(segments, landed)) {
      return landed.anchor;
    }
    return measured;
  }

  /// ממיר את סבילות הסיווג סביב קו העוגן לשבר מגובה שורת מקור.
  double anchorFractionTolerance(int line) {
    final segments = _segments;
    if (segments == null || segments.isEmpty || _external != null) return 0;
    final item = segments.layout.itemForLine(line);
    final position = positionsListener.itemPositions.value
        .where((position) => position.index == item)
        .firstOrNull;
    if (position == null) return 0;
    final edges = lineEdgesInViewport(
      segments,
      line,
      position,
      measure: itemBoxes.lineExtent,
    );
    final height = edges.trailing - edges.leading;
    return height > 0 ? kReadingAnchorRemnantTolerance / height : 0;
  }

  /// שורת המקור שחוצה את הקו שבגובה [fraction] מהתצוגה; null בלי תצוגה מדודה.
  int? lineCrossingViewport(double fraction) {
    final segments = _segments;
    if (segments == null || segments.isEmpty || _external != null) return null;
    return lineCrossingViewportFraction(
      segments,
      positionsListener.itemPositions.value,
      fraction,
      measure: itemBoxes.lineExtent,
    );
  }

  /// השורה שחוצה את הקו שבגובה [fraction] והחלק שלה שכבר עבר אותו; null
  /// בלי תצוגה מדודה.
  ({int line, double intraLineFraction})? pointCrossingViewport(
    double fraction,
  ) {
    final segments = _segments;
    if (segments == null || segments.isEmpty || _external != null) return null;
    return pointCrossingViewportFraction(
      segments,
      positionsListener.itemPositions.value,
      fraction,
      measure: itemBoxes.lineExtent,
    );
  }

  /// לפני שינוי רוחב: אחרי הפריסה מחזיר את השורה המדויקת לקו העוגן.
  void keepViewAcrossRelayout() {
    if (!_nativeReady ||
        _navigating > 0 ||
        _pending != null ||
        _awaitingLoad != null) {
      return;
    }
    final anchor = captureAnchor();
    if (anchor == null) return;
    unawaited(_run(_Target.anchor(anchor)));
  }

  void _publish(ReadingPosition position) {
    if (_disposed || _position.value == position) return;
    _position.value = position;
  }

  void _flushPending() {
    final pending = _pending;
    if (_disposed || pending == null || pending.waitForAttach) return;
    if (!_nativeReady) return;
    _pending = null;
    unawaited(_run(pending));
  }

  Future<void> _run(_Target target) async {
    final segments = _segments;
    if (segments == null || segments.isEmpty) return;
    target.line = target.line.clamp(0, segments.layout.lineCount - 1);
    final token = ++_token;
    _navigating++;
    _activeTarget = target;
    final fraction = target.intraLineFraction;
    try {
      await scrollToSourceLine(
        scrollController: itemController,
        positionsListener: positionsListener,
        segments: segments,
        latestSegments: () => _segments ?? segments,
        lineIndex: target.line,
        alignment: target.alignment,
        intraLineFraction: fraction,
        duration: AppMotion.controller(target.duration),
        curve: target.curve,
        isCurrent: () => token == _token && !_disposed,
        measure: itemBoxes.lineExtent,
      );
    } finally {
      _navigating--;
      if (identical(_activeTarget, target)) _activeTarget = null;
    }
    if (token != _token || _disposed) {
      // ניווט שהמשתמש קטע: המיקום הוא מה שעל המסך עכשיו.
      if (_navigating == 0 && _pending == null && _external == null) {
        _measure();
      }
      return;
    }
    final landed = _segments;
    if (landed != null && landed.isNotEmpty) {
      final item = landed.layout.itemForLine(target.line);
      if (target.line >= landed.layout.lineCount ||
          item != segments.layout.itemForLine(target.line) ||
          target.intraLineFraction != fraction) {
        if (!_nativeReady) {
          _pending = target.instant;
          return;
        }
        return _run(target.instant);
      }
      if (!landed[item].isLoaded) {
        _awaitingLoad = target.instant;
        return;
      }
    }
    _landed = target;
    _measure();
  }

  /// מיקום הפריט של [target], או null כשאינו בתצוגה או בגובה אפס: שורה שאינה
  /// מצוירת (קטע שמוסתר במהדורה, #7861) אינה המיקום, גם כשהקצה שלה על קו
  /// העוגן.
  ItemPosition? _paintedPositionOf(ReadingSegments segments, _Target target) {
    final position = _positionOf(segments.layout.itemForLine(target.line));
    return position != null &&
            position.itemTrailingEdge > position.itemLeadingEdge
        ? position
        : null;
  }

  ItemPosition? _positionOf(int item) => positionsListener.itemPositions.value
      .where((p) => p.index == item)
      .firstOrNull;

  void _onItemPositions() {
    if (_disposed || _external != null) return;
    final segments = _segments;
    if (segments == null || segments.isEmpty) return;
    final previousSegments = _measuredSegments;

    final pending = _pending;
    if (pending != null && !pending.waitForAttach) {
      _flushPending();
      return;
    }
    if (_navigating > 0) return;

    final awaiting = _awaitingLoad;
    if (awaiting != null) {
      _onPositionsWhileAwaitingLoad(awaiting, segments);
      return;
    }

    if (!_userScrollActive &&
        previousSegments != null &&
        !identical(previousSegments, segments)) {
      final anchor = _measuredAnchor;
      if (anchor != null &&
          _relayoutMovesAnchor(previousSegments, segments, anchor)) {
        // לא מודדים: המיקום שנמדד לפני השינוי הוא שנשמר.
        _measuredSegments = segments;
        unawaited(_run(_Target.anchor(anchor)));
        return;
      }
    }
    _measure();
  }

  /// פריסה חדשה (החלפת מצב רציף), או טעינה של שורה עד העוגן שהזיזה אותו.
  /// טעינה מתחת לעוגן אינה מזיזה אותו, ולכן גלילה שוטפת אינה נקטעת.
  bool _relayoutMovesAnchor(
    ReadingSegments before,
    ReadingSegments after,
    ReadingAnchor anchor,
  ) {
    if (!before.layout.hasSameStructure(after.layout)) return true;
    if (!_loadedChangedUpTo(before, after, anchor.line)) return false;
    final item = after.layout.itemForLine(anchor.line);
    final itemPosition = _positionOf(item);
    // העוגן מחוץ לתצוגה: המשתמש כבר במקום אחר (למשל קפיצה בפס הגלילה).
    if (itemPosition == null) return false;
    final extent = _binding?.viewportExtent() ?? 0;
    if (extent <= 0) return true;
    final edges = lineEdgesInViewport(
      after,
      anchor.line,
      itemPosition,
      measure: itemBoxes.lineExtent,
    );
    final edge =
        edges.leading +
        anchor.intraLineFraction * (edges.trailing - edges.leading);
    return ((edge - anchor.alignment) * extent).abs() > 0.5;
  }

  static bool _loadedChangedUpTo(
    ReadingSegments before,
    ReadingSegments after,
    int line,
  ) {
    final changes = after.changedLinesSince(before);
    if (changes != null) return changes.any((range) => range.first <= line);
    final a = before.loadedLineFlags;
    final b = after.loadedLineFlags;
    if (identical(a, b)) return false;
    bool loaded(List<bool>? flags, int i) =>
        flags == null || (i < flags.length && flags[i]);
    for (var i = 0; i <= line; i++) {
      if (loaded(a, i) != loaded(b, i)) return true;
    }
    return false;
  }

  void _onPositionsWhileAwaitingLoad(
    _Target awaiting,
    ReadingSegments segments,
  ) {
    final item = segments.layout.itemForLine(awaiting.line);
    if (segments[item].isLoaded) {
      _awaitingLoad = null;
      _measuredSegments = segments;
      unawaited(_run(awaiting));
      return;
    }
    _measuredSegments = segments;
  }

  /// [_landed] — יעד שהניווט נחת בו הוא המיקום, גם כשנעצר מעל קו העוגן (ראש
  /// הספר, שורה קצרה שיושרה ל-0), מתחתיו (סוף הספר) או חולק שורת תצוגה עם
  /// שורות קודמות.
  void _measure() {
    final landed = _landed;
    final segments = _segments;
    if (segments == null || segments.isEmpty) return;
    final positions = positionsListener.itemPositions.value.toList();
    _measuredSegments = segments;
    var position = readingPositionFromItems(
      segments,
      positions,
      measure: itemBoxes.lineExtent,
    );
    if (position == null) {
      _measuredAnchor = null;
      return;
    }
    ReadingAnchor? landedAnchor;
    if (landed != null &&
        position.topLine != landed.line &&
        (_restsAt(segments, landed) ||
            position.topLine < landed.line && _holds(segments, landed))) {
      landedAnchor = landed.anchor;
      position = ReadingPosition(
        topLine: landed.line,
        intraLineFraction: landed.intraLineFraction,
        visibleLines: List<int>.unmodifiable({
          landed.line,
          ...position.visibleLines.where((line) => line > landed.line),
        }),
        windowFirstLine: position.windowFirstLine,
        windowLastLine: position.windowLastLine,
      );
    }
    _measuredAnchor =
        landedAnchor ??
        readingAnchorAt(
          segments,
          positions,
          position,
          measure: itemBoxes.lineExtent,
        );
    _publish(position);
  }

  bool _restsAtOrAbove(ReadingSegments segments, _Target target) {
    final top = _positionOf(0);
    if (top == null || top.itemLeadingEdge < 0) return false;
    final itemPosition = _paintedPositionOf(segments, target);
    if (itemPosition == null) return false;
    final edges = lineEdgesInViewport(
      segments,
      target.line,
      itemPosition,
      measure: itemBoxes.lineExtent,
    );
    return edges.leading >= 0 &&
        edges.leading <= target.alignment + kAnchorLandingEpsilon;
  }

  /// היעד במקום שבו נחת: על קו היישור, מעליו בראש הספר או מתחתיו בסופו.
  bool _holds(ReadingSegments segments, _Target target) =>
      _restsAt(segments, target) ||
      _restsAtOrAbove(segments, target) ||
      _clampedAtBookEnd(segments, target);

  /// נקודת היעד (השורה וחלקה, למשל מילה מתוצאת חיפוש) יושבת על קו היישור.
  bool _restsAt(ReadingSegments segments, _Target target) {
    final edge = _edgeOf(segments, target);
    return edge != null &&
        (edge - target.alignment).abs() <= kAnchorLandingEpsilon;
  }

  /// סוף הספר בתצוגה והיעד מתחת לקו היישור: הרשימה לא יכלה לגלול עוד. ספר
  /// שכולו בתצוגה לא זז כלל, והמיקום בו נשאר לפי קו העוגן.
  bool _clampedAtBookEnd(ReadingSegments segments, _Target target) {
    final first = _positionOf(0);
    if (first != null && first.itemLeadingEdge >= 0) return false;
    final last = _positionOf(segments.length - 1);
    final edge = _edgeOf(segments, target);
    return last != null &&
        last.itemTrailingEdge <= 1 + kAnchorLandingEpsilon &&
        edge != null &&
        edge > target.alignment &&
        edge < 1;
  }

  double? _edgeOf(ReadingSegments segments, _Target target) {
    final itemPosition = _paintedPositionOf(segments, target);
    if (itemPosition == null) return null;
    final edges = lineEdgesInViewport(
      segments,
      target.line,
      itemPosition,
      measure: itemBoxes.lineExtent,
    );
    return edges.leading +
        target.intraLineFraction * (edges.trailing - edges.leading);
  }

  void dispose() {
    _disposed = true;
    _cancelRun();
    _binding = null;
    _external = null;
    _forgetMeasured();
    positionsListener.itemPositions.removeListener(_onItemPositions);
    _navigationEpoch.dispose();
    _history.dispose();
    _position.dispose();
  }
}

/// מספק את [LineScrollController] של הקורא למי שאין לו גישה לטאב.
class LineScrollScope extends InheritedWidget {
  const LineScrollScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final LineScrollController controller;

  static LineScrollController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<LineScrollScope>()?.controller;

  @override
  bool updateShouldNotify(LineScrollScope oldWidget) =>
      !identical(oldWidget.controller, controller);
}
