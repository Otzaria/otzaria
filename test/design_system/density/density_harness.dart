import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:pdfrx/pdfrx.dart';

/// מארח בדיקה שמחליף צפיפות תוך כדי שימוש: אותו עץ, רק ערכת הנושא מתחלפת,
/// כמו באפליקציה (כולל אנימציית הערכה של MaterialApp).
class DensityHost {
  DensityHost(
    this.tester, {
    this.size = const Size(360, 600),
    this.textScale = 1,
    this.direction = TextDirection.rtl,
    bool compact = false,
  }) : _compact = ValueNotifier(compact);

  final WidgetTester tester;
  final Size size;
  final double textScale;
  final TextDirection direction;
  final ValueNotifier<bool> _compact;

  static ThemeData theme({required bool compact}) => AppThemeData.light(
    AppThemeData.createColorScheme(
      AppSeedColors.defaultLight,
      Brightness.light,
    ),
    compactMenuMode: compact,
  );

  Future<void> pump(Widget child, {bool settle = true}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(_compact.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder<bool>(
        valueListenable: _compact,
        child: child,
        builder: (context, compact, child) => MaterialApp(
          theme: theme(compact: compact),
          builder: (context, app) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: Directionality(textDirection: direction, child: app!),
          ),
          home: Scaffold(body: child),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> switchTo({required bool compact, bool settle = true}) async {
    _compact.value = compact;
    await tester.pump();
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }
  }
}

/// הטקסט הראשון שכל גובהו נראה בתוך [viewport], מבין אלה ש-[matches] מקבל.
String? firstVisibleText(
  WidgetTester tester,
  Finder viewport,
  bool Function(String) matches,
) {
  final area = tester.getRect(viewport);
  String? best;
  var bestTop = double.infinity;
  for (final element in find.byType(Text).evaluate()) {
    final text = (element.widget as Text).data;
    if (text == null || !matches(text)) continue;
    final box = element.renderObject! as RenderBox;
    if (!box.attached || !box.hasSize) continue;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    if (rect.top < area.top - 0.5 || rect.bottom > area.bottom + 0.5) continue;
    if (rect.top < bestTop) {
      bestTop = rect.top;
      best = text;
    }
  }
  return best;
}

/// מקום הגלילה האנכי הראשון שבתוך [inside] שיש בו לאן לגלול.
ScrollPosition verticalPosition(WidgetTester tester, Type inside) => tester
    .stateList<ScrollableState>(
      find.descendant(
        of: find.byType(inside),
        matching: find.byType(Scrollable),
      ),
    )
    .map((state) => state.position)
    .firstWhere((p) => p.axis == Axis.vertical && p.maxScrollExtent > 100);

/// הודעות השגיאה (גלישה וכדומה) שנזרקו בזמן [body].
Future<List<String>> collectErrors(Future<void> Function() body) async {
  final errors = <String>[];
  final previous = FlutterError.onError;
  FlutterError.onError = (details) =>
      errors.add(details.exceptionAsString().split('\n').first);
  try {
    await body();
  } finally {
    FlutterError.onError = previous;
  }
  return errors;
}

/// מסמך PDF מדומה שכבר טעון, בלי רינדור אמיתי.
Future<PdfDocumentRef> loadFakePdf(WidgetTester tester, int pageCount) async {
  final ref = PdfDocumentRefDirect(FakePdfDocument(pageCount));
  await tester.runAsync(() async => ref.resolveListenable().load());
  return ref;
}

class FakePdfPageController extends PdfViewerController {
  FakePdfPageController(this.page);
  int page;
  bool ready = true;
  final _listeners = <VoidCallback>[];
  @override
  bool get isReady => ready;
  @override
  int? get pageNumber => page;
  @override
  void addListener(VoidCallback listener) => _listeners.add(listener);
  @override
  void removeListener(VoidCallback listener) => _listeners.remove(listener);
}

class FakePdfDocument extends Fake implements PdfDocument {
  FakePdfDocument(int pageCount) {
    pages = [for (var i = 0; i < pageCount; i++) _FakePdfPage(this, i + 1)];
  }
  @override
  late final List<PdfPage> pages;
  @override
  String get sourceName => 'fake.pdf';
  @override
  Stream<PdfDocumentEvent> get events => const Stream.empty();
  @override
  Future<void> loadPagesProgressively<T>({
    PdfPageLoadingCallback<T>? onPageLoadProgress,
    T? data,
    Duration loadUnitDuration = const Duration(milliseconds: 250),
    int? startPageNumber,
  }) async {}
  @override
  Future<void> dispose() async {}
}

class _FakeToken implements PdfPageRenderCancellationToken {
  @override
  bool isCanceled = false;
  @override
  void cancel() => isCanceled = true;
}

class _FakePdfPage extends Fake implements PdfPage {
  _FakePdfPage(this.document, this.pageNumber);
  @override
  final PdfDocument document;
  @override
  final int pageNumber;
  @override
  double get width => 200;
  @override
  double get height => 300;
  @override
  bool get isLoaded => true;
  @override
  PdfPageRotation get rotation => PdfPageRotation.none;
  @override
  PdfPageRenderCancellationToken createCancellationToken() => _FakeToken();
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
  }) => Completer<PdfImage?>().future;
}
