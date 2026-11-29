import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/dialog_owner.dart';
import 'package:otzaria/settings/bloc/safer_pdf_export_folders_bloc.dart';
import 'package:otzaria/settings/dialogs/safer_mode_password_dialog.dart';
import 'package:otzaria/settings/dialogs/safer_pdf_export_folders_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/services/safer_pdf_export_repository.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:windows_file_picker/windows_file_picker.dart';

import '../../helpers/memory_settings_cache.dart';

Future<void> _waitFor(WidgetTester tester, bool Function() done) async {
  for (var attempt = 0; attempt < 400 && !done(); attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'The folder operation did not settle.');
}

Finder _action(String text) => find.widgetWithText(ActionButton, text);

bool _folderOperationFinished(WidgetTester tester) {
  // הטקסט מוחלף במחוון בזמן הפעולה; מצב ה־Bloc כולל גם כתיבה שטרם
  // קיבלה פריים, ולכן בודקים אותו לצד הכפתור המוצג.
  final button = find.byWidgetPredicate(
    (widget) => widget is ActionButton && widget.text == 'אשר תיקייה',
  );
  final state = tester.element(button).read<SaferPdfExportFoldersBloc>().state;
  return !state.busy && tester.widget<ActionButton>(button).onPressed != null;
}

class _RecordingFolderPicker extends FilePickerPlatform {
  String? selectedPath;
  int calls = 0;
  String? title;
  WindowsOptions? windowsOptions;
  LinuxOptions? linuxOptions;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    calls++;
    title = dialogTitle;
    this.windowsOptions = windowsOptions;
    this.linuxOptions = linuxOptions;
    return selectedPath;
  }
}

void main() {
  late Directory root;
  late Directory folder;
  late SaferPdfExportRepository repository;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    await SettingsRepository().updateProtectedModePassword('admin-password');
    await SettingsRepository().updateProtectedModeEnabled(false);
    root = await Directory.systemTemp.createTemp('safer-pdf-dialog-');
    folder = await Directory('${root.path}/approved').create();
    repository = SaferPdfExportRepository();
  });

  tearDown(() async {
    UiSnack.hide();
    await Settings.flush();
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<void> mount(
    WidgetTester tester, {
    required Future<void> Function(BuildContext) onOpen,
    double width = 1440,
    double scale = 1,
    String appearance = 'light',
    SettingsLanguage language = SettingsLanguage.hebrew,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 800);
    addTearDown(tester.view.reset);
    addTearDown(() async {
      UiSnack.hide();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
    final brightness = appearance == 'dark'
        ? Brightness.dark
        : Brightness.light;
    final seed = appearance == 'white'
        ? AppSeedColors.white
        : AppSeedColors.defaultLight;
    final colors = AppThemeData.createColorScheme(seed, brightness);
    final variant = AppThemeVariant.ofSeed(seed);
    final theme = brightness == Brightness.dark
        ? AppThemeData.dark(
            colors,
            compactMenuMode: false,
            variant: variant,
          )
        : AppThemeData.light(
            colors,
            compactMenuMode: false,
            variant: variant,
          );
    await tester.pumpWidget(
      SettingsTextScope(
        language: language,
        child: MaterialApp(
          navigatorKey: navigatorKey,
          theme: theme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
            ),
            child: Directionality(
              textDirection: language.textDirection,
              child: child!,
            ),
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ActionButton.neutral(
                  text: 'open',
                  onPressed: () => unawaited(onOpen(context)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(_action('open'));
    await tester.pumpAndSettle();
  }

  Future<void> openAuthorized(
    WidgetTester tester, {
    required Future<String?> Function()? pick,
    double width = 1440,
    double scale = 1,
    String appearance = 'light',
    SettingsLanguage language = SettingsLanguage.hebrew,
  }) => mount(
    tester,
    width: width,
    scale: scale,
    appearance: appearance,
    language: language,
    onOpen: (context) => showDialog<void>(
      context: context,
      builder: settingsDialogBuilder(
        context,
        (_) => SaferPdfExportFoldersDialog(
          repository: repository,
          authorization: repository.authorize('admin-password')!,
          pickFolder: pick,
        ),
      ),
    ),
  );

  testWidgets(
    'changing destinations requires the password even when mode is off',
    (
      tester,
    ) async {
      try {
        await mount(tester, onOpen: showSaferPdfExportFoldersDialog);
        expect(find.byType(SaferModePasswordDialog), findsOneWidget);
        expect(find.byType(SaferPdfExportFoldersDialog), findsNothing);
        await tester.enterText(find.byType(EditableText), 'wrong');
        await tester.tap(_action('אישור'));
        await tester.pumpAndSettle();
        expect(find.byType(SaferModePasswordDialog), findsOneWidget);
        expect(find.byType(SaferPdfExportFoldersDialog), findsNothing);
        expect(repository.folders, isEmpty);
        UiSnack.hide();

        await tester.enterText(find.byType(EditableText), 'admin-password');
        await tester.tap(_action('אישור'));
        await tester.pumpAndSettle();
        expect(find.byType(SaferModePasswordDialog), findsNothing);
        expect(find.byType(SaferPdfExportFoldersDialog), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(SaferPdfExportFoldersDialog), findsNothing);
        expect(repository.folders, isEmpty);
      } finally {
        UiSnack.hide();
      }
    },
  );

  testWidgets(
    'cancelling password verification never opens folder management',
    (
      tester,
    ) async {
      await mount(tester, onOpen: showSaferPdfExportFoldersDialog);
      await tester.tap(_action('ביטול'));
      await tester.pumpAndSettle();
      expect(find.byType(SaferModePasswordDialog), findsNothing);
      expect(find.byType(SaferPdfExportFoldersDialog), findsNothing);
      expect(repository.folders, isEmpty);
    },
  );

  testWidgets(
    'approve and revoke operate on the visible folder and its marker',
    (
      tester,
    ) async {
      var picks = 0;
      await openAuthorized(
        tester,
        pick: () async {
          picks++;
          return folder.path;
        },
      );
      await tester.tap(_action('אשר תיקייה'));
      // המטמון מתעדכן לפני שהכתיבה והפעולה ב־Bloc מסתיימות.
      await _waitFor(
        tester,
        () =>
            repository.folders.length == 1 && _folderOperationFinished(tester),
      );
      await tester.pumpAndSettle();
      final approved = repository.folders.single;
      expect(picks, 1);
      expect(find.text(approved.path), findsOneWidget);
      expect(File(approved.markerPath).existsSync(), isTrue);
      await tester.tap(_action('בטל אישור'));
      await _waitFor(
        tester,
        () =>
            repository.folders.isEmpty &&
            !File(approved.markerPath).existsSync() &&
            _folderOperationFinished(tester),
      );
      await tester.pumpAndSettle();
      expect(find.text(approved.path), findsNothing);
      expect(
        find.text(
          'לא אושרו תיקיות. הייצוא הרגיל נשאר מוגן בסיסמה.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('default picker uses the owner and preserves approve/cancel', (
    tester,
  ) async {
    final picker = _RecordingFolderPicker()..selectedPath = folder.path;
    final previousPicker = FilePickerPlatform.instance;
    final previousOwner = DialogOwner.hwnd();
    Object? nativeArguments;
    const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    FilePickerPlatform.instance = picker;
    DialogOwner.mainWindowHwnd = 6347;
    if (Platform.isMacOS) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'dir');
        nativeArguments = call.arguments;
        return picker.getDirectoryPath();
      });
    }
    addTearDown(() {
      FilePickerPlatform.instance = previousPicker;
      DialogOwner.mainWindowHwnd = previousOwner;
      if (Platform.isMacOS) messenger.setMockMethodCallHandler(channel, null);
    });

    await openAuthorized(tester, pick: null);
    await tester.tap(_action('אשר תיקייה'));
    await _waitFor(
      tester,
      () => repository.folders.length == 1 && _folderOperationFinished(tester),
    );
    await tester.pumpAndSettle();
    final approved = repository.folders.single;
    expect(picker.calls, 1);
    expect(approved.path, folder.resolveSymbolicLinksSync());
    expect(File(approved.markerPath).existsSync(), isTrue);
    if (Platform.isMacOS) {
      expect((nativeArguments as Map)['viewId'], tester.view.viewId);
    } else {
      expect(picker.title, 'אישור תיקייה לייצוא PDF');
      final windows = picker.windowsOptions! as FilePickerWindowsOptions;
      expect(windows.lockParentWindow, isTrue);
      expect(windows.parentWindowHandle, 6347);
      expect(picker.linuxOptions!.lockParentWindow, isTrue);
    }

    await tester.tap(_action('בטל אישור'));
    await _waitFor(
      tester,
      () => repository.folders.isEmpty && _folderOperationFinished(tester),
    );
    await tester.pumpAndSettle();
    picker.selectedPath = null;
    await tester.tap(_action('אשר תיקייה'));
    await tester.pumpAndSettle();
    expect(picker.calls, 2);
    expect(repository.folders, isEmpty);
    expect(File(approved.markerPath).existsSync(), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'pending picker prevents duplicate actions and Escape dismissal',
    (
      tester,
    ) async {
      final pending = Completer<String?>();
      var picks = 0;
      await openAuthorized(
        tester,
        pick: () {
          picks++;
          return pending.future;
        },
      );
      try {
        await tester.tap(_action('אשר תיקייה'));
        await tester.tap(_action('אשר תיקייה'));
        await tester.pump();
        expect(picks, 1);
        expect(tester.widget<ActionButton>(_action('סגור')).onPressed, isNull);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.byType(SaferPdfExportFoldersDialog), findsOneWidget);
        pending.complete(null);
        await _waitFor(
          tester,
          () => tester.widget<ActionButton>(_action('סגור')).onPressed != null,
        );
        expect(repository.folders, isEmpty);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(SaferPdfExportFoldersDialog), findsNothing);
      } finally {
        if (!pending.isCompleted) pending.complete(null);
        await tester.pump();
      }
    },
  );

  testWidgets(
    'late picker completion after the owner is removed grants nothing',
    (
      tester,
    ) async {
      final pending = Completer<String?>();
      await openAuthorized(tester, pick: () => pending.future);
      try {
        await tester.tap(_action('אשר תיקייה'));
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        pending.complete(folder.path);
        await tester.pump();
        await tester.pump();
        expect(repository.folders, isEmpty);
        expect(folder.listSync(), isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        if (!pending.isCompleted) pending.complete(null);
        await tester.pump();
      }
    },
  );

  testWidgets('password changes invalidate the open management session', (
    tester,
  ) async {
    final pending = Completer<String?>();
    await openAuthorized(tester, pick: () => pending.future);
    try {
      await tester.tap(_action('אשר תיקייה'));
      await tester.pump();
      await SettingsRepository().updateProtectedModePassword(
        'changed-password',
      );
      pending.complete(folder.path);
      await _waitFor(
        tester,
        () => find
            .text(
              SettingsMessages.saferPdfFoldersFailed,
            )
            .evaluate()
            .isNotEmpty,
      );
      expect(repository.folders, isEmpty);
      expect(folder.listSync(), isEmpty);
      expect(find.text(folder.path), findsNothing);
    } finally {
      try {
        if (!pending.isCompleted) pending.complete(null);
        await tester.pump();
      } finally {
        UiSnack.hide();
      }
    }
  });

  testWidgets(
    'picker errors show a translated message without the raw exception',
    (
      tester,
    ) async {
      try {
        await openAuthorized(
          tester,
          language: SettingsLanguage.english,
          pick: () =>
              Future<String?>.error(StateError('private picker detail')),
        );
        await tester.tap(_action('Approve folder'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            resolveSettingsText(
              SettingsMessages.saferPdfFoldersFailed,
              language: SettingsLanguage.english,
            ),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('private picker detail'), findsNothing);
        expect(repository.folders, isEmpty);
        expect(
          tester.widget<ActionButton>(_action('Close')).onPressed,
          isNotNull,
        );
      } finally {
        UiSnack.hide();
      }
    },
  );

  testWidgets(
    'Enter on the focused approve action performs one folder operation',
    (
      tester,
    ) async {
      var picks = 0;
      await openAuthorized(
        tester,
        pick: () async {
          picks++;
          return null;
        },
      );
      Focus.of(tester.element(find.text('אשר תיקייה'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(picks, 1);
      expect(repository.folders, isEmpty);
      expect(find.byType(SaferPdfExportFoldersDialog), findsOneWidget);
    },
  );

  for (final width in [360.0, 1440.0]) {
    for (final scale in [1.0, 1.3]) {
      for (final appearance in ['light', 'dark', 'white']) {
        testWidgets(
          'folder management fits $width / $scale / $appearance in RTL',
          (tester) async {
            final longFolder = Directory(
              '${root.path}/long-folder-name-with-spaces-שם-תיקייה-ארוך-לבדיקה',
            )..createSync();
            final approved = (await tester.runAsync(
              () => repository.addFolder(
                longFolder.path,
                repository.authorize('admin-password')!,
              ),
            ))!;
            await openAuthorized(
              tester,
              pick: () async => null,
              width: width,
              scale: scale,
              appearance: appearance,
            );
            final frame = find.byType(AppDialogFrame);
            expect(frame, findsOneWidget);
            expect(Directionality.of(tester.element(frame)), TextDirection.rtl);
            final viewport = Offset.zero & Size(width, 800);
            for (final action in [_action('סגור'), _action('אשר תיקייה')]) {
              final rect = tester.getRect(action);
              expect(viewport.contains(rect.topLeft), isTrue);
              expect(viewport.contains(rect.bottomRight), isTrue);
            }
            final path = tester.widget<Text>(find.text(approved.path));
            expect(path.textDirection, TextDirection.ltr);
            expect(path.maxLines, 2);
            expect(path.overflow, TextOverflow.ellipsis);
            expect(tester.takeException(), isNull);
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pumpAndSettle();
            expect(find.byType(SaferPdfExportFoldersDialog), findsNothing);
            expect(repository.folders.single.id, approved.id);
          },
        );
      }
    }
  }
}
