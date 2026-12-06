import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';

import '../../helpers/memory_settings_cache.dart';

/// #6738 — כלל המתחזק: מעבר מסך וחזרה בלי פתיחה משאיר את הבחירה המרובה;
/// פתיחת כרטיסיה נוספת בכל דרך שהיא משחררת אותה.
void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  Future<TabsBloc> blocWithSelection(List<TextBookTab> tabs) async {
    final bloc = TabsBloc(
      repository: _FakeTabsRepository(),
      disposeDelay: Duration.zero,
    );
    for (final tab in tabs) {
      bloc.add(AddTab(tab));
    }
    await bloc.stream.firstWhere((s) => s.tabs.length == tabs.length);
    bloc.add(ToggleTabSelection(tabs[0]));
    await bloc.stream.firstWhere((s) => s.selectedTabs.length == 2);
    return bloc;
  }

  Future<void> closeBloc(TabsBloc bloc) async {
    await bloc.close();
    await Future<void>.delayed(Duration.zero);
  }

  test('AddTab בחזית מנקה את הבחירה המרובה (#6738)', () async {
    final bloc = await blocWithSelection([
      _textTab('ספר א', 1),
      _textTab('ספר ב', 2),
      _textTab('ספר ג', 3),
    ]);

    bloc.add(AddTab(_textTab('ספר מהספרייה', 4)));
    await bloc.stream.firstWhere((s) => s.tabs.length == 4);

    expect(bloc.state.selectedTabs, isEmpty);
    await closeBloc(bloc);
  });

  test('OpenOrFocusTab של כרטיסיה פתוחה מנקה את הבחירה (#6738)', () async {
    final bloc = await blocWithSelection([
      _textTab('ספר א', 1),
      _textTab('ספר ב', 2),
      _textTab('ספר ג', 3),
    ]);

    bloc.add(OpenOrFocusTab(_textTab('ספר א', 1), matchBookOnly: true));
    await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);

    expect(bloc.state.tabs, hasLength(3));
    expect(bloc.state.selectedTabs, isEmpty);
    await closeBloc(bloc);
  });

  test(
    'AddTab ברקע מנקה את הבחירה ומשאיר את הכרטיסיה הפעילה (#6738)',
    () async {
      final tabs = [_textTab('ספר א', 1), _textTab('ספר ב', 2)];
      final bloc = await blocWithSelection(tabs);

      bloc.add(AddTab(_textTab('ספר ברקע', 3), inBackground: true));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);

      expect(bloc.state.currentTab, tabs[1]);
      expect(bloc.state.selectedTabs, isEmpty);
      await closeBloc(bloc);
    },
  );

  test('OpenOrFocusTab ברקע מנקה את הבחירה (#6738)', () async {
    final tabs = [_textTab('ספר א', 1), _textTab('ספר ב', 2)];
    final bloc = await blocWithSelection(tabs);

    bloc.add(OpenOrFocusTab(_textTab('ספר ברקע', 3), inBackground: true));
    await bloc.stream.firstWhere((s) => s.tabs.length == 3);

    expect(bloc.state.currentTab, tabs[1]);
    expect(bloc.state.selectedTabs, isEmpty);
    await closeBloc(bloc);
  });

  test('שחזור כרטיסיה סגורה מנקה את הבחירה (#6738)', () async {
    final bloc = TabsBloc(
      repository: _FakeTabsRepository(),
      disposeDelay: Duration.zero,
    );
    final tabs = [
      _textTab('ספר א', 1),
      _textTab('ספר ב', 2),
      _textTab('ספר ג', 3),
    ];
    for (final tab in tabs) {
      bloc.add(AddTab(tab));
    }
    await bloc.stream.firstWhere((s) => s.tabs.length == 3);
    bloc.add(RemoveTab(tabs[2]));
    await bloc.stream.firstWhere((s) => s.tabs.length == 2);
    bloc.add(ToggleTabSelection(tabs[0]));
    await bloc.stream.firstWhere((s) => s.selectedTabs.length == 2);

    bloc.add(const RestoreLastClosedTab());
    await bloc.stream.firstWhere((s) => s.tabs.length == 3);

    expect(bloc.state.selectedTabs, isEmpty);
    await closeBloc(bloc);
  });

  test(
    'שחזור כרטיסיה סגורה שכבר פתוחה ממקד אותה ומנקה את הבחירה (#6738)',
    () async {
      final bloc = TabsBloc(
        repository: _FakeTabsRepository(),
        disposeDelay: Duration.zero,
      );
      const key = 'tool:6738';
      final closed = _textTab('ספר א', 1, dedupeKey: key);
      final reopened = _textTab('ספר א', 1, dedupeKey: key);
      final other = _textTab('ספר ב', 2);
      final third = _textTab('ספר ג', 3);
      bloc.add(AddTab(closed));
      bloc.add(AddTab(other));
      bloc.add(AddTab(third));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);
      bloc.add(RemoveTab(closed));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      bloc.add(AddTab(reopened));
      await bloc.stream.firstWhere((s) => s.tabs.length == 3);
      bloc.add(const SetCurrentTab(0));
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 0);
      bloc.add(ToggleTabSelection(third));
      await bloc.stream.firstWhere((s) => s.selectedTabs.length == 2);

      bloc.add(const RestoreLastClosedTab());
      await bloc.stream.firstWhere((s) => s.currentTabIndex == 2);

      expect(bloc.state.tabs, hasLength(3));
      expect(bloc.state.currentTab, reopened);
      expect(bloc.state.selectedTabs, isEmpty);
      await closeBloc(bloc);
    },
  );

  test('מעבר בין כרטיסיות בלי פתיחה משאיר את הבחירה', () async {
    final tabs = [
      _textTab('ספר א', 1),
      _textTab('ספר ב', 2),
      _textTab('ספר ג', 3),
    ];
    final bloc = await blocWithSelection(tabs);

    bloc.add(const SetCurrentTab(1));
    await bloc.stream.firstWhere((s) => s.currentTabIndex == 1);

    expect(bloc.state.selectedTabs.toSet(), {tabs[0], tabs[2]});
    await closeBloc(bloc);
  });
}

TextBookTab _textTab(String title, int categoryId, {String? dedupeKey}) =>
    TextBookTab(
      book: TextBook(title: title, categoryId: categoryId),
      index: 0,
      dedupeKey: dedupeKey,
    );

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
