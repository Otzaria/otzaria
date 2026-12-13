import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/history/utils/history_location_resolver.dart';
import 'package:otzaria/history/view/history_screen.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/lists/items_list_view.dart';

import '../../helpers/memory_settings_cache.dart';

const _title = 'חזון איש, אורח חיים מועד';
const _location = 'הלכות ציצית, סימן ג, סעיף ט';

class _HistoryBloc extends Cubit<HistoryState> implements HistoryBloc {
  _HistoryBloc(List<Bookmark> history) : super(HistoryLoaded(history));

  final events = <HistoryEvent>[];

  void update(List<Bookmark> history) => emit(HistoryLoaded(history));

  @override
  void add(HistoryEvent event) => events.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TabsBloc() : super(const TabsState(tabs: [], currentTabIndex: 0));

  final events = <TabsEvent>[];

  @override
  void add(TabsEvent event) => events.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NavigationBloc extends Cubit<NavigationState> implements NavigationBloc {
  _NavigationBloc()
    : super(const NavigationState(currentScreen: Screen.reading));

  final events = <NavigationEvent>[];

  @override
  void add(NavigationEvent event) => events.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SqliteProvider extends Fake implements SqliteDataProvider {
  @override
  final ValueNotifier<SeforimRepository?> repositoryChanges = ValueNotifier(
    null,
  );

  @override
  SeforimRepository? get repository => repositoryChanges.value;

  @override
  String get dbPath => '';
}

Bookmark _item({BookSource source = BookSource.official, String? label}) =>
    Bookmark(
      book: TextBook(id: 5849, title: _title, source: source),
      ref: '$_title 71',
      index: 70,
      readingAnchor: const ReadingAnchor(line: 70, intraLineFraction: 0.4),
      label: label,
      workspaceName: 'הלכה',
      workspaceId: 'workspace-1',
      historySlot: 'original-slot',
    );

ThemeData _theme(String appearance) {
  final seed = appearance == 'white'
      ? AppSeedColors.white
      : AppSeedColors.defaultLight;
  final brightness = appearance == 'dark' ? Brightness.dark : Brightness.light;
  return AppThemeData.light(
    AppThemeData.createColorScheme(seed, brightness),
    compactMenuMode: false,
    variant: AppThemeVariant.ofSeed(seed),
  );
}

Future<(_HistoryBloc, _TabsBloc, _NavigationBloc)> _mount(
  WidgetTester tester, {
  required List<Bookmark> history,
  required HistoryLocationResolver resolver,
  double width = 1600,
  String appearance = 'light',
}) async {
  final historyBloc = _HistoryBloc(history);
  final tabs = _TabsBloc();
  final navigation = _NavigationBloc();
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() async {
    try {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    } finally {
      for (final event in tabs.events.whereType<OpenOrFocusTab>()) {
        event.tab.dispose();
      }
      await historyBloc.close();
      await tabs.close();
      await navigation.close();
    }
  });
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<HistoryBloc>.value(value: historyBloc),
        BlocProvider<TabsBloc>.value(value: tabs),
        BlocProvider<NavigationBloc>.value(value: navigation),
      ],
      child: MaterialApp(
        theme: _theme(appearance),
        localizationsDelegates: const [
          mui.DefaultMaterialLocalizations.delegate,
        ],
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.3),
            ),
            child: child!,
          ),
        ),
        home: Scaffold(
          body: HistoryView(createLocationResolver: () => resolver),
        ),
      ),
    ),
  );
  await tester.pump();
  return (historyBloc, tabs, navigation);
}

Finder _searchField() => find.descendant(
  of: find.byType(ItemsListView),
  matching: find.byType(EditableText),
);

void main() {
  setUp(() => Settings.init(cacheProvider: MemorySettingsCache()));

  for (final appearance in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1600.0]) {
      testWidgets('resolved history is searchable: $appearance / $width', (
        tester,
      ) async {
        final gate = Completer<String?>();
        final item = _item();
        final before = jsonEncode(item.toJson());
        final resolver = HistoryLocationResolver(
          lookup: (_, _) => gate.future,
          catalogGeneration: () => 0,
        );
        final (history, _, _) = await _mount(
          tester,
          history: [item],
          resolver: resolver,
          width: width,
          appearance: appearance,
        );
        expect(find.text('71'), findsOneWidget);
        // Start searching before the asynchronous label arrives. The same
        // history list must be ranked again when its display reference changes.
        await tester.enterText(_searchField(), 'סעיף ט');
        await tester.pump();
        expect(find.text('לא נמצאו תוצאות'), findsOneWidget);
        gate.complete(_location);
        await tester.pump();
        await tester.pump();
        expect(find.text(_location), findsOneWidget);
        expect(find.text('לא נמצאו תוצאות'), findsNothing);
        expect(find.text(_title), findsOneWidget);
        final rect = tester.getRect(find.text(_location));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(width));
        expect(rect.bottom, lessThanOrEqualTo(900));

        await tester.enterText(_searchField(), '71');
        await tester.pump();
        expect(find.text(_location), findsOneWidget);
        expect(jsonEncode(item.toJson()), before);
        expect(history.events, isEmpty);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('opening the resolved row keeps its original anchor and target', (
    tester,
  ) async {
    final original = _item();
    final saved = Bookmark.fromJson(
      jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
    );
    final resolver = HistoryLocationResolver(
      lookup: (_, _) async => _location,
      catalogGeneration: () => 0,
    );
    final (history, tabs, navigation) = await _mount(
      tester,
      history: [saved],
      resolver: resolver,
    );
    await tester.pump();
    expect(find.text(_location), findsOneWidget);
    await tester.tap(find.text(_title));
    await tester.pump();
    final event = tabs.events.single as OpenOrFocusTab;
    final tab = event.tab as TextBookTab;
    expect(bookIdentity(tab.book), bookIdentity(saved.book));
    expect(tab.index, 70);
    expect(tab.readingAnchor.line, 70);
    expect(tab.readingAnchor.intraLineFraction, 0.4);
    expect(tab.historySlot, 'original-slot');
    expect(event.targetTitle, '$_title 71');
    expect(event.matchHistorySlot, isTrue);
    expect(navigation.events, hasLength(1));
    expect(history.events, isEmpty);
    expect(saved.toJson(), original.toJson());
    expect(tester.takeException(), isNull);
  });

  testWidgets('attached sources and custom labels stay intact', (
    tester,
  ) async {
    var reads = 0;
    final official = _item();
    final attached = _item(source: BookSource.attached('fixture'));
    final labeled = _item(label: 'שם אישי');
    final before = [attached.toJson(), labeled.toJson()];
    final resolver = HistoryLocationResolver(
      lookup: (_, _) async {
        reads++;
        return _location;
      },
      catalogGeneration: () => 0,
    );
    await _mount(
      tester,
      history: [official, attached, labeled],
      resolver: resolver,
    );
    await tester.pump();
    expect(reads, 1);
    final list = tester.widget<ItemsListView>(find.byType(ItemsListView));
    expect(list.subtitleBuilder!(official), _location);
    expect(list.subtitleBuilder!(attached), '71');
    expect(list.subtitleBuilder!(labeled), '71');
    expect([attached.toJson(), labeled.toJson()], before);
    expect(labeled.label, 'שם אישי');
  });

  testWidgets('a changed catalog refreshes even with the same history list', (
    tester,
  ) async {
    var generation = 0;
    var reads = 0;
    final items = [_item()];
    final resolver = HistoryLocationResolver(
      lookup: (_, _) async => 'כותרת ${++reads}',
      catalogGeneration: () => generation,
    );
    final (history, _, _) = await _mount(
      tester,
      history: items,
      resolver: resolver,
    );
    await tester.pump();
    expect(find.text('כותרת 1'), findsOneWidget);
    generation++;
    history.update(items);
    await tester.pump();
    await tester.pump();
    expect(find.text('כותרת 2'), findsOneWidget);
    expect(find.text('כותרת 1'), findsNothing);
    expect(reads, 2);
  });

  testWidgets('a reopened repository refreshes the unchanged view', (
    tester,
  ) async {
    final provider = _SqliteProvider();
    addTearDown(provider.repositoryChanges.dispose);
    final database = MyDatabase.withPath('unused', readOnly: true);
    addTearDown(database.close);
    final resolver = HistoryLocationResolver(
      provider: provider,
      lookup: (_, _) async => provider.repository == null ? null : _location,
      catalogGeneration: () => 0,
    );
    await _mount(tester, history: [_item()], resolver: resolver);
    await tester.pump();
    expect(find.text('71'), findsOneWidget);
    expect(find.text(_location), findsNothing);

    await tester.enterText(_searchField(), 'סעיף ט');
    await tester.pump();
    expect(find.text('לא נמצאו תוצאות'), findsOneWidget);

    provider.repositoryChanges.value = SeforimRepository(database);
    await tester.pump();
    await tester.pump();

    expect(find.text('לא נמצאו תוצאות'), findsNothing);
    expect(find.text(_location), findsOneWidget);
  });

  testWidgets('a generation change during I/O starts a fresh lookup', (
    tester,
  ) async {
    var generation = 0;
    var reads = 0;
    final old = Completer<String?>();
    final resolver = HistoryLocationResolver(
      lookup: (_, _) {
        reads++;
        return reads == 1 ? old.future : Future.value('כותרת חדשה');
      },
      catalogGeneration: () => generation,
    );
    await _mount(tester, history: [_item()], resolver: resolver);
    generation++;
    old.complete('כותרת ישנה');
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.text('כותרת חדשה'), findsOneWidget);
    expect(find.text('כותרת ישנה'), findsNothing);
    expect(reads, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('removing a row ignores its late result', (tester) async {
    final gate = Completer<String?>();
    final resolver = HistoryLocationResolver(
      lookup: (_, _) => gate.future,
      catalogGeneration: () => 0,
    );
    final (history, _, _) = await _mount(
      tester,
      history: [_item()],
      resolver: resolver,
    );
    history.update([]);
    await tester.pump();
    gate.complete(_location);
    await tester.pump();
    expect(find.text('אין היסטוריה'), findsOneWidget);
    expect(find.text(_location), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing the view ignores late lookup failures', (tester) async {
    final gate = Completer<String?>();
    final resolver = HistoryLocationResolver(
      lookup: (_, _) => gate.future,
      catalogGeneration: () => 0,
    );
    await _mount(tester, history: [_item()], resolver: resolver);
    await tester.pumpWidget(const SizedBox.shrink());
    gate.completeError(StateError('database was replaced'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a missing breadcrumb keeps the original searchable row', (
    tester,
  ) async {
    final resolver = HistoryLocationResolver(
      lookup: (_, _) async => null,
      catalogGeneration: () => 0,
    );
    await _mount(tester, history: [_item()], resolver: resolver);
    await tester.pump();
    await tester.enterText(_searchField(), '71');
    await tester.pump();
    expect(
      find.byWidgetPredicate((widget) => widget is Text && widget.data == '71'),
      findsOneWidget,
    );
    expect(tester.widget<EditableText>(_searchField()).controller.text, '71');
    expect(find.text(_title), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
