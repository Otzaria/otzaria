import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:irondash_message_channel/irondash_message_channel.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_actions.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:super_native_extensions/src/native/context.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../helpers/memory_settings_cache.dart';
import 'talmud_daf_test_support.dart';

void main() {
  final mock = MockMessageChannelContext();
  setContextOverride(mock);
  final nativeMessages = <String>[];
  Object? providerArgs;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    nativeMessages.clear();
    providerArgs = null;
    mock.registerMockMethodCallHandler('DataProviderManager', (call) {
      nativeMessages.add(call.method);
      if (call.method == 'registerDataProvider') {
        providerArgs = call.arguments;
        return 1;
      }
      return null;
    });
    mock.registerMockMethodCallHandler('DragManager', (call) {
      nativeMessages.add(call.method);
      if (call.method == 'needsCombinedDragImage') return false;
      if (call.method == 'startDrag') return 1;
      return null;
    });
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Widget app(
    DafReaderCommands commands,
    Future<String> Function(DafSelectionController) copyText,
  ) => MaterialApp(
    theme: AppThemeData.light(
      AppThemeData.createColorScheme(
        AppSeedColors.defaultLight,
        Brightness.light,
      ),
      compactMenuMode: false,
    ).copyWith(platform: TargetPlatform.windows),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: TalmudDafView.withBloc(
          commands: commands,
          copyText: copyText,
          createBloc: () => TalmudDafBloc(
            tract: 'ברכות',
            initialStem: 'ב-ב',
            openSource: () async => _DragDafSource(),
            loadFonts: () async => fakeFonts,
          ),
        ),
      ),
    ),
  );

  for (final layout in [DafBookLayout.single, DafBookLayout.pairs]) {
    testWidgets('selected text starts native drag in ${layout.name}', (
      t,
    ) async {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.irondash.engine_context'),
        (_) async => 1,
      );
      final commands = DafReaderCommands();
      addTearDown(commands.dispose);
      final copied = <String>[];
      Completer<String>? pendingCopy;
      await t.pumpWidget(
        app(commands, (selection) async {
          final text = await selection.selectedText();
          copied.add(text);
          return pendingCopy?.future ?? Future.value(text);
        }),
      );
      await settle(t);
      commands.setLayout(layout);
      await settle(t);
      final pager = t.state<TalmudDafPagerState>(find.byType(TalmudDafPager));
      final view = find.byWidgetPredicate(
        (widget) => widget is DafPageView && widget.page.page.page == 'ב-ב',
      );
      final page = t.widget<DafPageView>(view).page;
      final box = t.renderObject<RenderDafPage>(view);
      Offset point(int offset, {double heightFraction = .5}) {
        final r = page.boxesForRange(0, offset, offset + 1).first;
        final point = Offset(r.center.dx, r.top + r.height * heightFraction);
        return box.localToGlobal(page.fromPage(point, box.size));
      }

      Future<String> select() async {
        final pointer = await t.startGesture(
          point(0),
          kind: PointerDeviceKind.mouse,
        );
        await t.pump();
        await pointer.moveTo(point(24));
        await t.pump();
        await pointer.up();
        await settle(t);
        final selected = await pager.selection.selectedText();
        expect(selected, isNotEmpty);
        return selected;
      }

      final selected = await select();
      // סרגל ההעתקה מתחיל בגובה השחרור ומשאיר את ראש השורה גלוי.
      final inside = point(10, heightFraction: .2);
      Future<TestGesture> press() => t.startGesture(
        inside,
        kind: PointerDeviceKind.mouse,
      );

      final click = await press();
      expect(await pager.selection.selectedText(), selected);
      await click.up();
      await settle(t);
      expect(pager.selection.hasSelection, isFalse);
      expect(copied, isEmpty);

      expect(await select(), selected);
      pendingCopy = Completer<String>();
      final reversed = await press();
      await t.pump();
      await reversed.moveBy(const Offset(60, 0));
      await t.pump();
      await reversed.moveTo(inside);
      await reversed.up();
      await settle(t);
      expect(await pager.selection.selectedText(), selected);
      expect(copied, [selected]);
      pendingCopy.complete(selected);
      pendingCopy = null;
      await t.pump();
      expect(nativeMessages, isEmpty);

      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      final modified = await press();
      await modified.moveBy(const Offset(0, 60));
      await modified.cancel();
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(t);
      expect(copied, [selected]);

      final dragged = await press();
      await t.pump();
      await dragged.moveBy(const Offset(0, 60));
      await t.pump();
      await t.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await t.pump();
      expect(nativeMessages, contains('startDrag'));
      final representations =
          (providerArgs as Map)['representations'] as Iterable;
      final data = {
        for (final representation in representations)
          (representation as Map)['format']: representation['data'],
      };
      expect(data['NativeShell_CF_13'], selected);
      expect(utf8.decode(data['HTML Format'] as List<int>), contains(selected));
      expect(copied, [selected, selected]);
      expect(await pager.selection.selectedText(), selected);
      expect(pager.cache.current, 1);
      await dragged.up();
      await t.pumpWidget(const SizedBox());
      await settle(t);
    });
  }
}

class _DragDafSource extends FakeDafSource {
  _DragDafSource()
    : super({
        'ברכות': ['ב-א', 'ב-ב', 'ג-א'],
      });

  @override
  Future<DafPage> load(DafPageRef ref) async {
    final json = pageJson(ref.tract, ref.page);
    final element = (json['els'] as List<Map<String, Object?>>).single;
    element['runs'] = [
      ['אבגדהוזחטיכלמנסעפצקרשת אבגדהוזחט', <String>[]],
    ];
    return DafPage.fromJson(json);
  }
}
