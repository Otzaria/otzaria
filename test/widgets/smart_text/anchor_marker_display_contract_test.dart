import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/book_common/utils/link_anchor_variants.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/view/widgets/continuous_reading_paragraph.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/widgets/smart_text/inline_html_document.dart';
import 'package:otzaria/widgets/smart_text/raised_markers.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/simple_inline_html.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

// חוזה התצוגה של אותיות העוגן מקצה לקצה: הזרקה ← processText ← מסלול רינדור ← שכבת ההרמה.

const _font = 'FrankRuhlCLM';
const _settings = RenderSettings(fontSize: 20, fontFamily: _font);
const _base = TextStyle(fontSize: 20, fontFamily: _font);
const _linkColor = Color(0xFF1565C0);
const _linkStyle = TextStyle(
  color: _linkColor,
  decoration: TextDecoration.underline,
);

Link _point(String path2, int start, {String label = 'א'}) => Link(
  heRef: '$path2 א, א',
  index1: 1,
  path2: path2,
  index2: 1,
  connectionType: 'commentary',
  anchorStart: start,
  anchorLabel: label,
);

Link _range(String path2, int start, int end) => Link(
  heRef: '$path2 א, א',
  index1: 1,
  path2: path2,
  index2: 1,
  connectionType: 'LINKER',
  anchorStart: start,
  anchorEnd: end,
);

String _inject(
  String raw,
  List<Link> links, {
  Map<String, int>? styles,
  int? lineIndex = 0,
  int? active,
}) => injectLinkAnchorMarkers(
  rawLine: raw,
  anchorLinks: links,
  styleIndexByCommentator: styles ?? anchorStyleIndexByCommentator(links),
  lineIndex: lineIndex,
  activeIndex: active,
);

Future<void> _pumpSmart(
  WidgetTester tester,
  String html, {
  ThemeData? theme,
  RenderSettings settings = _settings,
  double width = 600,
  RenderMode renderMode = RenderMode.column,
  void Function(String)? onAnchorTap,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
              width: width,
              child: SmartTextWidget(
                text: html,
                settings: settings,
                onAnchorTap: onAnchorTap ?? (_) {},
                renderMode: renderMode,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpContinuous(
  WidgetTester tester,
  List<String> rawLines, {
  ThemeData? theme,
  double width = 600,
  ContinuousReadingUrlTap? onTapUrl,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
              width: width,
              child: ContinuousReadingParagraph(
                lines: [
                  for (var i = 0; i < rawLines.length; i++)
                    ContinuousReadingParagraphLine(
                      lineIndex: i,
                      text: TextRendererService.stripHtml(rawLines[i]),
                      htmlText: TextRendererService.processText(
                        rawLines[i],
                        _settings,
                      ),
                      style: _base,
                    ),
                ],
                baseStyle: _base,
                onTapUrl: onTapUrl ?? (_) async => true,
                linkStyle: _linkStyle,
                anchorActiveBackground: const Color(0xFFFFE082),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<RaisedMarkerPlacement> _placements(WidgetTester tester) => tester
    .renderObject<RenderRaisedMarkerOverlay>(find.byType(RaisedMarkerOverlay))
    .debugPlacements();

TextStyle _continuousStyle(String raw, String needle) {
  final spans = buildInlineHtmlSpans(
    TextRendererService.processText(raw, _settings),
    _base,
    onTapUrl: (_) async => true,
    linkStyle: _linkStyle,
  );
  TextStyle? found;
  void visit(InlineSpan span, TextStyle inherited) {
    if (found != null || span is! TextSpan) return;
    final style = span.style == null ? inherited : inherited.merge(span.style);
    // ציון עילי בלי סוגריים (#4394) הוא אות בודדת — מזוהה רק כספאן שלם.
    if (needle.length == 1
        ? span.text?.trim() == needle
        : span.text?.contains(needle) ?? false) {
      found = style;
      return;
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      visit(child, style);
    }
  }

  for (final span in spans) {
    visit(span, _base);
  }
  return found!;
}

TextStyle _widgetStyle(WidgetTester tester, String needle) {
  TextStyle? found;
  void visit(InlineSpan span, TextStyle inherited) {
    if (found != null || span is! TextSpan) return;
    final style = span.style == null ? inherited : inherited.merge(span.style);
    // ציון עילי בלי סוגריים (#4394) הוא אות בודדת — מזוהה רק כספאן שלם.
    if (needle.length == 1
        ? span.text?.trim() == needle
        : span.text?.contains(needle) ?? false) {
      found = style;
      return;
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      visit(child, style);
    }
  }

  for (final richText in tester.widgetList<RichText>(find.byType(RichText))) {
    visit(richText.text, const TextStyle());
    if (found != null) break;
  }
  return found!;
}

String _plainText(WidgetTester tester) => tester
    .widgetList<RichText>(find.byType(RichText))
    .map((richText) => richText.text.toPlainText())
    .join('\n');

RenderParagraph _firstParagraph(WidgetTester tester) {
  RenderParagraph? paragraph;
  void visit(RenderObject object) {
    if (object is RenderParagraph) {
      paragraph ??= object;
      return;
    }
    object.visitChildren(visit);
  }

  visit(tester.renderObject(find.byType(RaisedMarkerOverlay)));
  return paragraph!;
}

Future<void> _loadFont(String family, String file) async {
  final bytes = File('fonts/$file').readAsBytesSync();
  await (FontLoader(
    family,
  )..addFont(Future.value(bytes.buffer.asByteData()))).load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const line = 'בראשית ברא אלהים את השמים ואת הארץ';

  setUp(RaisedMarkers.clearCacheForTesting);

  group('אותיות העוגן — חוזה התצוגה (issue #2075)', () {
    testWidgets(
      '92444a9: שני ציונים בפסקת RTL — טקסט טהור בסדר הלוגי, בלי WidgetSpan (issue #2075)',
      (tester) async {
        await _pumpSmart(
          tester,
          _inject(line, [
            _point('מפרש ראשון', 7, label: 'א'),
            _point('מפרש שני', 17, label: 'ב'),
          ]),
        );

        for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
          rich.text.visitChildren((span) {
            expect(span, isNot(isA<PlaceholderSpan>()));
            return true;
          });
        }
        final placements = _placements(tester);
        expect(placements, hasLength(2));
        expect(placements[0].text, contains('א'));
        expect(placements[1].text, contains('ב'));
        expect(
          placements[0].anchorRect.center.dx,
          greaterThan(placements[1].anchorRect.center.dx),
        );
      },
    );

    testWidgets('רווח של ציון עילי נשמר באיתור הציון הבא', (tester) async {
      final raw = _inject('לפני בית יעד', [
        _point('באר הגולה', 5),
        _point('באר הגולה', 9, label: 'אב'),
      ]);
      for (final continuous in [false, true]) {
        final tapped = <String>[];
        if (continuous) {
          await _pumpContinuous(
            tester,
            [raw],
            onTapUrl: (url) async {
              tapped.add(url);
              return true;
            },
          );
        } else {
          await _pumpSmart(tester, raw, onAnchorTap: tapped.add);
        }
        final overlay = tester.renderObject<RenderRaisedMarkerOverlay>(
          find.byType(RaisedMarkerOverlay),
        );
        final placement = overlay.debugPlacements().last;
        expect(placement.text, 'אב', reason: 'continuous=$continuous');
        await tester.tapAt(overlay.localToGlobal(placement.paintRect.center));
        await tester.pumpAndSettle();
        expect(tapped, ['otzaria://anchor?ref=0_1']);
      }
    });

    testWidgets('ציונים זהים באותו עוגן מפנים ליעדים נפרדים', (tester) async {
      // כרתי וביאורי חוות דעת — מקבילים: אותם סוגריים, וגופן אחר (#4394).
      final raw = _inject('לפני יעד', [
        _point('חוות דעת ביאורים', 5),
        _point('כרתי על שולחן ערוך יורה דעה', 5),
      ]);
      for (final continuous in [false, true]) {
        final tapped = <String>[];
        if (continuous) {
          await _pumpContinuous(
            tester,
            [raw],
            onTapUrl: (url) async {
              tapped.add(url);
              return true;
            },
          );
        } else {
          await _pumpSmart(tester, raw, onAnchorTap: tapped.add);
        }
        final overlay = tester.renderObject<RenderRaisedMarkerOverlay>(
          find.byType(RaisedMarkerOverlay),
        );
        final placements = overlay.debugPlacements();
        expect(placements.map((p) => p.text), ['[א]', '[א]']);
        for (final placement in placements) {
          await tester.tapAt(overlay.localToGlobal(placement.paintRect.center));
          await tester.pumpAndSettle();
        }
        expect(tapped, [
          'otzaria://anchor?ref=0_0',
          'otzaria://anchor?ref=0_1',
        ]);
      }
    });

    testWidgets(
      'חוות דעת מול כרתי והגר"א — ציונים נבדלים, והלחיצה ליעד של כל אחד',
      (tester) async {
        // ספריה v42: יו"ד צא:א (אופסט 39) ויו"ד קכז:א (אופסט 28), כפי
        // שמצא Y-PLONI ב-PR #7346.
        final spots = [
          [
            _point('כרתי על שולחן ערוך יורה דעה', 5),
            _point('חוות דעת ביאורים', 5),
            _point('חוות דעת חדושים', 5),
          ],
          [
            _point('ביאור הגר"א על שולחן ערוך יורה דעה', 5),
            _point('חוות דעת ביאורים', 5),
          ],
        ];
        for (final links in spots) {
          final raw = _inject('לפני יעד', links);
          for (final continuous in [false, true]) {
            final tapped = <String>[];
            if (continuous) {
              await _pumpContinuous(
                tester,
                [raw],
                onTapUrl: (url) async {
                  tapped.add(url);
                  return true;
                },
              );
            } else {
              await _pumpSmart(tester, raw, onAnchorTap: tapped.add);
            }
            final overlay = tester.renderObject<RenderRaisedMarkerOverlay>(
              find.byType(RaisedMarkerOverlay),
            );
            final placements = overlay.debugPlacements();
            expect(placements, hasLength(links.length));
            // הסימון הגלוי: הסוגריים שבטקסט, ומהווריאנט — קומה, גופן והדגשה.
            final looks = {
              for (final placement in placements)
                (
                  placement.text,
                  kLinkAnchorVariants[placement.marker.variantIndex!].tier,
                  kLinkAnchorVariants[placement.marker.variantIndex!]
                      .fontFamily,
                  kLinkAnchorVariants[placement.marker.variantIndex!].bold,
                ),
            };
            expect(
              looks,
              hasLength(links.length),
              reason: 'continuous=$continuous',
            );
            for (final placement in placements) {
              await tester.tapAt(
                overlay.localToGlobal(placement.paintRect.center),
              );
              await tester.pumpAndSettle();
            }
            expect(tapped, [
              for (var i = 0; i < links.length; i++)
                'otzaria://anchor?ref=0_$i',
            ], reason: 'continuous=$continuous');
          }
        }
      },
    );

    testWidgets(
      '33dc380: ציטוט לינקר בגופן הטקסט הסובב ובלי וריאנט, בשני המסלולים (issue #2075)',
      (tester) async {
        final raw = _inject(line, [
          _range('בבלי ברכות', 11, 16),
          _range('ירושלמי שבת', 20, 25),
        ]);
        expect('class="link-anchor-range"'.allMatches(raw), hasLength(2));
        expect(raw, isNot(contains('link-anchor-range link-anchor-')));

        await _pumpSmart(tester, raw);
        final around = _widgetStyle(tester, 'בראשית');
        for (final needle in ['אלהים', 'השמים']) {
          for (final style in [
            _widgetStyle(tester, needle),
            _continuousStyle(raw, needle),
          ]) {
            expect(style.fontFamily, around.fontFamily, reason: needle);
            expect(style.fontStyle ?? FontStyle.normal, FontStyle.normal);
            expect(style.fontWeight ?? FontWeight.normal, FontWeight.normal);
          }
        }
      },
    );

    testWidgets(
      '00922dd: ציטוט לינקר בלי קו תחתון ובצבע הנושא, בשני המסלולים (issue #2075)',
      (tester) async {
        final theme = ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        );
        final raw = _inject(line, [_range('בבלי ברכות', 11, 16)]);
        await _pumpSmart(tester, raw, theme: theme);

        final html = _widgetStyle(tester, 'אלהים');
        final continuous = _continuousStyle(raw, 'אלהים');
        for (final style in [html, continuous]) {
          expect(style.decoration ?? TextDecoration.none, TextDecoration.none);
        }
        expect(html.color, theme.colorScheme.primary);
        expect(continuous.color, _linkColor);
      },
    );

    testWidgets(
      'd2d50be: כל וריאנט מוצג זהה במסך עיון ובקריאה רציפה, בגודל הקומה (issue #2075, #4394)',
      (tester) async {
        for (var index = 0; index < kLinkAnchorVariants.length; index++) {
          final raw = _inject(
            line,
            [_point('מפרש', 7)],
            styles: {'מפרש': index},
          );
          await _pumpSmart(tester, raw);
          // העוגן (7) אחרי "בראשית ": רווח שאינו נשבר אחרי הציון (#4394,
          // הערה א של Bshlomecha), ושני המסלולים שומרים אותו.
          final letter = linkAnchorMarkerText('א', index).trim();
          expect(
            _plainText(tester),
            contains(
              'בראשית $letter$kLinkAnchorTrailingGap'
              'ברא',
            ),
            reason: 'וריאנט $index',
          );
          final html = _widgetStyle(tester, letter);
          final continuous = _continuousStyle(raw, letter);
          final reason = 'וריאנט $index';

          expect(continuous.fontFamily, html.fontFamily, reason: reason);
          expect(
            continuous.fontWeight ?? FontWeight.normal,
            html.fontWeight ?? FontWeight.normal,
            reason: reason,
          );
          expect(
            continuous.fontStyle ?? FontStyle.normal,
            html.fontStyle ?? FontStyle.normal,
            reason: reason,
          );
          expect(
            continuous.decoration ?? TextDecoration.none,
            html.decoration ?? TextDecoration.none,
            reason: reason,
          );
          for (final style in [html, continuous]) {
            expect(
              style.fontSize,
              closeTo(20 * linkAnchorVariantScale(index), 0.01),
              reason: reason,
            );
          }
        }
      },
    );

    testWidgets(
      '2dc70b6: בכותרת ציטוט הלינקר מדולג וציון המפרש נשאר מורם (issue #2075)',
      (tester) async {
        final raw = _inject('<h2>פרק ראשון בענין</h2>', [
          _range('בבלי ברכות', 0, 3),
          _point('מפרש', 5),
        ]);
        expect(raw, isNot(contains('link-anchor-range')));

        await _pumpSmart(tester, raw);
        expect(_placements(tester), hasLength(1));
      },
    );

    testWidgets(
      'בכותרת הציור בגודל ובמשקל של הגליף שבשורה, ולא של טקסט הגוף (issue #2075)',
      (tester) async {
        for (final tag in ['h1', 'h2', 'h3', 'h4']) {
          // ציון מפרש ו-sup מורם — שניהם במסלול הספאנים.
          for (final raw in [
            _inject('<$tag>פרק ראשון בענין</$tag>', [_point('מפרש', 5)]),
            '<$tag>פרק ראשון<sup>ב</sup> בענין</$tag>',
          ]) {
            await _pumpSmart(tester, raw);
            expect(find.byType(HtmlWidget), findsNothing);
            final placement = _placements(tester).single;
            expect(
              placement.paintRect.height,
              closeTo(placement.anchorRect.height, 0.5),
              reason: raw,
            );
            expect(
              placement.paintRect.width,
              closeTo(placement.anchorRect.width, 1.0),
              reason: raw,
            );
          }
        }
      },
    );

    test('שתי כותרות באותה שורה אינן מקבלות סגנון של כותרת יחידה', () {
      for (final html in [
        '<h1>ראשונה</h1><p>גוף</p><h1>שנייה</h1>',
        '<h2>ראשונה</h2><h2>שנייה</h2>',
        '<h1>ראשונה<h2>שנייה</h2></h1>',
      ]) {
        expect(
          SimpleInlineHtml.headingStyle(html, _base),
          isNull,
          reason: html,
        );
      }
    });

    testWidgets('סימון גוף בין כותרות שומר על גודל הגוף בשני מסלולי הרינדור', (
      tester,
    ) async {
      for (final mode in [RenderMode.column, RenderMode.listView]) {
        for (final body in [
          'גוף<sup>א</sup>טקסט',
          for (var variant = 0; variant < kLinkAnchorVariants.length; variant++)
            _inject(
              'גוף הטקסט',
              [_point('מפרש', 3)],
              styles: {'מפרש': variant},
            ),
        ]) {
          final html = '<h1>כותרת ראשונה</h1><p>$body</p><h1>כותרת שנייה</h1>';
          await _pumpSmart(tester, html, renderMode: mode);
          final placement = _placements(tester).single;
          expect(
            placement.paintRect.height,
            closeTo(placement.anchorRect.height, 0.5),
            reason: html,
          );
          expect(
            placement.paintRect.width,
            closeTo(placement.anchorRect.width, 1.0),
            reason: html,
          );
          expect(_widgetStyle(tester, 'גוף').fontSize, _settings.fontSize);
        }
      }
    });

    test(
      '1fbf446 + 6a5fcd7: אות הציון בחלונית זהה לאות שבגוף הטקסט, ו-♦ מוצג כ-◆ (issue #2075)',
      () {
        final markerContent = RegExp(
          r'<a class="link-anchor[^"]*"[^>]*>(.*?)</a>',
        );
        for (var i = 0; i < 40; i++) {
          final link = _point('מפרש $i', 3, label: i == 0 ? '♦' : 'יב');
          final body = markerContent.firstMatch(_inject(line, [link]))![1];
          // בגוף הטקסט הציון מוקף רווח דק (#4394); האות והסוגריים זהים.
          expect(
            body!.replaceAll(kLinkAnchorInlineGap, ''),
            anchorMarkerText(link),
            reason: link.path2,
          );
          expect(body, isNot(contains('♦')));
        }
      },
    );

    test(
      'c60053e: כל צורת ציון שנצבעת שקופה נקלטת לציור — אף אות לא נעלמת (issue #2075)',
      () {
        for (var index = 0; index < kLinkAnchorVariants.length; index++) {
          for (final active in [false, true]) {
            for (final lineIndex in [null, 0]) {
              final processed = TextRendererService.processText(
                _inject(
                  line,
                  [_point('מפרש', 7)],
                  styles: {'מפרש': index},
                  lineIndex: lineIndex,
                  active: active ? 0 : null,
                ),
                _settings,
              );
              final reason = 'וריאנט $index, פעיל $active, שורה $lineIndex';
              final marker = RaisedMarkers.extract(processed).single;
              expect(
                marker.text,
                kLinkAnchorVariants[index].delimiter.wrap('א'),
                reason: reason,
              );
              expect(marker.variantIndex, index, reason: reason);
              expect(marker.active, active, reason: reason);
              expect(
                marker.scale,
                linkAnchorVariantScale(index),
                reason: reason,
              );
              expect(marker.clickable && marker.useLinkColor, isTrue);
            }
          }
        }
      },
    );

    testWidgets(
      '155853f: ישות HTML ואות זהה בגוף הטקסט לפני הציון — הציור יושב על הציון עצמו (issue #2075)',
      (tester) async {
        const raw = 'ראה &quot;(א)&quot; שם ועוד';
        await _pumpSmart(
          tester,
          _inject(raw, [_point('מפרש', 15)], styles: {'מפרש': 0}),
        );

        final placement = _placements(tester).single;
        final paragraph = _firstParagraph(tester);
        final bodyStart = paragraph.text.toPlainText().indexOf('(א)');
        final bodyRect = paragraph
            .getBoxesForSelection(
              TextSelection(baseOffset: bodyStart, extentOffset: bodyStart + 3),
            )
            .first
            .toRect();
        expect(placement.anchorRect.center.dx, lessThan(bodyRect.left));
      },
    );

    testWidgets(
      '008145f: הציון אינו מוקטן פעמיים, והציור בגודל הגליף גם בתוך small/big (issue #2075)',
      (tester) async {
        final own = linkAnchorVariantScale(linkAnchorStyleIndexFor('מפרש'));
        final cases = {
          line: own,
          '(פסקה בתוך סוגריים)': own * kHtmlSmallerFontScale,
          '<big>טקסט מוגדל כאן</big>': own * kHtmlLargerFontScale,
        };
        for (final MapEntry(key: raw, value: scale) in cases.entries) {
          final injected = _inject(raw, [_point('מפרש', 5)]);
          final processed = TextRendererService.processText(
            injected,
            _settings,
          );
          expect(
            RegExp(r'class="link-anchor[^>]*><small').hasMatch(processed),
            isFalse,
            reason: raw,
          );
          final marker = RaisedMarkers.extract(processed).single;
          expect(marker.scale, closeTo(scale, 0.0001), reason: raw);

          await _pumpSmart(tester, injected);
          expect(
            _widgetStyle(tester, marker.text).fontSize,
            closeTo(20 * marker.scale, 0.01),
            reason: raw,
          );
        }
      },
    );

    testWidgets(
      'fc1fcae: ציון פעיל אינו משנה את רוחב המקום בשורה, בשני המסלולים (issue #2075)',
      (tester) async {
        final links = [_point('מפרש', 7)];
        Future<double> width(int? active, {required bool continuous}) async {
          final raw = _inject(line, links, active: active);
          if (continuous) {
            await _pumpContinuous(tester, [raw]);
          } else {
            await _pumpSmart(tester, raw);
          }
          return _placements(tester).single.anchorRect.width;
        }

        for (final continuous in [false, true]) {
          expect(
            await width(0, continuous: continuous),
            await width(null, continuous: continuous),
            reason: continuous ? 'קריאה רציפה' : 'מסך עיון',
          );
        }
      },
    );

    group('מדידות בגופני הקריאה', () {
      const fonts = {
        'FrankRuhlCLM': 'FrankRuehlCLM-Medium.ttf',
        'NotoSerifHebrew': 'NotoSerifHebrew-VariableFont_wdth,wght.ttf',
        'TaameyDavidCLM': 'TaameyDavidCLM-Medium.ttf',
        'KeterYG': 'KeterYG-Medium.ttf',
      };

      setUpAll(() async {
        for (final MapEntry(key: family, value: file) in fonts.entries) {
          await _loadFont(family, file);
        }
      });

      testWidgets(
        'fc1fcae: הציור מורם 0.40 מגודלו מעל קו הבסיס, באותה מידה בכל גופן (issue #2075)',
        (tester) async {
          for (final family in fonts.keys) {
            await _pumpSmart(
              tester,
              _inject(
                'שורה ראשונה<br>$line',
                [
                  _point('מפרש', 20),
                ],
                // וריאנט 4: קומה שלישית, כתב עילי (#4394).
                styles: {'מפרש': 4},
              ),
              settings: RenderSettings(fontSize: 24, fontFamily: family),
            );
            final placement = _placements(tester).single;
            final size = 24 * linkAnchorVariantScale(4);
            final painter = TextPainter(
              text: TextSpan(
                text: placement.text,
                // גופן הציונים, בלי תלות בגופן הקריאה (#4394).
                style: TextStyle(
                  fontFamily: kLinkAnchorMarkerFont,
                  fontSize: size,
                  height: 1,
                ),
              ),
              textDirection: TextDirection.rtl,
            )..layout();
            final glyphBottom = sameLineAnchorRect(
              painter.getBoxesForSelection(
                TextSelection(
                  baseOffset: 0,
                  extentOffset: placement.text.length,
                ),
              ),
            )!.bottom;
            painter.dispose();
            expect(
              placement.anchorRect.bottom -
                  (placement.paintRect.top + glyphBottom),
              closeTo(kRaisedMarkerRaiseFactor * size, 0.5),
              reason: family,
            );
          }
        },
      );
    });

    testWidgets(
      'צבעי הציור נגזרים מערכת הנושא, בבהיר ובכהה, בשני המסלולים (issue #2075)',
      (tester) async {
        for (final brightness in Brightness.values) {
          final theme = ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.indigo,
              brightness: brightness,
            ),
          );
          final scheme = theme.colorScheme;
          final raw = _inject(line, [_point('מפרש', 7)]);

          await _pumpSmart(tester, raw, theme: theme);
          var overlay = tester.widget<RaisedMarkerOverlay>(
            find.byType(RaisedMarkerOverlay),
          );
          expect(overlay.linkColor, scheme.primary);
          expect(overlay.activeBackground, scheme.primaryContainer);
          expect(overlay.activeForeground, scheme.onPrimaryContainer);

          await _pumpContinuous(tester, [raw], theme: theme);
          overlay = tester.widget<RaisedMarkerOverlay>(
            find.byType(RaisedMarkerOverlay),
          );
          expect(overlay.linkColor, _linkColor);
          expect(overlay.activeForeground, scheme.onPrimaryContainer);
        }
      },
    );

    testWidgets(
      'הגדלת גופן: גודל הציור וההרמה גדלים ביחס ישר (issue #2075)',
      (tester) async {
        Future<RaisedMarkerPlacement> at(double size) async {
          await _pumpSmart(
            tester,
            // וריאנט 4: כתב עילי — ציון בשורה אינו מורם (#4394).
            _inject(
              'שורה ראשונה<br>$line',
              [_point('מפרש', 20)],
              styles: {'מפרש': 4},
            ),
            settings: RenderSettings(fontSize: size, fontFamily: _font),
            width: 1600,
          );
          return _placements(tester).single;
        }

        final small = await at(20);
        final large = await at(40);
        expect(
          large.paintRect.height / small.paintRect.height,
          closeTo(2, 0.1),
        );
        double raise(RaisedMarkerPlacement p) =>
            p.anchorRect.bottom - p.paintRect.bottom;
        expect(raise(large) / raise(small), closeTo(2, 0.15));
      },
    );

    testWidgets(
      'טעמים מחליפים את גופן השורה — הציור נמדד באותו גופן (issue #2075)',
      (tester) async {
        const raw = 'בְּרֵאשִׁ֖ית בָּרָ֣א אֱלֹהִ֑ים';
        await _pumpSmart(
          tester,
          _inject(raw, [_point('מפרש', 6)]),
          settings: const RenderSettings(fontSize: 20, fontFamily: 'Rubik'),
        );
        final overlay = tester.widget<RaisedMarkerOverlay>(
          find.byType(RaisedMarkerOverlay),
        );
        expect(
          overlay.baseStyle.fontFamily,
          AppFonts.taamimSafeFontFamily('Rubik', raw),
        );
        expect(overlay.baseStyle.fontFamily, isNot('Rubik'));
      },
    );

    test(
      'במסלול הספאנים גליף הציון שבשורה שקוף — הציור המורם נושא אותו (issue #2075)',
      () {
        for (final lineIndex in [null, 0]) {
          final processed = TextRendererService.processText(
            _inject(line, [_point('מפרש', 7)], lineIndex: lineIndex),
            _settings,
          );
          final document = InlineHtmlDocument.parseLine(
            processed,
            _base,
          )!.document;
          final anchorSize =
              _base.fontSize! *
              linkAnchorVariantScale(linkAnchorStyleIndexFor('מפרש'));
          final anchorRuns = document.runs.where(
            (run) => (run.style?.fontSize ?? 0) == anchorSize,
          );
          expect(anchorRuns, isNotEmpty, reason: processed);
          for (final run in anchorRuns) {
            expect(run.style!.color, const Color(0x00000000));
            expect(run.style!.decorationColor, const Color(0x00000000));
            expect(run.colorRole, isNull);
          }
        }
      },
    );

    testWidgets(
      'c60053e: קריאה רציפה — אותו ציון בשתי שורות של פסקה מצויר פעמיים, כל אחד במקומו (issue #2075)',
      (tester) async {
        final links = [_point('מפרש', 7)];
        await _pumpContinuous(tester, [
          _inject(line, links),
          _inject(line, links),
        ], width: 1600);

        final placements = _placements(tester);
        expect(placements, hasLength(2));
        expect(placements[0].text, placements[1].text);
        expect(
          placements[0].anchorRect.center.dx,
          greaterThan(placements[1].anchorRect.center.dx),
        );
      },
    );
  });
}
