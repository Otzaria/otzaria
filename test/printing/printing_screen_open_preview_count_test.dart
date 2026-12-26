import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';

import '../helpers/memory_settings_cache.dart';
import '../helpers/printing_raster_idle.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;
}

final _bookText = [
  '<h1>תהילים</h1>',
  '<h2>פרק א</h2>',
  for (var i = 1; i <= 20; i++) 'א$i',
  '<h2>פרק ב</h2>',
  for (var i = 1; i <= 20; i++) 'ב$i',
];

const _commentator = 'רש"י על תהילים';

class _Repository extends Fake implements SeforimRepository {
  _Repository(this.level);

  final int level;

  @override
  Future<BookProtectionTables> getBookProtectionTables() async => (
    levels: {7: level},
    banners: <int, String>{},
    booksByTitle: <String, List<({int id, int? categoryId})>>{},
  );
}

final _toc = [
  TocEntry(text: 'תהילים', index: 0, level: 1),
  TocEntry(text: 'פרק א', index: 1, level: 2),
  TocEntry(text: 'פרק ב', index: 22, level: 2),
];

void main() {
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (_) async => '/tmp');
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
  });

  Future<int> openAndCountProductions(
    WidgetTester tester, {
    required int commentatorLevel,
    Duration? protectionDelay = const Duration(milliseconds: 600),
    Duration step = const Duration(milliseconds: 50),
    Completer<SeforimRepository?>? attachedProtection,
  }) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var productions = 0;
    PrintingScreen.debugOnPrintBlocks = (_) => productions++;
    addTearDown(() => PrintingScreen.debugOnPrintBlocks = null);
    // ההגבלה של המפרש נקראת מהמאגר אחרי שהתצוגה המקדימה כבר החלה.
    var attachedLookups = 0;
    BookProtectionRepository.instance.debugRepositoryFor = (source) {
      if (source.isAttached && attachedProtection != null) {
        return attachedLookups++ == 0
            ? attachedProtection.future
            : Future.value(_Repository(0));
      }
      return protectionDelay == null
          ? Future.value(_Repository(commentatorLevel))
          : Future.delayed(
              protectionDelay,
              () => _Repository(commentatorLevel),
            );
    };
    addTearDown(BookProtectionRepository.instance.debugReset);
    final settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial(),
    );
    await tester.pumpWidget(
      RepositoryProvider<SettingsRepository>.value(
        value: _FakeSettingsRepository(),
        child: BlocProvider<SettingsBloc>.value(
          value: settingsBloc,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(0.5)),
              child: child!,
            ),
            home: PrintingScreen(
              data: Future.value(_bookText.join('\n')),
              bookId: 'תהילים',
              startLine: 1,
              tableOfContents: _toc,
              protection: BookProtection.none,
              activeCommentators: const [_commentator],
              initialIncludeCommentaries: true,
              links: [
                Link(
                  heRef: 'רש"י על תהילים א, א',
                  index1: 30,
                  path2: _commentator,
                  index2: 1,
                  connectionType: 'commentary',
                  targetBookId: 7,
                ),
                if (attachedProtection != null)
                  Link(
                    heRef: 'רש"י על תהילים א, ב',
                    index1: 31,
                    path2: _commentator,
                    index2: 1,
                    index2End: 41,
                    connectionType: 'commentary',
                    targetBookId: 7,
                    targetSource: BookSource.attached('other-edition'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(step);
    }
    if (attachedProtection != null) {
      final renderedPage = find.byWidgetPredicate(
        (widget) => widget is RawImage && widget.image != null,
      );
      for (var i = 0; i < 500 && renderedPage.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(step);
      }
      expect(renderedPage, findsWidgets);
      expect(attachedLookups, greaterThanOrEqualTo(2));
      expect(productions, 1);
      attachedProtection.complete(_Repository(2));
      for (var i = 0; i < 500 && productions < 2; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(step);
      }
    }
    await tester.pumpWidget(const SizedBox());
    await drainPrintingRasterQueue(tester);
    return productions;
  }

  testWidgets('הגבלה שנטענה באיחור ואינה משנה את הפלט — הפקה אחת', (
    tester,
  ) async {
    expect(await openAndCountProductions(tester, commentatorLevel: 0), 1);
  });

  testWidgets('הגבלת הדפסה שנטענה באיחור — התצוגה המקדימה מופקת מחדש', (
    tester,
  ) async {
    expect(await openAndCountProductions(tester, commentatorLevel: 2), 2);
  });

  testWidgets('הגבלה שנטענה לפני התצוגה המקדימה — ההפקה אינה ממתינה לטיימר', (
    tester,
  ) async {
    // 40 צעדים של 5 ms מדומים: טיימר הרענון (250 ms) אינו יורה.
    expect(
      await openAndCountProductions(
        tester,
        commentatorLevel: 0,
        protectionDelay: null,
        step: const Duration(milliseconds: 5),
      ),
      1,
    );
  });

  testWidgets('מכסה מאוחרת למהדורה מצורפת בעלת אותה כותרת מרעננת את התצוגה', (
    tester,
  ) async {
    expect(
      await openAndCountProductions(
        tester,
        commentatorLevel: 2,
        protectionDelay: null,
        attachedProtection: Completer<SeforimRepository?>(),
      ),
      2,
    );
  });
}
