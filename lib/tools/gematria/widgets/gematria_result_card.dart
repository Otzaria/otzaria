import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/gematria/models/gematria_search_result.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/copy_feedback.dart';
import 'package:otzaria/widgets/layout/tool_result_card_shell.dart';

class GematriaResultCard extends StatelessWidget {
  final int number;
  final GematriaSearchResult result;

  const GematriaResultCard({
    super.key,
    required this.number,
    required this.result,
  });

  Future<bool> _copy() => CopyUtils.copyPlainTextToClipboard(
    '${result.internalPath}\n${result.preview}',
  );

  void _navigate(BuildContext context) {
    final book = TextBook(title: result.bookTitle);
    openBook(
      context,
      book,
      result.data.line - 1,
      result.preview,
      ignoreHistory: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ToolResultCardShell(
      child: BlocBuilder<SettingsBloc, SettingsState>(
        builder: (context, state) {
          String holy(String text) => state.replaceHolyNames
              ? utils.replaceHolyNames(text, style: state.holyNameStyle)
              : text;
          final displayPath = holy(
            result.internalPath.isNotEmpty
                ? result.internalPath
                : result.bookTitle,
          );
          final displayText = holy(result.preview);
          final before = holy(result.data.contextBefore);
          final after = holy(result.data.contextAfter);
          final faded = TextStyle(color: cs.onSurface.withValues(alpha: 0.45));

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _NumberBadge(number: number),
                  const SizedBox(width: AppTokens.spaceSM),
                  Expanded(
                    child: Text(
                      displayPath,
                      style: TextStyle(
                        fontSize: AppTokens.fontMD,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppTokens.spaceSM),
                  CopyFeedbackBuilder(
                    copyIdentity: (result.internalPath, result.preview),
                    onCopy: _copy,
                    builder: (context, icon, onPressed) => SecondaryIconButton(
                      icon: icon,
                      tooltip: 'העתק',
                      onPressed: onPressed!,
                    ),
                  ),
                  const SizedBox(width: AppTokens.spaceXS),
                  PrimaryIconButton(onPressed: () => _navigate(context)),
                ],
              ),
              if (result.preview.isNotEmpty) ...[
                const SizedBox(height: AppTokens.spaceSM),
                Text.rich(
                  TextSpan(
                    style: AppFonts.taamimSafeStyle(
                      TextStyle(
                        fontSize: state.fontSize,
                        fontFamily: AppFonts.renderFontFamily(state.fontFamily),
                        color: cs.onSurface,
                        height: 1.4,
                      ),
                      '$before$displayText$after',
                    ),
                    children: [
                      if (before.isNotEmpty)
                        TextSpan(text: '$before ', style: faded),
                      TextSpan(
                        text: displayText,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      if (after.isNotEmpty)
                        TextSpan(text: ' $after', style: faded),
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _NumberBadge extends StatelessWidget {
  final int number;

  const _NumberBadge({required this.number});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // הגובה והרוחב גדלים עם הגדלת הטקסט, כדי שהספרות יישארו בתוך הריבוע.
    final height = math.max(
      26.0,
      MediaQuery.textScalerOf(context).scale(AppTokens.fontSM) * 1.5,
    );
    return Container(
      constraints: const BoxConstraints(minWidth: 26),
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: AppTokens.spaceXS),
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        borderRadius: AppTokens.borderRadiusAll,
      ),
      child: Center(
        widthFactor: 1,
        child: Text(
          '$number',
          style: TextStyle(
            color: cs.onPrimaryContainer,
            fontWeight: FontWeight.bold,
            fontSize: AppTokens.fontSM,
          ),
        ),
      ),
    );
  }
}
