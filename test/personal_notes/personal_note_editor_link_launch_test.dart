import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

class _UrlLauncher extends UrlLauncherPlatform {
  final opened = <String>[];
  @override
  LinkDelegate? get linkDelegate => null;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add(url);
    return true;
  }
}

void main() {
  Future<void> verifyLaunch(
    WidgetTester tester,
    String url, {
    String? pastedUrl,
    bool lineTab = false,
  }) async {
    final launcher = _UrlLauncher();
    final original = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = original);

    final controller = buildPersonalNoteEditorController(
      initialContent: pastedUrl != null
          ? ''
          : jsonEncode([
              {
                'insert': 'בנדרים',
                'attributes': {'link': url},
              },
              {'insert': '\n'},
            ]),
      initialFormat: PersonalNoteContentFormat.quillDelta,
    );
    final focusNode = FocusNode();
    final scrollController = ScrollController();
    addTearDown(() {
      controller.dispose();
      focusNode.dispose();
      scrollController.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PersonalNoteEditorBody(
            controller: controller,
            focusNode: focusNode,
            scrollController: scrollController,
            autofocus: false,
            bookId: 'מסכת נדרים',
            linkableNotes: const [],
          ),
        ),
      ),
    );

    if (pastedUrl != null) {
      await tester.tap(find.byTooltip('הוסף קישור'));
      await tester.pumpAndSettle();
      if (lineTab) {
        await tester.tap(find.text('קישור לספר'));
        await tester.pumpAndSettle();
      }
      await tester.enterText(
        find.widgetWithText(TextField, lineTab ? 'מספר שורה' : 'כתובת הקישור'),
        pastedUrl,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'טקסט לקישור (אופציונלי)'),
        'בנדרים',
      );
      await tester.tap(find.widgetWithText(ActionButton, 'הוסף'));
      await tester.pumpAndSettle();
    }

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    await tester.tapOnText(find.textRange.ofSubstring('בנדרים'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(launcher.opened, [url]);
  }

  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  const otzariaUrl = 'otzaria://open/book/1961?index=3&mark';
  testWidgets(
    'Ctrl+לחיצה על קישור otzaria:// בעורך אינה מוסיפה https://',
    (
      tester,
    ) => verifyLaunch(tester, otzariaUrl),
    variant: windows,
  );

  testWidgets(
    'הדבקת סכמת OTZARIA באותיות גדולות בשדה השורה נפתחת ב־Ctrl+לחיצה',
    (
      tester,
    ) => verifyLaunch(
      tester,
      otzariaUrl,
      pastedUrl: 'OTZARIA://open/book/1961?index=3&mark',
      lineTab: true,
    ),
    variant: windows,
  );

  testWidgets(
    'הדבקת סכמת ZAYIT באותיות גדולות נפתחת ב־Ctrl+לחיצה',
    (
      tester,
    ) => verifyLaunch(
      tester,
      'zayit://book/1961/line/3',
      pastedUrl: 'ZAYIT://book/1961/line/3',
    ),
    variant: windows,
  );
}
