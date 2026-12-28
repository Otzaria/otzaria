import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
import 'package:otzaria/settings/panels/marker_settings_panel.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/theme/marker_colors.dart';
import 'package:otzaria/widgets/controls/app_color_swatch.dart';
import 'package:otzaria/widgets/layout/context_overlay_panel.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../support/golden_fonts.dart';

void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    MarkerSettings.instance.reload();
  });

  Future<void> pumpPanel(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SingleChildScrollView(child: MarkerSettingsPanel()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a color circle makes its color the default', (tester) async {
    await pumpPanel(tester);
    final palette = MarkerSettings.instance.palette;
    final green = palette.colors.firstWhere((color) => color.id == 'green');
    expect(palette.defaultColorId, isNot('green'));

    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is AppColorSwatch && widget.label == green.label,
      ),
    );
    await tester.pumpAndSettle();
    expect(MarkerSettings.instance.palette.defaultColorId, 'green');
  });

  testWidgets('the palette editor picks a shade from color circles', (
    tester,
  ) async {
    await pumpPanel(tester);
    await tester.tap(find.text('עריכה'));
    await tester.pumpAndSettle();

    final first = MarkerSettings.instance.palette.colors.first;
    await tester.tap(find.byTooltip('בחירת גוון').first);
    await tester.pumpAndSettle();

    final preset = MarkerColors.presets.last;
    final hex = MarkerColor.hexOf(preset.color.toARGB32());
    expect(find.text('בחירת גוון'), findsOneWidget);
    // הגוון נקרא בשמו, לא בקוד הצבע.
    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is AppColorSwatch && widget.label == 'לבנדר',
      ),
    );
    await tester.pumpAndSettle();

    final updated = MarkerSettings.instance.palette.colorById(first.id)!;
    expect(updated.hex, hex);
    expect(find.text('בחירת גוון'), findsNothing);
  });

  testWidgets('the toolbar switch says what an enabled button does', (
    tester,
  ) async {
    await MarkerSettings.instance.setShowToolbarButton(false);
    await pumpPanel(tester);
    expect(
      find.text(
        'הכפתור אינו מוצג בסרגל. כשהוא מופעל, הוא מסתיר ומציג את הסימונים בספר',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('כפתור בסרגל הקורא'));
    await tester.pumpAndSettle();
    expect(MarkerSettings.instance.showToolbarButton, isTrue);
    expect(
      find.text('מסתיר ומציג את הסימונים בספר. מופיע רק בספר שיש בו סימונים'),
      findsOneWidget,
    );
  });

  testWidgets('a hidden book is shown again alone, by its row', (tester) async {
    final settings = MarkerSettings.instance;
    await settings.setBookHidden('בראשית', true, bookUid: 'id:1');
    await settings.setBookHidden('בראשית', true, bookUid: 'uid:7');
    await settings.setBookHidden(
      'בראשית',
      true,
      bookUid: 'id:1|version:כתר',
    );
    await settings.setBookHidden('שמות', true, bookUid: 'id:2');
    await pumpPanel(tester);
    // שלושה ספרים באותה כותרת מובחנים במקור או במהדורה; ספר יחיד בכותרת לא.
    expect(find.text('בראשית (מהספרייה)'), findsOneWidget);
    expect(find.text('בראשית (ספר אישי)'), findsOneWidget);
    expect(find.text('בראשית (כתר)'), findsOneWidget);
    expect(find.text('שמות'), findsOneWidget);

    final row = find.ancestor(
      of: find.text('בראשית (ספר אישי)'),
      matching: find.byType(SettingsActionTile),
    );
    await tester.tap(find.descendant(of: row, matching: find.text('הצג')));
    await tester.pumpAndSettle();
    expect(settings.isBookHidden('בראשית', bookUid: 'uid:7'), isFalse);
    expect(settings.isBookHidden('בראשית', bookUid: 'id:1'), isTrue);
    expect(
      settings.isBookHidden('בראשית', bookUid: 'id:1|version:כתר'),
      isTrue,
    );
    expect(find.text('בראשית (ספר אישי)'), findsNothing);
  });

  testWidgets('the row menu of the palette editor moves and deletes a color', (
    tester,
  ) async {
    await pumpPanel(tester);
    await tester.tap(find.text('עריכה'));
    await tester.pumpAndSettle();
    final before = MarkerSettings.instance.palette.colors;

    await tester.tap(find.byTooltip('אפשרויות').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('הזז למטה'));
    await tester.pumpAndSettle();
    final moved = MarkerSettings.instance.palette.colors;
    expect(moved[0].id, before[1].id);
    expect(moved[1].id, before[0].id);

    await tester.tap(find.byTooltip('אפשרויות').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('מחיקת הצבע'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('מחק'));
    await tester.pumpAndSettle();
    expect(
      MarkerSettings.instance.palette.colors.map((color) => color.id),
      isNot(contains(before[1].id)),
    );
    expect(
      MarkerSettings.instance.palette.colors,
      hasLength(before.length - 1),
    );
  });

  // בחלונית ההגדרות שבמסך המרקר כותרת השורה היא שורה אחת בחלון רחב. נמדד
  // בגופן הממשק האמיתי, כי בגופן הבדיקה המרובע כל כותרת עברית נקטעת.
  setUpAll(loadGoldenFonts);

  for (final language in [SettingsLanguage.hebrew, SettingsLanguage.english]) {
    testWidgets('no title is cut in the side panel (${language.code})', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final theme = AppThemeData.light(
        AppThemeData.createColorScheme(
          AppSeedColors.defaultLight,
          Brightness.light,
        ),
        compactMenuMode: false,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: SettingsTextScope(
            language: language,
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: Stack(
                  children: [
                    ContextOverlayPanel(
                      isOpen: true,
                      onClose: () {},
                      title: 'הגדרות',
                      scrollable: true,
                      child: const MarkerSettingsPanel(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cut = [
        for (final element
            in find
                .descendant(
                  of: find.byType(MarkerSettingsPanel),
                  matching: find.byType(RichText),
                )
                .evaluate())
          if ((element.renderObject! as RenderParagraph).didExceedMaxLines)
            (element.widget as RichText).text.toPlainText(),
      ];
      expect(cut, isEmpty);
    }, variant: TargetPlatformVariant.only(goldenPlatform));
  }
}
