import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/plugins/services/plugin_new_tab_page_registry.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';

class NewTabButton extends StatelessWidget {
  const NewTabButton({super.key, this.tapTargetSize});

  final MaterialTapTargetSize? tapTargetSize;

  @override
  Widget build(BuildContext context) {
    return AppIconButton(
      size: AppIconButtonSize.small,
      tapTargetSize: tapTargetSize,
      icon: const Icon(FluentIcons.add_24_regular),
      tooltip: context.settingsText('כרטיסייה חדשה'),
      onPressed: () {
        final registry = PluginNewTabPageRegistry.instance;
        if (registry.hasActiveRegistration) {
          registry.open(
            windowKeys: AppWindowKeys.of(context),
            viewId: View.of(context).viewId,
          );
        } else {
          context.read<NavigationBloc>().add(
            const NavigateToScreen(Screen.library),
          );
        }
      },
    );
  }
}
