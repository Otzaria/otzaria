import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';

/// מצב אזהרת האינדקס המוצג למשתמש.
enum IndexingWarningMode {
  /// אינדקס קיים אך נמצא בתהליך עדכון/בנייה - חיפוש אפשרי, חלק מהתוצאות עלול לחסור.
  inProgress,

  /// אין אינדקס כלל - לא ניתן לבצע חיפוש שמשתמש באינדקס.
  missing,
}

/// מחשב את מצב אזהרת האינדקס לפי ה-Bloc + הספרים המאונדקסים שנקראו
/// מהאינדקס עצמו. אסור להסיק "missing" לפני ש-TantivyDataProvider סיים
/// לקרוא את indexedFilePaths מהאינדקס (אחרת תוצג אזהרה שגויה בחלון
/// אתחול האפליקציה).
///
/// מחזיר null כשאין אזהרה (אינדקס תקין או שעוד לא ידוע), או כש-inProgress
/// אבל [inProgressDismissed] מסמן שהמשתמש סגר את הבאנר.
IndexingWarningMode? resolveIndexingWarningMode({
  required IndexingState state,
  required bool providerInitialized,
  required bool inProgressDismissed,
  bool indexingDeferred = false,
}) {
  if (providerInitialized &&
      TantivyDataProvider.instance.indexedFilePaths.isEmpty) {
    return IndexingWarningMode.missing;
  }
  if ((state is IndexingInProgress || indexingDeferred) &&
      !inProgressDismissed) {
    return IndexingWarningMode.inProgress;
  }
  return null;
}

/// האם האינדקס חסר או שאיפוסו נכשל. אתחול רגיל עדיין יכול להסתיים בהצלחה.
bool isSearchBlockedByMissingIndex({required bool providerInitialized}) {
  final provider = TantivyDataProvider.instanceIfCreated;
  return provider != null &&
      (provider.indexResetFailed.value ||
          (providerInitialized && provider.indexedFilePaths.isEmpty));
}

/// וידג'ט באנר אזהרה (ללא state חיצוני). השתמש ב-[IndexingWarningContainer]
/// אם אתה רוצה גם לחבר אוטומטית ל-IndexingBloc + TantivyDataProvider.
class IndexingWarning extends StatelessWidget {
  final VoidCallback? onDismiss;
  final IndexingWarningMode mode;

  /// מרווח חיצוני; מחוץ לבאנר, כך שכשאין אזהרה לא נשאר רווח ריק.
  final EdgeInsetsGeometry margin;

  const IndexingWarning({
    super.key,
    this.onDismiss,
    this.mode = IndexingWarningMode.inProgress,
    this.margin = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final message = switch (mode) {
      IndexingWarningMode.inProgress => 'אינדקס החיפוש בתהליך עדכון. יתכן שחלק מהספרים לא יוצגו בתוצאות החיפוש.',
      IndexingWarningMode.missing =>
        'אינדקס לא קיים, לא ניתן לבצע חיפוש זה ללא אינדקס.',
    };
    // עדכון באמצע: אזהרה. אין אינדקס: שגיאה, כי החיפוש לא אפשרי.
    final (background, icon, text) = switch (mode) {
      IndexingWarningMode.inProgress => (
        AppSurfaces.warningContainer(context),
        AppSurfaces.warning(context),
        AppSurfaces.onWarningContainer(context),
      ),
      IndexingWarningMode.missing => (
        colorScheme.errorContainer,
        colorScheme.error,
        colorScheme.onErrorContainer,
      ),
    };
    return Container(
      margin: margin,
      padding: const EdgeInsets.all(8.0),
      decoration: BoxDecoration(
        color: background,
        borderRadius: AppTokens.borderRadiusAll,
      ),
      child: Row(
        children: [
          Icon(FluentIcons.warning_24_regular, color: icon),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              textAlign: TextAlign.start,
              style: TextStyle(color: text),
            ),
          ),
          if (onDismiss != null && mode == IndexingWarningMode.inProgress)
            AppIconButton(
              tooltip: context.settingsText('סגור'),
              icon: const Icon(FluentIcons.dismiss_24_regular),
              onPressed: onDismiss,
            ),
        ],
      ),
    );
  }
}

/// באנר אזהרת אינדקס המחובר אוטומטית ל-IndexingBloc ולסטטוס הטעינה של
/// TantivyDataProvider. מחליף לוגיקה כפולה ב-search_dialog ו-tantivy_full_text_search.
///
/// הקריאה לטיפול ב"סגור" מועברת ב-[onDismiss]; כשהמצב missing הבאנר אינו
/// ניתן לסגירה (החיפוש חסום בכל מקרה).
class IndexingWarningContainer extends StatelessWidget {
  /// האם המשתמש סגר את אזהרת ה-inProgress. ה-StatefulWidget שמחזיק את הדיאלוג
  /// מנהל את הדגל הזה (כי הוא חי עד סגירת הדיאלוג, לא יותר מכך).
  final bool inProgressDismissed;

  /// נקרא כשהמשתמש סוגר את אזהרת ה-inProgress.
  final VoidCallback onDismiss;

  /// מרווח חיצוני של הבאנר כשהוא מוצג.
  final EdgeInsetsGeometry margin;

  const IndexingWarningContainer({
    super.key,
    required this.inProgressDismissed,
    required this.onDismiss,
    this.margin = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final provider = TantivyDataProvider.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([
        provider.isInitialized,
        provider.indexedBooksAvailabilityChanges,
      ]),
      builder: (context, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: TantivyDataProvider.instance.isIndexingDeferred,
          builder: (context, indexingDeferred, _) {
            return BlocBuilder<IndexingBloc, IndexingState>(
              buildWhen: IndexingInProgress.bookProgressChanged,
              builder: (context, state) {
                final mode = resolveIndexingWarningMode(
                  state: state,
                  providerInitialized: provider.isInitialized.value,
                  inProgressDismissed: inProgressDismissed,
                  indexingDeferred: indexingDeferred,
                );
                if (mode == null) return const SizedBox.shrink();
                return IndexingWarning(
                  mode: mode,
                  margin: margin,
                  onDismiss: mode == IndexingWarningMode.inProgress
                      ? onDismiss
                      : null,
                );
              },
            );
          },
        );
      },
    );
  }
}
