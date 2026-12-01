import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/pdf_book/view/book_view_turn_button.dart';
import 'package:otzaria/pdf_book/view/page_turn_geometry.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_event.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_state.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';
import 'package:otzaria/widgets/misc/ctrl_wheel_zoom.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// עמוד של מסכת בצורת הדף, בפריסת דפוס וילנא, עם חוויית ה-PDF של הש"ס:
/// התאמה לרוחב בפתיחה, הגדלה בצביטה או Ctrl+גלגלת, גרירה, ודפדוף בחצים,
/// PageUp/PageDown, החלקה ולחצני הקצה. העמוד הנוכחי ושכניו מוכנים מראש.
///
/// הווידג'ט אינו מחובר לשום מסך באפליקציה; הקורא מספק את נתיב המסד.
class TalmudDafView extends StatelessWidget {
  const TalmudDafView({
    super.key,
    required this.dbPath,
    required this.tract,
    this.initialStem,
    this.onPageChanged,
    this.prefetchRadius = 1,
  }) : createBloc = null;

  /// עם bloc חיצוני (בדיקות, רתמת מדידה).
  const TalmudDafView.withBloc({
    super.key,
    required TalmudDafBloc Function() this.createBloc,
    this.onPageChanged,
    this.prefetchRadius = 1,
  }) : dbPath = '',
       tract = '',
       initialStem = null;

  final String dbPath;
  final String tract;
  final String? initialStem;
  final ValueChanged<TalmudDafRef>? onPageChanged;

  /// כמה עמודים מכל צד מוכנים מראש. 1 מספיק לקצב קריאה (נמדד: כל הדפים מוכנים
  /// בדפדוף כל 300ms, כמו ב-2), וחוסך כ-30MB בשיא מול 2 (עמוד מוכן כ-5–6MB).
  final int prefetchRadius;
  final TalmudDafBloc Function()? createBloc;

  @override
  Widget build(BuildContext context) {
    return BlocProvider<TalmudDafBloc>(
      key: ValueKey((dbPath, tract)),
      create: (_) =>
          (createBloc?.call() ??
                TalmudDafBloc.forDatabase(
                  dbPath: dbPath,
                  tract: tract,
                  initialStem: initialStem,
                ))
            ..add(const TalmudDafOpened()),
      child: BlocBuilder<TalmudDafBloc, TalmudDafState>(
        buildWhen: (a, b) =>
            a.runtimeType != b.runtimeType ||
            (a is TalmudDafReady &&
                b is TalmudDafReady &&
                (a.source != b.source || a.pages != b.pages)),
        builder: (context, state) => switch (state) {
          TalmudDafLoading() => const LoadingIndicator(),
          TalmudDafMissing() => const OtzariaEmptyState(
            icon: FluentIcons.book_question_mark_24_regular,
            title: 'נתוני צורת הדף אינם מותקנים',
          ),
          TalmudDafFailure(:final details) => OtzariaErrorState(
            title: 'לא ניתן לפתוח את נתוני צורת הדף',
            details: details,
          ),
          TalmudDafReady(:final pages) => TalmudDafPager(
            key: ObjectKey(pages),
            prefetchRadius: prefetchRadius,
            onPageChanged: onPageChanged,
          ),
        },
      ),
    );
  }
}

/// הדף עצמו, אחרי שהמקור והגופנים מוכנים. קורא את המצב מ-[TalmudDafBloc].
class TalmudDafPager extends StatefulWidget {
  const TalmudDafPager({
    super.key,
    this.prefetchRadius = 1,
    this.onPageChanged,
  });

  final int prefetchRadius;
  final ValueChanged<TalmudDafRef>? onPageChanged;

  @override
  State<TalmudDafPager> createState() => TalmudDafPagerState();
}

/// גלוי לבדיקות ולרתמת המדידה ([cache], [transformationController]).
class TalmudDafPagerState extends State<TalmudDafPager> {
  /// ההגדלה המרבית, כמו ב-PDF.
  static const double maxScale = 10;

  late TalmudDafReady _ready;
  DafPageCache? _cacheOrNull;
  final _transform = TransformationController();

  /// החלק הגלוי של הדף וההגדלה: הדף מצייר רק את השורות שליד התצוגה.
  late final _dafViewport = DafViewport(controller: _transform);
  final _focusNode = FocusNode(debugLabel: 'TalmudDafPager');
  Timer? _styleTimer;
  Size _viewport = Size.zero;
  _Edge? _hoveredEdge;

  /// מטמון העמודים, לבדיקות ולמדידה.
  DafPageCache get cache => _cacheOrNull!;
  DafPageCache get _cache => _cacheOrNull!;
  TransformationController get transformationController => _transform;
  DafViewport get viewport => _dafViewport;

  @override
  void initState() {
    super.initState();
    _ready = context.read<TalmudDafBloc>().state as TalmudDafReady;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // נייר ודיו מערכת הנושא: הדף מצויר מחדש בצבעים, בלי היפוך תמונה.
    final style = DafStyle(
      fonts: _ready.fonts.fonts,
      paper: AppSurfaces.readerBackground(context),
      ink: Theme.of(context).colorScheme.onSurface,
    );
    final cache = _cacheOrNull;
    if (cache != null) {
      // ערכת הנושא מונפשת; בנייה מחדש בכל פריים של המעבר הייתה מהבהבת.
      _styleTimer?.cancel();
      _styleTimer = Timer(kThemeAnimationDuration, () => cache.style = style);
      return;
    }
    final source = _ready.source;
    final pages = _ready.pages;
    _cacheOrNull = DafPageCache(
      length: pages.length,
      loader: (i) => source.load(pages[i]),
      style: style,
      radius: widget.prefetchRadius,
    )..focus(_ready.index);
  }

  @override
  void dispose() {
    _styleTimer?.cancel();
    _cacheOrNull?.dispose();
    _dafViewport.dispose();
    _transform.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onState(BuildContext context, TalmudDafState state) {
    if (state is! TalmudDafReady) return;
    final moved = state.index != _ready.index;
    setState(() => _ready = state);
    if (!moved) return;
    _cache.focus(state.index);
    _transform.value = Matrix4.identity();
    widget.onPageChanged?.call(state.current);
  }

  void _next() => context.read<TalmudDafBloc>().add(const TalmudDafNextPage());
  void _previous() =>
      context.read<TalmudDafBloc>().add(const TalmudDafPreviousPage());

  static bool get _noModifiers {
    final k = HardwareKeyboard.instance;
    return !k.isShiftPressed &&
        !k.isControlPressed &&
        !k.isAltPressed &&
        !k.isMetaPressed;
  }

  // כמו ב-PDF: שמאלה / PageDown קדימה, ימינה / PageUp אחורה.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (!_noModifiers) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.pageDown) {
      _next();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.pageUp) {
      _previous();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  double get _scale => _transform.value.getMaxScaleOnAxis();

  /// כמה פיקסלי גלילה מכפילים את ההגדלה ב-e, כברירת המחדל של
  /// InteractiveViewer.
  static const double _wheelScaleFactor = 200;

  /// גלגלת העכבר: בלי Ctrl גוללת את העמוד, עם Ctrl מגדילה סביב הסמן.
  /// ה-InteractiveViewer אינו מטפל בגלגלת בעצמו (ראו `scaleFactor` שם), כי
  /// הוא מקבל כל אירוע גלילה ומגדיל גם בלי Ctrl.
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.kind == PointerDeviceKind.trackpad) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      final scroll = e as PointerScrollEvent;
      final delta = scroll.scrollDelta;
      if (HardwareKeyboard.instance.isControlPressed) {
        if (delta.dy != 0) {
          _zoomAt(
            scroll.localPosition,
            math.exp(-delta.dy / _wheelScaleFactor),
          );
        }
      } else {
        _panBy(Offset(-delta.dx, -delta.dy));
      }
    });
  }

  /// מגדיל פי [factor] כך שהנקודה [scenePoint] בעמוד נשארת מתחת לסמן.
  void _zoomAt(Offset scenePoint, double factor) {
    final s = _scale;
    final next = (s * factor).clamp(1.0, maxScale).toDouble();
    if (next == s) return;
    final t = _transform.value.getTranslation();
    final screen = Offset(t.x, t.y) + scenePoint * s;
    final origin = screen - scenePoint * next;
    _transform.value = Matrix4.identity()
      ..setTranslationRaw(origin.dx, origin.dy, 0)
      ..scaleByDouble(next, next, 1, 1);
    _panBy(Offset.zero);
  }

  void _panBy(Offset delta) {
    final page = _cache.peek(_ready.index);
    if (page == null || _viewport.isEmpty) return;
    final s = _scale;
    final contentW = _viewport.width * s;
    final contentH = _viewport.width * page.size.height / page.size.width * s;
    final m = _transform.value.clone();
    final t = m.getTranslation();
    final x = (t.x + delta.dx)
        .clamp(
          math.min(0.0, _viewport.width - contentW),
          0.0,
        )
        .toDouble();
    final y = (t.y + delta.dy)
        .clamp(
          math.min(0.0, _viewport.height - contentH),
          0.0,
        )
        .toDouble();
    m.setTranslationRaw(x, y, t.z);
    _transform.value = m;
  }

  void _onInteractionEnd(ScaleEndDetails details) {
    // החלקה מדפדפת רק כשהעמוד ברוחב התצוגה; בהגדלה הגרירה מזיזה את העמוד.
    if (details.pointerCount > 1 || _scale > 1.01) return;
    final v = details.velocity.pixelsPerSecond;
    if (v.dx.abs() <= v.dy.abs()) return;
    if (shouldCommitPageTurn(velocity: v.dx, progress: 0)) {
      _next();
    } else if (shouldCommitPageTurn(velocity: -v.dx, progress: 0)) {
      _previous();
    }
  }

  @override
  Widget build(BuildContext context) {
    final paper = AppSurfaces.readerBackground(context);
    return BlocListener<TalmudDafBloc, TalmudDafState>(
      listener: _onState,
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: _onKey,
        child: ColoredBox(
          color: paper,
          child: LayoutBuilder(
            builder: (context, constraints) {
              _viewport = constraints.biggest;
              _dafViewport.viewportSize = _viewport;
              return Stack(
                children: [
                  Positioned.fill(child: _buildPage(constraints.maxWidth)),
                  ..._buildTurnButtons(context),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildPage(double width) {
    return ListenableBuilder(
      listenable: _cache,
      builder: (context, _) {
        final index = _ready.index;
        final page = _cache.peek(index);
        if (page == null) {
          final error = _cache.errors[index];
          if (error != null) {
            return OtzariaErrorState(
              title: 'טעינת הדף נכשלה',
              details: error,
            );
          }
          return const _DelayedLoading();
        }
        // Ctrl+גלגלת מגדילה את הדף, לא את גופן הטקסט של מסך הספר.
        return CtrlWheelZoomOptOut(
          child: InteractiveViewer(
            transformationController: _transform,
            constrained: false,
            minScale: 1,
            maxScale: maxScale,
            // הגלגלת מטופלת ב-_onPointerSignal; כך אירוע גלילה אינו מגדיל.
            scaleFactor: double.maxFinite,
            onInteractionEnd: _onInteractionEnd,
            child: Listener(
              onPointerSignal: _onPointerSignal,
              child: SizedBox(
                width: width,
                child: Semantics(
                  label: '${page.page.tract} ${_dafLabel(page.page.page)}',
                  image: true,
                  child: DafPageView(page: page, viewport: _dafViewport),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  static String _dafLabel(String stem) {
    final pos = TalmudDafPosition.fromStem(stem);
    return pos?.tocLabel ?? stem;
  }

  List<Widget> _buildTurnButtons(BuildContext context) {
    final size = (_viewport.shortestSide * 0.10).clamp(
      AppTokens.iconXL,
      AppTokens.iconXL * 1.5,
    );
    // במגע אין ריחוף — שם הלחצנים גלויים תמיד.
    final hoverGated = !Platform.isAndroid && !Platform.isIOS;
    Widget edge({
      required _Edge side,
      required IconData icon,
      required String tooltip,
      required VoidCallback? onPressed,
    }) {
      final visible =
          onPressed != null && (!hoverGated || _hoveredEdge == side);
      final button = IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: AppMotion.duration(context, AppTokens.animFast),
          alwaysIncludeSemantics: true,
          child: BookViewTurnButton(
            icon: icon,
            tooltip: tooltip,
            size: size,
            onPressed: onPressed ?? () {},
          ),
        ),
      );
      final isStart =
          (side == _Edge.right) ==
          (Directionality.of(context) == TextDirection.rtl);
      return PositionedDirectional(
        top: 0,
        bottom: 0,
        start: isStart ? 0 : null,
        end: isStart ? null : 0,
        width: size + AppTokens.spaceMD * 2,
        child: MouseRegion(
          opaque: false,
          onEnter: (_) => setState(() => _hoveredEdge = side),
          onExit: (_) => setState(() => _hoveredEdge = null),
          child: Center(child: button),
        ),
      );
    }

    return [
      edge(
        side: _Edge.right,
        icon: FluentIcons.chevron_left_24_regular,
        tooltip: 'הפוך דף אחורה',
        onPressed: _ready.hasPrevious ? _previous : null,
      ),
      edge(
        side: _Edge.left,
        icon: FluentIcons.chevron_right_24_regular,
        tooltip: 'הפוך דף קדימה',
        onPressed: _ready.hasNext ? _next : null,
      ),
    ];
  }
}

/// צד הלחצן במסך: ימין אחורה, שמאל קדימה, כמו בספר עברי וב-PDF.
enum _Edge { right, left }

/// מחוון טעינה שמופיע רק אם העמוד לא הוכן תוך זמן קצר, כדי שעמוד שמוכן
/// כעבור עשרות מילישניות יופיע בלי הבהוב של ספינר.
class _DelayedLoading extends StatefulWidget {
  const _DelayedLoading();

  @override
  State<_DelayedLoading> createState() => _DelayedLoadingState();
}

class _DelayedLoadingState extends State<_DelayedLoading> {
  Timer? _timer;
  bool _show = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(AppTokens.animNormal, () => setState(() => _show = true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _show ? const LoadingIndicator() : const SizedBox.expand();
}
