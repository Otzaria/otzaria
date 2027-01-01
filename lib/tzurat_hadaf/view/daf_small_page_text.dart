import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_page_resizes.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_subpixels.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_text_image_page.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// מתחת לרוחב הזה (בפיקסלים פיזיים) הקווים הדקים של האותיות יוצאים אפורים.
const _smallPageWidth = 1000.0;

/// מעל יחס זה צילום הדפדוף מוקטן, ותמונה מוכנה הייתה מתעוותת בו.
const _maxPixelRatio = 1.5;

/// מציג ב-Windows טקסט של עמוד קטן מתמונה מוכנה: תת־פיקסלים או אפור, לפי
/// ClearType. אחרת ה-[builder] מקבל את [page] עצמו, בלי תמונה, טיימר או קריאה.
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

/// מה שקובע אם צריך להחליט מחדש איך העמוד מצויר.
typedef _Basis = ({DafPreparedPage page, bool settling, bool landscape});

class _DafSmallPageTextState extends State<DafSmallPageText> {
  DafTextImagePage? _image;

  /// מצב העמוד והרוחב שעבורם נקבע [_image], גם כשנקבע שאין תמונה.
  _Basis? _basis;
  double _basisWidth = 0;
  bool _reading = false;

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

  /// במסך שמסובב לאורך תת־הפיקסלים מסודרים זה מעל זה. נבדקים כל המסכים, כי
  /// View.display זורק אחרי ניתוק מסך, עד שגודל החלון משתנה.
  bool get _screensAreLandscape =>
      View.of(context).platformDispatcher.displays
          .every((screen) => screen.size.width >= screen.size.height);

  /// [_update] מחוץ לבנייה.
  void _refresh() => _rebuildIfChanged(_update);

  void _rebuildIfChanged(VoidCallback change) {
    final before = _image;
    change();
    if (!identical(before, _image)) setState(() {});
  }

  void _update() {
    final resizes = widget.resizes;
    if (!_isSmall) {
      resizes.record(widget.screenWidth);
      return _show(null, null);
    }
    resizes.report(widget.screenWidth);
    // בתנועה רצופה תמונה חדשה בכל פריים הייתה מכבידה.
    if (resizes.isMoving) return _show(null, null);
    final basis = (
      page: widget.page,
      settling: resizes.isSettling,
      landscape: _screensAreLandscape,
    );
    if (basis == _basis && DafPageResizes.isSame(_pixelWidth, _basisWidth)) {
      return;
    }
    if (_reading) return;
    // נקרא לפני כל תמונה, כדי ששינוי ההגדרה ב-Windows יחול בלי פתיחה מחדש.
    final read = DafSubpixels.read();
    if (read is! Future<DafSubpixels?>) return _decide(basis, read);
    // בפעם הראשונה העמוד מצויר כרגיל, כדי שלא תיבנה תמונה שתוחלף מיד.
    _show(null, null);
    _reading = true;
    unawaited(
      read.then((value) {
        _reading = false;
        if (!mounted || !_isSmall || widget.resizes.isMoving) return;
        _rebuildIfChanged(
          () => _decide((
            page: widget.page,
            settling: widget.resizes.isSettling,
            landscape: _screensAreLandscape,
          ), value),
        );
      }),
    );
  }

  void _decide(_Basis basis, DafSubpixels? clearType) {
    // התמונה בתת־פיקסלים יקרה יותר, ולכן מחכה לרוחב יציב.
    final subpixels = basis.settling || !basis.landscape ? null : clearType;
    final current = _image;
    if (subpixels == null && !dafNeedsSecondInk(basis.page.style)) {
      _show(null, basis);
    } else if (current != null &&
        identical(current.source, basis.page) &&
        current.subpixels == subpixels &&
        DafPageResizes.isSame(_pixelWidth, current.pixelWidth)) {
      _show(current, basis);
    } else {
      _show(
        DafTextImagePage(basis.page, _pixelWidth, subpixels: subpixels),
        basis,
      );
    }
  }

  void _show(DafTextImagePage? image, _Basis? basis) {
    _basis = basis;
    _basisWidth = _pixelWidth;
    if (identical(image, _image)) return;
    _image?.dispose();
    _image = image;
  }

  @override
  Widget build(BuildContext context) => widget.builder(_image ?? widget.page);
}
