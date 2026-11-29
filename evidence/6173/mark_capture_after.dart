import 'package:otzaria/utils/text/text_highlight_range.dart';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:otzaria/theme/theme_exports.dart';

import 'file:///path/to/workspace/worker-b-6173/test/support/golden_fonts.dart';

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

import 'file:///path/to/workspace/worker-b-6173/test/test_helpers/memory_cache_provider.dart';
import 'file:///path/to/workspace/worker-b-6173/test/test_helpers/stub_personal_notes_bloc.dart';
import 'file:///path/to/workspace/worker-b-6173/test/test_helpers/stub_settings_bloc.dart';

final captureKey = GlobalKey();
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadGoldenFonts();
    final fonts = <String, String>{
      'Rubik': '/path/to/workspace/worker-b-6173/fonts/Rubik-VariableFont_wght.ttf',
      'packages/fluentui_system_icons/FluentSystemIcons-Regular': '/path/to/workspace/ci-shared/pub-cache/hosted/pub.dev/fluentui_system_icons-1.1.273/lib/fonts/FluentSystemIcons-Regular.ttf',
      'packages/fluentui_system_icons/FluentSystemIcons-Filled': '/path/to/workspace/ci-shared/pub-cache/hosted/pub.dev/fluentui_system_icons-1.1.273/lib/fonts/FluentSystemIcons-Filled.ttf',
      'packages/otzaria_icons/OtzariaIcons': '/path/to/workspace/ci-shared/pub-cache/git/otzaria_icons-252787989c3aa68684a4997af34c8c8c1d0ff7a3/lib/fonts/otzaria_icons.otf',
    };
    for (final font in fonts.entries) {
      final loader = FontLoader(font.key)
        ..addFont(File(font.value).readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));
  for (final pageShape in [false, true]) {
    for (final schemeName in ['light', 'dark', 'white']) {
      for (final width in [360.0, 720.0]) {
        testWidgets('after $pageShape $schemeName $width', (tester) async {
          await tester.binding.setSurfaceSize(Size(width, 360));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          const lines = [
            'מבוא לקריאה',
            'תחילה ראשון סוף',
            'אמצע שני סיום',
            'ראשון סוף אמצע שני מחוץ לטווח',
          ];
          final dark = schemeName == 'dark';
          final seed = schemeName == 'white'
              ? AppSeedColors.white
              : AppSeedColors.defaultLight;
          final scheme = AppThemeData.createColorScheme(
            seed,
            dark ? Brightness.dark : Brightness.light,
          );
          final theme = dark
              ? AppThemeData.dark(scheme, compactMenuMode: false)
              : AppThemeData.light(
                  scheme,
                  compactMenuMode: false,
                  variant: AppThemeVariant.ofSeed(seed),
                );
          final book = TextBook(title: 'ספר טווח', id: 42);
          final state = TextBookLoaded(
            book: book,
            showLeftPane: false,
            content: lines,
            fontSize: 22,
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
            highlightText: 'ראשון סוף\nאמצע שני',
            permanentHighlightLine: 1,
            highlightRange: const TextHighlightRange(
              startLine: 1,
              endLine: 2,
              startOffset: 6,
              endOffset: 8,
            ),
          );
          final bloc = _BookBloc(state);
          final settings = StubSettingsBloc(
            SettingsState.initial().copyWith(fontFamily: 'Rubik'),
          );
          final notes = StubPersonalNotesBloc(
            const PersonalNotesState.initial(),
          );
          final tab = TextBookTab(book: book, index: 0);
          addTearDown(() async {
            UiSnack.hide();
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 20));
            tab.dispose();
            await bloc.close();
            await settings.close();
            await notes.close();
          });
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              locale: const Locale('he', 'IL'),
              supportedLocales: const [Locale('he', 'IL')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              builder: (context, child) => RepaintBoundary(
                key: captureKey,
                child: MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(1.3)),
                  child: child!,
                ),
              ),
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
                          fontSize: 22,
                          openBookCallback: (_) {},
                          isMainText: true,
                        )
                      : CombinedView(
                          data: lines,
                          openBookCallback: (_) {},
                          openLeftPaneTab: (_, {searchText}) {},
                          textSize: 22,
                          showCommentaryAsExpansionTiles: true,
                          tab: tab,
                        ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final groups = await tester.runAsync(() async {
            final boundary = captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 1);
            try {
              final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
              final bytes = raw!.buffer.asUint8List();
              final background = Color.fromARGB(bytes[3], bytes[0], bytes[1], bytes[2]);
              final expected = Color.alphaBlend(AppSurfaces.permanentMark(scheme), background).toARGB32();
              final red = (expected >> 16) & 255;
              final green = (expected >> 8) & 255;
              final blue = expected & 255;
              var groups = 0;
              var previous = false;
              for (var y = 0; y < image.height; y++) {
                var count = 0;
                for (var x = 0; x < image.width; x++) {
                  final i = (y * image.width + x) * 4;
                  if ((bytes[i] - red).abs() <= 1 && (bytes[i+1] - green).abs() <= 1 && (bytes[i+2] - blue).abs() <= 1) count++;
                }
                final current = count >= 8;
                if (current && !previous) groups++;
                previous = current;
              }
              if (schemeName == 'light' && width == 720.0) {
                final png = await image.toByteData(format: ui.ImageByteFormat.png);
                final dir = Directory('/path/to/workspace/worker-b-6173-evidence')..createSync(recursive: true);
                await File('${dir.path}/after-${pageShape ? "page" : "combined"}.png').writeAsBytes(png!.buffer.asUint8List());
              }
              return groups;
            } finally {
              image.dispose();
            }
          });
          expect(groups, 2, reason: 'פסי ההדגשה המצוירים בשתי הפסקאות');
        }, variant: TargetPlatformVariant.only(goldenPlatform));
      }
    }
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
