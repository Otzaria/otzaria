import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/book_source_dialog.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/migration/models/author.dart' as database;
import 'package:otzaria/migration/models/book.dart' as database;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/services/book_details_service.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tools/biographies/data/author_biography_links.dart';

import '../../tools/biographies_codec_test.dart'
    show encodeBundle, samplePayload;

const _catalogName = 'מחבר הקטלוג';
const _fullName = 'רבי מחבר ב״ר אביו לדוגמה זצ״ל [בעל ספר הבדיקה]';
const _years = 'ה׳תק״ס–ה׳תר״ל';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('author_display_');
    AppPaths.debugOverrideDataRootPath(root.path);
  });

  tearDown(() async {
    AppPaths.debugOverrideDataRootPath(null);
    await root.delete(recursive: true);
  });

  Future<void> writeSources(
    WidgetTester tester, {
    required bool biography,
  }) async {
    await tester.runAsync(() async {
      final payload = samplePayload();
      final id = (payload['entries'] as List).first['id'] as String;
      await File('${root.path}/biographies-app.json.gz')
          .writeAsBytes(encodeBundle(payload));
      await File('${root.path}/${AuthorBiographyLinks.fileName}').writeAsString(
        jsonEncode({
          'version': 1,
          'authors': {if (biography) _catalogName: id},
          'displayDetails': {
            _catalogName: {
              'fullName': _fullName,
              'years': _years,
              'sourceKey': 'reviewed-author',
            },
          },
        }),
      );
    });
  }

  Future<void> open(
    WidgetTester tester, {
    bool official = true,
    ThemeData? theme,
    double textScale = 1,
  }) async {
    final book = TextBook(title: 'ספר הבדיקה', author: _catalogName);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        locale: const Locale('he', 'IL'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('he', 'IL')],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Builder(
          builder: (context) {
            return TextButton(
              onPressed: () => showBookDetailsDialog(
                context,
                book,
                information: BookInformation(
                  book: book,
                  databaseBook: const database.Book(
                    categoryId: 1,
                    sourceId: 1,
                    title: 'ספר הבדיקה',
                    authors: [database.Author(name: _catalogName)],
                  ),
                  source: 'Sefaria',
                  generation: null,
                  hasOfficialAuthorRecords: official,
                  fileDetails: const {
                    'נתיב הקובץ': BookDetailsService.bookNotFoundText,
                  },
                ),
              ),
              child: const Text('open'),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> loadDetails(WidgetTester tester) async {
    for (var i = 0; i < 50 && find.text(_fullName).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(
          const Duration(milliseconds: 10),
        ),
      );
      await tester.pump();
    }
  }

  for (final biography in [true, false]) {
    testWidgets(
      'official author uses the supplied record (biography=$biography)',
      (tester) async {
        await writeSources(tester, biography: biography);
        await open(tester);
        await loadDetails(tester);

        expect(find.text(_fullName), findsOneWidget);
        expect(find.text('[$_years]'), findsOneWidget);
        expect(find.text(_catalogName), findsOneWidget);
        if (!biography) {
          expect(find.byType(ExpansionTile), findsNothing);
          expect(find.text('לביוגרפיה המלאה'), findsNothing);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }

  testWidgets('an unrelated catalog name never enriches a private source', (
    tester,
  ) async {
    await writeSources(tester, biography: true);
    await open(tester, official: false);
    await loadDetails(tester);
    expect(find.text(_catalogName), findsOneWidget);
    expect(find.text(_fullName), findsNothing);
    expect(find.text('[$_years]'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  for (final (themeName, seed, brightness) in [
    ('light', AppSeedColors.defaultLight, Brightness.light),
    ('dark', AppSeedColors.defaultDark, Brightness.dark),
    ('white', AppSeedColors.white, Brightness.light),
  ]) {
    for (final width in [360.0, 1000.0]) {
      testWidgets('author details fit $themeName RTL at $width and text 1.3', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 740);
        addTearDown(tester.view.reset);
        final theme = AppThemeData.light(
          AppThemeData.createColorScheme(seed, brightness),
          compactMenuMode: false,
          variant: AppThemeVariant.ofSeed(seed),
        );
        await writeSources(tester, biography: false);
        await open(tester, theme: theme, textScale: 1.3);
        await loadDetails(tester);
        expect(find.text(_fullName), findsOneWidget);
        expect(find.text(_catalogName), findsOneWidget);
        final nameBounds = tester.getRect(find.text(_fullName));
        expect(nameBounds.left, greaterThanOrEqualTo(0));
        expect(nameBounds.right, lessThanOrEqualTo(width));
        expect(nameBounds.bottom, lessThanOrEqualTo(740));
        final years = tester.widget<Text>(find.text('[$_years]'));
        expect(years.style?.fontSize, theme.textTheme.bodySmall?.fontSize);
        expect(
          Directionality.of(tester.element(find.text(_fullName))),
          TextDirection.rtl,
        );
        expect(find.text('סגור').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('סגור'));
        await tester.pumpAndSettle();
        expect(find.text(_fullName), findsNothing);
      });
    }
  }
}
