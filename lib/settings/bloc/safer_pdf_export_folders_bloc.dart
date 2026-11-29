import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/safer_pdf_export_repository.dart';

sealed class SaferPdfExportFoldersEvent {
  const SaferPdfExportFoldersEvent();
}

class AddSaferPdfExportFolder extends SaferPdfExportFoldersEvent {
  final String path;

  const AddSaferPdfExportFolder(this.path);
}

class RemoveSaferPdfExportFolder extends SaferPdfExportFoldersEvent {
  final String id;

  const RemoveSaferPdfExportFolder(this.id);
}

class ReloadSaferPdfExportFolders extends SaferPdfExportFoldersEvent {
  const ReloadSaferPdfExportFolders();
}

class SaferPdfExportFoldersState {
  final List<SaferPdfExportFolder> folders;
  final bool busy;
  final bool failed;

  const SaferPdfExportFoldersState({
    required this.folders,
    this.busy = false,
    this.failed = false,
  });
}

class SaferPdfExportFoldersBloc
    extends Bloc<SaferPdfExportFoldersEvent, SaferPdfExportFoldersState> {
  final SaferPdfExportRepository repository;
  final SaferPdfExportAuthorization authorization;
  StreamSubscription<String>? _changes;

  SaferPdfExportFoldersBloc({
    required this.repository,
    required this.authorization,
  }) : super(SaferPdfExportFoldersState(folders: repository.folders)) {
    on<AddSaferPdfExportFolder>(
      (event, emit) => _change(
        emit,
        () async {
          await repository.addFolder(event.path, authorization);
        },
      ),
    );
    on<RemoveSaferPdfExportFolder>(
      (event, emit) => _change(
        emit,
        () => repository.removeFolder(event.id, authorization),
      ),
    );
    on<ReloadSaferPdfExportFolders>((event, emit) {
      if (!state.busy) {
        emit(SaferPdfExportFoldersState(folders: repository.folders));
      }
    });
    _changes = Settings.changes.listen((key) {
      if (!isClosed &&
          (key == SettingsRepository.keyProtectedModePdfExportFolders ||
              key == SettingsRepository.keyProtectedModePasswordHash)) {
        add(const ReloadSaferPdfExportFolders());
      }
    });
  }

  Future<void> _change(
    Emitter<SaferPdfExportFoldersState> emit,
    Future<void> Function() action,
  ) async {
    if (state.busy) return;
    emit(SaferPdfExportFoldersState(folders: repository.folders, busy: true));
    var failed = false;
    try {
      await action();
    } catch (error, stack) {
      failed = true;
      debugPrint('Safer PDF folder update failed: $error\n$stack');
    }
    if (!emit.isDone) {
      emit(
        SaferPdfExportFoldersState(
          folders: repository.folders,
          failed: failed,
        ),
      );
    }
  }

  @override
  Future<void> close() async {
    await _changes?.cancel();
    await super.close();
  }
}
