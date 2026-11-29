import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/tab_commentary_font_size_scope.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/panels/reading_settings_panel.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/settings/tabs/text_settings_tab.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_commentary_font_slider.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';

import '../test_helpers/memory_cache_provider.dart';

enum _Kind { text, textCommentators, pdf, pdfCommentators }

TextBookLoaded _loaded(
  TextBook book, {
  bool pageShape = false,
  double? commentarySize,
}) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: const ['שורה א', 'שורה ב'],
  fontSize: 20,
  showSplitView: false,
  showPageShapeView: pageShape,
  commentatorsFontSize: commentarySize,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: const [],
  visibleIndices: const [0],
  searchText: '',
);

class _BookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _BookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _SettingsBloc()
    : super(
        SettingsState.initial().copyWith(
          commentatorsFontSize: 22,
          enablePerBookSettings: false,
        ),
      ) {
    on<SettingsEvent>((event, emit) {
      events.add(event);
      if (event is UpdateCommentatorsFontSize) {
        emit(state.copyWith(commentatorsFontSize: event.commentatorsFontSize));
      }
    });
  }

  final events = <SettingsEvent>[];

  void push(SettingsState state) => emit(state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TabsBloc extends Bloc<TabsEvent, TabsState> implements TabsBloc {
  _TabsBloc() : super(TabsState(tabs: const [], currentTabIndex: 0)) {
    on<TabsEvent>((event, emit) {});
  }

  void push(TabsState state) => emit(state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repository extends TextBookRepository {
  _Repository() : super(fileSystem: FileSystemData.instance);

  @override
  Future<String> getBookContent(TextBook book) async => 'שורה א\nשורה ב';

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => const [];

  @override
  Future<List<String>> getAvailableCommentators(TextBook book) async =>
      const [];
}

Future<T> _finish<T>(
  WidgetTester tester,
  Future<T> Function() action,
) async {
  final done = Completer<void>();
  late T result;
  Object? error;
  StackTrace? stack;
  Future<T>.sync(action).then(
    (value) {
      result = value;
      done.complete();
    },
    onError: (Object caught, StackTrace trace) {
      error = caught;
      stack = trace;
      done.complete();
    },
  );
  for (var attempt = 0; !done.isCompleted && attempt < 500; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await tester.pump(Duration.zero);
  }
  expect(done.isCompleted, isTrue, reason: 'The font fixture must finish I/O.');
  if (error != null) Error.throwWithStackTrace(error!, stack!);
  return result;
}

class _Harness {
  _Harness(this.tester);

  final WidgetTester tester;
  final settings = _SettingsBloc();
  final tabs = _TabsBloc();
  final _ownedTabs = <OpenedTab>{};
  final _books = <TextBookBloc>[];

  TextBookTab text({
    bool pageShape = false,
    double? commentarySize,
    bool realBloc = false,
  }) {
    final book = TextBook(title: 'אותו ספר');
    final state = _loaded(
      book,
      pageShape: pageShape,
      commentarySize: commentarySize,
    );
    final TextBookBloc bloc = realBloc
        ? (TextBookBloc(
            repository: _Repository(),
            initialState: TextBookInitial.named(book, 0, false, const []),
          )..emit(state))
        : _BookBloc(state);
    _books.add(bloc);
    final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
    _ownedTabs.add(tab);
    return tab;
  }

  PdfBookTab pdf() {
    final tab = PdfBookTab(
      book: PdfBook(title: 'אותו ספר', path: '/fixture/same.pdf'),
      pageNumber: 1,
    );
    _ownedTabs.add(tab);
    return tab;
  }

  OpenedTab make(_Kind kind) {
    switch (kind) {
      case _Kind.text:
        return text();
      case _Kind.pdf:
        return pdf();
      case _Kind.textCommentators:
        final source = text();
        final bloc = _BookBloc(_loaded(source.book));
        _books.add(bloc);
        final tab = CommentatorsTab(sourceTab: source, blocOverride: bloc);
        _ownedTabs.add(tab);
        return tab;
      case _Kind.pdfCommentators:
        final tab = PdfCommentatorsTab(sourceTab: pdf());
        _ownedTabs.add(tab);
        return tab;
    }
  }

  CombinedTab combine(OpenedTab right, OpenedTab left) {
    final tab = CombinedTab(rightTab: right, leftTab: left);
    _ownedTabs
      ..remove(right)
      ..remove(left)
      ..add(tab);
    return tab;
  }

  Future<void> mount(Widget child) async {
    await tester.binding.setSurfaceSize(const Size(1400, 2600));
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<TabsBloc>.value(value: tabs),
        ],
        child: MaterialApp(home: Scaffold(body: child)),
      ),
    );
    await tester.pump();
  }

  Future<void> panel(OpenedTab tab, {OpenedTab? activePane}) async {
    tabs.push(
      TabsState(
        tabs: [tab],
        currentTabIndex: 0,
        rawActivePane: activePane ?? tab,
      ),
    );
    await mount(const ReadingSettingsPanel());
  }

  Future<void> show(OpenedTab tab) async {
    tabs.push(TabsState(tabs: [tab], currentTabIndex: 0));
    await tester.pump();
    await tester.pump();
  }

  Finder get slider => find.byWidgetPredicate(
    (widget) => widget is Slider && widget.min == 10 && widget.max == 40,
  );

  double get value => tester.widget<Slider>(slider).value;

  Future<void> choose(double value) async {
    tester.widget<Slider>(slider).onChanged!(value);
    await tester.pump();
    await tester.pump();
  }

  Future<void> close() async {
    try {
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      try {
        await _finish(
          tester,
          () => Future.wait([
            for (final book in _books) book.close(),
            settings.close(),
            tabs.close(),
            PerBookSettings.settle(),
          ]),
        );
      } finally {
        for (final tab in _ownedTabs) {
          tab.dispose();
        }
        await tester.binding.setSurfaceSize(null);
      }
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    root = await Directory.systemTemp.createTemp('tab_commentary_fonts_');
    AppPaths.debugOverrideDataRootPath(root.path);
    await PageShapeSettingsManager.saveCommentaryFontSize(16);
  });

  tearDown(() async {
    try {
      await PerBookSettings.settle();
    } finally {
      AppPaths.debugOverrideDataRootPath(null);
      await root.delete(recursive: true);
    }
  });

  void fontTest(
    String name,
    Future<void> Function(WidgetTester, _Harness) body,
  ) {
    testWidgets(name, (tester) async {
      final harness = _Harness(tester);
      try {
        await body(tester, harness);
      } finally {
        await harness.close();
      }
    });
  }

  for (final kind in _Kind.values) {
    fontTest('the panel changes only its $kind tab, even for the same book', (
      tester,
      harness,
    ) async {
      final first = harness.make(kind);
      final second = harness.make(kind);
      await harness.panel(first);
      final element = tester.element(find.byType(TextSettingsTab));
      expect(harness.value, 22);

      await harness.choose(28);
      expect(first.commentaryFontSizes.regular, 28);
      expect(second.commentaryFontSizes.regular, isNull);
      expect(harness.settings.state.commentatorsFontSize, 22);
      expect(harness.settings.events, isEmpty);

      await harness.show(second);
      expect(harness.value, 22);
      expect(tester.element(find.byType(TextSettingsTab)), same(element));
      await harness.choose(18);
      expect(second.commentaryFontSizes.regular, 18);

      await harness.show(first);
      expect(harness.value, 28);
      expect(harness.settings.events, isEmpty);
      if (first is CommentatorsTab) {
        expect(first.sourceTab.commentaryFontSizes.regular, isNull);
      }
      if (first is PdfCommentatorsTab) {
        expect(first.sourceTab.commentaryFontSizes.regular, isNull);
      }
      expect(tester.takeException(), isNull);
    });
  }

  fontTest('combined view changes the active leaf and keeps its sibling', (
    tester,
    harness,
  ) async {
    final right = harness.text();
    final left = harness.pdf();
    final combined = harness.combine(right, left);
    await harness.panel(combined, activePane: left);
    await harness.choose(30);
    expect(left.commentaryFontSizes.regular, 30);
    expect(right.commentaryFontSizes.regular, isNull);
    expect(combined.commentaryFontSizes.regular, isNull);

    harness.tabs.push(
      harness.tabs.state.copyWith(activePane: ActivePaneUpdate.set(right)),
    );
    await tester.pump();
    await tester.pump();
    expect(harness.value, 22);
    await harness.choose(18);
    expect(right.commentaryFontSizes.regular, 18);
    expect(left.commentaryFontSizes.regular, 30);
    expect(harness.settings.events, isEmpty);
  });

  fontTest(
    'an inherited tab follows defaults while its sibling keeps a choice',
    (
      tester,
      harness,
    ) async {
      final first = harness.text();
      final second = harness.text();
      await harness.panel(first);
      await harness.choose(28);
      harness.settings.push(
        harness.settings.state.copyWith(commentatorsFontSize: 24),
      );
      await tester.pump();
      expect(harness.value, 28);
      await harness.show(second);
      expect(harness.value, 24);
      await harness.show(first);
      await harness.choose(24);
      expect(first.commentaryFontSizes.regular, isNull);

      harness.settings.push(
        harness.settings.state.copyWith(commentatorsFontSize: 25),
      );
      await tester.pump();
      expect(harness.value, 25);
      expect(second.commentaryFontSizes.regular, isNull);
    },
  );

  fontTest('the settings screen without a tab still edits the default', (
    tester,
    harness,
  ) async {
    final tab = harness.text();
    await harness.mount(const TextSettingsTab(isDialog: true));
    await harness.choose(26);
    expect(harness.settings.events.whereType<UpdateCommentatorsFontSize>(), [
      const UpdateCommentatorsFontSize(26),
    ]);
    expect(harness.settings.state.commentatorsFontSize, 26);
    expect(tab.commentaryFontSizes.regular, isNull);
  });

  fontTest('page-shape controls follow their owner without leaking listeners', (
    tester,
    harness,
  ) async {
    final first = harness.text(pageShape: true);
    final second = harness.text(pageShape: true);
    first.commentaryFontSizes.setRegular(28, inheritedSize: 22);

    Widget control(OpenedTab tab, String key) => TabCommentaryFontSizeScope(
      sizes: tab.commentaryFontSizes,
      child: PageShapeCommentaryFontSizeSlider(
        key: ValueKey(key),
        title: key,
      ),
    );
    Future<void> paint(OpenedTab firstOwner) => harness.mount(
      Column(
        children: [
          control(firstOwner, 'first'),
          control(first, 'same-owner'),
          control(second, 'other-owner'),
        ],
      ),
    );
    Finder slider(String key) => find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(Slider),
    );
    double value(String key) => tester.widget<Slider>(slider(key)).value;

    await paint(first);
    final element = tester.element(find.byKey(const ValueKey('first')));
    tester.widget<Slider>(slider('first')).onChangeEnd!(20);
    await tester.pump();
    expect(value('first'), 20);
    expect(value('same-owner'), 20);
    expect(value('other-owner'), 16);
    expect(first.commentaryFontSizes.regular, 28);
    expect(PageShapeSettingsManager.getCommentaryFontSize(), 16);

    await _finish(
      tester,
      () => PageShapeSettingsManager.saveCommentaryFontSize(18),
    );
    await tester.pump();
    expect(value('first'), 20);
    expect(value('other-owner'), 18);

    await paint(second);
    expect(tester.element(find.byKey(const ValueKey('first'))), same(element));
    expect(value('first'), 18);
    first.commentaryFontSizes.setPageShape(24, inheritedSize: 18);
    await tester.pump();
    expect(value('first'), 18);
    expect(value('same-owner'), 24);
    expect(value('other-owner'), 18);
    expect(first.commentaryFontSizes.regular, 28);
    expect(harness.settings.events, isEmpty);
  });

  for (final persist in [false, true]) {
    fontTest(
      'tab choice keeps the existing per-book persistence policy: $persist',
      (tester, harness) async {
        harness.settings.push(
          harness.settings.state.copyWith(enablePerBookSettings: persist),
        );
        final first = harness.text(commentarySize: 30, realBloc: true);
        final second = harness.text(commentarySize: 30, realBloc: true);
        await _finish(
          tester,
          () => TextBookPerBookSettings.mutate(
            first.book,
            (_) => TextBookPerBookSettings(
              fontSize: 35,
              commentatorsFontSize: 30,
              lineHeight: 2,
            ),
          ),
        );
        await harness.panel(first);
        expect(harness.value, persist ? 30 : 22);
        await harness.choose(26);
        await _finish(tester, PerBookSettings.settle);
        final saved = (await _finish(
          tester,
          () => TextBookPerBookSettings.load(first.book),
        ))!;
        expect(saved.commentatorsFontSize, persist ? 26 : 30);
        expect(saved.fontSize, 35);
        expect(saved.lineHeight, 2);
        expect(first.commentaryFontSizes.regular, 26);
        expect(second.commentaryFontSizes.regular, isNull);
        expect((second.bloc.state as TextBookLoaded).commentatorsFontSize, 30);
        expect(harness.settings.events, isEmpty);

        if (persist) {
          await harness.choose(22);
          await _finish(tester, PerBookSettings.settle);
          final inherited = (await _finish(
            tester,
            () => TextBookPerBookSettings.load(first.book),
          ))!;
          expect(inherited.commentatorsFontSize, isNull);
          expect(inherited.fontSize, 35);
          expect(first.commentaryFontSizes.regular, isNull);
        }
        await harness.show(second);
        expect(harness.value, persist ? 30 : 22);
      },
    );
  }
}
