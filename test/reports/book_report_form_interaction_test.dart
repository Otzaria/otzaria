import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/reports/bloc/book_report_draft_cubit.dart';
import 'package:otzaria/reports/repository/report_draft_store.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria/text_book/view/text_correction_editor.dart';

import '../test_helpers/memory_cache_provider.dart';

class _RecordingDraftStore extends ReportDraftStore {
  int writes = 0;

  @override
  Future<int> write({
    required String id,
    required String kind,
    required String title,
    required Map<String, dynamic> payload,
    required int revision,
    Map<String, dynamic>? attachments,
  }) async {
    writes++;
    return revision + 1;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    // שמירה בתור דורשת כתובת לחזרה; כאן היא כבר שמורה.
    await Settings.setValue<String>(
      SettingsRepository.keyErrorReportSenderEmail,
      'reader@example.com',
    );
  });

  testWidgets('focus and caret changes do not autosave a book report', (
    tester,
  ) async {
    final template = buildCorrectionTemplate('קטע לבדיקה.', 'קטע');
    final initialForm = <String, dynamic>{
      'mode': 'correction',
      'details': '',
      'proposedText': template.target,
      'proposalMode': 'replace',
    };
    final store = _RecordingDraftStore();
    final draft = BookReportDraftCubit(
      target: {'bookTitle': 'ספר לדוגמה'},
      initialForm: initialForm,
      store: store,
    );
    try {
      final changes = <Map<String, dynamic>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsTextScope(
            language: SettingsLanguage.hebrew,
            child: Scaffold(
              body: RegularReportTab(
                selectedText: 'קטע',
                fontSize: 18,
                directReportTargetLabel: 'אוצריא',
                correctionTemplate: template,
                initialForm: initialForm,
                onDraftChanged: (form) {
                  changes.add(form);
                  draft.updateForm(form);
                },
                onActionSelected: (_, _) {},
                onCancel: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // העורך מדווח את מצבו ההתחלתי; זה אינו שינוי ואינו נשמר.
      expect(changes, everyElement(equals(initialForm)));
      final initialChanges = changes.length;
      final details = find.descendant(
        of: find.byKey(const ValueKey('report-details-field')),
        matching: find.byType(TextField),
      );
      final field = tester.widget<TextField>(details);
      field.controller!.selection = const TextSelection.collapsed(offset: -1);
      field.focusNode!.requestFocus();
      await tester.pump();
      field.controller!.selection = const TextSelection.collapsed(offset: 0);
      await tester.pump(const Duration(milliseconds: 700));

      expect(changes, hasLength(initialChanges));
      expect(draft.hasContent, isFalse);
      expect(store.writes, 0);
      await draft.flush();
      expect(store.writes, 0);

      await tester.enterText(details, 'פירוט חדש');
      await tester.pump(const Duration(milliseconds: 700));
      expect(changes, hasLength(initialChanges + 1));
      expect(changes.last, {...initialForm, 'details': 'פירוט חדש'});
      expect(store.writes, 1);
      field.controller!.selection = const TextSelection.collapsed(offset: 1);
      await tester.pump();
      field.controller!.selection = const TextSelection.collapsed(offset: 2);
      await tester.pump(const Duration(milliseconds: 700));
      expect(changes, hasLength(initialChanges + 1));
      expect(store.writes, 1);
    } finally {
      // Session futures were created in this fake-clock zone. Close the Cubit
      // while the zone still pumps microtasks, rather than in addTearDown.
      await tester.pumpWidget(const SizedBox.shrink());
      await draft.close();
      expect(draft.isClosed, isTrue);
    }
  }, timeout: const Timeout(Duration(minutes: 1)));
}
