import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/widgets/main_navigation_frame.dart';
import 'package:otzaria/theme/app_tokens.dart';

class _ReadingProbe extends StatefulWidget {
  const _ReadingProbe({required this.onCreated});

  final VoidCallback onCreated;

  @override
  State<_ReadingProbe> createState() => _ReadingProbeState();
}

class _ReadingProbeState extends State<_ReadingProbe>
    with AutomaticKeepAliveClientMixin<_ReadingProbe> {
  final text = TextEditingController();
  final focus = FocusNode();
  final scroll = ScrollController();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.onCreated();
  }

  @override
  void dispose() {
    text.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      children: [
        TextField(controller: text, focusNode: focus),
        Expanded(
          child: ListView.builder(
            controller: scroll,
            itemExtent: 40,
            itemCount: 100,
            itemBuilder: (_, index) => Text('Paragraph $index'),
          ),
        ),
      ],
    );
  }
}

void main() {
  for (final width in [360.0, 1600.0]) {
    for (final direction in [TextDirection.rtl, TextDirection.ltr]) {
      testWidgets(
        'moving navigation preserves the reading subtree: $width / $direction',
        (tester) async {
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final mode = ValueNotifier(0);
          final pages = PageController(initialPage: 1);
          var creations = 0;
          addTearDown(() async {
            try {
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.pump();
            } finally {
              mode.dispose();
              pages.dispose();
            }
          });
          await tester.pumpWidget(
            MaterialApp(
              home: Directionality(
                textDirection: direction,
                child: Scaffold(
                  body: ValueListenableBuilder<int>(
                    valueListenable: mode,
                    builder: (context, value, _) => MainNavigationFrame(
                      railWidth: 72,
                      rail: value == 0
                          ? const ColoredBox(color: Colors.blue)
                          : null,
                      bottomNavigation: value == 2
                          ? const SizedBox(
                              height: 48,
                              child: Text('Navigation'),
                            )
                          : null,
                      child: SizedBox(
                        key: const Key('screen-region'),
                        child: PageView(
                          controller: pages,
                          children: [
                            const Text('Library'),
                            _ReadingProbe(onCreated: () => creations++),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final before = tester.state<_ReadingProbeState>(
            find.byType(_ReadingProbe),
          );
          await tester.enterText(find.byType(TextField), 'saved reading query');
          before.scroll.jumpTo(230);
          before.focus.requestFocus();
          await tester.pump();
          final railContentWidth = tester
              .getSize(
                find.byKey(const Key('screen-region')),
              )
              .width;
          expect(
            railContentWidth,
            closeTo(width - 72 - AppTokens.borderThin, 0.01),
          );
          expect(find.byType(VerticalDivider), findsOneWidget);

          for (final next in [1, 2, 1, 0]) {
            mode.value = next;
            await tester.pumpAndSettle();
            final current = tester.state<_ReadingProbeState>(
              find.byType(_ReadingProbe),
            );
            expect(current, same(before));
            expect(creations, 1);
            expect(pages.page, 1);
            expect(current.text.text, 'saved reading query');
            expect(current.scroll.offset, closeTo(230, 0.01));
            expect(current.focus.hasFocus, isTrue);
            expect(
              tester.getSize(find.byKey(const Key('screen-region'))).width,
              closeTo(next == 0 ? railContentWidth : width, 0.01),
            );
            expect(
              find.byType(VerticalDivider),
              next == 0 ? findsOneWidget : findsNothing,
            );
            expect(tester.takeException(), isNull);
          }
        },
      );
    }
  }
}
