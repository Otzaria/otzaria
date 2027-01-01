part of 'custom_folders_panel.dart';

/// ייבוא ידני של דורות וקישורים מקבצי CSV/JSON שהמשתמש בוחר, ומחיקת כל
/// המיובא. הייבוא קבוע (לא תלוי בנוכחות הקבצים) ומצטבר בדריסה.
class UserContentImportTile extends StatefulWidget {
  const UserContentImportTile({super.key});

  @override
  State<UserContentImportTile> createState() => _UserContentImportTileState();
}

class _UserContentImportTileState extends State<UserContentImportTile> {
  @override
  void initState() {
    super.initState();
    // כדי ש"נקה הכל" יידע אם יש מה למחוק.
    context.read<CustomFoldersBloc>().add(const LoadUserImportFiles());
  }

  Future<void> _import(BuildContext context) async {
    final bloc = context.read<CustomFoldersBloc>();
    final files =
        (await withFilePickerOwner(
          context,
          (picker) => picker.pickFiles(
            type: FileType.custom,
            allowedExtensions: const ['csv', 'json'],
            windowsOptions: modalWindowsOptions(context),
            linuxOptions: kModalLinuxOptions,
          ),
          directoryPurpose: 'custom-folders.import',
        )) ??
        [];
    final paths = files.map((f) => f.path).whereType<String>().toList();
    if (paths.isEmpty) return;
    bloc.add(ImportUserContentFiles(paths));
  }

  Future<void> _clear(BuildContext context) async {
    final bloc = context.read<CustomFoldersBloc>();
    final confirmed = await showWarningDialog(
      context: context,
      title: context.settingsText('למחוק את הנתונים המיובאים?'),
      content: context.settingsText(
        'פעולה זו תמחק את כל הדורות, הקישורים, הכותרות והגרסאות שיובאו לתוכנה.',
      ),
      subtitle: context.settingsText(
        'הספרים עצמם לא יימחקו, וגם לא נתונים מקבצים שבתיקיות הספרים.',
      ),
      confirmText: context.settingsText('מחק'),
    );
    if (confirmed == true) bloc.add(const ClearUserContent());
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<CustomFoldersBloc, CustomFoldersState>(
      buildWhen: (p, c) =>
          p.isSyncing != c.isSyncing || p.hasUserContent != c.hasUserContent,
      builder: (context, state) {
        final isSyncing =
            state.isSyncing || DatabaseLibraryProvider.operationQueue.isBusy;
        return SettingsActionTile.text(
          icon: FluentIcons.arrow_import_24_regular,
          title: context.settingsText('ייבוא נתונים'),
          subtitle: context.settingsText(
            'בחר קובצי "דורות.csv", "כותרות.csv", "גרסאות.csv", '
            '"<שם הספר>.links.csv" או קובצי קישורים של אוצריא '
            '("<שם הספר>_links.json") והם יכנסו לספרייה. '
            'ייבוא חוזר מעדכן ערכים קיימים ומוסיף חדשים. עמודות "כותרות.csv": '
            'ספר, מבנה, רמה, כותרת, שורה או טקסט; "רמה" 2 ומעלה יוצרת '
            'כותרות משנה.',
          ),
          actions: [
            ActionButton.warningSoft(
              text: context.settingsText('נקה הכל'),
              onPressed: isSyncing || !state.hasUserContent
                  ? null
                  : () => _clear(context),
            ),
            ActionButton.neutral(
              text: context.settingsText('ניהול קבצים'),
              icon: OtzariaIcons.document_bullet_list_24_regular,
              onPressed: isSyncing
                  ? null
                  : () => UserImportFilesDialog.show(context),
            ),
            ActionButton.recommended(
              text: context.settingsText('ייבוא נתונים'),
              icon: FluentIcons.arrow_import_24_regular,
              onPressed: isSyncing ? null : () => _import(context),
              isLoading: isSyncing,
            ),
          ],
        );
      },
    );
  }
}
