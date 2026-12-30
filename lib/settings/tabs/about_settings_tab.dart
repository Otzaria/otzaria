import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:otzaria/core/external_link_launcher.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/core/connectivity_status_service.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:otzaria/widgets/layout/adaptive_row.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/settings/dialogs/offline_donation_dialog.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/tabs/about_settings_data.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/widgets/dialogs/ad_popup_dialog.dart';
import 'package:otzaria/settings/widgets/settings_tab_scroll_view.dart';

/// פותח כתובת URL בדפדפן החיצוני.
/// בלי canLaunchUrl — באנדרואיד 11+ הוא מחזיר false ל-https ומשתיק את הפתיחה.
Future<void> _launchUrl(String url) async {
  try {
    await launchExternalUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
  } catch (e) {
    debugPrint('Could not launch $url: $e');
  }
}

/// טאב "חכמי לב" — אודות, קהילה, תורמים ומפתחים.
class AboutSettingsTab extends StatelessWidget {
  const AboutSettingsTab({super.key});

  /// פריטי חיפוש בהגדרות. נסרק על-ידי tool/generate_search_index.dart.
  static const List<SettingsSearchEntry> searchEntries = [
    SettingsSearchEntry(
      id: 'about.team',
      title: 'אודות',
      subtitle: 'וצדקתו עומדת לעד — זה הכותב ספרים ומשאילן לאחרים',
      tab: SettingsTab.about,
      cardId: 'about.main',
      keywords: ['אודות', 'ציטוט', 'about'],
    ),
    SettingsSearchEntry(
      id: 'about.donate',
      title: 'תרום לפרויקט',
      subtitle:
          'תרומתך תעזור לנו להמשיך לפתח ולשפר את אוצריא עבור כלל ציבור הלומדים',
      tab: SettingsTab.about,
      cardId: 'about.donors',
      keywords: ['תרומה', 'נדרים', 'תרום', 'donate'],
    ),
    SettingsSearchEntry(
      id: 'about.aid',
      title: 'אוצריא מתגייסת לעזרת לומדי התורה',
      subtitle: 'מרכז המידע על ארגוני סיוע ללומדי התורה',
      tab: SettingsTab.about,
      cardId: 'about.aid',
      keywords: ['סיוע', 'תורה', 'לומדי תורה', 'עזרה'],
    ),
    SettingsSearchEntry(
      id: 'about.dev',
      title: 'אודות פיתוח התוכנה',
      subtitle: 'מידע על מפתחי אוצריא ופיתוח התוכנה',
      tab: SettingsTab.about,
      cardId: 'about.dev',
      keywords: ['פיתוח', 'מפתחים', 'developers', 'אודות'],
    ),
    SettingsSearchEntry(
      id: 'about.donors',
      title: 'תורמים',
      subtitle: 'רשימת תורמי אוצריא',
      tab: SettingsTab.about,
      cardId: 'about.donors',
      keywords: ['תורמים', 'donors'],
    ),
    SettingsSearchEntry(
      id: 'about.developers',
      title: 'מפתחים',
      subtitle: 'רשימת מפתחי אוצריא',
      tab: SettingsTab.about,
      cardId: 'about.dev',
      keywords: ['מפתחים', 'צוות פיתוח', 'developers'],
    ),
    SettingsSearchEntry(
      id: 'about.contributors',
      title: 'תרמו מהונם ומזמנם',
      subtitle: 'אנשים שתרמו מהונם ומזמנם לפיתוח אוצריא',
      tab: SettingsTab.about,
      cardId: 'about.donors',
      keywords: ['תורמים', 'מתנדבים', 'עזרה', 'זמן'],
    ),
    SettingsSearchEntry(
      id: 'about.editors',
      title: 'מהדירי ספרים',
      subtitle: 'רשימת מהדירי הספרים בספריית אוצריא',
      tab: SettingsTab.about,
      cardId: 'about.library',
      keywords: ['מהדירים', 'עורכים'],
    ),
    SettingsSearchEntry(
      id: 'about.feedback',
      title: 'משוב ותמיכה',
      subtitle: 'נתקלת בבאג? פורום התמיכה והמשוב של אוצריא',
      tab: SettingsTab.about,
      cardId: 'about.dev',
      keywords: ['משוב', 'תמיכה', 'פורום', 'באג', 'שאלה'],
    ),
    SettingsSearchEntry(
      id: 'about.sources',
      title: 'מקור הספרים',
      subtitle: 'ספריא, דיקטה, אורייתא ועוד',
      tab: SettingsTab.about,
      cardId: 'about.library',
      keywords: ['מקור', 'ספריא', 'דיקטה', 'sefaria', 'אורייתא'],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return SettingsTabScrollView(
      child: ToolPanelWrapper(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context),

            // ── סיוע ──
            SettingsCard(
              cardId: 'about.aid',
              title: context.settingsText('סיוע ללומדי תורה'),
              children: [
                SettingsActionTile.text(
                  icon: FluentIcons.shield_task_24_filled,
                  title: context.settingsText(
                    'אוצריא מתגייסת לעזרת לומדי התורה',
                  ),
                  subtitle: context.settingsText(
                    'מרכז המידע על ארגוני סיוע ללומדי התורה',
                  ),
                  actions: [
                    ActionButton.recommended(
                      text: context.settingsText('למידע נוסף'),
                      onPressed: () => _openAdPopup(context),
                    ),
                  ],
                ),
              ],
            ),

            // הציטוט הוא קבוצה נפרדת מ"סיוע ללומדי תורה", ולא כרטיס שני תחת
            // אותה כותרת. לכרטיס בלי כותרת אין את ריפוד הכותרת, ולכן המרווח
            // כאן הוא כמו מעל כרטיס עם כותרת: 24 + שורת הכותרת + 12 (‏≈56).
            const SizedBox(height: AppTokens.spaceLG + AppTokens.spaceXL),

            // ── ציטוט סיום ──
            SettingsCard(
              cardId: 'about.main',
              children: [_ClosingQuote()],
            ),

            // ── תורמים ──
            SettingsCard(
              cardId: 'about.donors',
              title: context.settingsText('תורמים'),
              children: [
                _padded(const _MemorialCardsGrid()),
                SettingsActionTile(
                  title: Text(
                    context.settingsText('תרמו מהונם ומזמנם'),
                    style: SettingsCard.titleStyleOf(context),
                  ),
                  actions: [
                    _InfoChipWrap(
                      items: aboutEssentialPeople,
                      icon: OtzariaIcons.person_24_regular,
                    ),
                  ],
                ),
              ],
            ),

            // ── מפתחים ──
            SettingsCard(
              cardId: 'about.dev',
              title: context.settingsText('אודות פיתוח התוכנה'),
              children: [
                _cardTitle(context, context.settingsText('מפתחים')),
                _padded(
                  _InfoChipSection(
                    items: aboutDevelopers,
                    icon: OtzariaIcons.person_24_regular,
                  ),
                ),
                SettingsActionTile.text(
                  icon: FluentIcons.chat_24_regular,
                  title: context.settingsText(
                    'נתקלת בבאג? יש לך שאלה או משוב?',
                  ),
                  subtitle: context.settingsText(
                    'מוזמנים לבקר בפורום התמיכה והמשוב של אוצריא',
                  ),
                  actions: [
                    ActionButton.neutral(
                      text: context.settingsText('דווח על תקלה בתוכנה'),
                      onPressed: () => showAppReportDialog(
                        context,
                        dialogBuilder: settingsDialogBuilder,
                      ),
                    ),
                    ActionButton.recommended(
                      text: context.settingsText('כניסה לפורום'),
                      onPressed: () => _openUrl('https://otzaria.org/forum'),
                    ),
                  ],
                ),
              ],
            ),

            // ── אודות ספריית אוצריא ──
            SettingsCard(
              cardId: 'about.library',
              title: context.settingsText('אודות ספריית אוצריא'),
              children: [
                _cardTitle(
                  context,
                  context.settingsText('מקור הספרים'),
                  subtitle: context.settingsText(
                    'הספרים הותאמו במיוחד עבור אוצריא, וכן נוספו ספרים רבים '
                    'נוספים בזכות עבודתם המסורה של מהדירי הספרים.',
                  ),
                ),
                _padded(_BookSourcesSection()),
                // ילד אחד, כדי שלא יצויר מפריד בין הכותרת לטקסט.
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _cardTitle(context, context.settingsText('שגיאות מי יבין')),
                    _padded(
                      _SubtitleText(
                        context.settingsText(
                          'הספרים באוצריא הוקלדו, נסרקו והוגהו בעמל רב של מתנדבים, '
                          'ובכל זאת ייתכנו בהם טעויות. בדבר הלכה למעשה ראוי לעיין '
                          'גם בספר המודפס.\nמצאתם טעות? סמנו את הקטע, לחצו לחיצה '
                          'ימנית ובחרו ״דווח על טעות בספר״. כך תזכו את הרבים.',
                        ),
                      ),
                    ),
                  ],
                ),
                _cardTitle(context, context.settingsText('מהדירי ספרים')),
                _padded(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _InfoChipSection(
                        label: aboutTopEditorsLabel,
                        items: aboutTopEditors,
                        icon: OtzariaIcons.person_portrait_24_filled,
                      ),
                      const SizedBox(height: 20),
                      _InfoChipSection(
                        label: aboutRegularEditorsLabel,
                        items: aboutRegularEditors,
                        icon: OtzariaIcons.person_portrait_24_filled,
                      ),
                      const SizedBox(height: 16),
                      _SubtitleText(
                        context.settingsText(
                          'באם שמכם אינו מופיע ברשימה או שאתם מעוניינים בשינוי, '
                          'אנא פנו למייל המערכת.',
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            const SizedBox(height: AppTokens.spaceMD),

            // הקרדיט במסגרת שקטה: כרטיס פנימי וטקסט קטן, בלי למשוך את העין.
            const AppCard(
              tone: AppCardTone.inset,
              padding: EdgeInsets.symmetric(
                horizontal: AppTokens.spaceMD,
                vertical: AppTokens.spaceSM,
              ),
              child: _ZayitCredit(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Row(
        children: [
          Image.asset(
            'assets/icon/icon_256.png',
            width: 60,
            height: 60,
            errorBuilder: (_, _, _) =>
                const Icon(FluentIcons.library_24_regular, size: 60),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'אוצריא',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  context.settingsText(
                    'מאגר תורני חינמי, רחב ומהיר לשימוש בכל מקום.',
                  ),
                  style: AppTextStyles.settingSubtitle,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// כותרת כרטיס המוצגת בתוך ה-children — ממורכזת, צבע primary, מעט גדולה יותר.
  /// [subtitle] אופציונלי — מוצג ממורכז מתחת לכותרת בעיצוב תת-כותרת רגיל.
  Widget _cardTitle(BuildContext context, String text, {String? subtitle}) {
    final theme = Theme.of(context);
    return SizedBox(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Column(
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.primary,
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: AppTextStyles.settingSubtitle,
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// עוטף widget ב-padding אחיד של 16, החוזר בכל מקטעי הכרטיסים.
  Widget _padded(Widget child) =>
      Padding(padding: const EdgeInsets.all(16), child: child);

  Future<void> _openUrl(String url) => _launchUrl(url);

  void _openAdPopup(BuildContext context) {
    showDialogUntilTornDown(
      context: context,
      barrierDismissible: true,
      builder: settingsDialogBuilder(
        context,
        (ctx) => AdPopupDialog(
          title: ctx.settingsText('אוצריא מתגייסת לעזרת לומדי התורה'),
        ),
      ),
    );
  }
}

// ── _InfoChip ─────────────────────────────────────────────────────────────────

/// צ'יפ מידע אחיד לכל סוגי הנתונים בטאב — אייקון אפור + שם (primary כשיש קישור),
/// תיאור אופציונלי בסוגריים, ולחיץ (InkWell) כשקיים url. מאוחד לכל הסקציות.
class _InfoChipWrap extends StatelessWidget {
  final List<Map<String, String>> items;
  final IconData icon;

  const _InfoChipWrap({required this.items, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      alignment: WrapAlignment.center,
      children: items
          .map(
            (c) => _InfoChip(
              name: c['name']!,
              url: c['url'] ?? '',
              description: c['description'],
              logo: c['logo'],
              logoOriginalColor: c['logoOriginalColor'] == 'true',
              icon: icon,
            ),
          )
          .toList(),
    );
  }
}

/// טקסט בעיצוב תת-כותרת, ממורכז — לתוויות ולהערות במקטעי הכרטיסים.
class _SubtitleText extends StatelessWidget {
  final String text;

  const _SubtitleText(this.text);

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: AppTextStyles.settingSubtitle,
    ),
  );
}

/// מקטע צ'יפים ברוחב מלא, עם כותרת/תיאור אופציונלי מעליו.
/// מאחד את עיצוב סקציות הצ'יפים (מפתחים, מקור הספרים, מהדירים).
class _InfoChipSection extends StatelessWidget {
  final String? label;
  final List<Map<String, String>> items;
  final IconData icon;

  const _InfoChipSection({this.label, required this.items, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label != null) ...[
          _SubtitleText(context.settingsText(label!)),
          const SizedBox(height: 10),
        ],
        _InfoChipWrap(items: items, icon: icon),
      ],
    );
  }
}

class _InfoChip extends StatelessWidget {
  final String name;
  final String url;
  final String? description;
  final String? logo;
  final bool logoOriginalColor;
  final IconData icon;

  const _InfoChip({
    required this.name,
    required this.url,
    this.description,
    this.logo,
    this.logoOriginalColor = false,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasUrl = url.isNotEmpty;
    final contentColor = hasUrl
        ? colorScheme.primary
        : colorScheme.onSurfaceVariant;
    // סגנון מפורש התואם למראה בכרטיס 'תרמו מהונם' — labelSmall (w500) של
    // ListTile.trailing עם גודל הכותרת — כך אחיד בכל מיקום ולא תלוי בהקשר.
    final nameStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
      fontSize: AppTextStyles.settingTitle.fontSize,
      color: contentColor,
    );

    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (logo != null)
            // לוגו צבעוני מעומעם כדי שלא יבלוט מול שאר הפריטים החד-צבעוניים.
            Opacity(
              opacity: logoOriginalColor ? 0.6 : 1,
              // רוב הלוגואים הם SVG; מקור שסיפק PNG בלבד נטען כתמונה רגילה
              // (ואז תמיד בצבעיו המקוריים — אין לו צביעה מונוכרומטית).
              child: logo!.toLowerCase().endsWith('.svg')
                  ? SvgPicture.asset(
                      logo!,
                      height: 16,
                      colorFilter: logoOriginalColor
                          ? null
                          : ColorFilter.mode(contentColor, BlendMode.srcIn),
                    )
                  : Image.asset(
                      logo!,
                      height: 16,
                      filterQuality: FilterQuality.medium,
                    ),
            )
          else
            Icon(icon, size: 15, color: contentColor),
          const SizedBox(width: 6),
          // Flexible: בחלון צר או בהגדלת טקסט שם ארוך נשבר לשורות במקום לגלוש.
          Flexible(child: Text(name, style: nameStyle)),
          if (description != null && description!.isNotEmpty) ...[
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                '(${description!})',
                style: AppTextStyles.settingSubtitle,
              ),
            ),
          ],
        ],
      ),
    );

    if (!hasUrl) return content;
    return InkWell(
      onTap: () => _launchUrl(url),
      borderRadius: AppTokens.borderRadiusAll,
      child: content,
    );
  }
}

// ── _BookSourcesSection ───────────────────────────────────────────────────────

class _BookSourcesSection extends StatelessWidget {
  const _BookSourcesSection();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _InfoChipSection(
          label: aboutMainSourcesLabel,
          items: aboutMainSources,
          icon: FluentIcons.library_24_regular,
        ),
        const SizedBox(height: 16),
        _InfoChipSection(
          label: aboutAdditionalSourcesLabel,
          items: aboutAdditionalSources,
          icon: FluentIcons.library_24_regular,
        ),
      ],
    );
  }
}

// ── _ClosingQuote ─────────────────────────────────────────────────────────────

class _ClosingQuote extends StatelessWidget {
  const _ClosingQuote();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: _SurfaceCard(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            children: [
              Icon(
                OtzariaIcons.otzaria_icon_24_regular,
                size: 48,
                color: colorScheme.primary,
              ),
              const SizedBox(height: 12),
              Text(
                'וְצִדְקָתוֹ עֹמֶדֶת לָעַד',
                textAlign: TextAlign.center,
                // ui-lint: allow UIL-010 — ציטוט תורני נשאר עברי גם כשההגדרות באנגלית
                textDirection: TextDirection.rtl,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: colorScheme.primary,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '(תהילים קיב, ג)',
                textAlign: TextAlign.center,
                // ui-lint: allow UIL-010 — ציטוט תורני נשאר עברי גם כשההגדרות באנגלית
                textDirection: TextDirection.rtl,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Divider(
                        color: colorScheme.outlineVariant.withValues(
                          alpha: 0.6,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Icon(
                        OtzariaIcons.book_24_regular,
                        size: 14,
                        color: colorScheme.primary.withValues(alpha: 0.6),
                      ),
                    ),
                    Expanded(
                      child: Divider(
                        color: colorScheme.outlineVariant.withValues(
                          alpha: 0.6,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                'זֶה הַכּוֹתֵב סְפָרִים וּמַשְׁאִילָן לַאֲחֵרִים',
                textAlign: TextAlign.center,
                // ui-lint: allow UIL-010 — ציטוט תורני נשאר עברי גם כשההגדרות באנגלית
                textDirection: TextDirection.rtl,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: colorScheme.onSurface,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '(כתובות נ.)',
                textAlign: TextAlign.center,
                // ui-lint: allow UIL-010 — ציטוט תורני נשאר עברי גם כשההגדרות באנגלית
                textDirection: TextDirection.rtl,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── _ZayitCredit ──────────────────────────────────────────────────────────────

/// קרדיט Zayit עם קישור לחיץ inline לאתר, מיושר לתחילת השורה.
class _ZayitCredit extends StatefulWidget {
  const _ZayitCredit();

  @override
  State<_ZayitCredit> createState() => _ZayitCreditState();
}

class _ZayitCreditState extends State<_ZayitCredit> {
  static const _url = 'https://zayitapp.com/';
  final _recognizer = TapGestureRecognizer();

  @override
  void initState() {
    super.initState();
    _recognizer.onTap = () => _launchUrl(_url);
  }

  @override
  void dispose() {
    _recognizer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Text.rich(
      TextSpan(
        style: theme.textTheme.bodySmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
        children: [
          const TextSpan(
            text:
                'Sefaria book conversion, the fuzzy search, and the library '
                'updates are powered by the technologies that drive Zayit — ',
          ),
          TextSpan(
            text: _url,
            style: TextStyle(color: colorScheme.primary),
            recognizer: _recognizer,
          ),
          const TextSpan(text: ' (licensed under GNU AGPL v3).'),
        ],
      ),
      textAlign: TextAlign.start,
      textDirection: TextDirection.ltr,
    );
  }
}

// ── _MemorialCardsGrid ────────────────────────────────────────────────────────

class _MemorialCardsGrid extends StatelessWidget {
  const _MemorialCardsGrid();

  @override
  Widget build(BuildContext context) {
    return AdaptiveRow(
      breakpoint: 400,
      spacing: 12,
      equalHeight: true,
      children: [
        _MemorialCard.donor(
          title: "לע\"נ ר' משה בן יהודה ראה ז\"ל",
          description: context.settingsText('סכום משמעותי לפיתוח התוכנה'),
        ),
        _MemorialCard.donor(
          title: "לע\"נ ר' משה ב\"ר פרץ ובנו ר' יצחק ב\"ר משה, והאשה הכשרה מרת רחל יהודית בת אליעזר",
          description: "ולהצלחת דוד ב\"ר יחזקאל ומשפחתו בתורה וביראת שמים\nתרומה גדולה ורבה לפיתוח התוכנה",
        ),
        const _MemorialCard.donation(),
      ],
    );
  }
}

/// כרטיס פנימי בתוך כרטיס ההגדרות: [AppCard] בגוון [AppCardTone.inset], עם
/// אותו מילוי, אותה מסגרת ואותם שוליים (4) שהיו ל־Card הגולמי (UI-064).
class _SurfaceCard extends StatelessWidget {
  final Widget child;
  const _SurfaceCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      tone: AppCardTone.inset,
      margin: const EdgeInsets.all(AppTokens.spaceXS),
      child: child,
    );
  }
}

/// כרטיס הנצחה — `donor` למנציח קיים, `donation` למקום פנוי עם כפתור תרומה.
class _MemorialCard extends StatelessWidget {
  final IconData icon;
  final bool dimIcon;
  final String title;
  final String? description;
  final bool showDonateButton;

  const _MemorialCard.donor({required this.title, required this.description})
    : icon = FluentIcons.fire_24_filled,
      dimIcon = false,
      showDonateButton = false;

  const _MemorialCard.donation()
    : icon = FluentIcons.heart_24_regular,
      dimIcon = true,
      title = 'מקום זה יכול להיות מונצח לע"נ יקירך',
      description = null,
      showDonateButton = true;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final iconColor = dimIcon
        ? colorScheme.primary.withValues(alpha: 0.6)
        : colorScheme.primary;
    return _SurfaceCard(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: iconColor, size: 24),
            const SizedBox(height: 6),
            Text(
              context.settingsText(title),
              textAlign: TextAlign.center,
              // הגודל מהתפקיד; המשקל המודגש נשאר כמו שהיה, כדי שהכרטיס ייראה
              // כמו לפני ההסבה (q10 Q8a).
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface,
              ),
            ),
            if (description != null) ...[
              const SizedBox(height: 4),
              Text(
                description!,
                textAlign: TextAlign.center,
                style: textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (showDonateButton) ...[
              const SizedBox(height: 8),
              const _DonationButton(),
              const SizedBox(height: AppTokens.spaceSM),
              ActionButton.neutral(
                icon: FluentIcons.info_24_regular,
                text: context.settingsText('פרטי תרומה'),
                onPressed: () => showOfflineDonationDialog(context),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ── _DonationButton ───────────────────────────────────────────────────────────

/// כפתור התרומה בנדרים+. בודק חיבור לפני הפתיחה, ובלי חיבור מציג את הוראות
/// התרומה בחלונית — במקום דפדפן שנפתח על דף שגיאה.
class _DonationButton extends StatefulWidget {
  const _DonationButton();

  @override
  State<_DonationButton> createState() => _DonationButtonState();
}

class _DonationButtonState extends State<_DonationButton> {
  bool _checkingConnection = false;

  Future<void> _onPressed() async {
    setState(() => _checkingConnection = true);
    final connectivity = await ConnectivityStatusService.instance.snapshot(
      forceRefresh: true,
    );
    if (!mounted) return;
    setState(() => _checkingConnection = false);
    if (connectivity.isOnline) {
      await _launchUrl(kNedarimDonationUrl);
    } else {
      await showOfflineDonationDialog(context);
    }
  }

  @override
  Widget build(BuildContext context) => ActionButton.recommended(
    icon: FluentIcons.payment_24_regular,
    text: 'נדרים+',
    isLoading: _checkingConnection,
    onPressed: _onPressed,
  );
}
