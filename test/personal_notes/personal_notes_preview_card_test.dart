// #8191: חלונית הריחוף של הערה אישית היא כרטיס עם כותרת, ברוחב ההערה, בגובה
// מוגבל, ועם פס גלילה גלוי כשההערה ארוכה ממנו.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_surface_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';

const _screen = Size(1000, 700);

PersonalNote _note(
  String text, {
  String id = 'note',
  String? anchor,
  bool quill = true,
}) => PersonalNote(
  id: id,
  bookId: 'Test',
  lineNumber: 1,
  displayTitle: 'ספר לדוגמה',
  anchorText: anchor,
  lastKnownLineNumber: null,
  status: PersonalNoteStatus.located,
  content: quill
      ? jsonEncode([
          {'insert': '$text\n'},
        ])
      : text,
  contentPlain: text,
  contentFormat: quill
      ? PersonalNoteContentFormat.quillDelta
      : PersonalNoteContentFormat.plain,
  createdAt: DateTime(2025, 1, 1),
  updatedAt: DateTime(2025, 1, 2),
);

void main() {
  tearDown(LinkPreviewOverlay.dismiss);

  Future<void> open(
    WidgetTester tester,
    List<PersonalNote> notes, {
    Offset at = const Offset(600, 200),
    Color seed = AppSeedColors.defaultLight,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = _screen;
    addTearDown(tester.view.reset);
    late BuildContext host;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('he'),
        supportedLocales: const [Locale('he')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        scrollBehavior: const EdgeScrollbarBehavior.right(),
        theme: AppThemeData.light(
          AppThemeData.createColorScheme(seed, Brightness.light),
          compactMenuMode: false,
          variant: AppThemeVariant.ofSeed(seed),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              host = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    showPersonalNotesPreview(
      host,
      notes: notes,
      globalPosition: at,
      hoverMode: true,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  final panel = find
      .descendant(
        of: find.byKey(const ValueKey('link-preview-panel')),
        matching: find.byType(Material),
      )
      .first;
  final scrollable = find
      .descendant(
        of: find.byType(PersonalNotesListView),
        matching: find.byType(Scrollable),
      )
      .first;
  ScrollPosition positionOf(WidgetTester tester) =>
      tester.state<ScrollableState>(scrollable).position;

  final longText = List.filled(40, 'שורה של הערה ארוכה').join('\n');
  final desktop = TargetPlatformVariant.only(TargetPlatform.windows);

  for (final quill in [true, false]) {
    final format = quill ? 'מעוצבת' : 'בטקסט פשוט';
    testWidgets('הערה קצרה $format: כותרת, ורוחב לפי ההערה', (tester) async {
      await open(tester, [_note('ניסיון', quill: quill)]);

      expect(find.text('הערה אישית'), findsOneWidget);
      final size = tester.getSize(panel);
      expect(size.width, lessThan(250));
      expect(size.height, lessThan(100));
      expect(positionOf(tester).maxScrollExtent, 0);
    });
  }

  testWidgets('שורה ארוכה נשברת ברוחב המרבי', (tester) async {
    await open(tester, [_note(List.filled(40, 'מילה').join(' '))]);

    expect(tester.getSize(panel).width, 420);
  });

  testWidgets(
    'הערה ארוכה: הגובה מוגבל, הפס גלוי בלי תנועה והכותרת לא נגללת',
    (tester) async {
      await open(tester, [_note(longText)]);

      expect(tester.getSize(panel).height, lessThan(230));
      expect(positionOf(tester).maxScrollExtent, greaterThan(0));
      final painter = tester
          .renderObjectList<RenderCustomPaint>(
            find.descendant(of: panel, matching: find.byType(CustomPaint)),
          )
          .map((r) => r.foregroundPainter)
          .whereType<ScrollbarPainter>()
          .first;
      expect(painter.fadeoutOpacityAnimation.value, 1);

      final title = tester.getTopLeft(find.text('הערה אישית'));
      positionOf(tester).jumpTo(positionOf(tester).maxScrollExtent);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('הערה אישית')), title);
    },
    variant: desktop,
  );

  testWidgets('כמה הערות על אותן מילים: כותרת ברבים, וכל ההערות', (
    tester,
  ) async {
    await open(tester, [
      _note('ראשונה', id: 'a', anchor: 'וידבר ה׳'),
      _note('שנייה', id: 'b', anchor: 'אל משה'),
    ]);

    expect(find.text('הערות אישיות'), findsOneWidget);
    expect(find.text('״וידבר ה׳״'), findsOneWidget);
    expect(find.text('״אל משה״'), findsOneWidget);
    expect(tester.getSize(panel).width, lessThan(420));
  });

  testWidgets('בתחתית המסך החלונית נפתחת מעל העוגן ובתוך המסך', (
    tester,
  ) async {
    const at = Offset(600, 660);
    await open(tester, [_note(longText)], at: at);

    final rect = tester.getRect(panel);
    expect(rect.bottom, lessThan(at.dy));
    expect(
      (Offset.zero & _screen).expandToInclude(rect),
      Offset.zero & _screen,
    );
  });

  testWidgets('הכותרת מחוץ לאזור הבחירה, ולכן אינה מועתקת', (tester) async {
    await open(tester, [_note('ניסיון')]);

    expect(
      find.ancestor(
        of: find.text('הערה אישית'),
        matching: find.byType(AppSelectionArea),
      ),
      findsNothing,
    );
  });

  testWidgets('המסגרת: outlineVariant, ובערכה "לבן" קו האזורים', (
    tester,
  ) async {
    Color side() =>
        (tester.widget<Material>(panel).shape! as RoundedRectangleBorder)
            .side
            .color;

    await open(tester, [_note('ניסיון')]);
    expect(
      side(),
      AppThemeData.createColorScheme(
        AppSeedColors.defaultLight,
        Brightness.light,
      ).outlineVariant,
    );
    LinkPreviewOverlay.dismiss();

    await open(tester, [_note('ניסיון')], seed: AppSeedColors.white);
    expect(
      side(),
      AppSurfaceColors.fromScheme(
        AppThemeData.createColorScheme(AppSeedColors.white, Brightness.light),
        variant: AppThemeVariant.white,
      ).regionBorder,
    );
  });
}
