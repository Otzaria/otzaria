import 'package:flutter/material.dart';
import 'package:otzaria/book_common/view/tab_commentary_font_size_scope.dart';
import 'package:otzaria/tabs/models/tab_commentary_font_sizes.dart';
import 'package:otzaria/settings/widgets/settings_slider_tile.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// מחוון "גודל גופן מפרשים" של צורת הדף, בהגדרה של צורת הדף
/// ([PageShapeSettingsManager]) ולא בהגדרה הכללית. בתוך קורא הערך שייך
/// לכרטיסייה; שתי חלוניות ההגדרות שלה מאזינות לאותו בעלים. במסך ברירות
/// המחדל, ללא בעל כרטיסייה, נשמרת ההגדרה הכללית של צורת הדף.
///
/// הערך נשמר בסוף הגרירה: כל שמירה בונה מחדש את טורי המפרשים בדף.
class PageShapeCommentaryFontSizeSlider extends StatefulWidget {
  const PageShapeCommentaryFontSizeSlider({
    super.key,
    required this.title,
    this.onSaved,
  });

  final String title;

  /// אחרי השמירה, למשל רענון ההגדרות של חלונית צורת הדף.
  final VoidCallback? onSaved;

  @override
  State<PageShapeCommentaryFontSizeSlider> createState() =>
      _PageShapeCommentaryFontSizeSliderState();
}

class _PageShapeCommentaryFontSizeSliderState
    extends State<PageShapeCommentaryFontSizeSlider> {
  TabCommentaryFontSizes? _tabFonts;
  late double _value = _saved;

  double get _saved =>
      (_tabFonts?.pageShapeSize(
                PageShapeSettingsManager.getCommentaryFontSize(),
              ) ??
              PageShapeSettingsManager.getCommentaryFontSize())
          .clamp(
            PageShapeSettingsManager.minCommentaryFontSize,
            PageShapeSettingsManager.maxCommentaryFontSize,
          );

  @override
  void initState() {
    super.initState();
    PageShapeSettingsManager.commentaryFontSizeChanges.addListener(_reload);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabFonts = TabCommentaryFontSizeScope.maybeOf(context);
    if (!identical(_tabFonts, tabFonts)) {
      _tabFonts?.removeListener(_reload);
      _tabFonts = tabFonts;
      _tabFonts?.addListener(_reload);
      _value = _saved;
    }
  }

  @override
  void dispose() {
    _tabFonts?.removeListener(_reload);
    PageShapeSettingsManager.commentaryFontSizeChanges.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) setState(() => _value = _saved);
  }

  Future<void> _save(double value) async {
    final tabFonts = _tabFonts;
    if (tabFonts == null) {
      await PageShapeSettingsManager.saveCommentaryFontSize(value);
    } else {
      tabFonts.setPageShape(
        value,
        inheritedSize: PageShapeSettingsManager.getCommentaryFontSize(),
      );
    }
    if (mounted) widget.onSaved?.call();
  }

  @override
  Widget build(BuildContext context) {
    const min = PageShapeSettingsManager.minCommentaryFontSize;
    const max = PageShapeSettingsManager.maxCommentaryFontSize;
    return SettingsSliderTile(
      icon: OtzariaIcons.beit_near_alef_24_filled,
      title: widget.title,
      valueLabel: _value.toStringAsFixed(0),
      value: _value,
      min: min,
      max: max,
      divisions: (max - min).toInt(),
      onChanged: (value) => setState(() => _value = value),
      onChangeEnd: _save,
    );
  }
}
