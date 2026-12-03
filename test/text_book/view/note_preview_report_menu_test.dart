import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/utils/book_note_report.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/utils/ui/context_menu_utils.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';

import '../../support/golden_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';

const _captureKey = ValueKey('note-preview-report-capture');
const _note =
    '<sup>ב</sup> הערת העורך על הגירסה בכתב יד: '
    'יש לקרוא את הדברים בהקשרם.';

Future<void> _openMenu(
  WidgetTester tester, {
  required double width,
  required double scale,
  required String mode,
  bool includeReport = true,
}) async {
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
      child: RepaintBoundary(
        key: _captureKey,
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
    ),
  );
  final notes = (BookNotesBuilder()..add(1, 0, null, _note)).build();
  final target = bookNotePreviewReportTarget(
    const [],
    'otzaria://book-note?line=1&note=0',
    bookNotes: notes,
  );
  LinkPreviewOverlay.showContent(
    host,
    globalPosition: Offset(width / 2, 130),
    contentBuilder: (_) => const InlineBookNotePreviewContent(content: _note),
    additionalSelectionActions: includeReport
        ? (previewContext, selection) =>
              ContextMenuUtils.bookNotePreviewReportActions(
                context: previewContext,
                book: TextBook(title: 'חברותא על סוכה', categoryId: 7),
                target: target,
                selectedText: selection,
              )
        : null,
  );
  await tester.pumpAndSettle();
  final mouse = await tester.createGesture(
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryButton,
  );
  final point = tester.getCenter(find.byType(InlineBookNotePreviewContent));
  await mouse.addPointer(location: point);
  addTearDown(mouse.removePointer);
  await mouse.down(point);
  await tester.pump();
  await mouse.up();
  await tester.pumpAndSettle();
}

void main() {
  final capture = Platform.environment['ISSUE5891_SCREENSHOT'];
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await loadGoldenFonts();
    await (FontLoader('FrankRuhlCLM')..addFont(
          rootBundle.load('fonts/FrankRuehlCLM-Medium.ttf'),
        ))
        .load();
  });
  tearDown(LinkPreviewOverlay.dismiss);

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

  testWidgets(
    'צילום חלונית ההערה ותפריט ההקשר האמיתיים',
    (tester) async {
      await _openMenu(
        tester,
        width: 360,
        scale: 1.3,
        mode: 'light',
        includeReport: capture != 'before',
      );
      expect(
        find.text('דווח על טעות בספר'),
        capture == 'before' ? findsNothing : findsOneWidget,
      );
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(_captureKey),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('docs/screenshots/issue-5891/$capture.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      expect(tester.takeException(), isNull);
    },
    skip: capture == null,
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
