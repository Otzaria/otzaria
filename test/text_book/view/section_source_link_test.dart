import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/journal_mode.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/daf_heading_range.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_navigation_bloc.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_tabs_bloc.dart';

const _headingContent = ['<h3>סעיף ג</h3>', 'דברי המפרש על הסעיף הראשון'];
const _markerContent = [
  '<h2>סימן א</h2>',
  '<h3>חלוקה כללית</h3>',
  'דברי הש״ך על הסעיף הראשון',
];
const _baseTitle = 'שולחן ערוך יורה דעה';
const _headingTitle = 'מפרש עם כותרת';
const _markerTitle = 'שך יורה דעה';
const _testTractateTitle = 'מסכת לדוגמה';

// מוגבל לתרחיש הראשון כדי למקם המתנה בין ה־I/O האמיתי לשעון הבדיקה.
bool _traceFixture = false;

void _traceFixtureStep(String step) {
  if (_traceFixture) debugPrint('[section-source fixture] $step');
}

/// ה־SQLite נוצר ב־setUp מחוץ לשעון המדומה. בסוף כל widget test מנקזים
/// גם אתחול מאוחר, כדי שלא להשאיר Future מה־FakeAsync לבדיקה הבאה.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  var fixtureCount = 0;

  setUp(() async {
    _traceFixture = fixtureCount++ == 0;
    _traceFixtureStep('setUp: settings');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue<String>(
      'key-talmud-bavli-open-format',
      'text',
    );
    _traceFixtureStep('setUp: create temporary directory');
    temporary = await Directory.systemTemp.createTemp('section_source_link');
    AppPaths.debugOverrideDataRootPath(temporary.path);
    await _createDatabase(temporary.path);
    Link.clearContentCache();
    _traceFixtureStep('setUp: complete');
  });

  tearDown(() async {
    _traceFixtureStep('tearDown: read workers');
    DbReadWorker.disposeForTesting();
    _traceFixtureStep('tearDown: SQLite provider');
    await SqliteDataProvider.instance.dispose();
    _traceFixtureStep('tearDown: user database');
    await UserBooksDatabaseHolder.instance.close();
    _traceFixtureStep('tearDown: caches');
    DatabaseLibraryProvider.instance.clearCache();
    LibraryProviderManager.instance.resetForTesting();
    Link.clearContentCache();
    AppPaths.debugOverrideDataRootPath(null);
    _traceFixtureStep('tearDown: delete temporary directory');
    await temporary.delete(recursive: true);
    _traceFixtureStep('tearDown: complete');
  });

  test('גבול הדף האחרון נספר בשורות המסד גם עם מעבר שורה פנימי', () async {
    final link = await dafHeadingSourceRange(
      _PreviewLink(title: _testTractateTitle, source: BookSource.official),
      '<h2>דף ב.</h2>',
      sources: DafHeadingSources(
        tractateOf: (_) async => TextBook(
          id: 4,
          title: _testTractateTitle,
          categoryId: 7,
        ),
        tocOf: (_) async => [TocEntry(text: 'דף ב.', index: 1)],
      ),
    );
    expect((link.index2, link.index2End), (3, 4));
  });

  for (final pageShape in [false, true]) {
    final reader = pageShape ? 'צורת הדף' : 'הקורא המשולב';

    for (final appearance in ['light', 'dark', 'white']) {
      for (final width in [360.0, 720.0]) {
        testWidgets(
          '$reader: מקור סמנטי — $appearance, רוחב $width, RTL וטקסט1.3',
          (
            tester,
          ) async {
            _traceFixtureStep('body: entered');
            final source = _PreviewLink();
            final harness = await _mount(
              tester,
              pageShape: pageShape,
              width: width,
              appearance: appearance,
              links: [
                _PreviewLink(title: 'ציטוט צדדי', rank: 0),
                source,
              ],
            );
            final mouse = await tester.createGesture(
              kind: PointerDeviceKind.mouse,
            );
            try {
              _traceFixtureStep('body: hover');
              await mouse.addPointer(location: const Offset(1, 1));
              final point = _labelPoint(tester, 'סעיף ג');
              await mouse.moveTo(point);
              await tester.pump(const Duration(milliseconds: 350));
              await tester.pump();
              final preview = tester.widget<LinkHoverPreviewContent>(
                find.byType(LinkHoverPreviewContent),
              );
              expect(preview.link, same(source));
              _traceFixtureStep('body: preview verified');

              await mouse.down(point);
              await mouse.up();
              await tester.pump(const Duration(milliseconds: 450));
              await tester.pumpAndSettle();
              _traceFixtureStep('body: click settled');
              final opened = harness.opened.single;
              expect(opened.book.title, _baseTitle);
              expect(opened.book.source, source.targetSource);
              expect(opened.book.categoryId, 7);
              expect(opened.index, 0, reason: 'סעיף ג במפרש אינו סעיף ג במקור');
              expect(tester.takeException(), isNull);
              _traceFixtureStep('body: assertions complete');
            } finally {
              _traceFixtureStep('body: remove pointer');
              await mouse.removePointer();
              await harness.close(tester);
            }
          },
        );
      }
    }

    for (final mode in [
      'missing',
      'ambiguous',
      'version',
      'unproven-source',
      'inferred-source',
      'unknown-provenance',
      'quoted-sources',
    ]) {
      testWidgets('$reader: הכותרת נשארת רגילה במצב $mode', (tester) async {
        final harness = await _mount(
          tester,
          pageShape: pageShape,
          links: mode == 'missing'
              ? const []
              : [
                  _PreviewLink(
                    title: mode == 'quoted-sources'
                        ? 'טור חושן משפט'
                        : _baseTitle,
                    rank: switch (mode) {
                      'unproven-source' || 'quoted-sources' => 0,
                      'inferred-source' => 1,
                      'unknown-provenance' => 3,
                      _ => 2,
                    },
                  ),
                  if (mode == 'ambiguous')
                    _PreviewLink(title: 'מקור אחר באותו דירוג'),
                  if (mode == 'quoted-sources')
                    _PreviewLink(title: 'שו״ת מהרי״ק', rank: 0),
                ],
          versionTitle: mode == 'version' ? 'מהדורה אחרת' : null,
        );
        try {
          expect(
            tester
                .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
                .any((text) => text.text.contains('class="section-source"')),
            isFalse,
          );
          expect(
            find.textContaining('סעיף ג', findRichText: true),
            findsWidgets,
          );
          expect(harness.opened, isEmpty);
          expect(tester.takeException(), isNull);
        } finally {
          await harness.close(tester);
        }
      });
    }

    for (final change in [
      'replaced',
      'missing',
      'ambiguous',
      'declaration-removed',
    ]) {
      testWidgets('$reader: כתובת ישנה בטוחה אחרי $change בזמן השהיית הריחוף', (
        tester,
      ) async {
        final original = _PreviewLink();
        final harness = await _mount(
          tester,
          pageShape: pageShape,
          links: [original],
        );
        try {
          final oldText = _linkedText(tester);
          final oldUrl = _url(oldText);
          oldText.onAnchorHover!(oldUrl, const Offset(200, 100));
          await tester.pump(const Duration(milliseconds: 100));
          final replacement = _PreviewLink(title: 'מקור מעודכן', targetLine: 2);
          harness.bloc.replaceLinks([
            if (change == 'replaced') replacement,
            if (change == 'declaration-removed') _PreviewLink(rank: 0),
            if (change == 'ambiguous') ...[
              original,
              _PreviewLink(title: 'מקור עמום'),
            ],
          ]);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          expect(find.byType(LinkHoverPreviewContent), findsNothing);

          oldText.onAnchorTap!(oldUrl);
          await tester.pump(const Duration(milliseconds: 450));
          expect(harness.opened, isEmpty);

          if (change == 'replaced') {
            final current = _linkedText(tester);
            final currentUrl = _url(current);
            expect(currentUrl, isNot(oldUrl));
            current.onAnchorTap!(currentUrl);
            await tester.pump(const Duration(milliseconds: 450));
            await tester.pumpAndSettle();
            expect(harness.opened.single.book.title, 'מקור מעודכן');
            expect(harness.opened.single.index, 1);
          }
        } finally {
          await harness.close(tester);
        }
      });
    }

    testWidgets('$reader: החלפת ספר עם אותו יעד מבטלת כתובת ישנה', (
      tester,
    ) async {
      final harness = await _mount(
        tester,
        pageShape: pageShape,
        links: [_PreviewLink()],
      );
      try {
        final oldText = _linkedText(tester);
        final oldUrl = _url(oldText);
        oldText.onAnchorHover!(oldUrl, const Offset(200, 100));
        await tester.pump(const Duration(milliseconds: 100));
        harness.bloc.switchSource();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(LinkHoverPreviewContent), findsNothing);

        oldText.onAnchorTap!(oldUrl);
        await tester.pump(const Duration(milliseconds: 450));
        expect(harness.opened, isEmpty);
      } finally {
        await harness.close(tester);
      }
    });

    testWidgets(
      '$reader: הגדרת PDF ישנה אינה מעכבת פתיחת מקור על קטלוג הספרייה',
      (
        tester,
      ) async {
        final harness = await _mount(
          tester,
          pageShape: pageShape,
          links: [_PreviewLink(source: BookSource.official)],
        );
        final library = Completer<Library>();
        try {
          await Settings.setValue<String>(
            'key-talmud-bavli-open-format',
            'pdf',
          );
          DataRepository.instance.library = library.future;
          final text = _linkedText(tester);
          text.onAnchorTap!(_url(text));
          await tester.pump();
          expect(harness.opened, hasLength(1));
          expect(harness.opened.single.book.title, _baseTitle);
          expect(harness.opened.single.index, 0);
          await tester.pumpWidget(const SizedBox.shrink());
          library.complete(Library(categories: []));
          await tester.pump(const Duration(milliseconds: 450));
          expect(harness.opened, hasLength(1));
          expect(tester.takeException(), isNull);
        } finally {
          if (!library.isCompleted) library.complete(Library(categories: []));
          DataRepository.instance.invalidateLibraryCache();
          await harness.close(tester);
        }
      },
    );

    testWidgets('$reader: סמן Seifim משתמש ב־SOURCE הפוך בלי מפרשים נבחרים', (
      tester,
    ) async {
      final links = await tester.runAsync(
        () => DatabaseLibraryProvider.instance.getLinksForBookRange(
          _markerTitle,
          7,
          'txt',
          startLineIndex: 2,
          endLineIndex: 2,
          targetBookTitles: const [],
        ),
      );
      final source = links!.singleWhere(
        (link) => link.connectionType.toUpperCase() == LinkTypes.source,
      );
      expect(source.index1, 3);
      expect(source.index2, 1);
      expect(source.baseProvenance, 2);
      final harness = await _mount(
        tester,
        pageShape: pageShape,
        marker: true,
        links: links,
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      try {
        expect(harness.bloc.loaded.activeCommentators, isEmpty);
        expect(
          _linkedText(tester, label: '[סעיף ג]').text,
          contains('[סעיף ג]'),
        );
        await mouse.addPointer(location: const Offset(1, 1));
        final point = _labelPoint(tester, '[סעיף ג]');
        await mouse.moveTo(point);
        await tester.pump(const Duration(milliseconds: 350));
        await _finishIo(tester);
        expect(
          tester
              .widget<LinkHoverPreviewContent>(
                find.byType(LinkHoverPreviewContent),
              )
              .link,
          same(source),
        );
        await mouse.down(point);
        await mouse.up();
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
        expect(harness.opened.single.book.title, _baseTitle);
        expect(harness.opened.single.book.source, BookSource.official);
        expect(harness.opened.single.book.categoryId, 7);
        expect(harness.opened.single.index, 0);
      } finally {
        await mouse.removePointer();
        await harness.close(tester);
      }
    });
  }

  for (final pageShape in [false, true]) {
    final reader = pageShape ? 'צורת הדף' : 'הקורא המשולב';

    for (final tap in [false, true]) {
      testWidgets('$reader: יעד דף שהתיישן בזמן טעינת TOC, tap=$tap', (
        tester,
      ) async {
        final toc = Completer<List<TocEntry>>();
        var tocRequested = false;
        debugDafHeadingSources = DafHeadingSources(
          tractateOf: (_) async => TextBook(title: 'עירובין'),
          tocOf: (_) {
            tocRequested = true;
            return toc.future;
          },
        );
        addTearDown(() => debugDafHeadingSources = const DafHeadingSources());
        final harness = await _mount(
          tester,
          pageShape: pageShape,
          content: const ['<h2>דף ב.</h2>', 'דברי הרשב״א על המשנה'],
          links: [_PreviewLink(title: 'עירובין', targetLine: 26)],
        );
        final text = _linkedText(tester);
        final url = _url(text);
        if (tap) {
          text.onAnchorTap!(url);
        } else {
          text.onAnchorHover!(url, const Offset(200, 100));
        }
        await tester.pump(const Duration(milliseconds: 350));
        expect(tocRequested, isTrue);
        if (tap) {
          harness.bloc.switchSource();
        } else {
          harness.bloc.replaceLinks([_PreviewLink(title: 'מקור מעודכן')]);
        }
        await tester.pump();
        toc.complete([
          TocEntry(text: 'דף ב.', index: 1),
          TocEntry(text: 'דף ב:', index: 16),
        ]);
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
        expect(find.byType(LinkHoverPreviewContent), findsNothing);
        expect(harness.opened, isEmpty);
      });
    }

    testWidgets('$reader: כותרת דף ברשב"א מקשרת לכל העמוד (issue #6967)', (
      tester,
    ) async {
      var toc = Completer<List<TocEntry>>();
      debugDafHeadingSources = DafHeadingSources(
        tractateOf: (link) async =>
            link.path2 == 'עירובין' ? TextBook(title: 'עירובין') : null,
        tocOf: (_) => toc.future,
        lineCountOf: (_) async => 3854,
      );
      addTearDown(() => debugDafHeadingSources = const DafHeadingSources());
      List<TocEntry> eruvin() {
        final root = TocEntry(text: 'עירובין', index: 0, level: 0);
        root.children.addAll([
          TocEntry(text: 'דף ב.', index: 1, parent: root),
          TocEntry(text: 'דף ב:', index: 16, parent: root),
        ]);
        return [root];
      }

      // רשב"א על עירובין ב.: הדיבור הראשון מוצהר על עירובין שורה 25 (דף ב:).
      final harness = await _mount(
        tester,
        pageShape: pageShape,
        content: const ['<h2>דף ב.</h2>', 'דברי הרשב״א על המשנה'],
        links: [_PreviewLink(title: 'עירובין', targetLine: 26)],
      );
      try {
        final text = _linkedText(tester);
        final url = _url(text);

        // הסמן עזב לפני שתוכן העניינים נטען — אין חלונית מאוחרת.
        text.onAnchorHover!(url, const Offset(200, 100));
        await tester.pump(const Duration(milliseconds: 350));
        text.onAnchorHoverExit!(url);
        toc.complete(eruvin());
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(LinkHoverPreviewContent), findsNothing);

        toc = Completer()..complete(eruvin());
        text.onAnchorHover!(url, const Offset(200, 100));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump();
        final preview = tester.widget<LinkHoverPreviewContent>(
          find.byType(LinkHoverPreviewContent),
        );
        expect(
          (preview.link.index2, preview.link.index2End),
          (3, 16),
          reason: 'עירובין שורות 2–15 (מבוסס אפס)',
        );
        LinkPreviewOverlay.dismiss();
        await tester.pump(const Duration(milliseconds: 350));

        final point = _labelPoint(tester, 'דף ב.');
        for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
          await tester.tapAt(point, kind: kind);
          await tester.pump(const Duration(milliseconds: 450));
          await tester.pumpAndSettle();
          expect(harness.opened.last.book.title, 'עירובין');
          expect(harness.opened.last.index, 2, reason: 'פתיחה באמצעות $kind');
        }
        expect(harness.opened, hasLength(2));
        expect(tester.takeException(), isNull);
      } finally {
        await harness.close(tester);
      }
    });
  }
}

Future<void> _createDatabase(String root) async {
  final dbPath = '$root/seforim.db';
  final database = MyDatabase.withPath(dbPath);
  _traceFixtureStep('database: open fixture');
  final raw = await database.database;
  try {
    raw.execute(
      "INSERT INTO category (id, title, level) VALUES (7, 'הלכה', 0)",
    );
    raw.execute("INSERT INTO source (id, name) VALUES (1, 'אוצריא')");
    for (final (id, title, content) in [
      (1, _baseTitle, const ['דין ראשון בשולחן ערוך']),
      (2, _headingTitle, _headingContent),
      (3, _markerTitle, _markerContent),
      (
        4,
        _testTractateTitle,
        const ['מסכת לדוגמה', 'דף ב.', 'גמרא\nהמשך', 'סיום'],
      ),
    ]) {
      raw.execute(
        'INSERT INTO book (id, categoryId, sourceId, title, totalLines, fileType) '
        "VALUES (?, 7, 1, ?, ?, 'txt')",
        [id, title, content.length],
      );
      for (var i = 0; i < content.length; i++) {
        raw.execute(
          'INSERT INTO line (id, bookId, lineIndex, content, heRef) '
          'VALUES (?, ?, ?, ?, ?)',
          [id * 10 + i, id, i, content[i], '$title, א, א'],
        );
      }
    }
    raw.execute("INSERT INTO tocText (id, text) VALUES (1, 'סעיף ג')");
    raw.execute(
      "INSERT INTO alt_toc_structure (id, bookId, key) VALUES (1, 3, 'Seifim')",
    );
    raw.execute(
      'INSERT INTO alt_toc_entry '
      '(id, structureId, textId, level, lineId, hasChildren) '
      'VALUES (1, 1, 1, 1, 32, 0)',
    );
    if (!raw
        .select('PRAGMA table_info(link)')
        .any(
          (column) => column['name'] == 'baseProvenance',
        )) {
      raw.execute(
        'ALTER TABLE link ADD COLUMN baseProvenance INTEGER NOT NULL DEFAULT 0',
      );
    }
    raw.execute(
      "INSERT OR IGNORE INTO connection_type (name) VALUES ('COMMENTARY')",
    );
    final type = raw
        .select(
          "SELECT id FROM connection_type WHERE name = 'COMMENTARY'",
        )
        .single['id'];
    // השורה נשמרת רק בכיוון בסיס→מפרש. הקורא צריך את ה־SOURCE ההפוך.
    raw.execute(
      'INSERT INTO link (sourceBookId, sourceLineId, targetBookId, '
      'targetLineId, connectionTypeId, baseProvenance) '
      'VALUES (1, 10, 3, 32, ?, 2)',
      [type],
    );
  } finally {
    database.close();
  }
  _traceFixtureStep('database: normalize journal');
  await normalizeJournalModeForReadOnly(dbPath);
  await Settings.setValue<String>(
    SettingsRepository.keyDbEffectivePath,
    dbPath,
  );
  _traceFixtureStep('database: close previous provider');
  await SqliteDataProvider.instance.dispose();
  DatabaseLibraryProvider.instance.clearCache();
  LibraryProviderManager.instance.resetForTesting();
  _traceFixtureStep('database: initialize provider');
  await SqliteDataProvider.instance.initialize();
  for (final title in [_headingTitle, _markerTitle]) {
    _traceFixtureStep('database: resolve $title');
    await LibraryProviderManager.instance.resolveProviderForBook(
      title,
      categoryId: 7,
      fileType: 'txt',
    );
  }
}

Future<_Harness> _mount(
  WidgetTester tester, {
  required bool pageShape,
  required List<Link> links,
  List<String>? content,
  bool marker = false,
  String? versionTitle,
  double width = 720,
  String appearance = 'light',
}) async {
  _traceFixtureStep('mount: create reader state');
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 700);
  addTearDown(tester.view.reset);
  content ??= marker ? _markerContent : _headingContent;
  final book = TextBook(
    id: marker ? 3 : 2,
    title: marker ? _markerTitle : _headingTitle,
    categoryId: 7,
    fileType: 'txt',
    versionTitle: versionTitle,
  );
  final bloc = _BookBloc(
    TextBookLoaded(
      book: book,
      content: content,
      fontSize: 20,
      showLeftPane: false,
      showSplitView: false,
      showPageShapeView: pageShape,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      links: links,
      visibleLinks: const [],
      linksByLine: _byLine(links),
      tableOfContents: const [],
      removeNikud: false,
      visibleIndices: [for (var i = 0; i < content.length; i++) i],
      selectedIndex: null,
      searchText: '',
    ),
  );
  final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
  final settings = StubSettingsBloc(
    SettingsState.initial(),
  );
  final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
  final navigation = StubNavigationBloc();
  final tabs = StubTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
  final harness = _Harness(bloc, tab, settings, notes, navigation, tabs);
  addTearDown(() => harness.close(tester));
  final brightness = appearance == 'dark' ? Brightness.dark : Brightness.light;
  final theme = AppThemeData.light(
    AppThemeData.createColorScheme(
      appearance == 'white' ? AppSeedColors.white : Colors.blue,
      brightness,
    ),
    compactMenuMode: false,
    variant: appearance == 'white'
        ? AppThemeVariant.white
        : AppThemeVariant.standard,
  );
  _traceFixtureStep('mount: pump reader');
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<TextBookBloc>.value(value: bloc),
        BlocProvider<SettingsBloc>.value(value: settings),
        BlocProvider<PersonalNotesBloc>.value(value: notes),
        BlocProvider<NavigationBloc>.value(value: navigation),
        BlocProvider<TabsBloc>.value(value: tabs),
      ],
      child: MaterialApp(
        theme: theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.3),
          ),
          child: child!,
        ),
        navigatorKey: AppWindowKeys.current.navigator,
        locale: const Locale('he', 'IL'),
        supportedLocales: const [Locale('he', 'IL')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: pageShape
              ? SimpleTextViewer(
                  content: content,
                  fontSize: 20,
                  isMainText: true,
                  tab: tab,
                  openBookCallback: (tab) =>
                      harness.opened.add(tab as TextBookTab),
                )
              : CombinedView(
                  data: content,
                  textSize: 20,
                  showCommentaryAsExpansionTiles: false,
                  tab: tab,
                  openBookCallback: (tab) =>
                      harness.opened.add(tab as TextBookTab),
                  openLeftPaneTab: (_, {searchText}) {},
                ),
        ),
      ),
    ),
  );
  _traceFixtureStep('mount: drain reader I/O');
  await _finishIo(tester);
  _traceFixtureStep('mount: complete');
  return harness;
}

Map<int, List<Link>> _byLine(List<Link> links) => {
  for (final line in links.map((link) => link.index1).toSet())
    line: links.where((link) => link.index1 == line).toList(),
};

SmartTextWidget _linkedText(WidgetTester tester, {String? label}) => tester
    .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
    .firstWhere(
      (text) =>
          text.text.contains('class="section-source"') &&
          (label == null || text.text.contains(label)),
    );

String _url(SmartTextWidget text) => html
    .parseFragment(text.text)
    .querySelector('a.section-source')!
    .attributes['href']!;

Offset _labelPoint(WidgetTester tester, String label) {
  final paragraph = tester.allRenderObjects
      .whereType<RenderParagraph>()
      .firstWhere((render) => render.text.toPlainText().contains(label));
  final offset = paragraph.text.toPlainText().indexOf(label);
  final box = paragraph
      .getBoxesForSelection(
        TextSelection(baseOffset: offset, extentOffset: offset + label.length),
      )
      .first;
  return paragraph.localToGlobal(box.toRect().center);
}

Future<void> _finishIo(WidgetTester tester) async {
  _traceFixtureStep('drain: real I/O and frames');
  final deadline = Stopwatch()..start();
  do {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  } while ((DbReadWorker.hasPendingReads ||
          SqliteDataProvider.instance.debugIsInitializing) &&
      deadline.elapsed < const Duration(seconds: 5));
  expect(DbReadWorker.hasPendingReads, isFalse);
  expect(SqliteDataProvider.instance.debugIsInitializing, isFalse);
  _traceFixtureStep('drain: settle remaining frames');
  await tester.pumpAndSettle();
  _traceFixtureStep('drain: complete');
}

Future<void> _closeBlocs(
  WidgetTester tester,
  List<(String, Future<void> Function())> closers,
) async {
  final pending = <String>{for (final (name, _) in closers) name};
  final closing = Future.wait<void>([
    for (final (name, close) in closers)
      Future<void>.sync(close).whenComplete(() {
        pending.remove(name);
        _traceFixtureStep('cleanup: $name close completed');
      }),
  ]);
  var completed = false;
  Object? failure;
  StackTrace? failureStack;
  unawaited(
    closing.then<void>(
      (_) {
        completed = true;
      },
      onError: (Object error, StackTrace stack) {
        failure = error;
        failureStack = stack;
        completed = true;
      },
    ),
  );
  // Drive fake-zone stream callbacks and real I/O until every close Future
  // completes. isClosed alone does not prove that a Bloc released its streams.
  final elapsed = Stopwatch()..start();
  while (!completed && elapsed.elapsed < const Duration(seconds: 5)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(Duration.zero);
  }
  if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
  expect(
    completed,
    isTrue,
    reason: 'Bloc closures must complete before cleanup: ${pending.join(', ')}',
  );
}

class _Harness {
  _Harness(
    this.bloc,
    this.tab,
    this.settings,
    this.notes,
    this.navigation,
    this.tabs,
  );

  final _BookBloc bloc;
  final TextBookTab tab;
  final StubSettingsBloc settings;
  final StubPersonalNotesBloc notes;
  final StubNavigationBloc navigation;
  final StubTabsBloc tabs;
  final opened = <TextBookTab>[];
  bool _closed = false;

  Future<void> close(WidgetTester tester) async {
    if (_closed) return;
    _closed = true;
    LinkPreviewOverlay.dismiss();
    try {
      try {
        _traceFixtureStep('cleanup: unmount reader');
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 500));
      } finally {
        try {
          _traceFixtureStep('cleanup: dispose tabs');
          tab.dispose();
          for (final target in opened) {
            target.dispose();
          }
        } finally {
          _traceFixtureStep('cleanup: close blocs');
          await _closeBlocs(tester, [
            ('book', bloc.close),
            ('settings', settings.close),
            ('notes', notes.close),
            ('navigation', navigation.close),
            ('tabs', tabs.close),
          ]);
          _traceFixtureStep('cleanup: blocs closed');
        }
      }
    } finally {
      // גם כשל unmount או close אינו משאיר I/O לבדיקה הבאה.
      await _finishIo(tester);
      _traceFixtureStep('cleanup: complete');
    }
  }
}

class _BookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _BookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  TextBookLoaded get loaded => state as TextBookLoaded;

  void switchSource() {
    final book = loaded.book;
    emit(
      loaded.copyWith(
        book: TextBook(
          id: book.id,
          title: book.title,
          categoryId: book.categoryId,
          source: BookSource.attached('different-reader-db'),
        ),
      ),
    );
  }

  void replaceLinks(List<Link> links) {
    emit(loaded.copyWith(linksLoading: true));
    emit(
      loaded.copyWith(
        links: links,
        linksByLine: _byLine(links),
        linksLoading: false,
      ),
    );
  }

  @override
  final TextBookRepository repository = _NoLinksRepository();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoLinksRepository implements TextBookRepository {
  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PreviewLink extends Link {
  _PreviewLink({
    String title = _baseTitle,
    int targetLine = 1,
    int rank = 2,
    BookSource? source,
  }) : super(
         heRef: '$title, א, א',
         index1: 2,
         path2: title,
         index2: targetLine,
         connectionType: LinkTypes.source,
         targetCategoryId: 7,
         targetSource: source ?? BookSource.attached('source-fixture'),
         baseProvenance: rank,
       );

  @override
  String get loadedContent => 'המקור של סעיף המפרש';

  @override
  Future<String> get content async => loadedContent;

  @override
  Future<String> get displayReference async => heRef;
}
