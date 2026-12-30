import 'package:flutter/widgets.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// מתחת לרוחב הזה (בפיקסלים פיזיים) הקווים הדקים של הדף יוצאים אפורים.
const _smallPageWidth = 1000.0;

/// מחזק את הדיו של עמוד שמוצג קטן: מצייר את הטקסט שוב בדיוק באותו מקום.
class DafSmallPageInk extends StatelessWidget {
  const DafSmallPageInk({
    super.key,
    required this.page,
    required this.screenWidth,
    required this.child,
  });

  final DafPreparedPage page;

  /// רוחב העמוד על המסך, בפיקסלים לוגיים.
  final double screenWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final small =
        screenWidth * MediaQuery.devicePixelRatioOf(context) < _smallPageWidth;
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        child,
        // בשכבה משלו, כמו העמוד: אחרת המיקום מתעגל אחרת ושורות נראות מודגשות.
        if (small)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(painter: _InkPainter(page)),
              ),
            ),
          ),
      ],
    );
  }
}

class _InkPainter extends CustomPainter {
  const _InkPainter(this.page);

  final DafPreparedPage page;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / page.size.width);
    page.paintContent(canvas);
  }

  @override
  bool shouldRepaint(_InkPainter old) => !identical(old.page, page);
}
