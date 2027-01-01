// "עבור למפרש" (#8126) במסך הספר, דרך החלונית המשותפת של #8606.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/splited_view/splited_view_screen.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/bloc/tour_state.dart';
import 'package:otzaria/tour/models/live_tip.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_tabs_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

const _content = ['פסקה א', 'פסקה ב'];
final _book = TextBook(title: 'ספר בדיקה');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<TextBookTab> pumpScreen(
    WidgetTester tester, {
    required bool showSplitView,
  }) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final bloc = EmittingStubTextBookBloc(_state(18));
    final settings = StubSettingsBloc(SettingsState.initial());
    final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
    final tab = TextBookTab(book: _book, index: 0, blocOverride: bloc);
    final tabs = StubTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
    final tour = _TestTourCubit();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await bloc.close();
      await settings.close();
      await notes.close();
      await tabs.close();
      await tour.close();
      tab.dispose();
    });

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: bloc),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<TourCubit>.value(value: tour),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SplitedViewScreen(
              content: _content,
              openBookCallback: (_) {},
              searchTextController: TextEditingValue.empty,
              openLeftPaneTab: (_, {searchText}) {},
              tab: tab,
              showSplitView: showSplitView,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();
    return tab;
  }

  // #8126 אחרי #8606: הבקשה עוברת מרשימת הבחירה שבחלונית המשותפת, דרך
  // CommentaryPaneController, אל הקורא שמציג את כרטיס המפרשים מתחת.
  testWidgets('מפרשים מתחת: "עבור למפרש" מגיע מהחלונית אל הקורא', (
    tester,
  ) async {
    final tab = await pumpScreen(tester, showSplitView: false);
    final panel = tester.widget<TabbedCommentaryPanel>(
      find.byType(TabbedCommentaryPanel),
    );
    final requests = tester
        .widget<CombinedView>(find.byType(CombinedView))
        .commentatorJumpRequests;
    expect(panel.onJumpToCommentator, isNotNull);
    expect(requests, same(tab.commentaryPane!.commentatorJumpBelow));

    panel.onJumpToCommentator!('רש"י');
    final first = requests!.value;
    expect(first?.title, 'רש"י');
    panel.onJumpToCommentator!('רש"י');
    expect(requests.value?.requestId, isNot(first?.requestId));
    expect(
      tab.commentaryPane!.scrollTarget.value,
      isNull,
      reason: 'רשימת המפרשים שבחלונית אינה נגללת',
    );
  });

  testWidgets('מפרשים לצד הטקסט: בלי הכפתור בחלונית', (tester) async {
    await pumpScreen(tester, showSplitView: true);
    expect(
      tester
          .widget<TabbedCommentaryPanel>(find.byType(TabbedCommentaryPanel))
          .onJumpToCommentator,
      isNull,
    );
  });
}

TextBookLoaded _state(double fontSize) => TextBookLoaded(
  book: _book,
  showLeftPane: false,
  content: _content,
  fontSize: fontSize,
  showSplitView: true,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const <Link>[],
  visibleLinks: const <Link>[],
  linksByLine: const {},
  tableOfContents: const [],
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
);

class _TestTourCubit extends Cubit<TourState> implements TourCubit {
  _TestTourCubit() : super(const TourState.inactive());

  @override
  Future<void> recordInteraction(TourInteraction interaction) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
