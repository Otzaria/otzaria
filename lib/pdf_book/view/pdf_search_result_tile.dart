import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/utils/snippet_builder.dart';
import 'package:otzaria/search/view/in_book_snippet_style.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

class SearchResultTile extends StatelessWidget {
  const SearchResultTile({
    required this.result,
    required this.onTap,
    required this.query,
    required this.isSimpleSearch,
    required this.wholeWord,
    super.key,
  });

  final SearchResult result;
  final void Function() onTap;
  final String query;
  final bool isSimpleSearch;
  final bool wholeWord;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      builder: (context, settingsState) {
        final text = _createHighlightedText(
          result.text,
          query,
          isSimpleSearch,
          settingsState,
          context,
        );

        return NavTreeContentRow(onTap: onTap, child: text);
      },
    );
  }

  Widget _createHighlightedText(
    String text,
    String query,
    bool isSimpleSearch,
    SettingsState settingsState,
    BuildContext context,
  ) {
    final style = InBookSnippetStyle(context, settingsState);
    final defaultStyle = style.text;
    final html = withHolyNamesSetting(text, settingsState);

    if (query.isEmpty) {
      final plain = utils.stripHtmlIfNeeded(html);
      return Text(plain, style: AppFonts.taamimSafeStyle(defaultStyle, plain));
    }

    final highlightStyle = style.highlight;

    if (isSimpleSearch) {
      final spans = SnippetBuilder.highlightLiteral(
        plainText: utils.stripHtmlIfNeeded(html),
        query: query,
        defaultStyle: defaultStyle,
        highlightStyle: highlightStyle,
        wholeWord: wholeWord,
      );

      return Text.rich(
        TextSpan(
          children: spans,
          style: defaultStyle,
        ),
      );
    }

    // המנוע מחזיר את ההתאמות מסומנות בתגי הדגשה בתוך ה-HTML.
    final spans = SnippetBuilder.fromHighlightedHtml(
      html: html,
      defaultStyle: defaultStyle,
      highlightStyle: highlightStyle,
    );

    return Text.rich(
      TextSpan(
        children: spans,
        style: defaultStyle,
      ),
    );
  }
}
