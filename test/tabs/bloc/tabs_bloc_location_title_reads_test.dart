import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';

import '../../helpers/memory_settings_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  test('כותרת המיקום של טאב חדש נקראת פעם אחת כשאותו ספר כבר פתוח', () async {
    var dbReads = 0;
    final previousResolver = TextBookTab.locationTitleResolver;
    TextBookTab.locationTitleResolver = (_, index) async {
      dbReads++;
      return index == 25 ? 'פרק ב' : 'פרק א';
    };
    addTearDown(() => TextBookTab.locationTitleResolver = previousResolver);

    final bloc = TabsBloc(
      repository: _FakeTabsRepository(),
      disposeDelay: Duration.zero,
    );
    addTearDown(bloc.close);
    bloc.add(
      AddTab(
        TextBookTab(book: TextBook(title: 'ספר א', categoryId: 1), index: 0)
          ..currentTitle.value = 'פרק א',
      ),
    );
    await bloc.stream.firstWhere((s) => s.tabs.length == 1);

    // כמו קישור או תוצאת איתור: בלי כותרת מפורשת, באותו ספר במקום אחר.
    final book = _CountingTocBook(title: 'ספר א', categoryId: 1);
    final targetTab = TextBookTab(book: book, index: 25);
    bloc.add(OpenOrFocusTab(targetTab));
    await bloc.stream.firstWhere((s) => s.tabs.length == 2);
    // פס הכרטיסיות ממלא כותרת ריקה של טאב שטרם נטען.
    await targetTab.ensureLocationTitle();

    expect(targetTab.currentTitle.value, 'פרק ב');
    expect(dbReads + book.tocLoads, 1);
  });
}

class _CountingTocBook extends TextBook {
  _CountingTocBook({required super.title, super.categoryId});

  int tocLoads = 0;

  @override
  Future<List<TocEntry>> get tableOfContents async {
    tocLoads++;
    return const [];
  }
}

class _FakeTabsRepository extends TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => const [];

  @override
  int loadCurrentTabIndex() => 0;

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}
}
