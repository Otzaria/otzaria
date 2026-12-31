import 'package:flutter/material.dart';
import 'package:otzaria/book_common/view/reader_book_title.dart';
import 'package:otzaria/widgets/text/partial_book_mark.dart';

import '../golden_harness.dart';

Widget _marks() => SizedBox(
  width: 360,
  child: Padding(
    padding: const EdgeInsets.all(16),
    child: Builder(
      builder: (context) {
        final style = Theme.of(context).textTheme.bodyMedium;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            for (final name in ['מסכת גיטין', 'שיעורים וביאורים ' * 5])
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: Text(
                      name,
                      style: style,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  PartialBookMark(style: style),
                ],
              ),
            Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: 'מסכת גיטין'),
                  PartialBookMark.inline(context, style),
                  const TextSpan(text: ', דף מה'),
                ],
              ),
              style: style,
            ),
            const ReaderBookTitle(
              title: 'הלכות שבת, סימן א',
              bookTitle: 'הלכות שבת',
              subtitle: 'מחבר',
              fillWidth: true,
              isPartial: true,
            ),
          ],
        );
      },
    ),
  ),
);

void main() {
  for (final brightness in Brightness.values) {
    goldenTest('PartialBookMark, ${brightness.name}', (tester) async {
      await pumpGolden(tester, _marks(), brightness: brightness);
      await expectGolden('partial_book_mark.${brightness.name}');
    });
  }
}
