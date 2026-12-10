import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/utils/pdf_rendering_policy.dart';
import 'package:pdfrx/pdfrx.dart';

/// מסמך שעמודיו נמדדים בהדרגה: עמוד שלא נמדד בגובה 400, ונמדד בגובה 800.
class _ProgressiveDocument extends Fake implements PdfDocument {
  _ProgressiveDocument(int pageCount) {
    _pages = [
      for (var i = 1; i <= pageCount; i++) _Page(this, i, isLoaded: i == 1),
    ];
  }

  final _events = StreamController<PdfDocumentEvent>.broadcast();
  late List<PdfPage> _pages;

  void measure(List<int> pageNumbers) {
    final changes = <int, PdfPageStatusChange>{};
    for (final pageNumber in pageNumbers) {
      if (_pages[pageNumber - 1].isLoaded) continue;
      final page = _Page(this, pageNumber, isLoaded: true);
      _pages[pageNumber - 1] = page;
      changes[pageNumber] = PdfPageStatusChange.modified(page: page);
    }
    _events.add(PdfDocumentPageStatusChangedEvent(this, changes: changes));
  }

  @override
  String get sourceName => 'test:navigation-during-measurement';

  @override
  Stream<PdfDocumentEvent> get events => _events.stream;

  @override
  List<PdfPage> get pages => List.unmodifiable(_pages);

  @override
  bool get isEncrypted => false;

  @override
  PdfPermissions? get permissions => null;

  @override
  Future<void> loadPagesProgressively<T>({
    PdfPageLoadingCallback<T>? onPageLoadProgress,
    T? data,
    Duration loadUnitDuration = const Duration(milliseconds: 250),
    int? startPageNumber,
  }) async {}

  // עמודים נמדדים רק כשהטסט קורא ל-measure.
  @override
  Future<void> reloadPages({List<int>? pageNumbersToReload}) async {}

  @override
  Future<List<PdfOutlineNode>> loadOutline() async => const [];

  @override
  bool isIdenticalDocumentHandle(Object? other) => identical(this, other);

  @override
  Future<void> dispose() => _events.close();
}

class _Page extends Fake implements PdfPage {
  _Page(this.document, this.pageNumber, {required this.isLoaded});

  @override
  final PdfDocument document;

  @override
  final int pageNumber;

  @override
  final bool isLoaded;

  @override
  double get width => 600;

  @override
  double get height => isLoaded ? 800 : 400;

  @override
  PdfPageRotation get rotation => PdfPageRotation.none;

  @override
  PdfPageRenderCancellationToken createCancellationToken() => _Token();

  @override
  Future<List<PdfLink>> loadLinks({
    bool compact = false,
    bool enableAutoLinkDetection = true,
  }) async => const [];

  @override
  Future<PdfPageRawText?> loadText() async => null;

  @override
  Future<PdfImage?> render({
    int x = 0,
    int y = 0,
    int? width,
    int? height,
    double? fullWidth,
    double? fullHeight,
    int? backgroundColor,
    PdfPageRotation? rotationOverride,
    PdfAnnotationRenderingMode annotationRenderingMode =
        PdfAnnotationRenderingMode.annotationAndForms,
    int flags = PdfPageRenderFlags.none,
    PdfPageRenderCancellationToken? cancellationToken,
    PdfPageRenderPriority? priority,
  }) async {
    if (!isLoaded) return null;
    return PdfImage.createFromBgraData(
      Uint8List.fromList([255, 255, 255, 255]),
      width: 1,
      height: 1,
    );
  }
}

class _Token implements PdfPageRenderCancellationToken {
  bool _isCanceled = false;

  @override
  bool get isCanceled => _isCanceled;

  @override
  void cancel() => _isCanceled = true;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
}

void main() {
  setUpAll(() => Pdfrx.cacheDirectoryPath = Directory.systemTemp.path);

  // מדידת עמודים באמצע קפיצה ביטלה אותה עם מנהל הפריסה של אוצריא (#7072).
  for (final kind in ['link', 'search']) {
    testWidgets(
      'a $kind jump from page 2 lands on page 8 when pages are measured mid-jump',
      (tester) async {
        final document = _ProgressiveDocument(10)..measure([2]);
        final controller = PdfViewerController();
        await tester.pumpWidget(
          MaterialApp(
            home: PdfViewer(
              PdfDocumentRefDirect(document, autoDispose: false),
              controller: controller,
              initialPageNumber: 2,
              params: PdfViewerParams(
                sizeDelegateProvider: PdfOpeningNavPaneSizeDelegateProvider(),
                behaviorControlParams: const PdfViewerBehaviorControlParams(
                  trailingPageLoadingDelay: Duration(hours: 1),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);
        expect(controller.pageNumber, 2);

        const duration = Duration(milliseconds: 500);
        final target = controller.layout.pageLayouts[7];
        final halfViewHeight =
            controller.viewSize.height / 2 / controller.currentZoom;
        unawaited(switch (kind) {
          // כמו _handleLinkTap: קישור פנימי עובר דרך goToDest.
          'link' => controller.goToDest(
            const PdfDest(8, PdfDestCommand.xyz, [0, 800, null]),
            duration: duration,
          ),
          // כמו מעבר לתוצאת חיפוש: goTo עם מטריצה לראש העמוד.
          _ => controller.goTo(
            controller.calcMatrixFor(
              target.topCenter.translate(0, halfViewHeight),
            ),
            duration: duration,
          ),
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        document.measure(kind == 'link' ? [4, 5, 8] : [4, 5]);
        await _settle(tester);

        expect(controller.pageNumber, 8);
        expect(
          controller.layout.pageLayouts[3].height,
          greaterThan(controller.layout.pageLayouts[2].height * 1.5),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(hours: 1));
        await tester.runAsync(document.dispose);
      },
    );
  }
}
