import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_event.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_state.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_strategy.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';
import 'talmud_daf_test_support.dart';

void main() {
  setUpAll(() async => Settings.init(cacheProvider: MemoryCacheProvider()));

  // דפדוף בצורת הדף: ההגנה של העמודים החדשים מחושבת בכל דפדוף. כשהיא לא
  // השתנתה (כמעט תמיד) אין סיבה לבנות מחדש את כל התצוגה, הקורא והחלונית;
  // כשהיא השתנתה (עמוד עם ספר מוגן) התצוגה נבנית כדי להציג את הכיתוב.
  testWidgets(
    'a page turn rebuilds the view only when the pages protection changes',
    (tester) async {
      TalmudDafFontLoader.debugReset();
      final dir = tempDir();
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } on FileSystemException {
          // Windows: הקובץ עוד פתוח; תיקייה זמנית.
        }
      });
      final navDb = p.join(dir.path, 'nav.db');
      writeTestDb(navDb, {
        'ברכות': ['ב-א', 'ב-ב', 'ג-א', 'ג-ב'],
      });
      final root = TocEntry(text: 'ברכות', index: 0, level: 0);
      root.children = [
        for (final (label, index) in [
          ('דף ב.', 1),
          ('דף ב:', 5),
          ('דף ג.', 9),
          ('דף ג:', 12),
        ])
          TocEntry(text: label, index: index, level: 1, parent: root),
      ];
      const ranges = {
        'ב-א': (1, 4),
        'ב-ב': (5, 8),
        'ג-א': (9, 11),
        'ג-ב': (12, 14),
      };
      await tester.runAsync(
        () => trustTestDb(
          navDb,
          source: (page) => DafCoveredSource(
            7,
            'ברכות',
            ranges[page]!.$1,
            ranges[page]!.$2,
            'x',
          ),
        ),
      );
      // רק בעמוד ג. יש ספר מוגן.
      DafOutputPolicy.debugResolve = (source) async => source.firstLine == 9
          ? const BookProtection(level: 1, bannerText: 'מוגן')
          : BookProtection.none;
      addTearDown(() => DafOutputPolicy.debugResolve = null);
      final lines = LineScrollController();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemeData.light(
            AppThemeData.createColorScheme(
              AppSeedColors.defaultLight,
              Brightness.light,
            ),
            compactMenuMode: false,
          ),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: TalmudDafBookView(
                dbPath: navDb,
                book: TextBook(
                  id: 7,
                  title: 'ברכות',
                  categoryPath: 'תלמוד בבלי/סדר זרעים',
                ),
                textIndex: 1,
                lineCount: 15,
                lines: lines,
                tableOfContents: [root],
              ),
            ),
          ),
        ),
      );
      Future<void> wait() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pump();
      }

      String? shown() {
        final pager = find.byType(TalmudDafPager);
        if (pager.evaluate().isEmpty) return null;
        final state = tester.element(pager).read<TalmudDafBloc>().state;
        return state is TalmudDafReady ? state.current.stem : null;
      }

      for (var i = 0; i < 60 && shown() == null; i++) {
        await wait();
      }
      expect(shown(), 'ב-א');
      for (var i = 0; i < 5; i++) {
        await wait();
      }
      final bloc = tester
          .element(find.byType(TalmudDafPager))
          .read<TalmudDafBloc>();
      var viewBuilds = 0;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is TalmudDafBookView) viewBuilds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      final perTurn = <int>[];
      for (final (index, stem) in [(1, 'ב-ב'), (2, 'ג-א'), (3, 'ג-ב')]) {
        viewBuilds = 0;
        bloc.add(TalmudDafPageRequested(index));
        for (var i = 0; i < 20 && shown() != stem; i++) {
          await wait();
        }
        for (var i = 0; i < 5; i++) {
          await wait();
        }
        expect(shown(), stem);
        perTurn.add(viewBuilds);
      }
      debugOnRebuildDirtyWidget = null;
      // ב: (בלי הגנה כמו ב.) — אין בנייה; ג. (מוגן) וחזרה לג: — בנייה אחת כל אחד.
      expect(perTurn, [0, 1, 1]);

      await tester.pumpWidget(const SizedBox());
      await wait();
      lines.dispose();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    },
  );
}
