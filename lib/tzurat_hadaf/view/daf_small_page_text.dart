import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_page_resizes.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_text_image_page.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// מתחת לרוחב הזה (בפיקסלים פיזיים) הקווים הדקים של האותיות יוצאים אפורים.
const _smallPageWidth = 1000.0;

/// מעל יחס זה צילום הדפדוף מוקטן, ותמונה מוכנה הייתה מתעוותת בו.
const _maxPixelRatio = 1.5;

/// מציג ב-Windows טקסט של עמוד קטן מתמונה מוכנה ובדיו מחוזק. אחרת ה-[builder]
/// מקבל את [page] עצמו, בלי תמונה או טיימר.
class DafSmallPageText extends StatefulWidget {
  const DafSmallPageText({
    super.key,
    required this.page,
    required this.screenWidth,
    required this.resizes,
    required this.builder,
  });

  final DafPreparedPage page;

  /// רוחב העמוד על המסך, בפיקסלים לוגיים.
  final double screenWidth;

  final DafPageResizes resizes;

  /// בונה את תצוגת העמוד שהתקבל, שהוא [page] או עטיפה שלו שמצוירת אחרת.
  final Widget Function(DafPreparedPage page) builder;

  @override
  State<DafSmallPageText> createState() => _DafSmallPageTextState();
}

class _DafSmallPageTextState extends State<DafSmallPageText> {
  DafTextImagePage? _image;

  @override
  void initState() {
    super.initState();
    widget.resizes.addListener(_refresh);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(DafSmallPageText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.resizes, widget.resizes)) {
      oldWidget.resizes.removeListener(_refresh);
      widget.resizes.addListener(_refresh);
    }
    _update();
  }

  @override
  void dispose() {
    widget.resizes.removeListener(_refresh);
    _image?.dispose();
    super.dispose();
  }

  double get _pixelWidth =>
      widget.screenWidth * MediaQuery.devicePixelRatioOf(context);

  bool get _isSmall =>
      defaultTargetPlatform == TargetPlatform.windows &&
      MediaQuery.devicePixelRatioOf(context) <= _maxPixelRatio &&
      _pixelWidth < _smallPageWidth &&
      widget.page.style.paper.a == 1;

  /// [_update] מחוץ לבנייה.
  void _refresh() {
    final before = _image;
    _update();
    if (!identical(before, _image)) setState(() {});
  }

  void _update() {
    final page = widget.page;
    final resizes = widget.resizes;
    if (!_isSmall) {
      resizes.record(widget.screenWidth);
      return _show(null);
    }
    resizes.report(widget.screenWidth);
    // בתנועה רצופה תמונה חדשה בכל פריים הייתה מכבידה.
    if (resizes.isMoving || !dafNeedsSecondInk(page.style)) return _show(null);
    final current = _image;
    if (current != null &&
        identical(current.source, page) &&
        DafPageResizes.isSame(_pixelWidth, current.pixelWidth)) {
      return;
    }
    _show(DafTextImagePage(page, _pixelWidth));
  }

  void _show(DafTextImagePage? image) {
    _image?.dispose();
    _image = image;
  }

  @override
  Widget build(BuildContext context) => widget.builder(_image ?? widget.page);
}
