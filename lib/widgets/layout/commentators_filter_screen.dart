import 'package:flutter/material.dart';

import 'package:otzaria/widgets/navigation/commentators_filter_header.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';

class CommentatorsFilterScreen extends StatefulWidget {
  final VoidCallback onBack;
  final Widget child;

  const CommentatorsFilterScreen({
    super.key,
    required this.onBack,
    required this.child,
  });

  @override
  State<CommentatorsFilterScreen> createState() =>
      _CommentatorsFilterScreenState();
}

class _CommentatorsFilterScreenState extends State<CommentatorsFilterScreen> {
  // Tab יוצא מהרשימה אל שאר החלונית: בלי זה כפתור החזרה אינו נגיש ממנה.
  final _searchHost = NavPanelSearchHost()
    ..paneFocusScope.traversalEdgeBehavior = TraversalEdgeBehavior.parentScope;

  @override
  void dispose() {
    _searchHost.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CommentatorsFilterHeader(onBack: widget.onBack),
        Expanded(
          child: NavPanelSearchScope(
            host: _searchHost,
            child: NavPanelSearchSlot(index: 0, child: widget.child),
          ),
        ),
      ],
    );
  }
}
