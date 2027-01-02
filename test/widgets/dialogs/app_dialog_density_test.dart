import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_header.dart';

ThemeData _theme({required bool compact}) => AppThemeData.light(
  AppThemeData.createColorScheme(AppSeedColors.defaultLight, Brightness.light),
  compactMenuMode: compact,
);

Future<void> _pump(
  WidgetTester tester, {
  required bool compact,
  Size window = const Size(1024, 600),
  AppDialogSize size = AppDialogSize.medium,
  bool scrollable = false,
}) async {
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      themeAnimationDuration: Duration.zero,
      theme: _theme(compact: compact),
      home: Scaffold(
        body: AppDialogFrame(
          title: 'כותרת',
          icon: Icons.folder,
          size: size,
          scrollable: scrollable,
          actions: [TextButton(onPressed: () {}, child: const Text('אישור'))],
          child: const Text('גוף'),
        ),
      ),
    ),
  );
}

EdgeInsetsGeometry _bodyPadding(WidgetTester tester) => tester
    .widget<Padding>(
      find.ancestor(of: find.text('גוף'), matching: find.byType(Padding)).first,
    )
    .padding;

EdgeInsetsGeometry _actionsPadding(WidgetTester tester) => tester
    .widget<Padding>(
      find
          .ancestor(of: find.text('אישור'), matching: find.byType(Padding))
          .at(1),
    )
    .padding;

EdgeInsetsGeometry _bandPadding(WidgetTester tester) => tester
    .widget<Container>(
      find
          .descendant(
            of: find.byType(AppDialogHeader),
            matching: find.byType(Container),
          )
          .first,
    )
    .padding!;

void main() {
  group('מסגרת הדיאלוג לפי הצפיפות', () {
    testWidgets('רגיל: ריפוד 24/16, רצועה 8, תג 40', (tester) async {
      await _pump(tester, compact: false);
      expect(_bodyPadding(tester), const EdgeInsets.fromLTRB(24, 16, 24, 16));
      expect(_actionsPadding(tester), const EdgeInsets.fromLTRB(24, 0, 24, 16));
      expect(
        _bandPadding(tester),
        const EdgeInsetsDirectional.fromSTEB(24, 8, 8, 8),
      );
      expect(tester.getSize(find.byType(AppDialogIconBadge)).width, 40);
    });

    testWidgets('מצומצם: ריפוד 16/8, רצועה נמוכה, תג 32', (tester) async {
      await _pump(tester, compact: false);
      final regularHeader = tester.getSize(find.byType(AppDialogHeader));
      await _pump(tester, compact: true);
      expect(_bodyPadding(tester), const EdgeInsets.fromLTRB(16, 8, 16, 8));
      expect(_actionsPadding(tester), const EdgeInsets.fromLTRB(16, 0, 16, 8));
      expect(
        _bandPadding(tester),
        const EdgeInsetsDirectional.fromSTEB(16, 4, 8, 4),
      );
      expect(tester.getSize(find.byType(AppDialogIconBadge)).width, 32);
      expect(
        tester.getSize(find.byType(AppDialogHeader)).height,
        lessThan(regularHeader.height),
      );
    });

    testWidgets('גוף גולל: הריפוד התחתון עובר לכפתורים גם במצומצם', (
      tester,
    ) async {
      await _pump(tester, compact: true, scrollable: true);
      expect(_actionsPadding(tester), const EdgeInsets.fromLTRB(16, 8, 16, 8));
    });

    testWidgets('ריפוד מפורש לא משתנה לפי הצפיפות', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          themeAnimationDuration: Duration.zero,
          theme: _theme(compact: true),
          home: const Scaffold(
            body: AppDialogFrame(
              title: 'כותרת',
              icon: Icons.folder,
              padding: EdgeInsets.all(4),
              child: Text('גוף'),
            ),
          ),
        ),
      );
      expect(_bodyPadding(tester), const EdgeInsets.all(4));
    });

    for (final compact in [false, true]) {
      testWidgets('מסך מלא לפי גודל החלון בלבד (compact=$compact)', (
        tester,
      ) async {
        bool fullscreen() =>
            tester.widget<Dialog>(find.byType(Dialog)).insetPadding !=
                AppDialogSize.inset &&
            tester.widget<Dialog>(find.byType(Dialog)).insetPadding !=
                AppDialogSize.compactInset;
        await _pump(tester, compact: compact, size: AppDialogSize.large);
        expect(fullscreen(), isFalse);
        await _pump(
          tester,
          compact: compact,
          size: AppDialogSize.large,
          window: const Size(500, 800),
        );
        expect(fullscreen(), isTrue);
      });
    }
  });
}
