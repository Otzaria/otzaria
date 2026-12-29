import 'dart:async';
import 'dart:developer' as developer;
import 'dart:ui' show Offset, Size;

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
    bool Function(Duration elapsed)? keepScanning,
    bool Function()? isStale,
  }) async {
    final attempted = <_FontQueryKey>{};
    while (true) {
      final document = await open();
      final Map<_FontQueryKey, PdfFontQuery> missing;
      try {
        missing = await _collectMissingFonts(
          document,
          prepare: prepare,
          keepScanning: attempted.isEmpty ? keepScanning : null,
        );
      } catch (_) {
        await document.dispose();
        rethrow;
      }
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
  /// מכין רק את עמוד הפתיחה ושכניו לפני ההצגה: מדידת כל הספר נמשכת שניות רבות,
  /// וגופני שאר העמודים נאספים ברקע אחרי הפרסום.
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
      Set<int> pages,
    ) async {
      final count = document.pages.length;
      if (count == 0) return;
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

      final prepared = <int>{};
      final document = await _openWithFallback(
        open,
        prepare: (document) =>
            prepareOpeningPages(document, openingPages(), prepared..clear()),
        onProgress: onPreparationProgress,
        // בלי צפיין אוספים כאן את גופני שאר העמודים. עם צפיין הם נאספים במסמך
        // המוצג, ומדידת עמודים נוספים כאן הייתה משנה את הפריסה ומזיזה את העמוד.
        keepScanning: previous == null
            ? null
            : (elapsed) =>
                  elapsed < reloadScanBudget &&
                  (_viewports[previous]?.isEmpty ?? true) &&
                  identical(listenable.document, previous),
        isStale: previous == null
            ? null
            : () => !identical(listenable.document, previous),
      );
      document.events
          .where((event) => event is PdfDocumentMissingFontsEvent)
          .cast<PdfDocumentMissingFontsEvent>()
          .asyncMap((event) async {
            bool isShown() => identical(listenable.document, document);
            if (!isShown()) return;
            final result = await _manager.loadMissingFonts(event.missingFonts);
            if (!result.hasLoadedFonts || !isShown()) return;

            // כל עוד נראים רק עמודים שהוכנו, משלימים את גילוי הגופנים במסמך המוצג
            // ומרעננים פעם אחת, ולא פעם לכל גופן.
            final viewports = _viewports[document] ??= {};
            final missing = await _collectMissingFonts(
              document,
              keepScanning: (_) =>
                  isShown() &&
                  viewports.isNotEmpty &&
                  viewports.every((v) => v._showsOnly(document, prepared)),
            );
            await _manager.loadMissingFonts(missing.values);
            if (!isShown()) return;

            final replacement = await load(listenable, previous: document);
            if (!identical(listenable.document, document)) {
              await replacement.dispose();
              return;
            }
            for (final viewport in viewports) {
              viewport._capture(replacement);
            }
            if (viewports.isNotEmpty &&
                replacement.pages.length == document.pages.length) {
              _sizesBeforeReload[replacement] = [
                for (final page in document.pages) layoutSizeOf(page),
              ];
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

  static final _sizesBeforeReload = Expando<List<Size>>();

  /// גודל העמוד לפריסה. pdfrx מצייר את הפריים הראשון אחרי החלפת מסמך במיקום
  /// הישן, ולכן עמוד שטרם נמדד מקבל את גודלו מהמסמך שהוחלף, והפריסה אינה זזה.
  static Size layoutSizeOf(PdfPage page) {
    final known = _sizesBeforeReload[page.document];
    return known == null || page.isLoaded
        ? Size(page.width, page.height)
        : known[page.pageNumber - 1];
  }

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
  static Future<Map<_FontQueryKey, PdfFontQuery>> _collectMissingFonts(
    PdfDocument document, {
    Future<void> Function(PdfDocument document)? prepare,
    bool Function(Duration elapsed)? keepScanning,
  }) async {
    final missing = <_FontQueryKey, PdfFontQuery>{};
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
      await Future<void>.delayed(Duration.zero);
      if (keepScanning != null &&
          keepScanning(Duration.zero) &&
          document.pages.any((page) => !page.isLoaded)) {
        final elapsed = Stopwatch()..start();
        await document.loadPagesProgressively(
          onPageLoadProgress: (_, _, _) => keepScanning(elapsed.elapsed),
        );
        // הקורא אולי עבר לעמוד אחר בזמן הסריקה.
        await prepare?.call(document);
        await Future<void>.delayed(Duration.zero);
      }
      return missing;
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

  bool _showsOnly(PdfDocument document, Set<int> pages) {
    if (_shownPage(document) == null) return false;
    final visible = _controller!.visibleRect;
    return _controller!.layout.pageLayouts.indexed.every(
      (page) => pages.contains(page.$1 + 1) || !visible.overlaps(page.$2),
    );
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
