import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/view/pdf_scrollbar.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:pdfrx/pdfrx.dart';

/// issue #7514: פס הגלילה של PDF צריך להיראות כמו בספרי טקסט — אגודל דק
/// בעובי [AppTokens.scrollbarThickness] בתוך רצועה של
/// [AppTokens.scrollbarGutter], בצבע [AppSurfaces.scrollbarThumb], ומספר
/// העמוד מוצג רק בזמן גרירה.
class _Controller extends PdfViewerController {
  @override
  bool get isReady => true;

  @override
  Rect get visibleRect => const Rect.fromLTWH(0, 0, 100, 100);

  @override
  PdfPageLayout get layout => PdfPageLayout(
    pageLayouts: [
      for (var i = 0; i < 10; i++) Rect.fromLTWH(0, i * 100.0, 100, 100),
    ],
    documentSize: const Size(100, 1000),
  );

  @override
  int? get pageNumber => 57;

  @override
  Matrix4 get value => Matrix4.identity();

  @override
  Size get viewSize => const Size(100, 100);

  @override
  Matrix4 calcMatrixFor(Offset position, {double? zoom, Size? viewSize}) =>
      Matrix4.identity();

  @override
  Future<void> goTo(
    Matrix4? destination, {
    Duration duration = const Duration(milliseconds: 200),
  }) async {}
}

const _hostKey = Key('pdf-scrollbar-host');

Finder _thumb(Color color) => find.byWidgetPredicate(
  (widget) =>
      widget is Container &&
      widget.decoration is BoxDecoration &&
      (widget.decoration! as BoxDecoration).color == color,
);

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('אגודל ה-PDF כמו בספר טקסט ($brightness)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                key: _hostKey,
                width: AppTokens.scrollbarGutter,
                height: 300,
                child: PdfScrollbar(
                  controller: _Controller(),
                  orientation: ScrollbarOrientation.right,
                  trackThickness: AppTokens.scrollbarGutter,
                  scrollBoundsBuilder: (_) =>
                      const Rect.fromLTWH(0, 0, 100, 1000),
                ),
              ),
            ),
          ),
        ),
      );
      final colorScheme = Theme.of(
        tester.element(find.byType(PdfScrollbar)),
      ).colorScheme;
      final host = tester.getRect(find.byKey(_hostKey));

      final resting = _thumb(
        AppSurfaces.scrollbarThumb(colorScheme, isDragging: false),
      );
      expect(resting, findsOneWidget);
      final thumbRect = tester.getRect(resting);
      expect(thumbRect.width, AppTokens.scrollbarThickness);
      expect(thumbRect.right, host.right - AppTokens.scrollbarMargin);
      // במנוחה אין מספר עמוד על הפס.
      expect(find.textContaining('57'), findsNothing);
      expect(find.textContaining('עמוד'), findsNothing);

      final gesture = await tester.startGesture(
        thumbRect.center,
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();

      expect(
        _thumb(AppSurfaces.scrollbarThumb(colorScheme, isDragging: true)),
        findsOneWidget,
      );
      // בגרירה מספר עמוד היעד מוצג בתווית ליד הסמן.
      expect(find.textContaining(RegExp(r'^עמוד \d+$')), findsOneWidget);

      await gesture.up();
      await tester.pump();
      expect(find.textContaining('עמוד'), findsNothing);
      expect(resting, findsOneWidget);
    });
  }
}
