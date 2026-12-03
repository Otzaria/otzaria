import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/view/search_results_layout.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:path/path.dart' as p;

import 'golden_fonts.dart';
import 'personal_notes_search_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final output = Platform.environment['ISSUE2167_STAGE2_SCREENSHOTS'] ?? '';
  final before = Platform.environment['ISSUE2167_STAGE2_BEFORE'] == '1';
  final diagnostic = Platform.environment['ISSUE2167_STAGE2_DIAGNOSTIC'] == '1';
  setUpAll(() async {
    await loadGoldenFonts();
    // The shared golden helper loads the UI and icons. Notes use the same
    // selected reading font as book results, which must also be loaded here.
    const family = AppFonts.defaultFont;
    final loader = FontLoader(family)
      ..addFont(rootBundle.load(AppFonts.fontPaths[family]!))
      ..addFont(rootBundle.load(AppFonts.boldFontPaths[family]!));
    await loader.load();
    TextPainter measure(String text, String fontFamily) => TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontFamily: fontFamily, fontSize: 24),
      ),
      textDirection: TextDirection.rtl,
    )..layout();
    final narrow = measure('יייי', family);
    final wide = measure('ממממ', family);
    final uiNarrow = measure('יייי', goldenUiFontFamily);
    final uiWide = measure('ממממ', goldenUiFontFamily);
    try {
      expect(
        narrow.width,
        lessThan(wide.width),
        reason: 'The bundled Hebrew reading font must replace uniform Ahem squares.',
      );
      expect(
        uiNarrow.width,
        lessThan(uiWide.width),
        reason: 'The shared golden UI font must also have real Hebrew glyphs.',
      );
      if (output.isNotEmpty) {
        await Directory(output).create(recursive: true);
        await File(p.join(output, 'reading-font-evidence.json')).writeAsString(
          '${jsonEncode({'family': family, 'regular': AppFonts.fontPaths[family], 'bold': AppFonts.boldFontPaths[family], 'narrowWidth': narrow.width, 'wideWidth': wide.width, 'uiFamily': goldenUiFontFamily, 'uiNarrowWidth': uiNarrow.width, 'uiWideWidth': uiWide.width})}\n',
        );
      }
    } finally {
      narrow.dispose();
      wide.dispose();
      uiNarrow.dispose();
      uiWide.dispose();
    }
  });

  for (final palette in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1200.0]) {
      testWidgets(
        'global note search visual $palette ${width.toInt()} RTL1.3',
        (tester) async {
          final host = PersonalNotesSearchHost();
          await tester.runAsync(host.initialize);
          try {
            await tester.runAsync(
              () => host.database.batchInsertNotes([
                searchFixtureNote(
                  'a-general',
                  '${List.filled(60, 'דברי פתיחה').join(' ')} תּוֹרָה ולימוד: בירור אישי שנשמר בזמן העיון, עם הסבר והקשר להמשך הלימוד.',
                ),
                searchFixtureNote(
                  'b-book',
                  'תורה ולימוד: כאן מופיעה מסקנה שנכתבה במהלך העיון בספר.',
                  book: 'ספר לימוד',
                  line: 12,
                ),
                searchFixtureNote(
                  'c-missing',
                  'תורה ולימוד: הערה אישית שנשמרה גם כאשר מקור הספר אינו זמין.',
                  book: 'מקור חסר',
                ),
                searchFixtureNote('other', 'הערה בנושא אחר'),
              ]),
            );
            await host.mount(
              tester,
              width: width,
              palette: palette,
              initialQuery: 'תורה ולימוד',
            );
            await waitForPersonalNotesUi(
              tester,
              () =>
                  !host.search.state.isLoading &&
                  host.engine.lastRequest != null,
            );
            if (before) {
              expect(
                find.byKey(const ValueKey('personal-notes-search-toggle')),
                findsNothing,
              );
              expect(find.text('הערות אישיות (3)'), findsNothing);
            } else {
              expect(host.settings.state.fontFamily, AppFonts.defaultFont);
              await waitForPersonalNotesUi(
                tester,
                () => find.text('הערות אישיות (3)').evaluate().isNotEmpty,
              );
              expect(
                find
                    .byKey(const ValueKey('personal-notes-search-toggle'))
                    .hitTestable(),
                findsOneWidget,
              );
              const phrase = 'תּוֹרָה ולימוד';
              final rich = find.byWidgetPredicate(
                (widget) =>
                    widget is RichText &&
                    widget.text.toPlainText().contains(phrase),
              );
              expect(rich, findsOneWidget);
              final paragraph = tester.renderObject<RenderParagraph>(rich);
              final snippetText = tester.widget<Text>(
                find.byKey(const ValueKey('personal-note-snippet-a-general')),
              );
              expect(
                snippetText.textSpan!.style!.fontFamily,
                AppFonts.defaultFont,
              );
              final start = paragraph.text.toPlainText().indexOf(phrase);
              final bounds = tester.getRect(
                find.byKey(const ValueKey('personal-note-result-a-general')),
              );
              final boxes = paragraph.getBoxesForSelection(
                TextSelection(
                  baseOffset: start,
                  extentOffset: start + phrase.length,
                ),
              );
              expect(boxes, isNotEmpty);
              for (final box in boxes) {
                final rect = box.toRect().shift(
                  paragraph.localToGlobal(Offset.zero),
                );
                expect(rect.top, greaterThanOrEqualTo(bounds.top));
                expect(rect.bottom, lessThanOrEqualTo(bounds.bottom));
                expect(rect.bottom, lessThanOrEqualTo(900));
              }
            }
            await tester.pumpAndSettle();
            if (diagnostic) {
              await _recordLayoutDiagnostic(tester, host, output, before);
            }
            expect(host.search.state.totalResults, 0);
            expect(tester.takeException(), isNull);
            final boundary =
                host.boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              try {
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                final file = File(
                  p.join(
                    output,
                    '${before ? 'before' : 'after'}-$palette-${width.toInt()}.png',
                  ),
                );
                await file.parent.create(recursive: true);
                await file.writeAsBytes(bytes!.buffer.asUint8List());
              } finally {
                image.dispose();
              }
            });
          } finally {
            await host.dispose(tester);
          }
        },
        skip: output.isEmpty,
        timeout: const Timeout(Duration(seconds: 65)),
        variant: TargetPlatformVariant.only(goldenPlatform),
      );
    }
  }
}

Future<void> _recordLayoutDiagnostic(
  WidgetTester tester,
  PersonalNotesSearchHost host,
  String output,
  bool before,
) async {
  List<double>? bounds(Finder finder) {
    if (finder.evaluate().isEmpty) return null;
    final rect = tester.getRect(finder.first);
    return [rect.left, rect.top, rect.width, rect.height];
  }

  final facetAlign = find.descendant(
    of: find.byType(SearchResultsLayout),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Align &&
          widget.widthFactor != null &&
          widget.child is SizedBox &&
          (widget.child as SizedBox).width == 500,
    ),
  );
  final facetChild = find.descendant(
    of: facetAlign,
    matching: find.byWidgetPredicate(
      (widget) => widget is SizedBox && widget.width == 500,
    ),
  );
  final facetTitle = find.text('ספריית אוצריא');
  final card = find.byKey(const ValueKey('personal-note-result-a-general'));
  final snippet = find.byWidgetPredicate(
    (widget) =>
        widget is RichText &&
        widget.text.toPlainText().contains('תּוֹרָה ולימוד'),
  );
  final point = snippet.evaluate().isEmpty
      ? const Offset(180, 180)
      : tester.getCenter(snippet.first);
  final data = {
    'before': before,
    'query': host.search.state.searchQuery,
    'isLoading': host.search.state.isLoading,
    'leftPaneOpen': host.tab.isLeftPaneOpen.value,
    'frameSettled': !tester.binding.hasScheduledFrame,
    'surface': bounds(find.byKey(host.boundaryKey)),
    'facetAlign': bounds(facetAlign),
    'facetChild': bounds(facetChild),
    'facetTitle': bounds(facetTitle),
    'facetTitleHitTestable': facetTitle.hitTestable().evaluate().length,
    'noteCard': bounds(card),
    'noteSnippet': bounds(snippet),
    'noteSnippetHitTestable': snippet.hitTestable().evaluate().length,
    'point': [point.dx, point.dy],
    'hitPath': tester
        .hitTestOnBinding(point)
        .path
        .map((entry) => entry.target.runtimeType.toString())
        .take(20)
        .toList(),
    'notesHeadings': tester
        .widgetList<Text>(find.byType(Text))
        .map((widget) => widget.data ?? '')
        .where((text) => text.startsWith('הערות אישיות'))
        .toList(),
  };
  await tester.runAsync(() async {
    await Directory(output).create(recursive: true);
    await File(p.join(output, 'layout-diagnostic.json')).writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(data)}\n',
    );
  });
}
