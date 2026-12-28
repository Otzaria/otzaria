import 'dart:typed_data';
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria_context_menu/otzaria_context_menu.dart'
    show AppContextMenuEntry, debugBuildAllMenuRows;

class _DeferredReferenceLink extends Link {
  _DeferredReferenceLink(int index)
    : super(
        heRef: 'גיבוי $index',
        index1: 1,
        path2: 'בראשית.txt',
        index2: index,
        connectionType: 'reference',
      );

  @override
  String get fallbackDisplayReference => heRef;

  @override
  Future<String> get displayReference => Future.value('כתובת סופית $index2');
}

/// תת־תפריט "קישורים" ארוך בערכות הנושא של האפליקציה (כולל עטיפת הריחוף):
/// החלון של השורות נראה בדיוק כמו בנייתן כולן.
void main() {
  tearDown(LinkPreviewOverlay.dismiss);

  Future<void> open(
    WidgetTester tester,
    ThemeData theme, {
    List<AppContextMenuEntry> Function()? childrenBuilder,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        key: ValueKey(theme),
        theme: theme,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: AppContextMenuRegion(
              menuBuilder: (_, _) => [
                AppContextMenuEntry(
                  label: 'קישורים',
                  childrenBuilder:
                      childrenBuilder ??
                      () => [
                        for (var i = 0; i < 300; i++)
                          AppContextMenuEntry(
                            label: 'רש"י על בראשית א, $i',
                            onTap: () {},
                            hoverPreviewBuilder: (_) => Text('תצוגה $i'),
                          ),
                      ],
                ),
              ],
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await gesture.addPointer(location: const Offset(600, 100));
    await gesture.down(const Offset(600, 100));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    await gesture.removePointer();
    await tester.tap(find.text('קישורים'));
    await tester.pumpAndSettle();
  }

  Future<Uint8List> pixels(WidgetTester tester, Element element) async {
    final image = await captureImage(element);
    final bytes = await tester.runAsync(
      () => image.toByteData(format: ImageByteFormat.rawRgba),
    );
    image.dispose();
    return bytes!.buffer.asUint8List();
  }

  testWidgets('a resolved link label survives leaving the rows window', (
    tester,
  ) async {
    addTearDown(() => debugBuildAllMenuRows = false);
    for (final all in [true, false]) {
      debugBuildAllMenuRows = all;
      await open(
        tester,
        ThemeData(),
        childrenBuilder: () => [
          for (var i = 0; i < 300; i++)
            buildLinkContextMenuEntry(
              link: _DeferredReferenceLink(i),
              onTap: () {},
            ),
        ],
      );
      final completeLabel = find.text('כתובת סופית 0');
      expect(completeLabel, findsOneWidget);
      final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).last,
      );
      final position = scrollable.position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      if (!all) expect(completeLabel, findsNothing);
      position.jumpTo(0);
      await tester.pump();
      expect(completeLabel, findsOneWidget);
      expect(find.text('גיבוי 0'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });
  for (final (name, theme) in [
    (
      'light',
      AppThemeData.light(
        AppThemeData.createColorScheme(
          AppSeedColors.defaultLight,
          Brightness.light,
        ),
        compactMenuMode: false,
        variant: AppThemeVariant.ofSeed(AppSeedColors.defaultLight),
      ),
    ),
    (
      'light compact',
      AppThemeData.light(
        AppThemeData.createColorScheme(
          AppSeedColors.defaultLight,
          Brightness.light,
        ),
        compactMenuMode: true,
        variant: AppThemeVariant.ofSeed(AppSeedColors.defaultLight),
      ),
    ),
    (
      'dark',
      AppThemeData.dark(
        AppThemeData.createColorScheme(
          AppSeedColors.defaultDark,
          Brightness.dark,
        ),
        compactMenuMode: false,
        variant: AppThemeVariant.ofSeed(AppSeedColors.defaultDark),
      ),
    ),
  ]) {
    testWidgets('the rows window looks like the full build ($name)', (
      tester,
    ) async {
      final shots = <List<Object>>[];
      addTearDown(() => debugBuildAllMenuRows = false);
      for (final all in [true, false]) {
        debugBuildAllMenuRows = all;
        await open(tester, theme);
        final scrollable = tester.state<ScrollableState>(
          find
              .ancestor(
                of: find.text('רש"י על בראשית א, 0'),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        final position = scrollable.position;
        final buttons = find
            .byType(MenuItemButton, skipOffstage: false)
            .evaluate()
            .length;
        expect(buttons, all ? 300 : lessThan(100));
        final shot = <Object>[
          tester.getRect(find.byWidget(scrollable.widget)),
          position.maxScrollExtent,
        ];
        for (final f in [0.0, 0.5, 1.0]) {
          position.jumpTo(position.maxScrollExtent * f);
          await tester.pump();
          shot.add(await pixels(tester, find.byType(Overlay).evaluate().first));
        }
        shots.add(shot);
        await tester.pumpWidget(const SizedBox());
        LinkPreviewOverlay.dismiss();
      }
      expect(shots[1], shots[0]);
    });
  }
}
