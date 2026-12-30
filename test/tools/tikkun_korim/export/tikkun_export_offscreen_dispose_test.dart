/// הייצוא בונה לכל עמוד עץ ווידג'טים מחוץ למסך. בסיום העמוד העץ מפורק:
/// אף רכיב, אובייקט ציור או בקר אנימציה שנבנה בו אינו נשאר בלי dispose,
/// ו-FocusManager של העמוד אינו נשאר רשום כמאזין של WidgetsBinding.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/tikkun_korim/export/tikkun_pdf_exporter.dart';
import 'package:otzaria/tools/tikkun_korim/settings/tikkun_settings.dart';
import 'package:otzaria/tools/tikkun_korim/settings/tikkun_stam_fonts.dart';

import '../support/tikkun_fakes.dart';

void main() {
  setUpAll(() async {
    for (final entry in kTikkunBundledFontAssets.entries) {
      await (FontLoader(
        entry.key,
      )..addFont(rootBundle.load(entry.value))).load();
    }
  });

  testWidgets('עמודי הייצוא אינם משאירים אחריהם עצים שלא פורקו', (
    tester,
  ) async {
    // בדסקטופ FocusManager נרשם ל-WidgetsBinding עד ש-dispose מסיר אותו.
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final live = Set<Object>.identity();
    void track(ObjectEvent event) {
      if (event is ObjectCreated) live.add(event.object);
      if (event is ObjectDisposed) live.remove(event.object);
    }

    FlutterMemoryAllocations.instance.addListener(track);
    addTearDown(() {
      FlutterMemoryAllocations.instance.removeListener(track);
      debugDefaultTargetPlatformOverride = null;
    });

    final exporter = TikkunPdfExporter(
      settings: const TikkunSettings(),
      options: const TikkunExportOptions(
        scope: TikkunExportScope.all,
        mode: TikkunExportMode.originalPages,
        columns: TikkunExportColumns.both,
      ),
      headerTitle: 'כותרת',
    );
    late int pages;
    await tester.runAsync(() async {
      pages = (await exporter.layoutPages([
        for (var page = 0; page < 3; page++)
          [
            for (var verse = 1; verse <= 4; verse++)
              textLine(['אחת', 'שתים'], chapter: page + 1, verse: verse),
          ],
      ])).length;
    });
    expect(pages, 3);

    final byType = <String, int>{};
    for (final object in live) {
      final name = object.runtimeType.toString();
      byType[name] = (byType[name] ?? 0) + 1;
    }
    // שורש העץ אינו חושף dispose, ואין אליו הפניה אחרי העמוד.
    expect(byType, {'RenderObjectToWidgetElement<RenderBox>': pages});
  });
}
