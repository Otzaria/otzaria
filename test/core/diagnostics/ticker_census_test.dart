import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/diagnostics/developer_diagnostics.dart';
import 'package:otzaria/core/diagnostics/ticker_census.dart';
import 'package:otzaria/core/startup_timeline.dart';

const _duration = Duration(seconds: 1);
const _opacity = AnimatedOpacity(
  opacity: 1,
  duration: _duration,
  child: SizedBox.shrink(),
);

void main() {
  testWidgets('assigns States to their nearest mode, even when muted', (
    tester,
  ) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: TickerMode(
          enabled: true,
          child: Column(
            children: [
              AnimatedContainer(duration: _duration),
              const TickerMode(
                enabled: false,
                child: Column(
                  children: [
                    _ProviderWithoutTicker(),
                    _ProviderWithTwoTickers(),
                  ],
                ),
              ),
              const TickerMode(enabled: true, child: _opacity),
            ],
          ),
        ),
      ),
    );

    final census = censusTickerModes(
      tester.element(find.byType(Directionality)),
      timeBudget: _duration,
    );
    expect(census['complete'], isTrue);
    expect(census['modes'], 3);
    expect(census['maxProviderStates'], 2);
    final top = census['top'] as List<Map<String, Object?>>;
    expect(top.map((b) => b['providerStates']), [2, 1, 1]);
    expect(
      top.map((b) => b['child']),
      unorderedEquals(['Column', 'Column', 'AnimatedOpacity']),
    );
    expect(top.first['enabled'], isFalse);
    expect(top.first['topStates'], {
      '_ProviderWithTwoTickersState': 1,
      '_ProviderWithoutTickerState': 1,
    });
    expect(top.map((b) => b['modeId']).toSet(), hasLength(3));
  });

  testWidgets('budget exhaustion reports coverage without partial totals', (
    tester,
  ) async {
    await tester.pumpWidget(const TickerMode(enabled: true, child: _opacity));
    final root = tester.element(find.byType(TickerMode));
    expect(censusTickerModes(root, timeBudget: _duration, elementBudget: 2), {
      'complete': false,
      'visitedElements': 2,
    });
    expect(censusTickerModes(root, timeBudget: Duration.zero), {
      'complete': false,
      'visitedElements': 0,
    });
  });

  testWidgets('logs a change in provider composition at the same maximum', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('ticker-census-');
    final file = File('${directory.path}/diagnostics.jsonl');
    final diagnostics = DeveloperDiagnostics.instance
      ..resetForTesting()
      ..outputPath = file.path
      ..errorLogWriter = (_) {}
      ..processSampler = () async => null;
    addTearDown(() {
      diagnostics.resetForTesting();
      directory.deleteSync(recursive: true);
    });

    Future<void> show(Widget child) => tester.pumpWidget(
      TickerMode(enabled: true, child: SizedBox(child: child)),
    );
    void nextCensus() {
      for (var i = 0; i < DeveloperDiagnostics.tickerCensusEveryTicks; i++) {
        diagnostics.debugTick();
      }
    }

    await show(const _ProviderWithoutTicker());
    diagnostics.debugTick();
    expect(file.existsSync(), isFalse);
    await tester.runAsync(() async {
      diagnostics.initFromLaunch(['--dev-diagnostics=log'], environment: {});
      diagnostics.debugTick();
      await diagnostics.snapshot();
      expect(file.readAsStringSync(), isNot(contains('ticker_census')));
      StartupTimeline.instance.finishAtReveal();
      diagnostics.debugTick();
      nextCensus();
      await diagnostics.snapshot();
    });

    await show(const _ProviderWithTwoTickers());
    await tester.runAsync(() async {
      nextCensus();
      await diagnostics.snapshot();
      diagnostics.toggle();
      nextCensus();
      diagnostics.toggle();
      diagnostics.debugTick();
      await diagnostics.snapshot();
    });

    final records = file
        .readAsLinesSync()
        .map((line) => jsonDecode(line) as Map<String, dynamic>)
        .where((record) => record['type'] == 'ticker_census')
        .toList();
    expect(records.map((r) => r['complete']), [true, true, true]);
    expect(records.map((r) => r['maxProviderStates']), [1, 1, 1]);
    expect(records.map((r) => r['visitedElements']).toSet(), hasLength(1));
    expect(records.map((r) => r['top'][0]['topStates']), [
      {'_ProviderWithoutTickerState': 1},
      {'_ProviderWithTwoTickersState': 1},
      {'_ProviderWithTwoTickersState': 1},
    ]);
    expect(records.map((r) => r['session']).toSet(), hasLength(2));
    expect(records.first['top'][0]['viewId'], tester.view.viewId);
  });
}

class _ProviderWithoutTicker extends StatefulWidget {
  const _ProviderWithoutTicker();

  @override
  State<_ProviderWithoutTicker> createState() => _ProviderWithoutTickerState();
}

class _ProviderWithoutTickerState extends State<_ProviderWithoutTicker>
    with SingleTickerProviderStateMixin {
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _ProviderWithTwoTickers extends StatefulWidget {
  const _ProviderWithTwoTickers();

  @override
  State<_ProviderWithTwoTickers> createState() =>
      _ProviderWithTwoTickersState();
}

class _ProviderWithTwoTickersState extends State<_ProviderWithTwoTickers>
    with TickerProviderStateMixin {
  late final Ticker _first;
  late final Ticker _second;

  @override
  void initState() {
    super.initState();
    _first = createTicker((_) {});
    _second = createTicker((_) {});
  }

  @override
  void dispose() {
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
