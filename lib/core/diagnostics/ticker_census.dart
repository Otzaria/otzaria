import 'package:flutter/widgets.dart';

class _TickerCensusBucket {
  _TickerCensusBucket(TickerMode mode, this.id, this.viewId)
    : childType = mode.child.runtimeType,
      enabled = mode.enabled;

  final Type childType;
  final bool enabled;
  final int id;
  final int? viewId;
  int elements = 0;
  int providerStates = 0;
  final Map<Type, int> states = {};

  Map<String, Object?> toJson() {
    final byName = <String, int>{};
    for (final entry in states.entries) {
      final name = entry.key.toString();
      byName[name] = (byName[name] ?? 0) + entry.value;
    }
    final top = byName.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        return byCount == 0 ? a.key.compareTo(b.key) : byCount;
      });
    return {
      'modeId': id,
      'viewId': viewId,
      'child': childType.toString(),
      'enabled': enabled,
      'elements': elements,
      'providerStates': providerStates,
      'topStates': {for (final entry in top.take(5)) entry.key: entry.value},
    };
  }
}

/// סופר מופעי [TickerProvider] בעץ הממומש לפי ה־[TickerMode] הקרוב.
/// הספירה מתארת מופעי State. מספר ה־tickers ומספר מאזיני ה־notifier עשויים להיות שונים.
Map<String, Object?> censusTickerModes(
  Element root, {
  Duration timeBudget = const Duration(milliseconds: 4),
  int elementBudget = 50000,
}) {
  final clock = Stopwatch()..start();
  final budgetUs = timeBudget.inMicroseconds;
  final top = <_TickerCensusBucket>[];
  final buckets = <_TickerCensusBucket>[];
  final stack = <(Element, _TickerCensusBucket?, int?)>[(root, null, null)];
  var visited = 0;
  var discovered = 1;
  // visitChildren is synchronous. Stop queuing children at the budget even
  // if an element has many children still to enumerate.
  var capped = false;
  while (stack.isNotEmpty) {
    if ((visited & 63) == 0 && clock.elapsedMicroseconds >= budgetUs) break;
    final (element, parent, parentViewId) = stack.removeLast();
    visited++;
    final widget = element.widget;
    final viewId = widget is View ? widget.view.viewId : parentViewId;
    if (parent != null) {
      parent.elements++;
      if (element is StatefulElement && element.state is TickerProvider) {
        parent.providerStates++;
        final type = element.state.runtimeType;
        parent.states[type] = (parent.states[type] ?? 0) + 1;
      }
    }
    var bucket = parent;
    if (widget is TickerMode) {
      bucket = _TickerCensusBucket(widget, identityHashCode(element), viewId);
      buckets.add(bucket);
    }
    element.visitChildren((child) {
      if (capped) return;
      if (discovered >= elementBudget ||
          ((discovered & 63) == 0 && clock.elapsedMicroseconds >= budgetUs)) {
        capped = true;
        return;
      }
      discovered++;
      stack.add((child, bucket, viewId));
    });
    if (capped) break;
  }
  final complete = stack.isEmpty && !capped;
  if (!complete) return {'complete': false, 'visitedElements': visited};

  for (final bucket in buckets) {
    if (bucket.providerStates == 0) continue;
    if (top.length == 5 && bucket.providerStates <= top.last.providerStates) {
      continue;
    }
    final index = top.indexWhere(
      (b) => b.providerStates < bucket.providerStates,
    );
    top.insert(index < 0 ? top.length : index, bucket);
    if (top.length > 5) top.removeLast();
  }
  return {
    'complete': true,
    'visitedElements': visited,
    'modes': buckets.length,
    'maxProviderStates': top.isEmpty ? 0 : top.first.providerStates,
    'top': [for (final bucket in top) bucket.toJson()],
  };
}
