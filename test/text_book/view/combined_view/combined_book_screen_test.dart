import 'package:flutter/gestures.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/book_common/utils/commentators_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart'
    show RenderCustomPaint, RenderParagraph, SelectedContent;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' show sqlite3;
import 'package:otzaria/plugins/repository/plugin_correction_draft_repository.dart';
import 'package:otzaria/plugins/services/plugin_correction_session_service.dart';
import 'package:otzaria/plugins/view/plugin_correction_paragraph.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/text_book/utils/commentators_context_menu.dart'
    show kParagraphCommentatorsMenuLabel;
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_book/view/selection/enhanced_gesture_detector.dart';
import 'package:otzaria/text_book/view/selection/selection_sync_controller.dart';
import 'package:otzaria/text_book/view/widgets/continuous_reading_paragraph.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/text/selection_copy_shortcuts.dart';

import '../../../support/search_engine_test_init.dart';
import '../../../fixtures/chavruta_note_markers.dart';

import 'package:otzaria/widgets/text/rtl_text_field.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/activate_correction_paragraph.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  group('תיקוני תוסף מקומיים בקורא המשולב', () {
    final defaultFlushTimeout = PluginCorrectionSessionService.flushTimeout;

    setUp(() {
      final db = sqlite3.openInMemory();
      addTearDown(db.close);
      PluginCorrectionSessionService.instance.draftRepository =
          PluginCorrectionDraftRepository.direct(db);
      // כתיבה שהחלה בשעון המדומה אינה מתקדמת בתוך runAsync; לא ממתינים לה.
      PluginCorrectionSessionService.flushTimeout = const Duration(
        milliseconds: 200,
      );
    });

    tearDown(
      () => PluginCorrectionSessionService.flushTimeout = defaultFlushTimeout,
    );

    for (final mode in [
      (false, false),
      (true, false),
      (false, true),
      (true, true),
    ]) {
      final continuous = mode.$1;
      final splitView = mode.$2;
      testWidgets(
        'תצוגה ${continuous ? 'רציפה' : 'רגילה'} עם מפרשים ${splitView ? 'בצד' : 'מתחת'} מבודדת לשוניות ושומרת מקור אחרי reset/end',
        (tester) async {
          final registry = PluginCorrectionSessionService.instance;
          addTearDown(() => registry.removeOwner('widget-correction'));
          final source = [
            '<b>שורה א</b>',
            'שורה ב',
            for (var index = 2; index < 40; index++) 'שורת מקור מספר $index',
          ];
          final book = TextBook(id: 42, title: 'ספר בדיקה');
          final state = _loadedState().copyWith(
            book: book,
            content: source,
            supportsContinuousReadingMode: true,
            continuousReadingMode: continuous,
            showSplitView: splitView,
          );
          final blocs = List.generate(2, (_) => _RecordingTextBookBloc(state));
          final tabs = List.generate(
            2,
            (index) => TextBookTab(
              book: book,
              index: 0,
              blocOverride: blocs[index],
            ),
          );
          final settings = StubSettingsBloc(SettingsState.initial());
          final notes = StubPersonalNotesBloc(
            const PersonalNotesState.initial(),
          );
          addTearDown(settings.close);
          addTearDown(notes.close);
          for (final tab in tabs) {
            addTearDown(tab.dispose);
          }
          final keys = [GlobalKey(), GlobalKey()];
          Future<void> mount({double size = 18}) async {
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: Row(
                    children: List.generate(
                      2,
                      (index) => Expanded(
                        child: MultiBlocProvider(
                          providers: [
                            BlocProvider<TextBookBloc>.value(
                              value: blocs[index],
                            ),
                            BlocProvider<SettingsBloc>.value(value: settings),
                            BlocProvider<PersonalNotesBloc>.value(value: notes),
                          ],
                          child: CombinedView(
                            key: keys[index],
                            data: source,
                            tab: tabs[index],
                            openBookCallback: (_) {},
                            openLeftPaneTab: (_, {searchText}) {},
                            textSize: size,
                            showCommentaryAsExpansionTiles: !splitView,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
          }

          List<String> displayed(int index) {
            final fields = find.descendant(
              of: find.byKey(keys[index]),
              matching: find.byType(RtlTextField),
            );
            if (fields.evaluate().isNotEmpty) {
              return tester
                  .widgetList<RtlTextField>(fields)
                  .map((field) => field.controller!.text)
                  .toList();
            }
            final continuousParagraphs = find.descendant(
              of: find.byKey(keys[index]),
              matching: find.byType(ContinuousReadingParagraph),
            );
            final useContinuous =
                continuous && continuousParagraphs.evaluate().isNotEmpty;
            final descendants = find.descendant(
              of: find.byKey(keys[index]),
              matching: find.byType(
                useContinuous ? ContinuousReadingParagraph : SmartTextWidget,
              ),
            );
            return useContinuous
                ? tester
                      .widgetList<ContinuousReadingParagraph>(descendants)
                      .expand(
                        (paragraph) => paragraph.lines.map(
                          (line) => line.htmlText ?? line.text,
                        ),
                      )
                      .toList()
                : tester
                      .widgetList<SmartTextWidget>(descendants)
                      .map((widget) => widget.text)
                      .toList();
          }

          await mount();
          expect(displayed(0).join(' '), contains('שורה א'));
          expect(displayed(1).join(' '), contains('שורה א'));
          final changeEvents = <Map<String, dynamic>>[];
          final session = (await tester.runAsync(
            () => registry.begin(
              owner: 'widget-correction',
              tabId: PluginCorrectionSessionService.tabIdFor(tabs.first),
              bookId: book.title,
              bookUid: 'id:42',
              libraryVersion: '1',
              loadSource: (index) async => source[index],
              onEvent: (topic, payload) {
                if (topic == 'reader.correctionSessionChanged') {
                  changeEvents.add(payload);
                }
              },
            ),
          ))!;
          // pump מריץ כתיבה שהחלה מהקלדה בשעון המדומה, לפני get האמיתי.
          Future<Map<String, dynamic>> latestSnapshot() async {
            await tester.pump();
            return (await tester.runAsync(
              () => registry.get('widget-correction', session['sessionId']),
            ))!;
          }

          await tester.pumpAndSettle();
          final editorFinder = find.descendant(
            of: find.byKey(keys.first),
            matching: find.byType(RtlTextField),
          );
          expect(editorFinder, findsNothing);
          await activateCorrectionParagraph(
            tester,
            find.descendant(
              of: find.byKey(keys.first),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is PluginCorrectionParagraph &&
                    widget.sectionIndex == 0,
              ),
            ),
          );
          await tester.pump();
          expect(editorFinder, findsWidgets);
          expect(
            find.descendant(
              of: find.byKey(keys[1]),
              matching: find.byType(RtlTextField),
            ),
            findsNothing,
          );
          Future<Map<String, dynamic>> apply(int revision) => registry.restore(
            owner: 'widget-correction',
            id: session['sessionId'],
            expectedRevision: revision,
            bookUid: 'id:42',
            libraryVersion: '1',
            changes: [
              {
                'sectionIndex': 0,
                'originalSourceText': source.first,
                'originalText': 'שורה א',
                'proposedText': 'נוסח מתוקן ארוך 😀',
              },
            ],
          );
          await tester.runAsync(() => apply(0));
          await tester.pumpAndSettle();
          expect(displayed(0).join(' '), contains('נוסח מתוקן ארוך 😀'));
          expect(displayed(1).join(' '), contains('שורה א'));
          final firstEditor = editorFinder.first;
          final editor = tester.widget<RtlTextField>(firstEditor);
          expect(editor.controller!.text, 'נוסח מתוקן ארוך 😀');
          await tester.tap(firstEditor, kind: PointerDeviceKind.mouse);
          await tester.pump(const Duration(milliseconds: 500));
          expect(editor.focusNode!.hasFocus, isTrue);
          expect(editor.controller!.selection.isCollapsed, isTrue);
          final editable = find.descendant(
            of: firstEditor,
            matching: find.byType(EditableText),
          );
          expect(
            tester.state<EditableTextState>(editable).renderEditable.hasFocus,
            isTrue,
          );
          await tester.enterText(firstEditor, 'עריכה ישירה אחרונה 😀');
          final latest = await latestSnapshot();
          expect(latest['revision'], 2);
          expect(
            (latest['changes'] as List).single['proposedText'],
            'עריכה ישירה אחרונה 😀',
          );
          expect(changeEvents.last['revision'], 2);
          expect(changeEvents.last['sectionIndices'], [0]);
          expect(editor.focusNode!.hasFocus, isTrue);
          editor.controller!.selection = const TextSelection.collapsed(
            offset: 3,
          );
          await tester.pump();
          expect(
            tester.widget<RtlTextField>(firstEditor).focusNode,
            same(editor.focusNode),
          );
          expect(editor.focusNode!.hasFocus, isTrue);
          expect(editor.controller!.selection.extentOffset, 3);
          await mount(size: 22);
          expect(displayed(0).join(' '), contains('עריכה ישירה אחרונה 😀'));
          expect(
            tester.widget<RtlTextField>(firstEditor).focusNode,
            same(editor.focusNode),
          );
          expect(editor.focusNode!.hasFocus, isTrue);
          expect(editor.controller!.selection.extentOffset, 3);
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(
              text: 'עריכה ישירה אחרונה 😀ק',
              selection: TextSelection.collapsed(offset: 22),
              composing: TextRange(start: 21, end: 22),
            ),
          );
          await tester.pump();
          expect(
            editor.controller!.value.composing,
            const TextRange(start: 21, end: 22),
          );
          expect(
            ((await latestSnapshot())['changes'] as List)
                .single['proposedText'],
            'עריכה ישירה אחרונה 😀ק',
          );
          await mount(size: 24);
          expect(
            editor.controller!.value.composing,
            const TextRange(start: 21, end: 22),
          );
          expect(editor.focusNode!.hasFocus, isTrue);
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(
              text: 'עריכה ישירה אחרונה 😀ק',
              selection: TextSelection.collapsed(offset: 22),
            ),
          );
          await tester.pump();
          expect((await latestSnapshot())['revision'], 3);
          for (final rejected in ['שתי\n<b>פסקאות</b>', '<b>תגית</b>']) {
            await tester.enterText(firstEditor, rejected);
            await tester.pump();
            expect(editor.controller!.text, 'עריכה ישירה אחרונה 😀ק');
            expect((await latestSnapshot())['revision'], 3);
          }
          editor.controller!.text = 'הדבקה ידנית\n<i>עם תגית</i>';
          await tester.pump();
          expect(editor.controller!.text, 'עריכה ישירה אחרונה 😀ק');
          expect((await latestSnapshot())['revision'], 3);
          editor.focusNode!.unfocus();
          if (!continuous) {
            tabs.first.lines.itemController.jumpTo(index: 30);
            await tester.pumpAndSettle();
            expect(
              displayed(0).join(' '),
              isNot(contains('עריכה ישירה אחרונה 😀ק')),
            );
            tabs.first.lines.itemController.jumpTo(index: 0);
            await tester.pumpAndSettle();
            expect(displayed(0).join(' '), contains('עריכה ישירה אחרונה 😀ק'));
          }
          for (final bloc in blocs) {
            expect((bloc.state as TextBookLoaded).content, source);
          }
          registry.reset('widget-correction', session['sessionId'], 0, 3);
          await tester.pumpAndSettle();
          expect(displayed(0).join(' '), contains('שורה א'));
          expect((await latestSnapshot())['changes'], isEmpty);
          await tester.runAsync(() => apply(4));
          await tester.pumpAndSettle();
          final ended = (await tester.runAsync(
            () => registry.end('widget-correction', session['sessionId'], 5),
          ))!;
          expect(ended['draft']['persisted'], isTrue);
          expect(
            (ended['changes'] as List).single['proposedText'],
            'נוסח מתוקן ארוך 😀',
          );
          await tester.pumpAndSettle();
          expect(displayed(0).join(' '), contains('שורה א'));
          expect(displayed(1).join(' '), contains('שורה א'));
          expect(find.byType(RtlTextField), findsNothing);
          for (final bloc in blocs) {
            expect((bloc.state as TextBookLoaded).content, source);
          }
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        },
      );
    }

    testWidgets(
      'סיום סשן מחזיר מיקוד לקורא רק מהשדה שלו ולא גונב מיקוד חיצוני',
      (
        tester,
      ) async {
        final registry = PluginCorrectionSessionService.instance;
        addTearDown(() => registry.removeOwner('focus-correction'));
        const source = ['שורה א', 'שורה ב'];
        final book = TextBook(id: 7, title: 'ספר בדיקה');
        final bloc = _RecordingTextBookBloc(
          _loadedState().copyWith(
            book: book,
            content: source,
            visibleIndices: const [0, 1],
          ),
        );
        final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
        final settings = StubSettingsBloc(SettingsState.initial());
        final notes = StubPersonalNotesBloc(
          const PersonalNotesState.initial(),
        );
        final external = FocusNode();
        addTearDown(settings.close);
        addTearDown(notes.close);
        addTearDown(tab.dispose);
        addTearDown(external.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  Focus(focusNode: external, child: const SizedBox(height: 1)),
                  Expanded(
                    child: MultiBlocProvider(
                      providers: [
                        BlocProvider<TextBookBloc>.value(value: bloc),
                        BlocProvider<SettingsBloc>.value(value: settings),
                        BlocProvider<PersonalNotesBloc>.value(value: notes),
                      ],
                      child: CombinedView(
                        data: source,
                        tab: tab,
                        openBookCallback: (_) {},
                        openLeftPaneTab: (_, {searchText}) {},
                        textSize: 18,
                        showCommentaryAsExpansionTiles: true,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Future<String> begin() async {
          final session = (await tester.runAsync(
            () => registry.begin(
              owner: 'focus-correction',
              tabId: PluginCorrectionSessionService.tabIdFor(tab),
              bookId: book.title,
              bookUid: 'id:7',
              libraryVersion: '1',
              loadSource: (index) async => source[index],
            ),
          ))!;
          await tester.pumpAndSettle();
          return session['sessionId'] as String;
        }

        Future<void> end(String id) =>
            tester.runAsync(() => registry.end('focus-correction', id, 0));

        var id = await begin();
        external.requestFocus();
        await tester.pump();
        await end(id);
        await tester.pumpAndSettle();
        expect(external.hasFocus, isTrue);

        id = await begin();
        expect(find.byType(RtlTextField), findsNothing);
        await activateCorrectionParagraph(
          tester,
          find.byWidgetPredicate(
            (widget) =>
                widget is PluginCorrectionParagraph && widget.sectionIndex == 0,
          ),
        );
        await tester.pump();
        await tester.tap(find.byType(RtlTextField).first);
        await tester.pump();
        await end(id);
        await tester.pumpAndSettle();
        expect(external.hasFocus, isFalse);
        expect(find.byType(RtlTextField), findsNothing);
        expect(
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<CombinedView>(),
          isNotNull,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      },
    );
  });

  group('shouldOpenPreviewLinkInBook', () {
    Link link(String type) => Link(
      heRef: 'יעד',
      index1: 1,
      path2: 'יעד.txt',
      index2: 2,
      connectionType: type,
    );

    test('משאיר קישור Linker במסלול פתיחת הספר', () {
      expect(shouldOpenPreviewLinkInBook(link('linker')), isTrue);
    });

    test('מפנה מפרש וקישור רגיל לחלוניות הצד', () {
      expect(shouldOpenPreviewLinkInBook(link('COMMENTARY')), isFalse);
      expect(shouldOpenPreviewLinkInBook(link('REFERENCE')), isFalse);
    });
  });

  group('activatePreviewCommentator', () {
    final link = Link(
      heRef: 'טורי זהב',
      index1: 1,
      path2: r'מפרשים\טורי זהב.txt',
      index2: 2,
      connectionType: 'COMMENTARY',
    );

    test('מוסיף מפרש שאינו פעיל לסוף הבחירה', () {
      expect(
        activatePreviewCommentator(
          activeCommentators: const ['שפתי כהן'],
          link: link,
        ),
        ['שפתי כהן', 'טורי זהב'],
      );
    });

    test('לחיצה על ציון אינה משנה את סדר המפרשים (issue #2015)', () {
      const active = ['שפתי כהן', 'טורי זהב', 'באר היטב'];
      expect(
        activatePreviewCommentator(activeCommentators: active, link: link),
        same(active),
      );
    });
  });

  group('shouldHandleCommentaryScrollTarget', () {
    test('רק כרטיס השורה שממנה נלחץ העוגן מגיב ליעד', () {
      expect(
        shouldHandleCommentaryScrollTarget(
          cardIndex: 4,
          targetLineIndex: 4,
        ),
        isTrue,
      );
      expect(
        shouldHandleCommentaryScrollTarget(
          cardIndex: 8,
          targetLineIndex: 4,
        ),
        isFalse,
      );
    });
  });

  group('buildCombinedViewContextMenuLinksForParagraph', () {
    test('מחזירה רק קישורים רגילים של הפסקה שנלחצה', () {
      final linksByLine = <int, List<Link>>{
        3: [
          Link(
            heRef: 'בראשית ג ב',
            index1: 3,
            path2: 'zfoo/zzz.txt',
            index2: 10,
            connectionType: 'REFERENCE',
          ),
          Link(
            heRef: 'בראשית ג',
            index1: 3,
            path2: 'foo/bar.txt',
            index2: 7,
            connectionType: 'REFERENCE',
          ),
          Link(
            heRef: 'רש"י על בראשית ג',
            index1: 3,
            path2: 'commentary/rashi.txt',
            index2: 7,
            connectionType: 'COMMENTARY',
          ),
          Link(
            heRef: 'בראשית ג inline',
            index1: 3,
            path2: 'foo/inline.txt',
            index2: 8,
            connectionType: 'REFERENCE',
            start: 1,
            end: 4,
          ),
        ],
        4: [
          Link(
            heRef: 'בראשית ד',
            index1: 4,
            path2: 'foo/other.txt',
            index2: 9,
            connectionType: 'REFERENCE',
          ),
        ],
      };

      final result = buildCombinedViewContextMenuLinksForParagraph(
        linksByLine: linksByLine,
        paragraphIndex: 2,
      );

      expect(result, hasLength(2));
      expect(result.map((link) => link.heRef), ['בראשית ג', 'בראשית ג ב']);
    });

    test('מאחדת את שאילתת הפסקה עם חלון הטעינה בלי כפילויות', () {
      Link reference(String path2) => Link(
        heRef: path2,
        index1: 3,
        path2: path2,
        index2: 7,
        connectionType: 'REFERENCE',
      );

      final result = buildCombinedViewContextMenuLinksForParagraph(
        linksByLine: {
          3: [reference('a.txt')],
        },
        paragraphIndex: 2,
        queriedLinks: [reference('a.txt'), reference('b.txt')],
      );

      expect(result.map((link) => link.path2), ['a.txt', 'b.txt']);
    });

    test('איחוד ללא בחירה שומר סעיף שהפניה כללית מכסה', () {
      const raw = '<b data-otzaria-tur-seif="true">[סעיף א]</b> גוף';
      final section = Link(
        heRef: 'מנחות, לו., ו',
        index1: 1,
        path2: 'מנחות',
        index2: 1324,
        anchorStart: 1,
        anchorEnd: 7,
        connectionType: LinkTypes.linker,
      );

      for (final (source, end, covers) in [
        (1, 1325, true),
        (2, 1325, false),
        (1, 1323, false),
      ]) {
        final general = Link(
          heRef: 'מנחות, לו., א',
          heRefEnd: 'מנחות, לו., ז',
          index1: source,
          path2: 'מנחות',
          index2: 1319,
          index2End: end,
          connectionType: LinkTypes.related,
        );
        expect(
          general.fallbackDisplayReference,
          section.fallbackDisplayReference,
        );
        for (final candidates in [
          [general, section],
          [section, general],
        ]) {
          final result = buildCombinedViewContextMenuLinksForParagraph(
            linksByLine: {1: candidates},
            paragraphIndex: 0,
            sectionState: _loadedState().copyWith(content: const [raw, 'ב']),
          );
          expect(
            result.single.index2,
            covers ? section.index2 : general.index2,
          );
        }
      }
    });

    test('מחזירה רשימה ריקה כשאין קישורים לפסקה', () {
      final result = buildCombinedViewContextMenuLinksForParagraph(
        linksByLine: const <int, List<Link>>{},
        paragraphIndex: 10,
      );

      expect(result, isEmpty);
    });
  });

  for (final pageShape in [false, true]) {
    testWidgets('העתקת בחירה עם ציון טעון מחברותא על פסחים ($pageShape)', (
      tester,
    ) async {
      final loaded = _loadedState().copyWith(
        book: TextBook(title: 'חברותא על פסחים', id: 6818),
        content: const [pesachimNoteLine],
        bookNotes: pesachimBookNotes(0),
        visibleIndices: const [0],
        showPageShapeView: pageShape,
      );
      final textBloc = _RecordingTextBookBloc(loaded);
      final tab = TextBookTab(
        book: loaded.book,
        index: 0,
        blocOverride: textBloc,
      );
      addTearDown(tab.dispose);
      final notesBloc = StubPersonalNotesBloc(
        const PersonalNotesState.initial(),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      addTearDown(notesBloc.close);
      addTearDown(settingsBloc.close);
      final copies = <({String plainText, String htmlText})>[];
      debugSelectedTextCopyHandler = copies.add;
      addTearDown(() => debugSelectedTextCopyHandler = null);
      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBloc),
              BlocProvider<PersonalNotesBloc>.value(value: notesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: pageShape
                  ? SimpleTextViewer(
                      content: loaded.content,
                      fontSize: 18,
                      openBookCallback: (_) {},
                      isMainText: true,
                    )
                  : CombinedView(
                      data: loaded.content,
                      tab: tab,
                      openBookCallback: (_) {},
                      openLeftPaneTab: (_, {searchText}) {},
                      textSize: 18,
                      showCommentaryAsExpansionTiles: false,
                    ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final region = find.bySubtype<SelectableRegion>().first;
      tester.widget<SelectableRegion>(region).onSelectionChanged!(
        const SelectedContent(plainText: '$pesachimNoteSelection (1)'),
      );
      await tester.pump();
      final menus = find.byType(AppContextMenuRegion).first;
      final menu = tester
          .widget<AppContextMenuRegion>(menus)
          .menuBuilder(
            tester.element(menus),
            tester.getCenter(menus),
          );
      final copy = menu
          .expand((entry) => entry.iconRowActions ?? const [])
          .singleWhere((action) => action.label == 'העתקה');
      copy.onTap!();
      await tester.pump();
      final withMarker = copies.single;
      const markerHtml = ' <sup class="footnote-marker">(1)</sup>';
      final expectedHtml = pesachimNoteSelection.replaceFirst(
        'לאור הנר,',
        '<b>לאור הנר,</b>',
      );
      expect(withMarker.plainText, '$pesachimNoteSelection (1)');
      expect(withMarker.htmlText, '$expectedHtml$markerHtml');

      final copyAs = menu.singleWhere((entry) => entry.label == 'העתק כ...');
      copyAs.childrenBuilder!()
          .singleWhere((entry) => entry.label == 'ציוני המפרשים')
          .onTap!();
      copyAs.childrenBuilder!()
          .singleWhere((entry) => entry.label == 'העתק')
          .onTap!();
      await tester.pump();
      expect(copies, hasLength(2));
      final withoutMarker = copies.last;
      expect(withoutMarker.plainText, pesachimNoteSelection);
      expect(
        withoutMarker.htmlText,
        withMarker.htmlText.replaceFirst(markerHtml, ''),
      );
      expect(withoutMarker.htmlText, isNot(contains('(1)')));
    });

    testWidgets('קישור לדף שומר את הסעיף הנבחר: צורת הדף=$pageShape', (
      tester,
    ) async {
      const selected = 'גוף שני';
      const firstPart =
          '<b data-otzaria-tur-seif="true">[סעיף א]</b> גוף ראשון ';
      const raw =
          '$firstPart<b data-otzaria-tur-seif="true">[סעיף ב]</b> $selected';
      Link section(String letter, int index, int start) => Link(
        heRef: 'מנחות, לו., $letter',
        path2: 'מנחות',
        index1: 1,
        index2: index,
        connectionType: 'linker',
        anchorStart: start,
        anchorEnd: start + 6,
      );
      final first = section('א', 1319, 1);
      final second = section('ו', 1324, '[סעיף א] גוף ראשון ['.length);
      expect(first.fallbackDisplayReference, second.fallbackDisplayReference);
      final loaded = _loadedState().copyWith(
        content: const [raw],
        linksByLine: {
          1: [first, second],
        },
      );
      final textBloc = _RecordingTextBookBloc(loaded);
      final tab = TextBookTab(
        book: loaded.book,
        index: 0,
        blocOverride: textBloc,
      );
      addTearDown(tab.dispose);
      final notesBloc = StubPersonalNotesBloc(
        const PersonalNotesState.initial(),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      addTearDown(notesBloc.close);
      addTearDown(settingsBloc.close);

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBloc),
              BlocProvider<PersonalNotesBloc>.value(value: notesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: pageShape
                  ? SimpleTextViewer(
                      content: loaded.content,
                      fontSize: 18,
                      openBookCallback: (_) {},
                      isMainText: true,
                    )
                  : CombinedView(
                      data: loaded.content,
                      tab: tab,
                      openBookCallback: (_) {},
                      openLeftPaneTab: (_, {searchText}) {},
                      textSize: 18,
                      showCommentaryAsExpansionTiles: false,
                    ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester
          .widget<SelectableRegion>(find.bySubtype<SelectableRegion>().first)
          .onSelectionChanged!(const SelectedContent(plainText: selected));
      await tester.pump();

      final region = find.byType(AppContextMenuRegion).first;
      final context = tester.element(region);
      final entries = tester
          .widget<AppContextMenuRegion>(region)
          .menuBuilder(context, tester.getCenter(region))
          .singleWhere((entry) => entry.label == 'קישורים')
          .childrenBuilder!();
      final preview =
          entries
                  .where((entry) => entry.hoverPreviewBuilder != null)
                  .single
                  .hoverPreviewBuilder!(context)
              as LinkHoverPreviewContent;
      expect(preview.link.index2, 1324);
      expect(preview.link, same(second));
    });

    for (final notesTabActive in [false, true]) {
      testWidgets(
        'ריחוף מציג רק הערות העוגן: צורת הדף=$pageShape, חלונית פתוחה=$notesTabActive',
        (tester) async {
          addTearDown(LinkPreviewOverlay.dismiss);
          final loaded = _loadedState().copyWith(
            content: const ['ראשונה שנייה'],
          );
          final textBloc = _RecordingTextBookBloc(loaded);
          final tab = TextBookTab(
            book: loaded.book,
            index: 0,
            blocOverride: textBloc,
          );
          addTearDown(tab.dispose);
          PersonalNote note(String id, String anchor) => PersonalNote(
            id: id,
            bookId: loaded.book.title,
            lineNumber: 1,
            displayTitle: anchor,
            anchorText: anchor,
            lastKnownLineNumber: 1,
            status: PersonalNoteStatus.located,
            content: 'תוכן $id',
            contentPlain: 'תוכן $id',
            contentFormat: PersonalNoteContentFormat.plain,
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          );
          final notes = [note('first', 'ראשונה'), note('second', 'שנייה')];
          final notesBloc = StubPersonalNotesBloc(
            const PersonalNotesState.initial().copyWith(
              bookId: loaded.book.title,
              locatedNotes: notes,
            ),
          );
          final settingsBloc = StubSettingsBloc(SettingsState.initial());
          addTearDown(notesBloc.close);
          addTearDown(settingsBloc.close);
          await tester.pumpWidget(
            MaterialApp(
              home: MultiBlocProvider(
                providers: [
                  BlocProvider<TextBookBloc>.value(value: textBloc),
                  BlocProvider<PersonalNotesBloc>.value(value: notesBloc),
                  BlocProvider<SettingsBloc>.value(value: settingsBloc),
                ],
                child: Scaffold(
                  body: pageShape
                      ? SimpleTextViewer(
                          content: loaded.content,
                          fontSize: 18,
                          openBookCallback: (_) {},
                          isMainText: true,
                          isPersonalNotesTabActive: notesTabActive,
                        )
                      : CombinedView(
                          data: loaded.content,
                          tab: tab,
                          openBookCallback: (_) {},
                          openLeftPaneTab: (_, {searchText}) {},
                          textSize: 18,
                          showCommentaryAsExpansionTiles: false,
                          isPersonalNotesTabActive: () => notesTabActive,
                        ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final text = tester
              .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
              .firstWhere((text) => text.text.contains('otzaria://note?'));
          final urls = RegExp(r'href="([^"]+)"')
              .allMatches(text.text)
              .map((match) => match.group(1)!)
              .where((url) => url.startsWith('otzaria://note?'))
              .toList();
          expect(urls, hasLength(2));
          for (var i = 0; i < urls.length; i++) {
            text.onAnchorHover!(urls[i], const Offset(100, 100));
            await tester.pump(const Duration(milliseconds: 279));
            expect(find.byType(PersonalNotesListView), findsNothing);
            await tester.pump(const Duration(milliseconds: 2));
            await tester.pump();
            final preview = tester.widget<PersonalNotesListView>(
              find.byType(PersonalNotesListView),
            );
            expect(preview.notes.map((note) => note.id), [notes[i].id]);
            LinkPreviewOverlay.dismiss();
            await tester.pump();
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  // #7500: בחלונית ההערה (הערה מוטמעת והערות אישיות) פס הגלילה ישב בתוך
  // ריווח החלונית — רחוק משוליה וצמוד לטקסט.
  for (final pageShape in [false, true]) {
    for (final personal in [false, true]) {
      testWidgets(
        'פס הגלילה בחלונית ${personal ? 'הערות אישיות' : 'הערה מוטמעת'} '
        'בשולי החלונית: צורת הדף=$pageShape',
        variant: TargetPlatformVariant.only(TargetPlatform.macOS),
        (tester) async {
          addTearDown(LinkPreviewOverlay.dismiss);
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1000, 700);
          addTearDown(tester.view.reset);
          final longText = List.filled(
            40,
            'הערת העורך על הגירסה בכתב יד.',
          ).join(' ');
          final loaded = _loadedState().copyWith(
            content: const ['ראשונה שנייה<sup class="footnote-marker">א</sup>'],
            bookNotes: (BookNotesBuilder()..add(0, 0, 'א', longText)).build(),
            visibleIndices: const [0],
            showPageShapeView: pageShape,
          );
          final textBloc = _RecordingTextBookBloc(loaded);
          final tab = TextBookTab(
            book: loaded.book,
            index: 0,
            blocOverride: textBloc,
          );
          addTearDown(tab.dispose);
          final note = PersonalNote(
            id: 'n1',
            bookId: loaded.book.title,
            lineNumber: 1,
            displayTitle: 'ראשונה',
            anchorText: 'ראשונה',
            lastKnownLineNumber: 1,
            status: PersonalNoteStatus.located,
            content: longText,
            contentPlain: longText,
            contentFormat: PersonalNoteContentFormat.plain,
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          );
          final notesBloc = StubPersonalNotesBloc(
            const PersonalNotesState.initial().copyWith(
              bookId: loaded.book.title,
              locatedNotes: personal ? [note] : const [],
            ),
          );
          final settingsBloc = StubSettingsBloc(SettingsState.initial());
          addTearDown(notesBloc.close);
          addTearDown(settingsBloc.close);
          // החלונית ב-overlay של האפליקציה, ולכן הספקים מעל MaterialApp.
          await tester.pumpWidget(
            MultiBlocProvider(
              providers: [
                BlocProvider<TextBookBloc>.value(value: textBloc),
                BlocProvider<PersonalNotesBloc>.value(value: notesBloc),
                BlocProvider<SettingsBloc>.value(value: settingsBloc),
              ],
              child: MaterialApp(
                scrollBehavior: const EdgeScrollbarBehavior.right(),
                home: Scaffold(
                  body: pageShape
                      ? SimpleTextViewer(
                          content: loaded.content,
                          fontSize: 18,
                          openBookCallback: (_) {},
                          isMainText: true,
                        )
                      : CombinedView(
                          data: loaded.content,
                          tab: tab,
                          openBookCallback: (_) {},
                          openLeftPaneTab: (_, {searchText}) {},
                          textSize: 18,
                          showCommentaryAsExpansionTiles: false,
                        ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final scheme = personal ? 'otzaria://note?' : 'otzaria://book-note';
          final text = tester
              .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
              .firstWhere((text) => text.text.contains(scheme));
          final url = RegExp(r'href="([^"]+)"')
              .allMatches(text.text)
              .map((match) => match.group(1)!)
              .firstWhere((url) => url.startsWith(scheme));
          text.onAnchorHover!(url, const Offset(500, 100));
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pumpAndSettle();

          final content = personal
              ? find.byType(PersonalNotesListView)
              : find.byType(InlineBookNotePreviewContent);
          final panel = tester.getRect(
            find
                .descendant(
                  of: find.byKey(const ValueKey('link-preview-panel')),
                  matching: find.byType(Material),
                )
                .first,
          );
          final bar = tester
              .renderObjectList<RenderCustomPaint>(
                find.descendant(
                  of: content,
                  matching: find.byType(CustomPaint),
                ),
              )
              .singleWhere((r) => r.foregroundPainter is ScrollbarPainter);
          final painter = bar.foregroundPainter! as ScrollbarPainter;
          final thumbRight =
              bar.localToGlobal(Offset(bar.size.width, 0)).dx -
              painter.crossAxisMargin;
          final body = tester.getRect(
            find
                .descendant(
                  of: content,
                  matching: personal
                      ? find.byType(PersonalNoteContentView)
                      : find.byType(SmartTextWidget),
                )
                .first,
          );
          final position = tester
              .state<ScrollableState>(
                find.descendant(of: content, matching: find.byType(Scrollable)),
              )
              .position;
          // יש מה לגלול — אחרת אין פס.
          expect(position.maxScrollExtent, greaterThan(0));
          // האגודל בשולי החלונית, לא בתוך הריווח שלה.
          expect(
            panel.right - thumbRight,
            AppTokens.scrollbarMargin,
            reason: 'האגודל רחוק משולי החלונית',
          );
          // הטקסט שומר על ריווח החלונית משני הצדדים, והמרווח בינו לבין
          // האגודל גדל.
          expect(panel.right - body.right, AppTokens.spaceMD);
          expect(body.left - panel.left, AppTokens.spaceMD);
          expect(
            thumbRight - painter.thickness - body.right,
            greaterThan(AppTokens.scrollbarContentGap),
            reason: 'האגודל צמוד לטקסט',
          );
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  group('shouldShowOpenLinksPaneEntry', () {
    test('מחזירה true כשיש קישורים וטאב הקישורים אינו פעיל', () {
      expect(
        shouldShowOpenLinksPaneEntry(
          hasLinks: true,
          isLinksTabActive: false,
        ),
        isTrue,
      );
    });

    test('מחזירה false כשאין קישורים', () {
      expect(
        shouldShowOpenLinksPaneEntry(
          hasLinks: false,
          isLinksTabActive: false,
        ),
        isFalse,
      );
    });

    test('מחזירה false כשטאב הקישורים כבר פעיל', () {
      expect(
        shouldShowOpenLinksPaneEntry(
          hasLinks: true,
          isLinksTabActive: true,
        ),
        isFalse,
      );
    });
  });

  group('shouldClearSelectionOnExternalChange', () {
    test('מחזירה false כש-activeOwner הוא null (ניקוי בעלות)', () {
      // אחרי clear ה-controller מודיע עם activeOwner=null — אין אזור אחר
      // שתפס בעלות, ולכן אין מה לנקות.
      final selfOwner = Object();
      expect(
        shouldClearSelectionOnExternalChange(
          activeOwner: null,
          selfOwner: selfOwner,
          hasOwnSelection: true,
        ),
        isFalse,
      );
    });

    test('מחזירה false כש-activeOwner זהה ל-selfOwner', () {
      // אנחנו הבעלים — ניקוי כאן היה מוחק את הבחירה שהמשתמש בדיוק סימן.
      final selfOwner = Object();
      expect(
        shouldClearSelectionOnExternalChange(
          activeOwner: selfOwner,
          selfOwner: selfOwner,
          hasOwnSelection: true,
        ),
        isFalse,
      );
    });

    test(
      "מחזירה false כשאזור חיצוני מקבל בעלות אבל אין לנו בחירה משלנו לנקות",
      () {
        final selfOwner = Object();
        final commentaryOwner = Object();
        expect(
          shouldClearSelectionOnExternalChange(
            activeOwner: commentaryOwner,
            selfOwner: selfOwner,
            hasOwnSelection: false,
          ),
          isFalse,
        );
      },
    );

    test(
      'הבעלות עוברת למפרש בזמן שיש בחירה בטקסט הראשי — מנקים, אך רק דרך '
      'clearSelection ולא בהחלפת מפתח (issue #674)',
      () {
        // התרחיש של #674: המשתמש סימן בטקסט הראשי, ואז סימן במפרש שמתחת.
        // התשובה כאן היא true (יש בחירה ישנה לנקות) — ולכן קריטי שהניקוי
        // בפועל ייעשה ב-clearSelection: החלפת מפתח הייתה הורסת את כרטיס
        // המפרשים המקונן יחד עם הבחירה החדשה שבתוכו.
        final mainTextOwner = Object();
        final commentaryOwner = Object();
        expect(
          shouldClearSelectionOnExternalChange(
            activeOwner: commentaryOwner,
            selfOwner: mainTextOwner,
            hasOwnSelection: true,
          ),
          isTrue,
        );
      },
    );
  });

  group('commentarySelectionForCopy', () {
    test('מחזירה null ללא controller', () {
      expect(
        commentarySelectionForCopy(
          controller: null,
          mainTextOwner: Object(),
        ),
        isNull,
      );
    });

    test('מחזירה null לבחירה ריקה', () {
      final controller = SelectionSyncController();
      addTearDown(controller.dispose);
      controller.activate(Object(), selectionText: '  ');

      expect(
        commentarySelectionForCopy(
          controller: controller,
          mainTextOwner: Object(),
        ),
        isNull,
      );
    });

    test('אינה נופלת לבחירה ששייכת לטקסט הראשי', () {
      final controller = SelectionSyncController();
      addTearDown(controller.dispose);
      final mainTextOwner = Object();
      controller.activate(mainTextOwner, selectionText: 'בחירת טקסט ראשי');

      expect(
        commentarySelectionForCopy(
          controller: controller,
          mainTextOwner: mainTextOwner,
        ),
        isNull,
      );
    });

    test('מחזירה בחירת מפרש ואת הקישור שלה', () {
      final controller = SelectionSyncController();
      addTearDown(controller.dispose);
      final link = Link(
        heRef: 'בראשית א א',
        index1: 1,
        path2: 'רש"י.txt',
        index2: 1,
        connectionType: 'COMMENTARY',
      );
      controller.activate(
        Object(),
        selectionText: 'בחירת מפרש',
        selectionLink: link,
      );

      final selection = commentarySelectionForCopy(
        controller: controller,
        mainTextOwner: Object(),
      );

      expect(selection?.text, 'בחירת מפרש');
      expect(selection?.link, same(link));
    });
  });

  // issue #2533: ספר שנפתח מקישור ?m= גולל אל המילים המודגשות ולא לראש הקטע.
  testWidgets('פתיחה עם הדגשה מקישור גוללת אל המילים בתוך שורה ארוכה', (
    tester,
  ) async {
    if (!await tryInitSearchEngine()) {
      markTestSkipped(searchEngineSkipReason);
      return;
    }
    final longLine = '${List.filled(80, 'מילה').join(' ')} יעד ההדגשה סוף';
    final content = ['שורה', 'שורה', longLine];
    final textBookBloc = _RecordingTextBookBloc(
      _loadedState().copyWith(
        content: content,
        visibleIndices: const [2],
        highlightText: 'יעד ההדגשה',
        permanentHighlightLine: 2,
      ),
    );
    addTearDown(textBookBloc.close);
    final tab = TextBookTab(book: TextBook(title: 'ספר בדיקה'), index: 2);
    addTearDown(tab.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(
              value: StubPersonalNotesBloc(
                const PersonalNotesState.initial(),
              ),
            ),
            BlocProvider<SettingsBloc>.value(
              value: StubSettingsBloc(SettingsState.initial()),
            ),
          ],
          child: Scaffold(
            body: CombinedView(
              data: content,
              openBookCallback: (_) {},
              openLeftPaneTab: (_, {searchText}) {},
              textSize: 18,
              showCommentaryAsExpansionTiles: true,
              tab: tab,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tab.lines.position.value?.topLine, 2);
    expect(tab.lines.position.value?.intraLineFraction, greaterThan(0.9));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
  });

  group('אזור הבחירה של התצוגה המשולבת (issue #674)', () {
    Future<SelectionSyncController> pumpCombinedView(
      WidgetTester tester,
    ) async {
      final controller = SelectionSyncController();
      addTearDown(controller.dispose);
      final textBookBloc = _ClosedTextBookBloc(_loadedState());
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      final personalNotesBloc = StubPersonalNotesBloc(
        PersonalNotesState(
          isLoading: false,
          bookId: 'ספר בדיקה',
          locatedNotes: const [],
          missingNotes: const [],
          errorMessage: null,
          filteredLocatedNotes: const [],
          filteredMissingNotes: const [],
        ),
      );
      final tab = TextBookTab(book: TextBook(title: 'ספר בדיקה'), index: 0);
      addTearDown(tab.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: CombinedView(
                data: const ['שורה א'],
                openBookCallback: (_) {},
                openLeftPaneTab: (_, {searchText}) {},
                textSize: 18,
                showCommentaryAsExpansionTiles: true,
                selectionSyncController: controller,
                tab: tab,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 20));
      });
      return controller;
    }

    testWidgets(
      'ה-SelectionArea נושא מפתח יציב ולא מפתח שנגזר ממצב הבחירה',
      (tester) async {
        // נסיגה לדפוס הישן — ValueKey('combined_selection_$revision') — גרמה
        // לכך שכל מעבר בעלות בחירה בנה מחדש את תת-העץ, כולל כרטיס המפרשים
        // המקונן, ואיתו נמחקה הבחירה שהמשתמש זה עתה סימן במפרש.
        await pumpCombinedView(tester);

        expect(_combinedSelectionAreaFinder(), findsOneWidget);
      },
    );

    testWidgets('יירוט ההעתקה ממוקם מעל ה-SelectionArea', (tester) async {
      // מתחת ל-SelectionArea מנגנון ה-override של CopySelectionTextIntent
      // אינו רואה אותו, ואז רצה העתקת ברירת המחדל של Flutter — שכותבת ללוח
      // גם בחירה מכווצת (plainText ריק), וזה הפריט הריק שדווח.
      await pumpCombinedView(tester);

      expect(
        find.ancestor(
          of: _combinedSelectionAreaFinder(),
          matching: find.byType(SelectionCopyShortcuts),
        ),
        findsOneWidget,
      );
    });

    testWidgets('מעבר בעלות לכרטיס המפרשים אינו הורס את אזור הטקסט הראשי', (
      tester,
    ) async {
      final controller = await pumpCombinedView(tester);

      SelectableRegionState region() => tester.state<SelectableRegionState>(
        find.descendant(
          of: _combinedSelectionAreaFinder(),
          matching: find.bySubtype<SelectableRegion>(),
        ),
      );

      final regionBefore = region();
      region().selectAll();
      await tester.pump();
      // בלי בחירה משלנו מסלול הניקוי יוצא מוקדם, והטסט היה עובר ריק מתוכן.
      expect(
        controller.activeOwner,
        isNotNull,
        reason: 'הבחירה בטקסט הראשי חייבת להיווצר כדי שהתרחיש ייבדק',
      );

      // כרטיס המפרשים תופס בעלות בזמן שלטקסט הראשי יש בחירה — בדיוק התרחיש
      // שבו הבאג התרחש.
      controller.activate(Object());
      await tester.pump();

      expect(region(), same(regionBefore));
    });
  });

  testWidgets('disposing the view cancels its bloc subscriptions', (
    tester,
  ) async {
    final textBookBloc = _ListenerCountingTextBookBloc(_loadedState());
    addTearDown(textBookBloc.close);
    final tab = TextBookTab(book: TextBook(title: 'ספר בדיקה'), index: 0);
    addTearDown(tab.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(
              value: StubPersonalNotesBloc(
                PersonalNotesState(
                  isLoading: false,
                  bookId: 'ספר בדיקה',
                  locatedNotes: const [],
                  missingNotes: const [],
                  errorMessage: null,
                  filteredLocatedNotes: const [],
                  filteredMissingNotes: const [],
                ),
              ),
            ),
            BlocProvider<SettingsBloc>.value(
              value: StubSettingsBloc(SettingsState.initial()),
            ),
          ],
          child: Scaffold(
            body: CombinedView(
              data: const ['שורה א'],
              openBookCallback: (_) {},
              openLeftPaneTab: (_, {searchText}) {},
              textSize: 18,
              showCommentaryAsExpansionTiles: true,
              tab: tab,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(textBookBloc.activeListeners, greaterThan(0));

    // The bloc belongs to the tab and outlives the view.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
    expect(textBookBloc.activeListeners, 0);
  });

  testWidgets('ההערות נטענות מהתיקייה של הספר האישי הפתוח', (tester) async {
    TextBook book(int folder) => TextBook(
      title: 'ספר בדיקה',
      source: BookSource.user,
      categoryId: folder,
    );
    final textBloc = _RecordingTextBookBloc(_loadedState());
    final notesBloc = _RecordingNotesBloc();
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    addTearDown(notesBloc.close);
    addTearDown(settingsBloc.close);
    for (final folder in [10, 20]) {
      final tab = TextBookTab(
        book: book(folder),
        index: 0,
        blocOverride: textBloc,
      );
      addTearDown(tab.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBloc),
              BlocProvider<PersonalNotesBloc>.value(value: notesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: CombinedView(
                data: const ['שורה א'],
                openBookCallback: (_) {},
                openLeftPaneTab: (_, {searchText}) {},
                textSize: 18,
                showCommentaryAsExpansionTiles: false,
                tab: tab,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        notesBloc.loads.last,
        LoadPersonalNotes('ספר בדיקה|user', categoryId: folder),
      );
    }
  });

  testWidgets('לחיצה על פסקה לא שולחת event ל-bloc סגור', (tester) async {
    final textBookBloc = _ClosedTextBookBloc(_loadedState());
    final personalNotesBloc = StubPersonalNotesBloc(
      PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: const [],
        missingNotes: const [],
        errorMessage: null,
        filteredLocatedNotes: const [],
        filteredMissingNotes: const [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final tab = TextBookTab(
      book: TextBook(title: 'ספר בדיקה'),
      index: 0,
    );

    addTearDown(tab.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: CombinedView(
              data: const ['שורה א'],
              openBookCallback: (_) {},
              openLeftPaneTab: (_, {searchText}) {},
              textSize: 18,
              showCommentaryAsExpansionTiles: false,
              tab: tab,
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.tap(find.byType(EnhancedGestureDetector).first);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));

    expect(textBookBloc.addWasCalled, isFalse);
    expect(tester.takeException(), isNull);
  });

  for (final pageShape in [false, true]) {
    final view = pageShape ? 'צורת הדף' : 'הקורא המשולב';
    testWidgets('ציטוט מיובא ב$view נפתח במיקום המדויק גם אחרי קישור קיים', (
      tester,
    ) async {
      const rawLine = 'ראשון 😀 &amp; אחרון';
      final existing = Link(
        heRef: 'קישור קודם',
        index1: 1,
        path2: 'ספר קודם',
        index2: 1,
        connectionType: LinkTypes.reference,
        start: 0,
        end: 5,
      );
      final citation = Link(
        heRef: 'ציטוט',
        index1: 1,
        path2: 'ספר יעד',
        index2: 3,
        targetCategoryId: 7,
        targetSource: BookSource.attached('test-source'),
        connectionType: LinkTypes.linker,
        anchorStart: rawLine.indexOf('&amp;'),
        anchorEnd: rawLine.length,
        anchorOffsetsAreRaw: true,
      );
      final links = [existing, citation];
      final state = _loadedState().copyWith(
        content: const [rawLine],
        links: links,
        linksByLine: {1: links},
      );
      final textBookBloc = _RecordingTextBookBloc(state);
      final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
      final settings = StubSettingsBloc(SettingsState.initial());
      final tab = TextBookTab(book: state.book, index: 0);
      final opened = <TextBookTab>[];
      addTearDown(textBookBloc.close);
      addTearDown(notes.close);
      addTearDown(settings.close);
      addTearDown(tab.dispose);
      var linksPaneOpen = false;

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
            BlocProvider<SettingsBloc>.value(value: settings),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: pageShape
                  ? SimpleTextViewer(
                      content: const [rawLine],
                      isMainText: true,
                      fontSize: 18,
                      openBookCallback: (tab) => opened.add(tab as TextBookTab),
                    )
                  : CombinedView(
                      data: const [rawLine],
                      openBookCallback: (tab) => opened.add(tab as TextBookTab),
                      openLeftPaneTab: (_, {searchText}) {},
                      onOpenLinksPane: () => linksPaneOpen = true,
                      textSize: 18,
                      showCommentaryAsExpansionTiles: false,
                      tab: tab,
                    ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      const url = 'otzaria://anchor?ref=0_0&range=1';
      final text = tester
          .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
          .firstWhere(
            (widget) => widget.text.contains('אחרון'),
          );
      expect(text.text, contains('otzaria://inline-link'));
      expect(text.text, contains('href="$url">&amp; אחרון</a>'));
      text.onAnchorTap!(url);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      final target = opened.single;
      addTearDown(target.dispose);
      expect(target.book.title, 'ספר יעד');
      expect(target.book.source, citation.targetSource);
      expect(target.book.categoryId, 7);
      expect(target.index, 2);
      expect(linksPaneOpen, isFalse);
    });
  }

  // #7926: בתפריט "מפרשים על פסקה זו" לכל מפרש יש הצצה בריחוף (#7203), אבל
  // לרשומת "הערות" לא הייתה — אפשר היה רק לבחור אותה ולראות בסרגל הצד.
  for (final pageShape in [false, true]) {
    testWidgets('ריחוף על "הערות" בתפריט המפרשים מציג את הערות הפסקה: '
        'צורת הדף=$pageShape', (tester) async {
      addTearDown(LinkPreviewOverlay.dismiss);
      const raw =
          'שורה<sup class="footnote-marker">א</sup><i class="footnote">גוף ההערה הראשונה</i>'
          ' המשך<sup class="footnote-marker">ב</sup><i class="footnote">גוף ההערה השנייה</i>';
      final loaded = _loadedState().copyWith(
        content: const [raw, 'שורה אחרת'],
        availableCommentators: const [kNotesCommentatorTitle],
        commentatorGroups: const [
          CommentatorGroup(
            title: 'שאר מפרשים',
            commentators: [kNotesCommentatorTitle],
          ),
        ],
        visibleIndices: const [0, 1],
      );
      final textBloc = _RecordingTextBookBloc(loaded);
      final tab = TextBookTab(
        book: loaded.book,
        index: 0,
        blocOverride: textBloc,
      );
      addTearDown(tab.dispose);
      final notesBloc = StubPersonalNotesBloc(
        const PersonalNotesState.initial(),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      addTearDown(notesBloc.close);
      addTearDown(settingsBloc.close);

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBloc),
              BlocProvider<PersonalNotesBloc>.value(value: notesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: pageShape
                  ? SimpleTextViewer(
                      content: loaded.content,
                      fontSize: 18,
                      openBookCallback: (_) {},
                      isMainText: true,
                    )
                  : CombinedView(
                      data: loaded.content,
                      tab: tab,
                      openBookCallback: (_) {},
                      openLeftPaneTab: (_, {searchText}) {},
                      textSize: 18,
                      showCommentaryAsExpansionTiles: false,
                    ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final region = find.byType(AppContextMenuRegion).first;
      final context = tester.element(region);
      final menu = tester
          .widget<AppContextMenuRegion>(region)
          .menuBuilder(context, tester.getCenter(region));
      final commentators = menu
          .singleWhere(
            (entry) => entry.label == kParagraphCommentatorsMenuLabel,
          )
          .childrenBuilder!();
      await tester.pumpAndSettle();
      final notesEntry = commentators.singleWhere(
        (entry) => entry.label == kNotesCommentatorTitle,
      );
      expect(notesEntry.hoverPreviewBuilder, isNotNull);

      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<SettingsBloc>.value(
            value: settingsBloc,
            child: Scaffold(
              body: Builder(builder: notesEntry.hoverPreviewBuilder!),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final shown = tester
          .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
          .map((widget) => widget.text)
          .join('\n');
      expect(shown, contains('גוף ההערה הראשונה'));
      expect(shown, contains('גוף ההערה השנייה'));
      expect(shown, isNot(contains('שורה אחרת')));
      expect(find.text(kNotesCommentatorTitle), findsOneWidget);
    });
  }

  // #7631: בחלונית הצפה של קישור לא הייתה דרך לדווח על יעד שגוי, אף שהפעולה
  // קיימת בתפריטי הקישורים.
  for (final pageShape in [false, true]) {
    testWidgets(
      'חלונית הקישור הצפה מציעה "דווח על יעד הקישור": צורת הדף=$pageShape',
      (tester) async {
        final link = Link(
          heRef: 'בראשית לז, א',
          index1: 1,
          path2: 'בראשית',
          index2: 1,
          connectionType: 'reference',
          anchorStart: 0,
          anchorLabel: 'א',
        );
        final textBookBloc = _RecordingTextBookBloc(
          _loadedState().copyWith(
            links: [link],
            linksByLine: {
              1: [link],
            },
          ),
        );
        final personalNotesBloc = StubPersonalNotesBloc(
          const PersonalNotesState.initial(),
        );
        final settingsBloc = StubSettingsBloc(SettingsState.initial());
        final tab = TextBookTab(book: TextBook(title: 'ספר בדיקה'), index: 0);
        addTearDown(textBookBloc.close);
        addTearDown(personalNotesBloc.close);
        addTearDown(settingsBloc.close);
        addTearDown(tab.dispose);
        addTearDown(LinkPreviewOverlay.dismiss);

        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: pageShape
                    ? SimpleTextViewer(
                        content: const ['שורה א'],
                        fontSize: 18,
                        openBookCallback: (_) {},
                        isMainText: true,
                      )
                    : CombinedView(
                        data: const ['שורה א'],
                        openBookCallback: (_) {},
                        openLeftPaneTab: (_, {searchText}) {},
                        textSize: 18,
                        showCommentaryAsExpansionTiles: false,
                        tab: tab,
                      ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        const url = 'otzaria://anchor?ref=0_0';
        final smartText = tester
            .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
            .firstWhere((widget) => widget.text.contains(url));
        smartText.onAnchorHover!(url, const Offset(100, 100));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();

        final preview = tester.widget<LinkHoverPreviewContent>(
          find.byType(LinkHoverPreviewContent),
        );
        expect(preview.link, same(link));
        expect(find.byTooltip('דווח על יעד הקישור'), findsOneWidget);

        await tester.tap(find.byTooltip('דווח על יעד הקישור'));
        await tester.pump();
        expect(find.byType(LinkHoverPreviewContent), findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('כניסה חוזרת לעוגן הפעיל אינה בונה מחדש את הפופאפ', (
    tester,
  ) async {
    final link = Link(
      heRef: 'מפרש א, א',
      index1: 1,
      path2: 'מפרש א',
      index2: 1,
      connectionType: 'commentary',
      anchorStart: 0,
      anchorLabel: 'א',
    );
    final textBookBloc = _RecordingTextBookBloc(
      _loadedState().copyWith(
        links: [link],
        linksByLine: {
          1: [link],
        },
      ),
    );
    final personalNotesBloc = StubPersonalNotesBloc(
      const PersonalNotesState.initial(),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final tab = TextBookTab(book: TextBook(title: 'ספר בדיקה'), index: 0);
    addTearDown(textBookBloc.close);
    addTearDown(personalNotesBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(tab.dispose);
    addTearDown(LinkPreviewOverlay.dismiss);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: CombinedView(
              data: const ['שורה א'],
              openBookCallback: (_) {},
              openLeftPaneTab: (_, {searchText}) {},
              textSize: 18,
              showCommentaryAsExpansionTiles: false,
              tab: tab,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    const url = 'otzaria://anchor?ref=0_0';
    var smartText = tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .firstWhere((widget) => widget.text.contains(url));
    smartText.onAnchorHover!(url, const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 300));
    final firstPreview = tester.element(find.byType(LinkHoverPreviewContent));

    await tester.pump();
    smartText = tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .firstWhere((widget) => widget.text.contains(url));
    smartText.onAnchorHoverExit!(url);
    smartText.onAnchorHover!(url, const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      tester.element(find.byType(LinkHoverPreviewContent)),
      same(firstPreview),
    );
  });

  // btn-readerA3: פתיחת חלונית עוגן וסגירתה בנו מחדש את כל שורות הקורא.
  testWidgets('חלונית עוגן בונה מחדש רק את שורת הסמן', (tester) async {
    final link = Link(
      heRef: 'מפרש א, א',
      index1: 1,
      path2: 'מפרש א',
      index2: 1,
      connectionType: 'commentary',
      anchorStart: 0,
      anchorLabel: 'א',
    );
    final content = [for (var i = 0; i < 8; i++) 'שורה מספר $i'];
    final textBookBloc = _RecordingTextBookBloc(
      _loadedState().copyWith(
        content: content,
        links: [link],
        linksByLine: {
          1: [link],
        },
      ),
    );
    final personalNotesBloc = StubPersonalNotesBloc(
      const PersonalNotesState.initial(),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final tab = TextBookTab(book: TextBook(title: 'ספר בדיקה'), index: 0);
    addTearDown(textBookBloc.close);
    addTearDown(personalNotesBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(tab.dispose);
    addTearDown(LinkPreviewOverlay.dismiss);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: CombinedView(
              data: content,
              openBookCallback: (_) {},
              openLeftPaneTab: (_, {searchText}) {},
              textSize: 18,
              showCommentaryAsExpansionTiles: false,
              tab: tab,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    const url = 'otzaria://anchor?ref=0_0';
    List<SmartTextWidget> lines() => tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .toList();
    int rebuiltSince(List<SmartTextWidget> before) {
      final after = lines();
      expect(after, hasLength(before.length));
      return [
        for (var i = 0; i < after.length; i++)
          if (!identical(after[i], before[i])) i,
      ].length;
    }

    final before = lines();
    expect(before.length, greaterThanOrEqualTo(content.length));
    final anchored = before.firstWhere((w) => w.text.contains(url));
    expect(anchored.text, isNot(contains('link-anchor-active')));

    anchored.onAnchorHover!(url, const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byType(LinkHoverPreviewContent), findsOneWidget);
    expect(rebuiltSince(before), 1);
    final active = lines().firstWhere((w) => w.text.contains(url));
    expect(active.text, contains('link-anchor-active'));

    final opened = lines();
    LinkPreviewOverlay.dismiss();
    await tester.pumpAndSettle();
    expect(rebuiltSince(opened), 1);
    expect(
      lines().firstWhere((w) => w.text.contains(url)).text,
      isNot(contains('link-anchor-active')),
    );
  });

  // btn-readerA3: מה שמבטל את שמירת הפריים בזמן שינוי העוגן.
  group('חלונית עוגן: ביטול השמירה', () {
    Link anchorLink(int line, String label, {int start = 0}) => Link(
      heRef: 'מפרש א, $line',
      index1: line + 1,
      path2: 'מפרש א',
      index2: line + 1,
      connectionType: 'commentary',
      anchorStart: start,
      anchorLabel: label,
    );
    Future<(TextBookTab, void Function(double))> mount(
      WidgetTester tester,
    ) async {
      final a = anchorLink(0, 'א');
      final b = anchorLink(3, 'ב');
      final c = anchorLink(0, 'ג', start: 3);
      final content = [for (var i = 0; i < 8; i++) 'שורה מספר $i'];
      final textBookBloc = _RecordingTextBookBloc(
        _loadedState().copyWith(
          content: content,
          links: [a, b, c],
          linksByLine: {
            1: [a, c],
            4: [b],
          },
        ),
      );
      final personalNotesBloc = StubPersonalNotesBloc(
        const PersonalNotesState.initial(),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      final tab = TextBookTab(book: TextBook(title: 'ספר בדיקה'), index: 0);
      addTearDown(textBookBloc.close);
      addTearDown(personalNotesBloc.close);
      addTearDown(settingsBloc.close);
      addTearDown(tab.dispose);
      addTearDown(LinkPreviewOverlay.dismiss);
      var size = 18.0;
      late StateSetter setOuter;
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  setOuter = setState;
                  return CombinedView(
                    data: content,
                    openBookCallback: (_) {},
                    openLeftPaneTab: (_, {searchText}) {},
                    textSize: size,
                    showCommentaryAsExpansionTiles: false,
                    tab: tab,
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (tab, (double v) => setOuter(() => size = v));
    }

    List<SmartTextWidget> lines(WidgetTester tester) => tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .toList();

    testWidgets('שינוי גודל גופן באותו פריים של פתיחת החלונית בונה הכול', (
      tester,
    ) async {
      final (_, setSize) = await mount(tester);
      const url = 'otzaria://anchor?ref=0_0';
      final before = lines(tester);
      before.firstWhere((w) => w.text.contains(url)).onAnchorHover!(
        url,
        const Offset(100, 100),
      );
      await tester.pump(const Duration(milliseconds: 250));
      setSize(30);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(find.byType(LinkHoverPreviewContent), findsOneWidget);
      final after = lines(tester);
      var rebuilt = 0;
      for (var i = 0; i < after.length; i++) {
        if (!identical(after[i], before[i])) rebuilt++;
      }
      expect(rebuilt, after.length);
      // ועכשיו סגירה + שינוי גופן באותו פריים.
      final opened = lines(tester);
      LinkPreviewOverlay.dismiss();
      setSize(20);
      await tester.pumpAndSettle();
      final closed = lines(tester);
      for (var i = 0; i < closed.length; i++) {
        expect(identical(closed[i], opened[i]), isFalse, reason: 'line $i');
      }
    });

    for (final anchorFirst in [false, true]) {
      testWidgets('פתיחת סשן עריכה והצצת עוגן באותו פריים ($anchorFirst)', (
        tester,
      ) async {
        final db = sqlite3.openInMemory();
        addTearDown(db.close);
        final registry = PluginCorrectionSessionService.instance;
        registry.draftRepository = PluginCorrectionDraftRepository.direct(db);
        const owner = 'anchor-correction';
        final (tab, _) = await mount(tester);
        const url = 'otzaria://anchor?ref=0_0';
        void openAnchor() =>
            lines(tester)
                .firstWhere((w) => w.text.contains(url))
                .onTouchPreview!(url, const Offset(100, 100));

        if (anchorFirst) openAnchor();
        final session = (await tester.runAsync(
          () => registry.begin(
            owner: owner,
            tabId: PluginCorrectionSessionService.tabIdFor(tab),
            bookId: tab.book.title,
            bookUid: 'id:42',
            libraryVersion: '1',
            loadSource: (index) async => 'שורה מספר $index',
          ),
        ))!;
        if (!anchorFirst) openAnchor();
        await tester.pump();
        await tester.pump();

        final paragraphs = tester
            .widgetList<PluginCorrectionParagraph>(
              find.byType(PluginCorrectionParagraph),
            )
            .toList();
        LinkPreviewOverlay.dismiss();
        await tester.runAsync(
          () => registry.end(owner, session['sessionId'] as String, 0),
        );
        await tester.pumpAndSettle();
        expect(paragraphs, isNotEmpty);
        expect(
          paragraphs.where((paragraph) => !paragraph.sessionActive),
          isEmpty,
        );
      });
    }

    testWidgets('מעבר בין שני עוגנים באותה שורה בונה רק אותה', (tester) async {
      await mount(tester);
      const first = 'otzaria://anchor?ref=0_0';
      const second = 'otzaria://anchor?ref=0_1';
      SmartTextWidget anchorRow() =>
          lines(tester).firstWhere((widget) => widget.text.contains(first));
      anchorRow().onTouchPreview!(first, const Offset(100, 100));
      await tester.pump();
      await tester.pump();
      expect(anchorRow().text, contains('link-anchor-active" href="$first"'));

      final before = lines(tester);
      final previousAnchorRow = anchorRow();
      previousAnchorRow.onTouchPreview!(second, const Offset(150, 100));
      await tester.pump();
      await tester.pump();
      expect(anchorRow().text, contains('link-anchor-active" href="$second"'));
      expect(
        anchorRow().text,
        isNot(contains('link-anchor-active" href="$first"')),
      );
      final after = lines(tester);
      expect(after, hasLength(before.length));
      for (var i = 0; i < before.length; i++) {
        if (!identical(before[i], previousAnchorRow)) {
          expect(after[i], same(before[i]));
        }
      }
      LinkPreviewOverlay.dismiss();
      await tester.pumpAndSettle();
    });

    testWidgets('מעבר מעוגן לעוגן בתוך פריים אחד', (tester) async {
      await mount(tester);
      const a = 'otzaria://anchor?ref=0_0';
      const b = 'otzaria://anchor?ref=3_0';
      lines(tester).firstWhere((w) => w.text.contains(a)).onTouchPreview!(
        a,
        const Offset(100, 100),
      );
      await tester.pump();
      await tester.pump();
      expect(
        lines(tester).firstWhere((w) => w.text.contains(a)).text,
        contains('link-anchor-active'),
      );
      LinkPreviewOverlay.dismiss();
      lines(tester).firstWhere((w) => w.text.contains(b)).onTouchPreview!(
        b,
        const Offset(100, 200),
      );
      await tester.pump();
      await tester.pump();
      expect(
        lines(tester).firstWhere((w) => w.text.contains(a)).text,
        isNot(contains('link-anchor-active')),
      );
      expect(
        lines(tester).firstWhere((w) => w.text.contains(b)).text,
        contains('link-anchor-active'),
      );
      expect(
        lines(tester).where((w) => w.text.contains('link-anchor-active')),
        hasLength(1),
      );
      LinkPreviewOverlay.dismiss();
      await tester.pumpAndSettle();
      expect(
        lines(tester).where((w) => w.text.contains('link-anchor-active')),
        isEmpty,
      );
    });
  });

  testWidgets(
    'תת-תפריט "מפרשים" בתצוגה המשולבת נבנה מהבונה המשותף ומעדכן את הבחירה',
    (tester) async {
      // רגרסיה לחילוץ הבונה המשותף עם צורת הדף: הפריטים והתנהגותם בתצוגה
      // המשולבת חייבים להישאר כשהיו.
      await tester.binding.setSurfaceSize(const Size(900, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final textBookBloc = _RecordingTextBookBloc(
        _loadedState().copyWith(
          availableCommentators: const ['רש"י', 'רמב"ן'],
          activeCommentators: const ['רש"י'],
          commentatorGroups: const [
            CommentatorGroup(
              title: 'ראשונים',
              commentators: ['רש"י', 'רמב"ן'],
            ),
          ],
          linksByLine: {
            1: [
              for (final title in const ['רש"י', 'רמב"ן'])
                Link(
                  heRef: '',
                  index1: 1,
                  path2: 'מפרשים/$title.txt',
                  index2: 1,
                  connectionType: 'commentary',
                ),
            ],
          },
        ),
      );
      addTearDown(textBookBloc.close);
      final personalNotesBloc = StubPersonalNotesBloc(
        const PersonalNotesState.initial(),
      );
      addTearDown(personalNotesBloc.close);
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      addTearDown(settingsBloc.close);
      final tab = TextBookTab(book: TextBook(title: 'ספר בדיקה'), index: 0);
      addTearDown(tab.dispose);
      var openedPane = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: CombinedView(
                data: const ['שורה א'],
                openBookCallback: (_) {},
                openLeftPaneTab: (_, {searchText}) {},
                textSize: 18,
                showCommentaryAsExpansionTiles: false,
                tab: tab,
                onOpenCommentatorsPane: () => openedPane++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      final center = tester.getCenter(find.byType(AppContextMenuRegion).first);
      await gesture.moveTo(center);
      await gesture.down(center);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      await tester.tap(find.text('מפרשים על פסקה זו'));
      await tester.pumpAndSettle();

      expect(find.text('פתח את חלונית המפרשים'), findsOneWidget);
      expect(find.text('הצג את כל המפרשים על פסקה זו'), findsOneWidget);
      expect(find.text('הצג את כל ראשונים'), findsOneWidget);

      await tester.tap(find.text('רמב"ן'));
      await tester.pumpAndSettle();

      expect(
        textBookBloc.received
            .whereType<UpdateCommentators>()
            .single
            .commentators,
        ['רש"י', 'רמב"ן'],
      );
      expect(openedPane, 1);
    },
  );

  testWidgets(
    'לחיצה ימנית מחוץ לבחירה: התפריט לא מציע חיפוש על הטקסט שבוטל (#7928)',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const lines = ['שורה ראשונה בספר', 'שורה שנייה בספר'];
      final textBookBloc = _RecordingTextBookBloc(
        _loadedState().copyWith(content: lines, visibleIndices: const [0, 1]),
      );
      addTearDown(textBookBloc.close);
      final personalNotesBloc = StubPersonalNotesBloc(
        const PersonalNotesState.initial(),
      );
      addTearDown(personalNotesBloc.close);
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      addTearDown(settingsBloc.close);
      final tab = TextBookTab(book: TextBook(title: 'ספר בדיקה'), index: 0);
      addTearDown(tab.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: CombinedView(
                data: lines,
                openBookCallback: (_) {},
                openLeftPaneTab: (_, {searchText}) {},
                textSize: 18,
                showCommentaryAsExpansionTiles: false,
                tab: tab,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // מרכז המילה [word] בפסקה המצוירת שמכילה אותה.
      Offset wordCenter(String word) {
        final paragraph = tester.allRenderObjects
            .whereType<RenderParagraph>()
            .firstWhere((p) => p.text.toPlainText().contains(word));
        final start = paragraph.text.toPlainText().indexOf(word);
        final box = paragraph
            .getBoxesForSelection(
              TextSelection(
                baseOffset: start,
                extentOffset: start + word.length,
              ),
            )
            .first;
        return paragraph.localToGlobal(box.toRect().center);
      }

      // לחיצה כפולה בוחרת מילה בשורה הראשונה.
      final first = wordCenter('ראשונה');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: first);
      await mouse.down(first);
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 50));
      await mouse.down(first);
      await mouse.up();
      await tester.pumpAndSettle();
      await mouse.removePointer();

      Future<void> rightClick(Offset at) async {
        final right = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryButton,
        );
        await right.addPointer(location: at);
        await right.down(at);
        await tester.pump(const Duration(milliseconds: 200));
        await right.up();
        await tester.pumpAndSettle();
        await right.removePointer();
      }

      // על הבחירה: החיפוש מוצע על הטקסט הנבחר (ההתנהגות של b3cf323a0).
      await rightClick(first);
      final selectedSearch = find.byWidgetPredicate(
        (w) =>
            w is Tooltip &&
            (w.message ?? '').startsWith('חיפוש "') &&
            (w.message ?? '').endsWith('בכל הספרים'),
      );
      expect(selectedSearch, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // מחוץ לבחירה (שורה אחרת): הבחירה מתבטלת, ולכן גם התפריט שנפתח
      // באותה לחיצה בנוי כמו בלי בחירה.
      await rightClick(wordCenter('שנייה'));
      expect(find.byTooltip('חיפוש בכל הספרים'), findsOneWidget);
      expect(
        selectedSearch,
        findsNothing,
        reason: 'הבחירה בוטלה, ואין להציע חיפוש על טקסט שאינו מסומן',
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  group('applyDisplayTextPreferences', () {
    // קמץ (ניקוד) — ב-U+0591–U+05C7 (ניקוד וטעמים), לא ב-U+0591–U+05AF (טעמים)
    const niqqud = 'ָ';
    // אתנחתא (טעם) — נמצא בשתי הקבוצות
    const taam = '֑';
    const showAll = TextDisplayProfile(
      teamim: TeamimVisibility.show,
      holyName: HolyNameDisplay.asIs,
    );

    test('מסיר פיסוק כשהפיסוק מוסתר (באג "העתק את כל הפסקה")', () {
      final result = applyDisplayTextPreferences(
        text: 'שלום, עולם!',
        profile: showAll.copyWith(punctuation: MarkVisibility.hide),
      );
      expect(result.contains(','), isFalse);
      expect(result.contains('!'), isFalse);
      expect(result.contains('שלום'), isTrue);
      expect(result.contains('עולם'), isTrue);
    });

    test('שומר פיסוק כשהפיסוק מוצג', () {
      final result = applyDisplayTextPreferences(
        text: 'שלום, עולם!',
        profile: showAll,
      );
      expect(result, 'שלום, עולם!');
    });

    test('מסיר ניקוד כשהניקוד מוסתר', () {
      final result = applyDisplayTextPreferences(
        text: 'א$niqqudבג',
        profile: showAll.copyWith(nikud: MarkVisibility.hide),
      );
      expect(result, 'אבג');
    });

    test('שומר ניקוד כשהניקוד מוצג', () {
      final result = applyDisplayTextPreferences(
        text: 'א$niqqudבג',
        profile: showAll,
      );
      expect(result, 'א$niqqudבג');
    });

    test('מסיר טעמים בלבד כשהטעמים מוסתרים (הניקוד נשמר)', () {
      final result = applyDisplayTextPreferences(
        text: 'א$niqqud$taamבג',
        profile: showAll.copyWith(teamim: TeamimVisibility.hide),
      );
      expect(result.contains(taam), isFalse);
      expect(result.contains(niqqud), isTrue);
    });

    test('שומר טעמים כשהטעמים מוצגים', () {
      final result = applyDisplayTextPreferences(
        text: 'א$taamבג',
        profile: showAll,
      );
      expect(result.contains(taam), isTrue);
    });

    test('טעמים במצב followNikud מוסרים יחד עם הניקוד', () {
      final result = applyDisplayTextPreferences(
        text: 'א$niqqud$taamבג',
        profile: showAll.copyWith(
          nikud: MarkVisibility.hide,
          teamim: TeamimVisibility.followNikud,
        ),
      );
      expect(result, 'אבג');
    });

    test('מסיר גם ניקוד וגם פיסוק יחד (באג "העתק טקסט מוצג")', () {
      final result = applyDisplayTextPreferences(
        text: 'א$niqqudבג, דה!',
        profile: showAll.copyWith(
          nikud: MarkVisibility.hide,
          punctuation: MarkVisibility.hide,
        ),
      );
      expect(result.contains(niqqud), isFalse);
      expect(result.contains(','), isFalse);
      expect(result.contains('!'), isFalse);
    });

    test('מחליף את שם הוי"ה לפי הפרופיל', () {
      final result = applyDisplayTextPreferences(
        text: 'ויאמר יהוה',
        profile: showAll.copyWith(holyName: HolyNameDisplay.hehApostrophe),
      );
      expect(result, "ויאמר ה'");
    });

    test('ישות HTML (&thinsp;) שורדת הסרת פיסוק ואינה הופכת לטקסט גלוי', () {
      // ה-";" של הישות אינו פיסוק אלא תחביר; מחיקתו השאירה "&thinsp" מוצג
      // ליד כל פסק בתנ"ך.
      const text = 'אֱלֹהִ֤ים&thinsp;<small>׀</small>&thinsp;לָאוֹר֙';

      final result = applyDisplayTextPreferences(
        text: text,
        profile: showAll.copyWith(
          nikud: MarkVisibility.hide,
          punctuation: MarkVisibility.hide,
        ),
      );

      expect(result.contains('&thinsp;'), isTrue);
      expect(result.contains('&thinsp<'), isFalse);
    });

    test('לא משנה טקסט כשכל ההעדפות מאפשרות הצגה מלאה', () {
      // ניקוד, טעם, פיסוק, שם הוי"ה וסמן הערה — כל מה שפרופיל יכול להסתיר.
      const text = 'א$niqqud$taamבג, יהוה!<sup class="footnote-marker">א</sup>';
      final result = applyDisplayTextPreferences(text: text, profile: showAll);
      expect(result, text);
    });
  });

  group('hasCommentariesForLine', () {
    const noteLine =
        'שורה<sup class="footnote-marker">א</sup><i class="footnote">גוף ההערה</i>';
    const plainLine = 'שורה רגילה ללא הערות';

    test(
      'מחזירה true כש"הערות" פעיל ויש הערת inline בשורה — גם בלי קישורי מפרשים',
      () {
        // באג: בספרים שבהם ההערות הן המפרש היחיד, "מפרשים מתחת" לא הציג כלום.
        final result = hasCommentariesForLine(
          activeCommentators: const [kNotesCommentatorTitle],
          content: const [noteLine],
          linksByLine: const {},
          index: 0,
        );
        expect(result, isTrue);
      },
    );

    test(
      'מחזירה false כש"הערות" פעיל אך אין הערת inline בשורה ואין קישורים',
      () {
        final result = hasCommentariesForLine(
          activeCommentators: const [kNotesCommentatorTitle],
          content: const [plainLine],
          linksByLine: const {},
          index: 0,
        );
        expect(result, isFalse);
      },
    );

    test('ספר מהמסד: ההערה בטבלה והשורה בלי גוף — עדיין יש מה להציג', () {
      final result = hasCommentariesForLine(
        activeCommentators: const [kNotesCommentatorTitle],
        content: const ['שורה<sup class="footnote-marker">א</sup>'],
        linksByLine: const {},
        index: 0,
        bookNotes: (BookNotesBuilder()..add(0, 0, 'א', 'גוף ההערה')).build(),
      );
      expect(result, isTrue);
    });

    test('מחזירה false כשאין מפרשים פעילים ואין קישורים', () {
      final result = hasCommentariesForLine(
        activeCommentators: const [],
        content: const [noteLine],
        linksByLine: const {},
        index: 0,
      );
      expect(result, isFalse);
    });

    test('מחזירה true כשיש קישור COMMENTARY למפרש פעיל', () {
      final result = hasCommentariesForLine(
        activeCommentators: const ['רש"י'],
        content: const [plainLine],
        linksByLine: {
          1: [
            Link(
              heRef: 'רש"י על בראשית א',
              index1: 1,
              path2: 'commentary/רש"י.txt',
              index2: 7,
              connectionType: 'COMMENTARY',
            ),
          ],
        },
        index: 0,
      );
      expect(result, isTrue);
    });

    test('מחזירה false כשהקישור הוא למפרש שאינו פעיל', () {
      final result = hasCommentariesForLine(
        activeCommentators: const ['רמב"ן'],
        content: const [plainLine],
        linksByLine: {
          1: [
            Link(
              heRef: 'רש"י על בראשית א',
              index1: 1,
              path2: 'commentary/רש"י.txt',
              index2: 7,
              connectionType: 'COMMENTARY',
            ),
          ],
        },
        index: 0,
      );
      expect(result, isFalse);
    });
  });
}

TextBookLoaded _loadedState() {
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: const ['שורה א'],
    fontSize: 18,
    showSplitView: false,
    showPageShapeView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: null,
    searchText: '',
  );
}

class _RecordingNotesBloc extends StubPersonalNotesBloc {
  final loads = <LoadPersonalNotes>[];

  @override
  void onEvent(PersonalNotesEvent event) {
    super.onEvent(event);
    if (event is LoadPersonalNotes) loads.add(event);
  }
}

class _ClosedTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _ClosedTextBookBloc(super.initialState)
    : repository = _TestTextBookRepository(
        initialState is TextBookLoaded
            ? initialState.availableCommentators
            : const [],
      ) {
    on<TextBookEvent>((event, emit) {});
  }

  bool addWasCalled = false;

  @override
  final TextBookRepository repository;

  @override
  bool get isClosed => true;

  @override
  void add(TextBookEvent event) {
    addWasCalled = true;
    throw StateError('add לא אמור להיקרא כשה-bloc סגור');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _RecordingTextBookBloc(super.initialState)
    : repository = _TestTextBookRepository(
        initialState is TextBookLoaded
            ? initialState.availableCommentators
            : const [],
      ) {
    on<TextBookEvent>((event, emit) => received.add(event));
  }

  final List<TextBookEvent> received = [];

  @override
  final TextBookRepository repository;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ListenerCountingTextBookBloc extends _RecordingTextBookBloc {
  _ListenerCountingTextBookBloc(super.initialState);

  int activeListeners = 0;

  @override
  Stream<TextBookState> get stream {
    final source = super.stream;
    return Stream<TextBookState>.multi((controller) {
      activeListeners++;
      final subscription = source.listen(
        controller.add,
        onError: controller.addError,
        onDone: controller.close,
      );
      controller.onCancel = () {
        activeListeners--;
        return subscription.cancel();
      };
    }, isBroadcast: true);
  }
}

class _TestTextBookRepository implements TextBookRepository {
  _TestTextBookRepository(this.commentators);

  final List<String> commentators;

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => [
    for (final title in commentators)
      Link(
        heRef: '',
        index1: startIndex + 1,
        path2: title,
        index2: 1,
        connectionType: 'commentary',
      ),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// ה-SelectionArea של אזור הטקסט הראשי, לפי סוג המפתח שלו. חיפוש לפי סוג
/// המפתח הוא מה שמכשיל נסיגה חזרה ל-ValueKey שנגזר ממונה revision.
Finder _combinedSelectionAreaFinder() => find.byWidgetPredicate(
  (w) => w is SelectionArea && w.key is GlobalKey<SelectionAreaState>,
);
