import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/commentary_scroll_request.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/utils/toc_section_range.dart';
import 'package:otzaria/text_book/utils/commentators_context_menu.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/commentary/commentary_content.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';

const _bookTitle = 'ספר בדיקת ניווט';
const _commentators = [
  'מפרש א',
  'מפרש ב',
  'מפרש ג',
  'מפרש ד',
  'מפרש ה',
  'מפרש ו',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    LibraryProviderManager.instance.resetForTesting();
    Link.clearContentCache();
  });
  tearDown(() {
    LibraryProviderManager.instance.resetForTesting();
    Link.clearContentCache();
  });

  for (final appearance in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1000.0]) {
      testWidgets('מפרש פעיל אחרון: $appearance, רוחב $width, RTL וטקסט1.3', (
        tester,
      ) async {
        final harness = await _pump(
          tester,
          appearance: appearance,
          width: width,
        );
        final before = List<String>.of(harness.bloc.loaded.activeCommentators);
        expect(_titleVisible(tester, 0, _commentators.last), isFalse);

        await _pick(tester, 0, _commentators.last);
        await _frames(tester);

        expect(_titleVisible(tester, 0, _commentators.last), isTrue);
        expect(harness.bloc.loaded.activeCommentators, before);
        expect(harness.bloc.loaded.selectedIndices, {0});
        expect(harness.paneRequests, isEmpty);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('בחירת מפרש שטרם סומן מוסיפה אותו וגוללת בכרטיס קיים', (
    tester,
  ) async {
    final active = _commentators.take(_commentators.length - 1).toList();
    final harness = await _pump(tester, activeCommentators: active);
    expect(_card(0), findsOneWidget);
    expect(_titleVisible(tester, 0, _commentators.last), isFalse);

    await _pick(tester, 0, _commentators.last);
    await _frames(tester);

    expect(harness.bloc.loaded.activeCommentators, _commentators);
    expect(_titleVisible(tester, 0, _commentators.last), isTrue);
  });

  testWidgets('exclusive selection reveals the chosen commentator below', (
    tester,
  ) async {
    final harness = await _pump(tester, linksLoaded: false);
    expect(_card(0), findsNothing);

    final entries = await _children(tester, 0);
    final exclusive = entries.singleWhere(
      (entry) => entry.label == 'הצג רק מפרש אחד (נשמר לספר)',
    );
    final target = _commentators.last;
    final choice = exclusive.children!.singleWhere(
      (entry) => entry.label == target,
    );
    expect(choice.enabled, isTrue);
    choice.onTap!();
    await _frames(tester, 8);
    expect(harness.bloc.loaded.activeCommentators, [target]);
    expect(_card(0), findsNothing);

    harness.bloc.publishLinks(harness.links);
    await _frames(tester);

    expect(_titleVisible(tester, 0, target), isTrue);
    expect(harness.bloc.loaded.activeCommentators, [target]);
    expect(harness.bloc.loaded.selectedIndices, {0});
    expect(harness.paneRequests, isEmpty);
  });

  testWidgets('בחירת מפרש מכווץ פותחת אותו בלי לשנות את סדר הבחירה', (
    tester,
  ) async {
    final harness = await _pump(tester);
    tester.state<CommentaryListBaseState>(_cardList(0)).toggleAllExpanded();
    await _frames(tester);
    final target = harness.links.firstWhere(
      (link) => link.index1 == 1 && link.path2 == '${_commentators.last}.txt',
    );
    final firstItem = ValueKey(commentaryLinkKey(target));
    final contentItem = find.descendant(
      of: _card(0),
      matching: find.byWidgetPredicate(
        (widget) => widget is CommentaryContent && widget.key == firstItem,
      ),
    );
    expect(contentItem, findsNothing);

    await _pick(tester, 0, _commentators.last);
    await _frames(tester);

    expect(_titleVisible(tester, 0, _commentators.last), isTrue);
    expect(harness.bloc.loaded.activeCommentators, _commentators);
    expect(contentItem, findsOneWidget);
  });

  testWidgets('יעד נשמר עד שנבנה הכרטיס אחרי טעינת קישורי הפסקה', (
    tester,
  ) async {
    final harness = await _pump(tester, linksLoaded: false);
    expect(_card(0), findsNothing);

    await _pick(tester, 0, _commentators.last);
    await _frames(tester, 8);
    expect(_card(0), findsNothing);
    harness.bloc.publishLinks(harness.links);
    await _frames(tester);

    expect(_titleVisible(tester, 0, _commentators.last), isTrue);
    expect(harness.bloc.loaded.activeCommentators, _commentators);
  });

  testWidgets('יעד בכרטיס קיים ממתין לתוכן המפרשים', (tester) async {
    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final harness = await _pump(tester, contentReady: gate.future);
    await _pick(tester, 0, _commentators.last);
    await _frames(tester, 3);
    expect(harness.provider.contentReads, greaterThan(0));
    expect(gate.isCompleted, isFalse);
    gate.complete();
    await _frames(tester);

    expect(_titleVisible(tester, 0, _commentators.last), isTrue);
    expect(harness.bloc.loaded.selectedIndex, 0);
  });

  testWidgets('אותו מפרש בשתי פסקאות מנווט רק בכרטיס שורת המקור', (
    tester,
  ) async {
    final harness = await _pump(tester, selectedLines: {0, 1}, primaryLine: 1);
    final first = tester.state<CommentaryListBaseState>(_cardList(0));
    first.scrollToCommentator(_commentators[1], sourceLine: 0);
    await _frames(tester);
    final before = _innerPosition(tester, 0);

    await _pick(tester, 1, _commentators.last);
    await _frames(tester);

    expect(_titleVisible(tester, 1, _commentators.last), isTrue);
    expect(_innerPosition(tester, 0), closeTo(before, 0.5));
    expect(harness.bloc.loaded.selectedIndices, {0, 1});
  });

  testWidgets('מפרש שאין לו תוכן בפסקה אינו מוצע בתפריט שלה', (
    tester,
  ) async {
    await _pump(tester, omittedTitle: _commentators.last);
    final before = _innerPosition(tester, 0);
    final entries = await _children(tester, 0);

    expect(
      entries.where((entry) => entry.label == _commentators.last),
      isEmpty,
    );
    expect(_innerPosition(tester, 0), closeTo(before, 0.5));
  });

  testWidgets('תפריט ישן אינו מקפיץ כרטיס כשהקישור למפרש כבר נעלם', (
    tester,
  ) async {
    final harness = await _pump(tester);
    final entry = (await _children(tester, 0)).singleWhere(
      (entry) => entry.label == _commentators.last,
    );
    harness.bloc.publishLinks([
      for (final link in harness.links)
        if (link.path2 != '${_commentators.last}.txt') link,
    ]);
    await _frames(tester);
    final inner = _innerPosition(tester, 0);
    final outer = harness.tab.lines.itemController.scrollController!.offset;

    entry.onTap!();
    await _frames(tester);

    expect(_innerPosition(tester, 0), closeTo(inner, 0.5));
    expect(
      harness.tab.lines.itemController.scrollController!.offset,
      closeTo(outer, 0.5),
    );
    expect(tester.takeException(), isNull);
  });

  for (final label in [
    'הצג את כל ראשונים',
    'הצג את כל המפרשים על פסקה זו',
  ]) {
    testWidgets('$label מבטל יעד יחיד ממתין ואינו בוחר מפרש לגלילה', (
      tester,
    ) async {
      final harness = await _pump(tester, linksLoaded: false);
      await _pick(tester, 0, _commentators.last);
      await _pick(tester, 0, label);
      await _frames(tester, 2);
      expect(harness.bloc.loaded.activeCommentators, isEmpty);
      await _pick(tester, 0, label);
      harness.bloc.publishLinks(harness.links);
      await _frames(tester);

      expect(_titleVisible(tester, 0, _commentators.first), isTrue);
      expect(_titleVisible(tester, 0, _commentators.last), isFalse);
      expect(harness.bloc.loaded.activeCommentators, _commentators);
    });
  }

  testWidgets('בחירה בפסקה אחרת מבטלת יעד שעוד ממתין לכרטיס', (
    tester,
  ) async {
    final harness = await _pump(tester, linksLoaded: false);
    await _pick(tester, 0, _commentators.last);
    harness.bloc.selectLine(1);
    await _frames(tester, 3);
    harness.bloc.publishLinks(harness.links);
    await _frames(tester);
    harness.bloc.selectLine(0);
    await _frames(tester);

    expect(_titleVisible(tester, 0, _commentators.first), isTrue);
    expect(_titleVisible(tester, 0, _commentators.last), isFalse);
  });

  testWidgets('ניווט משתמש מבטל יעד שעוד ממתין לכרטיס', (tester) async {
    final harness = await _pump(tester, linksLoaded: false);
    await _pick(tester, 0, _commentators.last);
    harness.tab.lines.beginUserNavigation();
    harness.bloc.publishLinks(harness.links);
    await _frames(tester);

    expect(_titleVisible(tester, 0, _commentators.first), isTrue);
    expect(_titleVisible(tester, 0, _commentators.last), isFalse);
  });

  testWidgets('פירוק הקורא בזמן המתנה לתוכן אינו מפעיל גלילה מאוחרת', (
    tester,
  ) async {
    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    await _pump(tester, contentReady: gate.future);
    await _pick(tester, 0, _commentators.last);
    await tester.pumpWidget(const SizedBox.shrink());
    gate.complete();
    await _frames(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(CommentaryListBase), findsNothing);
  });

  testWidgets('מסלול מפרשים בצד ממשיך למסור כותרת ושורת מקור להורה', (
    tester,
  ) async {
    final harness = await _pump(tester, below: false, primaryLine: 1);
    await _pick(tester, 1, _commentators.last);
    await _frames(tester);

    expect(harness.paneRequests, [(_commentators.last, null, 1)]);
    expect(harness.bloc.loaded.activeCommentators, _commentators);
    expect(find.byType(CommentaryListBase), findsNothing);
  });
  testWidgets('כותרת בלי קישור עצמי מגיעה לכרטיס המפרש ושומרת את כל היחידה', (
    tester,
  ) async {
    final harness = await _pump(
      tester,
      body: _sectionContent(4),
      tableOfContents: _sectionToc(4),
      commentaryLines: [2, 3],
    );
    await _pick(tester, 0, _commentators.last);
    await _frames(tester);
    expect(_card(0), findsNothing);
    expect(
      _titleVisible(tester, 2, _commentators.last),
      isTrue,
      reason: _titleGeometry(tester, 2, _commentators.last),
    );
    expect(harness.bloc.loaded.selectedIndex, 0);
    expect(harness.bloc.loaded.selectedIndices, {0, 1, 2, 3, 4});
    expect(harness.bloc.loaded.activeCommentators, _commentators);
  });

  testWidgets('כותרת בוחרת את מקור המפרש המבוקש ולא את הכרטיס הראשון', (
    tester,
  ) async {
    final links = [
      ..._linksForLines([1], omittedTitle: _commentators.last),
      ..._linksForLines([3]),
    ];
    final harness = await _pump(
      tester,
      body: _sectionContent(4),
      tableOfContents: _sectionToc(4),
      suppliedLinks: links,
    );
    await _pick(tester, 0, _commentators.last);
    await _frames(tester);
    expect(_titleVisible(tester, 3, _commentators.last), isTrue);
    expect(harness.bloc.loaded.selectedIndex, 0);
    expect(harness.bloc.loaded.selectedIndices, {0, 1, 2, 3, 4});
  });

  testWidgets('מפרש יחידה שמחוץ למסך נבנה בלי להחליף את בחירת הכותרת', (
    tester,
  ) async {
    final harness = await _pump(
      tester,
      body: _sectionContent(64, longLines: true),
      tableOfContents: _sectionToc(64),
      commentaryLines: [60, 62],
    );
    expect(_card(60), findsNothing);
    await _pick(tester, 0, _commentators.last);
    await _frames(tester, 40);
    expect(_titleVisible(tester, 60, _commentators.last), isTrue);
    expect(harness.bloc.loaded.selectedIndex, 0);
    expect(harness.bloc.loaded.selectedIndices, hasLength(65));
    expect(harness.bloc.loaded.selectedIndices, containsAll([0, 60, 64]));
    expect(harness.bloc.loaded.selectedIndices, isNot(contains(65)));
  });

  testWidgets('מטמון היחידה שומר מקור עד להגעת קישורי הכרטיס', (
    tester,
  ) async {
    final harness = await _pump(
      tester,
      body: _sectionContent(4),
      tableOfContents: _sectionToc(4),
      commentaryLines: [2, 3],
      linksLoaded: false,
    );
    await _pick(tester, 0, _commentators.last);
    await _frames(tester, 8);
    expect(_card(2), findsNothing);
    harness.bloc.publishLinks(harness.links);
    await _frames(tester);
    expect(
      _titleVisible(tester, 2, _commentators.last),
      isTrue,
      reason: _titleGeometry(tester, 2, _commentators.last),
    );
    expect(harness.bloc.loaded.selectedIndex, 0);
    expect(harness.bloc.loaded.selectedIndices, {0, 1, 2, 3, 4});
  });

  testWidgets('הערות של יחידה מגיעות לשורת ההערה ולא לכותרת הריקה', (
    tester,
  ) async {
    final notes = BookNotesBuilder()..add(3, 0, 'א', 'הערה על שורת הצאצא');
    final harness = await _pump(
      tester,
      body: _sectionContent(4),
      tableOfContents: _sectionToc(4),
      suppliedLinks: const [],
      commentators: const [kNotesCommentatorTitle],
      bookNotes: notes.build(),
    );
    await _pick(tester, 0, kNotesCommentatorTitle);
    await _frames(tester);
    expect(_card(0), findsNothing);
    expect(_card(3), findsOneWidget);
    expect(
      _titleVisible(tester, 3, kNotesCommentatorTitle),
      isTrue,
      reason: _titleGeometry(tester, 3, kNotesCommentatorTitle),
    );
    expect(harness.bloc.loaded.selectedIndex, 0);
    expect(harness.bloc.loaded.selectedIndices, {0, 1, 2, 3, 4});
  });

  testWidgets('הצג הכול של יחידה מבטל יעד ממתין בלי לגלול למפרש יחיד', (
    tester,
  ) async {
    final harness = await _pump(
      tester,
      body: _sectionContent(4),
      tableOfContents: _sectionToc(4),
      commentaryLines: [2],
      linksLoaded: false,
    );
    await _pick(tester, 0, _commentators.last);
    await _pick(tester, 0, 'הצג את כל המפרשים על קטע זה');
    await _pick(tester, 0, 'הצג את כל המפרשים על קטע זה');
    harness.bloc.publishLinks(harness.links);
    await _frames(tester);
    expect(_titleVisible(tester, 2, _commentators.first), isTrue);
    expect(_titleVisible(tester, 2, _commentators.last), isFalse);
    expect(harness.bloc.loaded.selectedIndex, 0);
    expect(harness.bloc.loaded.selectedIndices, {0, 1, 2, 3, 4});
  });

  testWidgets('בחירה חדשה מבטלת בקשת כותרת לפני שהקישורים מגיעים', (
    tester,
  ) async {
    final harness = await _pump(
      tester,
      body: _sectionContent(4),
      tableOfContents: _sectionToc(4),
      commentaryLines: [2],
      linksLoaded: false,
    );
    await _pick(tester, 0, _commentators.last);
    harness.bloc.selectLine(1);
    await _frames(tester, 2);
    harness.bloc.publishLinks(harness.links);
    harness.bloc.add(const SelectHeadingSection(0));
    await _frames(tester);
    expect(_titleVisible(tester, 2, _commentators.first), isTrue);
    expect(_titleVisible(tester, 2, _commentators.last), isFalse);
    expect(harness.bloc.loaded.selectedIndex, 0);
  });
}

Finder _card(int line) => find.byKey(ValueKey('commentary_card_$line'));

Finder _cardList(int line) =>
    find.descendant(of: _card(line), matching: find.byType(CommentaryListBase));

double _innerPosition(WidgetTester tester, int line) => tester
    .state<ScrollableState>(
      find.descendant(of: _card(line), matching: find.byType(Scrollable)).first,
    )
    .position
    .pixels;

bool _titleVisible(WidgetTester tester, int line, String title) {
  final label = find.descendant(of: _card(line), matching: find.text(title));
  if (label.evaluate().isEmpty) return false;
  // Notes use SingleChildScrollView; regular commentary uses a positioned list.
  // Their actual Scrollable viewport is the clipping boundary in both cases.
  final list = find.descendant(
    of: _card(line),
    matching: find.byType(Scrollable),
  );
  if (list.evaluate().isEmpty) return false;
  final screen =
      Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
  final viewport = tester.getRect(list.first).intersect(screen);
  final target = tester.getRect(label.first);
  return target.top >= viewport.top - 8 && target.bottom <= viewport.bottom + 8;
}

String _titleGeometry(WidgetTester tester, int line, String title) {
  final card = _card(line);
  final label = find.descendant(of: card, matching: find.text(title));
  final scrollable = find.descendant(
    of: card,
    matching: find.byType(Scrollable),
  );
  Rect? bounds(Finder finder) =>
      finder.evaluate().isEmpty ? null : tester.getRect(finder.first);
  return 'card=${bounds(card)}, title=${bounds(label)}, '
      'viewport=${bounds(scrollable)}, '
      'screen=${tester.view.physicalSize / tester.view.devicePixelRatio}';
}

Future<List<AppContextMenuEntry>> _children(
  WidgetTester tester,
  int line,
) async {
  final regionFinder = find
      .ancestor(
        of: find.byKey(ValueKey('html_${_bookTitle}_$line')),
        matching: find.byType(AppContextMenuRegion),
      )
      .first;
  List<AppContextMenuEntry> build() {
    final region = tester.widget<AppContextMenuRegion>(regionFinder);
    final entries = region.menuBuilder(
      tester.element(regionFinder),
      tester.getCenter(regionFinder),
    );
    final parent = entries.singleWhere(
      (entry) =>
          entry.label == kParagraphCommentatorsMenuLabel ||
          entry.label == kSectionCommentatorsMenuLabel,
    );
    return parent.children ?? parent.childrenBuilder?.call() ?? const [];
  }

  build();
  await _frames(tester, 3);
  return build();
}

Future<void> _pick(WidgetTester tester, int line, String title) async {
  final entry = (await _children(tester, line)).singleWhere(
    (entry) => entry.label == title,
  );
  expect(entry.enabled, isTrue);
  entry.onTap!();
  await tester.pump();
}

Future<void> _frames(WidgetTester tester, [int count = 24]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<_Harness> _pump(
  WidgetTester tester, {
  bool below = true,
  bool linksLoaded = true,
  Set<int>? selectedLines,
  int primaryLine = 0,
  String? omittedTitle,
  Future<void>? contentReady,
  String appearance = 'light',
  double width = 1000,
  List<String>? body,
  List<TocEntry> tableOfContents = const [],
  List<int> commentaryLines = const [0, 1],
  List<Link>? suppliedLinks,
  List<String> commentators = _commentators,
  List<String>? activeCommentators,
  BookNotes bookNotes = BookNotes.empty,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(tester.view.reset);
  final provider = _LibraryProvider(contentReady);
  LibraryProviderManager.instance.seedMappingsForTesting(
    mapping: {
      for (final title in _commentators)
        BookCompositeKey.create(title: title, categoryId: 1, fileType: 'txt'):
            provider,
    },
    providers: [provider],
  );
  final links =
      suppliedLinks ??
      _linksForLines(commentaryLines, omittedTitle: omittedTitle);
  final book = TextBook(title: _bookTitle);
  final content = body ?? [for (var i = 0; i < 30; i++) 'שורת מקור $i'];
  final loadedLinks = linksLoaded ? links : <Link>[];
  final bloc = _TextBookBloc(
    TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: content,
      fontSize: 18,
      showSplitView: !below,
      showPageShapeView: false,
      activeCommentators: activeCommentators ?? commentators,
      commentatorGroups: const [
        CommentatorGroup(title: 'ראשונים', commentators: _commentators),
      ],
      availableCommentators: commentators,
      links: loadedLinks,
      visibleLinks: const [],
      linksByLine: _byLine(loadedLinks),
      linksLoading: !linksLoaded,
      tableOfContents: tableOfContents,
      bookNotes: bookNotes,
      removeNikud: false,
      visibleIndices: const [0, 1],
      selectedIndex: primaryLine,
      selectedIndices: selectedLines ?? {primaryLine},
      searchText: '',
    ),
    _Repository(links),
  );
  final tab = TextBookTab(book: book, index: 0);
  final settings = StubSettingsBloc(SettingsState.initial());
  final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
  final requests = <(String, String?, int?)>[];
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
    tab.dispose();
    await bloc.close();
    await settings.close();
    await notes.close();
  });
  final brightness = appearance == 'dark' ? Brightness.dark : Brightness.light;
  final seed = appearance == 'white' ? Colors.white : Colors.blue;
  final theme = AppThemeData.light(
    AppThemeData.createColorScheme(seed, brightness),
    compactMenuMode: false,
    variant: appearance == 'white'
        ? AppThemeVariant.white
        : AppThemeVariant.standard,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      locale: const Locale('he', 'IL'),
      supportedLocales: const [Locale('he', 'IL')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(1.3),
        ),
        child: child!,
      ),
      home: MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: bloc),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
        ],
        child: Scaffold(
          body: CombinedView(
            data: content,
            openBookCallback: (_) {},
            openLeftPaneTab: (_, {searchText}) {},
            textSize: 18,
            showCommentaryAsExpansionTiles: below,
            onCommentaryPaneScrollRequested: (title, key, line) =>
                requests.add((title, key, line)),
            tab: tab,
          ),
        ),
      ),
    ),
  );
  await _frames(tester);
  return _Harness(bloc, tab, links, requests, provider);
}

List<String> _sectionContent(int end, {bool longLines = false}) => [
  for (var i = 0; i < end + 10; i++)
    if (i == 0)
      '<h2>יחידה ראשונה</h2>'
    else if (i == end + 1)
      '<h2>יחידה שנייה</h2>'
    else
      longLines ? 'שורת מקור $i. ' * 30 : 'שורת מקור $i',
];

List<TocEntry> _sectionToc(int end) => [
  TocEntry(text: 'יחידה ראשונה', index: 0, level: 2),
  TocEntry(text: 'יחידה שנייה', index: end + 1, level: 2),
];

List<Link> _linksForLines(Iterable<int> lines, {String? omittedTitle}) => [
  for (final line in lines)
    for (final title in _commentators)
      if (title != omittedTitle)
        for (var segment = 0; segment < 3; segment++)
          Link(
            heRef: 'קטע ${segment + 1}',
            index1: line + 1,
            path2: '$title.txt',
            index2: line * 3 + segment + 1,
            connectionType: LinkTypes.commentary,
            targetCategoryId: 1,
            targetFileType: 'txt',
          ),
];

Map<int, List<Link>> _byLine(List<Link> links) => {
  for (final line in links.map((link) => link.index1).toSet())
    line: links.where((link) => link.index1 == line).toList(),
};

class _Harness {
  _Harness(this.bloc, this.tab, this.links, this.paneRequests, this.provider);

  final _TextBookBloc bloc;
  final TextBookTab tab;
  final List<Link> links;
  final List<(String, String?, int?)> paneRequests;
  final _LibraryProvider provider;
}

class _TextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TextBookBloc(super.initialState, this.repository) {
    on<TextBookEvent>((event, emit) {
      final current = loaded;
      if (event is SelectHeadingSection) {
        final index = event.index;
        if (index == null) return;
        final section = headingSectionRange(
          tableOfContents: current.tableOfContents,
          content: current.content,
          index: index,
        );
        if (section != null) {
          emit(
            current.copyWith(
              selectedIndex: index,
              selectedIndices: {
                for (var i = section.start; i <= section.end; i++) i,
              },
            ),
          );
        }
      } else if (event is UpdateSelectedIndex && event.index != null) {
        emit(
          current.copyWith(
            selectedIndex: event.index,
            selectedIndices: {event.index!},
          ),
        );
      } else if (event is UpdateCommentators) {
        emit(
          current.copyWith(
            selectedIndex: current.selectedIndex,
            activeCommentators: event.commentators,
          ),
        );
      }
    });
  }

  TextBookLoaded get loaded => state as TextBookLoaded;

  void selectLine(int line) =>
      emit(loaded.copyWith(selectedIndex: line, selectedIndices: {line}));

  void publishLinks(List<Link> links) => emit(
    loaded.copyWith(
      selectedIndex: loaded.selectedIndex,
      links: links,
      linksByLine: _byLine(links),
      linksLoading: false,
    ),
  );

  @override
  final TextBookRepository repository;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repository implements TextBookRepository {
  _Repository(this.links);

  final List<Link> links;

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => [
    for (final link in links)
      if (link.index1 > startIndex && link.index1 <= endIndex + 1) link,
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LibraryProvider implements LibraryProvider {
  _LibraryProvider(this.contentReady);

  final Future<void>? contentReady;
  int contentReads = 0;

  @override
  String get displayName => 'Fake';

  @override
  bool get isInitialized => true;

  @override
  int get priority => 0;

  @override
  String get providerId => 'fake';

  @override
  String get sourceIndicator => 'T';

  @override
  Future<Library> buildLibraryCatalog(
    Map<String, Map<String, dynamic>> metadata,
    String rootPath,
  ) async => throw UnimplementedError();

  @override
  Future<List<Link>> getAllLinksForBook(
    String title,
    int categoryId,
    String fileType,
  ) async => const [];

  @override
  Future<Set<String>> getAvailableBookTitles() async => {
    for (final title in _commentators) '$title|1|txt',
  };

  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => null;

  @override
  Future<List<TocEntry>?> getBookToc(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => const [];

  @override
  Future<String> getLinkContent(Link link) async {
    contentReads++;
    if (contentReady != null) await contentReady;
    return 'קטע ${link.index2} של ${link.path2}. ' * 8;
  }

  @override
  Future<bool> hasBook(String title, int categoryId, String fileType) async =>
      true;

  @override
  Future<void> initialize() async {}

  @override
  Future<Map<String, List<Book>>> loadBooks(
    Map<String, Map<String, dynamic>> metadata,
  ) async => const {};
}
