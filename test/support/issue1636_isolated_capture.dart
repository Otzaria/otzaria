import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:ui' show BoxHeightStyle;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/settings/tabs/text_settings_tab.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:path/path.dart' as p;

import 'golden_fonts.dart';
import 'reading_caret_fonts.dart';
import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_personal_notes_bloc.dart';
import '../test_helpers/stub_navigation_bloc.dart';
import '../test_helpers/stub_tabs_bloc.dart';

const _first = 'מקום הקריאה נשמר בתוך הפסקה';
const _second = 'זכרון הדברים והמשך הפסקה';
const _caretKey = ValueKey('reading-caret');

class _Repository implements TextBookRepository {
  @override
  bool get isLibraryConnectionOpen => true;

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

class _ReaderBloc extends TextBookBloc {
  _ReaderBloc(TextBookLoaded initial)
    : super(
        repository: _Repository(),
        initialState: TextBookInitial.named(initial.book, 0, false, const []),
      ) {
    emit(initial);
  }

  final events = <TextBookEvent>[];

  @override
  void onEvent(TextBookEvent event) {
    events.add(event);
    super.onEvent(event);
  }
}

class _ReplacingTabsBloc extends StubTabsBloc {
  _ReplacingTabsBloc(super.initialState);

  void show(TextBookTab tab) =>
      emit(TabsState(tabs: [tab], currentTabIndex: 0));
}

class _Harness {
  _Harness(this.tester);

  final WidgetTester tester;
  final lines = LineScrollController();
  final inputFocus = FocusNode(debugLabel: 'caret-test-input');
  final menuFocus = FocusNode(debugLabel: 'caret-test-menu');
  final input = TextEditingController(text: 'abc');
  final fontSize = ValueNotifier<double>(22);
  final active = ValueNotifier<bool>(true);
  final tabOwner = ValueNotifier<TextBookTab?>(null);
  final ownerTabs = <TextBookTab>[];
  _ReplacingTabsBloc? tabs;
  StubNavigationBloc? navigation;
  final copied = <({String plainText, String htmlText})>[];
  late SettingsBloc settings;
  late _ReaderBloc reader;
  late StubPersonalNotesBloc notes;
  int menuArrows = 0;

  Future<void> mount({
    bool enabled = true,
    List<String> content = const [_first, _second],
    Size size = const Size(700, 500),
    BookProtection protection = BookProtection.none,
    required GlobalKey captureKey,
    required ThemeData captureTheme,
    bool withTabOwner = false,
    bool isMainText = true,
    TextBook? reportBook,
  }) async {
    final root = AppPaths.debugProfileDataRootPath;
    expect(root, isNotNull, reason: 'Run under test/flutter_test_config.dart.');
    expect(p.basename(root!), startsWith('otzaria_test_data_'));
    expect(p.equals(await AppPaths.getDataRootPath(), root), isTrue);
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      p.join(root, 'fixture-library'),
    );
    expect(p.isWithin(root, DatabaseConstants.getDatabasePath()), isTrue);
    expect(p.isWithin(root, await AppPaths.getPerBookSettingsPath()), isTrue);
    await Settings.setValue('key-reading-caret-enabled', enabled);
    await Settings.setValue(SettingsRepository.keyCopyWithHeaders, false);
    final repository = SettingsRepository();
    settings = SettingsBloc(
      repository: repository,
      // This raw persisted contract also compiles on the pre-feature baseline.
      initialSettings: {
        ...repository.readSettings(),
        'readingCaretEnabled': enabled,
      },
      ensureFontLoaded: (_) async {},
    );
    notes = StubPersonalNotesBloc();
    final book = TextBook(title: 'ספר בדיקת סמן');
    reader = _ReaderBloc(
      TextBookLoaded(
        book: book,
        content: content,
        fontSize: 22,
        showLeftPane: false,
        showSplitView: false,
        showPageShapeView: true,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [],
        links: const [],
        visibleLinks: const [],
        linksByLine: const {},
        tableOfContents: const [],
        removeNikud: false,
        visibleIndices: [for (var i = 0; i < content.length; i++) i],
        selectedIndex: 0,
        searchText: '',
        protection: protection,
      ),
    );
    if (withTabOwner) {
      final tab = TextBookTab(book: book, index: 0, blocOverride: reader);
      ownerTabs.add(tab);
      tabOwner.value = tab;
      tabs = _ReplacingTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
      navigation = StubNavigationBloc();
    }
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    final oldLifecycle = tester.binding.lifecycleState;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    debugSelectedTextCopyHandler = copied.add;
    // The real copy action, product callback, source reconstruction and guard
    // run. Only the final clipboard writer is isolated by the existing hook.
    addTearDown(() async {
      UiSnack.hide();
      await tester.pump(const Duration(milliseconds: 300));
      debugSelectedTextCopyHandler = null;
      await tester.pumpWidget(const SizedBox.shrink());
      await reader.close();
      await settings.close();
      await notes.close();
      await tabs?.close();
      await navigation?.close();
      for (final tab in ownerTabs) {
        tab.dispose();
      }
      lines.dispose();
      inputFocus.dispose();
      menuFocus.dispose();
      input.dispose();
      fontSize.dispose();
      active.dispose();
      tabOwner.dispose();
      tester.view.reset();
      tester.binding.handleAppLifecycleStateChanged(
        oldLifecycle ?? AppLifecycleState.resumed,
      );
    });
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: reader),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
          if (tabs != null) BlocProvider<TabsBloc>.value(value: tabs!),
          if (navigation != null)
            BlocProvider<NavigationBloc>.value(value: navigation!),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          locale: const Locale('he'),
          supportedLocales: const [Locale('he')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: captureTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(1.3),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: RepaintBoundary(
            key: captureKey,
            child: Scaffold(
              body: Column(
                children: [
                  Expanded(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: active,
                      builder: (_, active, child) =>
                          TickerMode(enabled: active, child: child!),
                      child: ValueListenableBuilder<TextBookTab?>(
                        valueListenable: tabOwner,
                        builder: (_, tab, _) => ValueListenableBuilder<double>(
                          valueListenable: fontSize,
                          builder: (_, size, _) => SimpleTextViewer(
                            tab: tab,
                            content: content,
                            fontSize: size,
                            fontFamily: AppFonts.defaultFont,
                            openBookCallback: (_) {},
                            isMainText: isMainText,
                            bookTitle: isMainText ? null : reportBook?.title,
                            reportBook: reportBook,
                            lines: lines,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> replaceTabWithSameBook() async {
    final tab = TextBookTab(
      book: (reader.state as TextBookLoaded).book,
      index: 0,
      blocOverride: reader,
    );
    ownerTabs.add(tab);
    tabs!.show(tab);
    tabOwner.value = tab;
    await tester.pump();
    await tester.pump();
  }

  RenderParagraph paragraph(String text) => tester.allRenderObjects
      .whereType<RenderParagraph>()
      .firstWhere((paragraph) => paragraph.text.toPlainText() == text);

  Offset point(RenderParagraph paragraph, int offset) {
    final position = TextPosition(
      offset: offset,
      affinity: offset == paragraph.text.toPlainText().length
          ? TextAffinity.upstream
          : TextAffinity.downstream,
    );
    final caret = paragraph.getOffsetForCaret(position, Rect.zero);
    final local = Offset(
      caret.dx.clamp(0.1, paragraph.size.width - 0.1),
      caret.dy + paragraph.getFullHeightForCaret(position) / 2,
    );
    expect(paragraph.getPositionForOffset(local).offset, offset);
    return paragraph.localToGlobal(local);
  }

  Future<void> click(
    String text,
    int offset, {
    bool settleTap = true,
    PointerDeviceKind kind = PointerDeviceKind.mouse,
  }) async {
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 20));
    final location = point(paragraph(text), offset);
    final gesture = await tester.createGesture(kind: kind);
    await gesture.addPointer(location: location);
    await gesture.down(
      location,
      timeStamp: tester.binding.currentSystemFrameTimeStamp,
    );
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.up(timeStamp: tester.binding.currentSystemFrameTimeStamp);
    await gesture.removePointer();
    await tester.pump(
      settleTap
          ? kDoubleTapTimeout + const Duration(milliseconds: 20)
          : const Duration(milliseconds: 220),
    );
  }

  SelectionContainerDelegate delegate(String text) {
    final render = paragraph(text);
    final element = tester.allElements
        .whereType<RenderObjectElement>()
        .firstWhere((element) => identical(element.renderObject, render));
    SelectionContainerDelegate? result;
    element.visitAncestorElements((ancestor) {
      if (ancestor.widget is SelectableRegion) return false;
      final registrar = SelectionContainer.maybeOf(ancestor);
      if (registrar is SelectionContainerDelegate) result = registrar;
      return true;
    });
    expect(
      result,
      isNotNull,
      reason: 'Use the real reader selection delegate.',
    );
    return result!;
  }

  String? selected(String text) =>
      delegate(text).getSelectedContent()?.plainText;

  Rect? caret() {
    expect(find.byKey(_caretKey), findsOneWidget);
    final dynamic painter = tester
        .widget<CustomPaint>(find.byKey(_caretKey))
        .painter;
    final Rect? rect = painter.caretRect as Rect?;
    return rect?.shift(tester.getTopLeft(find.byKey(_caretKey)));
  }

  Future<void> key(LogicalKeyboardKey key, {bool shift = false}) async {
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
  }

  Future<void> copy({bool intent = false}) async {
    if (intent) {
      Actions.invoke(
        FocusManager.instance.primaryFocus!.context!,
        CopySelectionTextIntent.copy,
      );
    } else {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump();
  }

  Future<void> mode(bool enabled) async {
    await Settings.setValue('key-reading-caret-enabled', enabled);
    settings.add(const ExternalSettingChanged('key-reading-caret-enabled'));
    await tester.pump();
    await tester.pump();
  }

  void trace(String label, {String? text}) {
    if (Platform.environment['ISSUE1636_CARET_TRACE'] != '1') return;
    final Rect? rect = caret();
    RenderParagraph? anchor;
    TextPosition? hit;
    if (rect != null) {
      final Offset global = rect.center;
      for (final RenderObject object in tester.allRenderObjects) {
        if (object is! RenderParagraph || !object.hasSize) continue;
        final Offset local = object.globalToLocal(global);
        final Rect bounds = Offset.zero & object.size;
        if (!bounds.contains(local)) continue;
        anchor = object;
        hit = object.getPositionForOffset(local);
        break;
      }
    }
    final String? anchorText = anchor?.text.toPlainText();
    final TextBookLoaded state = reader.state as TextBookLoaded;
    final String? selectedText = state.selectedTextForNote;
    final int? selectedLines = selectedText?.split('\n').length;
    debugPrint(
      'CARET_TRACE $label rect=$rect text=$anchorText '
      'position=$hit selectedLines=$selectedLines',
    );
    if (text == null) return;
    final RenderParagraph render = paragraph(text);
    final TextSelection range = TextSelection(
      baseOffset: 0,
      extentOffset: text.length,
    );
    final List<TextBox> boxes = render.getBoxesForSelection(
      range,
      boxHeightStyle: BoxHeightStyle.max,
    );
    for (final TextBox box in boxes) {
      debugPrint('CARET_TRACE box=$box');
    }
    for (int offset = 0; offset <= text.length; offset++) {
      for (final TextAffinity affinity in TextAffinity.values) {
        final TextPosition position = TextPosition(
          offset: offset,
          affinity: affinity,
        );
        final Offset xy = render.getOffsetForCaret(position, Rect.zero);
        final double height = render.getFullHeightForCaret(position);
        debugPrint(
          'CARET_TRACE stop=$position xy=$xy height=$height',
        );
      }
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final phase = Platform.environment['ISSUE1636_CAPTURE_PHASE'];
  final destination = Platform.environment['ISSUE1636_CAPTURE_OUTPUT'];
  if (!['before', 'after'].contains(phase) || destination == null) {
    throw StateError(
      'Use the isolated capture wrapper with an explicit phase.',
    );
  }
  setUpAll(loadReadingCaretFonts);
  for (final variant in [
    (name: 'light', dark: false, seed: AppSeedColors.defaultLight),
    (name: 'dark', dark: true, seed: AppSeedColors.defaultDark),
    (name: 'white', dark: false, seed: AppSeedColors.white),
  ]) {
    for (final width in [360.0, 1200.0]) {
      testWidgets('$phase caret ${variant.name} ${width.toInt()}', (
        tester,
      ) async {
        final previousShadows = debugDisableShadows;
        debugDisableShadows = false;
        try {
          final captureKey = GlobalKey();
          final scheme = AppThemeData.createColorScheme(
            variant.seed,
            variant.dark ? Brightness.dark : Brightness.light,
          );
          final theme = AppThemeData.light(
            scheme,
            compactMenuMode: true,
            variant: AppThemeVariant.ofSeed(variant.seed),
          );
          final harness = _Harness(tester);
          await harness.mount(
            enabled: true,
            size: Size(width, 620),
            captureKey: captureKey,
            captureTheme: theme.copyWith(
              platform: TargetPlatform.windows,
              textTheme: theme.textTheme.apply(fontFamily: goldenUiFontFamily),
            ),
            content: const [
              _first,
              'אפשר לעבור בתוך השורה באמצעות מקשי החצים ולהמשיך אל הפסקה הבאה. מקום הקריאה נשאר ברור גם כאשר שורת הטקסט נשברת לפי רוחב החלון.',
              'כאשר מחזיקים את מקש Shift יחד עם חץ, הטקסט נבחר מן העוגן ועד המקום החדש. הבחירה שייכת לקורא הפעיל ומשתמשת בפעולת ההעתקה הקיימת.',
              'טֶקְסְט עִבְרִי מנוקד שומר על צורת האות ועל סימניה. שינוי גודל הכתב משנה את הפריסה ושומר את מקום הקריאה באותו מקור.',
              'חזרה לעכבר או למגע קובעת מקום חדש לקריאה. פתיחת תפריט או מעבר לשדה כתיבה משחררים את החצים לרכיב שקיבל את הפוקוס.',
            ],
          );
          await harness.click(_first, 0);
          for (var step = 0; step < 3; step++) {
            await harness.key(LogicalKeyboardKey.arrowLeft);
          }
          if (phase == 'after') {
            expect(harness.caret(), isNotNull);
          } else {
            expect(find.byKey(_caretKey), findsNothing);
          }
          expect(tester.takeException(), isNull);
          var boundary =
              captureKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          Future<void> capture(String name) async {
            await tester.pump();
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              try {
                final rgba = await image.toByteData(
                  format: ui.ImageByteFormat.rawRgba,
                );
                expect(rgba, isNotNull);
                final pixels = rgba!;
                var transparentPixels = 0;
                for (
                  var offset = 3;
                  offset < pixels.lengthInBytes;
                  offset += 4
                ) {
                  if (pixels.getUint8(offset) != 255) {
                    transparentPixels++;
                  }
                }
                expect(
                  transparentPixels,
                  0,
                  reason: 'Capture includes the existing Scaffold surface.',
                );
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                final file = File(p.join(destination, name));
                await file.parent.create(recursive: true);
                await file.writeAsBytes(bytes!.buffer.asUint8List());
              } finally {
                image.dispose();
              }
            });
          }

          final stem = '${variant.name}-${width.toInt()}';
          await capture('$phase-$stem.png');
          String? selection;
          if (phase == 'after') {
            await harness.key(LogicalKeyboardKey.home);
            await harness.key(LogicalKeyboardKey.end, shift: true);
            selection = harness.selected(_first);
            expect(selection, isNotNull);
            expect(selection, isNotEmpty);
            expect(_first, contains(selection!));
            expect(harness.caret(), isNotNull);
            await capture('after-selection-$stem.png');
          }
          expect(tester.takeException(), isNull);
          final readingRtl =
              Directionality.of(captureKey.currentContext!) ==
              TextDirection.rtl;
          final settingsKey = GlobalKey();
          await tester.pumpWidget(
            BlocProvider<SettingsBloc>.value(
              value: harness.settings,
              child: MaterialApp(
                locale: const Locale('he'),
                supportedLocales: const [Locale('he')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                theme: theme.copyWith(
                  platform: TargetPlatform.windows,
                  textTheme: theme.textTheme.apply(
                    fontFamily: goldenUiFontFamily,
                  ),
                ),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(1.3),
                    disableAnimations: true,
                  ),
                  child: child!,
                ),
                home: RepaintBoundary(
                  key: settingsKey,
                  child: Scaffold(
                    body: const TextSettingsTab(scope: TextSettingsScope.book),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final modeTitle = find.text('מצב קריאה בתנ"ך ובתלמוד');
          expect(modeTitle, findsOneWidget);
          await Scrollable.ensureVisible(
            tester.element(modeTitle),
            alignment: 0.05,
          );
          await tester.pump();
          expect(
            find.text('סמן קריאה'),
            phase == 'after' ? findsOneWidget : findsNothing,
          );
          boundary =
              settingsKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          await capture('$phase-settings-$stem.png');
          if (phase == 'after') {
            final caretTile = find.ancestor(
              of: find.text('סמן קריאה'),
              matching: find.byType(SettingsSwitchTile),
            );
            final switchControl = find.descendant(
              of: caretTile,
              matching: find.byType(Switch),
            );
            expect(switchControl, findsOneWidget);
            expect(tester.widget<Switch>(switchControl).value, isTrue);
            expect(switchControl.hitTestable(), findsOneWidget);
            await tester.tap(switchControl);
            await tester.pump();
            await tester.pump();
            expect(harness.settings.state.readingCaretEnabled, isFalse);
            expect(
              SettingsRepository().readSettings()['readingCaretEnabled'],
              isFalse,
            );
          }
          expect(tester.takeException(), isNull);
          final evidence = <String, Object?>{
            'phase': phase,
            'theme': variant.name,
            'width': width,
            'height': 620,
            'rtl': readingRtl,
            'text_scale': 1.3,
            'reduced_motion_for_stable_caret': true,
            'profile_root': AppPaths.debugProfileDataRootPath,
            'database_target': DatabaseConstants.getDatabasePath(),
            'per_book_settings': await AppPaths.getPerBookSettingsPath(),
            'selection': selection,
            'clipboard_hook_calls': harness.copied.length,
            'reader_font': AppFonts.defaultFont,
            'reader_font_alias_changed': false,
            'ui_fixture_font': goldenUiFontFamily,
            'capture_surface': 'Existing Scaffold included in capture boundary',
            'all_capture_pixels_opaque': true,
          };
          await tester.runAsync(() async {
            await File(p.join(destination, '$phase-$stem.json'))
                .writeAsString(jsonEncode(evidence));
          });
        } finally {
          debugDisableShadows = previousShadows;
        }
      }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
    }
  }
}
