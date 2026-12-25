import 'dart:typed_data';
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria_context_menu/otzaria_context_menu.dart'
    show AppContextMenuEntry;

/// תת־תפריט "קישורים" ארוך בערכות הנושא של האפליקציה (כולל עטיפת הריחוף):
/// החלון של השורות נראה בדיוק כמו בנייתן כולן (הנתיב של קורא מסך פעיל).
void main() {
  tearDown(LinkPreviewOverlay.dismiss);

  Future<void> open(WidgetTester tester, ThemeData theme) async {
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
                  childrenBuilder: () => [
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
      for (final semantics in [true, false]) {
        final handle = semantics ? tester.ensureSemantics() : null;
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
        expect(buttons, semantics ? 300 : lessThan(100));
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
        handle?.dispose();
        await tester.pumpWidget(const SizedBox());
        LinkPreviewOverlay.dismiss();
      }
      expect(shots[1], shots[0]);
    }, semanticsEnabled: false);
  }
}
