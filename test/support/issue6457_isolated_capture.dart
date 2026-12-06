import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/toc_expansion_settings.dart';
import 'package:otzaria/text_book/view/toc_navigator_screen.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_text_book_bloc.dart';
import 'golden_fonts.dart';
import 'search_engine_test_init.dart';

const _boundaryKey = ValueKey('issue6457-capture');

TextBookLoaded _source() {
  final book = TextBook(title: 'ריטב״א על עירובין');
  final root = TocEntry(text: book.title, index: 0, level: 1);
  root.children = [
    TocEntry(text: 'דף לה.', index: 34, level: 2, parent: root),
    TocEntry(text: 'דף לה:', index: 35, level: 2, parent: root),
    TocEntry(text: 'דף לו.', index: 36, level: 2, parent: root),
  ];
  return TextBookLoaded(
    book: book,
    showLeftPane: true,
    content: List.generate(80, (index) => 'שורת בדיקה $index'),
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: [root],
    removeNikud: false,
    visibleIndices: const [34],
    searchText: '',
  );
}

Future<void> _drainClose(WidgetTester tester, Future<void> pending) async {
  assert(tester.binding.inTest);
  var done = false;
  Object? failure;
  StackTrace? failureStack;
  final completion = pending.then<void>(
    (_) => done = true,
    onError: (Object error, StackTrace stack) {
      failure = error;
      failureStack = stack;
      done = true;
    },
  );
  final watch = Stopwatch()..start();
  while (!done) {
    if (watch.elapsed >= const Duration(seconds: 20)) {
      fail('TOC capture Bloc.close did not complete.');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  await completion;
  if (failure != null) {
    Error.throwWithStackTrace(failure!, failureStack!);
  }
}

double _textWidth(String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.rtl,
    textScaler: const TextScaler.linear(1.3),
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final engineReady = await tryInitSearchEngine();
  setUpAll(loadGoldenFonts);
  final phase = Platform.environment['ISSUE6457_CAPTURE_PHASE'];
  final output = Platform.environment['ISSUE6457_CAPTURE_DIR'];
  if (!{'before', 'after'}.contains(phase) || output == null) {
    throw StateError(
      'Explicit capture phase and isolated output are required.',
    );
  }
  final outputPath = File(output).absolute.path;
  final allowedRoot = '${Directory.current.absolute.path}/build/issue-6457/';
  if (!outputPath.startsWith(allowedRoot) ||
      Uri.file(outputPath).pathSegments.contains('..')) {
    throw StateError('Capture output must stay inside the test build folder.');
  }
  for (final mode in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1200.0]) {
      testWidgets(
        '6457 capture $phase $mode ${width.toInt()}',
        (tester) async {
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final cache = MemoryCacheProvider();
          await Settings.init(cacheProvider: cache);
          await Settings.setValue('issue6457-capture-memory-only', true);
          expect(cache.getBool('issue6457-capture-memory-only'), isTrue);
          TocExpansionSettings.reload();
          final source = _source();
          final bloc = StubTextBookBloc(source);
          final focus = FocusNode();
          final lines = LineScrollController();
          final oldShadows = debugDisableShadows;
          debugDisableShadows = true;
          final brightness = mode == 'dark'
              ? Brightness.dark
              : Brightness.light;
          final seed = switch (mode) {
            'dark' => AppSeedColors.purple,
            'white' => AppSeedColors.white,
            _ => AppSeedColors.defaultLight,
          };
          final scheme = AppThemeData.createColorScheme(seed, brightness);
          final theme = brightness == Brightness.dark
              ? AppThemeData.dark(
                  scheme,
                  compactMenuMode: false,
                  variant: AppThemeVariant.ofSeed(seed),
                )
              : AppThemeData.light(
                  scheme,
                  compactMenuMode: false,
                  variant: AppThemeVariant.ofSeed(seed),
                );
          try {
            await tester.pumpWidget(
              MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: theme,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(1.3)),
                  child: Directionality(
                    textDirection: TextDirection.rtl,
                    child: child!,
                  ),
                ),
                home: RepaintBoundary(
                  key: _boundaryKey,
                  child: Scaffold(
                    backgroundColor: theme.colorScheme.surface,
                    body: BlocProvider<TextBookBloc>.value(
                      value: bloc,
                      child: TocViewer(
                        lines: lines,
                        focusNode: focus,
                        closeLeftPaneCallback: () {},
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            await tester.enterText(find.byType(TextField), 'לה ב');
            await tester.pump(const Duration(milliseconds: 221));
            await tester.pumpAndSettle();
            focus.unfocus();
            await tester.pumpAndSettle();
            final titles = tester
                .widgetList<NavTreeTile>(find.byType(NavTreeTile))
                .map((tile) => tile.title)
                .toList();
            expect(titles, phase == 'before' ? isEmpty : ['דף לה:']);
            expect(
              source.tableOfContents.single.children.map(
                (entry) => entry.index,
              ),
              [34, 35, 36],
            );
            expect(tester.takeException(), isNull);
            final editable = tester.widget<EditableText>(
              find.byType(EditableText),
            );
            final widths = [
              _textWidth('אאאא', editable.style),
              _textWidth('וווו', editable.style),
            ];
            expect(
              (widths[0] - widths[1]).abs(),
              greaterThan(0.5),
              reason: 'The actual query style must use a readable Hebrew font, not Ahem.',
            );
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(_boundaryKey),
            );
            await tester.runAsync(() async {
              final image = await boundary.toImage(pixelRatio: 1);
              try {
                final rgba = (await image.toByteData(
                  format: ui.ImageByteFormat.rawRgba,
                ))!.buffer.asUint8List();
                expect(image.width, width.toInt());
                expect(image.height, 800);
                for (var i = 3; i < rgba.length; i += 4) {
                  if (rgba[i] != 255) {
                    fail('Capture contains a transparent pixel.');
                  }
                }
                final png = (await image.toByteData(
                  format: ui.ImageByteFormat.png,
                ))!.buffer.asUint8List();
                final name = '$phase-$mode-${width.toInt()}';
                await Directory(outputPath).create(recursive: true);
                await File('$outputPath/$name.png').writeAsBytes(png);
                await File('$outputPath/$name.json').writeAsString(
                  jsonEncode({
                    'phase': phase,
                    'theme': mode,
                    'width': width,
                    'height': 800,
                    'textScale': 1.3,
                    'query': editable.controller.text,
                    'visibleTitles': titles,
                    'queryFontFamily': editable.style.fontFamily,
                    'fontWidthWitness': widths,
                    'alpha': 255,
                    'settings': 'MemoryCacheProvider',
                    'source': 'Synthetic TOC; actual TocViewer, no app profile or book database opened',
                  }),
                );
              } finally {
                image.dispose();
              }
            });
          } catch (error, stack) {
            debugPrint(
              'TOC capture body failed before cleanup: $error\n$stack',
            );
            rethrow;
          } finally {
            debugDisableShadows = oldShadows;
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
            lines.dispose();
            focus.dispose();
            await _drainClose(tester, bloc.close());
          }
        },
        skip: !engineReady,
        variant: TargetPlatformVariant.only(goldenPlatform),
      );
    }
  }
}
