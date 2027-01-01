import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/core/foreground_work.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/empty_library/bloc/empty_library_bloc.dart';
import 'package:otzaria/empty_library/bloc/empty_library_state.dart';
import 'package:otzaria/settings/dialogs/library_setup_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:path/path.dart' as p;

import '../../support/golden_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';

const _baseline = bool.fromEnvironment('ISSUE4941_BASELINE');
const _screenshots = String.fromEnvironment('ISSUE4941_SCREENSHOTS');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);

  for (final scenario in [
    (
      name: 'desktop-light',
      size: const Size(1100, 900),
      brightness: Brightness.light,
      seed: AppSeedColors.defaultLight,
    ),
    (
      name: 'mobile-dark',
      size: const Size(360, 900),
      brightness: Brightness.dark,
      seed: AppSeedColors.defaultDark,
    ),
    (
      name: 'mobile-white',
      size: const Size(360, 900),
      brightness: Brightness.light,
      seed: AppSeedColors.white,
    ),
  ]) {
    testWidgets(
      'metadata failure keeps retry and folder options: ${scenario.name}',
      (tester) async {
        debugDefaultTargetPlatformOverride = goldenPlatform;
        tester.view.physicalSize = scenario.size;
        tester.view.devicePixelRatio = 1;
        final boundaryKey = GlobalKey();
        // תיקייה פרטית לכל הרצה: גם הספרייה וגם נעילת הרכישה של
        // EmptyLibraryBloc (שבלי override יושבת ב-temp המשותף לכל התהליכים).
        // תהליך בדיקות אחר שמייבא או מוריד באותו רגע היה מכשיל את הניסיון.
        late Directory scratch;
        late Directory root;
        late EmptyLibraryBloc bloc;
        late Completer<http.Response> retryResponse;
        var requests = 0;
        final transportError = http.ClientException(
          "SocketException: Failed host lookup: 'api.github.com' "
          '(OS Error: No such host is known, errno = 11001)',
          Uri.parse(
            'https://api.github.com/repos/Otzaria/SeforimLibrary/releases/latest',
          ),
        );

        Future<void> pumpUntil(bool Function() ready) async {
          for (var i = 0; i < 100 && !ready(); i++) {
            await tester.runAsync(
              () => Future<void>.delayed(
                const Duration(milliseconds: 10),
              ),
            );
            await tester.pump(const Duration(milliseconds: 10));
          }
          expect(ready(), isTrue);
        }

        try {
          await tester.runAsync(() async {
            scratch = await Directory.systemTemp.createTemp('otzaria-4941-');
            root = Directory(p.join(scratch.path, 'library'));
            await root.create();
            EmptyLibraryBloc.tempRootOverride = p.join(scratch.path, 'tmp');
            await Settings.init(cacheProvider: MemoryCacheProvider());
            retryResponse = Completer<http.Response>();
            bloc = EmptyLibraryBloc(
              defaultLibraryPathOverride: root.path,
              downloadSpaceChecker: (_) async => null,
              foregroundWork: ForegroundWork(isAndroid: false),
              logError: (_, _, _) {},
              httpClient: MockClient((request) async {
                expect(request.url.host, 'api.github.com');
                if (++requests == 1) throw transportError;
                return retryResponse.future;
              }),
            );
          });
          debugCreateLibrarySetupBloc = () => bloc;
          final scheme = AppThemeData.createColorScheme(
            scenario.seed,
            scenario.brightness,
          );
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundaryKey,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                locale: const Locale('he'),
                supportedLocales: const [Locale('he')],
                localizationsDelegates: const [
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                theme: AppThemeData.light(
                  scheme,
                  compactMenuMode: false,
                  variant: AppThemeVariant.ofSeed(scenario.seed),
                ),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(1.3),
                  ),
                  child: child!,
                ),
                home: Scaffold(
                  body: Builder(
                    builder: (context) => TextButton(
                      onPressed: () => showLibrarySetupDialog(
                        context: context,
                        defaultTargetPath: root.path,
                      ),
                      child: const Text('פתח'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('פתח'));
          await tester.pumpAndSettle();
          await pumpUntil(() => bloc.state.downloadDisabledReason == null);
          final download = find.text('הורדת הספרייה');
          await tester.ensureVisible(download);
          await tester.tap(download);
          await tester.pumpAndSettle();
          await tester.tap(find.text('אישור'));
          await pumpUntil(() => bloc.state is EmptyLibraryError);
          await tester.pumpAndSettle();

          final message = _baseline
              ? 'שגיאה בהורדה: $transportError'
              : LibraryMessages.invalidLibraryReleaseResponse;
          final warning = find.text(message);
          expect(warning, findsOneWidget);
          await tester.ensureVisible(warning);
          await tester.pumpAndSettle();
          expect(warning.hitTestable(), findsOneWidget);
          expect(find.text('בחירת תיקייה מהמחשב'), findsOneWidget);
          final confirm = find.byWidgetPredicate(
            (widget) => widget is ActionButton && widget.text == 'אישור',
          );
          expect(tester.widget<ActionButton>(confirm).onPressed, isNotNull);
          expect(tester.takeException(), isNull);

          if (_screenshots.isNotEmpty) {
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              try {
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                final file = File(p.join(_screenshots, '${scenario.name}.png'));
                await file.parent.create(recursive: true);
                await file.writeAsBytes(bytes!.buffer.asUint8List());
              } finally {
                image.dispose();
              }
            });
          }

          // Retry follows the dialog's existing action. While the next response
          // is pending, the previous error must disappear and the bloc be loading.
          await tester.tap(confirm);
          await pumpUntil(() => requests == 2);
          expect(bloc.state.isLoading, isTrue);
          expect(find.text(message), findsNothing);
          retryResponse.complete(http.Response('denied', 403));
          await pumpUntil(() => bloc.state is EmptyLibraryError);
          await tester.pumpAndSettle();
          expect(
            bloc.state.errorMessage,
            _baseline ? contains('403') : LibraryMessages.libraryDownloadFailed,
          );
          expect(tester.takeException(), isNull);
        } finally {
          if (!retryResponse.isCompleted) {
            retryResponse.complete(http.Response('denied', 403));
          }
          // Close in the same real async zone used to create the bloc, before
          // the dialog's provider starts disposal in the widget-test zone.
          await tester.runAsync(() async {
            await bloc.close();
          });
          expect(bloc.isClosed, isTrue);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await tester.runAsync(() async {
            if (await scratch.exists()) await scratch.delete(recursive: true);
          });
          EmptyLibraryBloc.tempRootOverride = null;
          debugCreateLibrarySetupBloc = null;
          debugDefaultTargetPlatformOverride = null;
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        }
      },
    );
  }
}
