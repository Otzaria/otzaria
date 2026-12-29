import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/toc_expansion_settings.dart';
import 'package:otzaria/text_book/view/toc_navigator_screen.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

TextBookLoaded _state({bool headings = false}) {
  final book = TextBook(title: 'ריטב״א על עירובין');
  final root = TocEntry(text: book.title, index: 0, level: 1);
  final chapter = TocEntry(text: 'פרק כא', index: 30, level: 2, parent: root);
  chapter.children = [
    TocEntry(text: 'פסוק בראשית', index: 31, level: 3, parent: chapter),
    TocEntry(text: 'פסוק ב', index: 32, level: 3, parent: chapter),
  ];
  root.children = headings
      ? [chapter]
      : [
          TocEntry(text: 'דף לה.', index: 34, level: 2, parent: root),
          TocEntry(text: 'דף לה:', index: 35, level: 2, parent: root),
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

Future<void> _withViewer(
  WidgetTester tester,
  Future<void> Function(List<int> navigations, TextBookLoaded source) body, {
  bool headings = false,
}) async {
  await Settings.init(cacheProvider: MemoryCacheProvider());
  TocExpansionSettings.reload();
  final source = _state(headings: headings);
  final bloc = StubTextBookBloc(source);
  final focus = FocusNode();
  final navigations = <int>[];
  final lines = LineScrollController()
    ..externalNavigator = (line) async => navigations.add(line);
  try {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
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
    await body(navigations, source);
  } catch (error, stack) {
    debugPrint('TOC fixture body failed before cleanup: $error\n$stack');
    rethrow;
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    lines.dispose();
    focus.dispose();
    await _drainBlocClose(tester, bloc.close());
  }
}

Future<void> _drainBlocClose(WidgetTester tester, Future<void> pending) async {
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
      fail('TOC fixture Bloc.close did not complete.');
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

List<String> _visibleTitles(WidgetTester tester) => tester
    .widgetList<NavTreeTile>(find.byType(NavTreeTile))
    .map((tile) => tile.title)
    .toList();

Future<void> _search(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(TextField), query);
  await tester.pump(const Duration(milliseconds: 221));
  await tester.pumpAndSettle();
}

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'issue #8327 Enter opens the matching verse instead of its chapter',
    (tester) async {
      await _withViewer(tester, (navigations, source) async {
        await _search(tester, 'כא, ב');
        expect(_visibleTitles(tester), ['פרק כא', 'פרק כא, פסוק ב']);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(navigations, [32]);
      }, headings: true);
    },
    skip: !engineReady,
  );

  testWidgets(
    'issue #6457 navigation finds amud bet and opens its original line',
    (
      tester,
    ) async {
      await _withViewer(tester, (navigations, source) async {
        expect(_visibleTitles(tester), ['דף לה.', 'דף לה:']);
        await _search(tester, 'לה ב');
        expect(_visibleTitles(tester), ['דף לה:']);
        await tester.tap(find.text('דף לה:'));
        await tester.pumpAndSettle();
        expect(navigations, [35]);
        expect(
          source.tableOfContents.single.children.map((entry) => entry.text),
          [
            'דף לה.',
            'דף לה:',
          ],
        );
      });
    },
    skip: !engineReady,
  );

  testWidgets(
    'issue #6457 first amud opens with Enter and clearing restores the tree',
    (
      tester,
    ) async {
      await _withViewer(tester, (navigations, source) async {
        await _search(tester, 'לה א');
        expect(_visibleTitles(tester), ['דף לה.']);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(navigations, [34]);
        await _search(tester, 'לה ב');
        expect(_visibleTitles(tester), ['דף לה:']);
        await _search(tester, '');
        expect(_visibleTitles(tester), ['דף לה.', 'דף לה:']);
        expect(navigations, [34]);
        expect(
          source.tableOfContents.single.children.map((entry) => entry.index),
          [
            34,
            35,
          ],
        );
      });
    },
    skip: !engineReady,
  );
}
