// Regression test for the startup auto-reindex flow.
// Verifies the pure decision function used by main_window_screen._resolveStartupIndexing
// (see lib/navigation/startup_indexing_decision.dart). This is the actual function
// production calls, not a copy.

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/startup_indexing_decision.dart';

void main() {
  group('decideStartupIndexing', () {
    test(
      'regression: נדרש איפוס + עדכון אוטומטי דלוק -> איפוס אוטומטי ואינדוקס',
      () {
        final decision = decideStartupIndexing(
          requiresManualReindex: true,
          autoUpdateIndex: true,
          hasUnindexedBooks: true,
        );

        expect(decision, StartupIndexingDecision.autoReindexThenStart);
      },
    );

    test('נדרש איפוס + עדכון אוטומטי כבוי -> דיאלוג אישור משתמש', () {
      final decision = decideStartupIndexing(
        requiresManualReindex: true,
        autoUpdateIndex: false,
        hasUnindexedBooks: false,
      );

      expect(decision, StartupIndexingDecision.promptManualReindex);
    });

    test('נדרש איפוס -> איפוס גם כשכל הספרים מאונדקסים (סכמה ישנה)', () {
      final decision = decideStartupIndexing(
        requiresManualReindex: true,
        autoUpdateIndex: true,
        hasUnindexedBooks: false,
      );

      expect(decision, StartupIndexingDecision.autoReindexThenStart);
    });

    test('עדכון אוטומטי דלוק + יש ספרים לא מאונדקסים -> אינדוקס רגיל', () {
      final decision = decideStartupIndexing(
        requiresManualReindex: false,
        autoUpdateIndex: true,
        hasUnindexedBooks: true,
      );

      expect(decision, StartupIndexingDecision.startIndexing);
    });

    test(
      'עדכון אוטומטי דלוק אך הכל מאונדקס -> בדיקת סטטוס בלבד (לא אינדוקס בכל עלייה)',
      () {
        final decision = decideStartupIndexing(
          requiresManualReindex: false,
          autoUpdateIndex: true,
          hasUnindexedBooks: false,
        );

        expect(decision, StartupIndexingDecision.checkIndexStatus);
      },
    );

    test('עדכון אוטומטי כבוי -> בדיקת סטטוס בלבד, גם כשיש ספרים חסרים', () {
      final decision = decideStartupIndexing(
        requiresManualReindex: false,
        autoUpdateIndex: false,
        hasUnindexedBooks: true,
      );

      expect(decision, StartupIndexingDecision.checkIndexStatus);
    });

    test('סימון הסתרה ממתין גובר על כיבוי העדכון האוטומטי', () {
      final decision = decideStartupIndexing(
        requiresManualReindex: false,
        autoUpdateIndex: false,
        hasUnindexedBooks: false,
        hasPendingHiddenReconciliation: true,
      );

      expect(decision, StartupIndexingDecision.reconcileHiddenIndex);
    });

    test('דרישת איפוס ידני נשארת קודמת לסימון הסתרה ממתין', () {
      final decision = decideStartupIndexing(
        requiresManualReindex: true,
        autoUpdateIndex: false,
        hasUnindexedBooks: false,
        hasPendingHiddenReconciliation: true,
      );

      expect(decision, StartupIndexingDecision.promptManualReindex);
    });

    test(
      'a recreated user index re-feeds only the user documents under manual updates',
      () {
        // library books pending too: still only the user documents
        expect(
          decideStartupIndexing(
            requiresManualReindex: false,
            autoUpdateIndex: false,
            hasUnindexedBooks: true,
            hasUnindexedUserDocuments: true,
          ),
          StartupIndexingDecision.refeedUserDocuments,
        );
        // no rebuild: manual updates only check the status
        expect(
          decideStartupIndexing(
            requiresManualReindex: false,
            autoUpdateIndex: false,
            hasUnindexedBooks: true,
          ),
          StartupIndexingDecision.checkIndexStatus,
        );
      },
    );

    test('an index the update of the app lost is built again', () {
      StartupIndexingDecision decision({required bool automatic}) =>
          decideStartupIndexing(
            requiresManualReindex: false,
            autoUpdateIndex: automatic,
            hasUnindexedBooks: true,
            hasUnindexedUserDocuments: true,
            lostLibraryIndex: true,
          );
      expect(
        decision(automatic: false),
        StartupIndexingDecision.promptLibraryBuild,
      );
      expect(
        decision(automatic: true),
        StartupIndexingDecision.startIndexing,
      );
    });

    test(
      'a recreated user index with nothing unindexed only checks the status',
      () {
        expect(
          decideStartupIndexing(
            requiresManualReindex: false,
            autoUpdateIndex: false,
            hasUnindexedBooks: false,
          ),
          StartupIndexingDecision.checkIndexStatus,
        );
      },
    );

    test(
      'automatic updates index everything missing, user documents included',
      () {
        expect(
          decideStartupIndexing(
            requiresManualReindex: false,
            autoUpdateIndex: true,
            hasUnindexedBooks: true,
            hasUnindexedUserDocuments: true,
          ),
          StartupIndexingDecision.startIndexing,
        );
      },
    );
  });
}
