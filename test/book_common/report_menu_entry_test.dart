import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show AsyncCallback;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_target_report.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/utils/ui/context_menu_utils.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

/// שתי שורות הדיווח של תפריט מפרש/קישור אוחדו לשורה "דווח על שגיאה" אחת עם תת-תפריט
/// (#7384): "על טעות בספר" ו"על יעד הקישור". פעולה שאינה זמינה מושבתת.
Link _link({BookSource targetSource = BookSource.official}) => Link(
  heRef: 'רש"י פסוק א',
  index1: 12,
  path2: 'רש"י על שבת',
  index2: 5,
  connectionType: 'commentary',
  targetSource: targetSource,
);

const _oldRows = ['דווח על טעות בספר', 'דווח על יעד הקישור'];

void main() {
  late BuildContext context;

  Future<void> pumpHost(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (ctx) {
          context = ctx;
          return const SizedBox();
        },
      ),
    ),
  );

  List<AppContextMenuEntry> menu(
    Link link, {
    LinkTargetReportContext? reportContext,
    AsyncCallback? onReportLinkTarget,
  }) => ContextMenuUtils.buildCommentaryContextMenu(
    context: context,
    link: link,
    linkReportContext: reportContext,
    onReportLinkTarget: onReportLinkTarget,
    openBookCallback: (_) {},
    onCopySelected: () {},
    fontSize: 20,
    displayProfile: TextDisplayProfile.defaults,
    savedSelectedText: 'טקסט מסומן',
  );

  List<AppContextMenuEntry> reportRows(List<AppContextMenuEntry> entries) =>
      entries
          .where(
            (entry) =>
                entry.label == 'דווח על שגיאה' ||
                _oldRows.contains(entry.label ?? ''),
          )
          .toList();

  testWidgets('one report row; its submenu holds both actions', (
    tester,
  ) async {
    await pumpHost(tester);
    var linkTargetCalls = 0;
    final rows = reportRows(
      menu(_link(), onReportLinkTarget: () async => linkTargetCalls++),
    );

    expect(rows.map((row) => row.label), ['דווח על שגיאה']);
    final children = rows.single.children!;
    expect(children.map((child) => child.label), [
      'על טעות בספר',
      'על יעד הקישור',
    ]);
    expect(children.every((child) => child.enabled), isTrue);
    children.last.onTap!();
    expect(linkTargetCalls, 1);
  });

  testWidgets('an unavailable action stays in place, disabled', (
    tester,
  ) async {
    await pumpHost(tester);
    final captured = LinkTargetReportContext(
      sourceBook: TextBook(id: 7, title: 'בראשית', categoryId: 2),
      link: _link(targetSource: BookSource.attached('lib-a')),
    );

    final noBookError = reportRows(
      menu(
        _link(targetSource: BookSource.attached('lib-a')),
        reportContext: captured,
      ),
    ).single.children!;
    expect(noBookError.map((child) => child.enabled), [false, true]);

    final noLinkTarget = reportRows(menu(_link())).single.children!;
    expect(noLinkTarget.map((child) => child.enabled), [true, false]);
  });

  testWidgets('a personal book offers no link target report (#8211)', (
    tester,
  ) async {
    await pumpHost(tester);
    LinkTargetReportContext captured(BookSource source) =>
        LinkTargetReportContext(
          sourceBook: TextBook(title: 'ספר אישי', source: source),
          link: _link(),
        );

    expect(
      ContextMenuUtils.linkTargetReportAction(
        context: context,
        linkContext: captured(BookSource.user),
        fontSize: 20,
      ),
      isNull,
    );
    final children = reportRows(
      menu(_link(), reportContext: captured(BookSource.user)),
    ).single.children!;
    expect(children.map((child) => child.enabled), [true, false]);

    expect(
      ContextMenuUtils.linkTargetReportAction(
        context: context,
        linkContext: captured(BookSource.official),
        fontSize: 20,
      ),
      isNotNull,
    );
  });

  testWidgets('the real menu opens the report submenu', (tester) async {
    final key = GlobalKey<AppContextMenuRegionState>();
    var linkTargetCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: AppContextMenuRegion(
              key: key,
              menuBuilder: (ctx, _) {
                context = ctx;
                return menu(
                  _link(),
                  onReportLinkTarget: () async => linkTargetCalls++,
                );
              },
              child: const SizedBox(width: 300, height: 300),
            ),
          ),
        ),
      ),
    );
    await key.currentState!.showMenu();
    await tester.pumpAndSettle();

    for (final old in _oldRows) {
      expect(find.text(old), findsNothing);
    }
    expect(find.text('על יעד הקישור'), findsNothing);
    await tester.tap(find.text('דווח על שגיאה'));
    await tester.pumpAndSettle();
    expect(find.text('על טעות בספר'), findsOneWidget);
    await tester.tap(find.text('על יעד הקישור'));
    await tester.pumpAndSettle();
    expect(linkTargetCalls, 1);
  });
}
