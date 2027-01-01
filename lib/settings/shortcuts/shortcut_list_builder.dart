import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/services/plugin_shortcut_registry.dart';
import 'package:otzaria/settings/engine/settings_engine_exports.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/shortcuts/shortcut_list_model.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';

/// בונה מחדש בכל שינוי של קיצור, של קיצור דינמי או של התוספים, עם קריאה אחת
/// של כל הערכים.
class ShortcutListBuilder extends StatelessWidget {
  const ShortcutListBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, ShortcutListModel model) builder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      PluginShortcutRegistry.instance,
      DynamicShortcutRegistry.instance,
    ]),
    builder: (context, _) => BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (previous, current) => previous.shortcuts != current.shortcuts,
      builder: (context, _) {
        final plugins = context.watch<PluginSystemBloc?>()?.state;
        return builder(
          context,
          ShortcutListModel.read(
            language: SettingsTextScope.languageOf(context),
            plugins: plugins is PluginSystemLoaded
                ? [
                    for (final plugin in plugins.plugins)
                      if (plugin.enabled) plugin,
                  ]
                : const <InstalledPlugin>[],
          ),
        );
      },
    ),
  );
}
