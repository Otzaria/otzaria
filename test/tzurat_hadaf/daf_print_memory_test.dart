import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_print.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_print_vector.dart';
import 'package:pdf/pdf.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// שיא RSS לעמוד נוסף, כולל זבל שטרם נאסף: נמדד כ-2.9MB, ותוכנית שמחזיקה את
/// הייצוא המלא (כ-1MB לעמוד) עד השמירה מגיעה ל-4MB ומעלה.
const _perPageBudget = 3584 << 10;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a long vector range keeps memory bounded until save', (
    t,
  ) async {
    await t.runAsync(() async {
      final set = await TalmudDafFontLoader.load();
      final style = DafStyle(fonts: set.fonts, faces: set.faces);
      final page = DafPage.fromJsonBytes(
        File('test/tzurat_hadaf/fixtures/ברכות__ב-א.json').readAsBytesSync(),
      );
      Future<Uint8List> build(int count) => buildDafPrintPdf(
        pages: [for (var i = 0; i < count; i++) DafPageRef(page.tract, 'p$i')],
        selected: [for (var i = 0; i < count; i++) i],
        loader: (_) async => page,
        style: style,
        layout: DafBookLayout.single,
        format: PdfPageFormat.a4,
      );
      // עלייה בשיא, כולל בזמן save() שבו נבנים העמודים בפועל.
      Future<int> peakGrowth(int count) async {
        final before = ProcessInfo.currentRss;
        var peak = before;
        final sampler = Timer.periodic(const Duration(milliseconds: 5), (_) {
          final rss = ProcessInfo.currentRss;
          if (rss > peak) peak = rss;
        });
        await build(count);
        sampler.cancel();
        return peak - before;
      }

      // הבנייה של 10 עמודים טוענת גופנים ומגדילה את הערימה לגודלם; העלייה
      // בבנייה של 80 היא אפוא של 70 העמודים הנוספים.
      await build(10);
      final growth = await peakGrowth(80);
      final perPage = growth ~/ 70;
      debugPrint(
        '[memory] 80 pages after 10: peak growth ${growth >> 20} MB, '
        '${perPage >> 10} KB per page',
      );
      expect(perPage, lessThan(_perPageBudget));
      expect(debugLivePreparedPages, 0);
      expect(DafVectorFonts.debugLiveShapers, 0);
    });
  });
}
