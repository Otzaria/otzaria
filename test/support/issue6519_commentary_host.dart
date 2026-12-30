import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/commentary/commentary_content.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';

import '../test_helpers/fake_commentary_library_provider.dart';
import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_settings_bloc.dart';
import '../test_helpers/stub_text_book_bloc.dart';
import 'golden_fonts.dart';

const issue6519Body = 'קריאה נוחה של הערות ופירושים באותו גודל.';
const _probeWord = 'קריאה';
bool _fontsLoaded = false;

enum Issue6519NoteSource { inline, stored }

Future<void> loadIssue6519Fonts() async {
  if (_fontsLoaded) {
    return;
  }
  await loadGoldenFonts();
  for (final family in ['FrankRuhlCLM', 'NotoRashiHebrew']) {
    final loader = FontLoader(family)
      ..addFont(rootBundle.load(AppFonts.fontPaths[family]!));
    final bold = AppFonts.boldFontPaths[family];
    if (bold != null) {
      loader.addFont(rootBundle.load(bold));
    }
    await loader.load();
  }
  _fontsLoaded = true;
}

void expectIssue6519RealFont(String family) {
  double width(String text) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontFamily: family, fontSize: 24),
      ),
      textDirection: TextDirection.rtl,
    )..layout();
    try {
      return painter.width;
    } finally {
      painter.dispose();
    }
  }

  expect(width('וווו'), greaterThan(0));
  expect((width('וווו') - width('ממממ')).abs(), greaterThan(1));
}

TextStyle? _probeStyle(
  InlineSpan span, [
  TextStyle inherited = const TextStyle(),
]) {
  if (span is! TextSpan) {
    return null;
  }
  final effective = inherited.merge(span.style);
  if (span.text?.contains(_probeWord) ?? false) {
    return effective;
  }
  for (final child in span.children ?? const <InlineSpan>[]) {
    final found = _probeStyle(child, effective);
    if (found != null) {
      return found;
    }
  }
  return null;
}

void _expectInsideViewport(Rect rect, Size viewport) {
  expect(rect.width, greaterThan(0));
  expect(rect.height, greaterThan(0));
  expect(rect.left, greaterThanOrEqualTo(-0.01));
  expect(rect.top, greaterThanOrEqualTo(-0.01));
  expect(rect.right, lessThanOrEqualTo(viewport.width + 0.01));
  expect(rect.bottom, lessThanOrEqualTo(viewport.height + 0.01));
}

Future<void> _drain(WidgetTester tester, Future<void> future) async {
  var done = false;
  ({Object error, StackTrace stack})? failure;
  final observed = future.then<void>(
    (_) {
      done = true;
    },
    onError: (Object error, StackTrace stack) {
      failure = (error: error, stack: stack);
      done = true;
    },
  );
  final clock = Stopwatch()..start();
  while (!done && clock.elapsed < const Duration(seconds: 15)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  if (!done) {
    throw TimeoutException('Commentary fixture cleanup did not finish.');
  }
  await observed;
  final caught = failure;
  if (caught != null) {
    Error.throwWithStackTrace(caught.error, caught.stack);
  }
}

class Issue6519Host {
  Issue6519Host(this.fontSize, this.family, this.scale);

  final ValueNotifier<double> fontSize;
  final String family;
  final double scale;
  final panelKey = GlobalKey();
  final boundaryKey = GlobalKey();

  Finder get regularBody => find.byElementPredicate(
    (element) =>
        element.widget is SmartTextWidget &&
        (element.widget as SmartTextWidget).text == issue6519Body &&
        element.findAncestorWidgetOfExactType<CommentaryContent>() != null,
  );

  Finder get noteBody => find.byElementPredicate(
    (element) =>
        element.widget is SmartTextWidget &&
        (element.widget as SmartTextWidget).text == issue6519Body &&
        element.findAncestorWidgetOfExactType<CommentaryContent>() == null,
  );

  Map<String, Object> geometry(WidgetTester tester, Finder body) {
    expect(body, findsOneWidget);
    final rich = find.descendant(
      of: body,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is RichText && widget.text.toPlainText() == issue6519Body,
      ),
    );
    expect(rich, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(rich);
    final widget = tester.widget<RichText>(rich);
    expect(paragraph.didExceedMaxLines, isFalse);
    _expectInsideViewport(tester.getRect(rich), tester.view.physicalSize);
    final paintedStyle = _probeStyle(paragraph.text);
    expect(paintedStyle, isNotNull);
    expect(paintedStyle!.fontFamily, AppFonts.renderFontFamily(family));
    expect(paragraph.textDirection, TextDirection.rtl);
    expect(widget.textScaler.scale(20), closeTo(20 * scale, 0.001));
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: _probeWord.length),
      boxHeightStyle: ui.BoxHeightStyle.tight,
      boxWidthStyle: ui.BoxWidthStyle.tight,
    );
    expect(boxes, hasLength(1));
    final rect = boxes.single.toRect();
    expect(rect.width, greaterThan(0));
    expect(rect.height, greaterThan(0));
    final global = rect.shift(paragraph.localToGlobal(Offset.zero));
    _expectInsideViewport(global, tester.view.physicalSize);
    expect(
      find.ancestor(of: body, matching: find.bySubtype<SelectionArea>()),
      findsWidgets,
    );
    final settings = tester.widget<SmartTextWidget>(body).settings;
    expect(settings.fontFamily, family);
    return {
      'probe': _probeWord,
      'text': paragraph.text.toPlainText(),
      'width': rect.width,
      'height': rect.height,
      'left': global.left,
      'top': global.top,
      'family': settings.fontFamily!,
      'paintedFamily': paintedStyle.fontFamily!,
      'paintedFontSize': paintedStyle.fontSize!,
      'fontSize': settings.fontSize,
      'scale': scale,
    };
  }

  Map<String, Object> expectBodyParity(WidgetTester tester) {
    final note = geometry(tester, noteBody);
    final regular = geometry(tester, regularBody);
    for (final dimension in ['width', 'height']) {
      expect(
        note[dimension] as double,
        closeTo(regular[dimension] as double, 0.01),
        reason: 'The same visible Hebrew word must use the same body size.',
      );
    }
    return {'note': note, 'commentary': regular};
  }

  void expectHeaderRole(WidgetTester tester) {
    for (final title in [kNotesCommentatorTitle, 'מפרש בדיקה']) {
      final header = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.data == title &&
            widget.style?.fontFamily == AppFonts.renderFontFamily(family),
      );
      expect(header, findsOneWidget);
      final style = tester.widget<Text>(header).style!;
      expect(style.fontSize, closeTo(fontSize.value * 0.85, 0.001));
      expect(style.fontWeight, FontWeight.bold);
      _expectInsideViewport(tester.getRect(header), tester.view.physicalSize);
      final rich = find.descendant(of: header, matching: find.byType(RichText));
      expect(rich, findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(rich);
      expect(paragraph.didExceedMaxLines, isFalse);
    }
  }
}

Future<void> withIssue6519Host(
  WidgetTester tester, {
  required Issue6519NoteSource source,
  required Future<void> Function(Issue6519Host host) body,
  double fontSize = 18,
  String family = 'NotoRashiHebrew',
  double scale = 1,
  double width = 600,
  String theme = 'light',
}) async {
  final previousRoot = AppPaths.cachedDataRootPath;
  final previousPlatform = debugDefaultTargetPlatformOverride;
  final temporary = Directory.systemTemp.createTempSync('otzaria-issue6519-');
  final size = ValueNotifier(fontSize);
  final host = Issue6519Host(size, family, scale);
  StubTextBookBloc? textBloc;
  StubSettingsBloc? settingsBloc;
  ({Object error, StackTrace stack})? primary;
  ({Object error, StackTrace stack})? cleanupFailure;

  Future<void> cleanup(Future<void> Function() action) async {
    try {
      await action();
    } catch (error, stack) {
      cleanupFailure ??= (error: error, stack: stack);
      debugPrint('Issue6519 cleanup: $error\n$stack');
    }
  }

  try {
    AppPaths.debugOverrideDataRootPath(temporary.path);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    await Settings.init(cacheProvider: MemoryCacheProvider());
    expect(AppPaths.cachedDataRootPath, temporary.path);
    expectIssue6519RealFont(family);
    final provider = _SameBodyLibrary();
    LibraryProviderManager.instance.resetForTesting();
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        BookCompositeKey.create(
          title: 'מפרש בדיקה',
          categoryId: 1,
          fileType: 'txt',
        ): provider,
      },
      providers: [provider],
    );
    textBloc = StubTextBookBloc(_state(source, fontSize));
    settingsBloc = StubSettingsBloc(
      SettingsState.initial().copyWith(
        commentatorsFontFamily: family,
        commentatorsFontBold: false,
      ),
    );
    final scheme = AppThemeData.createColorScheme(
      theme == 'white' ? AppSeedColors.white : AppSeedColors.defaultLight,
      theme == 'dark' ? Brightness.dark : Brightness.light,
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: host.boundaryKey,
        child: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppThemeData.light(
              scheme,
              compactMenuMode: false,
              variant: theme == 'white'
                  ? AppThemeVariant.white
                  : AppThemeVariant.standard,
            ),
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: const [Locale('he', 'IL')],
            locale: const Locale('he', 'IL'),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: ValueListenableBuilder<double>(
                valueListenable: size,
                builder: (context, currentSize, _) => CommentaryListBase(
                  key: host.panelKey,
                  openBookCallback: (_) {},
                  fontSize: currentSize,
                  showSearch: true,
                  shrinkWrap: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await body(host);
  } catch (error, stack) {
    primary = (error: error, stack: stack);
  } finally {
    await cleanup(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
    await cleanup(() async {
      await _drain(
        tester,
        Future.wait<void>([
          if (textBloc != null) textBloc.close(),
          if (settingsBloc != null) settingsBloc.close(),
        ]),
      );
    });
    await cleanup(() async {
      size.dispose();
      LibraryProviderManager.instance.resetForTesting();
      AppPaths.debugOverrideDataRootPath(previousRoot);
      debugDefaultTargetPlatformOverride = previousPlatform;
      tester.view.reset();
    });
    await cleanup(() async {
      if (temporary.existsSync()) {
        temporary.deleteSync(recursive: true);
      }
    });
  }
  final failure = primary ?? cleanupFailure;
  if (failure != null) {
    Error.throwWithStackTrace(failure.error, failure.stack);
  }
}

TextBookLoaded _state(Issue6519NoteSource source, double fontSize) {
  final notes = BookNotesBuilder();
  if (source == Issue6519NoteSource.stored) {
    notes.add(0, 0, null, issue6519Body);
  }
  final link = Link(
    heRef: 'קטע א',
    index1: 1,
    path2: 'מפרש בדיקה.txt',
    index2: 1,
    connectionType: 'COMMENTARY',
    targetCategoryId: 1,
    targetFileType: 'txt',
  );
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: [
      source == Issue6519NoteSource.inline
          ? '<i class="footnote">$issue6519Body</i>גוף הספר'
          : 'גוף הספר',
    ],
    fontSize: fontSize,
    showSplitView: false,
    activeCommentators: const ['מפרש בדיקה', kNotesCommentatorTitle],
    commentatorGroups: const [],
    availableCommentators: const ['מפרש בדיקה', kNotesCommentatorTitle],
    links: [link],
    visibleLinks: const [],
    linksByLine: {
      1: [link],
    },
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
    bookNotes: notes.build(),
  );
}

class _SameBodyLibrary extends FakeCommentaryLibraryProvider {
  @override
  Future<String> getLinkContent(Link link) async => issue6519Body;
}
