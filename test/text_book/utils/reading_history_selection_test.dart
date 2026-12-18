import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';

LineScrollController _controller({int initial = 5}) {
  final lines = LineScrollController(
    initialAnchor: ReadingAnchor(line: initial),
  );
  addTearDown(lines.dispose);
  return lines;
}

Future<void> _visit(LineScrollController lines, List<int> places) async {
  for (final line in places) {
    await lines.jumpToLine(line);
  }
}

List<int> _back(LineScrollController lines) =>
    lines.backHistory.anchors.map((anchor) => anchor.line).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('immutable recent-first history snapshot', () async {
    final lines = _controller();
    await _visit(lines, [20, 40, 60]);
    final snapshot = lines.backHistory;
    expect(snapshot.anchors.map((anchor) => anchor.line), [40, 20, 5]);
    expect(
      () => snapshot.anchors.add(const ReadingAnchor(line: 100)),
      throwsUnsupportedError,
    );
    await lines.jumpToLine(80);
    expect(snapshot.anchors.map((anchor) => anchor.line), [40, 20, 5]);
    expect(_back(lines), [60, 40, 20, 5]);
  });

  test('older choice preserves repeated Back stacks', () async {
    final selected = _controller();
    final repeated = _controller();
    await _visit(selected, [20, 40, 60]);
    await _visit(repeated, [20, 40, 60]);

    await selected.goBackTo(selected.backHistory, 1);
    await repeated.goBack();
    await repeated.goBack();
    expect(selected.historyToJson(), repeated.historyToJson());
    expect(selected.captureAnchor()!.line, 20);
    expect(_back(selected), [5]);

    for (final expected in [40, 60]) {
      await selected.goForward();
      await repeated.goForward();
      expect(selected.captureAnchor()!.line, expected);
      expect(selected.historyToJson(), repeated.historyToJson());
    }
  });

  test('existing forward tail keeps its order', () async {
    final lines = _controller(initial: 0);
    await _visit(lines, [10, 20, 30, 40]);
    await lines.goBack();
    await lines.goBack();
    await lines.goBackTo(lines.backHistory, 1);
    expect(lines.captureAnchor()!.line, 0);
    expect(_back(lines), isEmpty);
    for (final expected in [10, 20, 30, 40]) {
      await lines.goForward();
      expect(lines.captureAnchor()!.line, expected);
    }
    expect(lines.history.value.forward, isNull);
  });

  test('equal anchors keep distinct occurrences', () async {
    final lines = _controller();
    await _visit(lines, [20, 5, 40]);
    final snapshot = lines.backHistory;
    expect(snapshot.anchors.map((anchor) => anchor.line), [5, 20, 5]);

    await lines.goBackTo(snapshot, 2);
    expect(lines.captureAnchor()!.line, 5);
    expect(_back(lines), isEmpty);
    for (final expected in [20, 5, 40]) {
      await lines.goForward();
      expect(lines.captureAnchor()!.line, expected);
    }
  });

  test('new navigation invalidates an open snapshot', () async {
    final lines = _controller();
    await _visit(lines, [20, 40]);
    final snapshot = lines.backHistory;
    await lines.jumpToLine(60);
    final saved = lines.historyToJson();
    await lines.goBackTo(snapshot, 1);
    expect(lines.captureAnchor()!.line, 60);
    expect(lines.historyToJson(), saved);
  });

  test('restoring equal history invalidates the old snapshot', () async {
    final lines = _controller();
    await _visit(lines, [20, 40]);
    final snapshot = lines.backHistory;
    final saved = lines.historyToJson();
    lines.restoreHistory(saved);
    expect(_back(lines), [20, 5]);

    await lines.goBackTo(snapshot, 1);
    expect(lines.captureAnchor()!.line, 40);
    expect(lines.historyToJson(), saved);
  });

  test('a snapshot cannot move another reader', () async {
    final first = _controller();
    final second = _controller();
    await _visit(first, [20, 40]);
    await _visit(second, [20, 40]);
    final saved = second.historyToJson();

    await second.goBackTo(first.backHistory, 1);
    expect(second.captureAnchor()!.line, 40);
    expect(second.historyToJson(), saved);
    expect(first.captureAnchor()!.line, 40);
  });

  test('invalid indices leave both stacks unchanged', () async {
    final lines = _controller();
    await _visit(lines, [20, 40]);
    final snapshot = lines.backHistory;
    final saved = lines.historyToJson();
    await lines.goBackTo(snapshot, -1);
    await lines.goBackTo(snapshot, snapshot.anchors.length);
    expect(lines.captureAnchor()!.line, 40);
    expect(lines.historyToJson(), saved);
  });

  test('choice after disposal is ignored', () async {
    final lines = LineScrollController(
      initialAnchor: const ReadingAnchor(line: 5),
    );
    await _visit(lines, [20, 40]);
    final snapshot = lines.backHistory;
    lines.dispose();
    await lines.goBackTo(snapshot, 1);
  });

  test('ordinary scrolling keeps the history selection valid', () async {
    final lines = _controller();
    await _visit(lines, [20, 40]);
    lines.externalNavigator = (_) async {};
    await lines.scrollToLine(40, rememberPosition: false);
    final snapshot = lines.backHistory;
    lines.reportExternalLine(45);
    await lines.goBackTo(snapshot, 1);
    expect(lines.captureAnchor()!.line, 5);
    await lines.goForward();
    expect(lines.captureAnchor()!.line, 20);
    await lines.goForward();
    expect(lines.captureAnchor()!.line, 45);
  });

  test('fraction and alignment survive a selected jump', () async {
    final lines = LineScrollController(
      initialAnchor: const ReadingAnchor(
        line: 5,
        intraLineFraction: 0.6,
        alignment: 0.2,
      ),
    );
    addTearDown(lines.dispose);
    await lines.scrollToLine(20, intraLineFraction: 0.7, alignment: 0.3);
    await lines.jumpToLine(40);

    await lines.goBackTo(lines.backHistory, 1);
    expect(
      lines.captureAnchor(),
      const ReadingAnchor(line: 5, intraLineFraction: 0.6, alignment: 0.2),
    );
    await lines.goForward();
    expect(
      lines.captureAnchor(),
      const ReadingAnchor(line: 20, intraLineFraction: 0.7, alignment: 0.3),
    );
  });

  test(
    'the external reader gets back the place it reported, hint included',
    () async {
      final lines = _controller();
      final calls = <ReadingPosition?>[];
      lines.externalNavigator = (line) async => calls.add(lines.position.value);
      lines.reportExternalLine(10, visibleLines: [10, 11], viewHint: 'page-2');
      await lines.scrollToLine(30, intraLineFraction: 0.8);
      expect(calls.last!.intraLineFraction, 0.8);
      await lines.goBack();
      expect(calls.last!.topLine, 10);
      expect(calls.last!.viewHint, 'page-2');
      final saved = ReadingAnchor.tryFromJson(lines.captureAnchor()!.toJson());
      expect(saved!.viewHint, 'page-2');
    },
  );

  test('older choice navigates the external reader once', () async {
    final lines = _controller();
    await _visit(lines, [20, 40, 60]);
    final calls = <int>[];
    lines.externalNavigator = (line) async => calls.add(line);
    await Future<void>.value();
    calls.clear();

    await lines.goBackTo(lines.backHistory, 2);
    expect(calls, [5]);
    expect(_back(lines), isEmpty);
  });

  test('JSON preserves both directions after a choice', () async {
    final lines = _controller();
    await _visit(lines, [20, 40, 60]);
    await lines.goBackTo(lines.backHistory, 1);
    final json = jsonDecode(jsonEncode(lines.historyToJson()));
    final restored = _controller(initial: 20);
    restored.restoreHistory(json);

    expect(restored.historyToJson(), lines.historyToJson());
    await restored.goForward();
    expect(restored.captureAnchor()!.line, 40);
    await restored.goBack();
    expect(restored.captureAnchor()!.line, 20);
    await restored.goBack();
    expect(restored.captureAnchor()!.line, 5);
  });

  test('50 memory and 20 persisted limits remain', () async {
    final lines = _controller(initial: 0);
    await _visit(lines, List.generate(70, (index) => index + 1));
    expect(lines.backHistory.anchors, hasLength(50));
    expect(lines.backHistory.anchors.last.line, 20);
    expect(lines.historyToJson()!['back'], hasLength(20));

    await lines.goBackTo(lines.backHistory, 49);
    expect(lines.captureAnchor()!.line, 20);
    expect(_back(lines), isEmpty);
    expect(lines.historyToJson()!['forward'], hasLength(20));
    for (var expected = 21; expected <= 70; expected++) {
      await lines.goForward();
      expect(lines.captureAnchor()!.line, expected);
    }
    expect(lines.history.value.forward, isNull);
  });
}
