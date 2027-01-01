import 'package:otzaria/plugins/declarative/compiler/declarative_action_compiler.dart';
import 'package:otzaria/plugins/declarative/compiler/declarative_value_checks.dart';
import 'package:otzaria/plugins/declarative/models/declarative_program.dart';
import 'package:otzaria/plugins/declarative/models/declarative_toolbar_template.dart';
import 'package:otzaria/plugins/models/plugin_book_filter.dart';
import 'package:otzaria/plugins/models/plugin_toolbar_item.dart';
import 'package:otzaria/plugins/services/plugin_toolbar_registry.dart';

class DeclarativeToolbarTemplateCompiler {
  final Set<String> declaredPermissions;
  final Map<String, CompiledDeclarativeProgram> programs;

  const DeclarativeToolbarTemplateCompiler({
    required this.declaredPermissions,
    required this.programs,
  });

  static bool isDeclarative(Map<String, dynamic> item) =>
      item.containsKey('binding') ||
      item.containsKey('action') ||
      item.containsKey('childrenBinding');

  List<CompiledDeclarativeToolbarTemplate> compileAll(
    String pluginId,
    List<Map<String, dynamic>> items,
  ) {
    final compiled = <CompiledDeclarativeToolbarTemplate>[];
    for (var index = 0; index < items.length; index++) {
      compiled.add(_compile(pluginId, items[index], index));
    }
    if (compiled.map((item) => item.baseItem.id).toSet().length !=
        compiled.length) {
      throw const DeclarativeProgramException(
        'declarative.duplicate_toolbar_item',
        'Declarative toolbar item ids must be unique',
      );
    }
    return List.unmodifiable(compiled);
  }

  CompiledDeclarativeToolbarTemplate _compile(
    String pluginId,
    Map<String, dynamic> json,
    int index,
  ) {
    _assertValueBudget(json);
    assertOnlyKeys(json, const {
      'id',
      'type',
      'title',
      'icon',
      'contexts',
      'placement',
      'order',
      'binding',
      'action',
      'openPlugin',
      'childrenBinding',
      'when',
      ...PluginBookFilter.fields,
    }, 'toolbarItems[$index]');
    final type = json['type'] ?? 'button';
    if (type != 'button' && type != 'menu' && type != 'split') {
      throw const DeclarativeProgramException(
        'declarative.invalid_toolbar_item',
        'Declarative toolbar type must be button, menu, or split',
      );
    }
    final baseItem = _registerBaseItem(pluginId, json, type);
    final (:programId, :program, :visibleOutput) = _compileBinding(
      json,
      index,
    );

    final openPlugin = _readOpenPlugin(json, type);

    if (type != 'menu') {
      if (type == 'button' && json['childrenBinding'] != null) {
        throw const DeclarativeProgramException(
          'declarative.invalid_toolbar_item',
          'A button cannot declare childrenBinding',
        );
      }
      // כפתור שפותח את דף התוסף: binding קובע מתי הוא מוצג, והלחיצה
      // נמסרת לדף (כמו openPlugin בכפתור רגיל) — בלי פעולת host.
      if (openPlugin) {
        if (json['action'] != null) {
          throw const DeclarativeProgramException(
            'declarative.invalid_toolbar_item',
            'A button cannot declare both action and openPlugin',
          );
        }
        return CompiledDeclarativeToolbarTemplate(
          baseItem: baseItem,
          programId: programId,
          visibleOutput: visibleOutput,
          actionTemplate: null,
          childrenBinding: null,
          openPlugin: true,
        );
      }
      final action = _requiredMap(
        json['action'],
        'toolbarItems[$index].action',
      );
      _validateActionTemplate(
        action,
        program,
        referenceKey: r'$output',
      );
      return CompiledDeclarativeToolbarTemplate(
        baseItem: baseItem,
        programId: programId,
        visibleOutput: visibleOutput,
        actionTemplate: deepFreeze(action),
        childrenBinding: type == 'split'
            ? _compileChildrenBinding(json, program, index)
            : null,
      );
    }

    if (json['action'] != null) {
      throw const DeclarativeProgramException(
        'declarative.invalid_toolbar_item',
        'A menu action belongs on its children',
      );
    }
    return CompiledDeclarativeToolbarTemplate(
      baseItem: baseItem,
      programId: programId,
      visibleOutput: visibleOutput,
      actionTemplate: null,
      childrenBinding: _compileChildrenBinding(json, program, index),
    );
  }

  /// הפריט בלי ה-binding, נרשם ברישום מנותק כדי לבדוק את השדות שלו כמו פריט
  /// רגיל. לתפריט ול-split נוסף ילד זמני (`__validation__`).
  PluginToolbarItem _registerBaseItem(
    String pluginId,
    Map<String, dynamic> json,
    Object type,
  ) {
    final basePayload = <String, dynamic>{
      for (final field in const [
        'id',
        'type',
        'title',
        'icon',
        'contexts',
        'placement',
        'order',
        'when',
        ...PluginBookFilter.fields,
      ])
        if (json.containsKey(field)) field: json[field],
      if (type != 'button')
        'children': [
          {'id': '__validation__', 'title': 'validation'},
        ],
    };
    return PluginToolbarRegistry.detached().registerPayload(
      pluginId,
      basePayload,
    );
  }

  /// התוכנית שה-binding מפנה אליה, והפלט שקובע אם הפריט מוצג.
  ({
    String programId,
    CompiledDeclarativeProgram program,
    String visibleOutput,
  })
  _compileBinding(Map<String, dynamic> json, int index) {
    final binding = _requiredMap(
      json['binding'],
      'toolbarItems[$index].binding',
    );
    assertOnlyKeys(
      binding,
      const {'program', 'visibleOutput'},
      'toolbarItems[$index].binding',
    );
    final programId = _requiredString(binding['program'], 'binding.program');
    final program = programs[programId];
    if (program == null) {
      throw DeclarativeProgramException(
        'declarative.program_not_found',
        'Toolbar item references unknown program "$programId"',
      );
    }
    final visibleOutput = _outputPath(
      binding['visibleOutput'],
      program,
      'binding.visibleOutput',
    );
    return (
      programId: programId,
      program: program,
      visibleOutput: visibleOutput,
    );
  }

  /// openPlugin הוא bool, ומותר רק על כפתור.
  bool _readOpenPlugin(Map<String, dynamic> json, Object type) {
    final openPlugin = json['openPlugin'];
    if (openPlugin != null && openPlugin is! bool) {
      throw const DeclarativeProgramException(
        'declarative.invalid_toolbar_item',
        'openPlugin must be a bool',
      );
    }
    if (openPlugin == true && type != 'button') {
      throw const DeclarativeProgramException(
        'declarative.invalid_toolbar_item',
        'openPlugin is only allowed on a button',
      );
    }
    return openPlugin == true;
  }

  CompiledDeclarativeChildrenBinding _compileChildrenBinding(
    Map<String, dynamic> json,
    CompiledDeclarativeProgram program,
    int index,
  ) {
    final children = _requiredMap(
      json['childrenBinding'],
      'toolbarItems[$index].childrenBinding',
    );
    assertOnlyKeys(
      children,
      const {'itemsOutput', 'itemTemplate', 'maxItems'},
      'toolbarItems[$index].childrenBinding',
    );
    final itemsOutput = _outputPath(
      children['itemsOutput'],
      program,
      'childrenBinding.itemsOutput',
    );
    final maxItems = children['maxItems'] ?? 20;
    if (maxItems is! int || maxItems < 1 || maxItems > 20) {
      throw const DeclarativeProgramException(
        'declarative.invalid_toolbar_item',
        'childrenBinding.maxItems must be between 1 and 20',
      );
    }
    final itemTemplate = _requiredMap(
      children['itemTemplate'],
      'childrenBinding.itemTemplate',
    );
    assertOnlyKeys(
      itemTemplate,
      const {'id', 'title', 'icon', 'action'},
      'childrenBinding.itemTemplate',
    );
    for (final required in const ['id', 'title', 'action']) {
      if (!itemTemplate.containsKey(required)) {
        throw DeclarativeProgramException(
          'declarative.invalid_toolbar_item',
          'childrenBinding.itemTemplate requires "$required"',
        );
      }
    }
    _validateExpression(itemTemplate['id'], program, r'$item', depth: 0);
    _validateExpression(itemTemplate['title'], program, r'$item', depth: 0);
    if (itemTemplate['icon'] != null) {
      _validateExpression(itemTemplate['icon'], program, r'$item', depth: 0);
    }
    _validateActionTemplate(
      _requiredMap(itemTemplate['action'], 'itemTemplate.action'),
      program,
      referenceKey: r'$item',
    );
    return CompiledDeclarativeChildrenBinding(
      itemsOutput: itemsOutput,
      itemTemplate: deepFreeze(itemTemplate),
      maxItems: maxItems,
    );
  }

  void _validateActionTemplate(
    Map<String, dynamic> action,
    CompiledDeclarativeProgram program, {
    required String referenceKey,
  }) {
    assertOnlyKeys(action, const {'type', 'args'}, 'action');
    final type = _requiredString(action['type'], 'action.type');
    final definition = DeclarativeActionCompiler.requireActionDefinition(
      type,
      declaredPermissions: declaredPermissions,
    );
    final args = _requiredMap(action['args'], 'action.args');
    DeclarativeActionCompiler.assertActionArgs(definition, args);
    _validateExpression(args, program, referenceKey, depth: 0);
  }

  void _validateExpression(
    Object? value,
    CompiledDeclarativeProgram program,
    String referenceKey, {
    required int depth,
  }) {
    if (depth > 10) {
      throw const DeclarativeProgramException(
        'declarative.value_too_large',
        'Toolbar expression is too deeply nested',
      );
    }
    if (value is Map) {
      final map = _requiredMap(value, 'expression');
      final special = map.keys.where((key) => key.startsWith(r'$')).toList();
      if (special.isNotEmpty) {
        if (map.length != 1) {
          throw const DeclarativeProgramException(
            'declarative.invalid_reference',
            'A toolbar reference must contain one field',
          );
        }
        final key = special.single;
        if (key == r'$literal') {
          _validateLiteral(map[key], depth: depth + 1);
          return;
        }
        if (key == r'$concat') {
          final parts = _requiredList(map[key], r'$concat');
          if (parts.isEmpty || parts.length > 8) {
            throw const DeclarativeProgramException(
              'declarative.invalid_reference',
              r'$concat must contain 1 to 8 parts',
            );
          }
          for (final part in parts) {
            _validateExpression(
              part,
              program,
              referenceKey,
              depth: depth + 1,
            );
          }
          return;
        }
        if (key != referenceKey) {
          throw DeclarativeProgramException(
            'declarative.invalid_reference',
            'Only "$referenceKey" is allowed in this toolbar template',
          );
        }
        final path = _requiredString(map[key], key);
        if (referenceKey == r'$output') {
          _assertOutputPath(path, program, key);
        } else {
          referencePathParts(path, key);
        }
        return;
      }
      for (final entry in map.entries) {
        _validateExpression(
          entry.value,
          program,
          referenceKey,
          depth: depth + 1,
        );
      }
      return;
    }
    if (value is List) {
      if (value.length > 20) {
        throw const DeclarativeProgramException(
          'declarative.value_too_large',
          'Toolbar expression lists are limited to 20 values',
        );
      }
      for (final item in value) {
        _validateExpression(
          item,
          program,
          referenceKey,
          depth: depth + 1,
        );
      }
      return;
    }
    _validateScalar(value, 'expression');
  }

  String _outputPath(
    Object? value,
    CompiledDeclarativeProgram program,
    String context,
  ) {
    final path = _requiredString(value, context);
    _assertOutputPath(path, program, context);
    return path;
  }

  void _assertOutputPath(
    String path,
    CompiledDeclarativeProgram program,
    String context,
  ) {
    final parts = referencePathParts(path, context);
    if (!program.outputs.containsKey(parts.first)) {
      throw DeclarativeProgramException(
        'declarative.output_not_found',
        'Program "${program.id}" has no output "${parts.first}"',
      );
    }
  }

  void _validateLiteral(Object? value, {required int depth}) {
    if (depth > 10) {
      throw const DeclarativeProgramException(
        'declarative.value_too_large',
        'Toolbar literal is too deeply nested',
      );
    }
    if (value is Map) {
      final map = _requiredMap(value, 'literal');
      for (final child in map.values) {
        _validateLiteral(child, depth: depth + 1);
      }
      return;
    }
    if (value is List) {
      for (final child in value) {
        _validateLiteral(child, depth: depth + 1);
      }
      return;
    }
    _validateScalar(value, 'literal');
  }

  void _validateScalar(Object? value, String context) {
    if (value == null || value is num || value is bool) return;
    if (value is String && value.length <= 4096 && !hasControlChars(value)) {
      return;
    }
    throw DeclarativeProgramException(
      'declarative.invalid_value',
      '$context must contain small JSON values only',
    );
  }

  void _assertValueBudget(Object? value) {
    var nodes = 0;
    void visit(Object? current, int depth) {
      nodes++;
      if (nodes > 256 || depth > 10) {
        throw const DeclarativeProgramException(
          'declarative.value_too_large',
          'Toolbar templates are limited in size and nesting depth',
        );
      }
      if (current is Map) {
        if (current.length > 20) {
          throw const DeclarativeProgramException(
            'declarative.value_too_large',
            'Toolbar objects are limited to 20 fields',
          );
        }
        for (final entry in current.entries) {
          visit(entry.key, depth + 1);
          visit(entry.value, depth + 1);
        }
      } else if (current is List) {
        if (current.length > 20) {
          throw const DeclarativeProgramException(
            'declarative.value_too_large',
            'Toolbar lists are limited to 20 values',
          );
        }
        for (final child in current) {
          visit(child, depth + 1);
        }
      }
    }

    visit(value, 0);
  }

  Map<String, dynamic> _requiredMap(Object? value, String context) =>
      requiredMap(value, context, code: 'declarative.invalid_toolbar_item');

  List<dynamic> _requiredList(Object? value, String context) =>
      requiredList(value, context, code: 'declarative.invalid_toolbar_item');

  String _requiredString(Object? value, String context) {
    if (value is! String || value.isEmpty || value.length > 4096) {
      throw DeclarativeProgramException(
        'declarative.invalid_toolbar_item',
        '$context must be a non-empty string',
      );
    }
    return value;
  }
}
