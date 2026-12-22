import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph, SelectedContent;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';

import '../../../test_helpers/context_menu_description.dart';
import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/book_bookmark_guard.dart';

/// Pins the main text context menu of the combined view, item by item, so
/// that sharing its code with the page shape view cannot change it unnoticed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<List<String>> menuFor(
    WidgetTester tester, {
    TextBook? book,
    List<String> availableCommentators = const [],
    bool isPreviewMode = false,
    List<String> content = const ['שורה א'],
    List<Link> referenceLinks = const [],
    Future<void> Function()? beforeMenuBuild,
    void Function(String?, int?, int?)? onSelectedTextChanged,
    String? selection,
    bool withIcons = false,
  }) async {
    final bloc = _TextBookBloc(
      _loadedState(
        book: book ?? TextBook(title: 'ספר בדיקה'),
        availableCommentators: availableCommentators,
      ).copyWith(content: content),
      referenceLinks,
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final notesBloc = StubPersonalNotesBloc(const PersonalNotesState.initial());
    final tab = TextBookTab(book: TextBook(title: 'ספר בדיקה'), index: 0);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
      tab.dispose();
      await bloc.close();
      await settingsBloc.close();
      await notesBloc.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<PersonalNotesBloc>.value(value: notesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: CombinedView(
              data: content,
              openBookCallback: (_) {},
              openLeftPaneTab: (_, {searchText}) {},
              textSize: 18,
              showCommentaryAsExpansionTiles: true,
              onSelectedTextChanged: onSelectedTextChanged,
              isPreviewMode: isPreviewMode,
              onOpenCommentatorsPane: () {},
              onOpenCommentatorsPaneWithFilter: () {},
              onOpenLinksPane: () {},
              tab: tab,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    if (selection != null) {
      final area = tester.widget<SelectionArea>(
        find.bySubtype<SelectionArea>().first,
      );
      area.onSelectionChanged!(SelectedContent(plainText: selection));
      await tester.pump();
    }

    await beforeMenuBuild?.call();
    final regionFinder = find.byType(AppContextMenuRegion).first;
    List<String> build() {
      final region = tester.widget<AppContextMenuRegion>(regionFinder);
      return describeContextMenu(
        region.menuBuilder(
          tester.element(regionFinder),
          tester.getCenter(regionFinder),
        ),
        withIcons: withIcons,
      );
    }

    // The first build starts loading the paragraph's commentators and links.
    build();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    return build();
  }

  for (final extend in [false, true]) {
    testWidgets(
      '6288 בחירה ראשונה באצבע בקורא המשולב, גרירה: $extend',
      (tester) async {
        String? selected;
        await menuFor(
          tester,
          onSelectedTextChanged: (text, _, _) => selected = text,
          beforeMenuBuild: () async {
            final text = find.byWidgetPredicate(
              (widget) =>
                  widget is RichText && widget.text.toPlainText() == 'שורה א',
            );
            expect(text, findsOneWidget);
            final paragraph = tester.renderObject<RenderParagraph>(text);
            Offset point(int start, int end) => paragraph.localToGlobal(
              paragraph
                  .getBoxesForSelection(
                    TextSelection(baseOffset: start, extentOffset: end),
                  )
                  .single
                  .toRect()
                  .center,
            );
            final gesture = await tester.createGesture(
              kind: PointerDeviceKind.touch,
            );
            addTearDown(gesture.removePointer);
            await gesture.down(point(0, 4));
            await tester.pump(
              kLongPressTimeout + const Duration(milliseconds: 20),
            );
            expect(selected, 'שורה');
            if (extend) {
              await gesture.moveTo(point(5, 6));
              await tester.pump();
            }
            await gesture.up();
            await tester.pumpAndSettle();
            expect(selected, extend ? 'שורה א' : 'שורה');
            expect(find.byType(MenuItemButton), findsNothing);
            expect(tester.takeException(), isNull);
          },
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets('without a selection', (tester) async {
    expect(await menuFor(tester), [
      '[חיפוש (disabled) | העתקה (disabled) | הערה]',
      'העתק כ... (disabled)',
      '  ניקוד (disabled) [x]',
      '  טעמים (disabled) [x]',
      '  פיסוק (disabled) [x]',
      '  שם הוי"ה ככתבו (disabled)',
      '  ציוני המפרשים (disabled) [x]',
      '  ---',
      '  העתק (disabled)',
      '  כמו בתצוגה (disabled)',
      '---',
      'חיפוש',
      'מפרשים על פסקה זו (disabled)',
      'קישורים (disabled)',
      '---',
      'הוסף סימניה לקטע זה',
      'דווח על טעות בספר',
      '---',
      'העתק את כל הפסקה',
    ]);
  });

  // Icons (code point and font in angle brackets) and tooltips (in quotes).
  testWidgets('icons of the main text menu', (tester) async {
    expect(
      await menuFor(
        tester,
        book: TextBook(title: 'ספר בדיקה', id: 7),
        availableCommentators: const ['רש"י'],
        withIcons: true,
      ),
      [
        '[חיפוש "חיפוש בכל הספרים" <f4d3 FluentSystemIcons-Regular fluentui_system_icons> (disabled) | העתקה "null" <f32c FluentSystemIcons-Regular fluentui_system_icons> (disabled) | הערה "null" <f56f FluentSystemIcons-Regular fluentui_system_icons> | קישור "null" <e0b1 OtzariaIcons otzaria_icons> >]',
        'העתק כ... <e0cb OtzariaIcons otzaria_icons> (disabled)',
        '  ניקוד (disabled) [x]',
        '  טעמים (disabled) [x]',
        '  פיסוק (disabled) [x]',
        '  שם הוי"ה ככתבו (disabled)',
        '  ציוני המפרשים (disabled) [x]',
        '  ---',
        '  העתק <e0cb OtzariaIcons otzaria_icons> (disabled)',
        '  כמו בתצוגה <e0ce OtzariaIcons otzaria_icons> (disabled)',
        '---',
        'חיפוש <f690 FluentSystemIcons-Regular fluentui_system_icons>',
        'מפרשים על פסקה זו <e001 OtzariaIcons otzaria_icons>',
        '  בחר מפרשים מרובים <f407 FluentSystemIcons-Regular fluentui_system_icons>',
        '  ---',
        '  הצג את כל המפרשים על פסקה זו',
        '  ---',
        '  הצג את כל ראשונים',
        '  רש"י',
        'קישורים <e027 OtzariaIcons otzaria_icons> (disabled)',
        '---',
        'הוסף סימניה לקטע זה <f1e9 FluentSystemIcons-Regular fluentui_system_icons>',
        'דווח על טעות בספר <f3f2 FluentSystemIcons-Regular fluentui_system_icons>',
        '---',
        'העתק את כל הפסקה <f381 FluentSystemIcons-Regular fluentui_system_icons>',
      ],
    );
  });

  testWidgets('an official book with commentators', (tester) async {
    expect(
      await menuFor(
        tester,
        book: TextBook(title: 'ספר בדיקה', id: 7),
        availableCommentators: const ['רש"י', 'רמב"ן'],
      ),
      [
        '[חיפוש (disabled) | העתקה (disabled) | הערה | קישור >]',
        'העתק כ... (disabled)',
        '  ניקוד (disabled) [x]',
        '  טעמים (disabled) [x]',
        '  פיסוק (disabled) [x]',
        '  שם הוי"ה ככתבו (disabled)',
        '  ציוני המפרשים (disabled) [x]',
        '  ---',
        '  העתק (disabled)',
        '  כמו בתצוגה (disabled)',
        '---',
        'חיפוש',
        'מפרשים על פסקה זו',
        '  בחר מפרשים מרובים',
        '  ---',
        '  הצג את כל המפרשים על פסקה זו',
        '  ---',
        '  הצג את כל ראשונים',
        '  רש"י',
        '  רמב"ן',
        'קישורים (disabled)',
        '---',
        'הוסף סימניה לקטע זה',
        'דווח על טעות בספר',
        '---',
        'העתק את כל הפסקה',
      ],
    );
  });

  testWidgets('קישורי סעיפים שנטענו אחרי בחירה בתפריט הקורא', (
    tester,
  ) async {
    const title = 'שולחן ערוך, חושן משפט';
    CommentaryService.seedEraCache({title: CommentaryEra.acharonim});
    addTearDown(CommentaryService.clearEraCache);
    const raw =
        '<b data-otzaria-tur-seif="true">[סעיף א]</b> טקסט ראשון '
        '<b data-otzaria-tur-seif="true">[סעיף ב]</b> טקסט שני';
    Link section(String label, int index) {
      final start = visibleCharCount(
        raw.substring(0, raw.indexOf('סעיף $label')),
      );
      return Link(
        heRef: '$title ע, $label',
        path2: title,
        index1: 1,
        index2: index,
        connectionType: LinkTypes.linker,
        anchorStart: start,
        anchorEnd: start + 6,
      );
    }

    final first = section('א', 100);
    final second = section('ב', 101);
    final chapter = Link(
      heRef: first.heRef,
      heRefEnd: second.heRef,
      path2: title,
      index1: 1,
      index2: 100,
      index2End: 101,
      connectionType: LinkTypes.related,
    );
    final menu = await menuFor(
      tester,
      content: const [raw],
      referenceLinks: [chapter, first, second],
      selection: 'טקסט שני',
    );
    expect(
      menu.where((item) => item.startsWith('  $title')),
      [
        second,
        first,
        chapter,
      ].map((link) => '  ${link.fallbackDisplayReference}'),
    );
  });

  // החלטת מתחזקים ב-PR #8022: סימניית הספר (פתיחה במקום האחרון) לא נכנסת
  // לתפריט הקליק הימני; הסימניה שבתפריט נשארת למיקום קבוע.
  for (final selection in [null, 'שורה']) {
    testWidgets('#8022 אין סימניית ספר בתפריט, בחירה: $selection', (
      tester,
    ) async {
      final menu = await menuFor(
        tester,
        book: TextBook(title: 'ספר בדיקה', id: 7),
        availableCommentators: const ['רש"י'],
        selection: selection,
        withIcons: true,
      );
      expect(bookBookmarkMenuLines(menu), isEmpty);
      expect(menu, contains(startsWith('הוסף סימניה לקטע זה')));
    });
  }

  testWidgets('in preview mode', (tester) async {
    expect(await menuFor(tester, isPreviewMode: true), [
      'העתק (disabled)',
      'העתק כ... (disabled)',
      '  ניקוד (disabled) [x]',
      '  טעמים (disabled) [x]',
      '  פיסוק (disabled) [x]',
      '  שם הוי"ה ככתבו (disabled)',
      '  ציוני המפרשים (disabled) [x]',
      '  ---',
      '  העתק (disabled)',
      '  כמו בתצוגה (disabled)',
    ]);
  });
}

TextBookLoaded _loadedState({
  required TextBook book,
  required List<String> availableCommentators,
}) {
  return TextBookLoaded(
    book: book,
    showLeftPane: false,
    content: const ['שורה א'],
    fontSize: 18,
    showSplitView: false,
    showPageShapeView: false,
    activeCommentators: const [],
    commentatorGroups: [
      if (availableCommentators.isNotEmpty)
        CommentatorGroup(title: 'ראשונים', commentators: availableCommentators),
    ],
    availableCommentators: availableCommentators,
    links: const [],
    visibleLinks: const [],
    linksByLine: {
      1: [for (final title in availableCommentators) _commentaryLink(title)],
    },
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: null,
    searchText: '',
  );
}

Link _commentaryLink(String title) => Link(
  heRef: '',
  index1: 1,
  path2: title,
  index2: 1,
  connectionType: 'commentary',
);

class _TextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TextBookBloc(super.initialState, this.referenceLinks) {
    on<TextBookEvent>((event, emit) {});
  }

  final List<Link> referenceLinks;

  @override
  late final TextBookRepository repository = _TextBookRepository(
    (state as TextBookLoaded).availableCommentators,
    referenceLinks,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TextBookRepository implements TextBookRepository {
  _TextBookRepository(this.commentators, this.referenceLinks);

  final List<String> commentators;
  final List<Link> referenceLinks;

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => [
    for (final title in commentators) _commentaryLink(title),
    ...referenceLinks,
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
