import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/settings/settings_exports.dart' hide UpdateFontSize;
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';

/// גודל גופן המפרשים בספר שב-[context]: מה שנשמר לספר, או הכללי (#2306).
double commentatorsFontSizeOf(BuildContext context, SettingsState settings) =>
    context.select((TextBookBloc bloc) {
      final state = bloc.state;
      return settings.commentatorsFontSizeForBook(
        state is TextBookLoaded ? state.commentatorsFontSize : null,
      );
    });

/// שינוי בסרגל חל על הכרטיסייה; השמירה לפתיחה הבאה כפופה להגדרת המשתמש.
Future<void> setBookFontSize(
  BuildContext context,
  TextBookBloc bloc,
  TextBookLoaded state,
  double size, {
  TextTarget target = TextTarget.body,
}) {
  bloc.add(switch (target) {
    TextTarget.body => UpdateFontSize(size),
    TextTarget.commentary => UpdateBookReadingMetrics(
      commentatorsFontSize: size,
      inherit: size == context.read<SettingsBloc>().state.commentatorsFontSize,
    ),
  });
  return savePerBookDisplaySettings(
    context,
    state,
    fontSize: target == TextTarget.body ? size : null,
    commentatorsFontSize: target == TextTarget.commentary ? size : null,
  );
}

/// שינוי ברירת המחדל חל גם על כרטיסייה שבה המשתמש כבר שינה את הזום.
void applyBookFontDefaults(
  TextBookBloc bloc,
  SettingsState previous,
  SettingsState current,
) {
  if (previous.fontSize != current.fontSize) {
    bloc.add(UpdateFontSize(current.fontSize));
  }
  if (previous.commentatorsFontSize != current.commentatorsFontSize) {
    bloc.add(
      UpdateBookReadingMetrics(
        commentatorsFontSize: current.commentatorsFontSize,
      ),
    );
  }
}

/// שמירת שינוי בהגדרות התצוגה של הספר (גופן/ניקוד/פיסוק/פיצול/רצף) פר-ספר.
///
/// פעילה רק כש"שמירת התאמות לכל ספר" מופעלת בהגדרות. ערך השווה לברירת
/// המחדל הגלובלית נמחק מהקובץ כדי שהספר יירש שינויים עתידיים בברירת המחדל.
/// [removeNikud]/[removePunctuation] נכתבים כטלאי על חריץ הגוף של התצוגה
/// הפעילה — ראה [savePerBookDisplayPatch].
Future<void> savePerBookDisplaySettings(
  BuildContext context,
  TextBookLoaded state, {
  double? fontSize,
  double? commentatorsFontSize,
  double? lineHeight,
  bool? removeNikud,
  bool? removePunctuation,
  bool? continuousReadingMode,
}) async {
  final settings = context.read<SettingsBloc>().state;
  if (!settings.enablePerBookSettings) {
    return;
  }
  final workspaceId = activeWorkspaceIdOf(context);

  if (removeNikud != null || removePunctuation != null) {
    await savePerBookDisplayPatch(
      context,
      state,
      slot: TextDisplaySlot(
        target: TextTarget.body,
        view: state.activeView,
        channel: TextChannel.display,
      ),
      patch: TextDisplayPatch(
        nikud: removeNikud == null ? null : visibilityOf(removeNikud),
        punctuation: removePunctuation == null
            ? null
            : visibilityOf(removePunctuation),
      ),
    );
  }
  if (fontSize == null &&
      commentatorsFontSize == null &&
      lineHeight == null &&
      continuousReadingMode == null) {
    return;
  }

  final defaultFontSize = settings.fontSize;
  final defaultContinuousReading = settings.defaultContinuousReadingMode;

  // עדכון אטומי: ה-load וה-merge מבוצעים בתוך תור הכתיבה כדי למנוע דריסה
  // הדדית עם שמירות מקבילות על אותו קובץ (רוחבי טורים, מפרשים).
  await TextBookPerBookSettings.mutate(state.book, workspaceId: workspaceId, (
    existingSettings,
  ) {
    double? newFontSize = existingSettings?.fontSize;
    double? newCommentatorsFontSize = existingSettings?.commentatorsFontSize;
    double? newLineHeight = existingSettings?.lineHeight;
    bool? newCommentatorsBelow = existingSettings?.commentatorsBelow;
    bool? newContinuousReadingMode = existingSettings?.continuousReadingMode;

    if (fontSize != null) {
      newFontSize = (fontSize == defaultFontSize) ? null : fontSize;
    }
    if (commentatorsFontSize != null) {
      newCommentatorsFontSize =
          commentatorsFontSize == settings.commentatorsFontSize
          ? null
          : commentatorsFontSize;
    }
    if (lineHeight != null) {
      newLineHeight = lineHeight == settings.lineHeight ? null : lineHeight;
    }

    if (continuousReadingMode != null) {
      newContinuousReadingMode =
          (continuousReadingMode == defaultContinuousReading)
          ? null
          : continuousReadingMode;
    }

    return _withDisplayFields(
      existingSettings,
      fontSize: newFontSize,
      commentatorsFontSize: newCommentatorsFontSize,
      lineHeight: newLineHeight,
      commentatorsBelow: newCommentatorsBelow,
      continuousReadingMode: newContinuousReadingMode,
      displayLayer: existingSettings?.effectiveDisplayLayer,
    );
  });
}

/// שומר טלאי תצוגה לחריץ [slot] בקובץ הספר. שדות ששווים למה שהמדיניות
/// הגלובלית הייתה נותנת לאותו חריץ נמחקים; השדות הישנים (`removeNikud`,
/// `removePunctuation`) מומרים לשכבה באותה הזדמנות.
///
/// פעיל רק כש"שמירת התאמות לכל ספר" מופעלת.
Future<void> savePerBookDisplayPatch(
  BuildContext context,
  TextBookLoaded state, {
  required TextDisplaySlot slot,
  required TextDisplayPatch patch,
}) async {
  final settingsBloc = context.read<SettingsBloc>();
  if (!settingsBloc.state.enablePerBookSettings) {
    return;
  }
  await persistPerBookDisplayPatch(
    book: state.book,
    isTanach: state.isTanach,
    policy: settingsBloc.state.textDisplayPolicy,
    slot: slot,
    patch: patch,
    checkEnabled: false,
    workspaceId: activeWorkspaceIdOf(context),
  );
}

/// גרסה ללא BuildContext של [savePerBookDisplayPatch] — לבלוק ולקיצורים.
/// כש-[checkEnabled] פעיל ו"שמירת התאמות לכל ספר" כבויה, נשמרים רק ציוני
/// המפרשים (#7663).
Future<void> persistPerBookDisplayPatch({
  required Book book,
  required bool isTanach,
  required TextDisplayPolicy policy,
  required TextDisplaySlot slot,
  required TextDisplayPatch patch,
  bool checkEnabled = true,
  String? workspaceId,
}) async {
  final anchorMarkersOnly =
      checkEnabled &&
      !(Settings.getValue<bool>(SettingsRepository.keyEnablePerBookSettings) ??
          false);
  if (anchorMarkersOnly) {
    patch = TextDisplayPatch(anchorMarkers: patch.anchorMarkers);
    if (patch.isEmpty) return;
  }

  await TextBookPerBookSettings.mutate(book, workspaceId: workspaceId, (
    existingSettings,
  ) {
    final existingLayer =
        existingSettings?.effectiveDisplayLayer ?? TextDisplayLayer.empty;
    final merged = existingLayer.merged(slot, patch);
    // ההשוואה מול השכבה הפר-ספרית *בלי* החריץ הזה, כדי שערך שנורש מחריץ
    // אחר בקובץ (למשל הגוף) לא ייחשב סטייה כשהוא שווה לו.
    final base = TextDisplayResolver.resolve(
      slot: slot,
      layers: [
        merged.without(slot),
        ...policy.layersFor(isTanach: isTanach),
      ],
    );
    var pruned = merged.patchFor(slot).pruneAgainst(base);
    // בלי הגדרות לפי ספר נכתבים רק הציונים — שאר השדות בחריץ נשארים כמו שהם.
    if (anchorMarkersOnly) {
      pruned = existingLayer
          .patchFor(slot)
          .copyWith(
            anchorMarkers: pruned.anchorMarkers,
            clearAnchorMarkers: pruned.anchorMarkers == null,
          );
    }
    final layer = pruned.isEmpty
        ? merged.without(slot)
        : merged.withSlot(slot, pruned);

    return _withDisplayFields(
      existingSettings,
      fontSize: existingSettings?.fontSize,
      commentatorsFontSize: existingSettings?.commentatorsFontSize,
      lineHeight: existingSettings?.lineHeight,
      commentatorsBelow: existingSettings?.commentatorsBelow,
      continuousReadingMode: existingSettings?.continuousReadingMode,
      displayLayer: layer,
    );
  });
}

/// בונה את ההגדרות לשמירה; השדות הישנים removeNikud/removePunctuation/isTanach
/// אינם נכתבים עוד — הם חיים בתוך [displayLayer]. אם כל השדות null,
/// mutate ימחק את הקובץ.
TextBookPerBookSettings _withDisplayFields(
  TextBookPerBookSettings? existing, {
  required double? fontSize,
  required double? commentatorsFontSize,
  required double? lineHeight,
  required bool? commentatorsBelow,
  required bool? continuousReadingMode,
  required TextDisplayLayer? displayLayer,
}) {
  return TextBookPerBookSettings(
    fontSize: fontSize,
    commentatorsFontSize: commentatorsFontSize,
    lineHeight: lineHeight,
    commentatorsBelow: commentatorsBelow,
    displayLayer: (displayLayer == null || displayLayer.isEmpty)
        ? null
        : displayLayer,
    continuousReadingMode: continuousReadingMode,
    activeCommentators: existing?.activeCommentators,
    commentatorsTabSelection: existing?.commentatorsTabSelection,
    pageShapeLeftWidth: existing?.pageShapeLeftWidth,
    pageShapeRightWidth: existing?.pageShapeRightWidth,
    pageShapeBottomHeight: existing?.pageShapeBottomHeight,
    pageShapeBottomLeftWidth: existing?.pageShapeBottomLeftWidth,
  );
}

/// מיקום המפרשים נשמר לקבוצת הספר; ערך ישן בקובץ הספר היה גובר עליה, ולכן
/// הוא נמחק כשהמשתמש בוחר מיקום.
Future<void> clearPerBookCommentaryPosition(Book book) async {
  if ((await TextBookPerBookSettings.load(book))?.commentatorsBelow == null) {
    return;
  }
  await TextBookPerBookSettings.mutate(book, (existing) {
    if (existing == null) return null;
    return _withDisplayFields(
      existing,
      fontSize: existing.fontSize,
      commentatorsFontSize: existing.commentatorsFontSize,
      lineHeight: existing.lineHeight,
      commentatorsBelow: null,
      continuousReadingMode: existing.continuousReadingMode,
      displayLayer: existing.effectiveDisplayLayer,
    );
  });
}

/// מוחק את שכבת התצוגה של הספר (כל החריצים). שאר ההגדרות הפר-ספריות נשמרות.
Future<void> clearPerBookDisplayLayer(Book book, {String? workspaceId}) async {
  final enabled =
      Settings.getValue<bool>(SettingsRepository.keyEnablePerBookSettings) ??
      false;
  if (!enabled) return;
  await TextBookPerBookSettings.mutate(book, workspaceId: workspaceId, (
    existing,
  ) {
    if (existing == null) return null;
    return _withDisplayFields(
      existing,
      fontSize: existing.fontSize,
      commentatorsFontSize: existing.commentatorsFontSize,
      lineHeight: existing.lineHeight,
      commentatorsBelow: existing.commentatorsBelow,
      continuousReadingMode: existing.continuousReadingMode,
      displayLayer: null,
    );
  });
}

/// ציוני המפרשים השמורים לספר — חלים בפתיחה גם כש"שמירת התאמות לכל ספר"
/// כבויה (#7663).
Future<TextDisplayLayer> loadPerBookAnchorMarkers(Book book) async {
  final saved = await TextBookPerBookSettings.load(book);
  return (saved?.effectiveDisplayLayer ?? TextDisplayLayer.empty).mapPatches(
    (_, patch) => TextDisplayPatch(anchorMarkers: patch.anchorMarkers),
  );
}

/// מוחק את ציוני המפרשים השמורים לספר ("איפוס" בפאנל, #7663).
Future<void> clearPerBookAnchorMarkers(Book book) async {
  await TextBookPerBookSettings.mutate(book, (existing) {
    if (existing == null) return null;
    return _withDisplayFields(
      existing,
      fontSize: existing.fontSize,
      commentatorsFontSize: existing.commentatorsFontSize,
      lineHeight: existing.lineHeight,
      commentatorsBelow: existing.commentatorsBelow,
      continuousReadingMode: existing.continuousReadingMode,
      displayLayer: existing.effectiveDisplayLayer.mapPatches(
        (_, patch) => patch.copyWith(clearAnchorMarkers: true),
      ),
    );
  });
}
