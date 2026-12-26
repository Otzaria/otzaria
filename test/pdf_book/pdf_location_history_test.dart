import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_bloc.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_event.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/pdf_book/models/pdf_reading_location.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:pdfrx/pdfrx.dart';

import '../helpers/memory_settings_cache.dart';

void main() {
  setUp(() => Settings.init(cacheProvider: MemorySettingsCache()));

  test('עוגן שומר מיקום בתוך העמוד וזום גם לאחר שינוי פריסה וגודל חלון', () {
    final controller = _Controller();
    final location = PdfReadingLocation.capture(controller)!;
    expect(location.pageNumber, 2);
    expect(location.pageOffset, const Offset(25, 120));
    expect(location.zoom, 2);
    expect(
      location.centerIn(
        const Rect.fromLTWH(700, 1000, 600, 800),
        const Size(1000, 600),
      ),
      const Offset(975, 1270),
    );
  });

  test('היסטוריה מוגבלת ל־50 קפיצות ומסירה רק כפילות רצופה', () {
    final history = PdfLocationHistory();
    for (var page = 1; page <= 60; page++) {
      final location = PdfReadingLocation(
        pageNumber: page,
        pageOffset: Offset.zero,
        zoom: 1,
      );
      history.remember(location);
      history.remember(location);
    }
    final pages = <int>[];
    while (history.canGoBack) {
      pages.add(history.takePrevious()!.pageNumber);
    }
    expect(pages, List.generate(50, (i) => 60 - i));
    expect(history.takePrevious(), isNull);
  });

  test(
    'חזרה שומרת את המיקום שנעזב לקדימה; ניווט חדש מבטל אותו (issue #4769)',
    () {
      PdfReadingLocation at(int page) => PdfReadingLocation(
        pageNumber: page,
        pageOffset: Offset.zero,
        zoom: 1,
      );
      final history = PdfLocationHistory()..remember(at(2));
      expect(history.canGoForward, isFalse);

      // ב-כג חוזרים ל-ב, ומשם קדימה ל-כג ושוב אחורה.
      expect(history.takePrevious(at(23))!.pageNumber, 2);
      expect(history.next!.pageNumber, 23);
      expect(history.takeNext(at(2))!.pageNumber, 23);
      expect(history.last!.pageNumber, 2);
      expect(history.canGoForward, isFalse);
      expect(history.takePrevious(at(23))!.pageNumber, 2);
      expect(history.canGoForward, isTrue);

      history.remember(at(2));
      expect(history.canGoForward, isFalse);
      expect(history.takeNext(at(40)), isNull);
    },
  );

  test('גרירת פס הגלילה אחרי חזרה שומרת את הקדימה (issue #7279)', () {
    PdfReadingLocation at(int page) =>
        PdfReadingLocation(pageNumber: page, pageOffset: Offset.zero, zoom: 1);
    final history = PdfLocationHistory()..remember(at(2));
    expect(history.takePrevious(at(23))!.pageNumber, 2);

    history.remember(at(2), keepForward: true);
    expect(history.last!.pageNumber, 2);
    expect(history.next!.pageNumber, 23);
    expect(history.takeNext(at(5))!.pageNumber, 23);
    expect(history.last!.pageNumber, 5);
  });

  // issue #8234: בחירה מהרשימה = חזרות עוקבות; רשימה ישנה לא מזיזה כלום.
  test('בחירת מיקום קודם מהרשימה (issue #8234)', () {
    PdfReadingLocation at(int page) =>
        PdfReadingLocation(pageNumber: page, pageOffset: Offset.zero, zoom: 1);
    PdfLocationHistory make() {
      final history = PdfLocationHistory();
      for (final page in [3, 5, 7]) {
        history.remember(at(page));
      }
      return history;
    }

    final steps = make();
    expect(steps.takePrevious(at(9)), at(7));
    expect(steps.takePrevious(at(7)), at(5));
    final picked = make();
    expect(picked.previous, [at(7), at(5), at(3)]);
    expect(picked.takePreviousAt(1, at(5), at(9)), at(5));
    expect(picked.toJson(() => at(5)), steps.toJson(() => at(5)));

    final stale = make();
    final menu = stale.previous;
    stale.remember(at(8));
    expect(stale.takePreviousAt(1, menu[1], at(9)), isNull);
    expect(stale.takePreviousAt(4, at(3)), isNull);
    expect(stale.previous, [at(8), at(7), at(5), at(3)]);
    expect(stale.canGoForward, isFalse);
  });

  test(
    'זכירה ושחזור מתבצעים דרך אירועים מפורשים',
    () async {
      final tab = PdfBookTab(
        book: PdfBook(title: 'ספר', path: '/book.pdf'),
        pageNumber: 2,
      );
      final controller = _Controller();
      tab.pdfViewerController = controller;
      final bloc = PdfBookBloc(
        tab: tab,
        initialState: PdfBookInitial(book: tab.book, initialPageNumber: 2),
        pdfrxInit: () async {},
      );
      addTearDown(bloc.close);
      addTearDown(tab.dispose);
      // ignore: invalid_use_of_visible_for_testing_member
      bloc.emit(
        PdfBookLoaded(
          book: tab.book,
          currentPageNumber: 2,
          totalPages: 2,
          isLoading: false,
        ),
      );
      expect(tab.navigationHistory.canGoBack, isFalse);
      final saved = PdfReadingLocation.capture(controller)!;
      final changed = Completer<void>();
      tab.navigationHistory.addListener(() {
        if (!changed.isCompleted) changed.complete();
      });
      bloc.add(RememberPdfLocation(saved));
      await changed.future;
      expect(tab.navigationHistory.last, saved);
      final returned = bloc.stream.first;
      const left = PdfReadingLocation(
        pageNumber: 1,
        pageOffset: Offset.zero,
        zoom: 1,
      );
      bloc.add(const ReturnToPreviousPdfLocation(left));
      await returned;
      await pumpEventQueue();
      expect(controller.lastCenter, const Offset(225, 1080));
      expect(controller.lastZoom, 2);
      expect(controller.lastDuration, Duration.zero);
      expect(tab.navigationHistory.canGoBack, isFalse);
      expect(tab.navigationHistory.next, left);

      final forwarded = bloc.stream.first;
      bloc.add(GoForwardPdfLocation(saved));
      await forwarded;
      await pumpEventQueue();
      expect(controller.lastZoom, 1);
      expect(tab.navigationHistory.last, saved);
      expect(tab.navigationHistory.canGoForward, isFalse);

      // issue #7279: נקודת חזרה של פס הגלילה אינה מבטלת את הקדימה.
      final back = bloc.stream.first;
      bloc.add(const ReturnToPreviousPdfLocation(left));
      await back;
      await pumpEventQueue();
      expect(tab.navigationHistory.next, left);
      bloc.add(RememberPdfLocation(saved, keepForward: true));
      await pumpEventQueue();
      expect(tab.navigationHistory.last, saved);
      expect(tab.navigationHistory.next, left);
      bloc.add(RememberPdfLocation(saved));
      await pumpEventQueue();
      expect(tab.navigationHistory.canGoForward, isFalse);
    },
  );
}

class _Controller extends PdfViewerController {
  Offset? lastCenter;
  double? lastZoom;
  Duration? lastDuration;

  @override
  bool get isReady => true;
  @override
  int? get pageNumber => 2;
  @override
  double get currentZoom => 2;
  @override
  Rect get visibleRect => const Rect.fromLTWH(25, 930, 400, 300);
  @override
  Size get viewSize => const Size(800, 600);
  @override
  PdfPageLayout get layout => PdfPageLayout(
    pageLayouts: [
      Rect.fromLTWH(0, 0, 600, 800),
      Rect.fromLTWH(0, 810, 600, 800),
    ],
    documentSize: Size(600, 1610),
  );
  @override
  Matrix4 calcMatrixFor(Offset position, {double? zoom, Size? viewSize}) {
    lastCenter = position;
    lastZoom = zoom;
    return Matrix4.identity();
  }

  @override
  Future<void> goTo(
    Matrix4? destination, {
    Duration duration = const Duration(milliseconds: 200),
  }) async {
    lastDuration = duration;
  }
}
