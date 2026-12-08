import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/library_update/repository/library_update_repository.dart';
import 'package:otzaria/update/library_metadata_service.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

class _NoUpdateService implements LibraryUpdateService {
  @override
  Future<LibraryUpdatePlan> checkForUpdate({
    required bool allowPrerelease,
  }) async => LibraryUpdatePlan.none(localVersion: 3, targetVersion: 3);

  @override
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  }) => throw UnimplementedError();

  @override
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  }) => throw UnimplementedError();

  @override
  Future<bool> hasResumableDownload(LibraryUpdatePlan plan) async => false;
}

class _FailingService extends _NoUpdateService {
  @override
  Future<LibraryUpdatePlan> checkForUpdate({
    required bool allowPrerelease,
  }) async => throw Exception('check failed');
}

LibraryUpdateBloc _bloc(
  Future<LibraryMetadataOutcome> Function()? metadata,
) => LibraryUpdateBloc(
  repository: _NoUpdateService(),
  isOfflineMode: () => false,
  areUpdatesEnabled: () => true,
  allowPrerelease: () => false,
  hasInternet: () async => true,
  isSourceReachable: () async => true,
  libraryMetadataCheck: metadata,
);

Future<void> _finish(LibraryUpdateBloc bloc) async {
  bloc.add(const StartLibraryUpdate());
  await bloc.stream.firstWhere(
    (s) => s.status == LibraryUpdateStatus.completed,
  );
  await Future<void>.delayed(Duration.zero);
}

void main() {
  test('a successful network check records the metadata outcome', () async {
    final bloc = _bloc(
      () async => const LibraryMetadataOutcome.permanentOnly('no-document'),
    );
    await _finish(bloc);
    expect(bloc.lastLibraryMetadata!.fallbackReason, 'no-document');
    await bloc.close();
  });

  test('a throwing metadata check never fails the library update', () async {
    final bloc = _bloc(() async => throw StateError('boom'));
    await _finish(bloc);
    expect(bloc.state.status, LibraryUpdateStatus.completed);
    expect(bloc.lastLibraryMetadata, isNull);
    await bloc.close();
  });

  test('without a metadata check the update is unchanged', () async {
    final bloc = _bloc(null);
    await _finish(bloc);
    expect(bloc.lastLibraryMetadata, isNull);
    await bloc.close();
  });

  test('the check does not run when the library check itself fails', () async {
    var calls = 0;
    final bloc = LibraryUpdateBloc(
      repository: _FailingService(),
      isOfflineMode: () => false,
      areUpdatesEnabled: () => true,
      allowPrerelease: () => false,
      hasInternet: () async => true,
      isSourceReachable: () async => true,
      libraryMetadataCheck: () async {
        calls++;
        return const LibraryMetadataOutcome.permanentOnly('x');
      },
    );
    bloc.add(const StartLibraryUpdate());
    await bloc.stream.firstWhere((s) => s.status == LibraryUpdateStatus.error);
    expect(calls, 0);
    await bloc.close();
  });
}
