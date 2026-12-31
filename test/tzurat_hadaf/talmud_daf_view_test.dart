import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_divine_names.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_actions.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';
import 'package:otzaria/tzurat_hadaf/models/fixed_page_presentation.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';
import 'package:otzaria/widgets/misc/ctrl_wheel_zoom.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'talmud_daf_test_support.dart';

ThemeData _theme(Brightness b) => AppThemeData.light(
  AppThemeData.createColorScheme(
    b == Brightness.dark
        ? AppSeedColors.defaultDark
        : AppSeedColors.defaultLight,
    b,
  ),
  compactMenuMode: false,
);

void main() {
  setUpAll(() async => Settings.init(cacheProvider: _MemoryCacheProvider()));
  late FakeDafSource source;
  late List<TalmudDafRef> changes;

  setUp(() {
    source = FakeDafSource({
      'ברכות': ['ב-א', 'ב-ב', 'ג-א', 'ג-ב', 'ד-א', 'ד-ב'],
    });
    changes = [];
  });

  Widget app({
    Brightness brightness = Brightness.light,
    TalmudDafSourceOpener? open,
    String tract = 'ברכות',
    void Function(bool zoomIn)? onHostZoom,
    DafReaderCommands? commands,
    Future<bool> Function(DafPrintJob)? onPrint,
    bool reducedMotion = false,
    TextDisplayProfile? textProfile,
    DafDivineNamesRepository? divineNames,
    DafSegmentTap? onSegmentTap,
    ValueChanged<List<DafTextSource>>? onTextSources,
    bool requireCoveredSources = false,
    int prefetchRadius = 1,
    String? settingsKey,
    String initialStem = 'ב-ב',
  }) => MaterialApp(
    theme: _theme(brightness),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
      child: child!,
    ),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: _hostZoom(
          onHostZoom,
          TalmudDafView.withBloc(
            createBloc: () => TalmudDafBloc(
              tract: tract,
              initialStem: initialStem,
              openSource: open ?? () async => source,
              loadFonts: () async => fakeFonts,
            ),
            prefetchRadius: prefetchRadius,
            commands: commands,
            textProfile: textProfile,
            divineNames: divineNames,
            onPrint: onPrint,
            onSegmentTap: onSegmentTap,
            onTextSources: onTextSources,
            requireCoveredSources: requireCoveredSources,
            settingsKey: settingsKey,
            onPageChanged: changes.add,
          ),
        ),
      ),
    ),
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  TalmudDafPagerState pager(WidgetTester tester) =>
      tester.state<TalmudDafPagerState>(find.byType(TalmudDafPager));

  Finder currentDafPageView(WidgetTester tester) {
    final cache = pager(tester).cache;
    final current = cache.peek(cache.current);
    return find.byWidgetPredicate(
      (widget) => widget is DafPageView && identical(widget.page, current),
    );
  }

  String shownStem(WidgetTester tester) =>
      tester.widget<DafPageView>(currentDafPageView(tester)).page.page.page;

  testWidgets('a text profile change redraws the page in that profile', (
    tester,
  ) async {
    source = _VocalizedSource();
    String shownText() => tester
        .widget<DafPageView>(currentDafPageView(tester))
        .page
        .page
        .elements
        .first
        .runs
        .single
        .text;

    await tester.pumpWidget(
      app(
        textProfile: const TextDisplayProfile(holyName: HolyNameDisplay.asIs),
      ),
    );
    await settle(tester);
    expect(shownText(), 'יְהוָה אֱלֹהִים');
    final before = pager(tester).cache;
    final selection = pager(tester).selection;

    await tester.pumpWidget(
      app(textProfile: const TextDisplayProfile(nikud: MarkVisibility.hide)),
    );
    await settle(tester);
    expect(shownText(), 'יקוק אלהים');
    expect(pager(tester).cache, isNot(same(before)));
    expect(pager(tester).cache.current, before.current);
    expect(pager(tester).selection, isNot(same(selection)));
    final index = pager(tester).selection.indexOf(pager(tester).cache.current);
    expect(index?.fragments[0]?.text, 'יקוק אלהים');

    await tester.pumpWidget(app());
    await settle(tester);
    expect(shownText(), 'יְהוָה אֱלֹהִים');
  });

  testWidgets('a profile swap disposes the old cache, pages and selection', (
    tester,
  ) async {
    source = _VocalizedSource();
    await tester.pumpWidget(app());
    await settle(tester);
    final oldCache = pager(tester).cache;
    final oldSelection = pager(tester).selection;
    expect(oldCache.preparedCount, greaterThan(0));

    await tester.pumpWidget(
      app(textProfile: const TextDisplayProfile(nikud: MarkVisibility.hide)),
    );
    await settle(tester);
    expect(pager(tester).cache, isNot(same(oldCache)));
    expect(oldCache.preparedCount, 0);
    expect(
      () => ChangeNotifier.debugAssertNotDisposed(oldSelection),
      throwsFlutterError,
    );
    expect(tester.takeException(), isNull);

    final cache = pager(tester).cache;
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    expect(cache.preparedCount, 0);
  });

  testWidgets('navigating a spread during a profile swap shows no error', (
    tester,
  ) async {
    source = _VocalizedSource();
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    await tester.pumpWidget(app(commands: commands));
    await settle(tester);
    commands.setLayout(DafBookLayout.cover);
    await settle(tester);

    await tester.pumpWidget(
      app(
        commands: commands,
        textProfile: const TextDisplayProfile(nikud: MarkVisibility.hide),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpWidget(
      app(
        commands: commands,
        textProfile: const TextDisplayProfile(
          nikud: MarkVisibility.hide,
          holyName: HolyNameDisplay.daletDalet,
        ),
      ),
    );
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(tester.takeException(), isNull);
    expect(find.byType(OtzariaErrorState), findsNothing);
    final cache = pager(tester).cache;
    expect(
      cache.peek(cache.current)?.page.elements.first.runs.single.text,
      'ידוד אלהים',
    );
  });

  testWidgets('reports nikud on the visible pages to the toolbar', (
    tester,
  ) async {
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    await tester.pumpWidget(app(commands: commands));
    await settle(tester);
    expect(commands.visibleNikud, isFalse);

    source = _VocalizedSource();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app(commands: commands));
    await settle(tester);
    expect(commands.visibleNikud, isTrue);
  });

  testWidgets('copy leaves no word joiner of a substituted name', (
    tester,
  ) async {
    const line = 'אָמַר שַׁדַּי אָמַר';
    source = _VocalizedSource(withSource: true, line: line);
    final names = DafDivineNamesRepository(
      spans: (_) async =>
          (DivineNameSpansBuilder()..add(0, 6, 13, DivineNameKind.shaddai))
              .build(),
      lines: (_, lines) async => {for (final l in lines) l: line},
    );
    await tester.pumpWidget(
      app(
        textProfile: const TextDisplayProfile(
          divineNames: DivineNamesDisplay.substitute,
        ),
        divineNames: names,
      ),
    );
    await settle(tester);
    final page = tester.widget<DafPageView>(currentDafPageView(tester)).page;
    final shown = page.page.elements.first.text;
    expect(shown, contains(kDivineNameWordJoiner));
    final box = tester.renderObject<RenderDafPage>(currentDafPageView(tester));
    Offset point(int offset) {
      final end = DafTextIndex.boundary(shown, offset + 1, after: true);
      final r = page.boxesForRange(0, offset, end).first;
      return box.localToGlobal(page.fromPage(r.center, box.size));
    }

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.down(point(0));
    await tester.pump();
    await gesture.moveTo(point(shown.lastIndexOf('מ')));
    await tester.pump();
    await gesture.up();
    await settle(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(copied, 'אָמַר שַׁ-דַּי אָמַ');
  });

  testWidgets('copy of a hidden standalone dash has one space', (
    tester,
  ) async {
    const line = 'אָמַר – רָבָא אָמַר';
    source = _VocalizedSource(withSource: true, line: line);
    await tester.pumpWidget(
      app(
        textProfile: const TextDisplayProfile(
          punctuation: MarkVisibility.hide,
        ),
      ),
    );
    await settle(tester);
    final page = tester.widget<DafPageView>(currentDafPageView(tester)).page;
    final shown = page.page.elements.first.text;
    expect(shown, contains(kDivineNameWordJoiner));
    final box = tester.renderObject<RenderDafPage>(currentDafPageView(tester));
    Offset point(int offset) {
      final end = DafTextIndex.boundary(shown, offset + 1, after: true);
      final r = page.boxesForRange(0, offset, end).first;
      return box.localToGlobal(page.fromPage(r.center, box.size));
    }

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.down(point(0));
    await tester.pump();
    await gesture.moveTo(point(shown.lastIndexOf('מ')));
    await tester.pump();
    await gesture.up();
    await settle(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(copied, 'אָמַר רָבָא אָמַ');
  });

  testWidgets('a profile change the page does not use keeps the cache', (
    tester,
  ) async {
    source = _VocalizedSource();
    await tester.pumpWidget(
      app(textProfile: const TextDisplayProfile(nikud: MarkVisibility.hide)),
    );
    await settle(tester);
    final cache = pager(tester).cache;
    await tester.pumpWidget(
      app(
        textProfile: const TextDisplayProfile(
          nikud: MarkVisibility.hide,
          anchorMarkers: MarkVisibility.hide,
        ),
      ),
    );
    await settle(tester);
    expect(pager(tester).cache, same(cache));
  });

  testWidgets('a far jump during a profile swap keeps the old pages shown', (
    tester,
  ) async {
    source = _VocalizedSource(withSource: true);
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    final spans = Completer<DivineNameSpans>();
    final names = DafDivineNamesRepository(
      spans: (_) => spans.future,
      lines: (_, lines) async => {for (final l in lines) l: _vocalizedLine},
    );
    await tester.pumpWidget(
      app(
        commands: commands,
        textProfile: const TextDisplayProfile(nikud: MarkVisibility.hide),
        divineNames: names,
      ),
    );
    await settle(tester);
    final old = pager(tester).cache;

    await tester.pumpWidget(
      app(
        commands: commands,
        textProfile: const TextDisplayProfile(
          nikud: MarkVisibility.hide,
          divineNames: DivineNamesDisplay.substitute,
        ),
        divineNames: names,
      ),
    );
    await settle(tester);
    commands.lastPage();
    await settle(tester);
    expect(pager(tester).cache, same(old));
    expect(find.byType(LoadingIndicator), findsNothing);
    expect(tester.takeException(), isNull);

    spans.complete(_elohimSpans());
    await settle(tester);
    final cache = pager(tester).cache;
    expect(cache, isNot(same(old)));
    expect(
      cache.peek(cache.current)?.page.elements.first.runs.single.text,
      'יקוק אלקים',
    );
  });

  testWidgets('a swap keeps the selection only where offsets are kept', (
    tester,
  ) async {
    source = _VocalizedSource();
    Future<void> show(TextDisplayProfile profile) async {
      await tester.pumpWidget(app(textProfile: profile));
      await settle(tester);
    }

    await show(const TextDisplayProfile(holyName: HolyNameDisplay.asIs));
    final current = pager(tester).cache.current;
    pager(tester).selection
      ..begin(current, 0, 0)
      ..extend(current, 0, 6);
    expect(await pager(tester).selection.selectedText(), 'יְהוָה');

    await show(const TextDisplayProfile());
    expect(pager(tester).selection.hasSelection, isTrue);
    expect(await pager(tester).selection.selectedText(), 'יְקוָק');

    await show(const TextDisplayProfile(nikud: MarkVisibility.hide));
    expect(pager(tester).selection.hasSelection, isFalse);
  });

  testWidgets('a swap keeps a whole-page selection whole', (tester) async {
    source = _VocalizedSource();
    await tester.pumpWidget(
      app(
        textProfile: const TextDisplayProfile(holyName: HolyNameDisplay.asIs),
      ),
    );
    await settle(tester);
    final current = pager(tester).cache.current;
    pager(tester).selection.selectPage(current);
    await tester.pumpWidget(app(textProfile: const TextDisplayProfile()));
    await settle(tester);
    expect(pager(tester).selection.selectedPage, current);
  });

  test('the toolbar keeps the nikud button once a visible page had nikud', () {
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    commands.reportVisibleNikud(true);
    commands.reportVisibleNikud(false);
    expect(commands.visibleNikud, isTrue);
  });

  testWidgets('substitutes other divine names from the source lines', (
    tester,
  ) async {
    source = _VocalizedSource(withSource: true);
    final names = DafDivineNamesRepository(
      spans: (_) async => _elohimSpans(),
      lines: (_, lines) async => {for (final l in lines) l: _vocalizedLine},
    );
    await tester.pumpWidget(
      app(
        textProfile: const TextDisplayProfile(
          divineNames: DivineNamesDisplay.substitute,
        ),
        divineNames: names,
      ),
    );
    await settle(tester);
    final page = pager(tester).cache.peek(pager(tester).cache.current)!;
    expect(page.page.elements.first.runs.single.text, 'יְקוָק אֱלֹקִים');
  });

  testWidgets('clearing the divine-name store refreshes the shown pages', (
    tester,
  ) async {
    source = _VocalizedSource(withSource: true);
    var failing = true;
    final names = DafDivineNamesRepository(
      spans: (_) async {
        if (failing) throw StateError('db closed');
        return _elohimSpans();
      },
      lines: (_, lines) async => {for (final l in lines) l: _vocalizedLine},
    );
    await tester.pumpWidget(
      app(
        textProfile: const TextDisplayProfile(
          divineNames: DivineNamesDisplay.substitute,
        ),
        divineNames: names,
      ),
    );
    await settle(tester);
    String shown() =>
        pager(tester).cache
            .peek(pager(tester).cache.current)!
            .page
            .elements
            .first
            .runs
            .single
            .text;
    expect(shown(), 'יְקוָק אֱלֹהִים');
    failing = false;
    DivineNamesRepository.instance.clear();
    await settle(tester);
    expect(shown(), 'יְקוָק אֱלֹקִים');
  });

  testWidgets('closing the reader cancels divine-name loading', (
    tester,
  ) async {
    source = _VocalizedSource(withSource: true);
    final spans = Completer<DivineNameSpans>();
    var lineLoads = 0;
    final names = DafDivineNamesRepository(
      spans: (_) => spans.future,
      lines: (_, lines) async {
        lineLoads++;
        return {for (final l in lines) l: _vocalizedLine};
      },
    );
    await tester.pumpWidget(
      app(
        textProfile: const TextDisplayProfile(
          divineNames: DivineNamesDisplay.substitute,
        ),
        divineNames: names,
      ),
    );
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pumpWidget(const SizedBox());
    spans.complete(_elohimSpans());
    await settle(tester);
    expect(lineLoads, 0);
    expect(tester.takeException(), isNull);
  });

  for (final layout in [DafBookLayout.single, DafBookLayout.cover]) {
    testWidgets('rapid navigation settles once in ${layout.name}', (
      tester,
    ) async {
      source = FakeDafSource({
        'ברכות': [
          for (var daf = 2; daf <= 30; daf++)
            for (final bet in [false, true])
              TalmudDafPosition(daf, isAmudBet: bet).stem,
        ],
      });
      final commands = DafReaderCommands();
      addTearDown(commands.dispose);
      await tester.pumpWidget(app(commands: commands));
      await settle(tester);
      commands.setLayout(layout);
      await settle(tester);
      changes.clear();
      var scrollChanges = 0;
      if (layout == DafBookLayout.single) {
        tester
            .widget<DafContinuousView>(find.byType(DafContinuousView))
            .controller
            .addListener(() => scrollChanges++);
      }
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      }
      final expected = layout == DafBookLayout.single ? 'ח-ב' : 'ג-ב';
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(shownStem(tester), expected);
      if (layout == DafBookLayout.single) {
        expect(
          scrollChanges,
          lessThanOrEqualTo(1),
          reason: 'one scroll for the final target per frame',
        );
      }
      final settledChanges = changes.length;
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(shownStem(tester), expected);
      expect(
        changes.length,
        settledChanges,
        reason: 'no old turns replay after input ends',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    });
  }

  testWidgets('a print request for lines passes its failure to the caller', (
    tester,
  ) async {
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    final jobs = <DafPrintJob>[];
    await tester.pumpWidget(
      app(
        commands: commands,
        onPrint: (job) async {
          jobs.add(job);
          throw RangeError.range(job.lines!.$1, 0, 9);
        },
      ),
    );
    await settle(tester);
    await expectLater(commands.printLines(40, null), throwsRangeError);
    expect(jobs.single.lines, (40, null));
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('layout switch during burst keeps latest target', (tester) async {
    source = FakeDafSource({
      'ברכות': [
        for (var daf = 2; daf <= 30; daf++)
          for (final bet in [false, true])
            TalmudDafPosition(daf, isAmudBet: bet).stem,
      ],
    });
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    await tester.pumpWidget(app(commands: commands));
    await settle(tester);
    commands.setLayout(DafBookLayout.cover);
    await settle(tester);
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    }
    commands.setLayout(DafBookLayout.single);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(shownStem(tester), 'ג-ב');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await settle(tester);
    expect(shownStem(tester), 'ד-א');
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(shownStem(tester), 'ד-א');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('mixed page sizes stop moving after one scroll', (tester) async {
    source = _MixedSizeSource();
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    await tester.pumpWidget(app(commands: commands));
    await settle(tester);
    for (var i = 0; i < 5; i++) {
      commands.zoomOut();
      await settle(tester);
    }
    final scroll = pager(tester).continuousController;
    scroll.jumpToPage(18);
    await settle(tester);
    scroll.scrollBy(150);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    final offsets = <double>[];
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      offsets.add(scroll.offset);
    }
    expect(
      offsets.toSet().length,
      1,
      reason: 'no geometry feedback while idle: $offsets',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('host navigation commands move the actual rendered pages', (
    tester,
  ) async {
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    await tester.pumpWidget(app(commands: commands));
    await settle(tester);
    commands.lastPage();
    await settle(tester);
    expect(shownStem(tester), 'ד-ב');
    commands.firstPage();
    await settle(tester);
    expect(shownStem(tester), 'ב-א');
    commands.nextPage();
    await settle(tester);
    expect(shownStem(tester), 'ב-ב');
    commands.previousPage();
    await settle(tester);
    expect(shownStem(tester), 'ב-א');
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('daf steps move two pages and stop at the edges', (
    tester,
  ) async {
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    await tester.pumpWidget(app(commands: commands));
    await settle(tester);
    expect(commands.hasDafPages, isTrue);
    expect(shownStem(tester), 'ב-ב');
    commands.nextDaf();
    await settle(tester);
    expect(shownStem(tester), 'ג-ב');
    commands.nextDaf();
    await settle(tester);
    commands.nextDaf();
    await settle(tester);
    expect(shownStem(tester), 'ד-ב');
    commands.previousDaf();
    await settle(tester);
    expect(shownStem(tester), 'ג-ב');
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('in an edition without daf pages a daf step is one page', (
    tester,
  ) async {
    source = FakeDafSource({
      'ברכות': ['1', '2', '3'],
    });
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    await tester.pumpWidget(app(commands: commands, initialStem: '1'));
    await settle(tester);
    expect(commands.hasDafPages, isFalse);
    expect(shownStem(tester), '1');
    commands.nextDaf();
    await settle(tester);
    expect(shownStem(tester), '2');
    commands.previousDaf();
    await settle(tester);
    expect(shownStem(tester), '1');
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets(
    'in book view a daf step in an edition without daf pages turns the spread',
    (tester) async {
      // issue #8632: בחומש (מקראות גדולות) העמודים ממוספרים אחד-אחד. בתצוגת
      // ספר "הדף הבא" זז עמוד אחד, שלפעמים נמצא באותה כפולה, והמסך לא זז.
      source = FakeDafSource({
        'ברכות': ['1', '2', '3', '4', '5', '6', '7', '8'],
      });
      final commands = DafReaderCommands();
      addTearDown(commands.dispose);
      await tester.pumpWidget(app(commands: commands, initialStem: '1'));
      await settle(tester);
      Set<String> shown() => {
        for (final view in tester.widgetList<DafPageView>(
          find.byType(DafPageView),
        ))
          view.page.page.page,
      };
      Future<void> turned() async {
        await settle(tester);
        await tester.pump(const Duration(seconds: 2));
        await settle(tester);
      }

      // כפולות עם שער: {1}, {2,3}, {4,5}... (#8577 מסיר את "כפולות מהעמוד
      // הראשון", ולכן הבדיקה לא נשענת עליו).
      commands.setLayout(DafBookLayout.cover);
      await turned();
      expect(shown(), {'1'});
      commands.nextDaf();
      await turned();
      expect(shown(), {'2', '3'});
      commands.nextDaf();
      await turned();
      expect(shown(), {'4', '5'});
      commands.previousDaf();
      await turned();
      expect(shown(), {'2', '3'});
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    },
  );

  testWidgets('continuous page budget follows the prepared pages memory', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await settle(tester);
    final state = pager(tester);
    final cache = state.cache;
    expect(cache.preparedCount, greaterThan(0));
    final perPage = cache.estimatedBytes ~/ cache.preparedCount;
    // עמודי הבדיקה קטנים: 32 מהם נכנסים בתקציב, ולכן התקציב מגיע לתקרה.
    expect(
      32 * perPage,
      lessThanOrEqualTo(TalmudDafPagerState.continuousBytesBudget),
    );
    expect(state.continuousBudget, 32);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets(
    'a click without drag reports its sources and whether it hit a mark',
    (
      tester,
    ) async {
      source = _MarkedSource();
      final taps = <String>[];
      await tester.pumpWidget(
        app(
          onSegmentTap: (sources, {required isMark}) =>
              taps.add('${sources.map((s) => s.ref).join(',')} mark=$isMark'),
          onTextSources: (_) => taps.add('sources'),
        ),
      );
      await settle(tester);
      final view = currentDafPageView(tester);
      final page = tester.widget<DafPageView>(view).page;
      final box = tester.renderObject<RenderBox>(view);
      Offset point(int offset) => box.localToGlobal(
        page.fromPage(
          page.boxesForRange(0, offset, offset + 1).first.center,
          box.size,
        ),
      );
      final mark = page.page.elements[0].text.indexOf('*');
      for (final offset in [1, mark]) {
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.down(point(offset));
        await tester.pump();
        await gesture.up();
        await settle(tester);
      }
      // מקורות הבחירה המושהים לא מגיעים אחרי הלחיצה ודורסים אותה.
      expect(taps, ['ברכות ב: mark=false', 'ברכות ב: mark=true']);
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(point(0));
      await tester.pump();
      await gesture.moveTo(point(mark - 1));
      await tester.pump();
      await gesture.up();
      await settle(tester);
      expect(taps, [
        'ברכות ב: mark=false',
        'ברכות ב: mark=true',
        'sources',
      ], reason: 'a drag is a selection, not a tap');
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    },
  );

  testWidgets(
    'library reader never returns a raw source when coverage is missing',
    (tester) async {
      source = _MarkedSource();
      final taps = <(List<DafTextSource>, bool)>[];
      final scopes = <List<DafTextSource>>[];
      await tester.pumpWidget(
        app(
          requireCoveredSources: true,
          onSegmentTap: (sources, {required isMark}) =>
              taps.add((sources, isMark)),
          onTextSources: scopes.add,
        ),
      );
      await settle(tester);
      final view = currentDafPageView(tester);
      final page = tester.widget<DafPageView>(view).page;
      final box = tester.renderObject<RenderBox>(view);
      Offset point(int offset) => box.localToGlobal(
        page.fromPage(
          page.boxesForRange(0, offset, offset + 1).first.center,
          box.size,
        ),
      );
      final mark = page.page.elements[0].text.indexOf('*');
      for (final offset in [1, mark]) {
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.down(point(offset));
        await tester.pump();
        await gesture.up();
        await settle(tester);
      }
      expect(taps, hasLength(2));
      expect(taps.every((t) => t.$1.isEmpty), isTrue);
      expect(taps.map((t) => t.$2), [false, true]);
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(point(0));
      await tester.pump();
      await gesture.moveTo(point(mark - 1));
      await tester.pump();
      await gesture.up();
      await settle(tester);
      expect(scopes.single, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    },
  );

  // שורות גמרא מברכות ב. כפי שהן ב-test/fixtures של החבילה; לסימן (`mk`) אין `src`.
  test('a mark takes the source of the gemara run it marks', () {
    final data = pageJson('ברכות', 'ב-א');
    final line = (data['els'] as List).single as Map<String, Object?>;
    data['srcs'] = [
      for (final i in [0, 1, 2, 3])
        {'ref': 'ברכות ב., $i', 'title': 'ברכות', 'lineIndex': i},
    ];
    Map<String, Object?> element(double top, List<Object> runs) => {
      ...line,
      't': top,
      'runs': runs,
    };
    data['els'] = [
      element(24, [
        [
          'ב',
          ['mk'],
        ],
        [
          'עד חצות רבן גמליאל ',
          <String>[],
          [0, 0],
        ],
        [
          'ג',
          ['mk'],
        ],
        [
          'אומר עד שיעלה',
          <String>[],
          [0, 4],
        ],
      ]),
      element(43, [
        [
          'דכתיב ',
          <String>[],
          [1, 0],
        ],
        [
          'א',
          ['mk'],
        ],
        [
          'בשכבך ובקומך והכי קתני זמן',
          <String>[],
          [2, 0],
        ],
      ]),
      element(65, [
        [
          'קמשמע לן דכפרה לא מעכבא כדתניא ',
          <String>[],
          [3, 0],
        ],
        [
          'זג',
          ['mk'],
        ],
        ['ובא', <String>[]],
      ]),
      element(80, [
        [
          'ו',
          ['mk'],
        ],
        ['מברך שתים לפניה', <String>[]],
      ]),
    ];
    final page = DafPage.fromJson(data);
    String? at(int element, int run) => dafMarkSegmentSource(
      page,
      DafHit(
        element: element,
        run: run,
        offset: page.elements[element].runs
            .take(run)
            .fold(0, (sum, r) => sum + r.text.length),
        runOffset: 0,
        isMark: true,
        runText: page.elements[element].runs[run].text,
      ),
    )?.ref;
    expect(at(0, 0), 'ברכות ב., 0');
    expect(at(0, 2), 'ברכות ב., 0');
    expect(at(1, 1), 'ברכות ב., 2', reason: 'the word after the mark');
    expect(at(2, 1), 'ברכות ב., 3', reason: 'a combined mark, no source after');
    expect(at(3, 0), isNull, reason: 'no source: nothing to open');
  });

  testWidgets(
    'closing during a pending zoom save writes it once and leaks nothing',
    (
      tester,
    ) async {
      final commands = DafReaderCommands();
      addTearDown(commands.dispose);
      await tester.pumpWidget(
        app(commands: commands, settingsKey: 'zoom-close'),
      );
      await settle(tester);
      commands.zoomIn();
      await tester.pump();
      final zoomed = pager(tester).transformationController.value
          .getMaxScaleOnAxis();
      await tester.pumpWidget(const SizedBox());
      expect(
        double.parse(Settings.getValue<String>('key-daf-zoom-zoom-close')!),
        closeTo(zoomed, 0.001),
      );
      commands
        ..zoomIn()
        ..nextDaf()
        ..fitHeight();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(
        double.parse(Settings.getValue<String>('key-daf-zoom-zoom-close')!),
        closeTo(zoomed, 0.001),
      );
    },
  );

  testWidgets('pages far behind are freed while reading on', (tester) async {
    source = FakeDafSource({
      'ברכות': [
        for (var daf = 2; daf <= 30; daf++)
          for (final bet in [false, true])
            TalmudDafPosition(daf, isAmudBet: bet).stem,
      ],
    });
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    await tester.pumpWidget(app(commands: commands));
    await settle(tester);
    final cache = pager(tester).cache;
    expect(cache.peek(1), isNotNull);
    for (var i = 0; i < 20; i++) {
      commands.nextDaf();
      await settle(tester);
    }
    expect(cache.peek(1), isNull);
    expect(cache.peek(0), isNull);
    expect(
      cache.preparedCount,
      lessThanOrEqualTo(pager(tester).continuousBudget + 2),
    );
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('a wide prefetch radius keeps a usable page budget', (
    tester,
  ) async {
    await tester.pumpWidget(app(prefetchRadius: 16));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(pager(tester).continuousBudget, 35);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('a volume starting on the right opens and turns by spreads', (
    tester,
  ) async {
    final tract = jsonEncode(['edition', 'תמיד']);
    for (final (side, first, second) in [
      (DafFirstSide.right, ['כה-ב', 'כו-א'], ['כו-ב', 'כז-א']),
      (DafFirstSide.left, ['כה-ב'], ['כו-א', 'כו-ב']),
    ]) {
      source = _SidedSource({
        tract: ['כה-ב', 'כו-א', 'כו-ב', 'כז-א'],
      }, side);
      final commands = DafReaderCommands();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        app(
          tract: tract,
          initialStem: 'כה-ב',
          commands: commands,
          reducedMotion: true,
        ),
      );
      await settle(tester);
      commands.setLayout(DafBookLayout.cover);
      await settle(tester);
      List<String> shown() => [
        for (final view in tester.widgetList<DafPageView>(
          find.byType(DafPageView),
        ))
          view.page.page.page,
      ];
      expect(shown(), first, reason: side.name);
      expect(
        tester
            .widget<DafSelectablePage>(find.byType(DafSelectablePage).first)
            .semanticsLabel,
        'תמיד, דף כה עמוד ב',
      );
      commands.nextPage();
      await settle(tester);
      expect(shown(), second, reason: side.name);
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
      commands.dispose();
    }
  });

  // #8608: בתצוגת ספר העמוד הראשון לבדו, והמשבצת שלידו ריקה. ההנפשה מכסה את
  // הקורא בתמונה של המצב הקודם; כשהמשבצת שקופה בתמונה, העמוד החדש נראה דרכה
  // לפני שהדף מתהפך.
  testWidgets(
    'the page-turn snapshot of the first page hides the next spread',
    (
      tester,
    ) async {
      final commands = DafReaderCommands();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app(initialStem: 'ב-א', commands: commands));
      await settle(tester);
      commands.setLayout(DafBookLayout.cover);
      await settle(tester);
      expect(
        [
          for (final view in tester.widgetList<DafPageView>(
            find.byType(DafPageView),
          ))
            view.page.page.page,
        ],
        ['ב-א'],
      );
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find
            .descendant(
              of: find.byType(DafBookTurn),
              matching: find.byType(RepaintBoundary),
            )
            .first,
      );
      final transparent = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final bytes = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        image.dispose();
        var count = 0;
        for (var i = 3; i < bytes!.lengthInBytes; i += 4) {
          if (bytes.getUint8(i) < 255) count++;
        }
        return count;
      });
      expect(
        transparent,
        0,
        reason: 'an empty slot in the snapshot shows the live next spread',
      );
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
      commands.dispose();
    },
  );

  testWidgets('a narrow window keeps the saved manual zoom', (tester) async {
    await Settings.setValue<String>('key-daf-layout-narrow-zoom', 'cover');
    await Settings.setValue<String>('key-daf-zoom-narrow-zoom', '1.500');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(settingsKey: 'narrow-zoom'));
    await settle(tester);
    expect(
      pager(tester).transformationController.value.getMaxScaleOnAxis(),
      closeTo(1.5, 0.001),
    );
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('a pinch zoom on a spread is saved for the book', (
    tester,
  ) async {
    await Settings.setValue<String>('key-daf-layout-pinch', 'cover');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(settingsKey: 'pinch'));
    await settle(tester);
    final center = tester.getCenter(find.byType(TalmudDafPager));
    final a = await tester.startGesture(center - const Offset(20, 0));
    final b = await tester.startGesture(center + const Offset(20, 0));
    await tester.pump();
    for (var i = 1; i <= 5; i++) {
      await a.moveTo(center - Offset(20.0 + 12 * i, 0));
      await b.moveTo(center + Offset(20.0 + 12 * i, 0));
      await tester.pump();
    }
    await a.up();
    await b.up();
    await tester.pump(const Duration(milliseconds: 600));
    final scale = pager(tester).transformationController.value
        .getMaxScaleOnAxis();
    expect(scale, greaterThan(1.1));
    expect(
      double.parse(Settings.getValue<String>('key-daf-zoom-pinch') ?? 'NaN'),
      closeTo(scale, 0.001),
    );
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('zoom and fit mode are restored per book', (tester) async {
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    await tester.pumpWidget(app(commands: commands, settingsKey: 'zoom-a'));
    await settle(tester);
    commands.zoomIn();
    await tester.pump(const Duration(milliseconds: 600));
    final zoomed = pager(tester).transformationController.value
        .getMaxScaleOnAxis();
    expect(zoomed, greaterThan(1.1));
    expect(
      double.parse(Settings.getValue<String>('key-daf-zoom-zoom-a')!),
      closeTo(zoomed, 0.001),
    );
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    await tester.pumpWidget(app(commands: commands, settingsKey: 'zoom-a'));
    await settle(tester);
    expect(
      pager(tester).transformationController.value.getMaxScaleOnAxis(),
      closeTo(zoomed, 0.001),
    );
    commands.fitHeight();
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    expect(Settings.getValue<String>('key-daf-zoom-zoom-a'), 'page');
    await tester.pumpWidget(app(commands: commands, settingsKey: 'zoom-b'));
    await settle(tester);
    expect(
      pager(tester).transformationController.value.getMaxScaleOnAxis(),
      1,
      reason: 'another book opens fit to width',
    );
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('a saved reversed pairing opens as the regular book view', (
    tester,
  ) async {
    await Settings.setValue<String>('key-daf-layout-reversed', 'pairs');
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    await tester.pumpWidget(app(commands: commands, settingsKey: 'reversed'));
    await settle(tester);
    expect(commands.layout, DafBookLayout.cover);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('a compact window shows the saved spread as continuous pages', (
    tester,
  ) async {
    await Settings.setValue<String>('key-daf-layout-narrow', 'cover');
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(commands: commands, settingsKey: 'narrow'));
    await settle(tester);
    expect(commands.layout, DafBookLayout.single);
    expect(commands.spreadsAllowed, isFalse);
    commands.setLayout(DafBookLayout.cover);
    await settle(tester);
    expect(commands.layout, DafBookLayout.single);
    tester.view.physicalSize = const Size(1000, 800);
    await settle(tester);
    expect(commands.spreadsAllowed, isTrue);
    expect(commands.layout, DafBookLayout.cover);
    expect(find.byType(DafPageView), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('a page font the set lacks is reported once per edition', (
    tester,
  ) async {
    TalmudDafFontLoader.debugReset();
    addTearDown(TalmudDafFontLoader.debugReset);
    source = _MissingFontSource();
    await tester.pumpWidget(app());
    await settle(tester);
    for (final font in ['NoSuchFace', 'NoSuchLabelFont']) {
      expect(
        TalmudDafFontLoader.reportMissingFaces('ברכות', {font}),
        isFalse,
        reason: 'the visible page already reported it',
      );
    }
    expect(
      TalmudDafFontLoader.reportMissingFaces('שבת', {'NoSuchFace'}),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('opens the initial page, fit to width, and its neighbours', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
    await settle(tester);

    expect(shownStem(tester), 'ב-ב');
    expect(
      tester.getSize(currentDafPageView(tester)).width,
      800 - 2 * TalmudDafPagerState.pageMargin(800),
    );
    final loaded = {for (final r in source.loads) r.page};
    expect(loaded, containsAll(['ב-א', 'ב-ב', 'ג-א']));
    expect(loaded, isNot(contains('ד-א')));
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('keys flip like the PDF view: left / PageDown forward', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await settle(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await settle(tester);
    expect(shownStem(tester), 'ג-א');
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await settle(tester);
    expect(shownStem(tester), 'ג-ב');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await settle(tester);
    expect(shownStem(tester), 'ב-א');
    expect(changes.map((r) => r.stem), ['ג-א', 'ג-ב', 'ג-א', 'ב-ב', 'ב-א']);

    // מחוץ לחלון ההכנה העמודים משוחררים.
    final cache = pager(tester).cache;
    expect(cache.peek(0), isNotNull);
    expect(cache.peek(3), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('Home/End open the edges; space advances a screen or spread', (
    tester,
  ) async {
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    await tester.pumpWidget(app(commands: commands, reducedMotion: true));
    await settle(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await settle(tester);
    expect(shownStem(tester), 'ד-ב');
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await settle(tester);
    expect(shownStem(tester), 'ב-א');

    // גלילה רציפה: רווח מתקדם מסך, ולכן אחרי כמה מסכים העמוד מתחלף.
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await settle(tester);
    }
    expect(shownStem(tester), isNot('ב-א'));
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await settle(tester);

    commands.setLayout(DafBookLayout.cover);
    await settle(tester);
    expect(shownStem(tester), 'ב-א');
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(tester);
    expect(shownStem(tester), 'ב-ב');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await settle(tester);
    expect(shownStem(tester), 'ב-א');
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('horizontal flings turn only explicit book pairs at fit scale', (
    tester,
  ) async {
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    await tester.pumpWidget(app(commands: commands, reducedMotion: true));
    await settle(tester);

    await tester.flingFrom(const Offset(400, 300), const Offset(300, 0), 2000);
    await settle(tester);
    expect(shownStem(tester), 'ב-ב');
    expect(changes, isEmpty, reason: 'continuous reading pans without turning');

    commands.setLayout(DafBookLayout.cover);
    await settle(tester);
    expect(commands.layout, DafBookLayout.cover);
    await tester.flingFrom(const Offset(400, 300), const Offset(300, 0), 2000);
    await settle(tester);
    expect(shownStem(tester), 'ג-ב', reason: 'finger to the right: next pair');
    await tester.flingFrom(const Offset(400, 300), const Offset(-300, 0), 2000);
    await settle(tester);
    // העמוד הנוכחי אחרי דפדוף לאחור הוא האחרון בכפולה (ב-ב | ג-א).
    expect(shownStem(tester), 'ג-א');

    commands.zoomIn();
    await settle(tester);
    expect(commands.scale, greaterThan(1));
    await tester.flingFrom(const Offset(400, 300), const Offset(300, 0), 2000);
    await settle(tester);
    expect(shownStem(tester), 'ג-א', reason: 'zoomed book gesture pans');
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets(
    'wheel scrolls continuously, ctrl+wheel zooms the reader and navigation retains zoom',
    (tester) async {
      tester.view.physicalSize = const Size(600, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final hostZooms = <bool>[];
      await tester.pumpWidget(app(onHostZoom: hostZooms.add));
      await settle(tester);
      final state = pager(tester);
      final transform = state.transformationController;
      final scroll = state.continuousController;
      final center = tester.getCenter(find.byType(DafContinuousView));
      final initialOffset = scroll.offset;

      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, 120),
        ),
      );
      await tester.pump();
      expect(scroll.offset, closeTo(initialOffset + 120, .01));
      expect(transform.value.getMaxScaleOnAxis(), 1);
      expect(transform.value.getTranslation().y, 0);

      scroll.jumpToPage(0);
      await settle(tester);
      for (var i = 0; i < 2; i++) {
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: center,
            scrollDelta: const Offset(0, -120),
          ),
        );
        await tester.pump();
        expect(scroll.offset, 0);
        expect(transform.value.getMaxScaleOnAxis(), 1);
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -120),
        ),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      final zoom = transform.value.getMaxScaleOnAxis();
      expect(zoom, greaterThan(1));
      expect(hostZooms, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await settle(tester);
      expect(shownStem(tester), 'ב-ב');
      expect(transform.value.getMaxScaleOnAxis(), closeTo(zoom, 1e-6));
      expect(scroll.offset, greaterThan(0));
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    },
  );

  testWidgets(
    'continuous culling uses physical page coordinates through resize and zoom',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final commands = DafReaderCommands();
      addTearDown(commands.dispose);
      await tester.pumpWidget(app(commands: commands));
      await settle(tester);
      final state = pager(tester);

      void expectPhysicalViewport() {
        final reader = find.byType(DafContinuousView);
        final current = currentDafPageView(tester);
        final view = tester.widget<DafPageView>(current);
        final viewportSize = tester.getSize(reader);
        final pagePosition =
            tester.getTopLeft(current) - tester.getTopLeft(reader);
        final expected = (Offset.zero & viewportSize).shift(-pagePosition);
        expect(view.viewport, same(state.viewport));
        expect(view.viewport!.viewportSize, viewportSize);
        expect(
          view.viewport!.scale,
          1,
          reason: 'continuous page geometry is physically scaled',
        );
        final actual = view.viewport!.visibleRect!;
        expect(actual.left, closeTo(expected.left, .01));
        expect(actual.top, closeTo(expected.top, .01));
        expect(actual.width, closeTo(expected.width, .01));
        expect(actual.height, closeTo(expected.height, .01));
        expect(
          find.byType(DafPageView).evaluate().length,
          inInclusiveRange(1, 3),
          reason: 'visible and nearby cached pages may coexist; the tract stays lazy',
        );
      }

      expectPhysicalViewport();
      tester.view.physicalSize = const Size(1264, 681);
      await settle(tester);
      expectPhysicalViewport();
      final margin = TalmudDafPagerState.pageMargin(1264);
      expect(
        tester.getSize(currentDafPageView(tester)).width,
        1264 - 2 * margin,
      );
      tester.view.physicalSize = const Size(800, 1000);
      await settle(tester);

      // The renderer paints half a visible width beyond each side. At
      // 1.2^4 the 1575.936px page fits inside that 1600px overscan window,
      // so full-width painting is valid. Exercise horizontal culling only
      // after the physical page exceeds two viewport widths.
      for (var i = 0; i < 7; i++) {
        commands.zoomIn();
      }
      await settle(tester);
      final zoom = commands.scale;
      expect(zoom, greaterThan(3));
      expectPhysicalViewport();
      final render = tester.renderObject<RenderDafPage>(
        currentDafPageView(tester),
      );
      final viewportWidth = state.viewport.viewportSize!.width;
      expect(render.size.width, greaterThan(2 * viewportWidth));
      expect(render.paintedRect, isNotNull);
      final painted = render.paintedRect!;
      final pageBounds = Offset.zero & render.size;
      final visible = state.viewport.visibleRect!.intersect(pageBounds);
      expect(painted.width, lessThan(render.size.width));
      expect(painted.height, lessThan(render.size.height));
      // Culling must retain all visible content, stay inside the page and
      // limit the extra painting to the documented half-size overscan.
      expect(painted.left, lessThanOrEqualTo(visible.left + .01));
      expect(painted.top, lessThanOrEqualTo(visible.top + .01));
      expect(painted.right, greaterThanOrEqualTo(visible.right - .01));
      expect(painted.bottom, greaterThanOrEqualTo(visible.bottom - .01));
      expect(painted.intersect(pageBounds), painted);
      expect(painted.width, lessThanOrEqualTo(2 * visible.width + .01));
      expect(painted.height, lessThanOrEqualTo(2 * visible.height + .01));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await settle(tester);
      expect(commands.scale, closeTo(zoom, 1e-6));
      expectPhysicalViewport();
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    },
  );

  testWidgets('paper and ink come from the theme, also in dark mode', (
    tester,
  ) async {
    for (final b in Brightness.values) {
      await tester.pumpWidget(app(brightness: b));
      await settle(tester);
      final context = tester.element(find.byType(TalmudDafPager));
      final style = pager(tester).cache.style;
      expect(style.paper, AppSurfaces.readerBackground(context));
      expect(style.ink, Theme.of(context).colorScheme.onSurface);
      expect(shownStem(tester), 'ב-ב');
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    }
  });

  testWidgets('missing data, a broken db, and a page that fails to load', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(open: () async => throw const TalmudDafMissingDataException('x')),
    );
    await settle(tester);
    expect(find.byType(OtzariaEmptyState), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      app(open: () async => throw const TalmudDafInvalidDataException('bad')),
    );
    await settle(tester);
    expect(find.byType(OtzariaErrorState), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app(open: () async => _FailingSource()));
    await settle(tester);
    expect(find.byType(OtzariaErrorState), findsOneWidget);
    expect(find.byType(LoadingIndicator), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });
}

class _FailingSource extends FakeDafSource {
  _FailingSource()
    : super({
        'ברכות': ['ב-א', 'ב-ב'],
      });

  @override
  Future<DafPage> load(DafPageRef ref) async =>
      throw DafFormatException('broken page');
}

Widget _hostZoom(void Function(bool zoomIn)? onZoom, Widget child) =>
    onZoom == null ? child : CtrlWheelZoom(onZoom: onZoom, child: child);

class _MemoryCacheProvider extends CacheProvider {
  final Map<String, Object?> _values = {};

  @override
  Future<void> init() async {}

  @override
  bool containsKey(String key) => _values.containsKey(key);

  @override
  bool? getBool(String key, {bool? defaultValue}) =>
      (_values[key] as bool?) ?? defaultValue;

  @override
  double? getDouble(String key, {double? defaultValue}) =>
      (_values[key] as double?) ?? defaultValue;

  @override
  int? getInt(String key, {int? defaultValue}) =>
      (_values[key] as int?) ?? defaultValue;

  @override
  String? getString(String key, {String? defaultValue}) =>
      (_values[key] as String?) ?? defaultValue;

  @override
  Set<Object?> getKeys() => _values.keys.toSet();

  @override
  T? getValue<T>(String key, {T? defaultValue}) =>
      (_values[key] as T?) ?? defaultValue;

  @override
  Future<void> remove(String key) async => _values.remove(key);

  @override
  Future<void> removeAll() async => _values.clear();

  @override
  Future<void> setBool(String key, bool? value) async => _values[key] = value;

  @override
  Future<void> setDouble(String key, double? value) async =>
      _values[key] = value;

  @override
  Future<void> setInt(String key, int? value) async => _values[key] = value;

  @override
  Future<void> setObject<T>(String key, T? value) async => _values[key] = value;

  @override
  Future<void> setString(String key, String? value) async =>
      _values[key] = value;
}

class _MixedSizeSource extends FakeDafSource {
  _MixedSizeSource()
    : super({
        'ברכות': [
          for (var daf = 2; daf <= 40; daf++)
            for (final bet in [false, true])
              TalmudDafPosition(daf, isAmudBet: bet).stem,
        ],
      });
  @override
  Future<DafPage> load(DafPageRef ref) async {
    loads.add(ref);
    final data = pageJson(ref.tract, ref.page);
    data['h'] = ref.ord.isEven ? 1200 : 1800;
    return DafPage.fromJson(data);
  }
}

const _vocalizedLine = 'יְהוָה אֱלֹהִים';

DivineNameSpans _elohimSpans() =>
    (DivineNameSpansBuilder()..add(0, 7, 15, DivineNameKind.elohim)).build();

class _VocalizedSource extends FakeDafSource {
  _VocalizedSource({this.withSource = false, this.line = _vocalizedLine})
    : super({
        'ברכות': ['ב-א', 'ב-ב', 'ג-א', 'ג-ב'],
      });
  final bool withSource;
  final String line;
  @override
  Future<DafPage> load(DafPageRef ref) async {
    loads.add(ref);
    final data = pageJson(ref.tract, ref.page);
    ((data['els'] as List).first as Map)['runs'] = [
      [
        line,
        <String>[],
        if (withSource) [0, 0],
      ],
    ];
    if (withSource) {
      data['srcs'] = [
        {'ref': 'ברכות ב.', 'title': 'ברכות', 'lineIndex': 0},
      ];
    }
    return DafPage.fromJson(data);
  }
}

/// שורה עם מקור מפורש וסימן הפניה (`mk`).
class _MarkedSource extends FakeDafSource {
  _MarkedSource()
    : super({
        'ברכות': ['ב-א', 'ב-ב', 'ג-א'],
      });
  @override
  Future<DafPage> load(DafPageRef ref) async {
    loads.add(ref);
    final data = pageJson(ref.tract, ref.page);
    data['srcs'] = [
      {'ref': 'ברכות ב:', 'title': 'ברכות', 'lineIndex': 3},
    ];
    ((data['els'] as List).single as Map)['runs'] = [
      [
        'שורה ראשונה ',
        <String>[],
        [0, 0],
      ],
      [
        '*',
        ['mk'],
      ],
      [
        ' סוף',
        <String>[],
        [0, 2],
      ],
    ];
    return DafPage.fromJson(data);
  }
}

class _SidedSource extends FakeDafSource implements DafPresentedPages {
  _SidedSource(super.byTract, this.side);
  final DafFirstSide side;

  @override
  FixedPagePresentation presentation(String tract) =>
      FixedPagePresentation(firstSide: side);
}

class _MissingFontSource extends FakeDafSource {
  _MissingFontSource()
    : super({
        'ברכות': ['ב-א', 'ב-ב', 'ג-א'],
      });
  @override
  Future<DafPage> load(DafPageRef ref) async {
    loads.add(ref);
    return DafPage.fromJson(
      pageJson(ref.tract, ref.page)
        ..['faces'] = {
          'label': {'font': 'NoSuchLabelFont', 'size': 0.9},
        }
        ..['fonts'] = {'square': 'NoSuchFace', 'title': 'label'},
    );
  }
}
