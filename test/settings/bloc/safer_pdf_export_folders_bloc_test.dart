import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/bloc/safer_pdf_export_folders_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/safer_pdf_export_repository.dart';

import '../../helpers/memory_settings_cache.dart';

class _NotifyingCache extends MemorySettingsCache {
  final notifications = StreamController<String>.broadcast(sync: true);

  @override
  Stream<String> get changes => notifications.stream;

  @override
  Future<void> setObject<T>(String key, T? value) async {
    await super.setObject<T>(key, value);
    notifications.add(key);
  }

  @override
  Future<void> remove(String key) async {
    await super.remove(key);
    notifications.add(key);
  }
}

class _GatedRepository extends SaferPdfExportRepository {
  final entered = Completer<void>();
  final release = Completer<void>();
  final finished = Completer<void>();
  int additions = 0;

  @override
  Future<SaferPdfExportFolder> addFolder(
    String path,
    SaferPdfExportAuthorization authorization,
  ) async {
    additions++;
    if (!entered.isCompleted) entered.complete();
    await release.future;
    try {
      return await super.addFolder(path, authorization);
    } finally {
      if (!finished.isCompleted) finished.complete();
    }
  }
}

void main() {
  late Directory root;
  late _NotifyingCache cache;

  setUp(() async {
    cache = _NotifyingCache();
    await Settings.init(cacheProvider: cache);
    await SettingsRepository().updateProtectedModePassword('admin-password');
    root = await Directory.systemTemp.createTemp('safer-pdf-bloc-');
  });

  tearDown(() async {
    await Settings.flush();
    await cache.notifications.close();
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('concurrent changes cannot pass a busy approval', () async {
    final repository = _GatedRepository();
    final authorization = repository.authorize('admin-password')!;
    final bloc = SaferPdfExportFoldersBloc(
      repository: repository,
      authorization: authorization,
    );
    try {
      final completed = bloc.stream.firstWhere(
        (state) => !state.busy && state.folders.isNotEmpty,
      );
      bloc.add(AddSaferPdfExportFolder(root.path));
      await repository.entered.future;
      expect(bloc.state.busy, isTrue);
      bloc.add(AddSaferPdfExportFolder(root.path));
      bloc.add(const RemoveSaferPdfExportFolder('not-approved'));
      await pumpEventQueue();
      expect(repository.additions, 1);
      repository.release.complete();
      final state = await completed;
      expect(state.failed, isFalse);
      expect(state.folders, hasLength(1));
      expect(repository.folders, hasLength(1));
      expect(root.listSync(), hasLength(1));
    } finally {
      if (!repository.release.isCompleted) repository.release.complete();
      await bloc.close();
      if (repository.entered.isCompleted) await repository.finished.future;
    }
  });

  test('external policy removal refreshes the open manager', () async {
    final repository = SaferPdfExportRepository();
    final authorization = repository.authorize('admin-password')!;
    await repository.addFolder(root.path, authorization);
    final bloc = SaferPdfExportFoldersBloc(
      repository: repository,
      authorization: authorization,
    );
    try {
      expect(bloc.state.folders, hasLength(1));
      final refreshed = bloc.stream.firstWhere(
        (state) => state.folders.isEmpty,
      );
      await Settings.setValue<String?>(
        SettingsRepository.keyProtectedModePdfExportFolders,
        null,
      );
      final state = await refreshed;
      expect(state.busy, isFalse);
      expect(repository.folders, isEmpty);
    } finally {
      await bloc.close();
    }
  });

  test('a changed password rejects an already queued approval', () async {
    final repository = _GatedRepository();
    final bloc = SaferPdfExportFoldersBloc(
      repository: repository,
      authorization: repository.authorize('admin-password')!,
    );
    try {
      final failed = bloc.stream.firstWhere((state) => state.failed);
      bloc.add(AddSaferPdfExportFolder(root.path));
      await repository.entered.future;
      await SettingsRepository().updateProtectedModePassword('new-password');
      repository.release.complete();
      final state = await failed;
      expect(state.busy, isFalse);
      expect(state.folders, isEmpty);
      expect(root.listSync(), isEmpty);
    } finally {
      if (!repository.release.isCompleted) repository.release.complete();
      await bloc.close();
      if (repository.entered.isCompleted) await repository.finished.future;
    }
  });

  test('closing during an approval safely finishes the operation', () async {
    final repository = _GatedRepository();
    final bloc = SaferPdfExportFoldersBloc(
      repository: repository,
      authorization: repository.authorize('admin-password')!,
    );
    Future<void>? closing;
    try {
      bloc.add(AddSaferPdfExportFolder(root.path));
      await repository.entered.future;
      closing = bloc.close();
      repository.release.complete();
      await closing;
      await repository.finished.future;
      await Settings.flush();
      expect(bloc.isClosed, isTrue);
      expect(repository.folders, hasLength(1));
      expect(root.listSync(), hasLength(1));
    } finally {
      if (!repository.release.isCompleted) repository.release.complete();
      await (closing ?? bloc.close());
      if (repository.entered.isCompleted) await repository.finished.future;
    }
  });
}
