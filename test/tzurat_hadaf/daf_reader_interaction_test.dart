import 'dart:async';

import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_event.dart';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';

import 'package:otzaria/tzurat_hadaf/models/daf_reader_actions.dart';

import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../helpers/memory_settings_cache.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'talmud_daf_test_support.dart';

class SlowDafSource extends FakeDafSource {
  SlowDafSource()
    : super({
        'ברכות': ['ב-א', 'ב-ב', 'ג-א', 'ג-ב', 'ד-א', 'ד-ב'],
      });
  final gate = Completer<void>();
  @override
  Future<DafPage> load(DafPageRef ref) async {
    if (ref.page == 'ג-ב') await gate.future;
    return super.load(ref);
  }
}

void main() {
  setUp(() async => Settings.init(cacheProvider: MemorySettingsCache()));
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Widget app({
    Object? focusKey,
    FocusNode? fieldFocus,
    FakeDafSource? source,
    DafReaderCommands? commands,
    String initialStem = 'ב-ב',
    ValueListenable<double>? width,
  }) => MaterialApp(
    theme: AppThemeData.light(
      AppThemeData.createColorScheme(
        AppSeedColors.defaultLight,
        Brightness.light,
      ),
      compactMenuMode: false,
    ),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: Column(
          children: [
            if (fieldFocus != null) TextField(focusNode: fieldFocus),
            Expanded(
              child: ValueListenableBuilder<double>(
                valueListenable: width ?? const AlwaysStoppedAnimation(0),
                builder: (_, value, child) =>
                    SizedBox(width: width == null ? null : value, child: child),
                child: TalmudDafView.withBloc(
                  focusKey: focusKey,
                  commands: commands,
                  createBloc: () => TalmudDafBloc(
                    tract: 'ברכות',
                    initialStem: initialStem,
                    openSource: () async =>
                        source ??
                        FakeDafSource({
                          'ברכות': ['ב-א', 'ב-ב', 'ג-א', 'ג-ב', 'ד-א', 'ד-ב'],
                        }),
                    loadFonts: () async => fakeFonts,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  TalmudDafPagerState state(WidgetTester t) =>
      t.state<TalmudDafPagerState>(find.byType(TalmudDafPager));
  String stem(WidgetTester t) =>
      t.widget<DafPageView>(find.byType(DafPageView).first).page.page.page;

  testWidgets(
    'fit height permits sub-unit zoom, width restores it, Hebrew book mode shows ordered spread',
    (t) async {
      t.view.physicalSize = const Size(800, 500);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app());
      await settle(t);
      await t.tap(find.byTooltip(RegExp(r'^התאם לעמוד שלם')).first);
      await settle(t);
      expect(
        state(t).transformationController.value.getMaxScaleOnAxis(),
        lessThan(1),
      );
      await t.tap(find.byTooltip(RegExp(r'^התאם לרוחב')).first);
      await settle(t);
      expect(state(t).transformationController.value.getMaxScaleOnAxis(), 1);
      await t.tap(find.byTooltip('בחר מצב תצוגה').first);
      await t.pumpAndSettle();
      await t.tap(find.text('תצוגת ספר').last);
      await settle(t);
      final views = t
          .widgetList<DafPageView>(find.byType(DafPageView))
          .toList();
      expect(views.map((p) => p.page.page.page), ['ב-ב', 'ג-א']);
      final right = t.getCenter(find.byType(DafPageView).at(0));
      final left = t.getCenter(find.byType(DafPageView).at(1));
      expect(right.dx, greaterThan(left.dx));
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await settle(t);
      expect(stem(t), 'ג-ב');
      await t.pumpWidget(const SizedBox());
      await settle(t);
    },
  );

  testWidgets('מעבר לתצוגת ספר ובחזרה מהתפריט, בלי לשבור את עץ הנגישות', (
    t,
  ) async {
    t.view.physicalSize = const Size(800, 500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await settle(t);
    for (final (choice, pages) in [('תצוגת ספר', 2), ('תצוגה רגילה', 1)]) {
      await t.tap(find.byTooltip('בחר מצב תצוגה').first);
      await t.pumpAndSettle();
      expect(find.textContaining('היפוך כיוון'), findsNothing);
      await t.tap(find.text(choice).last);
      await settle(t);
      expect(t.takeException(), isNull, reason: choice);
      expect(find.byType(DafPageView), findsNWidgets(pages), reason: choice);
      expect(stem(t), 'ב-ב', reason: choice);
    }
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  testWidgets('גרירת כפולה צרה מהחלון וגבוהה ממנו משאירה אותה במרכז (#8572)', (
    t,
  ) async {
    t.view.physicalSize = const Size(1200, 500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await settle(t);
    await t.tap(find.byTooltip('בחר מצב תצוגה').first);
    await t.pumpAndSettle();
    await t.tap(find.text('תצוגת ספר').last);
    await settle(t);
    await t.tap(find.byTooltip('הקטנה').first);
    await settle(t);
    void expectCentered(String reason) {
      final matrix = state(t).transformationController.value;
      final scale = matrix.getMaxScaleOnAxis();
      expect(scale, lessThan(1), reason: reason);
      expect(
        matrix.getTranslation().x,
        closeTo(1200 * (1 - scale) / 2, .01),
        reason: reason,
      );
    }

    expectCentered('לפני הגרירה');
    final gesture = await t.startGesture(const Offset(300, 400));
    for (var i = 0; i < 5; i++) {
      await gesture.moveBy(const Offset(4, -20));
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(
      state(t).transformationController.value.getTranslation().y,
      lessThan(0),
      reason: 'הגרירה גללה את הכפולה',
    );
    expectCentered('בזמן הגרירה');
    await gesture.up();
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 16));
      expectCentered('אחרי השחרור');
    }
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  testWidgets('שינוי רוחב הדף באמצע הספר לא מזיז את מקום הקריאה (#8571)', (
    t,
  ) async {
    t.view.physicalSize = const Size(1200, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final stems = [
      for (final daf in 'בגדהוזחטיכלמנסעפצקרש'.split(''))
        for (final side in ['א', 'ב']) '$daf-$side',
    ];
    final width = ValueNotifier<double>(1200);
    addTearDown(width.dispose);
    await t.pumpWidget(
      app(
        source: FakeDafSource({'ברכות': stems}),
        initialStem: 'ק-א',
        width: width,
      ),
    );
    await settle(t);

    /// העמוד והמקום בתוכו שבראש אזור הקריאה.
    double readingPlace() {
      final top = t.getTopLeft(find.byType(DafContinuousView)).dy;
      for (final element in find.byType(DafPageView).evaluate()) {
        final box = element.renderObject! as RenderBox;
        final y = box.localToGlobal(Offset.zero).dy;
        final height = box.localToGlobal(Offset(0, box.size.height)).dy - y;
        if (y + height > top) {
          final page = (element.widget as DafPageView).page.page.page;
          return stems.indexOf(page) + (top - y) / height;
        }
      }
      return double.nan;
    }

    await t.drag(find.byType(DafContinuousView), const Offset(0, -300));
    await settle(t);
    final before = readingPlace();
    expect(before, closeTo(stems.indexOf('ק-א'), 1));
    for (var i = 1; i <= 10; i++) {
      width.value = 1200 - i * 40;
      await t.pump(const Duration(milliseconds: 16));
      expect(readingPlace(), closeTo(before, .02), reason: 'פריים $i');
    }
    await settle(t);
    expect(readingPlace(), closeTo(before, .02));
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  testWidgets(
    'מקום הקריאה בכפולה מוגדלת נשמר בפתיחה ובסגירה של החלונית (#8571)',
    (t) async {
      t.view.physicalSize = const Size(1200, 500);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final commands = DafReaderCommands();
      final width = ValueNotifier<double>(1200);
      addTearDown(width.dispose);
      await t.pumpWidget(
        app(focusKey: Object(), commands: commands, width: width),
      );
      await settle(t);
      commands.setLayout(DafBookLayout.cover);
      await settle(t);
      commands.zoomIn();
      commands.zoomIn();
      commands.zoomIn();
      await settle(t);
      t.binding.handlePointerEvent(
        const PointerScrollEvent(
          position: Offset(600, 300),
          scrollDelta: Offset(0, 160),
        ),
      );
      await settle(t);

      double verticalFraction() {
        final page = find
            .byType(DafPageView)
            .first
            .evaluate()
            .single
            .renderObject!;
        final bounds = MatrixUtils.transformRect(
          page.getTransformTo(null),
          page.paintBounds,
        );
        final view = t.getRect(find.byType(TalmudDafPager));
        return (view.top - bounds.top) / bounds.height;
      }

      final original = verticalFraction();
      expect(original, greaterThan(.10), reason: 'the page was scrolled');
      for (var i = 1; i <= 5; i++) {
        width.value = 1200 - i * 50;
        await t.pump(const Duration(milliseconds: 16));
      }
      final resized = verticalFraction();
      expect(commands.scale, closeTo(1.2 * 1.2 * 1.2, .001));
      for (var i = 4; i >= 0; i--) {
        width.value = 1200 - i * 50;
        await t.pump(const Duration(milliseconds: 16));
        expect(verticalFraction(), closeTo(original, .02));
      }
      await t.pumpWidget(const SizedBox());
      await settle(t);
      expect(resized, closeTo(original, .02));
    },
  );

  for (final layout in [DafBookLayout.single, DafBookLayout.cover]) {
    testWidgets(
      'עמוד שלם נשאר באותו גובה ובמרכז בכל פריים של שינוי הרוחב (#8571, ${layout.name})',
      (t) async {
        t.view.physicalSize = const Size(1200, 700);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final commands = DafReaderCommands();
        final width = ValueNotifier<double>(1200);
        addTearDown(width.dispose);
        await t.pumpWidget(
          app(focusKey: Object(), commands: commands, width: width),
        );
        await settle(t);
        commands.setLayout(layout);
        await settle(t);
        commands.fitHeight();
        await settle(t);

        Rect pages() => [
          for (final element in find.byType(DafPageView).evaluate())
            MatrixUtils.transformRect(
              element.renderObject!.getTransformTo(null),
              element.renderObject!.paintBounds,
            ),
        ].reduce((a, b) => a.expandToInclude(b));

        final height = pages().height;
        for (var i = 1; i <= 5; i++) {
          width.value = 1200 - i * 40;
          await t.pump(const Duration(milliseconds: 16));
          final view = t.getRect(find.byType(TalmudDafPager));
          expect(view.width, width.value);
          expect(pages().height, closeTo(height, 2), reason: 'פריים $i');
          expect(
            pages().center.dx,
            closeTo(view.center.dx, .5),
            reason: 'פריים $i',
          );
        }
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await settle(t);
      },
    );
  }

  testWidgets(
    'registered tab focus reaches pager; editable fields keep arrows',
    (t) async {
      final key = Object(), field = FocusNode();
      addTearDown(field.dispose);
      await t.pumpWidget(app(focusKey: key, fieldFocus: field));
      await settle(t);
      final context = t.element(find.byType(TalmudDafPager));
      expect(FocusRepository.of(context).requestTabContentFocus(key), true);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await settle(t);
      expect(stem(t), 'ג-א');
      field.requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle(t);
      expect(stem(t), 'ג-א');
      expect(field.hasFocus, true);
      await t.pumpWidget(const SizedBox());
      await settle(t);
    },
  );

  testWidgets(
    'mouse drag selects visible text, Ctrl+C copies actual selection and zoom preserves addresses',
    (t) async {
      await t.pumpWidget(app());
      await settle(t);
      final page = t.widget<DafPageView>(find.byType(DafPageView)).page;
      final box = t.renderObject<RenderDafPage>(find.byType(DafPageView));
      final text = page.page.elements[0].text;
      Offset point(int offset) {
        final r = page.boxesForRange(0, offset, offset + 1).first;
        return box.localToGlobal(page.fromPage(r.center, box.size));
      }

      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final gesture = await t.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(point(0));
      await t.pump();
      await gesture.moveTo(point(text.length - 1));
      await t.pump();
      await gesture.up();
      await settle(t);
      final selected = await state(t).selection.selectedText();
      expect(selected, isNotEmpty);
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyC);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(t);
      expect(copied, selected);
      final anchor = state(t).selection.anchor!;
      state(t).transformationController.value = Matrix4.diagonal3Values(
        2,
        2,
        1,
      );
      await settle(t);
      expect(state(t).selection.anchor!.offset, anchor.offset);
      expect(await state(t).selection.selectedText(), selected);
      await t.pumpWidget(const SizedBox());
      await settle(t);
    },
  );
  testWidgets(
    'drag continues after an unloaded next page without losing its anchor',
    (t) async {
      final source = SlowDafSource();
      final commands = DafReaderCommands();
      await t.pumpWidget(app(source: source, commands: commands));
      await settle(t);
      commands.setLayout(DafBookLayout.cover);
      await settle(t);
      final ready = t
          .widget<DafPageView>(
            find.byWidgetPredicate(
              (w) => w is DafPageView && w.page.page.page == 'ב-ב',
            ),
          )
          .page;
      final box = t.renderObject<RenderDafPage>(
        find.byWidgetPredicate(
          (w) => w is DafPageView && w.page.page.page == 'ב-ב',
        ),
      );
      final first = box.localToGlobal(
        ready.fromPage(ready.boxesForRange(0, 0, 1).first.center, box.size),
      );
      final gesture = await t.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(first);
      await t.pump();
      final view = t.getRect(find.byType(DafBookTurn));
      await gesture.moveTo(Offset(view.left + 1, view.center.dy));
      await t.pump(const Duration(milliseconds: 100));
      await settle(t);
      expect(state(t).selection.anchor!.page, 1);
      // The target is still waiting; the pointer listener and selection remain alive.
      source.gate.complete();
      await settle(t);
      expect(stem(t), 'ג-ב');
      final page = t
          .widget<DafPageView>(
            find.byWidgetPredicate(
              (w) => w is DafPageView && w.page.page.page == 'ג-ב',
            ),
          )
          .page;
      final next = t.renderObject<RenderDafPage>(
        find.byWidgetPredicate(
          (w) => w is DafPageView && w.page.page.page == 'ג-ב',
        ),
      );
      final text = page.page.elements[0].text;
      final last = next.localToGlobal(
        page.fromPage(
          page.boxesForRange(0, text.length - 1, text.length).last.center,
          next.size,
        ),
      );
      await gesture.moveTo(last);
      await t.pump();
      await gesture.up();
      await settle(t);
      expect(state(t).selection.anchor!.page, 1);
      expect(state(t).selection.extent!.page, 3);
      expect(await state(t).selection.selectedText(), contains('ג-ב'));
      await t.pumpWidget(const SizedBox());
      await settle(t);
    },
  );
  testWidgets(
    'a stale pending book turn cannot extend a new continuous selection',
    (
      t,
    ) async {
      final source = SlowDafSource();
      final commands = DafReaderCommands();
      await t.pumpWidget(app(source: source, commands: commands));
      await settle(t);
      commands.setLayout(DafBookLayout.cover);
      await settle(t);
      Offset firstPoint() {
        final page = t
            .widget<DafPageView>(
              find.byWidgetPredicate(
                (w) => w is DafPageView && w.page.page.page == 'ב-ב',
              ),
            )
            .page;
        final box = t.renderObject<RenderDafPage>(
          find.byWidgetPredicate(
            (w) => w is DafPageView && w.page.page.page == 'ב-ב',
          ),
        );
        return box.localToGlobal(
          page.fromPage(page.boxesForRange(0, 0, 1).first.center, box.size),
        );
      }

      final old = await t.createGesture(kind: PointerDeviceKind.mouse);
      await old.down(firstPoint());
      await t.pump();
      final view = t.getRect(find.byType(DafBookTurn));
      await old.moveTo(Offset(view.left + 1, view.center.dy));
      await t.pump(const Duration(milliseconds: 100));
      await settle(t);
      await old.up();
      await settle(t);
      t
          .element(find.byType(TalmudDafPager))
          .read<TalmudDafBloc>()
          .add(
            const TalmudDafPageRequested(1),
          );
      await t.pump();
      commands.setLayout(DafBookLayout.single);
      await settle(t);
      expect(
        find.byWidgetPredicate(
          (w) => w is DafPageView && w.page.page.page == 'ב-ב',
        ),
        findsOneWidget,
      );
      state(t).selection.clear();
      final fresh = await t.createGesture(kind: PointerDeviceKind.mouse);
      await fresh.down(firstPoint());
      await t.pump();
      await fresh.up();
      await settle(t);
      expect(state(t).selection.anchor!.page, 1);
      expect(state(t).selection.extent!.page, 1);
      source.gate.complete();
      await settle(t);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await settle(t);
      expect(stem(t), 'ג-א');
      expect(state(t).selection.extent!.page, 1);
      await t.pumpWidget(const SizedBox());
      await settle(t);
    },
  );
}
