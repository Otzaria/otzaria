import 'dart:async';
import 'dart:developer' as developer;
import 'dart:ui' show Offset;

import 'package:flutter/services.dart' show rootBundle;
import 'package:otzaria/theme/app_fonts.dart';
import 'package:pdfrx/pdfrx.dart';

/// פתיחת PDF כשלגופנים שאינם מוטמעים בקובץ נרשם גופן אמיתי.
///
/// pdfrx אינו פונה לגופני המערכת בעצמו: גופן לא מוטמע שלא נרשם מוחלף בגופן
/// פנימי בלי עברית, והאותיות נעלמות גם מהתצוגה וגם מהטקסט (חיפוש, אינדוקס).
class PdfFontFallback {
  PdfFontFallback._();

  static const String bundledFallbackAsset = 'fonts/Tinos-Regular.ttf';

  static final PdfFontManager _manager = PdfFontManager.platform(
    resolvers: [
      const _SystemFamilyResolver(),
      const _BundledFontResolver(),
    ],
  );

  /// פותח את [filePath]. גופן שחסר נקבע בזמן הטעינה, ולכן אחרי רישום
  /// גופנים חדשים המסמך נפתח מחדש. הרישום גלובלי — פתיחה חוזרת קורית פעם אחת.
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
    Future<PdfDocument> Function() open,
  ) async {
    final document = await open();
    final missing = await _reportedMissingFonts(document);
    if (missing.isEmpty) return document;

    final PdfFontLoadResult result;
    try {
      result = await _manager.loadMissingFonts(missing);
    } catch (_) {
      return document;
    }
    if (!result.hasLoadedFonts) return document;

    // ה-worker של pdfrx חייב להשתחרר מהמסמך לפני פתיחתו מחדש.
    await document.dispose();
    return open();
  }

  /// הפניה למסמך עבור [PdfViewer], עם אותו מפתח שמשמש [PdfDocumentRefFile].
  static PdfDocumentRef documentRef(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
    bool useProgressiveLoading = true,
  }) {
    final open = _fileOpener(
      filePath,
      passwordProvider: passwordProvider,
      useProgressiveLoading: useProgressiveLoading,
    );
    late final PdfDocumentRef ref;
    Future<PdfDocument> load(PdfDocumentListenable listenable) async {
      final document = await _openWithFallback(open);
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

            final replacement = await load(listenable);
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

  static Future<List<PdfFontQuery>> _reportedMissingFonts(
    PdfDocument document,
  ) async {
    final missing = <PdfFontQuery>[];
    final subscription = document.events.listen((event) {
      if (event is PdfDocumentMissingFontsEvent) {
        missing.addAll(event.missingFonts);
      }
    });
    // האירוע נשמר ב-replay של המסמך ונמסר למאזין חדש באסינכרוניות.
    await Future<void>.delayed(Duration.zero);
    await subscription.cancel();
    return missing;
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

  bool restore(PdfDocument document, PdfViewerController controller) {
    final anchor = _anchor;
    detach();
    _document = document;
    _controller = controller;
    (PdfFontFallback._viewports[document] ??= {}).add(this);
    if (anchor == null || !identical(anchor.document, document)) return false;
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
          ? faces.boldPath ?? faces.regularPath
          : faces.regularPath,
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
