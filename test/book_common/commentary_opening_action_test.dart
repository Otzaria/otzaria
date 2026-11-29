import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/commentary_opening_action.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';

import '../helpers/memory_settings_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    root = await Directory.systemTemp.createTemp('commentary-opening-dialog');
    AppPaths.debugOverrideDataRootPath(root.path);
  });

  tearDown(() async {
    await PerBookSettings.settle();
    AppPaths.debugOverrideDataRootPath(null);
    await root.delete(recursive: true);
  });

  Future<BuildContext> pumpHost(
    WidgetTester tester, {
    SettingsLanguage language = SettingsLanguage.hebrew,
    ThemeData? theme,
    double textScale = 1,
  }) async {
    late BuildContext opener;
    await tester.pumpWidget(
      SettingsTextScope(
        language: language,
        child: MaterialApp(
          theme: theme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
            ),
            child: child!,
          ),
          home: Directionality(
            textDirection: language == SettingsLanguage.hebrew
                ? TextDirection.rtl
                : TextDirection.ltr,
            child: Builder(
              builder: (context) {
                opener = context;
                return const Scaffold(body: SizedBox.expand());
              },
            ),
          ),
        ),
      ),
    );
    return opener;
  }

  Future<void> waitForIo(WidgetTester tester) async {
    await tester.runAsync(() async {
      await PerBookSettings.settle();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester,
    BuildContext context,
    Book book,
  ) async {
    await tester.runAsync(() async {
      buildCommentaryOpeningAction(context, book: book).onPressed!();
      await PerBookSettings.settle();
    });
    await tester.pumpAndSettle();
  }

  for (final book in <Book>[
    TextBook(title: 'ברכות'),
    PdfBook(title: 'ברכות PDF', path: '/berakhot.pdf'),
  ]) {
    testWidgets('${book.runtimeType}: שמירה, כיבוי מפורש וחזרה לירושה', (
      tester,
    ) async {
      final context = await pumpHost(tester);
      for (final choice in [true, false, null]) {
        await open(tester, context, book);
        expect(find.text(book.title), findsOneWidget);
        await tester.tap(
          find.byKey(
            ValueKey(
              choice == null
                  ? 'book-commentary-opening-inherit'
                  : 'book-commentary-opening',
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('שמור'));
        await waitForIo(tester);
        final saved = await tester.runAsync(
          () => PerBookSettings.loadDefaultCommentaryOpen(book),
        );
        expect(saved, choice);
        expect(find.byType(AppDialog), findsNothing);
      }
    });
  }

  testWidgets('הבחירה השמורה מוצגת וביטול אינו משנה אותה', (tester) async {
    final book = TextBook(title: 'ברכות');
    await tester.runAsync(
      () => PerBookSettings.setDefaultCommentaryOpen(book, false),
    );
    final context = await pumpHost(tester);
    await open(tester, context, book);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    expect(
      tester.widget<FilterChip>(find.byType(FilterChip)).selected,
      isFalse,
    );
    await tester.tap(find.byKey(const ValueKey('book-commentary-opening')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ביטול'));
    await waitForIo(tester);
    expect(
      await tester.runAsync(
        () => PerBookSettings.loadDefaultCommentaryOpen(book),
      ),
      isFalse,
    );
  });

  testWidgets('אנגלית מתרגמת את הפעולה, ההסבר, המתג והירושה', (tester) async {
    final context = await pumpHost(tester, language: SettingsLanguage.english);
    final book = TextBook(title: 'ברכות');
    expect(
      buildCommentaryOpeningAction(context, book: book).tooltip,
      'Opening meforshim for this Sefer',
    );
    await open(tester, context, book);
    expect(find.text('Opening meforshim for this Sefer'), findsOneWidget);
    expect(
      find.textContaining('This choice applies the next time'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('book-commentary-opening')));
    await tester.pumpAndSettle();
    for (final label in [
      'Use the general setting',
      'Open automatically',
    ]) {
      expect(find.text(label), findsWidgets);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('callback ישן אחרי פירוק הקורא אינו פותח דיאלוג', (tester) async {
    final context = await pumpHost(tester);
    final action = buildCommentaryOpeningAction(
      context,
      book: TextBook(title: 'ספר'),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    action.onPressed!();
    await waitForIo(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(AppDialog), findsNothing);
  });

  for (final global in [true, false]) {
    testWidgets('ניתוק ירושה שומר בחירה מפורשת בלי להפוך כללי=$global', (
      tester,
    ) async {
      await Settings.setValue<bool>(
        SettingsRepository.keyDefaultCommentaryOpen,
        global,
      );
      final context = await pumpHost(tester);
      final book = TextBook(title: 'ברכות');
      await open(tester, context, book);
      expect(tester.widget<Switch>(find.byType(Switch)).value, global);
      expect(
        tester.widget<FilterChip>(find.byType(FilterChip)).selected,
        isTrue,
      );
      await tester.tap(
        find.byKey(const ValueKey('book-commentary-opening-inherit')),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch)).value, global);
      await tester.tap(find.text('שמור'));
      await waitForIo(tester);
      expect(
        await tester.runAsync(
          () => PerBookSettings.loadDefaultCommentaryOpen(book),
        ),
        global,
      );
    });
  }

  for (final brightness in [Brightness.light, Brightness.dark]) {
    for (final width in [360.0, 1000.0]) {
      testWidgets('דיאלוג RTL ברוחב $width, ערכה $brightness וטקסט 1.3', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final context = await pumpHost(
          tester,
          textScale: 1.3,
          theme: AppThemeData.light(
            AppThemeData.createColorScheme(
              AppSeedColors.defaultLight,
              brightness,
            ),
            compactMenuMode: false,
          ),
        );
        await open(tester, context, TextBook(title: 'ברכות'));
        expect(tester.takeException(), isNull);
        expect(find.byType(Switch), findsOneWidget);
        await tester.tap(find.text('ביטול'));
        await waitForIo(tester);
      });
    }
  }

  testWidgets('דיאלוג בערכת לבן ברוחב 360 וטקסט 1.3', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final context = await pumpHost(
      tester,
      textScale: 1.3,
      theme: AppThemeData.light(
        AppThemeData.createColorScheme(AppSeedColors.white, Brightness.light),
        compactMenuMode: false,
        variant: AppThemeVariant.white,
      ),
    );
    await open(tester, context, TextBook(title: 'ברכות'));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('ביטול'));
    await waitForIo(tester);
  });

  testWidgets('פירוק בזמן קריאת ההעדפה אינו פותח דיאלוג מאוחר', (tester) async {
    final context = await pumpHost(tester);
    final book = TextBook(title: 'ספר');
    final gate = Completer<void>();
    Future<void>? pending;
    await tester.runAsync(() async {
      unawaited(
        PerBookSettings.runLockedForKey(
          PerBookSettings.bookKey(book),
          () => gate.future,
        ),
      );
      pending = showCommentaryOpeningDialog(context: context, book: book);
    });
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      gate.complete();
      await pending;
    });
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(AppDialog), findsNothing);
  });
}
