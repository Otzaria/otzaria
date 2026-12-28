import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/book_common/utils/link_anchor_variants.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/widgets/commentary/commentary_content.dart';
import 'package:otzaria/widgets/smart_text/raised_markers.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';

import '../../test_helpers/stub_settings_bloc.dart';

// #4394, Bshlomecha על PR #7346 (17.12): אות הציון שבראש הדיבור במפרש —
// "חובה גמורה" שתהיה מעוצבת בהתאמה מלאה לצורת הציון שלה בגוף הספר. הבדיקה
// מציירת את ציון הקישור בגוף הספר ואת קטע המפרש שהקישור פותח, ומשווה את מה
// שהשכבה המורמת מציירת בשניהם: הטקסט (עם הסוגריים), הגופן, היחס לגודל
// הטקסט והגוון — בשני מסלולי הרינדור.

const double _baseFont = 25;
const double _commentaryFont = 18;

class _Provider extends Fake implements LibraryProvider {
  _Provider(this.content);
  final Map<String, String> content;

  @override
  Future<String> getLinkContent(Link link) async => content[link.path2]!;
}

Link _link(String title, String label, int index2) => Link(
  heRef: '$title, א, $label',
  index1: 1,
  path2: title,
  index2: index2,
  connectionType: LinkTypes.commentary,
  anchorStart: 4,
  anchorLabel: label,
  // הציטוט המקושר בקטע הוא האות עצמה, כמו בנושאי הכלים בספרייה.
  linkedAnchorStart: 0,
  linkedAnchorEnd: 3,
);

/// מה שהשכבה המורמת מציירת: טקסט, גופן, יחס הגודל לגופן השורה, וצבע.
typedef _Painted = ({String text, String? font, double ratio, Color? color});

List<_Painted> _painted(WidgetTester tester, Finder within, double lineFont) {
  final render = tester.renderObject<RenderRaisedMarkerOverlay>(
    find.descendant(of: within, matching: find.byType(RaisedMarkerOverlay)),
  );
  return [
    for (final placement in render.debugPlacements())
      if (render.debugPaintedSpan(placement) case final TextSpan span)
        (
          text: span.toPlainText(),
          font: span.style?.fontFamily,
          ratio: span.style!.fontSize! / lineFont,
          color: span.style?.color,
        ),
  ];
}

void main() {
  final manager = LibraryProviderManager.instance;
  tearDown(manager.resetForTesting);
  setUp(
    () => BookNotesRepository.instance
      ..clear()
      ..debugIsDatabaseBook = (title, {categoryId, fileType}) async => false,
  );
  tearDown(
    () => BookNotesRepository.instance
      ..debugIsDatabaseBook = null
      ..clear(),
  );
  tearDown(() => SmartTextWidget.debugForceHtmlWidget = false);
  // תוכן שנטען בבדיקה קודמת שייך לאזור הזמן המדומה שלה.
  setUp(Link.clearContentCache);

  // מג"א — כתב מרובע, עגולים; שערי תשובה — מקורות, מרובעים (בטקסט המפרש
  // "(ג)"); ט"ז — מקורות, עגולים.
  final links = [
    _link('מגן אברהם', 'א', 11),
    _link('שערי תשובה על שולחן ערוך אורח חיים', 'ג', 12),
    _link('טורי זהב על שולחן ערוך אורח חיים', 'ב', 13),
  ];
  const commentary = {
    'מגן אברהם': '(א) <b>מי רואני</b>. ואף על גב דאמרי',
    'שערי תשובה על שולחן ערוך אורח חיים': '(ג) <b>מותר</b>. עבה"ט וכ"כ',
    'טורי זהב על שולחן ערוך אורח חיים': '(ב) <b>שיהא</b>. לכאורה אין',
  };

  Future<void> pump(WidgetTester tester, Link link) async {
    manager.seedMappingsForTesting(
      mapping: <BookCompositeKey, LibraryProvider>{},
      providers: <LibraryProvider>[_Provider(commentary)],
    );
    await link.content;
    final settings = StubSettingsBloc();
    addTearDown(settings.close);
    final baseLine = injectLinkAnchorMarkers(
      rawLine: 'יתגבר כארי לעמוד בבוקר',
      anchorLinks: [link],
      styleIndexByCommentator: anchorStyleIndexByCommentator([link]),
      lineIndex: 0,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: Scaffold(
            body: Column(
              children: [
                KeyedSubtree(
                  key: const ValueKey('base'),
                  child: SmartTextWidget(
                    text: baseLine,
                    settings: const RenderSettings(fontSize: _baseFont),
                  ),
                ),
                KeyedSubtree(
                  key: const ValueKey('commentary'),
                  child: CommentaryContent(
                    link: link,
                    fontSize: _commentaryFont,
                    openBookCallback: (_) {},
                    displayProfile: TextDisplayProfile.defaults,
                    headLetterLikeMarker: true,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final forceHtml in [false, true]) {
    final path = forceHtml ? 'HtmlWidget' : 'מסלול הספאנים';
    for (final link in links) {
      testWidgets('${link.path2}: אות הראש כציון שבגוף הספר ($path)', (
        tester,
      ) async {
        SmartTextWidget.debugForceHtmlWidget = forceHtml;
        await pump(tester, link);
        final base = _painted(
          tester,
          find.byKey(const ValueKey('base')),
          _baseFont,
        ).single;
        final head = _painted(
          tester,
          find.byKey(const ValueKey('commentary')),
          _commentaryFont,
        );
        expect(head, hasLength(1));
        final variant =
            kLinkAnchorVariants[linkAnchorStyleIndexFor(link.path2)];
        expect(base.text, variant.delimiter.wrap(link.anchorLabel!));
        expect(head.single.text, base.text);
        expect(head.single.font, base.font);
        expect(head.single.font, variant.fontFamily);
        expect(head.single.ratio, closeTo(base.ratio, 0.001));
        expect(head.single.color, base.color);
        // התווים שבשורה הם טקסט המפרש כפי שהוא, שקופים מתחת לציור.
        expect(
          find.textContaining(
            commentary[link.path2]!.substring(0, 3),
            findRichText: true,
          ),
          findsWidgets,
        );
      });
    }
  }

  testWidgets('בלי headLetterLikeMarker — קטע המפרש כמו ב-dev', (tester) async {
    manager.seedMappingsForTesting(
      mapping: <BookCompositeKey, LibraryProvider>{},
      providers: <LibraryProvider>[_Provider(commentary)],
    );
    final link = links.first;
    await link.content;
    final settings = StubSettingsBloc();
    addTearDown(settings.close);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: Scaffold(
            body: CommentaryContent(
              link: link,
              fontSize: _commentaryFont,
              openBookCallback: (_) {},
              displayProfile: TextDisplayProfile.defaults,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(RaisedMarkerOverlay), findsNothing);
  });
}
