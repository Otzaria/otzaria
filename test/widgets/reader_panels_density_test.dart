import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/view/pdf_thumbnails_screen.dart';
import 'package:otzaria/pdf_book/view/pdf_zoom_bar.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/navigation/panel_tab_header.dart';

/// צפיפות מצומצמת בחלוניות הקורא: לשוניות, תמונות PDF וסרגל הזום קטנים
/// יותר, והמראה הרגיל נשאר בדיוק כמו קודם.
ThemeData _theme({required bool compact, bool touch = false}) =>
    AppThemeData.light(
      AppThemeData.createColorScheme(
        AppSeedColors.defaultLight,
        Brightness.light,
      ),
      compactMenuMode: compact,
    ).copyWith(
      materialTapTargetSize: touch
          ? MaterialTapTargetSize.padded
          : MaterialTapTargetSize.shrinkWrap,
    );

Widget _host(
  Widget child, {
  required bool compact,
  bool touch = false,
  double width = 360,
}) => MaterialApp(
  theme: _theme(compact: compact, touch: touch),
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      body: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(width: width, child: child),
      ),
    ),
  ),
);

Widget _panelTabHeader() => DefaultTabController(
  length: 2,
  child: Builder(
    builder: (context) => PanelTabHeader(
      controller: DefaultTabController.of(context),
      onClose: () {},
      tabs: const [
        PanelTab(icon: FluentIcons.note_24_regular, label: 'הערות'),
        PanelTab(icon: FluentIcons.link_24_regular, label: 'קישורים'),
      ],
    ),
  ),
);

Widget _navPanelTabHeader() => DefaultTabController(
  length: 2,
  child: Builder(
    builder: (context) => NavPanelTabHeader(
      controller: DefaultTabController.of(context),
      tabs: const [
        (
          icon: FluentIcons.link_24_regular,
          iconFilled: FluentIcons.link_24_filled,
          label: 'קישורים',
        ),
        (
          icon: FluentIcons.note_24_regular,
          iconFilled: FluentIcons.note_24_filled,
          label: 'הערות',
        ),
      ],
    ),
  ),
);

void main() {
  group('גובה שורת הלשוניות בחלונית', () {
    for (final (name, build, type) in [
      ('PanelTabHeader', _panelTabHeader, PanelTabHeader),
      ('NavPanelTabHeader', _navPanelTabHeader, NavPanelTabHeader),
    ]) {
      testWidgets('$name: 44 ברגיל, 40 במצומצם, 44 במגע', (tester) async {
        Future<double> height({
          required bool compact,
          bool touch = false,
        }) async {
          // בנייה מאפס: החלפת theme בלבד מונפשת ומתחילה מהקודם.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(
            _host(build(), compact: compact, touch: touch),
          );
          return tester.getSize(find.byType(type)).height;
        }

        expect(await height(compact: false), AppTokens.panelTabHeight);
        expect(await height(compact: true), AppTokens.panelTabHeightCompact);
        // במגע שטח הלחיצה לא קטן.
        expect(
          await height(compact: true, touch: true),
          AppTokens.panelTabHeight,
        );
        expect(
          await height(compact: false, touch: true),
          AppTokens.panelTabHeight,
        );
      });

      testWidgets('$name: התווית נשארת גם במצומצם', (tester) async {
        await tester.pumpWidget(_host(build(), compact: true));
        expect(find.text('הערות'), findsOneWidget);
        expect(find.text('קישורים'), findsOneWidget);
        final tabs = tester.widgetList<Tab>(find.byType(Tab));
        expect(
          tabs.every((t) => t.height == AppTokens.panelTabHeightCompact),
          isTrue,
        );
      });
    }
  });

  group('האייקון בלשונית לא נצמד למסגרת ולא נחתך', () {
    for (final (name, build, type) in [
      ('PanelTabHeader', _panelTabHeader, PanelTabHeader),
      ('NavPanelTabHeader', _navPanelTabHeader, NavPanelTabHeader),
    ]) {
      Iterable<(Rect icon, Rect label)> tabRects(WidgetTester tester) => [
        for (final label in ['הערות', 'קישורים'])
          (
            tester.getRect(
              find.descendant(
                of: find.ancestor(
                  of: find.text(label),
                  matching: find.byType(Tab),
                ),
                matching: find.byType(Icon),
              ),
            ),
            tester.getRect(find.text(label)),
          ),
      ];

      testWidgets('$name במצומצם: האייקון לצד התווית, באמצע הגובה', (
        tester,
      ) async {
        await tester.pumpWidget(_host(build(), compact: true));
        final header = tester.getRect(find.byType(type));
        for (final (icon, label) in tabRects(tester)) {
          expect(icon.center.dy, header.center.dy);
          expect(label.center.dy, closeTo(icon.center.dy, 0.5));
          // ימין לשמאל: האייקון לפני התווית.
          expect(icon.left, greaterThan(label.right));
          expect(icon.top - header.top, greaterThanOrEqualTo(8));
        }
      });

      testWidgets('$name במצומצם צר: התווית מתחת לאייקון, בגובה הרגיל', (
        tester,
      ) async {
        await tester.pumpWidget(_host(build(), compact: true, width: 170));
        expect(tester.takeException(), isNull);
        final header = tester.getRect(find.byType(type));
        expect(header.height, AppTokens.panelTabHeight);
        for (final (icon, label) in tabRects(tester)) {
          expect(label.top, greaterThanOrEqualTo(icon.bottom));
          expect(icon.top - header.top, greaterThanOrEqualTo(4));
        }
      });

      testWidgets('$name ברגיל: התווית מתחת לאייקון, כמו קודם', (tester) async {
        await tester.pumpWidget(_host(build(), compact: false));
        for (final (icon, label) in tabRects(tester)) {
          expect(label.top, greaterThanOrEqualTo(icon.bottom));
        }
      });
    }

    testWidgets('PanelTabHeader: הלשונית הראשונה לא נוגעת בקצה החלונית', (
      tester,
    ) async {
      await tester.pumpWidget(_host(_panelTabHeader(), compact: true));
      final header = tester.getRect(find.byType(PanelTabHeader));
      final tabs = tester.getRect(find.byType(TabBar));
      expect(header.right - tabs.right, AppTokens.spaceXS);
    });
  });

  group('תמונות ממוזערות של PDF', () {
    test('ברגיל המידות הקודמות: 266 = 250 ועוד 8 מכל צד', () {
      expect(ThumbnailsView.itemExtentFor(AppDensity.regular), 266);
      expect(ThumbnailsView.itemHeightFor(AppDensity.regular), 250);
      expect(ThumbnailsView.thumbHeightFor(AppDensity.regular), 220);
      expect(ThumbnailsView.itemMarginFor(AppDensity.regular), 8);
    });

    test('במצומצם הפריט נמוך יותר, וגובה הגלילה תואם לפריט', () {
      const c = AppDensity.compact;
      expect(ThumbnailsView.itemExtentFor(c), 180);
      expect(
        ThumbnailsView.itemExtentFor(c),
        ThumbnailsView.itemHeightFor(c) + 2 * ThumbnailsView.itemMarginFor(c),
      );
      expect(
        ThumbnailsView.thumbHeightFor(c),
        lessThan(ThumbnailsView.itemHeightFor(c)),
      );
      // בחלונית בגובה 600 נכנסים יותר עמודים.
      expect(
        (600 / ThumbnailsView.itemExtentFor(c)).floor(),
        greaterThan(
          (600 / ThumbnailsView.itemExtentFor(AppDensity.regular)).floor(),
        ),
      );
    });
  });

  group('סרגל הזום של PDF', () {
    Widget bar() => PdfZoomBar(
      zoomLabel: const Text('100%'),
      onZoomIn: () {},
      onZoomOut: () {},
      onResetZoom: () {},
    );

    testWidgets('ברגיל בגודלו הקודם, ובמצומצם נמוך וצר יותר', (tester) async {
      await tester.pumpWidget(_host(Center(child: bar()), compact: false));
      final regular = tester.getSize(find.byType(PdfZoomBar));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(_host(Center(child: bar()), compact: true));
      final compact = tester.getSize(find.byType(PdfZoomBar));

      expect(regular.height, _zoomBarRegularHeight);
      expect(compact.height, lessThan(regular.height));
      expect(compact.width, lessThan(regular.width));
      // הכפתורים נשארים 36.
      for (final button in tester.widgetList<IconButton>(
        find.byType(IconButton),
      )) {
        expect(button.constraints?.minHeight, 36);
      }
    });
  });

  group('רשימת המפרשים', () {
    test('הזחת פריט: 32 ברגיל, 24 במצומצם', () {
      expect(commentaryItemIndent(AppDensity.regular), 32);
      expect(commentaryItemIndent(AppDensity.compact), 24);
    });
  });
}

/// גובה הסרגל ברגיל לפני השינוי (נמדד בבסיס 0c93a6449).
const double _zoomBarRegularHeight = 60;
