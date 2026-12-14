import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/utils/ui/context_menu_utils.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

import '../test_helpers/context_menu_description.dart';

/// מקבע את שורת האייקונים של תפריט ההקשר של מפרש: פריטים, אייקונים, רמזים,
/// מצב פעיל, והפעולה שכל אייקון מפעיל.
void main() {
  final link = Link(
    heRef: 'רש"י פסוק א',
    index1: 12,
    path2: 'רש"י על שבת',
    index2: 5,
    connectionType: 'COMMENTARY',
    targetBookId: 42,
    targetSource: BookSource.user,
  );

  Future<List<AppContextMenuEntry>> buildMenu(
    WidgetTester tester, {
    String? selectedText,
    Link? target,
    VoidCallback? onCopy,
  }) async {
    late List<AppContextMenuEntry> entries;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              entries = ContextMenuUtils.buildCommentaryContextMenu(
                context: context,
                link: target ?? link,
                openBookCallback: (_) {},
                fontSize: 16,
                displayProfile: TextDisplayProfile.defaults,
                savedSelectedText: selectedText,
                onCopySelected: onCopy ?? () {},
              );
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    return entries;
  }

  List<String> iconRow(List<AppContextMenuEntry> entries) =>
      describeContextMenu([entries.first], withIcons: true);

  testWidgets('בלי בחירה', (tester) async {
    expect(iconRow(await buildMenu(tester)), [
      '[חיפוש "חיפוש בכל הספרים" <f4d3 FluentSystemIcons-Regular fluentui_system_icons> (disabled) | העתקה "null" <f32c FluentSystemIcons-Regular fluentui_system_icons> (disabled) | הערה "null" <f56f FluentSystemIcons-Regular fluentui_system_icons> | קישור "null" <e0b1 OtzariaIcons otzaria_icons> >]',
    ]);
  });

  testWidgets('עם בחירה', (tester) async {
    expect(iconRow(await buildMenu(tester, selectedText: 'שבת')), [
      '[חיפוש "חיפוש "שבת" בכל הספרים" <f4d3 FluentSystemIcons-Regular fluentui_system_icons> | העתקה "null" <f32c FluentSystemIcons-Regular fluentui_system_icons> | הערה "null" <f56f FluentSystemIcons-Regular fluentui_system_icons> | קישור "null" <e0b1 OtzariaIcons otzaria_icons> >]',
    ]);
  });

  testWidgets('בלי מזהה ספר אין אייקון קישור', (tester) async {
    final noId = Link(
      heRef: 'רש"י פסוק א',
      index1: 12,
      path2: 'רש"י על שבת',
      index2: 5,
      connectionType: 'COMMENTARY',
    );
    expect(iconRow(await buildMenu(tester, target: noId)), [
      '[חיפוש "חיפוש בכל הספרים" <f4d3 FluentSystemIcons-Regular fluentui_system_icons> (disabled) | העתקה "null" <f32c FluentSystemIcons-Regular fluentui_system_icons> (disabled) | הערה "null" <f56f FluentSystemIcons-Regular fluentui_system_icons>]',
    ]);
  });

  testWidgets('העתקה וקישור מפעילים את הפעולה הנכונה', (tester) async {
    var copies = 0;
    final entries = await buildMenu(
      tester,
      selectedText: 'שבת',
      onCopy: () => copies++,
    );
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final actions = entries.first.iconRowActions!;
    actions.firstWhere((a) => a.label == 'העתקה').onTap!();
    expect(copies, 1);
    final linkActions = actions
        .firstWhere((a) => a.label == 'קישור')
        .submenuBuilder!();
    expect(linkActions.map((a) => a.label), [
      'העתק קישור למקטע זה',
      'העתק קישור עם הדגשת המקטע',
      'העתק קישור עם הדגשת הטקסט',
    ]);
    await tester.runAsync(() async => linkActions.first.onTap!());
    await tester.pump();
    expect(copied, 'otzaria://open/book/42?source=user&index=4');
  });
}
