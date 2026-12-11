import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  for (final pageShape in [false, true]) {
    testWidgets('קישור טווח מתחיל בבחירה ולא בפסקה שנלחצה ($pageShape)', (
      tester,
    ) async {
      const lines = [
        'פתיחה',
        'תחילה ראשון סוף',
        'אמצע שני סיום',
        'ראשון סוף אמצע שני מחוץ לטווח',
      ];
      const selected = 'ראשון סוף\nאמצע שני';
      final book = TextBook(title: 'ספר טווח', id: 42);
      final state = TextBookLoaded(
        book: book,
        showLeftPane: false,
        content: lines,
        fontSize: 18,
        showSplitView: false,
        showPageShapeView: pageShape,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [],
        links: const [],
        visibleLinks: const [],
        linksByLine: const {},
        tableOfContents: const [],
        removeNikud: false,
        visibleIndices: const [0, 1, 2, 3],
        searchText: '',
      );
      final bloc = _BookBloc(state);
      final settings = StubSettingsBloc(SettingsState.initial());
      final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
      final tab = TextBookTab(book: book, index: 0);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(() async {
        UiSnack.hide();
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 20));
        tab.dispose();
        await bloc.close();
        await settings.close();
        await notes.close();
      });
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: bloc),
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<PersonalNotesBloc>.value(value: notes),
            ],
            child: Scaffold(
              body: pageShape
                  ? SimpleTextViewer(
                      content: lines,
                      fontSize: 18,
                      openBookCallback: (_) {},
                      isMainText: true,
                    )
                  : CombinedView(
                      data: lines,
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
      await tester.pumpAndSettle();
      tester
          .widget<SelectableRegion>(find.bySubtype<SelectableRegion>())
          .onSelectionChanged!(
        const SelectedContent(plainText: 'תחילה ראשון סוף'),
      );
      await tester.pump();
      tester
          .widget<SelectableRegion>(find.bySubtype<SelectableRegion>())
          .onSelectionChanged!(const SelectedContent(plainText: selected));
      await tester.pump();
      final regionFinder = find.byType(AppContextMenuRegion).at(2);
      final region = tester.widget<AppContextMenuRegion>(regionFinder);
      final entries = region.menuBuilder(
        tester.element(regionFinder),
        tester.getCenter(regionFinder),
      );
      final action = entries.first.iconRowActions!
          .singleWhere((action) => action.label == 'קישור')
          .submenuBuilder!()
          .singleWhere((action) => action.label.contains('הדגשת הטקסט'));
      action.onTap!();
      await tester.pumpAndSettle();
      expect(copied, isNotNull);
      final query = Uri.parse(copied!).queryParameters;
      expect(query['m'], selected);
      expect(query['index'], '1');
      expect(query['endIndex'], '2');
      expect(query['startOffset'], '6');
      expect(query['endOffset'], '8');
      UiSnack.hide();
      await tester.pumpAndSettle();
    });
  }
}

class _BookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _BookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  final TextBookRepository repository = _BookRepository();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BookRepository implements TextBookRepository {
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
