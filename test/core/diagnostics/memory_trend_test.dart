import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/diagnostics/developer_diagnostics.dart';
import 'package:otzaria/core/diagnostics/memory_trend.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/tab.dart';

class _TabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc {
  @override
  bool get isClosed => false;
}

class _Tab extends Fake implements OpenedTab {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MemoryTrend', () {
    test('is empty before the first sample', () {
      expect(MemoryTrend(sample: () => {'commitMb': 1}).toJson(), isEmpty);
    });

    test('keeps the first sample and a bounded window of recent ones', () {
      var commit = 0;
      final trend = MemoryTrend(
        sample: () => {'commitMb': ++commit},
        capacity: 3,
      );
      for (var i = 0; i < 6; i++) {
        trend.record();
      }

      final json = trend.toJson();
      expect(json['intervalMin'], 15);
      expect((json['first'] as Map)['commitMb'], 1);
      expect(
        [for (final s in json['recent'] as List) (s as Map)['commitMb']],
        [4, 5, 6],
      );
      expect((json['first'] as Map).containsKey('min'), isTrue);
    });

    test('skips a sample that throws without losing earlier ones', () {
      var fail = false;
      final trend = MemoryTrend(
        sample: () => fail ? throw StateError('x') : {'commitMb': 7},
      );
      trend.record();
      fail = true;
      trend.record();

      final json = trend.toJson();
      expect((json['first'] as Map)['commitMb'], 7);
      expect(json['recent'], isEmpty);
    });

    test('start samples only after the first interval, once per process', () {
      fakeAsync((async) {
        var calls = 0;
        final trend = MemoryTrend(
          sample: () {
            calls++;
            return {};
          },
        );
        addTearDown(trend.stop);
        trend.start();
        trend.start();
        expect(calls, 0);
        async.elapse(const Duration(minutes: 15));
        expect(calls, 1);
        async.elapse(const Duration(minutes: 30));
        expect(calls, 3);
      });
    });
  });

  testWidgets('counts tabs across windows independently of focus', (
    tester,
  ) async {
    final main = AppWindowKeys.current;
    final second = AppWindowKeys(id: const AppWindowId('second'));
    final diagnostics = DeveloperDiagnostics.instance;
    final previousProvider = diagnostics.contextProvider;
    AppWindowKeys.register(second);
    addTearDown(() {
      diagnostics.contextProvider = previousProvider;
      AppWindowKeys.resetForTest();
    });

    Widget window(AppWindowKeys keys, int tabCount) {
      final bloc = _TabsBloc();
      whenListen(
        bloc,
        const Stream<TabsState>.empty(),
        initialState: TabsState(
          tabs: List.generate(tabCount, (_) => _Tab()),
          currentTabIndex: 0,
        ),
      );
      return BlocProvider<TabsBloc>.value(
        value: bloc,
        child: MaterialApp(
          navigatorKey: keys.navigator,
          home: const SizedBox.shrink(),
        ),
      );
    }

    await tester.pumpWidget(
      Row(
        textDirection: TextDirection.rtl,
        children: [
          Expanded(child: window(main, 2)),
          Expanded(child: window(second, 4)),
        ],
      ),
    );
    diagnostics.contextProvider = () => {
      'tabs': identical(AppWindowKeys.current, main) ? 2 : 4,
    };
    final trend = MemoryTrend()..record();
    AppWindowKeys.activate(second);
    trend.record();

    final json = jsonDecode(jsonEncode(trend.toJson())) as Map;
    expect((json['first'] as Map)['tabs'], 6);
    expect((json['recent'] as List).single['tabs'], 6);
  });

  test('processResources reports the image cache and Windows handles', () {
    final resources = processResources();
    expect(resources, containsPair('imageCacheCount', isA<int>()));
    expect(resources, contains('liveImages'));
    if (Platform.isWindows) {
      expect(resources['handles'], greaterThan(0));
      expect(resources, contains('gdiObjects'));
      expect(resources, contains('userObjects'));
    }
  });
}
