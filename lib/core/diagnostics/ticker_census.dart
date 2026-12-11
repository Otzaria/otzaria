import 'package:flutter/widgets.dart';

/// Tickers (≈ listeners on the shared `TickerMode` notifier) under one [TickerMode].
class TickerCensusBucket {
  TickerCensusBucket(this.child);

  final String child;
  int elements = 0;
  int tickers = 0;
  final Map<String, int> states = {};

  Map<String, Object?> toJson() {
    final top = states.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return {
      'child': child,
      'elements': elements,
      'tickers': tickers,
      'topStates': {for (final e in top.take(5)) e.key: e.value},
    };
  }
}

/// Counts ticker-owning states per [TickerMode] subtree. Each one registers a
/// listener on its mode's notifier, and removal scans that list, so a large
/// count makes unmounting quadratic.
List<TickerCensusBucket> censusTickerModes(Element root) {
  final buckets = <TickerCensusBucket>[];
  final stack = <(Element, TickerCensusBucket?)>[(root, null)];
  while (stack.isNotEmpty) {
    final (element, parent) = stack.removeLast();
    var bucket = parent;
    if (element.widget is TickerMode) {
      var childType = '';
      element.visitChildren((c) => childType = c.widget.runtimeType.toString());
      bucket = TickerCensusBucket(childType);
      buckets.add(bucket);
    }
    if (bucket != null) {
      bucket.elements++;
      if (element is StatefulElement && element.state is TickerProvider) {
        bucket.tickers++;
        final type = element.state.runtimeType.toString();
        bucket.states[type] = (bucket.states[type] ?? 0) + 1;
      }
    }
    element.visitChildren((c) => stack.add((c, bucket)));
  }
  return buckets;
}
