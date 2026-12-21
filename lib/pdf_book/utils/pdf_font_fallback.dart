import 'dart:async';
import 'dart:developer' as developer;
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
import 'package:otzaria/theme/app_fonts.dart';
import 'package:pdfrx/pdfrx.dart';

typedef _FontQueryKey = (String, int, bool, PdfFontCharset, int);

/// פתיחת PDF עם גופנים אמיתיים עבור גופנים שאינם מוטמעים.
/// כך נשמרות האותיות העבריות בתצוגה, בחיפוש ובאינדוקס.
class PdfFontFallback {
  PdfFontFallback._();

  static const String bundledFallbackAsset = 'fonts/Tinos-Regular.ttf';

  /// סריקת רענון באמצע קריאה מוגבלת בזמן: העמוד המוצג נשאר שבור עד הפרסום.
  /// גופן בעמוד שלא נסרק יגרום לרענון נוסף בהמשך.
  @visibleForTesting
  static Duration reloadScanBudget = const Duration(milliseconds: 1200);

  static final PdfFontManager _manager = PdfFontManager.platform(
    resolvers: [
      const _SystemFamilyResolver(),
      const _BundledFontResolver(),
    ],
  );

  /// פותח את [filePath] ורושם גופנים חסרים לפני פרסום המסמך.
  /// הרישום גלובלי; המסמך נפתח מחדש כשנטענו גופנים חדשים.
  static Future<PdfDocument> openFile(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
    bool useProgressiveLoading = false,
  }) => _openWithFallback(
    _fileOpener(
      filePath,
      passwordProvider: passwordProvider,
      useProgressiveLoading: useProgressiveLoading,
    ),
  );

  static Future<PdfDocument> _openWithFallback(
    Future<PdfDocument> Function() open, {
    Future<void> Function(PdfDocument document)? prepare,
    void Function()? onProgress,
    bool scanAllFirst = false,
    Duration? scanBudget,
    bool Function()? isStale,
  }) async {
    final attempted = <_FontQueryKey>{};
    var scanAll = scanAllFirst;
    while (true) {
      final document = await open();
      final missing = <_FontQueryKey, PdfFontQuery>{};
      await _collectMissingFonts(
        document,
        missing,
        prepare,
        onProgress,
        scanAll: scanAll,
        scanBudget: scanBudget,
        isStale: isStale,
      );
      scanAll = false;
      if (missing.isEmpty || (isStale?.call() ?? false)) return document;

      final previousRequirements = attempted.length;
      attempted.addAll(missing.keys);
      final PdfFontLoadResult result;
      try {
        result = await _manager.loadMissingFonts(missing.values);
      } catch (_) {
        return document;
      }
      onProgress?.call();
      // גם גופן שכבר רשום יכול להגיע ממסמך שנפתח לפני רישומו.
      if (!result.hasLoadedFonts && attempted.length == previousRequirements) {
        return document;
      }

      // ה-worker של pdfrx חייב להשתחרר מהמסמך לפני פתיחתו מחדש.
      await document.dispose();
    }
  }

  /// הפניה למסמך עבור [PdfViewer], עם אותו מפתח שמשמש [PdfDocumentRefFile].
  /// מכין את עמוד הפתיחה ושכניו לפני ההצגה כדי למנוע רענון גופן גלוי.
  /// [onPreparationProgress] נקרא כשהכנת הגופנים מתקדמת, לפני שהמסמך פורסם.
  static PdfDocumentRef documentRef(
    String filePath, {
    int initialPageNumber = 1,
    PdfPasswordProvider? passwordProvider,
    bool useProgressiveLoading = true,
    void Function()? onPreparationProgress,
  }) {
    final open = _fileOpener(
      filePath,
      passwordProvider: passwordProvider,
      useProgressiveLoading: useProgressiveLoading,
    );
    Future<void> prepareOpeningPages(
      PdfDocument document,
      Iterable<int> centers,
    ) async {
      final count = document.pages.length;
      if (count == 0) return;
      final pages = <int>{};
      for (final center in centers) {
        final page = center.clamp(1, count);
        for (var number = page - 1; number <= page + 1; number++) {
          if (number >= 1 && number <= count) pages.add(number);
        }
      }
      await document.loadPageMetadata(pageNumbers: pages.toList()..sort());
    }

    late final PdfDocumentRef ref;
    // [previous] הוא המסמך המוצג כשגופן חסר התגלה בו באמצע קריאה.
    Future<PdfDocument> load(
      PdfDocumentListenable listenable, {
      PdfDocument? previous,
    }) async {
      // נקרא בכל הכנה, כדי להכין את העמוד שמוצג כעת ולא עמוד הפתיחה.
      List<int> openingPages() {
        final shown = [
          if (previous != null)
            for (final viewport
                in _viewports[previous] ?? const <PdfFontReloadViewport>{})
              ?viewport._shownPage(previous),
        ];
        return shown.isEmpty ? [initialPageNumber] : shown;
      }

      final document = await _openWithFallback(
        open,
        prepare: (document) => prepareOpeningPages(document, openingPages()),
        onProgress: onPreparationProgress,
        // המסמך הקודם עדיין מוצג, לכן סורקים עמודים נוספים (בתקציב זמן) ורושמים
        // את כל הגופנים שנמצאו בסבב אחד, במקום רענון לכל גופן.
        scanAllFirst: previous != null,
        scanBudget: previous == null ? null : reloadScanBudget,
        isStale: previous == null
            ? null
            : () => !identical(listenable.document, previous),
      );
      document.events
          .where((event) => event is PdfDocumentMissingFontsEvent)
          .cast<PdfDocumentMissingFontsEvent>()
          .asyncMap((event) async {
            if (!identical(listenable.document, document)) return;
            final result = await _manager.loadMissingFonts(event.missingFonts);
            if (!result.hasLoadedFonts ||
                !identical(listenable.document, document)) {
              return;
            }

            final replacement = await load(listenable, previous: document);
            if (!identical(listenable.document, document)) {
              await replacement.dispose();
              return;
            }
            for (final viewport
                in _viewports[document] ?? const <PdfFontReloadViewport>{}) {
              viewport._capture(replacement);
            }
            listenable.setDocument(replacement);
          })
          .listen(
            null,
            onError: (Object error, StackTrace stackTrace) {
              developer.log(
                'PDF font recovery failed',
                name: 'PdfFontFallback',
                error: error,
                stackTrace: stackTrace,
              );
            },
          );
      return document;
    }

    return ref = PdfDocumentRefByLoader(
      (_) async {
        final listenable = ref.resolveListenable();
        await pdfrxFlutterInitialize();
        return load(listenable);
      },
      key: PdfDocumentRefKey(filePath),
    );
  }

  static final _viewports = Expando<Set<PdfFontReloadViewport>>();

  static Future<PdfDocument> Function() _fileOpener(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
    required bool useProgressiveLoading,
  }) {
    String? acceptedPassword;
    return () async {
      var candidate = acceptedPassword;
      String? attemptedPassword;
      final document = await PdfDocument.openFile(
        filePath,
        useProgressiveLoading: useProgressiveLoading,
        passwordProvider: passwordProvider == null
            ? null
            : () async {
                attemptedPassword = candidate ?? await passwordProvider();
                candidate = null;
                return attemptedPassword;
              },
      );
      acceptedPassword = attemptedPassword;
      return document;
    };
  }

  /// [prepare] רץ אחרי ההרשמה: ה-replay של pdfrx שומר רק שני אירועים, ואירועי
  /// ההכנה דוחקים ממנו את גופני הפתיחה (#7670).
  static Future<void> _collectMissingFonts(
    PdfDocument document,
    Map<_FontQueryKey, PdfFontQuery> missing,
    Future<void> Function(PdfDocument document)? prepare,
    void Function()? onProgress, {
    bool scanAll = false,
    Duration? scanBudget,
    bool Function()? isStale,
  }) async {
    final subscription = document.events.listen((event) {
      if (event is PdfDocumentMissingFontsEvent) {
        for (final query in event.missingFonts) {
          missing[(
                query.face,
                query.weight,
                query.isItalic,
                query.charset,
                query.pitchFamily,
              )] =
              query;
        }
      }
    });
    try {
      await prepare?.call(document);
      // גופן חסר מחייב פתיחה מחדש; אוספים גם גופנים מהעמודים הנסתרים לפני ההצגה.
      await Future<void>.delayed(Duration.zero);
      if ((scanAll || missing.isNotEmpty) &&
          document.pages.any((page) => !page.isLoaded)) {
        final elapsed = Stopwatch()..start();
        await document.loadPagesProgressively(
          onPageLoadProgress: (_, _, _) {
            onProgress?.call();
            if (isStale?.call() ?? false) return false;
            return scanBudget == null || elapsed.elapsed < scanBudget;
          },
        );
        await Future<void>.delayed(Duration.zero);
      }
    } catch (_) {
      await document.dispose();
      rethrow;
    } finally {
      await subscription.cancel();
    }
  }

  /// שם המשפחה ששמור בשם גופן של PDF: בלי קידומת subset ובלי סיומת סגנון.
  static String familyFromPdfFace(String face) {
    final plus = face.indexOf('+');
    final base = plus >= 0 ? face.substring(plus + 1) : face;
    final styleStart = base.indexOf(RegExp('[-,]'));
    return (styleStart > 0 ? base.substring(0, styleStart) : base).trim();
  }
}

/// שומר את המרכז ביחס לעמוד, גם כשפריסת המסמך מתעדכנת בהדרגה.
class PdfFontReloadViewport {
  PdfDocument? _document;
  PdfViewerController? _controller;
  ({PdfDocument document, int page, Offset fraction, double zoom})? _anchor;

  int? initialPage(PdfDocument document, PdfViewerController _) =>
      identical(_anchor?.document, document) ? _anchor?.page : null;

  /// רושם את הצפיין למסמך החדש ומשחזר את המיקום אם הוא בעמוד היעד.
  bool restore(
    PdfDocument document,
    PdfViewerController controller, {
    int? targetPage,
  }) {
    final anchor = _anchor;
    detach();
    _document = document;
    _controller = controller;
    (PdfFontFallback._viewports[document] ??= {}).add(this);
    if (anchor == null ||
        !identical(anchor.document, document) ||
        (targetPage != null && targetPage != anchor.page)) {
      return false;
    }
    final pages = controller.layout.pageLayouts;
    if (anchor.page > pages.length) return false;
    final page = pages[anchor.page - 1];
    controller.value = controller.calcMatrixFor(
      page.topLeft +
          Offset(
            page.width * anchor.fraction.dx,
            page.height * anchor.fraction.dy,
          ),
      zoom: anchor.zoom,
    );
    return true;
  }

  int? _shownPage(PdfDocument document) {
    final controller = _controller;
    if (controller == null ||
        !controller.isReady ||
        !identical(controller.document, document)) {
      return null;
    }
    return controller.pageNumber;
  }

  void _capture(PdfDocument replacement) {
    final controller = _controller!;
    if (!controller.isReady || !identical(controller.document, _document)) {
      return;
    }
    final page = controller.pageNumber;
    if (page == null || page > controller.layout.pageLayouts.length) return;
    final rect = controller.layout.pageLayouts[page - 1];
    if (rect.isEmpty) return;
    final offset = controller.centerPosition - rect.topLeft;
    _anchor = (
      document: replacement,
      page: page,
      fraction: Offset(offset.dx / rect.width, offset.dy / rect.height),
      zoom: controller.currentZoom,
    );
  }

  void detach() {
    final document = _document;
    if (document != null) PdfFontFallback._viewports[document]?.remove(this);
    _document = null;
    _controller = null;
    _anchor = null;
  }
}

/// גופן מערכת שמשפחתו תואמת לשם שבקובץ (David, Narkisim וכו').
class _SystemFamilyResolver implements PdfFontResolver {
  const _SystemFamilyResolver();

  @override
  Future<PdfFontResolution?> resolve(
    PdfFontQuery query,
    PdfFontResolveContext context,
  ) async {
    await AppFonts.warmUpSystemFontsCache();
    final faces = AppFonts.pluginSystemFamilyFacesByCompactName(
      PdfFontFallback.familyFromPdfFace(query.face),
    );
    if (faces == null) return null;
    final isBold =
        query.weight >= 600 || query.face.toLowerCase().contains('bold');
    return PdfFontResolution.localFontFile(
      fontFilePath: isBold
          ? await faces.boldPath ?? await faces.regularPath
          : await faces.regularPath,
      targetFace: query.face,
      resolvedFace: faces.family,
    );
  }
}

/// מוצא אחרון, גם באנדרואיד שאין בו גופני Windows: כל גופן אמיתי עם עברית
/// מחזיר את האותיות, ו-Tinos מכסה גם לטינית.
class _BundledFontResolver implements PdfFontResolver {
  const _BundledFontResolver();

  @override
  PdfFontResolution resolve(
    PdfFontQuery query,
    PdfFontResolveContext context,
  ) {
    return PdfFontResolution(
      loadData: ({onProgress}) async {
        final data = await rootBundle.load(
          PdfFontFallback.bundledFallbackAsset,
        );
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      },
      targetFace: query.face,
      resolvedFace: 'Tinos',
    );
  }
}
