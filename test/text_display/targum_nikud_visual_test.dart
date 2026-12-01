import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/text_display/view/text_display_bar_button.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';

import '../support/golden_fonts.dart';
import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_settings_bloc.dart';

const _before = bool.fromEnvironment('ISSUE6112_BEFORE');
const _imageDirectory = String.fromEnvironment('ISSUE6112_SCREENSHOT_DIR');
const _boundary = ValueKey('targum-display-panel');

class _Repository extends TextBookRepository {
  _Repository() : super(fileSystem: FileSystemData.instance);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await loadGoldenFonts();
  });

  for (final scenario in const [
    (
      name: 'light',
      dark: false,
      white: false,
      width: 400.0,
      scale: 1.0,
      english: false,
    ),
    (
      name: 'dark',
      dark: true,
      white: false,
      width: 400.0,
      scale: 1.0,
      english: false,
    ),
    (
      name: 'white',
      dark: false,
      white: true,
      width: 400.0,
      scale: 1.0,
      english: false,
    ),
    (
      name: 'mobile-rtl',
      dark: false,
      white: false,
      width: 360.0,
      scale: 1.3,
      english: false,
    ),
    (
      name: 'mobile-en',
      dark: false,
      white: false,
      width: 360.0,
      scale: 1.3,
      english: true,
    ),
  ]) {
    testWidgets('ניקוד תרגום: ${scenario.name}', (tester) async {
      tester.view.physicalSize = Size(scenario.width, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final book = TextBook(title: 'בראשית');
      final bloc = TextBookBloc(
        repository: _Repository(),
        initialState: TextBookInitial.named(book, 0, true, const []),
      );
      final settings = StubSettingsBloc(SettingsState.initial());
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await bloc.close();
        await settings.close();
      });
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      bloc.emit(
        TextBookLoaded(
          book: book,
          content: const ['בְּרֵאשִׁית'],
          fontSize: 20,
          showLeftPane: false,
          showSplitView: false,
          showPageShapeView: true,
          activeCommentators: const [],
          commentatorGroups: const [],
          availableCommentators: const [],
          links: const [],
          linksByLine: const {},
          tableOfContents: const [],
          visibleIndices: const [0],
          searchText: '',
          displayOverrides: TextDisplayLayer.fromJson({
            'body.regular.display': {'nikud': 'show'},
            'commentary.pageShape.display': {'nikud': 'hide'},
          }),
        ),
      );
      final brightness = scenario.dark ? Brightness.dark : Brightness.light;
      final scheme = AppThemeData.createColorScheme(
        scenario.white ? AppSeedColors.white : AppSeedColors.defaultLight,
        brightness,
      );
      final theme = scenario.dark
          ? AppThemeData.dark(scheme, compactMenuMode: false)
          : AppThemeData.light(
              scheme,
              compactMenuMode: false,
              variant: scenario.white
                  ? AppThemeVariant.white
                  : AppThemeVariant.standard,
            );
      final language = scenario.english
          ? SettingsLanguage.english
          : SettingsLanguage.hebrew;
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<SettingsBloc>.value(value: settings),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scenario.scale),
              ),
              child: SettingsTextScope(
                language: language,
                child: Directionality(
                  textDirection: language.textDirection,
                  child: child!,
                ),
              ),
            ),
            home: const RepaintBoundary(
              key: _boundary,
              child: Scaffold(
                body: SafeArea(
                  child: SingleChildScrollView(
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Material(
                        child: TextBookDisplayPanel(
                          targets: [TextTarget.body, TextTarget.commentary],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('מפרשים'));
      await tester.pumpAndSettle();
      final label = scenario.english ? 'Nekudos in Targum' : 'ניקוד בתרגום';
      if (_before) {
        expect(find.text(label), findsNothing);
      } else {
        expect(find.text(label), findsOneWidget);
        final row = find
            .ancestor(of: find.text(label), matching: find.byType(Row))
            .first;
        final control = find.descendant(of: row, matching: find.byType(Switch));
        expect(tester.widget<Switch>(control).value, isFalse);
        await tester.ensureVisible(control);
        await tester.tap(control);
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(control).value, isTrue);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text(label),
            matching: find.byWidgetPredicate((widget) => widget is RichText),
          ),
        );
        final word = scenario.english ? 'Targum' : 'בתרגום';
        final start = label.indexOf(word);
        expect(
          paragraph
              .getBoxesForSelection(
                TextSelection(
                  baseOffset: start,
                  extentOffset: start + word.length,
                ),
              )
              .length,
          1,
          reason: 'המילה אינה נשברת לאותיות בשורות שונות גם בטקסט מוגדל',
        );
        final followLabel = scenario.english
            ? 'Follow Commentaries'
            : 'כמו המפרשים';
        final followParagraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text(followLabel),
            matching: find.byWidgetPredicate((widget) => widget is RichText),
          ),
        );
        expect(
          followParagraph
              .getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: followLabel.length),
              )
              .length,
          1,
          reason: 'תווית הירושה גלויה בשלמותה בתוך התג גם באנגלית מוגדלת',
        );
        expect(
          (bloc.state as TextBookLoaded).displayOverrides
              .toJson()['targum.pageShape.display'],
          {'nikud': 'show'},
        );
      }
      expect(tester.takeException(), isNull);
      if (_imageDirectory.isNotEmpty) {
        await tester.runAsync(() async {
          final render = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(_boundary),
          );
          final image = await render.toImage(pixelRatio: 1);
          try {
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            final directory = Directory(_imageDirectory);
            await directory.create(recursive: true);
            await File(
              '${directory.path}/${_before ? 'before' : 'after'}-${scenario.name}.png',
            ).writeAsBytes(bytes.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }

      if (!_before && scenario.name == 'light') {
        final chip = find.text('כמו המפרשים');
        await tester.ensureVisible(chip);
        Focus.of(tester.element(chip)).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          (bloc.state as TextBookLoaded).displayOverrides.toJson().containsKey(
            'targum.pageShape.display',
          ),
          isFalse,
          reason: 'Enter מחזיר לירושה',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(
          (bloc.state as TextBookLoaded).displayOverrides
              .toJson()['targum.pageShape.display'],
          {'nikud': 'hide'},
          reason: 'Space מקבע את הערך המורש כבחירה מפורשת',
        );
      }
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(goldenPlatform));
  }
}
