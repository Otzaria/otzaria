import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/services/target_line_links_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/selection/enhanced_gesture_detector.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/widgets/commentary/commentary_content.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/fake_commentary_library_provider.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

const _text = 'זהו פירוש לבדיקה עם טקסט שניתן לבחור';
const _title = 'מפרש בדיקה';

class _LiveSettingsBloc extends StubSettingsBloc {
  void setDoubleTap(bool value) =>
      emit(state.copyWith(openCommentaryOnDoubleTap: value));
}

TextBookLoaded _state() => TextBookLoaded(
  book: TextBook(title: 'ספר בדיקה'),
  showLeftPane: false,
  content: const [_text],
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: true,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  linksByLine: const {},
  tableOfContents: const [],
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
);

Future<void> _pumpReader(
  WidgetTester tester,
  _LiveSettingsBloc settings,
  Widget child,
) async {
  await tester.binding.setSurfaceSize(const Size(900, 700));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final notes = StubPersonalNotesBloc();
  final text = StubTextBookBloc(_state());
  addTearDown(notes.close);
  addTearDown(text.close);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: TargetPlatform.macOS),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
            BlocProvider<TextBookBloc>.value(value: text),
          ],
          child: Scaffold(body: child),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _doubleClickText(WidgetTester tester) async {
  final paragraph = tester.allRenderObjects
      .whereType<RenderParagraph>()
      .firstWhere(
        (paragraph) => paragraph.text.toPlainText().contains(_text),
      );
  final boxes = paragraph.getBoxesForSelection(
    const TextSelection(baseOffset: 4, extentOffset: 9),
  );
  final position = paragraph.localToGlobal(boxes.first.toRect().center);
  await tester.tapAt(position, kind: PointerDeviceKind.mouse);
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tapAt(position, kind: PointerDeviceKind.mouse);
  await tester.pump(const Duration(milliseconds: 350));
}

Future<Link> _link() async {
  final link = Link(
    heRef: '$_title, א',
    index1: 1,
    path2: _title,
    index2: 1,
    connectionType: 'COMMENTARY',
    targetCategoryId: 1,
    targetFileType: 'txt',
  );
  await link.content;
  return link;
}

Widget _pdfPanel(Link link, List<OpenedTab> opened) {
  final tab =
      PdfBookTab(
          book: PdfBook(title: 'ספר PDF', path: '/books/test.pdf'),
          pageNumber: 1,
        )
        ..currentTextLineNumber = 1
        ..links = [link]
        ..activeCommentators = {_title};
  addTearDown(tab.dispose);
  return PdfCommentaryPanel(
    tab: tab,
    linksCount: 1,
    linksLoading: false,
    openBookCallback: opened.add,
    fontSize: 18,
    commentaryGroupsLoader: (links) async => [
      LinkGroup(bookTitle: _title, links: links),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    Link.clearContentCache();
    await Settings.init(cacheProvider: MemorySettingsCache());
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: <BookCompositeKey, LibraryProvider>{},
      providers: [FakeCommentaryLibraryProvider()],
    );
    BookNotesRepository.instance
      ..clear()
      ..debugIsDatabaseBook = (title, {categoryId, fileType}) async => false;
  });
  tearDown(() {
    Link.clearContentCache();
    LibraryProviderManager.instance.resetForTesting();
    BookNotesRepository.instance
      ..debugIsDatabaseBook = null
      ..clear();
    TargetLineLinksService.resetInstanceForTesting();
  });

  for (final host in ['חלונית', 'PDF', 'צורת הדף']) {
    testWidgets('כיבוי והפעלה חלים על מפרש שכבר פתוח — $host', (tester) async {
      final settings = _LiveSettingsBloc();
      addTearDown(settings.close);
      final opened = <OpenedTab>[];
      addTearDown(() {
        for (final tab in opened) {
          (tab as TextBookTab).dispose();
        }
      });
      final link = await _link();
      final Widget child = switch (host) {
        'חלונית' => SelectionArea(
          child: CommentaryContent(
            link: link,
            fontSize: 18,
            openBookCallback: opened.add,
            displayProfile: TextDisplayProfile.defaults,
          ),
        ),
        'PDF' => _pdfPanel(link, opened),
        _ => SimpleTextViewer(
          content: const [_text],
          fontSize: 18,
          bookTitle: _title,
          isMainText: false,
          openBookCallback: opened.add,
        ),
      };
      await _pumpReader(tester, settings, child);
      await _doubleClickText(tester);
      expect(opened, hasLength(1));
      expect((opened.single as TextBookTab).book.title, _title);
      expect((opened.single as TextBookTab).index, 0);

      settings.setDoubleTap(false);
      await tester.pumpAndSettle();
      await _doubleClickText(tester);
      expect(opened, hasLength(1));

      settings.setDoubleTap(true);
      await tester.pumpAndSettle();
      await _doubleClickText(tester);
      expect(opened, hasLength(2));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('כיבוי הפתיחה משאיר בחירת מילה ב־macOS', (tester) async {
    final settings = _LiveSettingsBloc()..setDoubleTap(false);
    addTearDown(settings.close);
    String? selection;
    await _pumpReader(
      tester,
      settings,
      SelectionArea(
        onSelectionChanged: (selected) => selection = selected?.plainText,
        child: CommentaryContent(
          link: await _link(),
          fontSize: 18,
          openBookCallback: (_) => fail('אין לפתוח כרטיסייה כשההעדפה כבויה'),
          displayProfile: TextDisplayProfile.defaults,
        ),
      ),
    );
    await _doubleClickText(tester);
    expect(selection, 'פירוש');
  });

  testWidgets('הפתיחה המפורשת בתפריט PDF נשארת זמינה כשההעדפה כבויה', (
    tester,
  ) async {
    final settings = _LiveSettingsBloc()..setDoubleTap(false);
    addTearDown(settings.close);
    final opened = <OpenedTab>[];
    addTearDown(() {
      for (final tab in opened) {
        (tab as TextBookTab).dispose();
      }
    });
    await _pumpReader(tester, settings, _pdfPanel(await _link(), opened));
    final region = find.byType(AppContextMenuRegion).first;
    final entries = tester
        .widget<AppContextMenuRegion>(region)
        .menuBuilder(
          tester.element(region),
          tester.getCenter(region),
        );
    final open = entries.singleWhere(
      (entry) => entry.label == 'פתח ועבור לכרטיסייה',
    );
    expect(open.enabled, isTrue);
    open.onTap!();
    await tester.pumpAndSettle();
    expect(opened, hasLength(1));
    expect((opened.single as TextBookTab).book.title, _title);
  });

  for (final isMainText in [true, false]) {
    testWidgets('טקסט ראשי והערות ספר לא מקבלים פתיחת מפרש — $isMainText', (
      tester,
    ) async {
      final settings = _LiveSettingsBloc();
      addTearDown(settings.close);
      await _pumpReader(
        tester,
        settings,
        SimpleTextViewer(
          content: const [_text],
          fontSize: 18,
          bookTitle: _title,
          isMainText: isMainText,
          isBookNotesColumn: !isMainText,
          openBookCallback: (_) => fail('אין לפתוח מפרש מטקסט ראשי או הערות'),
        ),
      );
      expect(
        tester.widgetList<EnhancedGestureDetector>(
          find.byType(EnhancedGestureDetector),
        ),
        isNotEmpty,
      );
      expect(
        tester
            .widgetList<EnhancedGestureDetector>(
              find.byType(EnhancedGestureDetector),
            )
            .every((widget) => widget.onDoubleTap == null),
        isTrue,
      );
      await _doubleClickText(tester);
      expect(tester.takeException(), isNull);
    });
  }
}
