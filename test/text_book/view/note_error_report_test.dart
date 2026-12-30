// Based on dudua99's real-database regression tests in PR #4285
// (95be20b7e99b0e9d51f215547a12c9bf97f1c16a). The draft lifecycle
// assertions below cover their integration with the reporting forms.
import 'dart:async';
import 'dart:io';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/reports/view_scope.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/reports/bloc/book_report_draft_cubit.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/services/target_line_links_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_notes_column.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/widgets/commentary/commentary_content.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/commentary/panel_anchor_links.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/smart_text/raised_markers.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';
import 'package:path/path.dart' as path;

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

const _title = 'חברותא על ברכות';
const _inlineTitle = 'חברותא על שבת';
const _ambiguousInlineTitle = 'חברותא על עירובין';
const _punctuationInlineTitle = 'חברותא על פסחים';
const _lines = ['<h2>פרק ראשון</h2>', 'גוף החברותא על המשנה הראשונה'];
const _noteSelection = 'הגירסה בכתב יד';
const _noteBody = 'הערת העורך על $_noteSelection';
const _popupTitle = 'חברותא על סוכה';
const _popupLines = [
  '<h2>פרק ראשון</h2>',
  'גוף הספר עם $_noteSelection'
      '<sup class="footnote-marker">א</sup>'
      '<sup class="footnote-marker">ב</sup>',
  'שורת המפרש השלישית <small>(26)</small>',
];
final _popupNotes =
    (BookNotesBuilder()
          ..add(1, 0, 'א', 'הערה ראשונה על $_noteSelection')
          ..add(1, 1, 'ב', 'הערה שנייה על $_noteSelection &lt;b&gt; &amp;amp;')
          ..add(2, 0, '(25)', 'הערה אחרת')
          ..add(2, 1, '(26)', 'הערת המפרש על $_noteSelection'))
        .build();

/// הערה מ-line_note על שורה 1, שגופה אינו בשורה עצמה.
final _notes = (BookNotesBuilder()..add(1, 0, 'א', _noteBody)).build();

/// הערת inline (מסד בלי line_note): גוף ההערה הוא חלק מהשורה עצמה.
const _inlineLines = [
  '<h2>פרק ראשון</h2>',
  'גוף החברותא<sup class="footnote-marker">א</sup><i class="footnote">$_noteBody</i>',
];

const _ambiguousInlineLines = [
  '<h2>פרק ראשון</h2>',
  'גוף החברותא עם $_noteSelection'
      '<sup class="footnote-marker">א</sup><i class="footnote">$_noteBody</i>',
];

const _punctuationInlineLines = [
  '<h2>פרק ראשון</h2>',
  'גוף אב גד <sup class="footnote-marker">1</sup>'
      '<i class="footnote">אב-גד</i>',
];

/// דיווח מהערה נשען על השורה הגולמית שב-seforim.db: רק מול מסד אמיתי נבנית
/// הצעת תיקון, וממנו היא נבנתה בטעות לשורת האב (issue #3509).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('note-error-report-');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(path.join(tempDir.path, 'data'));
    UserStateDatabase.instance.overridePath(
      path.join(tempDir.path, 'user_state.db'),
    );
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
    await Settings.setValue<String>(
      SettingsRepository.keySettingsLanguage,
      'he',
    );
    await UserBooksDatabaseHolder.instance.close();
    await Settings.setValue<String>(
      SettingsRepository.keyDbEffectivePath,
      await _seedLibrary(tempDir),
    );
    await SqliteDataProvider.instance.dispose();
    await SqliteDataProvider.instance.initialize();
  });

  tearDown(() async {
    await SqliteDataProvider.instance.dispose();
    DbReadWorker.disposeForTesting();
    await UserBooksDatabaseHolder.instance.close();
    UserStateDatabase.instance.close();
    AppPaths.debugOverrideDataRootPath(null);
    try {
      await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ה-handle של ה-worker ב-Windows אינו משתחרר מיד; ה-temp אינו הנבדק.
    }
  });

  Future<TabbedReportDialog> openedDialog(WidgetTester tester) async {
    for (var i = 0; i < 100; i++) {
      if (find.byType(TabbedReportDialog).evaluate().isNotEmpty) break;
      await tester.runAsync(() => Future<void>.delayed(_tick));
      await tester.pump(_tick);
    }
    return tester.widget<TabbedReportDialog>(find.byType(TabbedReportDialog));
  }

  /// להערה אין שורת מקור להצעת תיקון, ולכן הטופס לא נפתח ומוצגת הודעה במקומו.
  Future<void> expectNoNoteReportForm(WidgetTester tester) async {
    final message = UiSnack.normalizeFinalPeriod(
      reportText(
        tester.element(find.byType(Scaffold).first),
        ReportMessages.correctionUnavailable,
      ),
    );
    for (var i = 0; i < 100; i++) {
      if (find.text(message).evaluate().isNotEmpty) break;
      await tester.runAsync(() => Future<void>.delayed(_tick));
      await tester.pump(_tick);
    }
    expect(find.text(message), findsOneWidget);
    expect(find.byType(TabbedReportDialog), findsNothing);
  }

  Future<void> waitForReportExit(
    WidgetTester tester,
    BookReportDraftCubit? draft,
  ) async {
    for (var i = 0; i < 200; i++) {
      if (find.byType(TabbedReportDialog).evaluate().isEmpty &&
          (draft == null || draft.isClosed)) {
        break;
      }
      await tester.runAsync(() => Future<void>.delayed(_tick));
      await tester.pump(_tick);
    }
    expect(find.byType(TabbedReportDialog), findsNothing);
    if (draft != null) expect(draft.isClosed, isTrue);
  }

  Future<void> closeDialog(WidgetTester tester) async {
    final dialog = tester.widget<TabbedReportDialog>(
      find.byType(TabbedReportDialog),
    );
    final leave = find.byKey(const ValueKey('book-report-save-draft'));
    await tester.ensureVisible(leave);
    await tester.tap(leave);
    await waitForReportExit(tester, dialog.draft);
  }

  void noteTest(String description, WidgetTesterCallback body) {
    testWidgets(description, (tester) async {
      // פריט הדיווח בחלונית ההערה מוצג רק בספר שיש בו תיקון עצמי (דיקטה).
      ErrorReportHelper.debugReadBookSourceName = (_) async => 'Dicta';
      addTearDown(() => ErrorReportHelper.debugReadBookSourceName = null);
      try {
        await body(tester);
      } finally {
        if (find.byType(TabbedReportDialog).evaluate().isNotEmpty) {
          await closeDialog(tester);
        }
        UiSnack.hide();
        LinkPreviewOverlay.dismiss();
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  }

  for (final combined in [false, true]) {
    for (final selection in [null, _noteSelection]) {
      noteTest(
        'פופאפ הערה: דיווח ${selection == null ? 'מלא' : 'מהבחירה'} '
        'מזהה את ההערה השנייה (משולב: $combined, issue #5891)',
        (tester) async {
          final state = _bookState(_popupTitle, _popupLines, _popupNotes);
          final tab = TextBookTab(book: state.book, index: 1);
          addTearDown(tab.dispose);
          await _pumpWithBlocs(
            tester,
            state,
            combined
                ? CombinedView(
                    data: state.content,
                    openBookCallback: (_) {},
                    openLeftPaneTab: (_, {searchText}) {},
                    textSize: 18,
                    showCommentaryAsExpansionTiles: false,
                    tab: tab,
                  )
                : SimpleTextViewer(
                    content: state.content,
                    fontSize: 18,
                    openBookCallback: (_) {},
                    isMainText: true,
                  ),
          );
          tester
              .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
              .firstWhere((text) => text.text.contains('otzaria://book-note'))
              .onAnchorHover!(
            'otzaria://book-note?line=1&note=1',
            const Offset(200, 150),
          );
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();
          final preview = find.byType(InlineBookNotePreviewContent);
          expect(preview, findsOneWidget);
          if (selection != null) {
            tester
                .widget<SelectionArea>(
                  find.ancestor(
                    of: preview,
                    matching: find.bySubtype<SelectionArea>(),
                  ),
                )
                .onSelectionChanged!(SelectedContent(plainText: selection));
          }
          final region = tester.widget<AppContextMenuRegion>(
            find.ancestor(
              of: preview,
              matching: find.byType(AppContextMenuRegion),
            ),
          );
          final report = await region
              .menuBuilder(tester.element(preview), tester.getCenter(preview))
              .singleWhere((entry) => entry.deferredEntry != null)
              .deferredEntry!;
          expect(report?.label, 'דווח על טעות בספר');
          report!.onTap!();
          await expectNoNoteReportForm(tester);
        },
      );
    }
  }

  for (final numbered in [false, true]) {
    noteTest(
      'פופאפ הערה במפרש מדווח לספר היעד ולשורה מוחלטת '
      '(סמן מודפס: $numbered, issue #5891)',
      (tester) async {
        final notes = numbered
            ? (BookNotesBuilder()
                    ..add(2, 0, null, '(25) הערה אחרת')
                    ..add(2, 1, null, '(26) הערת המפרש על $_noteSelection'))
                  .build()
            : _popupNotes;
        _stubPanelNotes(notes);
        await _pumpWithBlocs(
          tester,
          _state.copyWith(selectedIndex: 0),
          _commentaryPanel(numbered: numbered),
        );
        final url = numbered
            ? 'otzaria://note-marker?line=2&num=26'
            : 'otzaria://book-note?line=2&note=1';
        final text = tester.widget<SmartTextWidget>(
          find.byType(SmartTextWidget),
        );
        expect(text.text, contains(url));
        text.onAnchorHover!(url, const Offset(200, 150));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        final preview = find.byType(InlineBookNotePreviewContent);
        expect(preview, findsOneWidget);
        final region = tester.widget<AppContextMenuRegion>(
          find.ancestor(
            of: preview,
            matching: find.byType(AppContextMenuRegion),
          ),
        );
        final report = await region
            .menuBuilder(tester.element(preview), tester.getCenter(preview))
            .singleWhere((entry) => entry.deferredEntry != null)
            .deferredEntry!;
        expect(report?.label, 'דווח על טעות בספר');
        report!.onTap!();
        await expectNoNoteReportForm(tester);
      },
    );
  }

  for (final fullCommentary in [false, true]) {
    noteTest('דיווח מחלונית הערה אחרי הסרת המפרש ($fullCommentary)', (
      tester,
    ) async {
      _stubPanelNotes(_popupNotes);
      await tester.runAsync(() async {
        await Settings.setValue<String>(
          SettingsRepository.keyErrorReportSenderEmail,
          'qa@example.com',
        );
      });
      final window = AppWindowKeys(id: const AppWindowId('note-report'));
      final otherWindow = AppWindowKeys(id: const AppWindowId('other'));
      AppWindowKeys.activate(window);
      addTearDown(() {
        LinkPreviewOverlay.dismiss(window: window);
        AppWindowKeys.resetForTest();
      });
      final visible = ValueNotifier(true);
      addTearDown(visible.dispose);
      await _pumpWithBlocs(
        tester,
        _state,
        ValueListenableBuilder(
          valueListenable: visible,
          child: _commentaryPanel(fullCommentary: fullCommentary),
          builder: (_, show, child) => show ? child! : const SizedBox.shrink(),
        ),
        window: window,
      );
      tester
          .widget<SmartTextWidget>(find.byType(SmartTextWidget))
          .onAnchorHover!(
        'otzaria://book-note?line=2&note=1',
        const Offset(200, 150),
      );
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      final preview = find.byType(InlineBookNotePreviewContent);
      expect(preview, findsOneWidget);

      visible.value = false;
      await tester.pumpAndSettle();

      expect(preview, findsOneWidget);
      final menuGesture = await tester.startGesture(
        tester.getCenter(preview),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await menuGesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final report = find.byIcon(FluentIcons.error_circle_24_regular);
      expect(report, findsOneWidget);
      AppWindowKeys.activate(otherWindow);
      await tester.tap(report);
      await expectNoNoteReportForm(tester);
      final reports = await tester.runAsync(() async {
        final service = DirectErrorReportService();
        try {
          return await service.getPendingReports();
        } finally {
          await service.closeHttpClient();
        }
      });
      expect(reports, isEmpty);
    });

    noteTest('הקשת מגע מפעילה דיווח מהערת המפרש ($fullCommentary)', (
      tester,
    ) async {
      _stubPanelNotes(_popupNotes);
      await _pumpWithBlocs(
        tester,
        _state,
        _commentaryPanel(fullCommentary: fullCommentary),
        platform: TargetPlatform.android,
      );
      final marker = tester.renderObject<RenderRaisedMarkerOverlay>(
        find.byType(RaisedMarkerOverlay),
      );
      final second = marker.debugPlacements().last;
      await tester.tapAt(marker.localToGlobal(second.paintRect.center));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      final preview = find.byType(InlineBookNotePreviewContent);
      expect(preview, findsOneWidget);
      await tester.longPressAt(
        tester.getTopRight(preview) + const Offset(-10, 10),
      );
      await tester.pumpAndSettle();
      final report = find.text('דווח על טעות בספר');
      expect(report, findsOneWidget);
      await tester.tap(report);
      await expectNoNoteReportForm(tester);
    });
  }

  /// סימון טקסט בהערה בחלונית המפרשים ודיווח מתפריט ההקשר שלה.
  Future<void> reportFromNotesPanel(
    WidgetTester tester,
    TextBookLoaded state, {
    String selection = _noteSelection,
  }) async {
    await _pumpWithBlocs(
      tester,
      state,
      CommentaryListBase(
        openBookCallback: (_) {},
        fontSize: 18,
        showSearch: false,
      ),
    );
    final note = find.textContaining(selection, findRichText: true).first;
    tester
        .widget<SelectionArea>(
          find
              .ancestor(of: note, matching: find.bySubtype<SelectionArea>())
              .first,
        )
        .onSelectionChanged!(SelectedContent(plainText: selection));
    await tester.pump();
    tester
        .widget<AppContextMenuRegion>(
          find
              .ancestor(of: note, matching: find.byType(AppContextMenuRegion))
              .first,
        )
        .menuBuilder(tester.element(note), Offset.zero)
        .singleWhere((entry) => entry.label == 'דווח על טעות בספר')
        .onTap!();
  }

  /// דיווח מתפריט ההקשר של ההערה בטור ההערות של צורת הדף.
  Future<void> reportFromNotesColumn(
    WidgetTester tester,
    TextBookLoaded state, {
    String? selection,
  }) async {
    final column = buildPageShapeNotesColumn(state.content, state.bookNotes);
    await _pumpWithBlocs(
      tester,
      state,
      SimpleTextViewer(
        content: column.content,
        fontSize: 18,
        openBookCallback: (_) {},
        bookTitle: kNotesCommentatorTitle,
        isBookNotesColumn: true,
        sourceIndexForIndex: (index) => column.links[index].index1 - 1,
      ),
    );
    if (selection != null) {
      tester
          .widget<SelectableRegion>(
            find.descendant(
              of: find.byType(SimpleTextViewer),
              matching: find.bySubtype<SelectableRegion>(),
            ),
          )
          .onSelectionChanged!(SelectedContent(plainText: selection));
      await tester.pumpAndSettle();
    }
    final gesture = await tester.startGesture(
      tester.getCenter(
        find
            .textContaining(selection ?? _noteSelection, findRichText: true)
            .first,
      ),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.tap(find.text('דווח על טעות בספר'));
  }

  noteTest(
    'הערה במפרשים: אין טופס דיווח על ההערה, ולשורת הספר הצעת תיקון (issues #3509, #7003)',
    (tester) async {
      await reportFromNotesPanel(tester, _state);
      await expectNoNoteReportForm(tester);
      UiSnack.hide();
      await tester.pump(const Duration(seconds: 1));

      unawaited(
        ErrorReportHelper.showErrorReportDialog(
          context: tester.element(find.byType(CommentaryListBase)),
          selectedText: 'המשנה',
          state: _state,
          fontSize: 18,
          bookTitle: _title,
          savedSelectedIndex: 1,
        ),
      );
      final lineTemplate = (await openedDialog(tester)).correctionTemplate;
      expect(lineTemplate?.originalLine, _lines[1]);
      expect(lineTemplate?.hasSelection, isTrue);
    },
  );

  noteTest(
    'צורת הדף, טור ההערות: אין טופס דיווח על גוף ההערה (issues #3509, #7003)',
    (tester) async {
      await reportFromNotesColumn(tester, _state);
      await expectNoNoteReportForm(tester);
    },
  );

  noteTest(
    'הערת inline שבתוך השורה: הדיווח עליה נשאר הצעת תיקון לשורה (issue #3509)',
    (tester) async {
      await reportFromNotesPanel(tester, _inlineState);
      final panel = await openedDialog(tester);
      expect(panel.correctionTemplate?.originalLine, _inlineLines[1]);
      expect(panel.correctionTemplate?.hasSelection, isTrue);
      expect(panel.draft!.target['reportNote'], isNull);
      await closeDialog(tester);

      await reportFromNotesColumn(tester, _inlineState);
      final column = await openedDialog(tester);
      expect(column.correctionTemplate?.originalLine, _inlineLines[1]);
      expect(column.currentLineNumber, 2);
      expect(column.draft!.target['reportNote'], isNull);
    },
  );

  noteTest(
    'inline text repeated in the parent cannot create a parent-row correction',
    (tester) async {
      await reportFromNotesPanel(tester, _ambiguousInlineState);
      await expectNoNoteReportForm(tester);
      UiSnack.hide();
      await tester.pump(const Duration(seconds: 1));

      await reportFromNotesColumn(
        tester,
        _ambiguousInlineState,
        selection: _noteSelection,
      );
      await expectNoNoteReportForm(tester);
    },
  );

  noteTest(
    'hidden punctuation cannot turn a note selection into a unique parent match',
    (tester) async {
      final state = _punctuationInlineState.copyWith(
        removePunctuation: true,
        commentaryRemovePunctuationOverride: true,
      );
      await reportFromNotesPanel(tester, state, selection: 'אב גד');
      await expectNoNoteReportForm(tester);
      UiSnack.hide();
      await tester.pump(const Duration(seconds: 1));

      await reportFromNotesColumn(tester, state, selection: 'אב גד');
      await expectNoNoteReportForm(tester);
    },
  );
}

const _tick = Duration(milliseconds: 20);

TextBookLoaded _bookState(
  String title,
  List<String> content,
  BookNotes bookNotes,
) => TextBookLoaded(
  book: TextBook(title: title, categoryId: 7),
  showLeftPane: false,
  content: content,
  fontSize: 18,
  showSplitView: false,
  activeCommentators: const [kNotesCommentatorTitle],
  commentatorGroups: const [],
  availableCommentators: const [kNotesCommentatorTitle],
  links: const [],
  linksByLine: const {},
  tableOfContents: const [],
  visibleIndices: const [1],
  selectedIndex: 1,
  searchText: '',
  bookNotes: bookNotes,
);

final _state = _bookState(_title, _lines, _notes);
final _inlineState = _bookState(_inlineTitle, _inlineLines, BookNotes.empty);
final _ambiguousInlineState = _bookState(
  _ambiguousInlineTitle,
  _ambiguousInlineLines,
  BookNotes.empty,
);

final _punctuationInlineState = _bookState(
  _punctuationInlineTitle,
  _punctuationInlineLines,
  BookNotes.empty,
);

class _PanelNoteLink extends Link {
  _PanelNoteLink(this.html)
    : super(
        heRef: 'מפרש בשורה שלישית',
        path2: _popupTitle,
        index1: 1,
        index2: 3,
        targetCategoryId: 7,
        connectionType: LinkTypes.commentary,
      );

  final String html;

  @override
  Future<String> get content async => html;
}

Widget _commentaryPanel({bool numbered = false, bool fullCommentary = false}) {
  final html = numbered
      ? _popupLines[2]
      : 'שורת המפרש השלישית '
            '<sup class="footnote-marker">(25)</sup>'
            '<sup class="footnote-marker">(26)</sup>';
  final link = _PanelNoteLink(html);
  if (fullCommentary) {
    return CommentaryContent(
      link: link,
      fontSize: 18,
      displayProfile: TextDisplayProfile.defaults,
      openBookCallback: (_) {},
    );
  }
  return PanelAnchoredText(
    link: link,
    html: html,
    settings: const RenderSettings(),
    enabled: true,
    openBookCallback: (_) {},
  );
}

void _stubPanelNotes(BookNotes notes) {
  BookNotesRepository.instance
    ..clear()
    ..debugLoader = (title, {categoryId, required source}) async =>
        title == _popupTitle ? notes : BookNotes.empty;
  DivineNamesRepository.instance
    ..clear()
    ..debugLoader = (title, {categoryId, required source}) async =>
        DivineNameSpans.empty;
  TargetLineLinksService.instance = TargetLineLinksService(
    loader: (_, _, _) async => const [],
  );
  addTearDown(() {
    BookNotesRepository.instance
      ..debugLoader = null
      ..clear();
    DivineNamesRepository.instance
      ..debugLoader = null
      ..clear();
    TargetLineLinksService.resetInstanceForTesting();
  });
}

class _ReportTestWindow extends Fake
    implements AppWindowController, AppWindowGeometry {}

Future<void> _pumpWithBlocs(
  WidgetTester tester,
  TextBookLoaded state,
  Widget child, {
  TargetPlatform? platform,
  AppWindowKeys? window,
}) async {
  final textBook = StubTextBookBloc(state);
  final settings = StubSettingsBloc(SettingsState.initial());
  final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await textBook.close();
    await settings.close();
    await notes.close();
  });
  final app = MultiBlocProvider(
    providers: [
      BlocProvider<TextBookBloc>.value(value: textBook),
      BlocProvider<SettingsBloc>.value(value: settings),
      BlocProvider<PersonalNotesBloc>.value(value: notes),
    ],
    child: MaterialApp(
      navigatorKey: window?.navigator ?? navigatorKey,
      theme: ThemeData(platform: platform),
      home: Scaffold(body: SizedBox(width: 600, height: 500, child: child)),
    ),
  );
  final windowController = _ReportTestWindow();
  await tester.pumpWidget(
    window == null
        ? app
        : AppWindowScope(
            controller: windowController,
            geometry: windowController,
            keys: window,
            child: app,
          ),
  );
  await tester.pumpAndSettle();
}

Future<String> _seedLibrary(Directory dir) async {
  final dbPath = path.join(dir.path, 'seforim.db');
  final database = MyDatabase.withPath(dbPath);
  try {
    await SeforimRepository(database).ensureInitialized();
    final db = await database.database;
    db.execute("INSERT INTO category (id, title, level) VALUES (7, 'בבלי', 0)");
    db.execute("INSERT INTO source (id, name) VALUES (1, 'אוצריא')");
    for (final (id, title, lines) in [
      (1, _title, _lines),
      (2, _inlineTitle, _inlineLines),
      (3, _ambiguousInlineTitle, _ambiguousInlineLines),
      (4, _punctuationInlineTitle, _punctuationInlineLines),
      (5, _popupTitle, _popupLines),
    ]) {
      db.execute(
        'INSERT INTO book (id, categoryId, sourceId, title, orderIndex, '
        'totalLines) VALUES (?, 7, 1, ?, ?, ?)',
        [id, title, id, lines.length],
      );
      for (var i = 0; i < lines.length; i++) {
        db.execute(
          'INSERT INTO line (id, bookId, lineIndex, content) VALUES (?, ?, ?, ?)',
          [id * 100 + i, id, i, lines[i]],
        );
      }
    }
  } finally {
    database.close();
  }
  return dbPath;
}
