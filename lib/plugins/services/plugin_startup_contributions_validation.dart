part of 'plugin_extended_validator.dart';

/// ולידציית contributes.startup: סכימה (דרך אותם parsers של ה-runtime),
/// הרשאות נדרשות וגרסת מינימום.
void _validateStartupContributions(
  PluginManifest manifest,
  Map<String, dynamic> manifestJson,
  Set<String> declaredPermissions,
  List<String> errors,
  List<String> warnings,
) {
  final contributes = manifestJson['contributes'];
  final startupRaw = contributes is Map ? contributes['startup'] : null;
  if (startupRaw == null) return;
  if (startupRaw is! Map) {
    errors.add('contributes.startup חייב להיות אובייקט');
    return;
  }
  final startupMap = Map<String, dynamic>.from(startupRaw);

  // בדיקות טיפוס על ה-JSON הגולמי: הפרסינג במודל סובלני (מדלג על ערכים
  // שגויים), ולכן טיפוס שגוי חייב להתגלות כאן ולא להיעלם בשקט.
  var hasTypeErrors = false;
  void checkListField(
    String field,
    bool Function(Object?) elementOk,
    String elementDescription,
  ) {
    final value = startupMap[field];
    if (value == null) return;
    if (value is! List) {
      errors.add('contributes.startup.$field חייב להיות מערך');
      hasTypeErrors = true;
      return;
    }
    if (value.any((element) => !elementOk(element))) {
      errors.add(
        'contributes.startup.$field מכיל ערך שאינו $elementDescription',
      );
      hasTypeErrors = true;
    }
  }

  checkListField('toolbarItems', (e) => e is Map, 'אובייקט');
  checkListField('contextMenuItems', (e) => e is Map, 'אובייקט');
  checkListField('publishedData', (e) => e is Map, 'אובייקט');
  checkListField('programs', (e) => e is Map, 'אובייקט');
  checkListField('searchDialogItems', (e) => e is Map, 'אובייקט');
  checkListField('searchFieldActions', (e) => e is Map, 'אובייקט');
  checkListField('externalEditions', (e) => e is Map, 'אובייקט');
  checkListField('libraryBooks', (e) => e is Map, 'אובייקט');
  checkListField(
    'activationEvents',
    (e) => e is String || (e is Map && e['topic'] is String),
    'מחרוזת או אובייקט עם topic',
  );
  final rawEvents = startupMap['activationEvents'];
  if (rawEvents is List) {
    for (final entry in rawEvents.whereType<Map>()) {
      final unknown = entry.keys.where(
        (key) => key != 'topic' && key != 'when',
      );
      if (unknown.isEmpty) continue;
      errors.add(
        'contributes.startup.activationEvents: שדה לא מוכר '
        '"${unknown.first}" (מותרים topic ו-when בלבד)',
      );
      hasTypeErrors = true;
    }
  }
  final keepAliveRaw = startupMap['keepAlive'];
  if (keepAliveRaw != null && keepAliveRaw is! bool) {
    errors.add('contributes.startup.keepAlive חייב להיות bool');
    hasTypeErrors = true;
  }
  if (hasTypeErrors) return;

  final startup = manifest.startup;
  if (startup == null) return;
  if (startup.keepAlive && !startup.hasInitialActivationTrigger) {
    errors.add(
      'contributes.startup.keepAlive דורש פקד או אירוע שמפעיל מנוע רקע',
    );
    return;
  }
  if (startup.isEmpty) {
    warnings.add('contributes.startup ריק — הסר אותו או הוסף תרומות');
    return;
  }

  if (!declaredPermissions.contains(pluginStartupContributionsPermission)) {
    errors.add(
      'contributes.startup דורש את ההרשאה '
      '"$pluginStartupContributionsPermission" ב-manifest',
    );
  }
  try {
    if (PluginVersionUtils.compareCoreVersions(
          PluginExtendedValidator._startupContributionsMinVersion,
          manifest.minAppVersion,
        ) >
        0) {
      errors.add(
        'contributes.startup נתמך החל מגרסה '
        '${PluginExtendedValidator._startupContributionsMinVersion}, אך minAppVersion שהוצהר הוא '
        '${manifest.minAppVersion}. עדכן את minAppVersion',
      );
    }
  } on PluginVersionFormatException {
    // minAppVersion לא חוקי — נתפס ב-PluginManifestValidator.
  }

  PluginExtendedValidator._validateWhenConditions(
    manifest,
    startup,
    startupMap,
    errors,
  );

  if (startup.toolbarItems.isNotEmpty) {
    final hasDeclarativeItems = startup.toolbarItems.any(
      DeclarativeToolbarTemplateCompiler.isDeclarative,
    );
    if (!declaredPermissions.contains('reader.toolbar')) {
      final message =
          'contributes.startup.toolbarItems דורש את ההרשאה "reader.toolbar" '
          'שלא הוכרזה ב-manifest';
      if (hasDeclarativeItems) {
        errors.add(message);
      } else {
        warnings.add(message);
      }
    }
    if (startup.toolbarItems.length >
        PluginToolbarRegistry.maxTopLevelItemsPerPlugin) {
      errors.add(
        'contributes.startup.toolbarItems מוגבל ל-'
        '${PluginToolbarRegistry.maxTopLevelItemsPerPlugin} פריטים',
      );
    }
    final toolbarIds = startup.toolbarItems
        .map((item) => item['id'])
        .whereType<String>()
        .toList();
    if (toolbarIds.toSet().length != toolbarIds.length) {
      errors.add('contributes.startup.toolbarItems מכיל מזהה כפול');
    }
    PluginExtendedValidator._validateNewTabItems(
      manifest,
      'toolbarItems',
      startup.toolbarItems,
      errors,
    );
    PluginExtendedValidator._validateBookFilters(
      manifest,
      'toolbarItems',
      startup.toolbarItems,
      errors,
      warnings,
    );
    final registry = PluginToolbarRegistry.detached();
    for (final item in startup.toolbarItems.where(
      (item) => !DeclarativeToolbarTemplateCompiler.isDeclarative(item),
    )) {
      try {
        registry.registerPayload(manifest.id, item);
      } catch (e) {
        errors.add('contributes.startup.toolbarItems לא תקין: $e');
      }
    }
  }

  if (startup.contextMenuItems.isNotEmpty) {
    if (!declaredPermissions.contains('reader.context_menu')) {
      warnings.add(
        'contributes.startup.contextMenuItems דורש את ההרשאה '
        '"reader.context_menu" שלא הוכרזה ב-manifest',
      );
    }
    PluginExtendedValidator._validateNewTabItems(
      manifest,
      'contextMenuItems',
      startup.contextMenuItems,
      errors,
    );
    PluginExtendedValidator._validateBookFilters(
      manifest,
      'contextMenuItems',
      startup.contextMenuItems,
      errors,
      warnings,
    );
    final registry = ContextMenuRegistry.detached();
    for (final item in startup.contextMenuItems) {
      try {
        registry.registerPayload(manifest.id, item);
      } catch (e) {
        errors.add('contributes.startup.contextMenuItems לא תקין: $e');
      }
    }
    PluginExtendedValidator._validateContextMenuActions(
      manifest,
      startup.contextMenuItems,
      declaredPermissions,
      errors,
    );
  }

  if (startup.publishedData.isNotEmpty) {
    if (!declaredPermissions.contains('published_data.write')) {
      warnings.add(
        'contributes.startup.publishedData דורש את ההרשאה '
        '"published_data.write" שלא הוכרזה ב-manifest',
      );
    }
    for (final record in startup.publishedData) {
      final type = record['type'];
      final key = record['key'];
      final scope = record['scope'];
      if (type is! String ||
          type.isEmpty ||
          key is! String ||
          key.isEmpty ||
          record['payload'] == null ||
          (scope != null && scope is! String)) {
        errors.add(
          'רשומת contributes.startup.publishedData חייבת לכלול type, key '
          'ו-payload (ו-scope מחרוזת אם צוין): ${jsonEncode(record)}',
        );
      }
    }
  }

  if (startup.searchDialogItems.isNotEmpty) {
    if (!declaredPermissions.contains('search.dialog')) {
      errors.add(
        'contributes.startup.searchDialogItems דורש את ההרשאה '
        '"search.dialog" שלא הוכרזה ב-manifest',
      );
    }
    if (startup.searchDialogItems.length >
        PluginSearchDialogItem.maxItemsPerPlugin) {
      errors.add(
        'contributes.startup.searchDialogItems מוגבל ל-'
        '${PluginSearchDialogItem.maxItemsPerPlugin} פריטים',
      );
    }
    if (startup.searchDialogItems.any(
      (item) => item['openPluginOnSubmit'] == true,
    )) {
      try {
        if (PluginVersionUtils.compareCoreVersions(
              PluginExtendedValidator._searchSubmitRoutingMinVersion,
              manifest.minAppVersion,
            ) >
            0) {
          errors.add(
            'openPluginOnSubmit נתמך החל מגרסה '
            '${PluginExtendedValidator._searchSubmitRoutingMinVersion}, אך minAppVersion שהוצהר הוא '
            '${manifest.minAppVersion}. עדכן את minAppVersion',
          );
        }
      } on PluginVersionFormatException {
        // minAppVersion נבדק ב-PluginManifestValidator.
      }
    }
    if (startup.searchDialogItems.any(
      (item) => item['resultsAction'] != null,
    )) {
      try {
        if (PluginVersionUtils.compareCoreVersions(
              PluginExtendedValidator._searchResultsActionMinVersion,
              manifest.minAppVersion,
            ) >
            0) {
          errors.add(
            'resultsAction נתמך החל מגרסה '
            '${PluginExtendedValidator._searchResultsActionMinVersion}, אך minAppVersion שהוצהר הוא '
            '${manifest.minAppVersion}. עדכן את minAppVersion',
          );
        }
      } on PluginVersionFormatException {
        // minAppVersion נבדק ב-PluginManifestValidator.
      }
    }
    if (startup.searchDialogItems.any(
      (item) => item.containsKey('resultsActionIcon'),
    )) {
      PluginExtendedValidator._requireMinVersion(
        manifest,
        PluginExtendedValidator._searchResultsActionIconMinVersion,
        'searchDialogItems: resultsActionIcon',
        errors,
      );
    }
    if (startup.searchDialogItems.any(
      (item) => item['type'] == 'switch' || item.containsKey('persist'),
    )) {
      PluginExtendedValidator._requireMinVersion(
        manifest,
        PluginExtendedValidator._searchUiOptionsMinVersion,
        'searchDialogItems: type "switch" ו-persist',
        errors,
      );
    }
    PluginExtendedValidator._validateBookFilters(
      manifest,
      'searchDialogItems',
      startup.searchDialogItems,
      errors,
      warnings,
      keysRequireVersion: true,
    );
    final itemIds = <String>{};
    for (final item in startup.searchDialogItems) {
      try {
        final parsed = PluginSearchDialogItem.fromPayload(item);
        if (!itemIds.add(parsed.id)) {
          errors.add('contributes.startup.searchDialogItems מכיל מזהה כפול');
        }
        final icon = parsed.resultsActionIcon;
        if (icon != null && pluginIconFromName(icon) == null) {
          warnings.add(
            'contributes.startup.searchDialogItems: האייקון "$icon" אינו '
            'מוכר',
          );
        }
      } on PluginSearchDialogItemException catch (error) {
        errors.add('contributes.startup.searchDialogItems לא תקין: $error');
      }
    }
  }

  if (startup.searchFieldActions.isNotEmpty) {
    PluginExtendedValidator._validateSearchFieldActions(
      manifest,
      startup,
      declaredPermissions,
      errors,
      warnings,
    );
  }

  if (startup.externalEditions.isNotEmpty) {
    for (final permission in const ['database.read', 'library.books.read']) {
      if (!declaredPermissions.contains(permission)) {
        errors.add(
          'contributes.startup.externalEditions דורש את ההרשאה '
          '"$permission" ב-manifest',
        );
      }
    }
    if (startup.externalEditions.length >
        PluginExternalEditionsRegistry.maxItemsPerPlugin) {
      errors.add(
        'contributes.startup.externalEditions מוגבל ל-'
        '${PluginExternalEditionsRegistry.maxItemsPerPlugin} תרומות',
      );
    }
    try {
      if (PluginVersionUtils.compareCoreVersions(
            PluginExtendedValidator._externalEditionsMinVersion,
            manifest.minAppVersion,
          ) >
          0) {
        errors.add(
          'contributes.startup.externalEditions נתמך החל מגרסה '
          '${PluginExtendedValidator._externalEditionsMinVersion}, אך minAppVersion שהוצהר הוא '
          '${manifest.minAppVersion}',
        );
      }
    } on PluginVersionFormatException {
      // minAppVersion נבדק ב-PluginManifestValidator.
    }
    final declaredSourceIds = {
      for (final source in manifest.databaseSources)
        if (source['id'] is String) source['id'] as String,
    };
    final editionIds = <String>{};
    for (final item in startup.externalEditions) {
      try {
        final parsed = PluginExternalEditionsRegistry.parsePayload(
          item,
          declaredSourceIds: declaredSourceIds,
        );
        if (!editionIds.add(parsed.id)) {
          errors.add('contributes.startup.externalEditions מכיל מזהה כפול');
        }
      } on PluginExternalEditionsException catch (error) {
        errors.add('contributes.startup.externalEditions לא תקין: $error');
      }
    }
  }

  if (startup.libraryBooks.isNotEmpty) {
    PluginExtendedValidator._validateLibraryBooks(
      manifest,
      startup,
      declaredPermissions,
      errors,
    );
  }

  final compiledPrograms = <String, CompiledDeclarativeProgram>{};
  if (startup.programs.isNotEmpty) {
    if (startup.programs.length > 8) {
      errors.add('contributes.startup.programs מוגבל ל-8 תכניות');
    }
    try {
      if (PluginVersionUtils.compareCoreVersions(
            PluginExtendedValidator._declarativeProgramsMinVersion,
            manifest.minAppVersion,
          ) >
          0) {
        errors.add(
          'contributes.startup.programs נתמך החל מגרסה '
          '${PluginExtendedValidator._declarativeProgramsMinVersion}, אך minAppVersion שהוצהר הוא '
          '${manifest.minAppVersion}',
        );
      }
    } on PluginVersionFormatException {
      // minAppVersion נבדק ב-PluginManifestValidator.
    }
    final usedCommandTypes = <String>{
      for (final program in startup.programs)
        if (program['commands'] case final List commands)
          for (final command in commands.whereType<Map>())
            if (command['type'] case final String type) type,
    };
    for (final entry in PluginExtendedValidator._commandMinVersions.entries) {
      if (!usedCommandTypes.contains(entry.key)) continue;
      try {
        if (PluginVersionUtils.compareCoreVersions(
              entry.value,
              manifest.minAppVersion,
            ) >
            0) {
          errors.add(
            '${entry.key} נתמכת החל מגרסה ${entry.value}, אך '
            'minAppVersion שהוצהר הוא ${manifest.minAppVersion}',
          );
        }
      } on PluginVersionFormatException {
        // minAppVersion נבדק ב-PluginManifestValidator.
      }
    }
    final sourceIds = {
      for (final source in manifest.databaseSources)
        if (source['id'] is String) source['id'] as String,
    };
    final compiler = DeclarativeProgramCompiler(
      declaredPermissions: declaredPermissions,
      declaredSourceIds: sourceIds,
    );
    final programIds = <String>{};
    for (final program in startup.programs) {
      try {
        final compiled = compiler.compile(program);
        if (!programIds.add(compiled.id)) {
          errors.add(
            'contributes.startup.programs מכיל מזהה כפול: ${compiled.id}',
          );
        } else {
          compiledPrograms[compiled.id] = compiled;
        }
      } on DeclarativeProgramException catch (error) {
        errors.add('contributes.startup.programs לא תקין: $error');
      }
    }
  }

  final declarativeToolbarItems = startup.toolbarItems
      .where(DeclarativeToolbarTemplateCompiler.isDeclarative)
      .toList();
  if (declarativeToolbarItems.isNotEmpty) {
    if (declarativeToolbarItems.any(
      (item) => item.containsKey('openPlugin'),
    )) {
      try {
        if (PluginVersionUtils.compareCoreVersions(
              PluginExtendedValidator._boundToolbarOpenPluginMinVersion,
              manifest.minAppVersion,
            ) >
            0) {
          errors.add(
            'openPlugin בפקד קשור נתמך החל מגרסה '
            '${PluginExtendedValidator._boundToolbarOpenPluginMinVersion}, אך minAppVersion שהוצהר הוא '
            '${manifest.minAppVersion}. עדכן את minAppVersion',
          );
        }
      } on PluginVersionFormatException {
        // minAppVersion נבדק ב-PluginManifestValidator.
      }
    }
    final usedActionTypes = <String>{
      for (final item in declarativeToolbarItems) ...[
        if (item['action'] case {'type': final String type}) type,
        if (item['childrenBinding'] case {
          'itemTemplate': {'action': {'type': final String type}},
        })
          type,
      ],
    };
    for (final entry in PluginExtendedValidator._actionMinVersions.entries) {
      if (!usedActionTypes.contains(entry.key)) continue;
      try {
        if (PluginVersionUtils.compareCoreVersions(
              entry.value,
              manifest.minAppVersion,
            ) >
            0) {
          errors.add(
            '${entry.key} נתמכת החל מגרסה ${entry.value}, אך '
            'minAppVersion שהוצהר הוא ${manifest.minAppVersion}',
          );
        }
      } on PluginVersionFormatException {
        // minAppVersion נבדק ב-PluginManifestValidator.
      }
    }
    try {
      DeclarativeToolbarTemplateCompiler(
        declaredPermissions: declaredPermissions,
        programs: compiledPrograms,
      ).compileAll(manifest.id, declarativeToolbarItems);
    } on DeclarativeProgramException catch (error) {
      errors.add('contributes.startup.toolbarItems לא תקין: $error');
    } on PluginToolbarException catch (error) {
      errors.add('contributes.startup.toolbarItems לא תקין: $error');
    }
  }

  if (startup.activationEvents.isNotEmpty &&
      !declaredPermissions.contains(pluginRunOnStartupPermission)) {
    warnings.add(
      'contributes.startup.activationEvents מדליק את מנוע התוסף בלי כניסה '
      'לדף שלו, ולכן דורש גם את ההרשאה "$pluginRunOnStartupPermission" '
      'שלא הוכרזה ב-manifest',
    );
  }
  if (startup.keepAlive) {
    if (!declaredPermissions.contains(pluginRunOnStartupPermission)) {
      errors.add(
        'contributes.startup.keepAlive דורש את ההרשאה '
        '"$pluginRunOnStartupPermission"',
      );
    }
    if (!declaredPermissions.contains(pluginBackgroundKeepAlivePermission)) {
      errors.add(
        'contributes.startup.keepAlive דורש את ההרשאה '
        '"$pluginBackgroundKeepAlivePermission"',
      );
    }
  } else if (declaredPermissions.contains(
    pluginBackgroundKeepAlivePermission,
  )) {
    warnings.add(
      'ההרשאה "$pluginBackgroundKeepAlivePermission" הוצהרה ללא '
      'contributes.startup.keepAlive: true',
    );
  }
  for (final topic in startup.activationEvents) {
    if (topic == PluginStartupContributions.startupActivationTopic) continue;
    if (!_knownEvents.contains(topic)) {
      warnings.add(
        'contributes.startup.activationEvents — נושא לא מוכר: $topic',
      );
      continue;
    }
    final permission = 'events.subscribe:$topic';
    if (pluginValidPermissions.contains(permission) &&
        !declaredPermissions.contains(permission)) {
      warnings.add(
        'activation event "$topic" דורש את ההרשאה "$permission" '
        'שלא הוכרזה ב-manifest',
      );
    }
  }
}
