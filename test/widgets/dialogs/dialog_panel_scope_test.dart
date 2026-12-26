import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialog_panel_scope.dart';

void main() {
  testWidgets('תחת DialogPanelScope המסגרת היא תוכן חלונית ולא Dialog', (
    tester,
  ) async {
    var closed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 440,
            child: DialogPanelScope(
              close: () => closed++,
              child: const AppDialogFrame(
                icon: FluentIcons.search_24_regular,
                title: 'חיפוש',
                child: Text('תוכן'),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Dialog), findsNothing);
    expect(find.text('תוכן'), findsOneWidget);
    await tester.tap(find.byIcon(FluentIcons.dismiss_24_regular));
    expect(closed, 1);
  });

  testWidgets('dismisserOf סוגר את החלונית, ובלעדיה את ה-route', (
    tester,
  ) async {
    var closed = 0;
    late BuildContext inside;
    Widget probe() => Builder(
      builder: (context) {
        inside = context;
        return const SizedBox();
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: DialogPanelScope(close: () => closed++, child: probe()),
      ),
    );
    DialogPanelScope.dismisserOf(inside)();
    expect(closed, 1);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(home: const SizedBox()));
    showDialog<void>(
      context: tester.element(find.byType(SizedBox)),
      builder: (_) => probe(),
    );
    await tester.pumpAndSettle();
    DialogPanelScope.dismisserOf(inside)();
    await tester.pumpAndSettle();
    expect(find.byType(Builder, skipOffstage: false), isNotNull);
    expect(closed, 1);
    expect(inside.mounted, isFalse);
  });
}
