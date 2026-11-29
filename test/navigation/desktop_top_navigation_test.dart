import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/navigation/view/widgets/desktop_top_navigation.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';

import '../helpers/memory_settings_cache.dart';

const _ids = [
  'nav:0',
  'nav:1',
  'nav:2',
  'nav:3',
  'nav:4',
  'tool:alpha',
  'tool:beta',
  'nav:5',
];

String _label(String id) => switch (id) {
  'nav:0' => 'ספרייה',
  'nav:1' => 'איתור',
  'nav:2' => 'עיון',
  'nav:3' => 'חיפוש',
  'nav:4' => 'כלים',
  'nav:5' => 'הגדרות',
  _ => 'כלי $id',
};

class _Harness {
  _Harness(double available) : width = ValueNotifier(available);

  final key = GlobalKey<DesktopTopNavigationState>();
  final navigator = GlobalKey<NavigatorState>();
  final ValueNotifier<double> width;
  final ids = ValueNotifier<List<String>>(List.of(_ids));
  final selected = ValueNotifier('tool:beta');
  final epoch = ValueNotifier(0);
  final pressed = <String>[];
  final callbackEpochs = <int>[];

  List<DesktopNavigationItem> items() {
    final capturedEpoch = epoch.value;
    return [
      for (final id in ids.value)
        DesktopNavigationItem(
          id: id,
          label: _label(id),
          tooltip: _label(id),
          icon: FluentIcons.library_24_regular,
          selectedIcon: FluentIcons.library_24_filled,
          selected: selected.value == id,
          onPressed: () {
            pressed.add(id);
            callbackEpochs.add(capturedEpoch);
            selected.value = id;
          },
        ),
    ];
  }

  void dispose() {
    width.dispose();
    ids.dispose();
    selected.dispose();
    epoch.dispose();
  }
}

ThemeData _theme(String appearance) {
  final seed = appearance == 'white'
      ? AppSeedColors.white
      : AppSeedColors.defaultLight;
  final brightness = appearance == 'dark' ? Brightness.dark : Brightness.light;
  return AppThemeData.light(
    AppThemeData.createColorScheme(seed, brightness),
    compactMenuMode: false,
    variant: AppThemeVariant.ofSeed(seed),
  );
}

Future<_Harness> _mount(
  WidgetTester tester, {
  double width = 32,
  double viewport = 1600,
  String appearance = 'light',
  TextDirection direction = TextDirection.rtl,
  bool disableAnimations = false,
}) async {
  final harness = _Harness(width);
  final previous = DeviceChrome.debugMobileOverride;
  DeviceChrome.debugMobileOverride = false;
  tester.view.physicalSize = Size(viewport, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() => DeviceChrome.debugMobileOverride = previous);
  addTearDown(() async {
    try {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    } finally {
      harness.dispose();
    }
  });
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: harness.navigator,
      theme: _theme(appearance),
      builder: (context, child) => SettingsTextScope(
        language: SettingsLanguage.hebrew,
        child: Directionality(
          textDirection: direction,
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.3),
              disableAnimations: disableAnimations,
            ),
            child: child!,
          ),
        ),
      ),
      home: Scaffold(
        body: Align(
          alignment: AlignmentDirectional.topStart,
          child: ListenableBuilder(
            listenable: Listenable.merge([
              harness.width,
              harness.ids,
              harness.selected,
              harness.epoch,
            ]),
            builder: (context, _) => SizedBox(
              width: harness.width.value,
              child: DesktopTopNavigation(
                key: harness.key,
                items: harness.items(),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return harness;
}

Finder _button(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is AppIconButton && widget.tooltip == tooltip,
);

Finder _more() => _button('יעדי ניווט נוספים');

void main() {
  setUp(() => Settings.init(cacheProvider: MemorySettingsCache()));

  for (final appearance in ['light', 'dark', 'white']) {
    for (final direction in [TextDirection.rtl, TextDirection.ltr]) {
      for (final viewport in [360.0, 1600.0]) {
        testWidgets(
          'destinations stay accessible: $appearance / $direction / $viewport',
          (tester) async {
            final narrow = viewport == 360;
            final harness = await _mount(
              tester,
              width: narrow ? 96 : 700,
              viewport: viewport,
              appearance: appearance,
              direction: direction,
            );
            final buttons = find.descendant(
              of: find.byType(DesktopTopNavigation),
              matching: find.byType(AppIconButton),
            );
            expect(buttons, findsNWidgets(narrow ? 3 : _ids.length));
            for (final element in buttons.evaluate()) {
              final rect = tester.getRect(find.byWidget(element.widget));
              expect(rect.left, greaterThanOrEqualTo(0));
              expect(rect.right, lessThanOrEqualTo(viewport));
            }
            final library = tester.getCenter(find.byTooltip('ספרייה'));
            final findRef = tester.getCenter(find.byTooltip('איתור'));
            expect(
              direction == TextDirection.rtl
                  ? library.dx > findRef.dx
                  : library.dx < findRef.dx,
              isTrue,
            );
            if (narrow) {
              expect(tester.widget<AppIconButton>(_more()).isSelected, isTrue);
              await tester.tap(_more());
              await tester.pumpAndSettle();
              final rows = tester.widgetList<PopupMenuItem<String>>(
                find.byType(PopupMenuItem<String>),
              );
              expect(rows.map((row) => row.value), _ids.skip(2));
              await tester.tap(find.text(_label('tool:beta')));
            } else {
              final selected = tester.widget<AppIconButton>(
                _button(_label('tool:beta')),
              );
              expect(selected.isSelected, isTrue);
              await tester.tap(find.byTooltip(_label('tool:beta')));
            }
            await tester.pumpAndSettle();
            expect(harness.pressed, ['tool:beta']);
            expect(find.byType(PopupMenuItem<String>), findsNothing);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets('keyboard opens and cancels the overflow menu', (tester) async {
    final harness = await _mount(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<String>), findsNWidgets(_ids.length));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<String>), findsNothing);
    expect(harness.pressed, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an unchanged rebuild preserves the open menu and its route', (
    tester,
  ) async {
    final harness = await _mount(tester);
    await tester.tap(_more());
    await tester.pumpAndSettle();
    final row = find.ancestor(
      of: find.text('הגדרות'),
      matching: find.byType(PopupMenuItem<String>),
    );
    final route = ModalRoute.of(tester.element(row));
    harness.ids.value = List.of(harness.ids.value);
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    expect(ModalRoute.of(tester.element(row)), same(route));
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(harness.pressed, ['nav:5']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the current callback is used after a menu rebuild', (
    tester,
  ) async {
    final harness = await _mount(tester);
    await tester.tap(_more());
    await tester.pumpAndSettle();
    harness.epoch.value = 2;
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<String>), findsNWidgets(_ids.length));
    await tester.tap(find.text('הגדרות'));
    await tester.pumpAndSettle();
    expect(harness.pressed, ['nav:5']);
    expect(harness.callbackEpochs, [2]);
  });

  testWidgets('a removed pin closes the menu without activating it', (
    tester,
  ) async {
    final harness = await _mount(tester);
    await tester.tap(_more());
    await tester.pumpAndSettle();
    harness.ids.value = _ids.where((id) => id != 'tool:beta').toList();
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<String>), findsNothing);
    expect(harness.pressed, isEmpty);
    expect(harness.key.currentState!.targetRect('tool:beta'), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('resizing an open menu never shares its keys with buttons', (
    tester,
  ) async {
    final harness = await _mount(tester);
    await tester.tap(_more());
    await tester.pumpAndSettle();
    harness.width.value = 700;
    await tester.pumpAndSettle();
    expect(_more(), findsNothing);
    expect(find.byType(PopupMenuItem<String>), findsNothing);
    expect(find.byTooltip('הגדרות'), findsOneWidget);
    expect(harness.key.currentState!.targetRect('nav:5'), isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tour waits for the actual hidden menu target', (tester) async {
    final harness = await _mount(tester);
    var completed = false;
    final ready = harness.key.currentState!.revealForTour(itemId: 'nav:5').then(
      (value) {
        completed = true;
        return value;
      },
    );
    await tester.pump();
    expect(completed, isFalse);
    await tester.pumpAndSettle();
    expect(await ready, isTrue);
    final target = harness.key.currentState!.targetRect('nav:5')!;
    final row = tester.getRect(
      find.ancestor(
        of: find.text('הגדרות'),
        matching: find.byType(PopupMenuItem<String>),
      ),
    );
    expect(target.contains(row.center), isTrue);
    expect(target.top, greaterThan(tester.getRect(_more()).bottom));
  });

  testWidgets('a tour reaches its target when animations are disabled', (
    tester,
  ) async {
    final harness = await _mount(tester, disableAnimations: true);
    final ready = harness.key.currentState!.revealForTour(itemId: 'nav:5');
    await tester.pumpAndSettle();
    expect(await ready, isTrue);
    expect(
      harness.key.currentState!
          .targetRect('nav:5')!
          .contains(
            tester.getCenter(find.text('הגדרות')),
          ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  for (final disableAnimations in [false, true]) {
    testWidgets(
      'a new tour step cancels before mount: reduced motion $disableAnimations',
      (tester) async {
        final harness = await _mount(
          tester,
          disableAnimations: disableAnimations,
        );
        final ready = harness.key.currentState!.revealForTour(itemId: 'nav:5');
        harness.key.currentState!.cancelTour();
        await tester.pumpAndSettle();
        expect(await ready, isFalse);
        expect(find.byType(PopupMenuItem<String>), findsNothing);
        expect(harness.pressed, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('reopening during reverse animation uses new popup keys', (
    tester,
  ) async {
    final harness = await _mount(tester);
    await tester.tap(_more());
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    final ready = harness.key.currentState!.revealForTour(itemId: 'nav:5');
    await tester.pumpAndSettle();
    expect(await ready, isTrue);
    expect(find.byType(PopupMenuItem<String>), findsNWidgets(_ids.length));
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing the host cancels a pending tour request', (
    tester,
  ) async {
    final harness = await _mount(tester);
    final ready = harness.key.currentState!.revealForTour(itemId: 'nav:5');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(await ready, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new route is preserved when it covers the pending menu', (
    tester,
  ) async {
    final harness = await _mount(tester);
    final ready = harness.key.currentState!.revealForTour(itemId: 'nav:5');
    unawaited(
      harness.navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('חלון אחר')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(await ready, isFalse);
    expect(find.text('חלון אחר'), findsOneWidget);
    expect(harness.navigator.currentState!.canPop(), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the tour scrolls a long menu to its requested destination', (
    tester,
  ) async {
    final harness = await _mount(tester);
    harness.ids.value = [
      for (var i = 0; i < 40; i++) 'tool:$i',
      'nav:5',
    ];
    await tester.pump();
    final ready = harness.key.currentState!.revealForTour(itemId: 'nav:5');
    await tester.pumpAndSettle();
    expect(await ready, isTrue);
    final rect = harness.key.currentState!.targetRect('nav:5')!;
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(800));
    await tester.tap(find.text('הגדרות'));
    await tester.pumpAndSettle();
    expect(harness.pressed, ['nav:5']);
    expect(tester.takeException(), isNull);
  });
}
