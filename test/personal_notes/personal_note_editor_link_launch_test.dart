import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor.dart';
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

// #7254: Ctrl+לחיצה על קישור אוצריא בעורך ההערה פתחה בדפדפן https://otzaria://...
void main() {
  testWidgets('Ctrl+לחיצה על קישור otzaria:// בעורך אינה מוסיפה https://', (
    tester,
  ) async {
    final launcher = _UrlLauncher();
    final original = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = original);

    const url = 'otzaria://open/book/1961?index=3&mark';
    final controller = buildPersonalNoteEditorController(
      initialContent: jsonEncode([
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
            linkableNotes: const [],
          ),
        ),
      ),
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    await tester.tapOnText(find.textRange.ofSubstring('בנדרים'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(launcher.opened, [url]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
