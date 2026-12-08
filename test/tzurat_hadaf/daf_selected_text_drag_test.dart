import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../helpers/memory_settings_cache.dart';
import 'talmud_daf_test_support.dart';

/// גרירת טקסט נבחר החוצה (#3921, #6780) קיימת בקורא, במפרשים ובקישורים,
/// וחסרה בצורת הדף החדשה (palmoni5, issue #6780).
void main() {
  setUp(() async => Settings.init(cacheProvider: MemorySettingsCache()));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Widget app() => MaterialApp(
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
        body: TalmudDafView.withBloc(
          createBloc: () => TalmudDafBloc(
            tract: 'ברכות',
            initialStem: 'ב-ב',
            openSource: () async => FakeDafSource({
              'ברכות': ['ב-א', 'ב-ב', 'ג-א'],
            }),
            loadFonts: () async => fakeFonts,
          ),
        ),
      ),
    ),
  );

  testWidgets('טקסט נבחר בצורת הדף נגרר החוצה כמו בקורא', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await t.pumpWidget(app());
    await settle(t);
    final pager = t.state<TalmudDafPagerState>(find.byType(TalmudDafPager));
    final page = t.widget<DafPageView>(find.byType(DafPageView)).page;
    final box = t.renderObject<RenderDafPage>(find.byType(DafPageView));
    final text = page.page.elements[0].text;
    Offset point(int offset) {
      final r = page.boxesForRange(0, offset, offset + 1).first;
      return box.localToGlobal(page.fromPage(r.center, box.size));
    }

    final select = await t.createGesture(kind: PointerDeviceKind.mouse);
    await select.down(point(0));
    await t.pump();
    await select.moveTo(point(text.length - 1));
    await t.pump();
    await select.up();
    await settle(t);
    final selected = await pager.selection.selectedText();
    expect(selected, isNotEmpty);

    final regionFinder = find.byType(SelectedTextDragRegion);
    expect(
      regionFinder,
      findsOneWidget,
      reason: 'צורת הדף צריכה לאפשר גרירה החוצה כמו הקורא',
    );

    // לחיצה בתוך הבחירה (רחוק מהידיות ומסרגל ההעתקה שבנקודת השחרור) לא
    // מתחילה בחירה חדשה, כדי שהגרירה החוצה תוכל להתחיל.
    final inside = await t.createGesture(kind: PointerDeviceKind.mouse);
    await inside.down(point(2));
    await t.pump();
    expect(await pager.selection.selectedText(), selected);

    final region = t.widget<SelectedTextDragRegion>(regionFinder);
    final captured = region.selectedText();
    expect(captured, isNotNull);
    final prepare = region.captureContent(captured!)!;
    final content = await prepare();
    expect(content, isNotNull);
    expect(content!.plainText, selected);
    expect(content.htmlText, contains(selected.split('\n').first));

    // שחרור בלי גרירה מנקה את הבחירה, כמו לחיצה רגילה על טקסט.
    await inside.up();
    await settle(t);
    expect(pager.selection.hasSelection, isFalse);

    // אחרי גרירה החוצה מגיע שחרור רחוק מנקודת הלחיצה: הבחירה נשארת.
    await select.down(point(0));
    await t.pump();
    await select.moveTo(point(text.length - 1));
    await t.pump();
    await select.up();
    await settle(t);
    final dragged = await t.createGesture(kind: PointerDeviceKind.mouse);
    await dragged.down(point(2));
    await t.pump();
    await dragged.moveTo(point(2) + const Offset(0, 60));
    await t.pump();
    await dragged.up();
    await settle(t);
    expect(await pager.selection.selectedText(), selected);
    debugDefaultTargetPlatformOverride = null;
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });
}
