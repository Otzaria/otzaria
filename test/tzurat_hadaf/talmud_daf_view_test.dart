import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';
import 'package:otzaria/widgets/misc/ctrl_wheel_zoom.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'talmud_daf_test_support.dart';

ThemeData _theme(Brightness b) => AppThemeData.light(
  AppThemeData.createColorScheme(
    b == Brightness.dark
        ? AppSeedColors.defaultDark
        : AppSeedColors.defaultLight,
    b,
  ),
  compactMenuMode: false,
);

void main() {
  late FakeDafSource source;
  late List<TalmudDafRef> changes;

  setUp(() {
    source = FakeDafSource({
      'ברכות': ['ב-א', 'ב-ב', 'ג-א', 'ג-ב', 'ד-א', 'ד-ב'],
    });
    changes = [];
  });

  Widget app({
    Brightness brightness = Brightness.light,
    TalmudDafSourceOpener? open,
    String tract = 'ברכות',
    void Function(bool zoomIn)? onHostZoom,
  }) => MaterialApp(
    theme: _theme(brightness),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: _hostZoom(
          onHostZoom,
          TalmudDafView.withBloc(
            createBloc: () => TalmudDafBloc(
              tract: tract,
              initialStem: 'ב-ב',
              openSource: open ?? () async => source,
              loadFonts: () async => fakeFonts,
            ),
            prefetchRadius: 1,
            onPageChanged: changes.add,
          ),
        ),
      ),
    ),
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  TalmudDafPagerState pager(WidgetTester tester) =>
      tester.state<TalmudDafPagerState>(find.byType(TalmudDafPager));

  String shownStem(WidgetTester tester) =>
      tester.widget<DafPageView>(find.byType(DafPageView)).page.page.page;

  testWidgets('opens the initial page, fit to width, and its neighbours', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
    await settle(tester);

    expect(shownStem(tester), 'ב-ב');
    expect(tester.getSize(find.byType(DafPageView)).width, 800);
    final loaded = {for (final r in source.loads) r.page};
    expect(loaded, containsAll(['ב-א', 'ב-ב', 'ג-א']));
    expect(loaded, isNot(contains('ד-א')));
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('keys flip like the PDF view: left / PageDown forward', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await settle(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await settle(tester);
    expect(shownStem(tester), 'ג-א');
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await settle(tester);
    expect(shownStem(tester), 'ג-ב');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await settle(tester);
    expect(shownStem(tester), 'ב-א');
    expect(changes.map((r) => r.stem), ['ג-א', 'ג-ב', 'ג-א', 'ב-ב', 'ב-א']);

    // מחוץ לחלון ההכנה העמודים משוחררים.
    final cache = pager(tester).cache;
    expect(cache.peek(0), isNotNull);
    expect(cache.peek(3), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('a horizontal fling flips; a fling while zoomed does not', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await settle(tester);

    await tester.flingFrom(const Offset(400, 300), const Offset(300, 0), 2000);
    await settle(tester);
    expect(shownStem(tester), 'ג-א', reason: 'finger to the right: forward');

    await tester.flingFrom(const Offset(400, 300), const Offset(-300, 0), 2000);
    await settle(tester);
    expect(shownStem(tester), 'ב-ב');

    pager(tester).transformationController.value = Matrix4.diagonal3Values(
      3,
      3,
      1,
    );
    await tester.pump();
    await tester.flingFrom(const Offset(400, 300), const Offset(300, 0), 2000);
    await settle(tester);
    expect(shownStem(tester), 'ב-ב');
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('wheel scrolls, ctrl+wheel zooms, a flip resets to fit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // בתוך מסך הספר, ש-Ctrl+גלגלת בו מגדילה את גופן הטקסט.
    final hostZooms = <bool>[];
    await tester.pumpWidget(app(onHostZoom: hostZooms.add));
    await settle(tester);
    final transform = pager(tester).transformationController;
    final center = tester.getCenter(find.byType(Scaffold));

    tester.binding.handlePointerEvent(
      PointerScrollEvent(position: center, scrollDelta: const Offset(0, 120)),
    );
    await tester.pump();
    expect(transform.value.getMaxScaleOnAxis(), 1);
    expect(transform.value.getTranslation().y, -120);

    // the wheel up scrolls back and does not zoom, also at the top
    for (var i = 0; i < 2; i++) {
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -120),
        ),
      );
      await tester.pump();
      expect(transform.value.getMaxScaleOnAxis(), 1);
      expect(transform.value.getTranslation().y, 0);
    }

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    tester.binding.handlePointerEvent(
      PointerScrollEvent(position: center, scrollDelta: const Offset(0, -120)),
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(transform.value.getMaxScaleOnAxis(), greaterThan(1));
    expect(hostZooms, isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await settle(tester);
    expect(transform.value, Matrix4.identity());
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('the page view paints only the part near the view', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
    await settle(tester);
    final state = pager(tester);
    final view = tester.widget<DafPageView>(find.byType(DafPageView));
    expect(view.viewport, same(state.viewport));
    expect(state.viewport.viewportSize, const Size(800, 1000));
    expect(state.viewport.visibleRect, const Rect.fromLTWH(0, 0, 800, 1000));

    // חלון שגדל אחרי הפריים הראשון (כמו חלון האפליקציה שנפתח קטן).
    tester.view.physicalSize = const Size(1264, 681);
    await settle(tester);
    expect(state.viewport.viewportSize, const Size(1264, 681));
    expect(state.viewport.visibleRect, const Rect.fromLTWH(0, 0, 1264, 681));
    expect(tester.getSize(find.byType(DafPageView)).width, 1264);
    expect(state.transformationController.value, Matrix4.identity());
    tester.view.physicalSize = const Size(800, 1000);
    await settle(tester);

    state.transformationController.value = Matrix4.diagonal3Values(4, 4, 1);
    await settle(tester);
    expect(state.viewport.scale, 4);
    expect(state.viewport.visibleRect, const Rect.fromLTWH(0, 0, 200, 250));
    final render = tester.renderObject<RenderDafPage>(find.byType(DafPageView));
    expect(render.paintedRect, isNotNull);
    expect(render.paintedRect!.width, lessThan(800));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await settle(tester);
    expect(state.viewport.scale, 1);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('paper and ink come from the theme, also in dark mode', (
    tester,
  ) async {
    for (final b in Brightness.values) {
      await tester.pumpWidget(app(brightness: b));
      await settle(tester);
      final context = tester.element(find.byType(TalmudDafPager));
      final style = pager(tester).cache.style;
      expect(style.paper, AppSurfaces.readerBackground(context));
      expect(style.ink, Theme.of(context).colorScheme.onSurface);
      expect(shownStem(tester), 'ב-ב');
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    }
  });

  testWidgets('missing data, a broken db, and a page that fails to load', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(open: () async => throw const TalmudDafMissingDataException('x')),
    );
    await settle(tester);
    expect(find.byType(OtzariaEmptyState), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      app(open: () async => throw const TalmudDafInvalidDataException('bad')),
    );
    await settle(tester);
    expect(find.byType(OtzariaErrorState), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app(open: () async => _FailingSource()));
    await settle(tester);
    expect(find.byType(OtzariaErrorState), findsOneWidget);
    expect(find.byType(LoadingIndicator), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });
}

class _FailingSource extends FakeDafSource {
  _FailingSource()
    : super({
        'ברכות': ['ב-א', 'ב-ב'],
      });

  @override
  Future<DafPage> load(DafPageRef ref) async =>
      throw DafFormatException('broken page');
}

Widget _hostZoom(void Function(bool zoomIn)? onZoom, Widget child) =>
    onZoom == null ? child : CtrlWheelZoom(onZoom: onZoom, child: child);
