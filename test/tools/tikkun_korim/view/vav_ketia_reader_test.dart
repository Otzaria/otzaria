import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/tikkun_korim/models/tikkun_models.dart';
import 'package:otzaria/tools/tikkun_korim/models/tikkun_vav_ketia.dart';
import 'package:otzaria/tools/tikkun_korim/settings/tikkun_settings.dart';
import 'package:otzaria/tools/tikkun_korim/settings/tikkun_stam_fonts.dart';
import 'package:otzaria/tools/tikkun_korim/view/tikkun_render_metrics.dart';
import 'package:otzaria/tools/tikkun_korim/view/widgets/reader_row.dart';

Widget _row(TikkunTradition tradition, TikkunVavKetia form) {
  final settings = TikkunSettings(vavKetia: form);
  return ReaderRow(
    line: TikkunLine(
      words: [
        const LayoutWord(stam: 'בריתי', nikud: 'בְּרִיתִי'),
        LayoutWord(
          stam: 'שלום',
          nikud: 'שָׁלֽוֹם',
          vavKetiaTradition: tradition,
        ),
      ],
      layout: LineLayout.partial,
    ),
    metrics: TikkunRenderMetrics.forWidth(1000, settings, lineWidthEm: 8),
    settings: settings,
    hideStam: false,
    hideNikud: false,
    markers: const SizedBox.shrink(),
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final entry in kTikkunBundledFontAssets.entries) {
      await (FontLoader(
        entry.key,
      )..addFont(rootBundle.load(entry.value))).load();
    }
  });

  testWidgets('כל בחירה מגיעה לטקסט המרונדר בשני הטורים', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final tradition in TikkunTradition.values) {
      for (final form in TikkunVavKetia.values) {
        await tester.pumpWidget(
          MaterialApp(
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(body: _row(tradition, form)),
            ),
          ),
        );
        final texts = tester
            .widgetList<RichText>(find.byType(RichText))
            .map((t) => t.text.toPlainText())
            .toSet();
        final code = form.codeFor(tradition);
        final vav = code == null ? 'ו' : String.fromCharCode(code);
        expect(texts, containsAll(['של$vavם', 'שָׁלֽ$vavֹם']));
        expect(texts, contains('בריתי'));
        expect(tester.takeException(), isNull);
      }
    }
  });
}
