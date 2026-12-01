import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/services/personal_note_draft_service.dart';
import 'package:otzaria/personal_notes/widgets/inline_note_editor.dart';
import 'package:otzaria/personal_notes/widgets/note_tile.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';

import '../test_helpers/memory_cache_provider.dart';

final _tagInput = find.byKey(const ValueKey('personal-note-new-tag'));
final _addTag = find.byKey(const ValueKey('personal-note-add-tag'));
final _note = PersonalNote(
  id: 'tagged',
  bookId: 'ספר תגיות',
  lineNumber: 1,
  lastKnownLineNumber: null,
  status: PersonalNoteStatus.located,
  content: 'תוכן ההערה',
  contentPlain: 'תוכן ההערה',
  contentFormat: PersonalNoteContentFormat.plain,
  tags: const ['הלכה'],
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

Widget _host(Widget child) => RepositoryProvider(
  create: (_) => SettingsRepository(),
  child: BlocProvider(
    create: (context) =>
        SettingsBloc(repository: context.read<SettingsRepository>()),
    child: MaterialApp(
      builder: (_, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(body: child),
    ),
  ),
);

Future<void> _tapAction(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(ActionButton, label).last);
  await tester.pumpAndSettle();
}

Future<void> _showTags(WidgetTester tester) async {
  await tester.ensureVisible(find.byTooltip('תגיות'));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('תגיות'));
  await tester.pumpAndSettle();
}

Future<void> _openDialog(
  WidgetTester tester,
  List<PersonalNoteEditorResult> saved,
) async {
  await tester.pumpWidget(
    _host(
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => PersonalNoteEditorDialog(
              initialContent: _note.content,
              initialTags: _note.tags,
              bookId: _note.bookId,
              draftNoteId: _note.id,
              onSave: (result) async => saved.add(result),
            ),
          ),
          child: const Text('פתח'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('פתח'));
  await tester.pumpAndSettle();
  await _showTags(tester);
}

Future<void> _openTile(WidgetTester tester) async {
  await tester.pumpWidget(
    _host(
      SingleChildScrollView(
        child: NoteTile(
          note: _note,
          bookId: _note.bookId,
          defaultExpanded: true,
          linkableNotes: const [],
          onSave: (_) {},
          onDelete: () {},
          onLinkTap: (_) {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

PersonalNoteEditorResult _result(WidgetTester tester) => tester
    .widget<PersonalNoteEditorBody>(
      find.byType(PersonalNoteEditorBody),
    )
    .controller
    .buildResult();

void main() {
  setUp(() async => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets('לעורך יש שדה הוספת תגית נפרד מתוכן ההערה', (tester) async {
    final controller = buildPersonalNoteEditorController(
      initialContent: 'תוכן ההערה',
      initialFormat: PersonalNoteContentFormat.plain,
    );
    final focus = FocusNode();
    final scroll = ScrollController();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      focus.dispose();
      scroll.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PersonalNoteEditorBody(
            controller: controller,
            focusNode: focus,
            scrollController: scroll,
            autofocus: false,
            linkableNotes: const [],
          ),
        ),
      ),
    );

    await _showTags(tester);
    expect(find.byKey(const ValueKey('personal-note-new-tag')), findsOneWidget);
    expect(controller.buildResult().content, 'תוכן ההערה');
  });

  for (final format in PersonalNoteContentFormat.values) {
    test('עריכת תגיות בלבד משמרת את ייצוג התוכן המקורי: ${format.name}', () {
      final content = format == PersonalNoteContentFormat.plain
          ? 'תוכן ההערה'
          : '[{  "insert": "תוכן ההערה\\n"}]';
      final controller = buildPersonalNoteEditorController(
        initialContent: content,
        initialFormat: format,
        initialContentPlain: 'תוכן ההערה',
        initialTags: ['הלכה'],
      );
      addTearDown(controller.dispose);
      controller.tagInputController.text = '  לימוד   יומי ';
      controller.addTag();
      controller.tagInputController.text = 'הלכה';
      controller.addTag();
      controller.removeTag('הלכה');
      controller.tagInputController.text = 'נושא, משנה';
      final result = controller.buildResult();
      expect(result.tags, ['לימוד יומי', 'נושא, משנה']);
      expect(result.content, content);
      expect(result.contentPlain, 'תוכן ההערה');
      expect(result.contentFormat, format);
      expect(controller.quillController.hasUndo, isFalse);
    });
  }

  testWidgets('הוספה ב־Enter והסרה נשמרות עם תגית שעדיין בשדה הקלט', (
    tester,
  ) async {
    final saved = <PersonalNoteEditorResult>[];
    await _openDialog(tester, saved);
    await tester.enterText(_tagInput, 'לימוד');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PersonalNoteEditorBody>(find.byType(PersonalNoteEditorBody))
          .controller
          .tagFocusNode
          .hasFocus,
      isTrue,
    );
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(InputChip, 'הלכה'),
        matching: find.byTooltip('הסר תגית'),
      ),
    );
    await tester.enterText(_tagInput, 'אגדה');
    await _tapAction(tester, 'שמור');
    expect(saved.single.tags, ['לימוד', 'אגדה']);
    expect(saved.single.content, _note.content);
    expect(saved.single.contentFormat, _note.contentFormat);
    expect(find.byType(PersonalNoteEditorDialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Ctrl+Enter משדה התגית שומר בלי לשנות את תוכן ההערה', (
    tester,
  ) async {
    ShortcutHelper.isMacForTesting = false;
    addTearDown(() => ShortcutHelper.isMacForTesting = null);
    final saved = <PersonalNoteEditorResult>[];
    await _openDialog(tester, saved);
    await tester.enterText(_tagInput, 'אגדה');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(saved.single.tags, ['הלכה', 'אגדה']);
    expect(saved.single.content, _note.content);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('ביטול אחרי שינוי תגיות בלבד מציע טיוטה ואינו שומר הערה', (
    tester,
  ) async {
    final saved = <PersonalNoteEditorResult>[];
    await _openDialog(tester, saved);
    await tester.enterText(_tagInput, 'אגדה');
    await _tapAction(tester, 'ביטול');
    expect(find.text('שמור טיוטה'), findsOneWidget);
    await _tapAction(tester, 'שמור טיוטה');
    expect(saved, isEmpty);
    final draft = await PersonalNoteDraftService().loadDraft(
      bookId: _note.bookId,
      noteId: _note.id,
    );
    expect(draft!.tags, ['הלכה', 'אגדה']);
    expect(draft.content, _note.content);
    await tester.pumpWidget(const SizedBox.shrink());
    await _openTile(tester);
    expect(_result(tester).tags, ['הלכה', 'אגדה']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  for (final tags in <List<String>?>[null, []]) {
    testWidgets(
      'טיוטת תגיות ${tags == null ? 'ישנה' : 'ריקה'} משוחזרת בכרטיס ההערה',
      (tester) async {
        await PersonalNoteDraftService().saveDraft(
          bookId: _note.bookId,
          noteId: _note.id,
          draft: PersonalNoteDraft(
            content: _note.content,
            contentPlain: _note.contentPlain,
            contentFormat: _note.contentFormat,
            tags: tags,
            updatedAt: DateTime(2026),
          ),
        );
        await _openTile(tester);
        expect(_result(tester).tags, tags ?? _note.tags);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }

  testWidgets('שינוי תגיות בחלונית נשמר אוטומטית, וביטול מפורש משליך אותו', (
    tester,
  ) async {
    await _openTile(tester);
    await tester.tap(find.byTooltip('עריכה'));
    await tester.pumpAndSettle();
    await _showTags(tester);
    await tester.enterText(_tagInput, 'אגדה');
    await tester.pump(const Duration(milliseconds: 300));
    final drafts = PersonalNoteDraftService();
    expect(
      (await drafts.loadDraft(bookId: _note.bookId, noteId: _note.id))!.tags,
      ['הלכה', 'אגדה'],
    );
    final version = drafts.draftVersion(bookId: _note.bookId, noteId: _note.id);
    tester
        .widget<PersonalNoteEditorBody>(find.byType(PersonalNoteEditorBody))
        .controller
        .tagInputController
        .selection = const TextSelection.collapsed(
      offset: 0,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      drafts.draftVersion(bookId: _note.bookId, noteId: _note.id),
      version,
    );
    await tester.tap(find.byTooltip('ביטול'));
    await tester.pumpAndSettle();
    await _tapAction(tester, 'סגור בלי לשמור');
    expect(
      await drafts.loadDraft(bookId: _note.bookId, noteId: _note.id),
      isNull,
    );
    await tester.tap(find.byTooltip('עריכה'));
    await tester.pumpAndSettle();
    expect(_result(tester).tags, _note.tags);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('הקלדה מהירה בתגית אינה מאבדת פוקוס לניסיון הפתיחה של העורך', (
    tester,
  ) async {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
    await tester.pumpWidget(
      _host(
        SingleChildScrollView(
          child: InlineNoteEditor(
            note: _note,
            bookId: _note.bookId,
            linkableNotes: const [],
            onSave: (_) {},
            onCancel: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('תגיות'));
    await tester.pump();
    await tester.enterText(_tagInput, 'אגדה');
    await tester.pump(const Duration(milliseconds: 500));
    final controller = tester
        .widget<PersonalNoteEditorBody>(find.byType(PersonalNoteEditorBody))
        .controller;
    expect(controller.tagFocusNode.hasFocus, isTrue);
    expect(_tagInput.hitTestable(), findsOneWidget);
    expect(controller.buildResult().content, _note.content);
    expect(controller.buildResult().tags, ['הלכה', 'אגדה']);
  });

  testWidgets('אפשר להסיר תגית ארוכה בעורך צר', (tester) async {
    tester.view.physicalSize = const Size(360, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final saved = <PersonalNoteEditorResult>[];
    await _openDialog(tester, saved);
    await tester.enterText(_tagInput, List.filled(30, 'תגית ארוכה').join(' '));
    await tester.pumpAndSettle();
    await tester.tap(_addTag);
    await tester.pumpAndSettle();
    final delete = find.byTooltip('הסר תגית').last;
    await tester.ensureVisible(delete);
    expect(delete.hitTestable(), findsOneWidget);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(_result(tester).tags, ['הלכה']);
    expect(tester.takeException(), isNull);
    await _tapAction(tester, 'ביטול');
  });

  testWidgets('תגיות פתוחות אינן מכווצות את הכתיבה מעל מקלדת', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 360);
    addTearDown(tester.view.reset);
    final saved = <PersonalNoteEditorResult>[];
    await _openDialog(tester, saved);
    await tester.enterText(_tagInput, 'לימוד');
    final editor = tester.widget<quill.QuillEditor>(
      find.byType(quill.QuillEditor),
    );
    editor.focusNode.requestFocus();
    await tester.pumpAndSettle();
    final editorBox = find.ancestor(
      of: find.byType(quill.QuillEditor),
      matching: find.byWidgetPredicate(
        (widget) => widget is SizedBox && widget.child is RawGestureDetector,
      ),
    );
    var visible = tester
        .getRect(editorBox)
        .deflate(editor.config.padding.resolve(TextDirection.rtl).top);
    for (final viewport
        in find
            .ancestor(
              of: find.byType(quill.QuillEditor),
              matching: find.byType(Scrollable),
            )
            .evaluate()) {
      visible = visible.intersect(
        tester.getRect(
          find.byElementPredicate((element) => element == viewport),
        ),
      );
    }
    visible = visible.intersect(const Rect.fromLTWH(0, 0, 360, 280));
    expect(visible.height, greaterThanOrEqualTo(32));
    expect(
      find.widgetWithText(ActionButton, 'שמור').hitTestable(),
      findsOneWidget,
    );
    await _tapAction(tester, 'שמור');
    expect(saved.single.tags, ['הלכה', 'לימוד']);
  });
}
