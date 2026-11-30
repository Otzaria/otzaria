import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/tab_drag_preview.dart';
import 'package:otzaria/navigation/view/reading_tab_strip.dart';
import 'package:otzaria/navigation/view/tab_visuals.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';

import '../support/golden_fonts.dart';

const _root = ValueKey('hover-visual-root');
const _title = 'בראשית — פרק א, פירוש והערות';

class _Tab extends OpenedTab {
  _Tab(super.title);

  @override
  OpenedTab clone() => _Tab(title);

  @override
  Map<String, dynamic> toJson() => {'type': 'visual-fixture', 'title': title};
}

class _BookPage extends StatefulWidget {
  const _BookPage({required this.tab, required this.index});
  final OpenedTab tab;
  final int index;

  @override
  State<_BookPage> createState() => _BookPageState();
}

class _BookPageState extends State<_BookPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    return RepaintBoundary(
      key: TabContentBoundaries.instance.keyFor(widget.tab),
      child: ColoredBox(
        color: theme.colorScheme.surface,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.tab.title,
                style: theme.textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              Text(
                widget.index == 0
                    ? 'בְּרֵאשִׁית בָּרָא אֱלֹהִים אֵת הַשָּׁמַיִם וְאֵת הָאָרֶץ.'
                    : 'אֵלֶּה שְׁמוֹת בְּנֵי יִשְׂרָאֵל הַבָּאִים מִצְרָיְמָה.',
                style: theme.textTheme.titleLarge?.copyWith(height: 1.8),
              ),
              const SizedBox(height: 24),
              Text('פירוש', style: theme.textTheme.titleMedium),
              const Divider(),
              Text(
                widget.index == 0
                    ? 'תוכן עמוד הבדיקה הראשון. התמונה המקדימה נלקחת מן '
                          'העמוד שנצפה, בלי להחליף את הכרטיסייה הפעילה.'
                    : 'תוכן עמוד הבדיקה השני. הוא נשאר פעיל כאשר המצביע '
                          'נמצא מעל שם הספר הראשון.',
                style: theme.textTheme.bodyLarge?.copyWith(height: 1.8),
              ),
              const SizedBox(height: 24),
              Text('הערות ומראי מקומות', style: theme.textTheme.titleMedium),
              const Divider(),
              for (var i = 1; i <= 4; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Text('$i. שורת בדיקה של פירוש ומראה מקום בספר.'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Host extends StatefulWidget {
  const _Host({super.key, required this.tabs, required this.dark});
  final List<OpenedTab> tabs;
  final bool dark;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  final pages = PageController();
  int selected = 0;
  int selections = 0;

  void select(int index) {
    setState(() {
      selected = index;
      selections++;
    });
    pages.jumpToPage(index);
  }

  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = AppThemeData.createColorScheme(
      AppSeedColors.defaultLight,
      widget.dark ? Brightness.dark : Brightness.light,
    );
    final baseTheme = AppThemeData.light(scheme, compactMenuMode: false);
    final theme = baseTheme.copyWith(
      platform: TargetPlatform.windows,
      tooltipTheme: baseTheme.tooltipTheme.copyWith(
        waitDuration: Duration.zero,
      ),
    );
    return RepaintBoundary(
      key: _root,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Column(
              children: [
                ColoredBox(
                  color: scheme.surfaceContainerHighest,
                  child: SizedBox(
                    height: 44,
                    child: ReadingTabStrip(
                      tabs: widget.tabs,
                      widths: const [160, 160],
                      selectedIndex: selected,
                      stripColor: scheme.surfaceContainerHighest,
                      onReorder: (_, _) {},
                      tabBuilder: (tab, index, width) => SizedBox(
                        width: width,
                        height: 44,
                        child: TabTitleTooltip(
                          message: index == 0 ? _title : 'שמות — פרק א',
                          title: tab.title,
                          child: GestureDetector(
                            key: ObjectKey(tab),
                            onTap: () => select(index),
                            child: ColoredBox(
                              color: index == selected
                                  ? scheme.surface
                                  : Colors.transparent,
                              child: Center(child: Text(tab.title)),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: RepaintBoundary(
                    key: AppWindowKeys.current.windowContentBoundary,
                    child: PageView(
                      controller: pages,
                      children: [
                        for (var i = 0; i < widget.tabs.length; i++)
                          _BookPage(tab: widget.tabs[i], index: i),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadGoldenFonts();
    await (FontLoader(
      'Roboto',
    )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
  });

  final output = Platform.environment['TAB_HOVER_QA_OUTPUT_DIR']!;
  final stage = Platform.environment['TAB_HOVER_QA_STAGE']!;
  final expectsPreview = stage == 'after';
  for (final width in [360.0, 1000.0]) {
    for (final dark in [false, true]) {
      testWidgets('$stage hover at $width dark=$dark', (tester) async {
        final tabs = [_Tab('בראשית'), _Tab('שמות')];
        final host = GlobalKey<_HostState>();
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 700);
        TabContentBoundaries.instance.debugClear();
        await mouse.addPointer(location: Offset(10, 690));
        try {
          await tester.pumpWidget(_Host(key: host, tabs: tabs, dark: dark));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byWidgetPredicate(
              (w) => w is GestureDetector && w.key == ObjectKey(tabs[1]),
            ),
          );
          await tester.pumpAndSettle();
          final selectedBefore = host.currentState!.selections;
          await mouse.moveTo(
            tester.getCenter(
              find.byWidgetPredicate(
                (w) => w is GestureDetector && w.key == ObjectKey(tabs[0]),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          if (expectsPreview) {
            for (
              var i = 0;
              i < 100 && find.byType(RawImage).evaluate().isEmpty;
              i++
            ) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 10)),
              );
              await tester.pump();
            }
          }
          expect(find.text(_title), findsOneWidget);
          expect(
            find.byType(RawImage),
            expectsPreview ? findsOneWidget : findsNothing,
          );
          expect(host.currentState!.selected, 1);
          expect(host.currentState!.selections, selectedBefore);
          final titleRect = tester.getRect(find.text(_title));
          expect(titleRect.left, greaterThanOrEqualTo(0));
          expect(titleRect.right, lessThanOrEqualTo(width));
          if (expectsPreview) {
            final imageRect = tester.getRect(find.byType(RawImage));
            expect(imageRect.left, greaterThanOrEqualTo(0));
            expect(imageRect.right, lessThanOrEqualTo(width));
            expect(imageRect.bottom, lessThanOrEqualTo(700));
          }
          await tester.pumpAndSettle();
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(_root),
          );
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 1);
            try {
              final png = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await Directory(output).create(recursive: true);
              await File(
                '$output/$stage-${width.toInt()}-${dark ? 'dark' : 'light'}.png',
              ).writeAsBytes(
                png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
              );
            } finally {
              image.dispose();
            }
          });
          expect(tester.takeException(), isNull);
        } finally {
          try {
            await mouse.removePointer();
            await tester.pump(const Duration(seconds: 1));
            await tester.pumpWidget(const SizedBox.shrink());
          } finally {
            TabContentBoundaries.instance.debugClear();
            for (final tab in tabs) {
              tab.dispose();
            }
            tester.view.reset();
          }
        }
      });
    }
  }
}
