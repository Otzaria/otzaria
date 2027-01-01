import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import 'library_changes_dialog.dart';
import 'library_changes_fetcher.dart';
import 'library_changes_store.dart';

/// הורדת "מה חדש בספרים" אחרי עדכון והצגתו — פעם אחת לכל release.
class LibraryChangesNotes {
  LibraryChangesNotes({
    LibraryChangesStore? store,
    LibraryChangesFetcher? fetcher,
    Future<void> Function(BuildContext, List<LibraryChangesNote>)? showDialog,
    BuildContext? Function()? contextProvider,
    bool Function()? isOffline,
  }) : store = store ?? LibraryChangesStore(),
       _fetcherOverride = fetcher,
       _showDialog = showDialog ?? showLibraryChangesDialog,
       _context = contextProvider ?? (() => navigatorKey.currentContext),
       _isOffline =
           isOffline ??
           (() =>
               Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ??
               false);

  static final instance = LibraryChangesNotes();

  final LibraryChangesStore store;
  final LibraryChangesFetcher? _fetcherOverride;
  late final LibraryChangesFetcher _fetcher =
      _fetcherOverride ?? LibraryChangesFetcher(store: store);
  final Future<void> Function(BuildContext, List<LibraryChangesNote>)
  _showDialog;
  final BuildContext? Function() _context;
  final bool Function() _isOffline;

  /// ממתין לפני הצגה אוטומטית — המסך הראשי רושם כאן את סיום הסיור המודרך.
  Future<void> Function()? beforeAutoShow;

  bool _showing = false;
  bool _showAgain = false;

  /// מוריד את ההערות של [releaseTags] ([fetch] כבוי בכונן, שכבר הוריד אותן)
  /// ומציג את הממתינות; תג בלי קובץ נשאר בתור. לעולם אינו זורק.
  Future<void> afterLibraryUpdate(
    List<String> releaseTags, {
    bool fetch = true,
  }) async {
    try {
      await _fetcher.enqueue(releaseTags);
      if (fetch) await _fetcher.fetchQueued();
      await showPending();
    } catch (error, stackTrace) {
      _log(error, stackTrace);
    }
  }

  /// מוריד את ההערות של [releaseTags] דרך [clientFactory] (הכונן) בלי להציגן.
  /// הערה שאינה בכונן נשארת בתור. לעולם אינו זורק.
  Future<void> fetchThrough(
    List<String> releaseTags,
    http.Client Function() clientFactory,
  ) async {
    try {
      await _fetcher.enqueue(releaseTags);
      await _fetcher.fetchQueuedThrough(clientFactory);
    } catch (error, stackTrace) {
      _log(error, stackTrace);
    }
  }

  /// בעלייה: ניסיון חוזר לתגים שבתור (לא במצב מנותק) והצגת הממתינות.
  Future<void> onStartup() async {
    try {
      if (!_isOffline()) await _fetcher.fetchQueued();
      await showPending();
    } catch (error, stackTrace) {
      _log(error, stackTrace);
    }
  }

  /// מציג את ההערות הממתינות (גם אלה שכתב המעדכן הלא-מקוון), ובסגירה מעביר
  /// אותן ל"נצפו". בלי Navigator הן נשארות לפעם הבאה.
  Future<void> showPending() async {
    if (_showing) {
      _showAgain = true;
      return;
    }
    _showing = true;
    try {
      // חלון שהתפרק בזמן ההמתנה (RestartWidget) מוסר, והחלון החדש רושם את שלו.
      Future<void> Function()? waited;
      while (beforeAutoShow != waited) {
        waited = beforeAutoShow;
        await waited?.call();
      }
      do {
        _showAgain = false;
        final pending = await store.readPending();
        if (pending.isEmpty) return;
        final context = _context();
        if (context == null || !context.mounted) return;
        await _showDialog(context, pending);
        await store.markSeen(pending);
      } while (_showAgain);
    } catch (error, stackTrace) {
      _log(error, stackTrace);
    } finally {
      _showing = false;
    }
  }

  /// "מה חדש בגרסת הספרייה" ממסך ההגדרות: כל ההערות השמורות, החדשה קודם.
  Future<void> showAll(BuildContext context) async {
    if (_showing) return;
    _showing = true;
    try {
      final notes = await store.readAll();
      if (!context.mounted) return;
      await _showDialog(context, notes);
      if (notes.isNotEmpty) await store.markSeen(notes);
    } catch (error, stackTrace) {
      _log(error, stackTrace);
    } finally {
      _showing = false;
      if (_showAgain) await showPending();
    }
  }

  void _log(Object error, StackTrace stackTrace) {
    debugPrint('[LibraryChanges] $error\n$stackTrace');
    try {
      ErrorLogFile.appendInBackground(
        title: 'Library changes notes',
        error: error,
        stackTrace: stackTrace,
      );
    } catch (_) {}
  }
}
