import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/work_status/work_status_cubit.dart';
import 'package:otzaria/work_status/work_status_item.dart';
import 'package:otzaria/work_status/work_status_overlay.dart';

Widget _wrap(Widget child, WorkStatusCubit cubit) {
  return MaterialApp(
    home: BlocProvider<WorkStatusCubit>.value(
      value: cubit,
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  group('WorkStatusOverlay', () {
    testWidgets('לא מציג כלום כשאין משימות', (tester) async {
      final cubit = WorkStatusCubit();
      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      cubit.close();
    });

    testWidgets('מציג משימה יחידה עם אחוזים', (tester) async {
      final cubit = WorkStatusCubit();
      cubit.upsert(
        const WorkStatusItem(
          id: 'indexing',
          title: 'אינדוקס ספרים',
          message: 'התוכנה בתהליך אינדוקס',
          detail: 'התקדמות: 25/100',
          progress: 0.25,
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      expect(find.text('אינדוקס ספרים'), findsOneWidget);
      expect(find.text('התוכנה בתהליך אינדוקס'), findsOneWidget);
      expect(find.text('התקדמות: 25/100'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      cubit.close();
    });

    testWidgets('מעגל אחוזים כלפי מטה כדי לא להציג 100% טרם סיום', (
      tester,
    ) async {
      final cubit = WorkStatusCubit();
      cubit.upsert(
        const WorkStatusItem(
          id: 'indexing',
          title: 'אינדוקס ספרים',
          message: 'התוכנה בתהליך אינדוקס',
          progress: 0.999,
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      expect(find.text('99%'), findsOneWidget);
      cubit.close();
    });

    testWidgets('מציג progress לא-דטרמיניסטי כשאין progress', (tester) async {
      final cubit = WorkStatusCubit();
      cubit.upsert(
        const WorkStatusItem(
          id: 'sync',
          title: 'סנכרון',
          message: 'מחלץ',
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      expect(find.text('...'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      cubit.close();
    });

    testWidgets('מציג שתי משימות במקביל', (tester) async {
      final cubit = WorkStatusCubit();
      cubit.upsert(
        const WorkStatusItem(
          id: 'indexing',
          title: 'אינדוקס ספרים',
          message: 'בתהליך',
          progress: 0.3,
        ),
      );
      cubit.upsert(
        const WorkStatusItem(
          id: 'sync',
          title: 'סנכרון ספרייה',
          message: 'מוריד',
          progress: 0.6,
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      // שתי המשימות מוצגות באותו מבנה, בלי הטבעת של משימה יחידה
      expect(find.text('אינדוקס ספרים'), findsOneWidget);
      expect(find.text('סנכרון ספרייה'), findsOneWidget);
      expect(find.text('30%'), findsOneWidget);
      expect(find.text('60%'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      cubit.close();
    });

    testWidgets('לחיצה על פריט עם onTap מפעילה את הפעולה', (tester) async {
      final cubit = WorkStatusCubit();
      var tapped = false;
      cubit.upsert(
        WorkStatusItem(
          id: 'indexing',
          title: 'אינדוקס ספרים',
          message: 'בתהליך',
          onTap: () => tapped = true,
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      await tester.tap(find.text('אינדוקס ספרים'));
      await tester.pump();

      expect(tapped, isTrue);
      cubit.close();
    });

    testWidgets('לחיצה על פריט ללא onTap אינה מנווטת', (tester) async {
      final cubit = WorkStatusCubit();
      cubit.upsert(
        const WorkStatusItem(
          id: 'library_update',
          title: 'עדכון ספרייה',
          message: 'מאמת את הספרייה הנוכחית',
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      // ה-InkWell העוטף את השורה מושבת (onTap == null) לפריט לא-לחיץ
      final inkWell = tester.widget<InkWell>(
        find.ancestor(
          of: find.text('עדכון ספרייה'),
          matching: find.byType(InkWell),
        ),
      );
      expect(inkWell.onTap, isNull);
      cubit.close();
    });

    testWidgets('לחיצה על שורה לא-לחיצה אינה מפעילה פעולה של פריט אחר', (
      tester,
    ) async {
      final cubit = WorkStatusCubit();
      var indexingTapped = false;
      cubit.upsert(
        WorkStatusItem(
          id: 'indexing',
          title: 'אינדוקס ספרים',
          message: 'בתהליך',
          onTap: () => indexingTapped = true,
        ),
      );
      cubit.upsert(
        const WorkStatusItem(
          id: 'library_update',
          title: 'עדכון ספרייה',
          message: 'מאמת',
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      // לחיצה על השורה של עדכון הספרייה (ללא onTap) לא מנווטת
      await tester.tap(find.text('עדכון ספרייה'));
      await tester.pump();
      expect(indexingTapped, isFalse);

      // לחיצה על שורת האינדוקס כן מפעילה את הפעולה שלה
      await tester.tap(find.text('אינדוקס ספרים'));
      await tester.pump();
      expect(indexingTapped, isTrue);
      cubit.close();
    });

    testWidgets('פריט כושל מוצג עם אייקון שגיאה ולא עם ספינר', (tester) async {
      final cubit = WorkStatusCubit();
      cubit.upsert(
        const WorkStatusItem(
          id: 'library_update',
          title: 'עדכון ספרייה',
          message: 'שגיאה בהחלת העדכון',
          detail: 'לחץ לניסיון חוזר',
          kind: WorkStatusKind.failed,
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      expect(find.text('שגיאה בהחלת העדכון'), findsOneWidget);
      expect(find.text('לחץ לניסיון חוזר'), findsOneWidget);
      expect(find.byIcon(FluentIcons.error_circle_24_regular), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      cubit.close();
    });

    testWidgets('פריט הממתין להחלטה מוצג עם אייקון שאלה ולא עם טבעת', (
      tester,
    ) async {
      final cubit = WorkStatusCubit();
      cubit.upsert(
        const WorkStatusItem(
          id: 'library_update',
          title: 'עדכון ספרייה',
          message: 'עדכון דלתא או הורדה מלאה',
          detail: 'בחר כיצד לעדכן',
          kind: WorkStatusKind.awaitingInput,
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      expect(find.text('בחר כיצד לעדכן'), findsOneWidget);
      expect(
        find.byIcon(FluentIcons.question_circle_24_regular),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('0%'), findsNothing);
      cubit.close();
    });

    testWidgets('לחיצה על פריט כושל מפעילה ניסיון חוזר', (tester) async {
      final cubit = WorkStatusCubit();
      var retried = false;
      cubit.upsert(
        WorkStatusItem(
          id: 'library_update',
          title: 'עדכון ספרייה',
          message: 'שגיאה בהחלת העדכון',
          kind: WorkStatusKind.failed,
          onTap: () => retried = true,
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      await tester.tap(find.text('עדכון ספרייה'));
      await tester.pump();

      expect(retried, isTrue);
      cubit.close();
    });

    testWidgets('בכמה משימות, פירוט ולחצנים מוצגים רק בהרחבה', (tester) async {
      final cubit = WorkStatusCubit();
      var pauseTaps = 0;
      cubit.upsert(
        WorkStatusItem(
          id: 'indexing',
          title: 'אינדוקס ספרים',
          message: 'בתהליך',
          detail: 'התקדמות: 25/100',
          progress: 0.25,
          actions: [
            WorkStatusAction(
              label: 'השהה',
              icon: FluentIcons.pause_24_regular,
              onPressed: () => pauseTaps++,
            ),
          ],
        ),
      );
      cubit.upsert(
        const WorkStatusItem(id: 'sync', title: 'סנכרון', message: 'מוריד'),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      expect(find.text('התקדמות: 25/100'), findsNothing);
      expect(find.text('השהה'), findsNothing);

      await tester.tap(find.byTooltip('הרחב'));
      await tester.pump();

      expect(find.text('התקדמות: 25/100'), findsOneWidget);
      await tester.tap(find.text('השהה'));
      expect(pauseTaps, 1);
      cubit.close();
    });

    testWidgets('בכמה משימות, משימה שנכשלה נפתחת מורחבת', (tester) async {
      final cubit = WorkStatusCubit();
      cubit.upsert(
        const WorkStatusItem(id: 'sync', title: 'סנכרון', message: 'מוריד'),
      );
      cubit.upsert(
        const WorkStatusItem(
          id: 'library_update',
          title: 'עדכון ספרייה',
          message: 'מוריד',
          detail: 'פירוט',
          progress: 0.4,
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();
      expect(find.text('פירוט'), findsNothing);

      cubit.upsert(
        const WorkStatusItem(
          id: 'library_update',
          title: 'עדכון ספרייה',
          message: 'שגיאה',
          detail: 'לחץ לניסיון חוזר',
          kind: WorkStatusKind.failed,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('לחץ לניסיון חוזר'), findsOneWidget);
      cubit.close();
    });

    group('טולטיפ הסגירה', () {
      Future<void> pumpWith(
        WidgetTester tester,
        List<WorkStatusItem> items,
      ) async {
        final cubit = WorkStatusCubit();
        addTearDown(cubit.close);
        items.forEach(cubit.upsert);
        await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
        await tester.pump();
      }

      testWidgets('עבודה רצה מסבירה שהיא ממשיכה לפעול', (tester) async {
        await pumpWith(tester, const [
          WorkStatusItem(
            id: 'a',
            title: 'אינדוקס',
            message: 'רץ',
            closeTooltip: 'סגור את החלונית: האינדקס ימשיך לפעול',
          ),
        ]);
        expect(
          find.byTooltip('סגור את החלונית: האינדקס ימשיך לפעול'),
          findsOneWidget,
        );
      });

      testWidgets('כשל מציג "סגור" בלבד', (tester) async {
        await pumpWith(tester, const [
          WorkStatusItem(
            id: 'a',
            title: 'הורדה',
            message: 'נכשל',
            kind: WorkStatusKind.failed,
          ),
        ]);
        expect(find.byTooltip('סגור'), findsOneWidget);
      });

      testWidgets('עבודות שונות מקבלות ניסוח כללי', (tester) async {
        await pumpWith(tester, const [
          WorkStatusItem(
            id: 'a',
            title: 'אינדוקס',
            message: 'רץ',
            closeTooltip: 'סגור את החלונית: האינדקס ימשיך לפעול',
          ),
          WorkStatusItem(
            id: 'b',
            title: 'הורדה',
            message: 'רץ',
            closeTooltip: 'סגור את החלונית: ההורדה תמשיך לפעול',
          ),
        ]);
        expect(
          find.byTooltip('סגור את החלונית: העבודות ימשיכו לפעול'),
          findsOneWidget,
        );
      });
    });

    testWidgets('dismiss מסתיר את הכרטיס מבלי למחוק משימות', (tester) async {
      final cubit = WorkStatusCubit();
      cubit.upsert(
        const WorkStatusItem(
          id: 'sync',
          title: 'סנכרון',
          message: 'רץ',
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      expect(find.text('סנכרון'), findsOneWidget);

      await tester.tap(find.byTooltip('סגור'));
      await tester.pump();

      // overlay נסגר
      expect(find.text('סנכרון'), findsNothing);
      // משימה עדיין קיימת ב-state
      expect(cubit.state.hasActiveItems, isTrue);
      cubit.close();
    });

    testWidgets('משימה חדשה אחרי dismiss מחזירה את ה-overlay', (tester) async {
      final cubit = WorkStatusCubit();
      cubit.upsert(const WorkStatusItem(id: 'a', title: 'א', message: 'רץ'));

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      await tester.tap(find.byTooltip('סגור'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // משימה חדשה ב-ID שונה — overlay חוזר להיות גלוי
      cubit.upsert(const WorkStatusItem(id: 'b', title: 'ב', message: 'רץ'));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
      expect(find.text('ב'), findsOneWidget);
      cubit.close();
    });

    testWidgets('כשכל המשימות הוסרו ונוספה חדשה, overlay מוצג שוב', (
      tester,
    ) async {
      final cubit = WorkStatusCubit();
      cubit.upsert(const WorkStatusItem(id: 'a', title: 'א', message: 'רץ'));

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      await tester.tap(find.byTooltip('סגור'));
      await tester.pump();

      cubit.remove('a');
      await tester.pump();

      // עכשיו אין משימות — dismiss reset; הוספת משימה מחדש מציגה overlay
      cubit.upsert(const WorkStatusItem(id: 'a', title: 'א', message: 'רץ'));
      // שני pump כדי לוודא שה-BlocBuilder מקבל את ה-state ומרנדר
      await tester.pump();
      await tester.pump();
      // וודא שה-state עצמו נכון
      expect(cubit.state.isDismissed, isFalse);
      expect(cubit.state.hasActiveItems, isTrue);
      // והכרטיס עצמו חזר למסך
      expect(find.text('א'), findsOneWidget);
      expect(find.byTooltip('סגור'), findsOneWidget);
      cubit.close();
    });

    testWidgets('פריט עם actions מציג לחצנים ולחיצה מפעילה את הפעולה', (
      tester,
    ) async {
      var pauseTaps = 0;
      final cubit = WorkStatusCubit();
      cubit.upsert(
        WorkStatusItem(
          id: 'indexing',
          title: 'אינדוקס ספרים',
          message: 'התוכנה בתהליך אינדוקס',
          actions: [
            WorkStatusAction(
              label: 'השהה',
              icon: FluentIcons.pause_24_regular,
              onPressed: () => pauseTaps++,
            ),
            WorkStatusAction(
              label: 'מצב חסכוני',
              icon: FluentIcons.battery_saver_24_regular,
              onPressed: () {},
            ),
          ],
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      expect(find.text('השהה'), findsOneWidget);
      expect(find.text('מצב חסכוני'), findsOneWidget);

      await tester.tap(find.text('השהה'));
      expect(pauseTaps, 1);
      cubit.close();
    });

    testWidgets('לחיצה על לחצן פעולה אינה מפעילה את onTap של הפריט', (
      tester,
    ) async {
      var itemTaps = 0;
      final cubit = WorkStatusCubit();
      cubit.upsert(
        WorkStatusItem(
          id: 'indexing',
          title: 'אינדוקס ספרים',
          message: 'התוכנה בתהליך אינדוקס',
          onTap: () => itemTaps++,
          actions: [
            WorkStatusAction(
              label: 'השהה',
              icon: FluentIcons.pause_24_regular,
              onPressed: () {},
            ),
          ],
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      await tester.tap(find.text('השהה'));
      expect(itemTaps, 0);
      cubit.close();
    });

    testWidgets('פעולה מודגשת (emphasized) מוצגת כלחצן tonal', (tester) async {
      final cubit = WorkStatusCubit();
      cubit.upsert(
        WorkStatusItem(
          id: 'indexing',
          title: 'אינדוקס ספרים',
          message: 'התוכנה בתהליך אינדוקס',
          actions: [
            WorkStatusAction(
              label: 'מצב חסכוני',
              icon: FluentIcons.battery_saver_24_regular,
              emphasized: true,
              onPressed: () {},
            ),
          ],
        ),
      );

      await tester.pumpWidget(_wrap(const WorkStatusOverlay(), cubit));
      await tester.pump();

      // ActionButton.neutral נבנה על FilledButton (tonal), ghost על TextButton.
      expect(
        find.ancestor(
          of: find.text('מצב חסכוני'),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        ),
        findsOneWidget,
      );
      cubit.close();
    });
  });
}
