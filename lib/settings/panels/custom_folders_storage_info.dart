part of 'custom_folders_panel.dart';

/// שורה בכרטיס של דיאלוג "הצגה או הוספה של הקבצים": אייקון בתחילת השורה,
/// כותרת ומתחתיה הסבר, ואם יש — קבצים, כל אחד בשורה משלו. הריפוד כשל
/// [SettingsActionTile].
class _StorageInfoItem extends StatelessWidget {
  const _StorageInfoItem({
    required this.icon,
    required this.title,
    required this.description,
    this.files = const [],
  });

  final IconData icon;
  final String title;
  final String description;
  final List<Widget> files;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTokens.spaceMD,
        vertical: AppTokens.spaceSMD,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: AppTokens.iconMD, color: cs.primary),
          const SizedBox(width: AppTokens.spaceSMD),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppTokens.space2XS,
              children: [
                Text(title, style: theme.textTheme.titleSmall),
                Text(
                  description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                if (files.isNotEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      top: AppTokens.spaceXS,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: AppTokens.spaceSM,
                      children: files,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// קובץ בתוך [_StorageInfoItem]: שם או שמות הקובץ כיחידות LTR, ומתחתם מה
/// הקובץ עושה.
class _StorageInfoFile extends StatelessWidget {
  const _StorageInfoFile({required this.names, required this.description});

  final List<String> names;
  final String description;

  /// RLI..PDI סביב כל רצף עברית: בלי זה, שם עם כמה מקטעים עבריים
  /// ("<שם הספר>.כותרות.csv") נקרא בסדר הפוך גם בתוך טקסט LTR.
  static final RegExp _hebrewRun = RegExp(
    r'[\u0590-\u05FF]+(?: [\u0590-\u05FF]+)*',
  );

  static String isolateHebrew(String name) =>
      name.replaceAllMapped(_hebrewRun, (m) => '\u2067${m[0]}\u2069');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppTokens.space2XS,
      children: [
        for (final name in names)
          Text(
            isolateHebrew(name),
            textDirection: TextDirection.ltr,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontFamily: AppTextStyles.monospaceFamily,
              color: cs.onSurface,
            ),
          ),
        Text(
          description,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
