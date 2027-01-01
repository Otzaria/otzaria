/// חלונית ההגדרות של "תיקון קוראים".
library;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/settings/widgets/settings_slider_tile.dart';
import 'package:otzaria/settings/widgets/tikkun_vav_ketia_setting.dart';
import 'package:otzaria/tools/tikkun_korim/models/tikkun_models.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/tools/tikkun_korim/settings/tikkun_settings.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// גופני אוצריא המוצעים בשני הטורים.
const List<AppMenuEntry<String>> _kOtzariaFontEntries = [
  AppMenuEntry(value: 'System:FrankRuhlCLM', label: 'פרנק רוהל'),
  AppMenuEntry(value: 'System:TaameyDavidCLM', label: 'טעמי דוד'),
  AppMenuEntry(value: 'System:NotoSerifHebrew', label: 'Noto Serif Hebrew'),
  AppMenuEntry(value: 'System:Rubik', label: 'רוביק'),
  AppMenuEntry(value: 'System:KeterYG', label: 'כתר YG'),
];

const List<AppMenuEntry<String>> _kStamFontEntries = [
  AppMenuEntry(value: 'Ashurit', label: 'אשורית'),
  AppMenuEntry(value: 'Ashkenazi', label: 'אשכנזי (בית יוסף)'),
  AppMenuEntry(value: 'Sefardi', label: 'ספרדי (וועליש)'),
  ..._kOtzariaFontEntries,
];

List<AppMenuEntry<String>> tikkunStamFontEntries() => _kStamFontEntries;

/// גופני הסת"ם של Culmus אינם מוצעים כאן: אין בהם מִתאר לניקוד ולטעמים.
const List<AppMenuEntry<String>> _kNikudFontEntries = [
  AppMenuEntry(value: 'AshuritNikud', label: 'אשורית'),
  ..._kOtzariaFontEntries,
];

List<AppMenuEntry<String>> tikkunNikudFontEntries() => _kNikudFontEntries;

const String kTikkunDisclaimer =
    'הבהרה: החישובים, החלוקה לעמודים והמרווחים בין המילים מבוצעים על-ידי '
    'אלגוריתם אוטומטי, ואינם בהכרח תואמים את כללי הסת"ם המדויקים או את חלוקת '
    'הספרים המסורתית. בכל ספק יש להיוועץ בסופר סת"ם.';

/// תוכן חלונית ההגדרות. הגלילה והכותרת מגיעות מהמעטפת (ContextOverlayPanel).
class TikkunSettingsPanel extends StatelessWidget {
  final TikkunSettings settings;
  final ValueChanged<TikkunSettingsChange> onChanged;

  const TikkunSettingsPanel({
    super.key,
    required this.settings,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsCard(
          title: 'תצוגה',
          children: [
            SettingsDropdownTile<String>(
              icon: OtzariaIcons.text_font_hebrew_24_filled,
              stacked: true,
              title: 'גופן סת"ם',
              value: settings.stamFont,
              entries: tikkunStamFontEntries(),
              onSelected: (value) => onChanged(
                (current) => current.copyWith(stamFont: value ?? 'Ashurit'),
              ),
            ),
            SettingsDropdownTile<String>(
              icon: OtzariaIcons.alef_niqqud_24_filled,
              stacked: true,
              title: 'גופן ניקוד',
              value: settings.nikudFont,
              entries: tikkunNikudFontEntries(),
              onSelected: (value) => onChanged(
                (current) =>
                    current.copyWith(nikudFont: value ?? 'AshuritNikud'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTokens.spaceMD,
                vertical: AppTokens.spaceSM,
              ),
              child: SettingsSliderTile(
                icon: FluentIcons.line_horizontal_3_24_regular,
                title: 'מרווח בין שורות',
                value: settings.lineSpacing.clamp(
                  kTikkunMinLineSpacing,
                  kTikkunMaxLineSpacing,
                ),
                min: kTikkunMinLineSpacing,
                max: kTikkunMaxLineSpacing,
                divisions: 15,
                valueLabel: settings.lineSpacing.toStringAsFixed(1),
                onChanged: (value) => onChanged(
                  (current) => current.copyWith(
                    lineSpacing: (value * 10).roundToDouble() / 10,
                  ),
                ),
              ),
            ),
            SettingsSwitchTile(
              icon: FluentIcons.eye_24_regular,
              title: 'הצגת טור הסת"ם',
              subtitle: settings.hideStam
                  ? 'הטור מוסתר — מצב קריאה'
                  : 'הטור מוצג',
              value: !settings.hideStam,
              onChanged: (value) =>
                  onChanged((current) => current.copyWith(hideStam: !value)),
            ),
            SettingsSwitchTile(
              icon: FluentIcons.eye_24_regular,
              title: 'הצגת טור המנוקד',
              subtitle: settings.hideNikud
                  ? 'הטור מוסתר — מצב מבחן לקורא'
                  : 'הטור מוצג',
              value: !settings.hideNikud,
              onChanged: (value) =>
                  onChanged((current) => current.copyWith(hideNikud: !value)),
            ),
            SettingsSegmentedTile<bool>(
              icon: FluentIcons.arrow_swap_24_regular,
              title: 'סדר הטורים',
              options: const [
                SegmentOption(value: false, label: 'סת"ם בימין'),
                SegmentOption(value: true, label: 'ניקוד בימין'),
              ],
              currentValue: settings.swapColumns,
              onChanged: (value) =>
                  onChanged((current) => current.copyWith(swapColumns: value)),
            ),
            SettingsSwitchTile(
              icon: FluentIcons.line_horizontal_1_24_regular,
              title: 'קווי הפרדה בין השורות',
              subtitle: settings.hideRowBorders
                  ? 'הקווים לא יוצגו'
                  : 'הקווים יוצגו',
              value: !settings.hideRowBorders,
              onChanged: (value) => onChanged(
                (current) => current.copyWith(hideRowBorders: !value),
              ),
            ),
            if (settings.isSingleColumn)
              SettingsSwitchTile(
                icon: FluentIcons.align_center_horizontal_24_regular,
                title: 'מרכוז הטור המוצג',
                subtitle: settings.centerSingleColumn
                    ? 'הטור ממורכז ותופס את רוחב העמוד'
                    : 'הטור נשאר במקומו',
                value: settings.centerSingleColumn,
                onChanged: (value) => onChanged(
                  (current) => current.copyWith(centerSingleColumn: value),
                ),
              ),
          ],
        ),
        SettingsCard(
          title: 'תוכן ומנהגים',
          children: [
            TikkunVavKetiaSetting(
              stacked: true,
              value: settings.vavKetia,
              onChanged: (value) =>
                  onChanged((current) => current.copyWith(vavKetia: value)),
            ),
            SettingsSegmentedTile<String>(
              icon: FluentIcons.book_open_24_regular,
              title: 'פתיחה בהפעלה',
              options: const [
                SegmentOption(value: 'parasha', label: 'פרשת השבוע'),
                SegmentOption(value: 'lastPosition', label: 'מיקום אחרון'),
              ],
              currentValue: settings.startupMode,
              onChanged: (value) =>
                  onChanged((current) => current.copyWith(startupMode: value)),
            ),
            SettingsSegmentedTile<String>(
              icon: OtzariaIcons.book_24_regular,
              title: 'נוסח',
              options: const [
                SegmentOption(value: 'ashkenaz', label: 'אשכנז'),
                SegmentOption(value: 'sephard', label: 'ספרדי'),
              ],
              currentValue: settings.nusach,
              onChanged: (value) =>
                  onChanged((current) => current.copyWith(nusach: value)),
            ),
            SettingsSegmentedTile<String>(
              icon: OtzariaIcons.shabbat_candles_24_regular,
              title: 'מנהג לקריאות חגים ומועדים',
              options: const [
                SegmentOption(value: 'israel', label: 'ארץ ישראל'),
                SegmentOption(value: 'diaspora', label: 'חוץ לארץ'),
              ],
              currentValue: settings.nusachLand,
              onChanged: (value) =>
                  onChanged((current) => current.copyWith(nusachLand: value)),
            ),
            SettingsSegmentedTile<TikkunDecalogueTaam>(
              icon: OtzariaIcons.luchot_habrit_24_regular,
              title: 'טעמי עשרת הדברות',
              subtitle: switch (settings.decalogueTaam) {
                TikkunDecalogueTaam.merged =>
                  'שתי מערכות הטעמים על אותן אותיות',
                TikkunDecalogueTaam.elyon => 'הטעמים שקוראים בהם בציבור',
                TikkunDecalogueTaam.tachton => 'הטעמים שקוראים בהם ביחיד',
              },
              options: const [
                SegmentOption(
                  value: TikkunDecalogueTaam.merged,
                  label: 'משולב',
                ),
                SegmentOption(
                  value: TikkunDecalogueTaam.elyon,
                  label: 'טעם עליון',
                ),
                SegmentOption(
                  value: TikkunDecalogueTaam.tachton,
                  label: 'טעם תחתון',
                ),
              ],
              currentValue: settings.decalogueTaam,
              onChanged: (value) => onChanged(
                (current) => current.copyWith(decalogueTaam: value),
              ),
            ),
            SettingsSwitchTile(
              icon: OtzariaIcons.alef_lock_24_filled,
              title: 'הסתרת שם השם',
              subtitle: settings.hideDivineName
                  ? 'י-ה-ו-ה יוצג כ-י-ק-ו-ק'
                  : 'שם השם יוצג ככתבו',
              value: settings.hideDivineName,
              onChanged: (value) => onChanged(
                (current) => current.copyWith(hideDivineName: value),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Text(
                kTikkunDisclaimer,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
