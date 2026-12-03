import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/index_freshness_warner.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../test_helpers/memory_cache_provider.dart';

class _Engine extends Fake implements SearchEngine {
  @override
  Future<BigInt> getBookTextFingerprint({required String filePath}) async =>
      BigInt.one;
}

class _Provider extends Fake implements TantivyDataProvider {
  @override
  final Future<SearchEngine> engine = Future.value(_Engine());
  @override
  bool isCurrentEngine(Future<SearchEngine> generation) =>
      identical(engine, generation);
  @override
  final ValueNotifier<bool> isIndexing = ValueNotifier(false);
}

class _RecordingBloc extends IndexingBloc {
  _RecordingBloc(TantivyDataProvider provider)
    : super(IndexingRepository(provider));

  final events = <IndexingEvent>[];

  @override
  void add(IndexingEvent event) => events.add(event);
}

void main() {
  final warner = IndexFreshnessWarner.instance;
  final originalWindow = AppWindowKeys.current;

  setUp(() async {
    warner.resetForTesting();
    await Settings.init(cacheProvider: MemoryCacheProvider());
    // Ahem מחליף כל אות עברית בריבוע רחב; גופן אמיתי נדרש לבדיקת
    // המיקום והלחיצה במסך צר, באותה דרך כמו ראיות ה־UI.
    final loader = FontLoader(AppThemeData.uiFontFamily ?? 'Roboto');
    loader.addFont(
      File('fonts/Rubik-VariableFont_wght.ttf').readAsBytes().then(
        (bytes) => ByteData.sublistView(bytes),
      ),
    );
    await loader.load();
  });
  tearDown(() {
    warner.resetForTesting();
    AppWindowKeys.activate(originalWindow);
  });

  for (final style in ['light', 'dark', 'white']) {
    for (final width in [320.0, 360.0, 1100.0]) {
      for (final scale in [1.0, 1.3, 2.0]) {
        testWidgets('פעולת עדכון נגישה ב־RTL: $style/$width/$scale', (
          tester,
        ) async {
          tester.view.physicalSize = Size(width, 720);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final window = AppWindowKeys();
          AppWindowKeys.activate(window);
          addTearDown(() => UiSnack.hide(window: window));
          final book = TextBook(id: 1, title: 'ספר בדיקה');
          late _RecordingBloc bloc;
          await tester.runAsync(() async {
            final provider = _Provider();
            warner.providerResolver = () => provider;
            warner.debugBookVerifier = (_, _) async => false;
            DataRepository.instance.library = Future.value(
              Library(categories: [])..books.add(book),
            );
            bloc = _RecordingBloc(provider);
          });
          addTearDown(bloc.close);
          final seed = style == 'white'
              ? AppSeedColors.white
              : AppSeedColors.defaultLight;
          final theme = AppThemeData.light(
            AppThemeData.createColorScheme(
              seed,
              style == 'dark' ? Brightness.dark : Brightness.light,
            ),
            compactMenuMode: false,
            variant: AppThemeVariant.ofSeed(seed),
          );
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: window.navigator,
              locale: const Locale('he'),
              supportedLocales: const [Locale('he'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                ),
                child: child!,
              ),
              home: const Scaffold(body: TextField(autofocus: true)),
            ),
          );
          await tester.runAsync(
            () => warner.warnIfContentDrifted(book, indexingBloc: bloc),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text('עדכן אינדקס'), findsOneWidget);
          expect(tester.takeException(), isNull);
          expect(bloc.events.whereType<RunIndexing>(), isEmpty);
          final action = find.ancestor(
            of: find.text('עדכן אינדקס'),
            matching: find.byType(TextButton),
          );
          final messageRect = tester.getRect(
            find.text(LibraryMessages.searchResultContentDrifted),
          );
          final actionRect = tester.getRect(action);
          expect(actionRect.top, greaterThan(messageRect.bottom));
          expect(actionRect.center.dx, closeTo(messageRect.center.dx, 1));
          expect(actionRect.left, greaterThanOrEqualTo(0));
          expect(actionRect.right, lessThanOrEqualTo(width));
          expect(actionRect.bottom, lessThanOrEqualTo(720));
          final semantics = tester.ensureSemantics();
          expect(
            tester.getSemantics(action),
            matchesSemantics(
              label: 'עדכן אינדקס',
              isButton: true,
              isEnabled: true,
              hasEnabledState: true,
              isFocusable: true,
              hasTapAction: true,
              hasFocusAction: true,
            ),
          );
          semantics.dispose();
          if (style == 'light' && width == 360 && scale == 1.3) {
            final input = tester.widget<EditableText>(
              find.byType(EditableText),
            );
            expect(input.focusNode.hasPrimaryFocus, isTrue);
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
            expect(
              Focus.of(tester.element(find.text('עדכן אינדקס'))).hasFocus,
              isTrue,
            );
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          } else {
            await tester.tap(action);
          }
          await tester.pumpAndSettle();
          expect(bloc.events.whereType<RunIndexing>(), hasLength(1));
          expect(bloc.events.whereType<RunIndexing>().single.changedBooks, [
            book,
          ]);
          expect(find.text('עדכן אינדקס'), findsNothing);
        });
      }
    }
  }
}
