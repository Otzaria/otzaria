import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph, SelectedContent;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/services/target_line_links_service.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart'
    show AppContextMenuEntry;

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';

/// תפריט ההקשר של צורת הדף — הפריטים שהיו חסרים בה מול "מפרשים בצד":
/// תת-תפריט "מפרשים" על הטקסט הראשי, ותתי-התפריטים של קטע היעד בלחיצה
/// ימנית על טור מפרש.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  tearDown(() => TargetLineLinksService.resetInstanceForTesting());

  Future<void> pumpViewer(
    WidgetTester tester, {
    required Widget viewer,
    required TextBookBloc textBookBloc,
  }) async {
    await tester.binding.setSurfaceSize(const Size(900, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final personalNotesBloc = StubPersonalNotesBloc(
      const PersonalNotesState.initial(),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    addTearDown(() async {
      await personalNotesBloc.close();
      await settingsBloc.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(body: viewer),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openContextMenu(WidgetTester tester, {int lineIndex = 0}) async {
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    final center = tester.getCenter(
      find.byType(AppContextMenuRegion).at(lineIndex),
    );
    await gesture.moveTo(center);
    await gesture.down(center);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
  }

  group('תפריט הטקסט הראשי', () {
    testWidgets('מעבר למקור מופיע בתפריט הפתוח אחרי טעינת השורה', (
      tester,
    ) async {
      final links = Completer<List<Link>>();
      final bloc = _RecordingTextBookBloc(
        _loadedState(),
        loadLinks: () => links.future,
      );
      addTearDown(bloc.close);
      final openedBooks = <({String title, int index})>[];
      await pumpViewer(
        tester,
        textBookBloc: bloc,
        viewer: SimpleTextViewer(
          content: const ['שורה א'],
          fontSize: 18,
          openBookCallback: (tab) {
            final textTab = tab as TextBookTab;
            openedBooks.add((title: textTab.book.title, index: textTab.index));
            textTab.dispose();
          },
          isMainText: true,
        ),
      );

      await openContextMenu(tester);
      expect(find.text('קישורים'), findsOneWidget);
      final target = find.textContaining('מעבר למקור: מקור מוצהר');
      expect(target, findsNothing);

      links.complete([
        Link(
          heRef: 'ציטוט אחר א',
          index1: 1,
          path2: 'ציטוט אחר',
          index2: 1,
          connectionType: LinkTypes.source,
        ),
        Link(
          heRef: 'מקור מוצהר א',
          index1: 1,
          path2: 'מקור מוצהר',
          index2: 2,
          connectionType: LinkTypes.source,
          baseProvenance: 2,
          start: 0,
          end: 1,
        ),
      ]);
      await tester.pumpAndSettle();

      expect(target, findsOneWidget);
      expect(find.textContaining('מעבר למקור: ציטוט אחר'), findsNothing);
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(openedBooks, [(title: 'מקור מוצהר', index: 1)]);
      expect(
        (bloc.repository as _TestTextBookRepository).requestedRanges,
        [(startIndex: 0, endIndex: 0)],
      );
    });

    for (final isMainText in [true, false]) {
      testWidgets(
        'לחיצה ימנית אינה בונה מחדש את שורות הטור (isMainText=$isMainText)',
        (tester) async {
          final lines = [
            for (var i = 0; i < 40; i++) 'שורה $i אמר רבי יוחנן הלכה כרבי מאיר',
          ];
          final bloc = _RecordingTextBookBloc(_loadedState(content: lines));
          addTearDown(bloc.close);
          await pumpViewer(
            tester,
            textBookBloc: bloc,
            viewer: SimpleTextViewer(
              content: lines,
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: isMainText,
              bookTitle: isMainText ? null : 'רש"י',
            ),
          );
          final lineBuilds = <int>[0];
          addTearDown(() => debugOnRebuildDirtyWidget = null);
          debugOnRebuildDirtyWidget = (element, _) {
            if (element.widget is SmartTextWidget) lineBuilds[0]++;
          };

          await openContextMenu(tester, lineIndex: 3);
          debugOnRebuildDirtyWidget = null;

          expect(find.text('הערה'), findsOneWidget);
          expect(lineBuilds[0], 0);
        },
      );
    }

    testWidgets('צורת הדף מעדיפה את הסעיף הנבחר אחרי טעינת קישורים', (
      tester,
    ) async {
      const title = 'שולחן ערוך, חושן משפט';
      const selected = 'גוף הסעיף השני';
      const raw =
          '<b data-otzaria-tur-seif="true">[סעיף א]</b> גוף ראשון '
          '<b data-otzaria-tur-seif="true">[סעיף ב]</b> $selected';
      Link section(String letter, int index) {
        final start = visibleCharCount(
          raw.substring(0, raw.indexOf('סעיף $letter')),
        );
        return Link(
          heRef: '$title ע, $letter',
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
      final general = Link(
        heRef: first.heRef,
        heRefEnd: second.heRef,
        path2: title,
        index1: 1,
        index2: 100,
        index2End: 101,
        connectionType: LinkTypes.related,
      );
      CommentaryService.seedEraCache({title: CommentaryEra.acharonim});
      addTearDown(CommentaryService.clearEraCache);
      final pending = Completer<List<Link>>();
      final bloc = _RecordingTextBookBloc(
        _loadedState().copyWith(content: const [raw]),
        loadLinks: () => pending.future,
      );
      addTearDown(bloc.close);

      await pumpViewer(
        tester,
        textBookBloc: bloc,
        viewer: SimpleTextViewer(
          content: const [raw],
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: true,
        ),
      );

      tester
          .widget<SelectableRegion>(find.bySubtype<SelectableRegion>().first)
          .onSelectionChanged!(const SelectedContent(plainText: selected));
      await tester.pump();
      final regionFinder = find.byType(AppContextMenuRegion).first;
      List<AppContextMenuEntry> linkEntries() => tester
          .widget<AppContextMenuRegion>(regionFinder)
          .menuBuilder(
            tester.element(regionFinder),
            tester.getCenter(regionFinder),
          )
          .singleWhere((entry) => entry.label == 'קישורים')
          .childrenBuilder!();

      expect(linkEntries().single.enabled, isFalse);
      pending.complete([general, first, second]);
      await tester.pumpAndSettle();
      expect(
        [for (final entry in linkEntries()) (entry.label, entry.isDivider)],
        [
          (second.fallbackDisplayReference, false),
          (first.fallbackDisplayReference, false),
          (null, true),
          (general.fallbackDisplayReference, false),
        ],
      );
    });

    testWidgets('כולל תת-תפריט "מפרשים" עם פתיחת החלונית ובחירת מפרשים', (
      tester,
    ) async {
      final bloc = _RecordingTextBookBloc(
        _loadedState(
          availableCommentators: const ['רש"י', 'רמב"ן'],
          commentatorGroups: const [
            CommentatorGroup(
              title: 'ראשונים',
              commentators: ['רש"י', 'רמב"ן'],
            ),
          ],
          activeCommentators: const ['רש"י'],
          linksByLine: _commentaryLinks(const ['רש"י', 'רמב"ן']),
        ),
      );
      addTearDown(bloc.close);
      var openedPane = 0;
      var openedFilter = 0;

      await pumpViewer(
        tester,
        textBookBloc: bloc,
        viewer: SimpleTextViewer(
          content: const ['שורה א'],
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: true,
          onOpenCommentatorsPane: () => openedPane++,
          onOpenCommentatorsPaneWithFilter: () => openedFilter++,
        ),
      );

      await openContextMenu(tester);
      expect(find.text('מפרשים על פסקה זו'), findsOneWidget);

      await tester.tap(find.text('מפרשים על פסקה זו'));
      await tester.pumpAndSettle();

      expect(find.text('פתח את חלונית המפרשים'), findsOneWidget);
      expect(find.text('בחר מפרשים מרובים'), findsOneWidget);
      expect(find.text('הצג את כל המפרשים על פסקה זו'), findsOneWidget);
      expect(find.text('רמב"ן'), findsOneWidget);

      await tester.tap(find.text('רמב"ן'));
      await tester.pumpAndSettle();

      final update = bloc.received.whereType<UpdateCommentators>().single;
      expect(update.commentators, ['רש"י', 'רמב"ן']);
      expect(
        openedPane,
        1,
        reason: 'הוספת מפרש פותחת את חלונית המפרשים, כמו בתצוגה הרגילה',
      );
      expect(openedFilter, 0);
    });

    testWidgets('מפרש שנבחר מדווח עם שורת הפסקה, לגלילת החלונית (#4798)', (
      tester,
    ) async {
      final bloc = _RecordingTextBookBloc(
        _loadedState(
          availableCommentators: const ['רש"י', 'רמב"ן'],
          commentatorGroups: const [
            CommentatorGroup(
              title: 'ראשונים',
              commentators: ['רש"י', 'רמב"ן'],
            ),
          ],
          activeCommentators: const ['רש"י'],
          linksByLine: _commentaryLinks(const ['רש"י', 'רמב"ן']),
        ),
      );
      addTearDown(bloc.close);
      final picked = <(String, int)>[];

      await pumpViewer(
        tester,
        textBookBloc: bloc,
        viewer: SimpleTextViewer(
          content: const ['שורה א'],
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: true,
          onOpenCommentatorsPane: () {},
          onCommentatorPicked: (title, line) => picked.add((title, line)),
        ),
      );

      await openContextMenu(tester);
      await tester.tap(find.text('מפרשים על פסקה זו'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('רמב"ן'));
      await tester.pumpAndSettle();

      expect(picked, [('רמב"ן', 0)]);
      expect(
        bloc.received.whereType<UpdateCommentators>().single.commentators,
        ['רש"י', 'רמב"ן'],
        reason: 'הסדר השמור אינו משתנה; רק הגלילה מכוונת למפרש',
      );
    });

    testWidgets('תפריט המפרשים אינו מציע "הצג רק מפרש אחד" (#6964)', (
      tester,
    ) async {
      final bloc = _RecordingTextBookBloc(
        _loadedState(
          availableCommentators: const ['רש"י', 'רמב"ן'],
          activeCommentators: const ['רש"י', 'רמב"ן'],
          commentatorGroups: const [
            CommentatorGroup(title: 'ראשונים', commentators: ['רש"י', 'רמב"ן']),
          ],
          linksByLine: _commentaryLinks(const ['רש"י', 'רמב"ן']),
        ),
      );
      addTearDown(bloc.close);
      await pumpViewer(
        tester,
        textBookBloc: bloc,
        viewer: SimpleTextViewer(
          content: const ['שורה א'],
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: true,
          onOpenCommentatorsPane: () {},
        ),
      );
      await openContextMenu(tester);
      await tester.tap(find.text('מפרשים על פסקה זו'));
      await tester.pumpAndSettle();

      expect(find.text('רמב"ן'), findsOneWidget);
      expect(find.text('הצג רק מפרש אחד (נשמר לספר)'), findsNothing);
    });

    testWidgets('בלי callbacks — התפריט קיים אך בלי פריטי פתיחת החלונית', (
      tester,
    ) async {
      final bloc = _RecordingTextBookBloc(
        _loadedState(
          availableCommentators: const ['רש"י'],
          activeCommentators: const ['רש"י'],
          commentatorGroups: const [
            CommentatorGroup(title: 'ראשונים', commentators: ['רש"י']),
          ],
          linksByLine: _commentaryLinks(const ['רש"י']),
        ),
      );
      addTearDown(bloc.close);

      await pumpViewer(
        tester,
        textBookBloc: bloc,
        viewer: SimpleTextViewer(
          content: const ['שורה א'],
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: true,
        ),
      );

      await openContextMenu(tester);
      await tester.tap(find.text('מפרשים על פסקה זו'));
      await tester.pumpAndSettle();

      expect(find.text('פתח את חלונית המפרשים'), findsNothing);
      expect(find.text('בחר מפרשים מרובים'), findsNothing);
      expect(find.text('הצג את כל המפרשים על פסקה זו'), findsOneWidget);
    });

    testWidgets('לחיצה ארוכה מתחילה טעינת מפרשי הפסקה', (tester) async {
      final bloc = _RecordingTextBookBloc(
        _loadedState(
          availableCommentators: const ['רש"י', 'רמב"ן'],
          activeCommentators: const ['רש"י'],
          commentatorGroups: const [
            CommentatorGroup(
              title: 'ראשונים',
              commentators: ['רש"י', 'רמב"ן'],
            ),
          ],
          linksByLine: _commentaryLinks(const ['רש"י']),
        ),
      );
      addTearDown(bloc.close);
      final repository = bloc.repository as _TestTextBookRepository;

      await pumpViewer(
        tester,
        textBookBloc: bloc,
        viewer: SimpleTextViewer(
          content: const ['שורה א'],
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: true,
        ),
      );

      expect(repository.requestedRanges, isEmpty);
      await tester.longPress(find.byType(AppContextMenuRegion).first);
      await tester.pumpAndSettle();

      expect(repository.requestedRanges, [(startIndex: 0, endIndex: 0)]);
      await tester.tap(find.text('מפרשים על פסקה זו'));
      await tester.pumpAndSettle();
      expect(find.text('רמב"ן'), findsOneWidget);
    });

    for (final extend in [false, true]) {
      testWidgets(
        'בחירה באצבע קודמת לתפריט מפרשי הפסקה, גרירה: $extend',
        (tester) async {
          final bloc = _RecordingTextBookBloc(
            _loadedState(
              availableCommentators: const ['רש"י', 'רמב"ן'],
              activeCommentators: const ['רש"י'],
              commentatorGroups: const [
                CommentatorGroup(
                  title: 'ראשונים',
                  commentators: ['רש"י', 'רמב"ן'],
                ),
              ],
              linksByLine: _commentaryLinks(const ['רש"י']),
            ),
          );
          addTearDown(bloc.close);
          final repository = bloc.repository as _TestTextBookRepository;

          await pumpViewer(
            tester,
            textBookBloc: bloc,
            viewer: SimpleTextViewer(
              content: const ['שורה א'],
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: true,
            ),
          );
          expect(repository.requestedRanges, isEmpty);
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
          String? selectedText() => bloc.received
              .whereType<UpdateSelectedTextForNote>()
              .lastOrNull
              ?.text;
          final gesture = await tester.createGesture(
            kind: PointerDeviceKind.touch,
          );
          addTearDown(gesture.removePointer);
          await gesture.down(point(0, 4));
          await tester.pump(
            kLongPressTimeout + const Duration(milliseconds: 20),
          );
          expect(selectedText(), 'שורה');
          if (extend) {
            await gesture.moveTo(point(5, 6));
            await tester.pump();
          }
          await gesture.up();
          await tester.pumpAndSettle();
          expect(selectedText(), extend ? 'שורה א' : 'שורה');
          expect(find.byType(MenuItemButton), findsNothing);

          await gesture.down(point(0, 4));
          await tester.pump(
            kLongPressTimeout + const Duration(milliseconds: 20),
          );
          await gesture.up();
          await tester.pumpAndSettle();
          expect(repository.requestedRanges, [(startIndex: 0, endIndex: 0)]);
          await tester.tap(find.text('מפרשים על פסקה זו'));
          await tester.pumpAndSettle();
          expect(find.text('רמב"ן'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }

    testWidgets('בחירת מפרש מסנכרנת את הקטע לשורה שנלחצה בכפתור הימני', (
      tester,
    ) async {
      // רגרסיה: חלונית המפרשים נגזרת מ-selectedIndex, ולכן בחירה מהתפריט על
      // שורה אחרת חייבת להזיז אותו — אחרת מוצגים המפרשים של השורה הקודמת.
      final bloc = _RecordingTextBookBloc(
        _loadedState(
          availableCommentators: const ['רש"י'],
          commentatorGroups: const [
            CommentatorGroup(title: 'ראשונים', commentators: ['רש"י']),
          ],
          linksByLine: _commentaryLinks(const ['רש"י'], lines: 3),
        ).copyWith(content: const ['שורה א', 'שורה ב', 'שורה ג']),
      );
      addTearDown(bloc.close);

      await pumpViewer(
        tester,
        textBookBloc: bloc,
        viewer: SimpleTextViewer(
          content: const ['שורה א', 'שורה ב', 'שורה ג'],
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: true,
          onOpenCommentatorsPane: () {},
        ),
      );

      await openContextMenu(tester, lineIndex: 2);
      await tester.tap(find.text('מפרשים על פסקה זו'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('רש"י'));
      await tester.pumpAndSettle();

      final selected = bloc.received.whereType<UpdateSelectedIndex>().single;
      expect(selected.index, 2);
    });

    testWidgets('"פתח קישורים בחלונית צד" פותח את לשונית הקישורים', (
      tester,
    ) async {
      final bloc = _RecordingTextBookBloc(
        _loadedState(
          linksByLine: {
            1: [
              Link(
                heRef: 'בראשית א א',
                index1: 1,
                path2: 'בראשית',
                index2: 1,
                connectionType: 'reference',
              ),
            ],
          },
        ),
      );
      addTearDown(bloc.close);
      var openedTab = -1;

      await pumpViewer(
        tester,
        textBookBloc: bloc,
        viewer: SimpleTextViewer(
          content: const ['שורה א'],
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: true,
          onOpenSidebarTab: (index) => openedTab = index,
        ),
      );

      await openContextMenu(tester);
      await tester.tap(find.text('קישורים'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('פתח קישורים בחלונית צד'));
      await tester.pumpAndSettle();

      expect(openedTab, kLinksTabIndex);
    });

    testWidgets('the links pane entry is hidden while the links tab is open', (
      tester,
    ) async {
      final bloc = _RecordingTextBookBloc(
        _loadedState(
          linksByLine: {
            1: [
              Link(
                heRef: 'בראשית א א',
                index1: 1,
                path2: 'בראשית',
                index2: 1,
                connectionType: 'reference',
              ),
            ],
          },
        ),
      );
      addTearDown(bloc.close);

      await pumpViewer(
        tester,
        textBookBloc: bloc,
        viewer: SimpleTextViewer(
          content: const ['שורה א'],
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: true,
          onOpenSidebarTab: (_) {},
          isLinksTabActive: true,
        ),
      );

      await openContextMenu(tester);
      await tester.tap(find.text('קישורים'));
      await tester.pumpAndSettle();

      expect(find.text('פתח קישורים בחלונית צד'), findsNothing);
    });

    testWidgets('כשלשונית המפרשים פתוחה — פריטי הפתיחה מוסתרים', (
      tester,
    ) async {
      final bloc = _RecordingTextBookBloc(
        _loadedState(
          availableCommentators: const ['רש"י'],
          activeCommentators: const ['רש"י'],
          commentatorGroups: const [
            CommentatorGroup(title: 'ראשונים', commentators: ['רש"י']),
          ],
          linksByLine: _commentaryLinks(const ['רש"י']),
        ),
      );
      addTearDown(bloc.close);

      await pumpViewer(
        tester,
        textBookBloc: bloc,
        viewer: SimpleTextViewer(
          content: const ['שורה א'],
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: true,
          isCommentatorsTabActive: true,
          onOpenCommentatorsPane: () {},
          onOpenCommentatorsPaneWithFilter: () {},
        ),
      );

      await openContextMenu(tester);
      await tester.tap(find.text('מפרשים על פסקה זו'));
      await tester.pumpAndSettle();

      expect(find.text('פתח את חלונית המפרשים'), findsNothing);
      expect(find.text('בחר מפרשים מרובים'), findsNothing);
      expect(find.text('הצג את כל המפרשים על פסקה זו'), findsOneWidget);
    });
  });

  group('תפריט טור המפרש', () {
    testWidgets('מציג מפרשים וקישורים של שורת המפרש שנלחצה', (tester) async {
      // שאילתת קטע היעד מוחלפת ב-loader מדומה: כך אין תלות ב-DB, ואפשר
      // לוודא שהטווח הנשלח הוא שורת המפרש (index 1) ולא שורת הספר הראשי.
      final requested = <({String title, int start, int end})>[];
      TargetLineLinksService.resetInstanceForTesting(
        loader: (book, start, end) async {
          requested.add((title: book.title, start: start, end: end));
          return [
            Link(
              heRef: 'שפתי חכמים, א',
              index1: 2,
              path2: 'שפתי חכמים',
              index2: 1,
              connectionType: 'commentary',
            ),
            Link(
              heRef: 'בראשית, א, א',
              index1: 2,
              path2: 'בראשית',
              index2: 1,
              connectionType: 'reference',
            ),
          ];
        },
      );

      final bloc = _RecordingTextBookBloc(_loadedState());
      addTearDown(bloc.close);

      await pumpViewer(
        tester,
        textBookBloc: bloc,
        viewer: SimpleTextViewer(
          content: const ['שורת מפרש א', 'שורת מפרש ב'],
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: false,
          bookTitle: 'רש"י',
          reportBook: TextBook(title: 'רש"י', categoryId: 7),
        ),
      );

      // לחיצה על השורה השנייה — קטע היעד חייב להיות שורה 2 בספר המפרש.
      await openContextMenu(tester, lineIndex: 1);
      await tester.pumpAndSettle();

      expect(find.text('מפרשים'), findsOneWidget);
      expect(find.text('קישורים'), findsOneWidget);
      expect(
        requested,
        hasLength(1),
        reason: 'שאילתה אחת מספיקה לשני תתי-התפריטים',
      );
      expect(requested.single.title, 'רש"י');
      expect(
        requested.single.start,
        1,
        reason: 'קטע היעד הוא השורה בספר המפרש, לא שורת הספר הראשי',
      );
    });

    testWidgets('בלי categoryId אין תתי-תפריטים — השאילתה לא תצליח', (
      tester,
    ) async {
      var loaderCalls = 0;
      TargetLineLinksService.resetInstanceForTesting(
        loader: (book, start, end) async {
          loaderCalls++;
          return const [];
        },
      );
      final bloc = _RecordingTextBookBloc(_loadedState());
      addTearDown(bloc.close);

      await pumpViewer(
        tester,
        textBookBloc: bloc,
        viewer: SimpleTextViewer(
          content: const ['שורת מפרש'],
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: false,
          bookTitle: 'רש"י',
          reportBook: TextBook(title: 'רש"י'),
        ),
      );

      await openContextMenu(tester);
      expect(find.text('מפרשים על פסקה זו'), findsNothing);
      expect(find.text('קישורים'), findsNothing);
      expect(loaderCalls, 0);
    });

    testWidgets('בלי reportBook אין תתי-תפריטים של קטע היעד', (tester) async {
      final bloc = _RecordingTextBookBloc(_loadedState());
      addTearDown(bloc.close);

      await pumpViewer(
        tester,
        textBookBloc: bloc,
        viewer: SimpleTextViewer(
          content: const ['שורת מפרש'],
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: false,
          bookTitle: 'רש"י',
        ),
      );

      await openContextMenu(tester);
      expect(find.text('מפרשים על פסקה זו'), findsNothing);
      expect(find.text('קישורים'), findsNothing);
      expect(find.text('הערה'), findsOneWidget);
    });
  });
}

/// קישורי-מפרש לכל אחת מ-[lines] השורות, כדי שהמפרשים ייחשבו "על הפסקה".
Map<int, List<Link>> _commentaryLinks(
  List<String> commentators, {
  int lines = 1,
}) => {
  for (var line = 1; line <= lines; line++)
    line: [
      for (final title in commentators)
        Link(
          heRef: '',
          index1: line,
          path2: 'מפרשים/$title.txt',
          index2: 1,
          connectionType: 'commentary',
        ),
    ],
};

TextBookLoaded _loadedState({
  List<String> content = const ['שורה א'],
  List<String> availableCommentators = const [],
  List<String> activeCommentators = const [],
  List<CommentatorGroup> commentatorGroups = const [],
  Map<int, List<Link>> linksByLine = const {},
}) => TextBookLoaded(
  book: TextBook(title: 'ספר בדיקה'),
  showLeftPane: false,
  content: content,
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: true,
  activeCommentators: activeCommentators,
  commentatorGroups: commentatorGroups,
  availableCommentators: availableCommentators,
  links: const [],
  visibleLinks: const [],
  linksByLine: linksByLine,
  tableOfContents: const [],
  removeNikud: false,
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
);

class _RecordingTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _RecordingTextBookBloc(
    super.initialState, {
    Future<List<Link>> Function()? loadLinks,
  }) : repository = _TestTextBookRepository(
         initialState is TextBookLoaded
             ? initialState.availableCommentators
             : const [],
         loadLinks: loadLinks,
       ) {
    on<TextBookEvent>((event, emit) => received.add(event));
  }

  final List<TextBookEvent> received = [];

  @override
  final TextBookRepository repository;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestTextBookRepository implements TextBookRepository {
  _TestTextBookRepository(this.commentators, {this.loadLinks});

  final List<String> commentators;
  final Future<List<Link>> Function()? loadLinks;
  final List<({int startIndex, int endIndex})> requestedRanges = [];

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    requestedRanges.add((startIndex: startIndex, endIndex: endIndex));
    final loader = loadLinks;
    if (loader != null) return loader();
    return [
      for (final title in commentators)
        Link(
          heRef: '',
          index1: startIndex + 1,
          path2: title,
          index2: 1,
          connectionType: 'commentary',
        ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
