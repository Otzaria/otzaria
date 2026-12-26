import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_changes.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/widgets/commentary/links_list_view.dart';
import 'package:otzaria/widgets/commentary/panel_anchor_links.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_settings_bloc.dart';

/// issue #8192: הערה אישית על קטע בספר היעד מסומנת גם ברשימת הקישורים, וריחוף
/// עליה מציג אותה — כמו במפרשים.

const _bookTitle = 'ראשונים א';
const _content = 'אבגד הוזח טי';
const _nextLine = 'יכלמ נסעפ צק';

class _ContentProvider extends Fake implements LibraryProvider {
  @override
  bool get isInitialized => false;

  @override
  Future<String> getLinkContent(Link link) async =>
      link.index2 == 6 ? _nextLine : _content;
}

final _link = Link(
  heRef: '$_bookTitle, ה',
  index1: 12,
  path2: '/books/$_bookTitle.txt',
  index2: 5,
  connectionType: 'reference',
);

PersonalNote _note({int lineNumber = 5, bool wordAnchored = true}) {
  final now = DateTime(2026);
  return PersonalNote(
    id: 'note',
    bookId: _bookTitle,
    lineNumber: lineNumber,
    anchorText: wordAnchored ? 'הוזח' : null,
    anchorStart: wordAnchored ? _content.indexOf('הוזח') : null,
    anchorEnd: wordAnchored ? _content.indexOf(' טי') : null,
    lastKnownLineNumber: null,
    status: PersonalNoteStatus.located,
    content: 'תוכן ההערה',
    contentPlain: 'תוכן ההערה',
    contentFormat: PersonalNoteContentFormat.plain,
    createdAt: now,
    updatedAt: now,
  );
}

Offset _centerOfText(WidgetTester tester, String needle) {
  final paragraphs = tester.renderObjectList<RenderParagraph>(
    find.descendant(
      of: find.byType(PanelAnchoredText),
      matching: find.byWidgetPredicate((widget) => widget is RichText),
    ),
  );
  for (final paragraph in paragraphs) {
    final index = paragraph.text.toPlainText().indexOf(needle);
    if (index < 0) continue;
    final box = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: index, extentOffset: index + needle.length),
        )
        .first;
    return paragraph.localToGlobal(box.toRect().center);
  }
  throw StateError('"$needle" not rendered');
}

Future<List<Object>> _pumpList(
  WidgetTester tester, {
  List<PersonalNote> Function()? notes,
  Link? link,
}) async {
  final settings = StubSettingsBloc(SettingsState.initial());
  addTearDown(settings.close);
  final opened = <Object>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: BlocProvider<SettingsBloc>.value(
            value: settings,
            child: LinksListView(
              links: [link ?? _link],
              chipSourceLinks: [link ?? _link],
              openBookTitle: 'ספר בדיקה',
              selectedLinkTypes: const {},
              onSelectedLinkTypesChanged: (_) {},
              openBookCallback: opened.add,
              fontSize: 18,
              displayProfile: TextDisplayProfile.defaults,
              personalNotesLoader: (bookId, {categoryId}) async =>
                  notes?.call() ?? [_note()],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(_bookTitle).first);
  await tester.pumpAndSettle();
  return opened;
}

void main() {
  setUpAll(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  setUp(() {
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {},
      providers: [_ContentProvider()],
    );
    Link.clearContentCache();
    CommentaryService.seedEraCache(const {_bookTitle: CommentaryEra.rishonim});
  });

  tearDown(() {
    LibraryProviderManager.instance.resetForTesting();
    Link.clearContentCache();
    CommentaryService.clearEraCache();
  });

  testWidgets('הערה אישית מסומנת בקטע של קישור, וריחוף עליה מציג אותה', (
    tester,
  ) async {
    final settings = StubSettingsBloc(SettingsState.initial());
    addTearDown(settings.close);
    final requested = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: BlocProvider<SettingsBloc>.value(
              value: settings,
              child: LinksListView(
                links: [_link],
                chipSourceLinks: [_link],
                openBookTitle: 'ספר בדיקה',
                selectedLinkTypes: const {},
                onSelectedLinkTypesChanged: (_) {},
                openBookCallback: (_) {},
                fontSize: 18,
                displayProfile: TextDisplayProfile.defaults,
                personalNotesLoader: (bookId, {categoryId}) async {
                  requested.add(bookId);
                  return [_note()];
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(_bookTitle).first);
    await tester.pumpAndSettle();
    addTearDown(LinkPreviewOverlay.dismiss);

    expect(requested, [_bookTitle]);
    final text = tester.widget<SmartTextWidget>(
      find.byType(SmartTextWidget).first,
    );
    final href = RegExp(r'href="(otzaria://note\?[^"]*)"')
        .firstMatch(text.text)
        ?.group(1);
    expect(href, isNotNull, reason: 'ההערה מסומנת בקטע');
    expect(text.onNoteTap, isNotNull);
    expect(text.onAnchorHover, isNotNull);

    text.onAnchorHover!(href!, const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 280));
    expect(find.byType(PersonalNotesListView), findsOneWidget);
  });

  testWidgets('הקשה על ההערה פותחת אותה ולא את הקישור; הקשה אחריה פותחת', (
    tester,
  ) async {
    final opened = await _pumpList(tester);

    await tester.tapAt(_centerOfText(tester, 'הוזח'));
    await tester.pumpAndSettle();
    expect(find.text('תוכן ההערה', findRichText: true), findsWidgets);
    expect(opened, isEmpty, reason: 'ההקשה על ההערה אינה פותחת את הקישור');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await tester.tapAt(_centerOfText(tester, 'טי'));
    await tester.pumpAndSettle();
    expect(opened, hasLength(1), reason: 'הקשה רגילה אחריה עדיין פותחת');
  });

  testWidgets('מחיקת ההערה כשהרשימה פתוחה מסירה את הסימון', (tester) async {
    var notes = [_note()];
    await _pumpList(tester, notes: () => notes);
    bool marked() => tester
        .widget<SmartTextWidget>(find.byType(SmartTextWidget).first)
        .text
        .contains('otzaria://note?');
    expect(marked(), isTrue);

    notes = [];
    // הזרם הסטטי נוצר מחוץ לזמן המדומה של הבדיקה.
    await tester.runAsync(() async {
      PersonalNotesChanges.notify(_bookTitle);
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(marked(), isFalse);
  });

  testWidgets(
    'בטווח המסומן לפי שורת המקור, הערה בשורה השנייה אינה חלה על הראשונה',
    (tester) async {
      final footnotes = BookNotesRepository.instance;
      final divineNames = DivineNamesRepository.instance;
      footnotes.clear();
      divineNames.clear();
      footnotes.debugIsDatabaseBook = (_, {categoryId, fileType}) async =>
          false;
      divineNames.debugIsDatabaseBook = footnotes.debugIsDatabaseBook;
      addTearDown(() {
        footnotes.debugIsDatabaseBook = null;
        divineNames.debugIsDatabaseBook = null;
        footnotes.clear();
        divineNames.clear();
      });
      await _pumpList(
        tester,
        link: _link.withTargetRange(5, 6),
        notes: () => [_note(lineNumber: 6, wordAnchored: false)],
      );

      final text = tester
          .widget<SmartTextWidget>(find.byType(SmartTextWidget).first)
          .text;
      expect(text, startsWith('$_content<br>'));
      expect(text, contains('otzaria://note?line=5&id=note'));
      expect(text, contains('>$_nextLine</a>'));
    },
  );
}
