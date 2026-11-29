import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/link_processing.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// החיווי נפרד מהטקסט, ושומר מקום גם כשהקישורים טרם נטענו.
class ReaderParagraphLinks extends StatelessWidget {
  const ReaderParagraphLinks({
    super.key,
    required this.book,
    required this.sourceLines,
    required this.onOpenLinks,
    required this.child,
  });

  final TextBook book;
  final List<int> sourceLines;
  final VoidCallback? onOpenLinks;
  final Widget child;

  static double buttonExtentOf(BuildContext context) {
    final extent = AppIconButtonSize.small.extent(
      compact: AppDensity.of(context).isCompact,
    );
    return Theme.of(context).materialTapTargetSize ==
            MaterialTapTargetSize.padded
        ? math.max(kMinInteractiveDimension, extent)
        : extent;
  }

  static double gutterWidthOf(BuildContext context) =>
      buttonExtentOf(context) + AppTokens.spaceXS;

  @override
  Widget build(BuildContext context) =>
      BlocSelector<TextBookBloc, TextBookState, Map<int, List<Link>>>(
        selector: (state) =>
            state is TextBookLoaded && identical(state.book, book)
            ? state.linksByLine
            : const {},
        builder: (context, linksByLine) {
          final hasLinks = paragraphReferenceLines(
            sourceLines,
            linksByLine,
          ).isNotEmpty;
          final extent = buttonExtentOf(context);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: child),
              const SizedBox(width: AppTokens.spaceXS),
              SizedBox(
                width: extent,
                height: extent,
                child: !hasLinks || onOpenLinks == null
                    ? null
                    : SelectionContainer.disabled(
                        child: AppIconButton(
                          icon: const Icon(OtzariaIcons.links_24_regular),
                          size: AppIconButtonSize.small,
                          tooltip: context.settingsText('קישורים לפסקה'),
                          onPressed: () {
                            final bloc = context.read<TextBookBloc>();
                            final current = bloc.state;
                            if (current is! TextBookLoaded ||
                                !identical(current.book, book) ||
                                paragraphReferenceLines(
                                  sourceLines,
                                  current.linksByLine,
                                ).isEmpty) {
                              return;
                            }
                            bloc.add(SelectParagraphLinks(sourceLines));
                            onOpenLinks!();
                          },
                        ),
                      ),
              ),
            ],
          );
        },
      );
}
