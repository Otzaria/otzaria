import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_tokens.dart';

/// Keeps the screen subtree in the same slot when navigation moves between the
/// rail, bottom bar and desktop title bar. Hidden rail and divider take no width.
class MainNavigationFrame extends StatelessWidget {
  const MainNavigationFrame({
    super.key,
    required this.child,
    required this.railWidth,
    this.rail,
    this.bottomNavigation,
    this.dividerColor,
  });

  final Widget child;
  final double railWidth;
  final Widget? rail;
  final Widget? bottomNavigation;
  final Color? dividerColor;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: Row(
          children: [
            SizedBox(
              width: rail == null ? 0 : railWidth,
              child: rail == null
                  ? null
                  : Column(children: [Expanded(child: rail!)]),
            ),
            SizedBox(
              width: rail == null ? 0 : AppTokens.borderThin,
              child: rail == null
                  ? null
                  : VerticalDivider(
                      thickness: AppTokens.borderThin,
                      width: AppTokens.borderThin,
                      color: dividerColor,
                    ),
            ),
            Expanded(child: RepaintBoundary(child: child)),
          ],
        ),
      ),
      ?bottomNavigation,
    ],
  );
}
