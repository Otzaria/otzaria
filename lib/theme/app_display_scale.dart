import 'dart:ui' show DisplayFeature;

import 'package:flutter/widgets.dart';

/// פריסה וציור באותן יחידות מוגדלות, כולל ה־Navigator והתפריטים שלו.
class AppDisplayScale extends StatelessWidget {
  const AppDisplayScale({
    super.key,
    required this.factor,
    required this.child,
  }) : assert(factor > 0);

  final double factor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest / factor;
        return SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.fill,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: MediaQuery(
                data: media.copyWith(
                  size: size,
                  devicePixelRatio: media.devicePixelRatio * factor,
                  padding: media.padding / factor,
                  viewPadding: media.viewPadding / factor,
                  viewInsets: media.viewInsets / factor,
                  systemGestureInsets: media.systemGestureInsets / factor,
                  displayFeatures: [
                    for (final feature in media.displayFeatures)
                      DisplayFeature(
                        bounds: Rect.fromLTRB(
                          feature.bounds.left / factor,
                          feature.bounds.top / factor,
                          feature.bounds.right / factor,
                          feature.bounds.bottom / factor,
                        ),
                        type: feature.type,
                        state: feature.state,
                      ),
                  ],
                ),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}
