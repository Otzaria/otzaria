import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';

import 'stub_personal_notes_bloc.dart';
import 'stub_settings_bloc.dart';

const previewCommentator = 'מפרש לבדיקה';
const selectedCommentator = 'מפרש נבחר';
const previewReaderContent = [
  'פסקה ראשונה בספר הבדיקה. לכאן מקושרים שני קטעים של אותו מפרש.',
  'פסקה שנייה בספר הבדיקה. לפסקה זו יש פירוש נפרד.',
];

/// Only the data futures are controlled. Both readers, their context menus,
/// the hover delay, the overlay, and the preview renderer are production UI.
class CommentatorPreviewHarness {
  CommentatorPreviewHarness({
    required this.pageShape,
    required this.linksForParagraph,
    this.localLinks = const {},
  });

  final bool pageShape;
  final Future<List<Link>> Function(int index) linksForParagraph;
  final Map<int, List<Link>> localLinks;
  late final PreviewTextBookBloc bloc;
  final List<int> queries = [];
  int openedPane = 0;
  TestGesture? _mouse;

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(1200, 900),
    Brightness brightness = Brightness.light,
    Color? seedColor,
    double textScale = 1.3,
    Key? captureKey,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final book = TextBook(title: 'ספר בדיקה');
    final state = TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: previewReaderContent,
      fontSize: 18,
      showSplitView: false,
      showPageShapeView: pageShape,
      activeCommentators: const [selectedCommentator],
      commentatorGroups: const [
        CommentatorGroup(
          title: 'מפרשים',
          commentators: [selectedCommentator, previewCommentator],
        ),
      ],
      availableCommentators: const [selectedCommentator, previewCommentator],
      links: const [],
      visibleLinks: const [],
      linksByLine: localLinks,
      tableOfContents: const [],
      removeNikud: false,
      visibleIndices: const [0, 1],
      selectedIndex: 1,
      selectedIndices: const {1},
      searchText: '',
    );
    bloc = PreviewTextBookBloc(
      state,
      PreviewTextBookRepository((index) {
        queries.add(index);
        return linksForParagraph(index);
      }),
    );
    final settings = StubSettingsBloc(SettingsState.initial());
    final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
    final tab = TextBookTab(book: book, index: 1);
    addTearDown(() async {
      LinkPreviewOverlay.dismiss();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tab.dispose();
      await bloc.close();
      await settings.close();
      await notes.close();
    });
    final viewer = pageShape
        ? SimpleTextViewer(
            content: previewReaderContent,
            fontSize: 18,
            openBookCallback: (_) {},
            isMainText: true,
            onOpenCommentatorsPane: () => openedPane++,
          )
        : CombinedView(
            data: previewReaderContent,
            openBookCallback: (_) {},
            openLeftPaneTab: (_, {searchText}) {},
            textSize: 18,
            showCommentaryAsExpansionTiles: false,
            onOpenCommentatorsPane: () => openedPane++,
            tab: tab,
          );
    final seed = seedColor ?? AppSeedColors.defaultLight;
    final scheme = AppThemeData.createColorScheme(seed, brightness);
    final theme = AppThemeData.light(
      scheme,
      compactMenuMode: false,
      variant: AppThemeVariant.ofSeed(seed),
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: captureKey,
        child: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            locale: const Locale('he'),
            supportedLocales: const [Locale('he')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(textScale),
              ),
              child: child!,
            ),
            home: Scaffold(body: viewer),
          ),
        ),
      ),
    );
    await previewPumpFrames(tester);
  }

  Future<TestGesture> openMenu(
    WidgetTester tester, {
    int paragraphIndex = 0,
  }) async {
    final target = find.byType(AppContextMenuRegion).at(paragraphIndex);
    final position = tester.getCenter(target);
    final mouse =
        _mouse ??
        await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryButton,
        );
    if (_mouse == null) {
      _mouse = mouse;
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
    }
    await mouse.moveTo(position);
    await mouse.down(position);
    await tester.pump();
    await mouse.up();
    await previewPumpFrames(tester);
    await tester.tap(find.text('מפרשים על פסקה זו'));
    await previewPumpFrames(tester);
    return mouse;
  }

  Future<void> hover(WidgetTester tester, TestGesture mouse) async {
    await mouse.moveTo(tester.getCenter(find.text(previewCommentator)));
    await tester.pump(const Duration(milliseconds: 401));
    await previewPumpFrames(tester);
  }
}

Future<void> previewPumpFrames(WidgetTester tester) async {
  for (var frame = 0; frame < 10; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class PreviewTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  PreviewTextBookBloc(super.initialState, this.repository) {
    on<TextBookEvent>((event, emit) => received.add(event));
  }

  final List<TextBookEvent> received = [];

  @override
  final TextBookRepository repository;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class PreviewTextBookRepository implements TextBookRepository {
  PreviewTextBookRepository(this.load);

  final Future<List<Link>> Function(int) load;

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) {
    expect(endIndex, startIndex);
    expect(targetBookTitles, isNull);
    return load(startIndex);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class PreviewFixtureLink extends Link {
  PreviewFixtureLink({
    int paragraphIndex = 0,
    required int targetIndex,
    int? targetEndIndex,
    String title = previewCommentator,
    String? text,
    Future<String>? contentFuture,
    BookSource source = BookSource.official,
  }) : _content = contentFuture ?? Future.value(text ?? 'תוכן פירוש'),
       _reference = Future.value('$title, קטע $targetIndex'),
       super(
         heRef: '$title, קטע $targetIndex',
         index1: paragraphIndex + 1,
         path2: title,
         index2: targetIndex,
         index2End: targetEndIndex,
         targetSource: source,
         connectionType: 'COMMENTARY',
       );

  final Future<String> _content;
  final Future<String> _reference;
  int contentReads = 0;

  @override
  Future<String> get content {
    contentReads++;
    return _content;
  }

  @override
  Future<String> get displayReference => _reference;
}
