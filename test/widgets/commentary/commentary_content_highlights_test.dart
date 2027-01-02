import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/commentary_plugin_menu_entries.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/plugins/models/plugin_context_menu_item.dart';
import 'package:otzaria/plugins/view/plugin_highlight_frame_overlay.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/widgets/commentary/commentary_content.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/plugin_highlight_helpers.dart';
import '../../test_helpers/stub_settings_bloc.dart';

const _lines = {11: 'פירוש ראשון על הפסוק', 12: 'ועוד אמר רבא דבר חשוב'};

class _Provider extends Fake implements LibraryProvider {
  @override
  Future<String> getLinkContent(Link link) async => _lines[link.index2]!;
}

String _painted(WidgetTester tester) {
  final overlay = tester.widget<PluginHighlightFrameOverlay>(
    find.byType(PluginHighlightFrameOverlay),
  );
  final range = overlay.ranges.single;
  return overlay.rangeText!.characters
      .toList()
      .sublist(range.start, range.end)
      .join();
}

void main() {
  final manager = LibraryProviderManager.instance;

  setUpAll(() => Settings.init(cacheProvider: MemorySettingsCache()));

  setUp(() {
    Link.clearContentCache();
    BookNotesRepository.instance
      ..clear()
      ..debugIsDatabaseBook = (title, {categoryId, fileType}) async => false;
    manager.seedMappingsForTesting(
      mapping: <BookCompositeKey, LibraryProvider>{},
      providers: <LibraryProvider>[_Provider()],
    );
  });

  tearDown(() {
    manager.resetForTesting();
    clearTestHighlights();
    Link.clearContentCache();
    BookNotesRepository.instance
      ..debugIsDatabaseBook = null
      ..clear();
  });

  final itemKey = GlobalKey();

  Future<Link> show(WidgetTester tester) async {
    final link = Link(
      heRef: 'רש"י על סוכה, מד., א-ב',
      index1: 1,
      path2: 'רש"י על סוכה',
      index2: 11,
      index2End: 12,
      connectionType: LinkTypes.commentary,
    );
    await tester.runAsync(() => link.content);
    final settings = StubSettingsBloc();
    addTearDown(settings.close);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: Scaffold(
            body: SingleChildScrollView(
              child: CommentaryContent(
                key: itemKey,
                link: link,
                fontSize: 18,
                openBookCallback: (_) {},
                displayProfile: TextDisplayProfile.defaults,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return link;
  }

  testWidgets('הדגשה בשורה השנייה של קטע מפרש מצוירת שם', (
    tester,
  ) async {
    setTestHighlight(
      _lines[12]!,
      'אמר רבא',
      bookId: 'רש"י על סוכה',
      section: 11,
    );
    await show(tester);
    expect(_painted(tester), 'אמר רבא');
  });

  testWidgets('הדגשה שנוספה לקטע של כמה שורות מופיעה מיד', (
    tester,
  ) async {
    await show(tester);
    expect(find.byType(PluginHighlightFrameOverlay), findsNothing);

    setTestHighlight(
      _lines[11]!,
      'ראשון',
      bookId: 'רש"י על סוכה',
      section: 10,
    );
    await tester.pump();

    expect(_painted(tester), 'ראשון');
  });

  CommentaryMenuPlace placeOf(
    Link link, {
    String selected = '',
    Offset tapPosition = Offset.zero,
  }) => commentaryListPlace(
    link: link,
    selectedText: selected,
    itemKeys: {'item': itemKey},
    linkKey: (_) => 'item',
    displayProfile: TextDisplayProfile.defaults,
    fontSize: 18,
    tapPosition: tapPosition,
  )!;

  testWidgets('בחירה בקטע נותנת טווח בכל שורה שלו שהיא עוברת בה', (
    tester,
  ) async {
    final link = await show(tester);
    final ranges = placeOf(
      link,
      selected: 'על הפסוק ועוד אמר',
    ).ranges('על הפסוק ועוד אמר')!;
    expect(ranges.map((r) => (r.section, r.range.exactText)), [
      (10, 'על הפסוק'),
      (11, 'ועוד אמר'),
    ]);
  });

  testWidgets('בחירה שעוברת ממפרש למפרש אינה מעוגנת באף אחד מהם', (
    tester,
  ) async {
    final links = [
      for (final title in ['רש"י על סוכה', 'תוספות על סוכה'])
        Link(
          heRef: '$title, מד., א',
          index1: 1,
          path2: title,
          index2: 11,
          connectionType: LinkTypes.commentary,
        ),
    ];
    final keys = {for (final link in links) link.path2: GlobalKey()};
    await tester.runAsync(
      () => Future.wait([for (final l in links) l.content]),
    );
    final settings = StubSettingsBloc();
    addTearDown(settings.close);
    var selected = '';
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: Scaffold(
            body: SelectionArea(
              onSelectionChanged: (s) => selected = s?.plainText ?? '',
              child: Column(
                children: [
                  for (final link in links)
                    CommentaryContent(
                      key: keys[link.path2],
                      link: link,
                      fontSize: 18,
                      openBookCallback: (_) {},
                      displayProfile: TextDisplayProfile.defaults,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<List<CommentaryMenuPlace?>> drag(Finder from, Finder to) async {
      Rect textOf(Finder item) {
        final paragraph = tester.renderObject<RenderParagraph>(
          find
              .descendant(
                of: item,
                matching: find.byElementPredicate(
                  (element) =>
                      element is RenderObjectElement &&
                      element.renderObject is RenderParagraph,
                ),
              )
              .first,
        );
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(
            baseOffset: 0,
            extentOffset: paragraph.text.toPlainText().length,
          ),
        );
        return boxes
            .map((box) => box.toRect())
            .reduce((a, b) => a.expandToInclude(b))
            .shift(paragraph.localToGlobal(Offset.zero));
      }

      final start = textOf(from);
      final end = textOf(to);
      final gesture = await tester.startGesture(
        start.centerRight - const Offset(1, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await gesture.moveTo(end.center);
      await tester.pump();
      await gesture.moveTo(end.centerLeft + const Offset(1, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      return [
        for (final link in links)
          commentaryListPlace(
            link: link,
            selectedText: selected,
            itemKeys: keys,
            linkKey: (link) => link.path2,
            displayProfile: TextDisplayProfile.defaults,
            fontSize: 18,
            tapPosition: Offset.zero,
          ),
      ];
    }

    final first = find.byKey(keys.values.first);
    final second = find.byKey(keys.values.last);
    expect(await drag(first, second), [null, null]);
    expect(selected.split('פירוש').length - 1, 2, reason: selected);

    // בתוך מפרש אחד הבחירה מעוגנת, ורק בו.
    final within = await drag(first, first);
    expect(selected.trim(), _lines[11]);
    expect(
      within.first!.ranges(selected)!.single.range.exactText,
      _lines[11],
    );
    expect(within.last, isNull, reason: 'אותן מילים, אבל לא שם נבחר');
  });

  testWidgets('לחיצה על הדגשה בקטע מזהה את השורה ואת ההדגשה', (tester) async {
    setTestHighlight(
      _lines[12]!,
      'אמר רבא',
      bookId: 'רש"י על סוכה',
      section: 11,
    );
    final link = await show(tester);
    final overlay = tester.renderObject<RenderBox>(
      find.byType(PluginHighlightFrameOverlay),
    );
    // השורה השנייה: בתוך ההדגשה, ומתחתה מילים שאינן מודגשות.
    final clicked = <int, List<String>>{};
    for (var x = 2.0; x < overlay.size.width; x += 4) {
      final at = overlay.localToGlobal(Offset(x, overlay.size.height * 0.75));
      placeOf(link, tapPosition: at).clicked().forEach((section, highlights) {
        clicked[section] = [for (final h in highlights) h.highlightId];
      });
    }
    expect(clicked, {
      11: ['h1'],
    });
    final above = overlay.localToGlobal(
      Offset(overlay.size.width - 10, overlay.size.height * 0.25),
    );
    expect(placeOf(link, tapPosition: above).clicked(), isEmpty);
  });

  testWidgets('התוסף מקבל את הטווחים בלחיצה, ורק כשכל הטקסט מותר בהעתקה', (
    tester,
  ) async {
    final link = await show(tester);
    const text = 'אמר רבא';
    Future<Map<String, dynamic>> click(BookProtection protection) async {
      final clicks = <Map<String, dynamic>>[];
      final entries = buildCommentaryPluginMenuEntries(
        target: (
          book: TextBook(title: 'רש"י על סוכה', id: 8, source: BookSource.user),
          sectionIndex: link.index2 - 1,
          currentRef: link.fallbackDisplayReference,
        ),
        mainBook: (
          book: TextBook(title: 'סוכה', id: 7),
          currentRef: null,
          sectionIndex: 0,
          pageNumber: null,
        ),
        selectedText: text,
        copyGuard: () async => (protection: protection, segmentCount: 1000),
        menuContext: tester.element(find.byType(CommentaryContent)),
        place: placeOf(link, selected: text),
        records: const [
          (
            'plugin',
            PluginContextMenuItem(
              id: 'mark',
              label: 'סמן',
              contexts: ['reader-commentary-selection'],
              action: {'type': 'storage.set', 'args': <String, Object?>{}},
            ),
          ),
        ],
        selectionActionDispatcher: (_, _, payload) async => clicks.add(payload),
      );
      await tester.runAsync(() async {
        entries.last.onTap!();
        await Future<void>.delayed(Duration.zero);
      });
      return clicks.single['selection'] as Map<String, dynamic>;
    }

    final open = await click(BookProtection.none);
    expect(open['text'], text);
    expect(open['sectionIndex'], 11);
    final sourceRange = open['sourceRange'] as Map;
    expect(sourceRange['exactText'], text);
    expect(sourceRange['bookUid'], 'uid:8');

    final limited = await click(const BookProtection(level: 1));
    expect(limited['text'], isEmpty);
    expect(limited.containsKey('sourceRange'), isFalse);
    expect(limited.containsKey('sections'), isFalse);
  });
}
