import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/layout/app_card.dart';

/// הרווח מתחילת המכל אל המגירה שבתוכו.
const double _kStartInset = AppTokens.spaceSMD;

/// הרווח מסוף המכל ומתחתיתו אל המגירה שבתוכו.
const double _kEndInset = AppTokens.spaceXS;

/// הרווח בין שורת התיקייה לראש המגירה שלה.
const double _kTopGap = AppTokens.space2XS;

const double _kBorder = AppTokens.borderThin;

/// הגובה שראש המגירה מוסיף מעל השורה הראשונה שבה.
const double kLibraryDrawerTop = _kTopGap + _kBorder;

/// הגובה שכל מגירה שמסתיימת בשורה מוסיפה מתחתיה.
const double kLibraryDrawerClosing = _kEndInset + _kBorder;

typedef LibraryBranchStyle = ({
  Color card,
  Color sunken,
  Color border,
  TextDirection textDirection,

  /// פיקסל אחד של המסך: משטח שממשיך לשורה הבאה גולש אליה, כדי שלא ייראה סדק
  /// כשגבול השורות נופל באמצע פיקסל.
  double overlap,
});

LibraryBranchStyle libraryBranchStyleOf(BuildContext context) => (
  card: AppSurfaces.card(context),
  sunken: AppSurfaces.cardDialogBackground(context),
  border: Theme.of(context).colorScheme.outlineVariant,
  textDirection: Directionality.of(context),
  overlap: 1 / MediaQuery.devicePixelRatioOf(context),
);

/// הרקע של שורה בעץ הספרייה: קטע מכרטיס התיקייה העליונה, ומהמגירות שהשורה
/// נמצאת בתוכן. כל המראה של תיקייה פתוחה, כולל ההזחה, נקבע כאן.
class LibraryBranchSurface extends StatelessWidget {
  const LibraryBranchSurface({
    super.key,
    required this.child,
    this.level = 0,
    this.isGroupStart = true,
    this.isGroupEnd = true,
    this.isBranchStart = false,
    this.closedBranches = 0,
    this.opensBranch = false,
  });

  final Widget child;

  /// מספר המגירות שהשורה בתוכן.
  final int level;
  final bool isGroupStart;
  final bool isGroupEnd;

  /// השורה הראשונה במגירה הפנימית.
  final bool isBranchStart;

  /// כמה מגירות מסתיימות בשורה, מהפנימית החוצה.
  final int closedBranches;

  /// המגירה של השורה עצמה מתחילה מיד מתחתיה.
  final bool opensBranch;

  @override
  Widget build(BuildContext context) {
    final style = libraryBranchStyleOf(context);
    final isSunken = level.isOdd;
    final hasDivider = !isGroupEnd && !opensBranch && closedBranches == 0;
    final cardRadius = Radius.circular(AppTokens.radius);
    final drawerRadius = Radius.circular(AppTokens.radius - _kBorder);
    final radius = level == 0 ? cardRadius : drawerRadius;
    final roundsTop = level == 0 ? isGroupStart : isBranchStart;
    final roundsBottom = level == 0 ? isGroupEnd : closedBranches > 0;

    return Padding(
      padding: EdgeInsets.only(bottom: isGroupEnd ? AppTokens.spaceXS : 0),
      child: CustomPaint(
        painter: LibraryBranchPainter(
          style: style,
          level: level,
          isGroupStart: isGroupStart,
          isGroupEnd: isGroupEnd,
          isBranchStart: isBranchStart,
          closedBranches: closedBranches,
        ),
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            level * (_kStartInset + _kBorder),
            isBranchStart ? kLibraryDrawerTop : 0,
            level * kLibraryDrawerClosing,
            closedBranches * kLibraryDrawerClosing,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                clipBehavior: roundsTop || roundsBottom
                    ? Clip.antiAlias
                    : Clip.none,
                borderRadius: BorderRadius.vertical(
                  top: roundsTop ? radius : Radius.zero,
                  bottom: roundsBottom ? radius : Radius.zero,
                ),
                child: child,
              ),
              if (hasDivider)
                Divider(
                  height: AppCard.sectionSpacing,
                  thickness: AppCard.sectionSpacing,
                  color: isSunken
                      ? style.card
                      : AppSurfaces.cardRowDivider(context),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// מצייר קטע של הכרטיס ושל המגירות שבתוכו; [level] הוא עומק המגירה הפנימית.
class LibraryBranchPainter extends CustomPainter {
  const LibraryBranchPainter({
    required this.style,
    required this.level,
    required this.isGroupStart,
    required this.isGroupEnd,
    required this.isBranchStart,
    required this.closedBranches,
  });

  final LibraryBranchStyle style;
  final int level;
  final bool isGroupStart;
  final bool isGroupEnd;
  final bool isBranchStart;
  final int closedBranches;

  /// כמה משטח שממשיך נמתח מעבר לשורה, אל מחוץ לחיתוך.
  static const double _bleed = AppTokens.radius;

  /// השטח שבתוך המסגרת של המגירה הפנימית; null כשאין לה גובה.
  RRect? drawerInterior(Size size) {
    final drawer = _drawerAt(level, size);
    return drawer.rect.height > 2 * _kBorder ? _interiorOf(drawer) : null;
  }

  /// מכסה את תוכן המגירה הפנימית בצבע הרקע שלה, כאילו התוכן בשקיפות
  /// `1 - opacity`, בלי שכבה נפרדת לכל שורה.
  void paintCover(Canvas canvas, Size size, double opacity) {
    final interior = drawerInterior(size);
    if (interior == null || opacity <= 0) return;
    canvas.drawRRect(
      interior,
      Paint()..color = _colorAt(level).withValues(alpha: opacity),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    // חיתוך בלי החלקה: כמה משטחים מוחלקים זה על זה באותו גבול היו מותירים קו.
    canvas.clipRect(
      Rect.fromLTRB(
        0,
        0,
        size.width,
        isGroupEnd ? size.height : size.height + style.overlap,
      ),
      doAntiAlias: false,
    );
    canvas.drawRRect(
      _segment(
        Rect.fromLTRB(
          0,
          isGroupStart ? 0 : -_bleed,
          size.width,
          isGroupEnd ? size.height : size.height + _bleed,
        ),
        AppTokens.radius,
        isStart: isGroupStart,
        isEnd: isGroupEnd,
      ),
      paint..color = style.card,
    );

    for (var depth = 1; depth <= level; depth++) {
      final drawer = _drawerAt(depth, size);
      if (drawer.rect.height <= 2 * _kBorder) continue;
      canvas.drawRRect(
        _segment(
          drawer.rect,
          AppTokens.radius,
          isStart: drawer.isStart,
          isEnd: drawer.isEnd,
        ),
        paint..color = style.border,
      );
      canvas.drawRRect(_interiorOf(drawer), paint..color = _colorAt(depth));
    }
  }

  Color _colorAt(int depth) => depth.isOdd ? style.sunken : style.card;

  ({Rect rect, bool isStart, bool isEnd}) _drawerAt(int depth, Size size) {
    final outermostClosed = level - closedBranches + 1;
    final isStart = isBranchStart && depth == level;
    final isEnd = depth >= outermostClosed;
    final outer = depth - 1;
    final start = outer * (_kStartInset + _kBorder) + _kStartInset;
    final end = outer * kLibraryDrawerClosing + _kEndInset;
    final isRtl = style.textDirection == TextDirection.rtl;
    return (
      rect: Rect.fromLTRB(
        isRtl ? end : start,
        isStart ? _kTopGap : -_bleed,
        size.width - (isRtl ? start : end),
        isEnd
            ? size.height -
                  (depth - outermostClosed) * kLibraryDrawerClosing -
                  _kEndInset
            : size.height + _bleed,
      ),
      isStart: isStart,
      isEnd: isEnd,
    );
  }

  static RRect _interiorOf(({Rect rect, bool isStart, bool isEnd}) drawer) {
    final (:rect, :isStart, :isEnd) = drawer;
    return _segment(
      Rect.fromLTRB(
        rect.left + _kBorder,
        rect.top + (isStart ? _kBorder : 0),
        rect.right - _kBorder,
        rect.bottom - (isEnd ? _kBorder : 0),
      ),
      AppTokens.radius - _kBorder,
      isStart: isStart,
      isEnd: isEnd,
    );
  }

  static RRect _segment(
    Rect rect,
    double radius, {
    required bool isStart,
    required bool isEnd,
  }) {
    final top = isStart ? Radius.circular(radius) : Radius.zero;
    final bottom = isEnd ? Radius.circular(radius) : Radius.zero;
    return RRect.fromRectAndCorners(
      rect,
      topLeft: top,
      topRight: top,
      bottomLeft: bottom,
      bottomRight: bottom,
    );
  }

  @override
  bool shouldRepaint(LibraryBranchPainter old) =>
      style != old.style ||
      level != old.level ||
      isGroupStart != old.isGroupStart ||
      isGroupEnd != old.isGroupEnd ||
      isBranchStart != old.isBranchStart ||
      closedBranches != old.closedBranches;
}
