// Opt-in measurement target for the tzurat-hadaf page view (lib/tzurat_hadaf).
// Not part of the app: build it with
//   flutter build windows --profile -t tool/perf_probe/tzurat_hadaf_probe.dart
// and run the built otzaria.exe with:
//   OTZARIA_SEFORIM_DB  path to seforim.db with fixed-page editions (required)
//   TZURAT_PROBE_OUT    output folder for result.json and the screenshots
//   TZURAT_PROBE_TRACT  tract order in the db (default 0 = the first tract)
//   TZURAT_PROBE_RADIUS prefetch radius (default: the view's default)
//   TZURAT_PROBE_PAUSE  ms between flips, as a reader would (default 0)
// The window runs on the app's own runner (Skia on Windows), with the app theme.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_event.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_state.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_layout_export.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:window_manager/window_manager.dart';

final _env = Platform.environment;
final _dbPath = _env['OTZARIA_SEFORIM_DB'] ?? '';
final _out = Directory(_env['TZURAT_PROBE_OUT'] ?? 'build/tzurat_hadaf_probe');
final _tractOrd = int.tryParse(_env['TZURAT_PROBE_TRACT'] ?? '') ?? 0;
final _radius = int.tryParse(_env['TZURAT_PROBE_RADIUS'] ?? '');
final _pause = int.tryParse(_env['TZURAT_PROBE_PAUSE'] ?? '') ?? 0;

final _result = <String, Object?>{};
final _brightness = ValueNotifier(Brightness.light);
final _shotKey = GlobalKey();
late final TalmudDafBloc _bloc;

double _rssMb() => ProcessInfo.currentRss / 1048576;

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  await windowManager.setSize(const Size(1280, 720));
  await windowManager.center();
  await windowManager.show();
  unawaited(
    const MethodChannel('otzaria/splash')
        .invokeMethod<void>('close')
        .catchError((_) {}),
  );
  _out.createSync(recursive: true);
  _result['rssStartMb'] = _rssMb();
  try {
    await _perf(binding);
  } catch (e, st) {
    _result['error'] = '$e\n$st';
  }
  File('${_out.path}/result.json').writeAsStringSync(
    const JsonEncoder.withIndent(' ').convert(_result),
  );
  stdout.writeln(jsonEncode(_summary(_result)));
  exit(_result.containsKey('error') ? 1 : 0);
}

Object? _summary(Object? v) => v is Map
    ? {
        for (final e in v.entries)
          if (e.key != 'rasterSeq' && e.key != 'flips')
            e.key: _summary(e.value),
      }
    : v;

ThemeData _theme(Brightness b) => AppThemeData.light(
  AppThemeData.createColorScheme(
    b == Brightness.dark
        ? AppSeedColors.defaultDark
        : AppSeedColors.defaultLight,
    b,
  ),
  compactMenuMode: false,
);

class _ProbeApp extends StatelessWidget {
  const _ProbeApp();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _brightness,
    builder: (context, b, _) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _theme(b),
      home: RepaintBoundary(
        key: _shotKey,
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: _radius == null
                ? TalmudDafView.withBloc(createBloc: () => _bloc)
                : TalmudDafView.withBloc(
                    createBloc: () => _bloc,
                    prefetchRadius: _radius!,
                  ),
          ),
        ),
      ),
    ),
  );
}

class _Frames {
  final frames = <FrameTiming>[];
  void start() {
    frames.clear();
    SchedulerBinding.instance.addTimingsCallback(_cb);
  }

  void _cb(List<FrameTiming> t) => frames.addAll(t);

  Future<Map<String, Object>> stop() async {
    // profile reports timings in batches; let the last one arrive.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    SchedulerBinding.instance.removeTimingsCallback(_cb);
    return _summarize(frames);
  }
}

double _q(List<double> v, double q) =>
    v.isEmpty ? 0 : v[math.min(v.length - 1, (q * v.length).floor())];

Map<String, Object> _stats(List<double> v) {
  final s = [...v]..sort();
  return {
    'n': s.length,
    'avg': s.isEmpty ? 0 : s.reduce((a, b) => a + b) / s.length,
    'med': _q(s, .5),
    'p90': _q(s, .9),
    'max': s.isEmpty ? 0 : s.last,
  };
}

Map<String, Object> _summarize(List<FrameTiming> f) {
  List<double> ms(Duration Function(FrameTiming) g) => [
    for (final e in f) g(e).inMicroseconds / 1000,
  ];
  final total = ms((e) => e.totalSpan);
  return {
    'frames': f.length,
    'build': _stats(ms((e) => e.buildDuration)),
    'raster': _stats(ms((e) => e.rasterDuration)),
    'total': _stats(total),
    'over16ms': total.where((x) => x > 16.7).length,
    'over100ms': total.where((x) => x > 100).length,
    'rasterSeq': [
      for (final e in f) (e.rasterDuration.inMicroseconds / 100).round() / 10,
    ],
  };
}

TalmudDafPagerState? _pager() {
  TalmudDafPagerState? found;
  void visit(Element e) {
    if (found != null) return;
    if (e is StatefulElement && e.state is TalmudDafPagerState) {
      found = e.state as TalmudDafPagerState;
      return;
    }
    e.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return found;
}

Future<void> _frame() async {
  SchedulerBinding.instance.scheduleFrame();
  await SchedulerBinding.instance.endOfFrame;
}

/// Waits for the first frame in which page [index] is shown.
Future<void> _shown(int index) async {
  while (true) {
    await _frame();
    final pager = _pager();
    if (pager != null &&
        _bloc.state is TalmudDafReady &&
        (_bloc.state as TalmudDafReady).index == index &&
        pager.cache.peek(index) != null) {
      // the page became ready during that frame's build or before it
      await _frame();
      return;
    }
  }
}

Future<void> _perf(WidgetsBinding binding) async {
  if (_dbPath.isEmpty) throw StateError('Set OTZARIA_SEFORIM_DB to seforim.db');
  final sw = Stopwatch()..start();
  final repo = await TalmudDafRepository.acquire(_dbPath);
  _result['openMs'] = sw.elapsedMicroseconds / 1000;
  if (_tractOrd < 0 || _tractOrd >= repo.tracts.length) {
    throw StateError('No fixed-page volume at index $_tractOrd');
  }
  final tract = repo.tracts[_tractOrd];
  final fontsSw = Stopwatch()..start();
  final fonts = await loadTalmudDafFontsFor(repo, tract.name);
  _result['fontsMs'] = fontsSw.elapsedMicroseconds / 1000;
  _result['fontFallbacks'] = [for (final r in fonts.fallbackRoles) r.name];
  final pages = repo.pages(tract.name);
  _result['pages'] = pages.length;
  _result['rssAfterOpenMb'] = _rssMb();
  _bloc = TalmudDafBloc(
    tract: tract.name,
    openSource: () async => repo,
    loadFonts: () async => fonts,
    releaseSource: repo.release,
  );

  // 1. first page: from runApp to the frame that shows it (db and fonts already open)
  final first = _Frames()..start();
  final firstSw = Stopwatch()..start();
  runApp(const _ProbeApp());
  await _shown(0);
  _result['firstPage'] = {
    'wallMs': firstSw.elapsedMicroseconds / 1000,
    'frames': await first.stop(),
  };
  _result['rssAfterFirstMb'] = _rssMb();
  for (var i = 0; i < 30; i++) {
    await _frame();
  }
  await _shot('light');
  _result['rssIdleBeforeFlipMb'] = _rssMb();

  // 2. flip through the tract with no delay between pages (environment stalls
  //    after idle gaps on this machine), prefetch on.
  final flip = _Frames()..start();
  final flips = <double>[];
  var ready = 0;
  var peak = _rssMb();
  for (var i = 1; i < pages.length; i++) {
    final s = Stopwatch()..start();
    final wasReady = _pager()!.cache.peek(i) != null;
    if (wasReady) ready++;
    _bloc.add(const TalmudDafNextPage());
    await _shown(i);
    flips.add(s.elapsedMicroseconds / 1000);
    peak = math.max(peak, _rssMb());
    if (_pause > 0) {
      await Future<void>.delayed(Duration(milliseconds: _pause));
    }
  }
  _result['flip'] = {
    'frames': await flip.stop(),
    'toFrameMs': _stats(flips),
    'prefetchedOnFlip': ready,
    'pauseMs': _pause,
    'flips': flips,
    'rssPeakMb': peak,
    'rssEndMb': _rssMb(),
    'cachePages': _pager()!.cache.preparedCount,
    'cacheBudget': _pager()!.cache.budget,
    'cacheEstimatedMb': _pager()!.cache.estimatedBytes / 1048576,
  };
  _result['radius'] = _pager()!.widget.prefetchRadius;

  // 3. zoom 1 -> 8 -> 1 in 4 s around a moving point.
  for (var i = 0; i < 10; i++) {
    await _frame();
  }
  final view = binding.renderViews.first.size;
  final ctl = _pager()!.transformationController;
  final zoom = _Frames()..start();
  var zoomPeak = _rssMb();
  const steps = 240;
  final start = DateTime.now();
  for (var i = 0; i <= steps; i++) {
    final t = i / steps;
    final z = 1 + 7 * math.sin(t * math.pi);
    final c = Offset(view.width * (0.3 + 0.4 * t), view.height * 0.4);
    ctl.value = Matrix4.identity()
      ..translateByDouble(c.dx, c.dy, 0, 1)
      ..scaleByDouble(z, z, 1, 1)
      ..translateByDouble(-c.dx, -c.dy, 0, 1);
    final due = start.add(Duration(microseconds: (i * 1e6 / 60).round()));
    final wait = due.difference(DateTime.now());
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    await _frame();
    zoomPeak = math.max(zoomPeak, _rssMb());
  }
  ctl.value = Matrix4.identity();
  _result['zoom'] = {...await zoom.stop(), 'rssPeakMb': zoomPeak};
  _result['rssAfterZoomMb'] = _rssMb();
  _result['maxRssAfterZoomMb'] = ProcessInfo.maxRss / 1048576;

  // 3b. pan 2 s at 4x and at 8x across the page (as in the package harness).
  for (final z in [4.0, 8.0]) {
    final pan = _Frames()..start();
    var panPeak = _rssMb();
    const panSteps = 120;
    final panStart = DateTime.now();
    for (var i = 0; i <= panSteps; i++) {
      final t = i / panSteps;
      final x = -(view.width * (z - 1)) * t;
      final y = -(view.height * (z - 1)) * (0.2 + 0.6 * t);
      ctl.value = Matrix4.identity()
        ..translateByDouble(x, y, 0, 1)
        ..scaleByDouble(z, z, 1, 1);
      final due = panStart.add(
        Duration(microseconds: (i * 1e6 / 60).round()),
      );
      final wait = due.difference(DateTime.now());
      if (wait > Duration.zero) await Future<void>.delayed(wait);
      await _frame();
      panPeak = math.max(panPeak, _rssMb());
    }
    _result['pan${z.round()}x'] = {...await pan.stop(), 'rssPeakMb': panPeak};
  }
  ctl.value = Matrix4.identity();
  _result['maxRssMb'] = ProcessInfo.maxRss / 1048576;
  _result['view'] = [view.width, view.height];

  // 4. idle with one page shown
  for (var i = 0; i < 30; i++) {
    await _frame();
  }
  await Future<void>.delayed(const Duration(milliseconds: 1500));
  _result['rssIdleMb'] = _rssMb();

  // 5. dark mode: the same page, recolored by the theme
  _brightness.value = Brightness.dark;
  await Future<void>.delayed(const Duration(milliseconds: 600));
  await _shown(pages.length - 1);
  for (var i = 0; i < 10; i++) {
    await _frame();
  }
  await _shot('dark');
}

Future<void> _shot(String name) async {
  final boundary =
      _shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage();
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  final path = '${_out.path}/screen-$name.png';
  File(path).writeAsBytesSync(png!.buffer.asUint8List());
  ((_result['screenshots'] ??= <String>[]) as List).add(path);
}
