// "עבור למפרש" מרשימת הבחירה שבחלונית המפרשים (#8126): הכפתור סוגר את מסך
// הסינון וגולל את החלונית אל המפרש, דרך scrollToCommentator הקיים.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';

import '../../test_helpers/fake_commentary_library_provider.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

const _withText = 'מפרש בדיקה';
const _withoutText = 'מפרש בלי קטע';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late StubTextBookBloc textBookBloc;
  late _TestSettingsBloc settingsBloc;

  setUp(() {
    LibraryProviderManager.instance.resetForTesting();
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        BookCompositeKey.create(
          title: _withText,
          categoryId: 1,
          fileType: 'txt',
        ): FakeCommentaryLibraryProvider(),
      },
      providers: [FakeCommentaryLibraryProvider()],
    );
    textBookBloc = StubTextBookBloc(_loadedState());
    settingsBloc = _TestSettingsBloc(SettingsState.initial());
  });

  tearDown(() async {
    await textBookBloc.close();
    await settingsBloc.close();
    LibraryProviderManager.instance.resetForTesting();
  });

  Future<void> pumpAndOpenFilter(
    WidgetTester tester, {
    required bool customSelection,
  }) async {
    final openFilter = ValueNotifier<int>(0);
    addTearDown(openFilter.dispose);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: CommentaryListBase(
              openBookCallback: (_) {},
              fontSize: 18,
              showSearch: true,
              shrinkWrap: false,
              openFilterRequest: openFilter,
              selectedCommentatorsOverride: customSelection
                  ? const [_withText, _withoutText]
                  : null,
              onSelectedCommentatorsOverrideChanged: customSelection
                  ? (_) {}
                  : null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    openFilter.value++;
    await tester.pumpAndSettle();
    expect(find.text('בחירת מפרשים'), findsOneWidget);
  }

  Finder button(String tooltip) => find.ancestor(
    of: find.byTooltip(tooltip),
    matching: find.byType(IconButton),
  );

  for (final customSelection in [true, false]) {
    final label = customSelection ? 'מפרשים בצד' : 'רשימת הבחירה של הספר';
    testWidgets('$label: "עבור ל..." סוגר את הבחירה ומציג את המפרש', (
      tester,
    ) async {
      await pumpAndOpenFilter(tester, customSelection: customSelection);

      // למפרש בלי קטע בפסקה הכפתור מושבת.
      final disabled = button('אין ל$_withoutText קטע בפסקה זו');
      expect(disabled, findsOneWidget);
      expect(tester.widget<IconButton>(disabled).onPressed, isNull);

      await tester.tap(button('עבור ל$_withText'));
      await tester.pumpAndSettle();

      expect(find.text('בחירת מפרשים'), findsNothing);
      expect(find.text(_withText), findsWidgets);
    });
  }
}

TextBookLoaded _loadedState() {
  final link = Link(
    heRef: 'בראשית א',
    index1: 1,
    path2: '$_withText.txt',
    index2: 1,
    connectionType: 'COMMENTARY',
    targetCategoryId: 1,
    targetFileType: 'txt',
  );
  final otherLine = Link(
    heRef: 'בראשית ב',
    index1: 2,
    path2: '$_withoutText.txt',
    index2: 1,
    connectionType: 'COMMENTARY',
  );
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: const ['שורה א', 'שורה ב'],
    fontSize: 18,
    showSplitView: true,
    activeCommentators: const [_withText, _withoutText],
    commentatorGroups: const [
      CommentatorGroup(
        title: 'שאר מפרשים',
        commentators: [_withText, _withoutText],
      ),
    ],
    availableCommentators: const [_withText, _withoutText],
    links: [link, otherLine],
    visibleLinks: const [],
    linksByLine: {
      1: [link],
      2: [otherLine],
    },
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
  );
}

class _TestSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _TestSettingsBloc(super.initialState) {
    on<SettingsEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
