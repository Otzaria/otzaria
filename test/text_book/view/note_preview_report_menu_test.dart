import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/utils/book_note_report.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/utils/ui/context_menu_utils.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';

import '../../support/golden_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';

const _note =
    '<sup>ב</sup> הערת העורך על הגירסה בכתב יד: '
    'יש לקרוא את הדברים בהקשרם.';

Future<void> _openMenu(
  WidgetTester tester, {
  required double width,
  required double scale,
  required String mode,
  bool touch = false,
  String note = _note,
  bool dicta = true,
  Future<String?> Function(Book)? readSource,
  VoidCallback? onPreviewShown,
  void Function(String?)? onReportSelection,
}) async {
  // להערה אין הצעת תיקון; הפריט מוצג רק כשיש תיקון עצמי (ספר מדיקטה).
  final book = TextBook(title: 'חברותא על סוכה', categoryId: 7);
  ErrorReportHelper.debugReadBookSourceName =
      readSource ?? (_) async => dicta ? 'Dicta' : null;
  addTearDown(() => ErrorReportHelper.debugReadBookSourceName = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 640);
  addTearDown(tester.view.reset);
  final settings = StubSettingsBloc(
    SettingsState.initial().copyWith(
      commentatorsFontFamily: 'FrankRuhlCLM',
      commentatorsFontSize: 20,
    ),
  );
  addTearDown(settings.close);
  final scheme = AppThemeData.createColorScheme(
    mode == 'white' ? AppSeedColors.white : AppSeedColors.defaultLight,
    mode == 'dark' ? Brightness.dark : Brightness.light,
  );
  final theme = mode == 'dark'
      ? AppThemeData.dark(scheme, compactMenuMode: false)
      : AppThemeData.light(
          scheme,
          compactMenuMode: false,
          variant: mode == 'white'
              ? AppThemeVariant.white
              : AppThemeVariant.standard,
        );
  late BuildContext host;
  await tester.pumpWidget(
    BlocProvider<SettingsBloc>.value(
      value: settings,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        locale: const Locale('he', 'IL'),
        supportedLocales: const [Locale('he', 'IL')],
        localizationsDelegates: const [
          GlobalCupertinoLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              host = context;
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Text('חברותא על סוכה'),
              );
            },
          ),
        ),
      ),
    ),
  );
  final notes = (BookNotesBuilder()..add(1, 0, null, note)).build();
  final target = bookNotePreviewReportTarget(
    const [],
    'otzaria://book-note?line=1&note=0',
    bookNotes: notes,
  );
  final reportAction = ContextMenuUtils.bookNotePreviewReportAction(
    book: book,
    target: () => target,
  );
  LinkPreviewOverlay.showContent(
    host,
    globalPosition: Offset(width / 2, 130),
    contentBuilder: (_) => InlineBookNotePreviewContent(content: note),
    deferredSelectionAction: (previewContext, selection) {
      onReportSelection?.call(selection);
      return reportAction(previewContext, selection);
    },
  );
  await tester.pumpAndSettle();
  onPreviewShown?.call();
  final point = tester.getCenter(find.byType(InlineBookNotePreviewContent));
  if (touch) {
    final gesture = await tester.startGesture(point);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 20));
    await gesture.up();
    await tester.pumpAndSettle();
    return;
  }
  final mouse = await tester.createGesture(
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryButton,
  );
  await mouse.addPointer(location: point);
  try {
    await mouse.down(point);
    await tester.pump();
    await mouse.up();
    await tester.pumpAndSettle();
  } finally {
    await mouse.removePointer();
  }
}

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await loadGoldenFonts();
    await (FontLoader('FrankRuhlCLM')..addFont(
          rootBundle.load('fonts/FrankRuehlCLM-Medium.ttf'),
        ))
        .load();
  });
  tearDown(LinkPreviewOverlay.dismiss);

  testWidgets(
    'החזקה ראשונה במגע מציעה דיווח על הערת שוליים שלמה ב-Windows',
    (tester) async {
      final selections = <String?>[];
      await _openMenu(
        tester,
        width: 360,
        scale: 1.3,
        mode: 'light',
        touch: true,
        onReportSelection: selections.add,
      );
      expect(find.text('דווח על טעות בספר'), findsOneWidget);
      expect(selections, isNotEmpty);
      expect(selections, everyElement(isNull));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'ספר שאינו מדיקטה: אין בתפריט ההערה פריט דיווח שלעולם לא יצליח',
    (tester) async {
      await _openMenu(
        tester,
        width: 1100,
        scale: 1,
        mode: 'light',
        dicta: false,
      );
      expect(find.text('העתק'), findsOneWidget);
      expect(find.text('דווח על טעות בספר'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'ספר מדיקטה במצב לא מקוון: אין תיקון עצמי, ולכן אין פריט דיווח',
    (tester) async {
      await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
      addTearDown(
        () => Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false),
      );
      await _openMenu(tester, width: 1100, scale: 1, mode: 'light');
      expect(find.text('העתק'), findsOneWidget);
      expect(find.text('דווח על טעות בספר'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.android,
    TargetPlatform.iOS,
  ]) {
    testWidgets(
      'הפריט מופיע באותו תפריט כשהזיהוי של דיקטה מסתיים ($platform)',
      (tester) async {
        final source = Completer<String?>();
        var reads = 0;
        await _openMenu(
          tester,
          width: 1100,
          scale: 1,
          mode: 'light',
          touch: platform != TargetPlatform.windows,
          readSource: (_) {
            reads++;
            return source.future;
          },
          onPreviewShown: () => expect(reads, 0),
        );
        if (platform == TargetPlatform.windows) {
          expect(find.text('העתק'), findsOneWidget);
        }
        expect(find.text('דווח על טעות בספר'), findsNothing);
        expect(reads, 1);
        source.complete('Dicta');
        await tester.pumpAndSettle();
        expect(find.text('דווח על טעות בספר'), findsOneWidget);
        expect(reads, 1);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets(
    'תוצאה שהגיעה אחרי החלפת הערה אינה מציגה את הפעולה של התפריט הקודם',
    (tester) async {
      final source = Completer<String?>();
      await _openMenu(
        tester,
        width: 1100,
        scale: 1,
        mode: 'light',
        readSource: (_) => source.future,
      );
      await _openMenu(
        tester,
        width: 1100,
        scale: 1,
        mode: 'light',
        note: 'הערה אחרת',
        dicta: false,
      );
      source.complete('Dicta');
      await tester.pumpAndSettle();
      expect(find.text('העתק'), findsOneWidget);
      expect(find.text('דווח על טעות בספר'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final mode in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1100.0]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets(
          'תפריט דיווח מהערה נשאר בחלון: $mode/$width/$scale',
          (tester) async {
            await _openMenu(tester, width: width, scale: scale, mode: mode);
            expect(find.text('העתק'), findsOneWidget);
            final report = find.text('דווח על טעות בספר');
            expect(report, findsOneWidget);
            final bounds = tester.getRect(report);
            expect(bounds.left, greaterThanOrEqualTo(0));
            expect(bounds.right, lessThanOrEqualTo(width));
            expect(bounds.top, greaterThanOrEqualTo(0));
            expect(bounds.bottom, lessThanOrEqualTo(640));
            expect(tester.takeException(), isNull);
          },
          variant: TargetPlatformVariant.only(TargetPlatform.windows),
        );
      }
    }
  }
}
