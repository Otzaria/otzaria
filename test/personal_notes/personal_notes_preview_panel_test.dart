// #8191: הערה אישית בריחוף מוצגת בחלונית של הקישורים והמפרשים, עם כותרת
// שאומרת שזו הערה, ברוחב ההערה, ובגובה מוגבל עם פס גלילה גלוי.
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';

import '../test_helpers/stub_settings_bloc.dart';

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
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = _screen;
    addTearDown(tester.view.reset);
    final settings = StubSettingsBloc(SettingsState.initial());
    addTearDown(settings.close);
    late BuildContext host;
    await tester.pumpWidget(
      BlocProvider<SettingsBloc>.value(
        value: settings,
        child: MaterialApp(
          locale: const Locale('he'),
          supportedLocales: const [Locale('he')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          scrollBehavior: const EdgeScrollbarBehavior.right(),
          theme: AppThemeData.light(
            AppThemeData.createColorScheme(
              AppSeedColors.defaultLight,
              Brightness.light,
            ),
            compactMenuMode: false,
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

      expect(
        find.widgetWithText(PreviewPanelTitle, 'הערה אישית'),
        findsOneWidget,
      );
      final size = tester.getSize(panel);
      expect(size.width, lessThan(250));
      expect(size.height, lessThan(110));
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

      expect(tester.getSize(panel).height, lessThan(240));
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

  testWidgets('הכותרת אינה מעתיקה בחירה מגוף ההערה שנגלל תחתיה', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final clipboardWrites = <MethodCall>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboardWrites.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await open(tester, [_note(longText)]);
    final editor = tester.state<quill.QuillEditorState>(
      find.byType(quill.QuillEditor),
    );
    editor.controller.updateSelection(
      const TextSelection(baseOffset: 0, extentOffset: 4),
      quill.ChangeSource.local,
    );
    positionOf(tester).jumpTo(40);
    await tester.pumpAndSettle();
    expect(editor.controller.getPlainText(), 'שורה');

    await tester.tapAt(
      tester.getCenter(find.text('הערה אישית')),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('העתק'));
    await tester.pumpAndSettle();

    expect(clipboardWrites, isEmpty);
  }, variant: desktop);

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
}
