import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/text_book/utils/note_inline_render.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/text/overflow_tooltip_text.dart';

import '../support/golden_fonts.dart';

PersonalNote _note(
  String id,
  String body, {
  String? anchor,
  int line = 1,
  String? delta,
}) => PersonalNote(
  id: id,
  bookId: 'Test',
  lineNumber: line,
  displayTitle: 'ספר לדוגמה',
  anchorText: anchor,
  lastKnownLineNumber: null,
  status: PersonalNoteStatus.located,
  content: delta ?? body,
  contentPlain: body,
  contentFormat: delta == null
      ? PersonalNoteContentFormat.plain
      : PersonalNoteContentFormat.quillDelta,
  createdAt: DateTime(2025, 1, 1),
  updatedAt: DateTime(2025, 1, 2),
);

Future<void> _pumpNotes(
  WidgetTester tester,
  List<PersonalNote> notes, {
  double width = 420,
  double textScale = 1,
  void Function(String)? onLinkTap,
}) => tester.pumpWidget(
  MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
      ),
      child: Directionality(textDirection: TextDirection.rtl, child: child!),
    ),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topRight,
        child: SizedBox(
          width: width,
          child: PersonalNotesListView(
            notes: notes,
            maxHeight: 220,
            onLinkTap: onLinkTap,
          ),
        ),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadGoldenFonts();
    await (FontLoader(
      'Roboto',
    )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
  });

  testWidgets('overlapping notes show each anchor above its own body', (
    tester,
  ) async {
    final notes = [
      _note('first', 'פירוש ראשון', anchor: 'וידבר ה׳'),
      _note('second', 'פירוש שני', anchor: 'ה׳ אל משה'),
      _note('other', 'הערה אחרת', anchor: 'לאמר'),
    ];
    final selected = personalNotesForPreview(
      'otzaria://note?line=0&id=first&id=second',
      notes,
    );

    await _pumpNotes(tester, selected);

    final firstAnchor = find.text('״וידבר ה׳״');
    final secondAnchor = find.text('״ה׳ אל משה״');
    expect(firstAnchor, findsOneWidget);
    expect(secondAnchor, findsOneWidget);
    expect(find.text('פירוש ראשון'), findsOneWidget);
    expect(find.text('פירוש שני'), findsOneWidget);
    expect(find.text('הערה אחרת'), findsNothing);
    expect(find.text('״לאמר״'), findsNothing);
    expect(find.byType(Divider), findsOneWidget);
    expect(
      tester.getBottomLeft(firstAnchor).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.text('פירוש ראשון')).dy),
    );
    expect(
      tester.getBottomLeft(find.text('פירוש ראשון')).dy,
      lessThan(tester.getTopLeft(secondAnchor).dy),
    );
    expect(
      tester.getBottomLeft(secondAnchor).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.text('פירוש שני')).dy),
    );
  });

  testWidgets('legacy line previews identify known anchors as plain text', (
    tester,
  ) async {
    final notes = [
      _note('first', 'הערה ראשונה', anchor: '  <b>תורה</b>  '),
      _note('second', 'הערה שנייה', anchor: 'מִסִּינַי'),
      _note('next-line', 'הערה בשורה אחרת', anchor: 'ומסרה', line: 2),
    ];

    await _pumpNotes(
      tester,
      personalNotesForPreview('otzaria://note?line=0', notes),
    );

    expect(find.text('״<b>תורה</b>״'), findsOneWidget);
    expect(find.text('״מִסִּינַי״'), findsOneWidget);
    expect(find.text('הערה בשורה אחרת'), findsNothing);
    expect(find.text('״ומסרה״'), findsNothing);
  });

  testWidgets('a single selected note keeps the existing compact preview', (
    tester,
  ) async {
    final notes = [
      _note('first', 'הערה ראשונה', anchor: 'תורה'),
      _note('second', 'הערה שנייה', anchor: 'מסיני'),
    ];

    await _pumpNotes(
      tester,
      personalNotesForPreview('otzaria://note?line=0&id=second', notes),
    );

    expect(find.text('הערה שנייה'), findsOneWidget);
    expect(find.text('הערה ראשונה'), findsNothing);
    expect(find.byType(OverflowTooltipText), findsNothing);
    expect(find.byType(Divider), findsNothing);
  });

  testWidgets('notes without a usable anchor do not acquire an empty quote', (
    tester,
  ) async {
    await _pumpNotes(tester, [
      _note('whole', 'הערה לכל השורה'),
      _note('empty', 'הערה ישנה', anchor: ''),
      _note('spaces', 'הערה נוספת', anchor: ' \n '),
    ]);

    expect(find.text('הערה לכל השורה'), findsOneWidget);
    expect(find.text('הערה ישנה'), findsOneWidget);
    expect(find.text('הערה נוספת'), findsOneWidget);
    expect(find.byType(OverflowTooltipText), findsNothing);
    expect(find.byType(Divider), findsNWidgets(2));
  });

  testWidgets('a clipped anchor remains available on touch at 360px and 1.3x', (
    tester,
  ) async {
    final anchor = List.filled(16, 'קטע ארוך מן הספר').join(' ');
    final quote = '״$anchor״';
    await _pumpNotes(
      tester,
      [
        _note('long', 'גוף ההערה', anchor: anchor),
        _note('whole', 'הערה כללית'),
      ],
      width: 360,
      textScale: 1.3,
    );

    final heading = find.text(quote);
    expect(heading, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: heading, matching: find.byType(RichText)),
    );
    expect(paragraph.didExceedMaxLines, isTrue);
    expect(find.text('גוף ההערה').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.longPress(heading);
    await tester.pumpAndSettle();

    expect(find.text(quote), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('anchor headings preserve note link actions', (tester) async {
    const url = 'otzaria://book?bookId=Test&line=2';
    String? tappedUrl;
    await _pumpNotes(
      tester,
      [
        _note(
          'linked',
          'מקור נוסף',
          anchor: 'תורה מסיני',
          delta: jsonEncode([
            {
              'insert': 'מקור נוסף',
              'attributes': {'link': url},
            },
            {'insert': '\n'},
          ]),
        ),
        _note('other', 'פירוש נוסף', anchor: 'ומסרה'),
      ],
      onLinkTap: (url) => tappedUrl = url,
    );

    await tester.tap(find.byType(ActionChip));
    expect(tappedUrl, url);
    expect(tester.takeException(), isNull);
  });

  for (final scenario in [
    (
      name: 'desktop-light',
      width: 800.0,
      seed: AppSeedColors.defaultLight,
      brightness: Brightness.light,
    ),
    (
      name: 'mobile-dark',
      width: 360.0,
      seed: AppSeedColors.defaultDark,
      brightness: Brightness.dark,
    ),
    (
      name: 'mobile-white',
      width: 360.0,
      seed: AppSeedColors.white,
      brightness: Brightness.light,
    ),
  ]) {
    testWidgets('preview visual ${scenario.name} in RTL at 1.3x', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = scenario.width == 360
          ? TargetPlatform.android
          : TargetPlatform.windows;
      tester.view.physicalSize = Size(scenario.width, 420);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final boundaryKey = GlobalKey();
      late BuildContext previewContext;
      final theme = AppThemeData.light(
        AppThemeData.createColorScheme(scenario.seed, scenario.brightness),
        compactMenuMode: false,
        variant: AppThemeVariant.ofSeed(scenario.seed),
      );
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: const Locale('he'),
            supportedLocales: const [Locale('he')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(1.3),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  previewContext = context;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );
      LinkPreviewOverlay.showContent(
        previewContext,
        globalPosition: Offset(scenario.width / 2, 72),
        hoverMode: true,
        contentBuilder: (_) => PersonalNotesListView(
          maxHeight: 220,
          notes: [
            _note('first', 'ההערה מתייחסת למסירת התורה.', anchor: 'תורה מסיני'),
            _note(
              'second',
              'ההערה עוסקת בהמשך סדר המסירה.',
              anchor: 'מסיני ומסרה',
            ),
          ],
        ),
      );
      try {
        await tester.pumpAndSettle();
        expect(
          find.text('ההערה מתייחסת למסירת התורה.').hitTestable(),
          findsOneWidget,
        );
        expect(
          find.text('ההערה עוסקת בהמשך סדר המסירה.').hitTestable(),
          findsOneWidget,
        );
        if (!const bool.fromEnvironment('ISSUE6069_BASELINE')) {
          expect(find.text('״תורה מסיני״').hitTestable(), findsOneWidget);
          expect(find.text('״מסיני ומסרה״').hitTestable(), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        const output = String.fromEnvironment('ISSUE6069_SCREENSHOT_DIR');
        if (output.isNotEmpty) {
          final boundary =
              boundaryKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final file = File('$output/${scenario.name}.png');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
      } finally {
        LinkPreviewOverlay.dismiss();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
