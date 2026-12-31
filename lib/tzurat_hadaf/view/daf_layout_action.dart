import 'package:flutter/widgets.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/navigation/book_layout_action.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';

import '../models/daf_reader_geometry.dart';
import 'daf_toolbar_labels.dart';

/// לחצן התצוגה של קורא ה-PDF, עבור צורת הדף. כאן המהדורה קובעת את צד העמוד
/// הראשון, ולכן אין היפוך כיוון.
ActionButtonData buildDafLayoutAction(
  BuildContext context, {
  required DafBookLayout layout,
  required ValueChanged<DafBookLayout> onSelected,
  required bool spreadsAllowed,
  bool enabled = true,
}) => buildBookLayoutAction(
  mode: switch (layout) {
    DafBookLayout.single => PdfLayoutMode.regularView,
    DafBookLayout.cover => PdfLayoutMode.bookView,
  },
  onSelected: (mode) =>
      onSelected(mode.isBookView ? DafBookLayout.cover : DafBookLayout.single),
  reversible: false,
  enabled: enabled,
  bookViewUnavailable: spreadsAllowed
      ? null
      : DafToolbarLabels.spreadsNeedWiderWindow,
  compact: AppDensity.of(context).isCompact,
  translate: context.settingsText,
);
