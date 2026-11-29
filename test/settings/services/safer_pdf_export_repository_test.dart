import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/safer_pdf_export_repository.dart';
import 'package:path/path.dart' as p;

import '../../helpers/memory_settings_cache.dart';

void main() {
  late Directory root;
  late Directory destination;
  late SettingsRepository settings;
  late SaferPdfExportRepository repository;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('safer-pdf-policy-');
    destination = await Directory(p.join(root.path, 'USB')).create();
    await Settings.init(cacheProvider: MemorySettingsCache());
    settings = SettingsRepository();
    repository = SaferPdfExportRepository();
  });

  tearDown(() async {
    await Settings.flush();
    await root.delete(recursive: true);
  });

  Future<SaferPdfExportAuthorization> authorize() async {
    await settings.updateProtectedModePassword('admin-password');
    await settings.updateProtectedModeEnabled(true);
    return repository.authorize('admin-password')!;
  }

  Future<SaferPdfExportFolder> approve() async {
    final authorization = await authorize();
    return repository.addFolder(destination.path, authorization);
  }

  Future<void> noStaging() async {
    final remaining = await destination
        .list()
        .where(
          (entry) => p.basename(entry.path).startsWith('.otzaria-save-'),
        )
        .toList();
    expect(remaining, isEmpty);
  }

  Future<String?> publish(
    SaferPdfExportFolder folder, {
    String title = 'ספר',
    bool Function()? isCancelled,
    Future<void> Function(String)? producer,
  }) => repository.publish(
    folder: folder,
    bookTitle: title,
    isCancelled: isCancelled,
    producer:
        producer ??
        (path) async {
          await File(path).writeAsString('%PDF-1.4\ncomplete');
        },
  );

  test(
    'default policy grants no destination and rejects missing passwords',
    () {
      expect(repository.folders, isEmpty);
      expect(repository.usesApprovedFolders, isFalse);
      expect(repository.authorize(''), isNull);
      expect(repository.authorize('admin-password'), isNull);
    },
  );

  test('incorrect password cannot grant an approval', () async {
    await authorize();
    expect(repository.authorize('incorrect'), isNull);
    expect(repository.folders, isEmpty);
    expect(await destination.list().toList(), isEmpty);
  });

  test('approval persists the canonical folder and a drive marker', () async {
    final folder = await approve();
    expect(folder.path, p.normalize(await destination.resolveSymbolicLinks()));
    expect(await File(folder.markerPath).exists(), isTrue);
    final reloaded = SaferPdfExportRepository();
    expect(reloaded.folders.single.toJson(), folder.toJson());
    expect(
      (await reloaded.availableFolders()).single.toJson(),
      folder.toJson(),
    );
    expect(reloaded.usesApprovedFolders, isTrue);
  });

  test(
    'password changes revoke folders and an existing admin session',
    () async {
      final authorization = await authorize();
      await repository.addFolder(destination.path, authorization);
      await settings.updateProtectedModePassword('replacement-password');
      expect(repository.folders, isEmpty);
      expect(
        Settings.getValue<String>(
          SettingsRepository.keyProtectedModePdfExportFolders,
        ),
        isNull,
      );
      await expectLater(
        repository.addFolder(destination.path, authorization),
        throwsA(isA<SaferPdfExportDenied>()),
      );
    },
  );

  test(
    'removing and setting the same password does not restore approval',
    () async {
      await approve();
      await settings.updateProtectedModeEnabled(false);
      await settings.clearProtectedModePassword();
      await settings.updateProtectedModePassword('admin-password');
      await settings.updateProtectedModeEnabled(true);
      expect(repository.folders, isEmpty);
    },
  );

  for (final raw in [
    'not json',
    '{}',
    '{"version":2,"folders":[]}',
    '{"version":1,"passwordHash":"foreign","folders":[]}',
  ]) {
    test('invalid policy fails closed: $raw', () async {
      await authorize();
      await Settings.setValue(
        SettingsRepository.keyProtectedModePdfExportFolders,
        raw,
      );
      expect(repository.folders, isEmpty);
      expect(repository.usesApprovedFolders, isFalse);
    });
  }

  test('one malformed approval invalidates the saved policy', () async {
    final folder = await approve();
    final raw = jsonDecode(
      Settings.getValue<String>(
        SettingsRepository.keyProtectedModePdfExportFolders,
      )!,
    ) as Map<String, dynamic>;
    raw['folders'] = [
      folder.toJson(),
      {
        ...folder.toJson(),
        'id': '../../outside',
      },
    ];
    await Settings.setValue(
      SettingsRepository.keyProtectedModePdfExportFolders,
      jsonEncode(raw),
    );
    expect(repository.folders, isEmpty);
  });

  test('relative folders are rejected before creating a marker', () async {
    final authorization = await authorize();
    await expectLater(
      repository.addFolder('relative', authorization),
      throwsA(isA<SaferPdfExportDenied>()),
    );
    expect(repository.folders, isEmpty);
    expect(await destination.list().toList(), isEmpty);
  });

  test('a replacement drive at the same path has no approval', () async {
    final folder = await approve();
    await destination.rename(p.join(root.path, 'disconnected'));
    await destination.create();
    expect(repository.folders, hasLength(1));
    expect(await repository.availableFolders(), isEmpty);
    await expectLater(publish(folder), throwsA(isA<SaferPdfExportDenied>()));
    expect(await destination.list().toList(), isEmpty);
  });

  test('a removed destination is not recreated by export', () async {
    final folder = await approve();
    await destination.delete(recursive: true);
    await expectLater(publish(folder), throwsA(isA<SaferPdfExportDenied>()));
    expect(await destination.exists(), isFalse);
  });

  test('a truncated approval marker is rejected', () async {
    final folder = await approve();
    await File(folder.markerPath).writeAsString('broken');
    expect(await repository.availableFolders(), isEmpty);
    await expectLater(publish(folder), throwsA(isA<SaferPdfExportDenied>()));
    await noStaging();
  });

  test('a symbolic marker does not stand in for the approved file', () async {
    final folder = await approve();
    final marker = File(folder.markerPath);
    final replacement = File(p.join(root.path, 'copied-marker'));
    await marker.rename(replacement.path);
    await Link(folder.markerPath).create(replacement.path);
    expect(await repository.availableFolders(), isEmpty);
    await expectLater(publish(folder), throwsA(isA<SaferPdfExportDenied>()));
  }, skip: Platform.isWindows);

  test('turning Safer Mode off leaves ordinary export in control', () async {
    final folder = await approve();
    await settings.updateProtectedModeEnabled(false);
    expect(repository.folders, hasLength(1));
    expect(repository.usesApprovedFolders, isFalse);
    await expectLater(publish(folder), throwsA(isA<SaferPdfExportDenied>()));
    await noStaging();
  });

  for (final name in [
    '../outside.pdf',
    'output.docx',
    'NUL.pdf',
    'x:stream.pdf',
  ]) {
    test('the publication guard rejects unsafe destination $name', () async {
      final folder = await approve();
      await expectLater(
        repository.validateDestination(folder, p.join(folder.path, name)),
        throwsA(isA<SaferPdfExportDenied>()),
      );
      await noStaging();
    });
  }

  test(
    'the title cannot escape the folder and existing PDF is preserved',
    () async {
      final folder = await approve();
      final firstPath = await publish(folder, title: '../../ניסיון:קובץ');
      final first = File(firstPath!);
      final original = await first.readAsString();
      final secondPath = await publish(folder, title: '../../ניסיון:קובץ');
      expect(p.dirname(firstPath), folder.path);
      expect(p.dirname(secondPath!), folder.path);
      expect(p.extension(firstPath), '.pdf');
      expect(secondPath, isNot(firstPath));
      expect(await first.readAsString(), original);
      expect(await File(secondPath).readAsString(), original);
      await noStaging();
    },
  );

  test('a file appearing during production is never overwritten', () async {
    final folder = await approve();
    final target = await repository.nextTarget(folder, 'ספר');
    await expectLater(
      publish(
        folder,
        producer: (path) async {
          await File(target.path).writeAsString('another writer');
          await File(path).writeAsString('new export');
        },
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(await File(target.path).readAsString(), 'another writer');
    await noStaging();
  });

  for (final change in ['revoke', 'disable', 'password', 'disconnect']) {
    test(
      '$change during production blocks publication and cleans staging',
      () async {
        final authorization = await authorize();
        final folder = await repository.addFolder(
          destination.path,
          authorization,
        );
        final original = File(p.join(folder.path, 'ספר.pdf'));
        await original.writeAsString('existing PDF');
        final entered = Completer<void>();
        final release = Completer<void>();
        final operation = publish(
          folder,
          producer: (path) async {
            await File(path).writeAsString('new PDF');
            entered.complete();
            await release.future;
          },
        );
        final result = expectLater(
          operation,
          throwsA(isA<SaferPdfExportDenied>()),
        );
        try {
          await entered.future;
          switch (change) {
            case 'revoke':
              await repository.removeFolder(folder.id, authorization);
            case 'disable':
              await settings.updateProtectedModeEnabled(false);
            case 'password':
              await settings.updateProtectedModePassword('new-password');
            case 'disconnect':
              await File(folder.markerPath).delete();
          }
          release.complete();
          await result;
          expect(await original.readAsString(), 'existing PDF');
          expect(
            await File(p.join(folder.path, 'ספר (1).pdf')).exists(),
            isFalse,
          );
          await noStaging();
        } finally {
          if (!release.isCompleted) release.complete();
          await operation.then<void>(
            (_) {},
            onError: (Object _, StackTrace _) {},
          );
        }
      },
    );
  }

  test('pre-cancelled export never calls its producer', () async {
    final folder = await approve();
    var called = false;
    expect(
      await publish(
        folder,
        isCancelled: () => true,
        producer: (_) async {
          called = true;
        },
      ),
      isNull,
    );
    expect(called, isFalse);
    await noStaging();
  });

  test(
    'cancellation while writing leaves no completed or staging file',
    () async {
      final folder = await approve();
      var cancelled = false;
      expect(
        await publish(
          folder,
          isCancelled: () => cancelled,
          producer: (path) async {
            await File(path).writeAsString('partial');
            cancelled = true;
          },
        ),
        isNull,
      );
      expect(await File(p.join(folder.path, 'ספר.pdf')).exists(), isFalse);
      await noStaging();
    },
  );

  test(
    'producer failure retains the original error and cleans staging',
    () async {
      final folder = await approve();
      final error = FileSystemException('output is not writable');
      await expectLater(
        publish(
          folder,
          producer: (_) async {
            throw error;
          },
        ),
        throwsA(same(error)),
      );
      await noStaging();
    },
  );

  test('reapproval replaces the old capability for the same path', () async {
    final authorization = await authorize();
    final old = await repository.addFolder(destination.path, authorization);
    final current = await repository.addFolder(destination.path, authorization);
    expect(repository.folders, hasLength(1));
    expect(current.id, isNot(old.id));
    await expectLater(publish(old), throwsA(isA<SaferPdfExportDenied>()));
    expect(await publish(current), isNotNull);
  });
}
