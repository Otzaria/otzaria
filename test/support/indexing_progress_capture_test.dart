import 'package:otzaria/indexing/models/pdf_indexing_progress.dart';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/indexing/indexing_work_status.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/work_status/work_status_cubit.dart';
import 'package:otzaria/work_status/work_status_overlay.dart';

import 'golden_fonts.dart';

void main() {
  final output = Platform.environment['OTZARIA_INDEXING_UI_CAPTURE_OUT'];
  for (final compact in [false, true]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'indexing progress capture ${compact ? 'compact' : 'desktop'} ${brightness.name}',
        (tester) async {
          debugDefaultTargetPlatformOverride = goldenPlatform;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(compact ? 360 : 900, 360);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          await loadGoldenFonts();

          final cubit = WorkStatusCubit();
          addTearDown(cubit.close);
          final boundaryKey = GlobalKey();
          final scheme = AppThemeData.createColorScheme(
            brightness == Brightness.light
                ? AppSeedColors.defaultLight
                : AppSeedColors.defaultDark,
            brightness,
          );
          final theme = brightness == Brightness.light
              ? AppThemeData.light(scheme, compactMenuMode: compact)
              : AppThemeData.dark(scheme, compactMenuMode: compact);

          for (final capture in ['before', 'after', 'retry']) {
            final after = capture != 'before';
            final retry = capture == 'retry';
            cubit.upsert(
              indexingWorkStatusItem(
                IndexingInProgress(
                  booksProcessed: 7,
                  totalBooks: 12,
                  pdfPagesProcessed: retry
                      ? 2
                      : after
                      ? 23
                      : null,
                  pdfTotalPages: retry
                      ? 5
                      : after
                      ? 120
                      : null,
                  pdfPhase: retry
                      ? PdfIndexingPhase.retry
                      : PdfIndexingPhase.extraction,
                ),
                onTogglePause: () {},
                onToggleEconomy: () {},
              ),
            );
            await tester.pumpWidget(
              BlocProvider.value(
                value: cubit,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: theme,
                  locale: const Locale('he', 'IL'),
                  supportedLocales: const [Locale('he', 'IL')],
                  localizationsDelegates: GlobalMaterialLocalizations.delegates,
                  home: RepaintBoundary(
                    key: boundaryKey,
                    child: const Scaffold(
                      body: Stack(children: [WorkStatusOverlay()]),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(find.text('אינדוקס ספרים'), findsOneWidget);
            expect(find.text('השהה'), findsOneWidget);
            expect(
              find.textContaining(
                retry ? 'ניסיון חוזר לחילוץ PDF' : 'חילוץ PDF ברקע',
              ),
              after ? findsOneWidget : findsNothing,
            );
            expect(
              Directionality.of(tester.element(find.byType(WorkStatusOverlay))),
              TextDirection.rtl,
            );
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final name =
                '$capture-${compact ? 'compact' : 'desktop'}-${brightness.name}.png';
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              try {
                final data = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                final file = File('$output/$name');
                await file.parent.create(recursive: true);
                await file.writeAsBytes(data!.buffer.asUint8List());
              } finally {
                image.dispose();
              }
            });
          }
          await tester.pumpWidget(const SizedBox.shrink());
          debugDefaultTargetPlatformOverride = null;
        },
        skip: output == null,
      );
    }
  }
}
