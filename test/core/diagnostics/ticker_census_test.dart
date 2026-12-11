import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/diagnostics/ticker_census.dart';

void main() {
  testWidgets('counts tickers per TickerMode subtree', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            TickerMode(
              enabled: true,
              child: Column(
                children: [
                  for (var i = 0; i < 3; i++)
                    AnimatedContainer(duration: const Duration(seconds: 1)),
                ],
              ),
            ),
            const TickerMode(
              enabled: false,
              child: AnimatedOpacity(
                opacity: 1,
                duration: Duration(seconds: 1),
              ),
            ),
          ],
        ),
      ),
    );

    final buckets = censusTickerModes(tester.element(find.byType(MaterialApp)))
      ..sort((a, b) => b.tickers.compareTo(a.tickers));
    final mine = buckets.where((b) => b.tickers > 0).toList();

    expect(mine.map((b) => b.tickers), [3, 1]);
    expect(mine.first.toJson()['topStates'], isNotEmpty);
  });

  testWidgets('nested TickerMode tickers are not counted in the outer one', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TickerMode(
          enabled: true,
          child: Column(
            children: [
              AnimatedContainer(duration: const Duration(seconds: 1)),
              TickerMode(
                enabled: false,
                child: Column(
                  children: [
                    for (var i = 0; i < 4; i++)
                      AnimatedContainer(duration: const Duration(seconds: 1)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final buckets = censusTickerModes(tester.element(find.byType(MaterialApp)));

    expect(
      buckets.map((b) => b.tickers).where((t) => t > 0),
      containsAll([1, 4]),
    );
  });
}
