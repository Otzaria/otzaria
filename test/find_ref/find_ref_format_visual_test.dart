import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';

import 'helpers/find_ref_format_harness.dart';

void main() {
  setUpAll(setUpFormatTests);
  setUp(resetFormatTest);

  for (final appearance in ['light', 'dark', 'white']) {
    for (final mobile in [false, true]) {
      final name = (mobile ? 'mobile-' : 'desktop-') + appearance;
      formatTestWidgets(
        'איתור מקורות RTL טקסט 1.3 — $name',
        (tester) async {
          await Settings.setValue<String>(
            SettingsRepository.keyTalmudBavliOpenFormat,
            'pdf',
          );
          final genesis = formatPair();
          final bavli = formatPair(title: 'ברכות', id: 102, bavli: true);
          final textOnly = formatPair(title: 'משנה תורה הלכות שבת', id: 103);
          textOnly.category.books.remove(textOnly.pdf);
          final tabs = await showFormatResults(
            tester,
            results: [
              formatRef(genesis),
              formatRef(bavli),
              formatRef(textOnly),
            ],
            library: Library(
              categories: [genesis.category, bavli.category, textOnly.category],
            ),
            size: Size(mobile ? 360 : 1200, 800),
            appearance: appearance,
          );
          expect(find.text(formatRef(genesis).reference), findsOneWidget);
          expect(find.text(formatRef(bavli).reference), findsOneWidget);
          expect(find.text(formatRef(textOnly).reference), findsOneWidget);
          expect(tester.takeException(), isNull);
          final phase = Platform.environment['ISSUE6435_SCREENSHOT_PHASE'];
          if (phase != 'before') {
            final pdf = find.byTooltip('פתח בתצוגת PDF');
            final text = find.byTooltip('פתח בתצוגת טקסט');
            await pumpFormatUntil(
              tester,
              () => pdf.evaluate().length == 1 && text.evaluate().length == 1,
            );
            for (final action in [pdf, text]) {
              expect(action.hitTestable(), findsOneWidget);
              expect(
                tester.getSize(action).height,
                greaterThanOrEqualTo(mobile ? 48 : 40),
              );
            }
          }
          if (phase != null) {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(formatCaptureKey),
            );
            await tester.runAsync(() async {
              final image = await boundary.toImage(pixelRatio: 1);
              try {
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                final file = File(
                  'docs/screenshots/issue-6435/$phase/$name.png',
                );
                await file.parent.create(recursive: true);
                await file.writeAsBytes(bytes!.buffer.asUint8List());
              } finally {
                image.dispose();
              }
            });
          }
          if (phase != 'before') {
            await tester.tap(find.byTooltip('פתח בתצוגת PDF'));
            await pumpFormatUntil(tester, () => tabs.opens.isNotEmpty);
            final tab = tabs.opens.single.tab as PdfBookTab;
            expect(tab.book, same(genesis.pdf));
            expect(tab.pageNumber, 7);
          }
        },
        variant: TargetPlatformVariant.only(
          mobile ? TargetPlatform.android : TargetPlatform.windows,
        ),
      );
    }
  }
}
