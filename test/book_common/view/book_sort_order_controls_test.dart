import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/book_common/utils/commentator_group_builder.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/panels/library_settings_panel.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/lists/commentators_selection_panel.dart';

import '../../support/book_sort_order_capture.dart';
import '../../support/golden_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';

class _SettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _SettingsBloc() : super(SettingsState.initial()) {
    on<UpdateBookSortOrder>((event, emit) {
      emit(state.copyWith(bookSortOrder: event.order));
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  final groups = buildCommentatorGroups(
    {
      'ראשונים': ['ספר מאוחר', 'ספר מוקדם', 'ללא שנה'],
      'אחרונים': ['הערות על ספר מוקדם'],
    },
    ['ספר מאוחר', 'ספר מוקדם', 'ללא שנה', 'הערות על ספר מוקדם'],
    baseCommentators: ['ספר מאוחר'],
    deathYears: {'ספר מאוחר': 1300, 'ספר מוקדם': 1204},
  );

  Future<void> mount(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(800, 900),
    Color seed = AppSeedColors.defaultLight,
    Brightness brightness = Brightness.light,
    SettingsLanguage language = SettingsLanguage.source,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final theme = AppThemeData.light(
      AppThemeData.createColorScheme(seed, brightness),
      variant: AppThemeVariant.ofSeed(seed),
      compactMenuMode: false,
    ).copyWith(platform: goldenPlatform);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        builder: (context, child) => RepaintBoundary(
          key: bookSortOrderCaptureKey,
          child: MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.3)),
            child: SettingsTextScope(
              language: language,
              child: Directionality(
                textDirection: language.textDirection,
                child: child!,
              ),
            ),
          ),
        ),
        home: Scaffold(body: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final width in [800.0, 360.0]) {
    testWidgets('library settings exposes explicit order at $width', (
      tester,
    ) async {
      final settings = (await tester.runAsync(() async => _SettingsBloc()))!;
      try {
        await mount(
          tester,
          BlocProvider<SettingsBloc>.value(
            value: settings,
            child: SingleChildScrollView(
              child: LibrarySettingsPanel(
                catalogExistsChecker: () async => false,
              ),
            ),
          ),
          size: Size(width, 900),
        );
        final title = find.text('מיון ספרים ומפרשים');
        expect(title, findsOneWidget);
        await tester.ensureVisible(title);
        await captureBookSortOrder(tester, 'settings-${width.toInt()}-before');
        await tester.tap(find.text('הסדר הקיים'));
        await tester.pumpAndSettle();
        expect(find.text('לפי שם הספר'), findsOneWidget);
        await tester.tap(find.text('לפי שנת פטירת המחברים'));
        await tester.runAsync(() async {
          if (settings.state.bookSortOrder != BookSortOrder.chronological) {
            await settings.stream.firstWhere(
              (state) => state.bookSortOrder == BookSortOrder.chronological,
            );
          }
        });
        await tester.pumpAndSettle();
        expect(settings.state.bookSortOrder, BookSortOrder.chronological);
        expect(find.text('לפי שנת פטירת המחברים'), findsOneWidget);
        expect(find.text('הסדר הקיים'), findsNothing);
        expect(tester.takeException(), isNull);
        await captureBookSortOrder(tester, 'settings-${width.toInt()}-after');
      } finally {
        await tester.runAsync(settings.close);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }, variant: TargetPlatformVariant.only(goldenPlatform));
  }

  for (final targetOrder in BookSortOrder.values) {
    testWidgets(
      'selection changes keep catalog order after ${targetOrder.name}',
      (tester) async {
        var order = BookSortOrder.catalog;
        var selected = ['ספר מאוחר', 'ספר מוקדם'];
        final changes = <List<String>>[];
        await mount(
          tester,
          StatefulBuilder(
            builder: (context, setState) => CommentatorsSelectionPanel(
              groups: groups,
              bookTitle: 'ספר הלימוד',
              selectedCommentators: selected,
              onSelectionChanged: (value) {
                changes.add(value);
                setState(() => selected = value);
              },
              sortOrder: order,
              onSortOrderChanged: (value) => setState(() => order = value),
            ),
          ),
        );
        await tester.tap(find.byTooltip('מיון ספרים ומפרשים'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(targetOrder.label));
        await tester.pumpAndSettle();
        expect(changes, isEmpty);
        await tester.tap(find.text('ללא שנה'));
        await tester.pumpAndSettle();
        expect(selected, ['ספר מאוחר', 'ספר מוקדם', 'ללא שנה']);
        await tester.tap(find.text('ספר מוקדם'));
        await tester.pumpAndSettle();
        expect(selected, ['ספר מאוחר', 'ללא שנה']);
        expect(changes, hasLength(2));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(goldenPlatform),
    );
  }

  for (final config in [
    (
      name: 'desktop-light',
      width: 800.0,
      seed: AppSeedColors.defaultLight,
      brightness: Brightness.light,
      language: SettingsLanguage.source,
    ),
    (
      name: 'mobile-dark',
      width: 360.0,
      seed: AppSeedColors.defaultDark,
      brightness: Brightness.dark,
      language: SettingsLanguage.source,
    ),
    (
      name: 'mobile-white',
      width: 360.0,
      seed: AppSeedColors.white,
      brightness: Brightness.light,
      language: SettingsLanguage.source,
    ),
    (
      name: 'mobile-English',
      width: 360.0,
      seed: AppSeedColors.defaultLight,
      brightness: Brightness.light,
      language: SettingsLanguage.english,
    ),
  ]) {
    testWidgets(
      'commentator display order preserves selection: ${config.name}',
      (tester) async {
        var order = BookSortOrder.catalog;
        final selections = <List<String>>[];
        await mount(
          tester,
          StatefulBuilder(
            builder: (context, setState) {
              return CommentatorsSelectionPanel(
                groups: groups,
                bookTitle: 'ספר הלימוד',
                selectedCommentators: const ['ספר מאוחר'],
                onSelectionChanged: selections.add,
                sortOrder: order,
                onSortOrderChanged: (value) => setState(() => order = value),
              );
            },
          ),
          size: Size(config.width, 900),
          seed: config.seed,
          brightness: config.brightness,
          language: config.language,
        );
        expect(
          tester.getTopLeft(find.text('ספר מאוחר')).dy,
          lessThan(tester.getTopLeft(find.text('ספר מוקדם')).dy),
        );
        await captureBookSortOrder(tester, '${config.name}-before');
        final menuLabel = config.language == SettingsLanguage.source
            ? 'מיון ספרים ומפרשים'
            : 'Sefer and mefaresh order';
        await tester.tap(find.byTooltip(menuLabel));
        await tester.pumpAndSettle();
        final chronologyLabel = config.language == SettingsLanguage.source
            ? 'לפי שנת פטירת המחברים'
            : "By authors' year of death";
        expect(find.text(chronologyLabel), findsOneWidget);
        await tester.tap(find.text(chronologyLabel));
        await tester.pumpAndSettle();
        expect(order, BookSortOrder.chronological);
        expect(
          tester.getTopLeft(find.text('ספר מוקדם')).dy,
          lessThan(tester.getTopLeft(find.text('הערות על ספר מוקדם')).dy),
        );
        expect(
          tester.getTopLeft(find.text('הערות על ספר מוקדם')).dy,
          lessThan(tester.getTopLeft(find.text('ספר מאוחר')).dy),
        );
        expect(
          tester.getTopLeft(find.text('ספר מאוחר')).dy,
          lessThan(tester.getTopLeft(find.text('ללא שנה')).dy),
        );
        expect(selections, isEmpty);
        expect(tester.takeException(), isNull);
        await captureBookSortOrder(tester, '${config.name}-after');
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(goldenPlatform),
    );
  }
}
