part of 'library_setup_dialog.dart';

/// מה נמצא בתיקיית המקור, לפי רכיב.
class _SourceComponents extends StatelessWidget {
  const _SourceComponents({required this.found, required this.existing});

  final Map<LibraryComponent, String> found;

  /// רכיבים שכבר קיימים בספרייה ויישמרו בעדכון במקום.
  final Set<LibraryComponent> existing;

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      title: context.settingsText('מה נמצא בתיקייה'),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            children: [
              for (final component in LibraryComponent.values)
                if (found[component] case final file?)
                  _ComponentRow(
                    label: _componentLabel(context, component),
                    detail: file,
                    detailLtr: true,
                    present: true,
                  )
                else if (existing.contains(component))
                  _ComponentRow(
                    label: _componentLabel(context, component),
                    detail: context.settingsText(
                      'לא נמצא בתיקייה — יישמר מהספרייה הנוכחית',
                    ),
                    present: true,
                  )
                else if (component != LibraryComponent.talmudBavli)
                  _ComponentRow(
                    label: _componentLabel(context, component),
                    detail: _missingConsequence(context, component),
                    present: false,
                    required: component == LibraryComponent.libraryDb,
                    neutral: component == LibraryComponent.searchIndex,
                  ),
            ],
          ),
        ),
      ],
    );
  }
}

/// סיכום אחרי התקנה שחסרים בה רכיבים: מה הותקן, ומה לעשות עם החסר.
class _ImportSummary extends StatelessWidget {
  const _ImportSummary({required this.report});

  final LibraryImportReport report;

  @override
  Widget build(BuildContext context) {
    final imported = [
      for (final c in LibraryComponent.values)
        if (report.imported.contains(c)) c,
    ];
    final missing = [
      for (final c in LibraryComponent.values)
        if (report.missing.contains(c)) c,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCard(
          title: context.settingsText('הותקנו'),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                children: [
                  for (final c in imported)
                    _ComponentRow(
                      label: _componentLabel(context, c),
                      detail: context.settingsText('הותקן בהצלחה'),
                      present: true,
                    ),
                ],
              ),
            ),
          ],
        ),
        SettingsCard(
          title: context.settingsText('חסרים'),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                children: [
                  for (final c in missing)
                    _ComponentRow(
                      label: _componentLabel(context, c),
                      detail: _missingRemedy(context, c),
                      present: false,
                    ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
