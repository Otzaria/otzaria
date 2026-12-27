// הצצת "הערות" בתפריט המפרשים (#7926): אותה הדרגה כמו הצצת מפרש (#7203).
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/commentator_links_preview.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/selection/pen_selection_gestures.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

import '../../test_helpers/stub_settings_bloc.dart';

void main() {
  testWidgets('גלילה לסוף ההערות טוענת את הבאות בלי לחיצה (#8171)', (
    tester,
  ) async {
    final settings = StubSettingsBloc(SettingsState.initial());
    addTearDown(settings.close);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: 200,
                child: CommentatorNotesPreview(
                  notes: [
                    for (var index = 0; index < 20; index++)
                      (lineIndex: index, html: 'הערה ${index + 1}. ' * 12),
                  ],
                  onOpen: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    int shown() => find.byType(SmartTextWidget).evaluate().length;
    expect(shown(), kCommentatorPreviewInitialCount);

    await tester.scrollUntilVisible(
      find.textContaining('הצג עוד'),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();

    expect(shown(), kCommentatorPreviewInitialCount + kCommentatorPreviewStep);
    expect(find.text('הצג עוד (12)'), findsOneWidget);
  });

  testWidgets('מציג 3 הערות ו"הצג עוד" לשאר; לחיצה על הכותרת פותחת', (
    tester,
  ) async {
    final settings = StubSettingsBloc(SettingsState.initial());
    addTearDown(settings.close);
    var opened = 0;
    final notes = [for (var i = 1; i <= 5; i++) 'הערה מספר $i'];

    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: Scaffold(
            body: CommentatorNotesPreview(
              notes: [
                for (final (index, html) in notes.indexed)
                  (lineIndex: index, html: html),
              ],
              onOpen: () => opened++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    List<String> shown() => tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .map((widget) => widget.text)
        .toList();
    expect(shown(), notes.take(kCommentatorPreviewInitialCount));
    await tester.tap(find.text('הצג עוד (2)'));
    await tester.pumpAndSettle();
    expect(shown(), notes);
    expect(find.textContaining('הצג עוד'), findsNothing);

    await tester.tap(find.text('הערות'));
    await tester.pumpAndSettle();
    expect(opened, 1);
  });

  for (final exceedsLimit in [false, true]) {
    testWidgets('העתקת הערות סופרת שורות מקור: חורג=$exceedsLimit', (
      tester,
    ) async {
      final settings = StubSettingsBloc(SettingsState.initial());
      addTearDown(settings.close);
      addTearDown(LinkPreviewOverlay.dismiss);
      final clipboard = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      late BuildContext host;
      await tester.pumpWidget(
        BlocProvider<SettingsBloc>.value(
          value: settings,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  host = context;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );
      const limit = BookProtection.copySegmentLimit;
      final token = LinkPreviewOverlay.showBesideMenuItem(
        host,
        minWidth: 0,
        itemGlobalRect: const Rect.fromLTWH(500, 100, 100, 30),
        contentBuilder: (_) => CommentatorNotesPreview(
          notes: [
            for (var index = 0; index < limit; index++)
              (lineIndex: index, html: 'הערה ${index + 1}'),
            (lineIndex: exceedsLimit ? limit : limit - 1, html: 'הערה נוספת'),
          ],
          protection: const BookProtection(level: 1),
          onOpen: () {},
        ),
      );
      await tester.pumpAndSettle();
      final more = find.textContaining('הצג עוד');
      // גלילה אל הכפתור בסוף רשימה גוללת טוענת את המנה הבאה בעצמה (#8171),
      // ואז הכפתור יורד מתחת לחלונית; כשאין גלילה הלחיצה טוענת.
      for (var i = 0; i < 20 && more.evaluate().isNotEmpty; i++) {
        await tester.ensureVisible(more);
        await tester.pumpAndSettle();
        if (more.evaluate().isEmpty) break;
        await tester.tap(more, warnIfMissed: false);
        await tester.pumpAndSettle();
      }
      expect(more, findsNothing);

      final region = find.byType(SelectableRegion);
      final regionState = tester.state<SelectableRegionState>(region);
      regionState.selectAll();
      await tester.pump();
      Actions.invoke(tester.element(region), CopySelectionTextIntent.copy);
      await tester.pump();
      expect(clipboard, hasLength(exceedsLimit ? 0 : 1));
      clipboard.clear();

      final menu = find.byType(AppContextMenuRegion);
      tester
          .widget<AppContextMenuRegion>(menu)
          .menuBuilder(tester.element(menu), tester.getCenter(menu))
          .singleWhere((entry) => entry.label == 'העתק')
          .onTap!();
      await tester.pump();
      expect(clipboard, hasLength(exceedsLimit ? 0 : 1));

      final drag = tester.widget<SelectedTextDragRegion>(
        find.byType(SelectedTextDragRegion),
      );
      final dragAll = drag.captureContent(drag.selectedText()!)!;
      regionState.clearSelection();
      await tester.pump();
      final lastNote = tester.element(find.byType(SmartTextWidget).last);
      final handler = SelectionContainer.maybeOf(lastNote)! as SelectionHandler;
      handler.dispatchSelectionEvent(const SelectAllSelectionEvent());
      final partialSelection = handler.getSelectedContent();
      expect(partialSelection?.plainText, 'הערה נוספת');
      tester
          .widget<PenSelectionGestures>(find.byType(PenSelectionGestures))
          .onSelectionChanged!(partialSelection);
      clipboard.clear();
      Actions.invoke(tester.element(region), CopySelectionTextIntent.copy);
      await tester.pump();
      expect(clipboard, ['הערה נוספת']);

      final dragPartial = drag.captureContent(drag.selectedText()!)!;
      LinkPreviewOverlay.dismiss(token: token);
      await tester.pumpAndSettle();
      expect(find.byType(CommentatorNotesPreview), findsNothing);
      expect(await dragAll(), exceedsLimit ? isNull : isNotNull);
      expect((await dragPartial())?.plainText, 'הערה נוספת');
    });
  }
}
