import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/pdf_headings.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_bloc.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_event.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/pdf_book/models/pdf_book_render_observation.dart';
import 'package:otzaria/pdf_book/view/book_view_turn_button.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/pdf_book/view/pdf_page_number_display.dart';
import 'package:otzaria/pdf_book/view/pdf_search_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart'
    show PdfLayoutMode;
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdfrx/pdfrx.dart';

import 'support/pdf_reader_position_fixture.dart';

/// העמוד שהקורא מחזיק (כותרת, ניווט, מיקום שמור) הוא העמוד שעל המסך.
void main() {
  final fixture = PdfReaderPositionFixture();
  final settle = fixture.settle;
  final pumpUntil = fixture.pumpUntil;
  final pumpReader = fixture.pumpReader;
  final unmount = fixture.unmount;

  testWidgets('עיגון פתיחת ספר מפרסם מסמך בלי להמתין לאנימציה', (tester) async {
    await Settings.setValue(SettingsRepository.keyPdfBookViewByDefault, true);
    await Settings.setValue(SettingsRepository.keyEnablePerBookSettings, false);
    final tab = await pumpReader(
      tester,
      List.filled(12, PdfPageFormat.a4),
      bookView: true,
    );
    try {
      await settle(tester, 10);
      final viewer = tester.widget<PdfViewer>(find.byType(PdfViewer));
      final controller = tab.pdfViewerController;
      final documentRef = tab.documentRef.value;
      final bloc = tester.element(find.byType(PdfViewer)).read<PdfBookBloc>();
      tab.documentRef.value = null;
      // ignore: invalid_use_of_visible_for_testing_member
      bloc.emit(
        PdfBookLoading(book: tab.book, layoutMode: PdfLayoutMode.bookView),
      );
      viewer.params.onViewerReady!(controller.document, controller);
      await tester.pump();
      await tester.pump();
      expect(tab.documentRef.value, same(documentRef));
    } finally {
      await settle(tester, 15);
      await unmount(tester);
    }
  });

  testWidgets('מוכנות ספר מעגנת כפולה גם כשמספר העמוד עודכן לפני המטריצה', (
    tester,
  ) async {
    await Settings.setValue(SettingsRepository.keyPdfBookViewByDefault, true);
    await Settings.setValue(SettingsRepository.keyEnablePerBookSettings, false);
    final tab = await pumpReader(
      tester,
      List.filled(12, PdfPageFormat.a4),
      initialPage: 2,
      bookView: true,
    );
    try {
      await settle(tester, 10);
      final controller = tab.pdfViewerController;
      await controller.goToPage(pageNumber: 1, duration: Duration.zero);
      await settle(tester, 10);
      expect(
        controller.centerPosition.dy,
        lessThan(controller.layout.pageLayouts[1].top),
      );
      controller.setCurrentPageNumber(2);
      tab.pageNumber = 2;
      final viewer = tester.widget<PdfViewer>(find.byType(PdfViewer));
      viewer.params.onViewerReady!(controller.document, controller);
      await pumpUntil(
        tester,
        () =>
            controller.pageNumber == 2 &&
            controller.centerPosition.dy > controller.layout.pageLayouts[1].top,
        diagnostics: () =>
            'native=${controller.pageNumber}, center=${controller.centerPosition}',
      );
    } finally {
      await unmount(tester);
    }
  });

  testWidgets('ניווט לפני הפריסה הראשונה של מסמך מרוענן ממתין לפריסה', (
    tester,
  ) async {
    await Settings.setValue(SettingsRepository.keyPdfBookViewByDefault, true);
    await Settings.setValue(SettingsRepository.keyEnablePerBookSettings, false);
    final tab = await pumpReader(
      tester,
      List.filled(12, PdfPageFormat.a4),
      initialPage: 2,
      bookView: true,
    );
    try {
      await settle(tester, 10);
      final ref = tab.documentRef.value!;
      await tester.runAsync(
        () => ref.resolveListenable().load(forceReload: true),
      );
      expect(tab.pdfViewerController.isReady, isTrue);
      expect(tab.pdfViewerController.pageNumber, isNull);
      final navigate = tester
          .widget<PageNumberDisplay>(find.byType(PageNumberDisplay))
          .onNavigateToPage!;
      await navigate(10);
      await pumpUntil(
        tester,
        () =>
            tab.pdfViewerController.isReady &&
            tab.pdfViewerController.pageNumber == 10 &&
            tab.pageNumber == 10,
      );
    } finally {
      await unmount(tester);
    }
  });

  testWidgets('קפיצה אחרי חישוב הפריסה גוברת על עמוד הפתיחה', (
    tester,
  ) async {
    await Settings.setValue(SettingsRepository.keyPdfBookViewByDefault, false);
    final tab = await pumpReader(
      tester,
      List.filled(12, PdfPageFormat.a4),
      initialPage: 2,
    );
    try {
      await settle(tester, 10);
      final controller = tab.pdfViewerController;
      final ref = tab.documentRef.value!;
      await tester.runAsync(
        () => ref.resolveListenable().load(forceReload: true),
      );
      tester.binding.addPostFrameCallback((_) {
        expect(controller.layout.pageLayouts, hasLength(12));
        expect(controller.pageNumber, isNull);
        tab.jumpToPage(6);
      });
      await settle(tester, 20);
      expect(controller.pageNumber, 6);
      expect(tab.pageNumber, 6);
      expect(tab.pendingPageJump, isNull);
    } finally {
      await unmount(tester);
    }
  });

  for (final order in ['קפיצה', 'קפיצה ואז ניווט', 'ניווט ואז קפיצה']) {
    testWidgets(
      'לפני הפריסה הראשונה הבקשה האחרונה גוברת ונשמרת ברענון ($order)',
      (tester) async {
        await Settings.setValue(
          SettingsRepository.keyPdfBookViewByDefault,
          false,
        );
        final tab = await pumpReader(
          tester,
          List.filled(12, PdfPageFormat.a4),
          initialPage: 2,
        );
        try {
          await settle(tester, 10);
          final ref = tab.documentRef.value!;
          await tester.runAsync(
            () => ref.resolveListenable().load(forceReload: true),
          );
          expect(tab.pdfViewerController.isReady, isTrue);
          expect(tab.pdfViewerController.pageNumber, isNull);
          final navigate = tester
              .widget<PageNumberDisplay>(find.byType(PageNumberDisplay))
              .onNavigateToPage!;
          if (order == 'ניווט ואז קפיצה') await navigate(10);
          tab.jumpToPage(6);
          if (order == 'קפיצה ואז ניווט') await navigate(10);
          final target = order == 'קפיצה ואז ניווט' ? 10 : 6;
          await pumpUntil(
            tester,
            () =>
                tab.pdfViewerController.isReady &&
                tab.pdfViewerController.pageNumber == target &&
                tab.pageNumber == target,
          );
          await settle(tester, 10);
          expect(tab.pdfViewerController.pageNumber, target);
          expect(tab.pendingPageJump, isNull);

          await tester.runAsync(
            () => ref.resolveListenable().load(forceReload: true),
          );
          // חזרה במיקומים לפני הפריסה אינה זורקת.
          tester
              .element(find.byType(PdfViewer))
              .read<PdfBookBloc>()
              .add(const ReturnToPreviousPdfLocation());
          await settle(tester, 15);
          expect(tab.pdfViewerController.pageNumber, target);
        } finally {
          await unmount(tester);
        }
      },
    );
  }

  testWidgets('רענון ספר בזמן קפיצה שומר את היעד ולא את עמוד הביניים', (
    tester,
  ) async {
    await Settings.setValue(SettingsRepository.keyPdfBookViewByDefault, true);
    await Settings.setValue(SettingsRepository.keyEnablePerBookSettings, false);
    final tab = await pumpReader(
      tester,
      List.filled(12, PdfPageFormat.a4),
      initialPage: 2,
      bookView: true,
    );
    try {
      await settle(tester, 10);
      final original = tab.pdfViewerController.document;
      final ref = tab.documentRef.value!;
      final navigate = tester
          .widget<PageNumberDisplay>(find.byType(PageNumberDisplay))
          .onNavigateToPage!;
      unawaited(navigate(10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tab.pdfViewerController.pageNumber, isNot(10));
      await tester.runAsync(
        () => ref.resolveListenable().load(forceReload: true),
      );
      await pumpUntil(
        tester,
        () =>
            tab.pdfViewerController.isReady &&
            !identical(tab.pdfViewerController.document, original) &&
            tab.pdfViewerController.pageNumber == 10 &&
            tab.pageNumber == 10,
        diagnostics: () =>
            'controllerPage=${tab.pdfViewerController.pageNumber}, tabPage=${tab.pageNumber}',
      );
    } finally {
      await unmount(tester);
    }
  });

  for (final commitDrag in [false, true]) {
    testWidgets(
      commitDrag
          ? 'רענון ספר משלים גרירת דפדוף שאושרה'
          : 'רענון ספר אינו משלים גרירה שלא אושרה',
      (tester) async {
        await Settings.setValue(
          SettingsRepository.keyPdfBookViewByDefault,
          true,
        );
        await Settings.setValue(
          SettingsRepository.keyEnablePerBookSettings,
          false,
        );
        final tab = await pumpReader(
          tester,
          List.filled(12, PdfPageFormat.a4),
          initialPage: 2,
          bookView: true,
        );
        try {
          PdfBookRenderObservation? observe() =>
              PdfBookScreen.renderObservationOf(
                tester.element(find.byType(PdfBookScreen)),
              );
          await pumpUntil(
            tester,
            () => observe()?.finalImageReadyFor(2) ?? false,
          );
          final drag = tester.widget<GestureDetector>(
            find
                .byWidgetPredicate(
                  (widget) =>
                      widget is GestureDetector &&
                      widget.behavior == HitTestBehavior.translucent &&
                      widget.onHorizontalDragStart != null &&
                      widget.onHorizontalDragCancel != null,
                )
                .first,
          );
          drag.onHorizontalDragStart!(DragStartDetails());
          expect(observe()!.pageTurnActive, isTrue);
          if (commitDrag) {
            await pumpUntil(
              tester,
              () => observe()?.hasTransitionOverlay ?? false,
            );
            drag.onHorizontalDragEnd!(
              DragEndDetails(
                velocity: const Velocity(pixelsPerSecond: Offset(3500, 0)),
              ),
            );
            expect(observe()!.pageTurnActive, isTrue);
          }
          final targetPage = commitDrag ? 4 : 2;
          final controller = tab.pdfViewerController;
          final original = controller.document;
          final ref = tab.documentRef.value!;
          await tester.runAsync(
            () => ref.resolveListenable().load(forceReload: true),
          );
          await pumpUntil(
            tester,
            () =>
                (observe()?.finalImageReadyFor(targetPage) ?? false) &&
                !identical(controller.document, original),
            diagnostics: () =>
                '${observe()?.toJson()}, tabPage=${tab.pageNumber}',
          );
        } finally {
          await unmount(tester);
        }
      },
    );
  }

  for (final reverse in [false, true]) {
    testWidgets(
      'רענון אותו ספר באמצע דפדוף שומר את יעד הלחיצה האחרונה (היפוך: $reverse)',
      (
        tester,
      ) async {
        await Settings.setValue(
          SettingsRepository.keyPdfBookViewByDefault,
          true,
        );
        await Settings.setValue(
          SettingsRepository.keyEnablePerBookSettings,
          false,
        );
        final tab = await pumpReader(
          tester,
          List.generate(
            12,
            (index) =>
                PdfPageFormat(629 + (index % 3 - 1) * 2, 850 + index % 4),
          ),
          initialPage: 2,
          bookView: true,
        );
        try {
          PdfBookRenderObservation? observe() =>
              PdfBookScreen.renderObservationOf(
                tester.element(find.byType(PdfBookScreen)),
              );
          await pumpUntil(
            tester,
            () => observe()?.finalImageReadyFor(2) ?? false,
            diagnostics: () => '${observe()?.toJson()}',
          );
          VoidCallback turn(String tooltip) => tester
              .widget<BookViewTurnButton>(
                find.byWidgetPredicate(
                  (widget) =>
                      widget is BookViewTurnButton && widget.tooltip == tooltip,
                ),
              )
              .onPressed;
          turn('הפוך דף קדימה')();
          turn(reverse ? 'הפוך דף אחורה' : 'הפוך דף קדימה')();
          expect(observe()!.pageTurnActive, isTrue);
          final original = tab.pdfViewerController.document;
          final ref = tab.documentRef.value!;
          await tester.runAsync(
            () => ref.resolveListenable().load(forceReload: true),
          );
          await pumpUntil(
            tester,
            () =>
                (observe()?.finalImageReadyFor(reverse ? 2 : 6) ?? false) &&
                !identical(tab.pdfViewerController.document, original),
            diagnostics: () =>
                '${observe()?.toJson()}, tabPage=${tab.pageNumber}',
          );
          expect(tab.pageNumber, reverse ? anyOf(2, 3) : 6);
        } finally {
          await unmount(tester);
        }
      },
    );
  }

  testWidgets('גלילה לפני סיום הפתיחה אינה חוזרת לעמוד הפתיחה (#3261)', (
    tester,
  ) async {
    // קריאת ההגדרות לפי-ספר איטית (דיסק, אנטי-וירוס) ומסתיימת אחרי הגלילה.
    final slowSettings = Completer<void>();
    final tab = await pumpReader(
      tester,
      List.filled(30, PdfPageFormat.a4),
      perBookSettingsBlockedUntil: slowSettings.future,
    );
    final controller = tab.pdfViewerController;
    final bloc = tester.element(find.byType(PdfViewer)).read<PdfBookBloc>();

    for (var i = 0; i < 6; i++) {
      await tester.drag(
        find.byType(PdfViewer),
        const Offset(0, -900),
        warnIfMissed: false,
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    final scrolledTo = controller.pageNumber!;
    expect(scrolledTo, greaterThan(2));

    slowSettings.complete();
    await pumpUntil(tester, () => bloc.state is PdfBookLoaded);
    await settle(tester, 20);
    expect(controller.pageNumber, scrolledTo);

    await unmount(tester);
  });

  testWidgets('פתיחה בעמוד אינה מציגה את שולי העמוד הקודם (#5928)', (
    tester,
  ) async {
    const initialPage = 5;
    final tab = await pumpReader(
      tester,
      List.filled(12, PdfPageFormat.a4),
      initialPage: initialPage,
    );
    final controller = tab.pdfViewerController;
    await pumpUntil(
      tester,
      () {
        final pages = controller.layout.pageLayouts;
        if (pages.length < initialPage) return false;
        return (controller.visibleRect.top - pages[initialPage - 1].top).abs() <
                0.1 &&
            controller.pageNumber == initialPage &&
            tab.pageNumber == initialPage;
      },
      diagnostics: () {
        final pages = controller.layout.pageLayouts;
        final targetTop = pages.length >= initialPage
            ? pages[initialPage - 1].top
            : null;
        return 'layouts=${pages.length}, '
            'visibleTop=${controller.visibleRect.top}, '
            'targetTop=$targetTop, controllerPage=${controller.pageNumber}, '
            'tabPage=${tab.pageNumber}';
      },
    );

    final targetPage = controller.layout.pageLayouts[initialPage - 1];
    final previousPage = controller.layout.pageLayouts[initialPage - 2];
    expect(controller.visibleRect.top, closeTo(targetPage.top, 0.1));
    expect(controller.visibleRect.overlaps(previousPage), isFalse);
    expect(controller.pageNumber, initialPage);
    expect(tab.pageNumber, initialPage);

    await unmount(tester);
  });

  testWidgets('פתיחת PDF משוחזר מחזיקה את ראש העמוד בזום השמור', (
    tester,
  ) async {
    const initialPage = 5;
    const savedZoom = 2.4;
    final tab = await pumpReader(
      tester,
      [
        for (var index = 0; index < 12; index++)
          index == 3 ? const PdfPageFormat(700, 780) : PdfPageFormat.a4,
      ],
      initialPage: initialPage,
      configureTab: (tab) => tab.savedZoom = savedZoom,
    );
    final controller = tab.pdfViewerController;
    await pumpUntil(
      tester,
      () => (controller.currentZoom - savedZoom).abs() < 0.01,
    );
    await settle(tester, 20);

    final targetPage = controller.layout.pageLayouts[initialPage - 1];
    expect(controller.visibleRect.top, closeTo(targetPage.top, 0.1));
    expect(tab.pageNumber, initialPage);

    await unmount(tester);
  });

  testWidgets('פתיחה בעמוד שומרת את ראשו כשחלונית הניווט נפתחת', (
    tester,
  ) async {
    const initialPage = 5;
    double? widthAtPublication;
    final tab = await pumpReader(
      tester,
      List.filled(12, PdfPageFormat.a4),
      initialPage: initialPage,
      openLeftPane: true,
      configureTab: (tab) {
        tab.documentRef.addListener(() {
          if (tab.documentRef.value == null) return;
          widthAtPublication = tab.pdfViewerController.viewSize.width;
        });
      },
    );
    await settle(tester, 20);
    final controller = tab.pdfViewerController;
    final targetPage = controller.layout.pageLayouts[initialPage - 1];
    expect(controller.viewSize.width, lessThan(widthAtPublication!));
    expect(controller.visibleRect.top, closeTo(targetPage.top, 0.1));
    expect(tab.pageNumber, initialPage);

    final centerBeforeWindowResize = controller.centerPosition.dy;
    await tester.binding.setSurfaceSize(const Size(1100, 700));
    await settle(tester, 20);
    expect(
      controller.centerPosition.dy,
      closeTo(centerBeforeWindowResize, 0.1),
    );

    await unmount(tester);
  });

  testWidgets('במצומצם העיגון נגמר ברוחב המוצג של חלונית הניווט', (
    tester,
  ) async {
    const initialPage = 5;
    final tab = await pumpReader(
      tester,
      List.filled(12, PdfPageFormat.a4),
      initialPage: initialPage,
      openLeftPane: true,
      isCompact: true,
    );
    await settle(tester, 20);
    final controller = tab.pdfViewerController;
    final targetPage = controller.layout.pageLayouts[initialPage - 1];
    expect(controller.visibleRect.top, closeTo(targetPage.top, 0.1));

    // הפתיחה הסתיימה: הרחבת החלונית שומרת את המרכז ולא את ראש העמוד.
    final width = controller.viewSize.width;
    final center = controller.centerPosition.dy;
    tester
        .element(find.byType(PdfViewer))
        .read<PdfBookBloc>()
        .add(const UpdateSidebarWidth(340));
    await settle(tester, 20);
    // 40 ברוחב הרגיל הם 30 במצומצם.
    expect(width - controller.viewSize.width, closeTo(30, 0.1));
    expect(controller.centerPosition.dy, closeTo(center, 0.1));

    await unmount(tester);
  });

  testWidgets('ניווט תכנותי אחרי isReady אינו נדרס בתיקון הפתיחה', (
    tester,
  ) async {
    const initialPage = 5;
    final tab = await pumpReader(
      tester,
      List.filled(12, PdfPageFormat.a4),
      initialPage: initialPage,
    );
    final controller = tab.pdfViewerController;
    await pumpUntil(
      tester,
      () => controller.layout.pageLayouts.length >= initialPage,
    );

    await controller.goToPage(
      pageNumber: initialPage,
      anchor: PdfPageAnchor.center,
      duration: Duration.zero,
    );
    await settle(tester, 20);

    final targetPage = controller.layout.pageLayouts[initialPage - 1];
    expect(controller.visibleRect.contains(targetPage.center), isTrue);
    expect(controller.pageNumber, initialPage);

    await unmount(tester);
  });

  testWidgets('ניווט מאזין המסמך נשמר בתצוגה ובטאב עם פתיחת חלונית', (
    tester,
  ) async {
    const laterPage = 8;
    Future<void>? navigation;
    final tab = await pumpReader(
      tester,
      List.filled(12, PdfPageFormat.a4),
      initialPage: 5,
      openLeftPane: true,
      configureTab: (tab) {
        tab.documentRef.addListener(() {
          if (tab.documentRef.value == null) return;
          navigation = tab.pdfViewerController.goToPage(
            pageNumber: laterPage,
            anchor: PdfPageAnchor.center,
            duration: Duration.zero,
          );
        });
      },
    );
    await navigation!;
    await settle(tester, 20);

    final controller = tab.pdfViewerController;
    final target = controller.layout.pageLayouts[laterPage - 1];
    expect(controller.visibleRect.center.dy, closeTo(target.center.dy, 0.1));
    expect(controller.pageNumber, laterPage);
    expect(tab.pageNumber, laterPage);

    await unmount(tester);
  });

  testWidgets('פתיחה בתצוגת ספר מציגה את הכפולה של עמוד היעד', (
    tester,
  ) async {
    await Settings.setValue(SettingsRepository.keyPdfBookViewByDefault, true);
    final tab = await pumpReader(
      tester,
      List.filled(12, PdfPageFormat.a4),
      initialPage: 5,
    );
    await settle(tester, 20);

    final controller = tab.pdfViewerController;
    final pages = controller.layout.pageLayouts;
    expect(pages[3].top, pages[4].top);
    expect(controller.visibleRect.overlaps(pages[3]), isTrue);
    expect(controller.visibleRect.overlaps(pages[4]), isTrue);

    await unmount(tester);
  });

  testWidgets('עיגון מחדש בתצוגת ספר שומר פוקוס בשדה החיפוש', (
    tester,
  ) async {
    await Settings.setValue(SettingsRepository.keyPdfBookViewByDefault, true);
    final tab = await pumpReader(
      tester,
      List.filled(12, PdfPageFormat.a4),
      initialPage: 5,
      openLeftPane: true,
    );
    await settle(tester, 20);
    tester.widget<TabBarView>(find.byType(TabBarView).first).controller!.index =
        1;
    await settle(tester, 10);
    final searchField = find.descendant(
      of: find.byType(PdfBookSearchView),
      matching: find.byType(EditableText),
    );
    final searchFocus = tester.widget<EditableText>(searchField).focusNode;
    searchFocus.requestFocus();
    await tester.pump();
    expect(searchFocus.hasFocus, isTrue);

    final document = tab.pdfViewerController.document;
    final listenable = tab.documentRef.value!.resolveListenable();
    await tester.runAsync(() => listenable.load(forceReload: true));
    await settle(tester, 25);

    expect(tab.pdfViewerController.document, isNot(same(document)));
    expect(searchFocus.hasFocus, isTrue);
    await unmount(tester);
  });

  testWidgets('דיווח עמוד שמגיע אחרי סגירת הקורא מתעלם מהמונה', (
    tester,
  ) async {
    await pumpReader(tester, List.filled(3, PdfPageFormat.a4));
    final viewer = tester.widget<PdfViewer>(find.byType(PdfViewer));
    final reportPage = viewer.params.onPageChanged!;
    await unmount(tester);
    expect(() => reportPage(2), returnsNormally);
  });

  testWidgets('מטא-נתונים שמגיעים ממסמך קודם אינם דורסים אותו מספר עמוד', (
    tester,
  ) async {
    final repository = DataRepository.instance;
    final previousLibrary = repository.cachedLibraryFutureForTesting;
    repository.library = Future.value(Library(categories: []));
    addTearDown(() {
      if (previousLibrary == null) {
        repository.invalidateLibraryCache();
      } else {
        repository.library = previousLibrary;
      }
    });
    final tab = await pumpReader(tester, List.filled(3, PdfPageFormat.a4));
    final controller = tab.pdfViewerController;
    final original = controller.document;
    final catalog = Completer<Library>();
    try {
      await settle(tester, 10);
      repository.library = catalog.future;
      tab.outline.value = [
        PdfOutlineNode(
          title: 'עמוד קודם',
          dest: PdfDest(2, PdfDestCommand.fit, null),
          children: const [],
        ),
      ];
      tab.pdfHeadings = PdfHeadings(
        bookTitle: tab.book.title,
        headingsMap: {'עמוד קודם': 212},
      );
      await controller.goToPage(pageNumber: 2, duration: Duration.zero);
      await pumpUntil(
        tester,
        () => tab.pageNumber == 2 && tab.currentTitle.value == 'עמוד קודם',
      );
      await tester.pump(const Duration(milliseconds: 200));

      await tester.runAsync(
        () =>
            tab.documentRef.value!.resolveListenable().load(forceReload: true),
      );
      await pumpUntil(
        tester,
        () =>
            controller.isReady &&
            !identical(controller.document, original) &&
            tab.pageNumber == 2 &&
            tab.outline.value?.isEmpty == true &&
            tab.currentTextLineNumber == 2,
      );
      catalog.complete(Library(categories: []));
      await tester.pump();
      expect(tab.currentTextLineNumber, 2);
    } finally {
      if (!catalog.isCompleted) catalog.complete(Library(categories: []));
      await unmount(tester);
    }
  });

  testWidgets('אחרי קפיצה רחוקה הטאב מחזיק את העמוד שעל המסך (#3248)', (
    tester,
  ) async {
    const targetPage = 246;
    final tab = await pumpReader(tester, [
      for (var i = 0; i < 350; i++)
        i < 4 ? PdfPageFormat.a4 : const PdfPageFormat(700, 1000),
    ]);
    final controller = tab.pdfViewerController;
    await settle(tester, 30);

    final jump = controller.goToPage(pageNumber: targetPage);
    await settle(tester, 60);
    await tester.runAsync(() => jump);
    await tester.pump(const Duration(milliseconds: 500));

    final visible = controller.visibleRect;
    final target = controller.layout.pageLayouts[targetPage - 1];
    final visibleTarget = target.intersect(visible);
    // זנב העמוד הקודם עשוי להישאר למעלה; יעד הקפיצה תופס את רוב החלון.
    expect(visible.overlaps(target), isTrue);
    expect(
      visibleTarget.width * visibleTarget.height,
      greaterThan(visible.width * visible.height / 2),
    );
    expect(controller.pageNumber, targetPage);
    expect(tab.pageNumber, targetPage);

    await unmount(tester);
  });

  testWidgets('דפדוף בחץ מעדכן את הטאב לעמוד החדש (#3250)', (tester) async {
    final tab = await pumpReader(tester, List.filled(20, PdfPageFormat.a4));
    final controller = tab.pdfViewerController;
    await settle(tester, 30);

    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await settle(tester, 30);
      expect(controller.pageNumber, i + 2);
      expect(tab.pageNumber, controller.pageNumber);
    }

    await unmount(tester);
  });
}
