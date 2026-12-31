import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/zip_extraction_progress_dialog.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';

/// DD-07: דיאלוג ההתקדמות של חילוץ ZIP על המסגרת המשותפת, ואי אפשר לסגור
/// אותו ב-Escape בזמן הבדיקה.
void main() {
  testWidgets('הבדיקה מוצגת ב-AppDialogFrame עם ספינר והודעה', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => ZipExtractionProgressDialog.showAndExtract(
              context: context,
              path: Directory.systemTemp.path,
              onSuccess: (_) {},
              onError: (_) {},
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(AppDialogFrame), findsOneWidget);
    expect(find.text('מעבד תיקייה'), findsOneWidget);
    expect(find.byType(LoadingIndicator), findsOneWidget);
    expect(find.text('בודק תיקייה...'), findsOneWidget);
  });

  testWidgets('Enter על שאלת המחיקה משאיר את הקובץ הדחוס', (tester) async {
    final folder = Directory.systemTemp.createTempSync('zip_dialog_test');
    addTearDown(() => folder.deleteSync(recursive: true));
    final zip = File('${folder.path}/books.zip')
      ..writeAsBytesSync(
        ZipEncoder().encode(Archive()..add(ArchiveFile.string('a.txt', 'א'))),
      );
    var done = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => ZipExtractionProgressDialog.showAndExtract(
              context: context,
              path: folder.path,
              onSuccess: (_) => done = true,
              onError: (_) => done = true,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    Future<void> pumpUntil(bool Function() ready) async {
      for (var i = 0; i < 200 && !ready(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.tap(find.text('open'));
    final question = find.text('למחוק את הקובץ הדחוס?');
    await pumpUntil(() => question.evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 300));
    expect(question, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await pumpUntil(() => done);
    expect(done, isTrue);
    expect(zip.existsSync(), isTrue);
    await tester.pump(const Duration(seconds: 1));
  });
}
