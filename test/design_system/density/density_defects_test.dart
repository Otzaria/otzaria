import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/pdf_book/view/pdf_thumbnails_screen.dart';
import 'package:otzaria/settings/dialogs/hidden_books_list_dialog.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_header.dart';
import 'package:otzaria/widgets/lists/commentators_selection_panel.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/navigation/panel_tab_header.dart';

import 'density_harness.dart';

/// בדיקות רגרסיה לליקויים בצפיפות המצומצמת של #8046 (ביקורת A1): מקום
/// בתמונות העמודים, לשוניות בהגדלת טקסט, שטחי לחיצה במגע ויישור דיאלוג.
void main() {
  void onPlatform(
    String name,
    TargetPlatform platform,
    Future<void> Function(WidgetTester tester) body,
  ) => testWidgets(name, (tester) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  group('תמונות העמודים ב-PDF', () {
    bool isPage(String text) => int.tryParse(text) != null;

    for (final ready in [true, false]) {
      testWidgets(
        'שינוי צפיפות שומר את העמודים שהמשתמש גלל אליהם '
        '(${ready ? 'קורא מוכן' : 'קורא לא מוכן'})',
        (tester) async {
          final host = DensityHost(tester, size: const Size(250, 700));
          final ref = await loadFakePdf(tester, 200);
          final controller = FakePdfPageController(5)..ready = ready;
          await host.pump(
            ThumbnailsView(documentRef: ref, controller: controller),
          );
          verticalPosition(tester, ThumbnailsView).jumpTo(266.0 * 80);
          await tester.pumpAndSettle();
          final panel = find.byType(ThumbnailsView);
          final before = int.parse(firstVisibleText(tester, panel, isPage)!);

          await host.switchTo(compact: true);
          final after = int.parse(firstVisibleText(tester, panel, isPage)!);

          expect((after - before).abs(), lessThanOrEqualTo(2));
        },
      );
    }

    testWidgets('בראש הרשימה נשארים בראש, גם אחרי הלוך ושוב', (tester) async {
      final host = DensityHost(tester, size: const Size(250, 700));
      final ref = await loadFakePdf(tester, 200);
      await host.pump(
        ThumbnailsView(documentRef: ref, controller: FakePdfPageController(1)),
      );
      final position = verticalPosition(tester, ThumbnailsView);
      expect(position.pixels, 0);
      for (final compact in [true, false]) {
        await host.switchTo(compact: compact);
        expect(position.pixels, 0);
      }
    });

    testWidgets('מספר העמוד לא גולש בהגדלת טקסט 1.3 במצומצם', (tester) async {
      final ref = await loadFakePdf(tester, 20);
      final errors = await collectErrors(
        () =>
            DensityHost(
              tester,
              size: const Size(250, 700),
              textScale: 1.3,
              compact: true,
            ).pump(
              ThumbnailsView(
                documentRef: ref,
                controller: FakePdfPageController(1),
              ),
            ),
      );
      expect(errors, isEmpty);
    });
  });

  group('לשוניות החלונית במחשב', () {
    Widget panelTabs() => DefaultTabController(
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
    Widget navTabs() => DefaultTabController(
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

    for (final (name, build) in [
      ('PanelTabHeader', panelTabs),
      ('NavPanelTabHeader', navTabs),
    ]) {
      // 1.65 ברגיל נכשל גם לפני #8046 (אותו חישוב חסר ב-labelFits).
      for (final (compact, scale) in [
        (true, 1.15),
        (true, 1.2),
        (false, 1.65),
      ]) {
        onPlatform(
          '$name: התווית לא גולשת בהגדלה $scale '
          '(${compact ? 'מצומצם' : 'רגיל'})',
          TargetPlatform.windows,
          (tester) async {
            final errors = await collectErrors(
              () => DensityHost(
                tester,
                textScale: scale,
                compact: compact,
              ).pump(build()),
            );
            expect(errors, isEmpty);
          },
        );
      }
    }
  });

  group('שטחי לחיצה במגע לא קטנים במצומצם (§2.5.6)', () {
    onPlatform('שורת מפרש עם תיבת סימון נשארת 48', TargetPlatform.android, (
      tester,
    ) async {
      final host = DensityHost(tester, size: const Size(340, 700));
      await host.pump(
        CommentatorsSelectionPanel(
          groups: const [
            CommentatorGroup(
              title: 'ראשונים',
              commentators: ['רש"י', 'רשב"ם', 'רמב"ן'],
            ),
          ],
          selectedCommentators: const [],
          onSelectionChanged: (_) {},
          bookTitle: 'בראשית',
        ),
      );
      final row = find.widgetWithText(NavTreeTile, 'רשב"ם');
      expect(tester.getSize(row).height, 48);
      await host.switchTo(compact: true);
      expect(tester.getSize(row).height, 48);
    });

    onPlatform('שורה עם שם מחבר נשארת 48 ולא גדלה', TargetPlatform.android, (
      tester,
    ) async {
      final host = DensityHost(tester);
      await host.pump(
        Align(
          alignment: Alignment.topCenter,
          child: NavTreeTile.book(
            title: 'תניא',
            subtitle: 'רבי שניאור זלמן מליאדי',
            level: 1,
            onTap: () {},
          ),
        ),
      );
      final regular = tester.getSize(find.byType(NavTreeTile)).height;
      expect(regular, greaterThanOrEqualTo(48));
      await host.switchTo(compact: true);
      final compact = tester.getSize(find.byType(NavTreeTile)).height;
      expect(compact, inInclusiveRange(48, regular));
    });

    onPlatform('כותרת עם "נקה סינון" לא נמוכה מברגיל', TargetPlatform.android, (
      tester,
    ) async {
      final host = DensityHost(tester);
      await host.pump(
        Align(
          alignment: Alignment.topCenter,
          child: NavTreeHeader(
            title: 'ספרים',
            onTap: () {},
            onClearFilter: () {},
          ),
        ),
      );
      final target = find
          .descendant(
            of: find.byType(NavTreeHeader),
            matching: find.byType(InkWell),
          )
          .first;
      final regular = tester.getSize(target).height;
      await host.switchTo(compact: true);
      expect(tester.getSize(target).height, greaterThanOrEqualTo(regular));
    });
  });

  testWidgets('שולי הרשימה: 6 ברגיל ו-4 במצומצם', (tester) async {
    final host = DensityHost(tester, size: const Size(340, 700));
    await host.pump(
      CommentatorsSelectionPanel(
        groups: const [
          CommentatorGroup(title: 'ראשונים', commentators: ['רש"י']),
        ],
        selectedCommentators: const [],
        onSelectionChanged: (_) {},
        bookTitle: 'בראשית',
      ),
    );
    double topInset() =>
        tester.getRect(find.byType(NavTreeHeader).first).top -
        tester.getRect(find.byType(ListView)).top;
    expect(topInset(), 6);
    await host.switchTo(compact: true);
    expect(topInset(), 4);
  });

  for (final compact in [false, true]) {
    testWidgets(
      'דיאלוג רשימה: הגוף מיושר לתג שבכותרת (${compact ? 'מצומצם' : 'רגיל'})',
      (tester) async {
        await DensityHost(
          tester,
          size: const Size(1024, 600),
          compact: compact,
        ).pump(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showHiddenBooksListDialog(
                context: context,
                hidden: HiddenLibrarySelection(
                  bookKeys: const {'ספר'},
                  categoryPaths: const {},
                ),
                titles: const {},
              ),
              child: const Text('open'),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final badge = tester.getRect(find.byType(AppDialogIconBadge));
        final body = tester.getRect(find.textContaining('הרשימה מציגה'));
        expect(body.right, badge.right);
      },
    );
  }
}
