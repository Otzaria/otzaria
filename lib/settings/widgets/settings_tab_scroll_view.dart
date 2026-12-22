import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/theme/app_density.dart';

/// אזור הגלילה של לשונית הגדרות.
///
/// ויופורט של slivers ולא `SingleChildScrollView`: שם כל פריסה מחדש בזמן
/// מתיחה אלסטית מוחקת את המתיחה, והמסך רועד (issue #1386, flutter#145078).
class SettingsTabScrollView extends StatelessWidget {
  const SettingsTabScrollView({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      primary: true,
      slivers: [
        SliverPadding(
          // 16, ובמצומצם 8.
          padding: EdgeInsets.all(AppDensity.of(context).panelPadding),
          sliver: SliverToBoxAdapter(
            child: _SettingsScrollPixelSnap(child: child),
          ),
        ),
      ],
    );
  }
}

/// מעגל את תנועת תוכן הגלילה לפיקסלים פיזיים (issue #4278).
class _SettingsScrollPixelSnap extends SingleChildRenderObjectWidget {
  const _SettingsScrollPixelSnap({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSettingsScrollPixelSnap(
        Scrollable.of(context).position,
        MediaQuery.devicePixelRatioOf(context),
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderSettingsScrollPixelSnap renderObject,
  ) => renderObject.updateScroll(
    Scrollable.of(context).position,
    MediaQuery.devicePixelRatioOf(context),
  );
}

class _RenderSettingsScrollPixelSnap extends RenderProxyBox {
  _RenderSettingsScrollPixelSnap(this._position, this._devicePixelRatio);

  ScrollPosition _position;
  double _devicePixelRatio;
  Offset _translation = Offset.zero;

  void updateScroll(ScrollPosition position, double devicePixelRatio) {
    if (identical(position, _position) &&
        devicePixelRatio == _devicePixelRatio) {
      return;
    }
    _position = position;
    _devicePixelRatio = devicePixelRatio;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    // הורה כמו PageView יכול להזיז שכבה שמורה בלי לצייר את התוכן מחדש.
    // עיגול תנועת הגלילה המקומית שומר על אותה הזזה גם כשההורה זז.
    final physicalScroll = _position.pixels * _devicePixelRatio;
    final shift =
        (physicalScroll - physicalScroll.roundToDouble()) / _devicePixelRatio;
    if (shift != _translation.dy) {
      _translation = Offset(0, shift);
      markNeedsSemanticsUpdate();
    }
    super.paint(context, offset + _translation);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
        offset: _translation,
        position: position,
        hitTest: (result, position) =>
            super.hitTestChildren(result, position: position),
      );

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.translateByDouble(0, _translation.dy, 0, 1);
  }
}
