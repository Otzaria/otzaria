import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tools/shamor_zachor/models/book_model.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tools/shamor_zachor/screens/book_detail_screen.dart';
import 'package:otzaria/tools/shamor_zachor/screens/shamor_zachor_main_screen.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:provider/provider.dart';

import '../helpers/mishnah_tracking_fixture.dart';

class _Catalog extends ShamorZachorDataProvider {
  _Catalog(this.book);
  BookDetails book;

  void replace(BookDetails value) {
    book = value;
    notifyListeners();
  }

  @override
  bool get hasData => true;
  @override
  bool get isLoading => false;
  @override
  Future<void> ensureLoaded() async {}
  @override
  Map<String, BookCategory> get allBookData => {
    'משנה': BookCategory(
      name: 'משנה',
      contentType: 'משנה',
      books: {'משנה ברכות': book},
      defaultStartPage: 0,
      isCustom: false,
      sourceFile: 'fixture',
    ),
  };
  @override
  (BookDetails, String, String)? getBookById(int id) =>
      id == book.id ? (book, 'משנה ברכות', 'משנה') : null;
  @override
  BookDetails? getBookDetails(String categoryName, String bookName) =>
      categoryName == 'משנה' && bookName == 'משנה ברכות' ? book : null;
}

class _SettingsBloc extends Cubit<SettingsState> implements SettingsBloc {
  _SettingsBloc() : super(SettingsState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _finish(WidgetTester tester, Future<void> future) async {
  var complete = false;
  Object? failure;
  StackTrace? failureStack;
  future.then(
    (_) => complete = true,
    onError: (Object error, StackTrace stack) {
      failure = error;
      failureStack = stack;
      complete = true;
    },
  );
  for (var frame = 0; frame < 30 && !complete; frame++) {
    await tester.pump(Duration.zero);
  }
  expect(complete, isTrue, reason: 'In-memory fixture work must finish');
  if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
}

class _Harness {
  _Harness(this.cache)
    : data = _Catalog(mishnahBookFixture()),
      progress = ShamorZachorProgressProvider(),
      settings = _SettingsBloc();

  final MishnahProgressCache cache;
  final _Catalog data;
  final ShamorZachorProgressProvider progress;
  final _SettingsBloc settings;

  Future<void> pump(
    WidgetTester tester, {
    required bool main,
    required Size size,
    required SettingsLanguage language,
    required Brightness brightness,
    required double scale,
    required bool white,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await progress.ensureLoaded();
    final scheme = AppThemeData.createColorScheme(
      white
          ? AppSeedColors.white
          : brightness == Brightness.dark
          ? AppSeedColors.defaultDark
          : AppSeedColors.defaultLight,
      brightness,
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ShamorZachorDataProvider>.value(value: data),
          ChangeNotifierProvider<ShamorZachorProgressProvider>.value(
            value: progress,
          ),
          BlocProvider<SettingsBloc>.value(value: settings),
        ],
        child: SettingsTextScope(
          language: language,
          child: MaterialApp(
            theme: brightness == Brightness.dark
                ? AppThemeData.dark(scheme, compactMenuMode: false)
                : AppThemeData.light(
                    scheme,
                    compactMenuMode: false,
                    variant: white
                        ? AppThemeVariant.white
                        : AppThemeVariant.standard,
                  ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: Directionality(
                textDirection: language.textDirection,
                child: child!,
              ),
            ),
            home: Scaffold(
              body: main
                  ? const ShamorZachorMainScreen()
                  : const BookDetailScreen(
                      topLevelCategoryKey: 'משנה',
                      bookName: 'משנה ברכות',
                      bookId: 42,
                    ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (main) {
      await tester.tap(find.text('משנה ברכות'));
      await tester.pumpAndSettle();
      expect(find.byType(BookDetailScreen), findsOneWidget);
    }
  }

  Future<void> close(WidgetTester tester) async {
    cache.releaseFlush();
    try {
      try {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
      } finally {
        await _finish(tester, settings.close());
      }
    } finally {
      try {
        progress.dispose();
      } finally {
        try {
          data.dispose();
        } finally {
          tester.view.reset();
        }
      }
    }
  }
}

void main() {
  late MishnahProgressCache cache;

  setUp(() async {
    cache = MishnahProgressCache();
    await Settings.init(cacheProvider: cache);
    await Settings.setValue('sz:sidebar_visible', false);
    await Settings.setValue(
      'sz:progress_by_id',
      jsonEncode({
        '42': {
          '0': {'learn': true},
        },
      }),
    );
  });

  Future<void> scenario(
    WidgetTester tester,
    Future<void> Function(_Harness) body, {
    bool main = false,
    Size size = const Size(1200, 900),
    SettingsLanguage language = SettingsLanguage.source,
    Brightness brightness = Brightness.light,
    double scale = 1,
    bool white = false,
  }) async {
    final harness = _Harness(cache);
    try {
      await harness.pump(
        tester,
        main: main,
        size: size,
        language: language,
        brightness: brightness,
        scale: scale,
        white: white,
      );
      await body(harness);
    } finally {
      await harness.close(tester);
    }
  }

  Future<void> openConsent(WidgetTester tester) async {
    await tester.ensureVisible(find.byKey(const ValueKey('mishnah-enable')));
    await tester.tap(find.byKey(const ValueKey('mishnah-enable')));
    await tester.pumpAndSettle();
    expect(find.text('מעבר למעקב לפי משניות'), findsOneWidget);
  }

  Future<void> confirm(WidgetTester tester) async {
    await openConsent(tester);
    await tester.tap(find.text('הפעל מעקב לפי משניות'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'chapter default and cancelled opt-in preserve the exact saved record',
    (tester) async {
      await scenario(tester, (h) async {
        final before = cache.storedBooks;
        expect(find.text('פרק א'), findsOneWidget);
        expect(find.text('פרק ב'), findsOneWidget);
        expect(find.text('משנה א'), findsNothing);
        await openConsent(tester);
        await tester.tap(find.text('ביטול'));
        await tester.pumpAndSettle();
        expect(cache.storedBooks, before);
        expect(
          h.progress.bookDetailsForTracking(h.data.book).tracksMishnayot,
          isFalse,
        );
        expect(find.byKey(const ValueKey('mishnah-enable')), findsOneWidget);
      });
    },
  );

  testWidgets('Escape cancels conversion without changing chapter progress', (
    tester,
  ) async {
    await scenario(tester, (h) async {
      final before = cache.storedBooks;
      await openConsent(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('מעבר למעקב לפי משניות'), findsNothing);
      expect(cache.storedBooks, before);
      expect(
        h.progress.bookDetailsForTracking(h.data.book).tracksMishnayot,
        isFalse,
      );
      expect(find.byKey(const ValueKey('mishnah-enable')), findsOneWidget);
    });
  });

  testWidgets('Enter on focused Cancel preserves the saved chapter record', (
    tester,
  ) async {
    await scenario(tester, (h) async {
      final before = cache.storedBooks;
      await openConsent(tester);
      final cancelFocus = Focus.of(tester.element(find.text('ביטול')));
      cancelFocus.requestFocus();
      await tester.pump();
      expect(cancelFocus.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('מעבר למעקב לפי משניות'), findsNothing);
      expect(cache.storedBooks, before);
      expect(
        h.progress.bookDetailsForTracking(h.data.book).tracksMishnayot,
        isFalse,
      );
      expect(find.byKey(const ValueKey('mishnah-enable')), findsOneWidget);
    });
  });

  testWidgets(
    'confirmed mode starts collapsed and supports individual and whole-chapter marking',
    (tester) async {
      await scenario(tester, (h) async {
        await confirm(tester);
        final book = h.progress.bookDetailsForTracking(h.data.book);
        expect(book.tracksMishnayot, isTrue);
        expect(book.totalLearnableItems, 8);
        expect(find.text('משנה א'), findsNothing);
        await tester.ensureVisible(find.byKey(const ValueKey('chapter:א')));
        await tester.tap(find.text('פרק א'));
        await tester.pumpAndSettle();
        expect(find.text('משנה ה'), findsOneWidget);
        final row = find
            .ancestor(of: find.text('משנה ג'), matching: find.byType(Row))
            .first;
        final checkbox = find
            .descendant(of: row, matching: find.byType(Checkbox))
            .first;
        await tester.tap(checkbox);
        await tester.pumpAndSettle();
        for (var index = 0; index < 5; index++) {
          expect(
            h.progress
                .getProgressForItemById(42, index, bookDetails: book)
                .learn,
            index != 2,
          );
        }
        final secondChapter = find.byKey(const ValueKey('chapter:ב'));
        await tester.ensureVisible(secondChapter);
        await tester.tap(
          find
              .descendant(of: secondChapter, matching: find.byType(Checkbox))
              .first,
        );
        await tester.pumpAndSettle();
        for (var index = 5; index < 8; index++) {
          expect(
            h.progress
                .getProgressForItemById(42, index, bookDetails: book)
                .learn,
            isTrue,
          );
        }
        expect(h.progress.getLearnProgressPercentageById(42, book), 7 / 8);
        expect(tester.takeException(), isNull);
      });
    },
  );

  testWidgets(
    'write failure keeps retry reachable inside the real main screen',
    (tester) async {
      await scenario(tester, (h) async {
        cache.failFlush = true;
        await confirm(tester);
        expect(h.progress.error, isNull);
        expect(h.progress.mishnahWriteError(42), isNotNull);
        expect(find.byType(ShamorZachorMainScreen), findsOneWidget);
        expect(find.byType(BookDetailScreen), findsOneWidget);
        expect(find.text('שגיאה בטעינת הנתונים'), findsNothing);
        expect(
          find.byKey(const ValueKey('mishnah-write-error')),
          findsOneWidget,
        );
        final candidate = cache.storedBooks['42'];
        cache.failFlush = false;
        await tester.ensureVisible(find.byKey(const ValueKey('mishnah-retry')));
        await tester.tap(find.byKey(const ValueKey('mishnah-retry')));
        await tester.pumpAndSettle();
        expect(cache.storedBooks['42'], candidate);
        expect(
          h.progress.bookDetailsForTracking(h.data.book).tracksMishnayot,
          isTrue,
        );
        expect(find.byKey(const ValueKey('mishnah-write-error')), findsNothing);
        expect(tester.takeException(), isNull);
      }, main: true);
    },
  );

  testWidgets(
    'conflict before pending exposes reload instead of a no-op retry',
    (tester) async {
      await scenario(tester, (h) async {
        await openConsent(tester);
        await Settings.setValue(
          'sz:progress_by_id',
          jsonEncode({
            '42': {
              '1': {'review1': true},
            },
          }),
        );
        final replacement = cache.storedBooks;
        await tester.tap(find.text('הפעל מעקב לפי משניות'));
        await tester.pumpAndSettle();
        expect(h.progress.mishnahWriteError(42), isNotNull);
        expect(h.progress.hasPendingMishnahWrite(42), isFalse);
        expect(find.byKey(const ValueKey('mishnah-retry')), findsNothing);
        await tester.ensureVisible(
          find.byKey(const ValueKey('mishnah-reload')),
        );
        final writes = cache.progressWrites;
        await tester.tap(find.byKey(const ValueKey('mishnah-reload')));
        await tester.pumpAndSettle();
        expect(cache.progressWrites, writes);
        expect(cache.storedBooks, replacement);
        expect(h.progress.mishnahWriteError(42), isNull);
        expect(h.progress.getProgressForItemById(42, 1).review1, isTrue);
      });
    },
  );

  testWidgets('unknown record cannot fall back to chapter checkboxes', (
    tester,
  ) async {
    const record = {
      'format': 'mishnah-v999',
      '0': {'learn': true},
    };
    await Settings.setValue('sz:progress_by_id', jsonEncode({'42': record}));
    await scenario(tester, (h) async {
      expect(
        find.byKey(const ValueKey('mishnah-tracking-unavailable')),
        findsOneWidget,
      );
      expect(find.byType(Checkbox), findsNothing);
      final writes = cache.progressWrites;
      await tester.tap(find.byKey(const ValueKey('mishnah-reload')));
      await tester.pumpAndSettle();
      expect(cache.progressWrites, writes);
      expect(cache.storedBooks['42'], record);
      expect(find.byType(Checkbox), findsNothing);
    });
  });

  testWidgets(
    'catalog replacement while consent is open cannot convert the replacement',
    (tester) async {
      await scenario(tester, (h) async {
        await openConsent(tester);
        final before = cache.storedBooks;
        h.data.replace(mishnahBookFixture(bookRef: 'משנה שבת'));
        await tester.pump();
        await tester.tap(find.text('הפעל מעקב לפי משניות'));
        await tester.pumpAndSettle();
        expect(cache.storedBooks, before);
        expect(
          h.progress.bookDetailsForTracking(h.data.book).tracksMishnayot,
          isFalse,
        );
        expect(tester.takeException(), isNull);
      });
    },
  );

  testWidgets('unmount during consent leaves chapter storage unchanged', (
    tester,
  ) async {
    await scenario(tester, (h) async {
      await openConsent(tester);
      final before = cache.storedBooks;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(cache.storedBooks, before);
      expect(h.progress.hasPendingMishnahWrite(42), isFalse);
      expect(tester.takeException(), isNull);
    });
  });

  for (final language in SettingsLanguage.values) {
    for (final theme in ['light', 'dark', 'white']) {
      testWidgets(
        'compact controls remain reachable at 360 and 1.3: $language/$theme',
        (tester) async {
          await scenario(
            tester,
            (h) async {
              final enable = find.byKey(const ValueKey('mishnah-enable'));
              await tester.ensureVisible(enable);
              expect(enable.hitTestable(), findsOneWidget);
              final rect = tester.getRect(enable);
              expect(rect.left, greaterThanOrEqualTo(0));
              expect(rect.right, lessThanOrEqualTo(360));
              final expected = language == SettingsLanguage.english
                  ? 'Individual Mishnah tracking'
                  : 'מעקב לפי משניות';
              expect(tester.widget<ActionButton>(enable).text, expected);
              await tester.tap(enable);
              await tester.pumpAndSettle();
              final confirmLabel = language == SettingsLanguage.english
                  ? 'Enable Mishnah tracking'
                  : 'הפעל מעקב לפי משניות';
              expect(find.text(confirmLabel).hitTestable(), findsOneWidget);
              final button = tester.getRect(find.text(confirmLabel));
              expect(button.left, greaterThanOrEqualTo(0));
              expect(button.right, lessThanOrEqualTo(360));
              expect(tester.takeException(), isNull);
            },
            size: const Size(360, 640),
            scale: 1.3,
            language: language,
            brightness: theme == 'dark' ? Brightness.dark : Brightness.light,
            white: theme == 'white',
          );
        },
      );
    }
  }
}
