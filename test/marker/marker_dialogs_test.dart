import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/services/marker_note_requests.dart';
import 'package:otzaria/marker/view/widgets/marker_dialogs.dart';
import 'package:otzaria/marker/view/widgets/marker_note_view.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_note_draft_service.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';

import '../helpers/memory_settings_cache.dart';
import 'marker_test_helpers.dart';

const _line = 'בראשית ברא אלהים את השמים ואת הארץ';

void main() {
  late MarkerHighlight mark;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    mark = highlightFor(
      'm1',
      [segmentFor(2, _line, 'אלהים')],
      tags: const ['עיון'],
      note: const MarkerNote(content: 'הערה', plain: 'הערה'),
    );
  });

  tearDown(MarkerNoteRequests.reset);

  Future<void> openEditor(
    WidgetTester tester, {
    VoidCallback? openNotes,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    editMarkerNote(context, mark, openNotes: openNotes),
                child: const Text('עריכה'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('עריכה'));
    await tester.pumpAndSettle();
  }

  PersonalNoteEditorDialog dialog(WidgetTester tester) =>
      tester.widget(find.byType(PersonalNoteEditorDialog));

  testWidgets('the popup editor starts with the tags of the mark and saves '
      'from inside the editor', (tester) async {
    await openEditor(tester);
    final editor = dialog(tester);
    expect(editor.initialTags, ['עיון']);
    expect(editor.initialContent, 'הערה');
    expect(editor.draftNoteId, markerNoteDraftId(mark));
    // השמירה, עם התגיות שבעורך, נעשית בתוך העורך ולא אחרי שנסגר.
    expect(editor.onSave, isNotNull);
  });

  testWidgets('tags kept in an unsaved draft come back with it', (
    tester,
  ) async {
    await tester.runAsync(
      () => PersonalNoteDraftService().saveDraft(
        bookId: mark.bookTitle,
        noteId: markerNoteDraftId(mark),
        draft: PersonalNoteDraft(
          content: 'טיוטה',
          contentPlain: 'טיוטה',
          contentFormat: PersonalNoteContentFormat.plain,
          tags: const ['עיון', 'חדש'],
          updatedAt: DateTime.utc(2026),
        ),
      ),
    );
    await openEditor(tester);
    final editor = dialog(tester);
    expect(editor.initialContent, 'טיוטה');
    expect(editor.initialTags, ['עיון', 'חדש']);
  });

  testWidgets('with a notes panel the editor is asked for there, and falls '
      'back to the popup when no card shows it', (tester) async {
    var opened = 0;
    await openEditor(tester, openNotes: () => opened++);
    expect(opened, 1);
    expect(MarkerNoteRequests.editing.value, isNot(contains(mark.id)));
    expect(dialog(tester).initialTags, ['עיון']);
  });

  // שני הכפתורים מאותו קטלוג: באנגלית אין "שמור" ליד "Cancel".
  testWidgets('the tags dialog labels both buttons in the same language', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => SettingsTextScope(
          language: SettingsLanguage.english,
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => askMarkerTags(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('שמור'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });
}
