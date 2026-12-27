import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/widgets/misc/expanding_chevron.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/toc_navigator_screen.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import '../../support/search_engine_test_init.dart';

import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/widgets/navigation/nav_tree_collapse_all_button.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';

part 'toc_navigator_active_entry_cases.dart';
part 'toc_navigator_basics_cases.dart';
part 'toc_navigator_search_cases.dart';
part 'toc_navigator_virtual_tree_cases.dart';

/// Bloc בדיקה שמאפשר emit ידני של states ל-TocViewer.
/// מאפשר לאמת ש-buildWhen מסנן emits לא רלוונטיים — ההגנה המרכזית של
/// commit 5ca70f2 מפני O(n²) ב-TOC navigator.
class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  void emitState(TextBookState newState) => emit(newState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// בונה רשימת TOC אמיתית עם רמה+ילדים, בגודל בקרה (להצלחה ולכישלון של הסף).
List<TocEntry> _buildLargeToc({required int simanim, required int seifim}) {
  return List.generate(simanim, (s) {
    final base = s * (seifim + 1);
    final parent = TocEntry(text: 'siman $s', index: base, level: 1);
    for (var i = 0; i < seifim; i++) {
      parent.children.add(
        TocEntry(text: 'seif $i', index: base + 1 + i, level: 2),
      );
    }
    return parent;
  });
}

/// ה-TOC האמיתי של "מיקרופדיה תלמודית" (ספר 7414): שורש, 600 ערכי רמה 2
/// ותת-העץ המלא של הראשון, שנפתח כברירת מחדל.
List<TocEntry> _loadMikropediaToc() {
  final json = jsonDecode(
    File('test/fixtures/toc/mikropedia_talmudit_toc.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final roots = <TocEntry>[];
  final stack = <TocEntry>[];
  for (final row in json['entries'] as List) {
    final [int level, int line, String text] = row as List;
    while (stack.isNotEmpty && stack.last.level >= level) {
      stack.removeLast();
    }
    final parent = stack.isEmpty ? null : stack.last;
    final entry = TocEntry(
      text: text,
      index: line,
      level: level,
      parent: parent,
    );
    (parent?.children ?? roots).add(entry);
    stack.add(entry);
  }
  return roots;
}

TextBookLoaded _loadedState({
  required List<TocEntry> toc,
  required List<int> visibleIndices,
  int? selectedIndex,
  bool showLeftPane = true,
}) {
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: showLeftPane,
    content: const ['שורה א', 'שורה ב', 'שורה ג'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: toc,
    removeNikud: false,
    visibleIndices: visibleIndices,
    selectedIndex: selectedIndex,
    searchText: '',
  );
}

Widget _wrap(Widget child, TextBookBloc bloc) {
  return MaterialApp(
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: BlocProvider<TextBookBloc>.value(
          value: bloc,
          child: SizedBox(width: 400, height: 800, child: child),
        ),
      ),
    ),
  );
}

// #2552: גלילה לערך מתחת לתצוגה מעגנת את הרשימה ב-0.85; כיווץ אחריה
// הצמיד את הפריט האחרון לעוגן הזה והשאיר רווח ריק מעליו.
Future<void> pumpAnchoredFarBelowThenAtTop(
  WidgetTester tester,
  List<TocEntry> toc,
) async {
  final initial = _loadedState(toc: toc, visibleIndices: const [0]);
  final bloc = _TestTextBookBloc(initial);
  addTearDown(bloc.close);
  final focusNode = FocusNode();
  addTearDown(focusNode.dispose);
  await tester.pumpWidget(
    _wrap(
      TocViewer(
        lines: LineScrollController(),
        closeLeftPaneCallback: () {},
        focusNode: focusNode,
      ),
      bloc,
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byType(ScrollablePositionedList), findsOneWidget);

  bloc.emitState(initial.copyWith(visibleIndices: [toc.first.index + 120]));
  await tester.pump();
  for (var i = 0; i < 6; i++) {
    tester.binding.scheduleFrame();
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
  expect(find.text('siman 0'), findsNothing);

  for (var i = 0; i < 20 && find.text('siman 0').evaluate().isEmpty; i++) {
    await tester.drag(
      find.byType(ScrollablePositionedList),
      const Offset(0, 2000),
    );
    await tester.pumpAndSettle();
  }
  await tester.drag(
    find.byType(ScrollablePositionedList),
    const Offset(0, 2000),
  );
  await tester.pumpAndSettle();
  expect(find.text('siman 0'), findsOneWidget);
}

void expectFirstRowAtTop(WidgetTester tester) {
  final list = tester.getRect(find.byType(ScrollablePositionedList));
  final row = tester.getRect(find.text('siman 0'));
  expect(row.top, lessThan(list.top + list.height * 0.2));
}

Future<void> main() async {
  // חיפוש הכותרות מנרמל את השאילתה דרך מנוע ה-Rust; הטסט המסומן מדולג
  // כשאין build נייטיבי זמין.
  final engineReady = await tryInitSearchEngine();

  TestWidgetsFlutterBinding.ensureInitialized();

  _basicTests(engineReady);

  _searchTests(engineReady);

  _activeEntryTests(engineReady);

  _virtualTreeTests(engineReady);
}

const _expansionMenuTooltip = 'הרחבה וכיווץ של הכותרות';

/// בוחר פעולה בתפריט הרמות שבכותרת העץ.
Future<void> _chooseExpansion(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip(_expansionMenuTooltip));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

/// השדה בלשונית הניווט גלוי גם לפני שהוזנה שאילתה.
Future<void> _typeInSearch(WidgetTester tester, String text) async {
  expect(find.byType(TextField).hitTestable(), findsOneWidget);
  await tester.enterText(find.byType(TextField), text);
}
