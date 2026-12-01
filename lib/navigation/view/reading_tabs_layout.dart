import 'package:flutter/widgets.dart';
import 'package:otzaria/navigation/view/reading_tabs_side_panel.dart';

/// הקורא נשאר באותו מיקום בעץ כשהכרטיסיות עוברות בין הכותרת, הצד והתחתית.
class ReadingTabsLayout extends StatelessWidget {
  const ReadingTabsLayout({
    super.key,
    required this.showSideTabs,
    required this.child,
    this.bottomBar,
  });

  final bool showSideTabs;
  final Widget child;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: ReadingTabsSidePanel(show: showSideTabs, child: child),
      ),
      ?bottomBar,
    ],
  );
}
