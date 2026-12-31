import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/indexing/indexing_work_status.dart';
import 'package:otzaria/indexing/models/pdf_indexing_progress.dart';
import 'package:otzaria/work_status/work_status_cubit.dart';
import 'package:otzaria/work_status/work_status_item.dart';
import 'package:otzaria/work_status/work_status_overlay.dart';

/// #8546: חלונית האינדוקס "רועדת" בזמן חילוץ PDF. בין שני קבצי PDF
/// pdfTotalPages הוא null, ושורת הפירוט מתקצרת ומתארכת בכל קובץ; גם המספרים
/// משנים רוחב בכל עדכון. החלונית והלחצנים שלה צריכים לעמוד במקום לאורך כל
/// הריצה.
void main() {
  /// ריצה על כמה קבצים: PDF של עמוד אחד, PDF של 1,200 עמודים, סרוק (בלי
  /// עמודים), ניסיון חוזר, ושוב ספר רגיל.
  final run = <IndexingInProgress>[
    for (final (books, pages, total, phase) in [
      (9, null, null, PdfIndexingPhase.extraction),
      (10, 0, 1, PdfIndexingPhase.extraction),
      (10, 1, 1, PdfIndexingPhase.extraction),
      (11, null, null, PdfIndexingPhase.extraction),
      (11, 7, 1200, PdfIndexingPhase.extraction),
      (11, 1188, 1200, PdfIndexingPhase.extraction),
      (12, null, null, PdfIndexingPhase.extraction),
      (12, 3, 40, PdfIndexingPhase.retry),
      (13, null, null, PdfIndexingPhase.extraction),
      (1987, null, null, PdfIndexingPhase.extraction),
    ])
      IndexingInProgress(
        booksProcessed: books,
        totalBooks: 4512,
        isCreatingIndex: true,
        pdfPagesProcessed: pages,
        pdfTotalPages: total,
        pdfPhase: phase,
      ),
  ];

  for (final (scale, second) in [(1.0, false), (1.3, false), (1.0, true)]) {
    testWidgets('החלונית והלחצנים לא זזים לאורך ריצת PDF (טקסט ×$scale'
        '${second ? ', עם עבודה נוספת בחלונית' : ''})', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final cubit = WorkStatusCubit();
      addTearDown(cubit.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          builder: (context, child) => Directionality(
            textDirection: TextDirection.rtl,
            child: MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
          ),
          home: BlocProvider.value(
            value: cubit,
            child: const Scaffold(body: WorkStatusOverlay()),
          ),
        ),
      );

      if (second) {
        cubit.upsert(
          const WorkStatusItem(
            id: 'download',
            title: 'הורדת ספרים',
            message: 'מוריד 3 ספרים',
            progress: 0.4,
          ),
        );
      }
      var expanded = !second;
      final cards = <Rect>[];
      final buttons = <String>[];
      for (final state in run) {
        cubit.upsert(
          indexingWorkStatusItem(
            state,
            onTogglePause: () {},
            onToggleEconomy: () {},
          ),
        );
        await tester.pump();
        await tester.pump();
        if (!expanded) {
          // בשורות האחידות הפירוט והלחצנים מוצגים בהרחבה.
          await tester.tap(
            find.descendant(
              of: find
                  .ancestor(
                    of: find.text('אינדוקס ספרים'),
                    matching: find.byType(Column),
                  )
                  .first,
              matching: find.byTooltip('הרחב'),
            ),
          );
          await tester.pump();
          expanded = true;
        }
        cards.add(
          tester.getRect(
            find
                .ancestor(
                  of: find.text('אינדוקס ספרים'),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          ),
        );
        buttons.add(
          '${tester.getRect(find.text('השהה'))} '
          '${tester.getRect(find.text('מצב חסכוני'))}',
        );
      }
      // הכרטיס רק גדל (כשקובץ PDF ארוך יותר מופיע) ולא חוזר וקטן בין קובץ
      // לקובץ; כל עוד הוא לא גדל, הלחצנים לא זזים.
      for (var i = 1; i < cards.length; i++) {
        if (cards[i] == cards[i - 1]) {
          expect(buttons[i], buttons[i - 1], reason: buttons.join('\n'));
        }
        expect(
          cards[i].height,
          greaterThanOrEqualTo(cards[i - 1].height),
          reason: cards.join('\n'),
        );
        expect(
          cards[i].width,
          greaterThanOrEqualTo(cards[i - 1].width),
          reason: cards.join('\n'),
        );
      }
    });
  }
  Future<WorkStatusCubit> pumpPanel(WidgetTester tester, Size window) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final cubit = WorkStatusCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.windows),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: BlocProvider.value(
          value: cubit,
          child: const Scaffold(body: WorkStatusOverlay()),
        ),
      ),
    );
    return cubit;
  }

  // הכרטיס עצמו: ה-DecoratedBox העליון של החלונית.
  Rect card(WidgetTester tester) => tester.getRect(
    find
        .descendant(
          of: find.byType(WorkStatusOverlay),
          matching: find.byType(DecoratedBox),
        )
        .first,
  );

  WorkStatusItem indexing(IndexingInProgress state) => indexingWorkStatusItem(
    state,
    onTogglePause: () {},
    onToggleEconomy: () {},
  );

  testWidgets('כיווץ הפירוט של שורת האינדוקס מקטין את החלונית בחזרה', (
    tester,
  ) async {
    final cubit = await pumpPanel(tester, const Size(1280, 800));
    cubit.upsert(
      const WorkStatusItem(
        id: 'download',
        title: 'הורדת ספרים',
        message: 'מוריד 3 ספרים',
        progress: 0.4,
      ),
    );
    cubit.upsert(indexing(run[4]));
    await tester.pump();
    await tester.pump();
    final collapsed = card(tester).height;
    Finder toggle(String tooltip) => find.descendant(
      of: find
          .ancestor(
            of: find.text('אינדוקס ספרים'),
            matching: find.byType(Column),
          )
          .first,
      matching: find.byTooltip(tooltip),
    );
    await tester.tap(toggle('הרחב'));
    await tester.pump();
    await tester.pump();
    expect(card(tester).height, greaterThan(collapsed));
    // עדכוני התקדמות ממשיכים להגיע בזמן שהפירוט פתוח.
    cubit.upsert(indexing(run[5]));
    await tester.pump();
    await tester.pump();
    await tester.tap(toggle('כווץ'));
    await tester.pump();
    await tester.pump();
    // וגם אחרי הכיווץ.
    cubit.upsert(indexing(run[4]));
    await tester.pump();
    await tester.pump();
    expect(card(tester).height, collapsed);
  });

  testWidgets('חלון שהוצר והורחב בחזרה לא משאיר מקום ריק בחלונית', (
    tester,
  ) async {
    final cubit = await pumpPanel(tester, const Size(1280, 800));
    cubit.upsert(indexing(run[5]));
    await tester.pump();
    await tester.pump();
    final wide = card(tester);

    tester.view.physicalSize = const Size(300, 800);
    await tester.pump();
    await tester.pump();
    cubit.upsert(indexing(run[4]));
    await tester.pump();
    await tester.pump();
    final narrow = card(tester);
    expect(narrow.height, greaterThan(wide.height), reason: '$narrow');

    tester.view.physicalSize = const Size(1280, 800);
    await tester.pump();
    await tester.pump();
    cubit.upsert(indexing(run[5]));
    await tester.pump();
    await tester.pump();
    expect(card(tester).size, wide.size);
  });
  testWidgets(
    'עבודה שהסתיימה בזמן שהאינדוקס ממשיך: הכרטיס כמו של האינדוקס לבד',
    (
      tester,
    ) async {
      final alone = await pumpPanel(tester, const Size(1280, 800));
      alone.upsert(indexing(run[5]));
      await tester.pump();
      await tester.pump();
      final expected = card(tester).size;

      final cubit = await pumpPanel(tester, const Size(1280, 800));
      cubit.upsert(
        const WorkStatusItem(
          id: 'download',
          title: 'הורדת ספרים',
          message: 'מוריד 3 ספרים',
          progress: 0.4,
        ),
      );
      for (final state in run.take(6)) {
        cubit.upsert(indexing(state));
        await tester.pump();
      }
      cubit.remove('download');
      await tester.pump();
      await tester.pump();
      cubit.upsert(indexing(run[5]));
      await tester.pump();
      await tester.pump();
      expect(card(tester).size, expected);
    },
  );
}
