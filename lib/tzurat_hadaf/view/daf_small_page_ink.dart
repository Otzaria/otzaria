import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_inked_page.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_subpixel_text.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// מתחת לרוחב הזה (בפיקסלים פיזיים) הקווים הדקים של הדף יוצאים אפורים.
const _smallPageWidth = 1000.0;

/// מעל יחס זה הטקסט חד גם בגווני אפור, וצילום הדפדוף מוקטן ומעוות את הצבעים.
const _maxSubpixelRatio = 1.5;

/// מחזק ב-Windows את הדיו של עמוד שמוצג קטן: מצייר את הטקסט שוב בדיוק באותו מקום.
/// עם [subpixels] העמוד הקטן מצויר בהחלקת תת־פיקסלים.
class DafSmallPageInk extends StatefulWidget {
  const DafSmallPageInk({
    super.key,
    required this.page,
    required this.screenWidth,
    required this.builder,
    this.subpixels,
    this.zooming = false,
  });

  final DafPreparedPage page;

  /// רוחב העמוד על המסך, בפיקסלים לוגיים.
  final double screenWidth;

  /// null: החלקה בגווני אפור.
  final DafSubpixels? subpixels;

  /// הגודל משתנה ברצף: הדיו לא מחוזק, כי הטקסט מצויר מחדש בכל פריים.
  final bool zooming;

  /// בונה את תצוגת העמוד שהתקבל, שהוא [page] או עטיפה שלו שמצוירת אחרת.
  final Widget Function(DafPreparedPage page) builder;

  @override
  State<DafSmallPageInk> createState() => _DafSmallPageInkState();
}

class _DafSmallPageInkState extends State<DafSmallPageInk> {
  late DafPreparedPage _page = widget.page;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(DafSmallPageInk oldWidget) {
    super.didUpdateWidget(oldWidget);
    _update();
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  void _release() {
    if (_page case final DafPageWrapper wrapper) wrapper.dispose();
  }

  void _update() {
    final page = widget.page;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final pixelWidth = widget.screenWidth * ratio;
    final small = pixelWidth < _smallPageWidth;
    // במסך שמסובב לאורך תת־הפיקסלים מסודרים זה מעל זה. נבדקים כל המסכים:
    // View.display זורק אחרי ניתוק מסך, עד שגודל החלון משתנה.
    final screens = View.of(context).platformDispatcher.displays;
    final subpixels =
        small &&
            ratio <= _maxSubpixelRatio &&
            page.style.paper.a == 1 &&
            screens.every((s) => s.size.width >= s.size.height)
        ? widget.subpixels
        : null;
    final current = _page;
    if (subpixels != null) {
      if (current is DafSubpixelPage &&
          identical(current.source, page) &&
          identical(current.subpixels, subpixels) &&
          current.pixelWidth == pixelWidth) {
        return;
      }
      _release();
      _page = DafSubpixelPage(page, pixelWidth, subpixels);
    } else if (small &&
        !widget.zooming &&
        defaultTargetPlatform == TargetPlatform.windows &&
        dafNeedsSecondInk(page.style)) {
      if (current is DafInkedPage && identical(current.source, page)) return;
      _release();
      _page = DafInkedPage(page);
    } else {
      _release();
      _page = page;
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(_page);
}
