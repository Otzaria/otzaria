import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_event.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_state.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../models/daf_reader_actions.dart';
import '../repository/daf_divine_names.dart';
import '../repository/talmud_daf_repository.dart';

import 'package:otzaria/text_display/models/text_display_profile.dart';

import 'daf_selection_actions.dart';
import 'daf_highlights.dart';
import 'fixed_page_unavailable.dart';

export 'talmud_daf_pager.dart'
    show
        TalmudDafPager,
        TalmudDafPagerState,
        DafSegmentTap,
        dafMarkSegmentSource;
import 'talmud_daf_pager.dart';

/// עמוד מסכת בצורת הדף כמו PDF הש"ס: התאמה לרוחב, הגדלה, גרירה ודפדוף (חצים,
/// PageUp/PageDown, רווח, Home/End, החלקה). העמוד ושכניו מוכנים מראש.
class TalmudDafView extends StatelessWidget {
  const TalmudDafView({
    super.key,
    required this.dbPath,
    required this.tract,
    this.initialStem,
    this.onPageChanged,
    this.navigator,
    this.prefetchRadius = 1,
    this.focusKey,
    this.settingsKey,
    this.onTextSources,
    this.onSegmentTap,
    this.onTargetTap,
    this.requireCoveredSources = false,
    this.onVisiblePagesChanged,
    this.onToggleCommentary,
    this.onPrint,
    this.copyText,
    this.commands,
    this.textProfile,
    this.divineNames,
    this.selectionHost,
    this.pageLabel,
    this.highlights,
    this.onBackToText,
  }) : createBloc = null;

  /// עם bloc חיצוני (בדיקות, רתמת מדידה).
  const TalmudDafView.withBloc({
    super.key,
    required TalmudDafBloc Function() this.createBloc,
    this.onPageChanged,
    this.navigator,
    this.prefetchRadius = 1,
    this.focusKey,
    this.settingsKey,
    this.onTextSources,
    this.onSegmentTap,
    this.onTargetTap,
    this.requireCoveredSources = false,
    this.onVisiblePagesChanged,
    this.onToggleCommentary,
    this.onPrint,
    this.copyText,
    this.commands,
    this.textProfile,
    this.divineNames,
    this.selectionHost,
    this.pageLabel,
    this.highlights,
    this.onBackToText,
  }) : dbPath = '',
       tract = '',
       initialStem = null;

  final String dbPath;
  final String tract;
  final String? initialStem;
  final ValueChanged<TalmudDafRef>? onPageChanged;

  /// בקשות מבחוץ לעבור לעמוד (תוכן עניינים, חיפוש, קישור).
  final TalmudDafNavigator? navigator;

  /// כמה עמודים מכל צד מוכנים מראש. 1 מספיק לקצב קריאה (נמדד: כל הדפים מוכנים
  /// בדפדוף כל 300ms, כמו ב-2), וחוסך כ-30MB בשיא מול 2 (עמוד מוכן כ-5–6MB).
  final int prefetchRadius;
  final Object? focusKey;
  final String? settingsKey;
  final ValueChanged<List<DafTextSource>>? onTextSources;
  final DafSegmentTap? onSegmentTap;

  /// לחיצה על ריצה שמפנה ליעד ([DafRun.target]); קודמת ל-[onSegmentTap].
  final ValueChanged<DafTextSource>? onTargetTap;

  /// פעולות הספרייה דורשות זהות ספר מאומתת, לרבות כשכתובות ref זהות.
  final bool requireCoveredSources;
  final void Function(TalmudDafRef, List<TalmudDafRef>)? onVisiblePagesChanged;
  final VoidCallback? onToggleCommentary;
  final Future<bool> Function(DafPrintJob)? onPrint;
  final Future<String> Function(DafSelectionController)? copyText;
  final DafReaderCommands? commands;
  final DafSelectionHost? selectionHost;
  final DafHighlightController? highlights;

  /// פרופיל התצוגה של גוף הספר; null מצייר את העמודים כפי שנשמרו.
  final TextDisplayProfile? textProfile;

  /// מקור שאר שמות הקודש, כשהפרופיל מחליף אותם.
  final DafDivineNamesRepository? divineNames;

  /// כותרת העמוד ממפת המסכת (לתווית הנגישות), או null לפענוח מהגזע.
  final String? Function(DafPageRef ref)? pageLabel;

  final TalmudDafBloc Function()? createBloc;

  /// מחזיר את הלשונית לתצוגת טקסט כשנתוני צורת הדף חסרים.
  final VoidCallback? onBackToText;

  @override
  Widget build(BuildContext context) {
    final view = BlocBuilder<TalmudDafBloc, TalmudDafState>(
      buildWhen: (a, b) =>
          a.runtimeType != b.runtimeType ||
          (a is TalmudDafReady &&
              b is TalmudDafReady &&
              (a.source != b.source || a.pages != b.pages)),
      builder: (context, state) => switch (state) {
        TalmudDafLoading() => const FixedPageLoading(),
        TalmudDafUpdating() => const OtzariaEmptyState(
          icon: FluentIcons.arrow_sync_24_regular,
          title: kFixedPageLibraryUpdating,
        ),
        TalmudDafMissing() => FixedPageUnavailable(
          title: FixedPageUnavailable.missingDataTitle,
          onBackToText: onBackToText,
          offerLibraryUpdate: true,
        ),
        TalmudDafFailure(:final details) => OtzariaErrorState(
          title: 'לא ניתן לפתוח את נתוני צורת הדף',
          details: details,
        ),
        TalmudDafReady(:final pages) => TalmudDafPager(
          key: ObjectKey(pages),
          prefetchRadius: prefetchRadius,
          focusKey: focusKey,
          settingsKey: settingsKey,
          onTextSources: onTextSources,
          onSegmentTap: onSegmentTap,
          onTargetTap: onTargetTap,
          requireCoveredSources: requireCoveredSources,
          onVisiblePagesChanged: onVisiblePagesChanged,
          onToggleCommentary: onToggleCommentary,
          onPrint: onPrint,
          copyText: copyText,
          commands: commands,
          textProfile: textProfile,
          divineNames: divineNames,
          selectionHost: selectionHost,
          pageLabel: pageLabel,
          highlights: highlights,
          onPageChanged: onPageChanged,
        ),
      },
    );
    final nav = navigator;
    return BlocProvider<TalmudDafBloc>(
      key: ValueKey((dbPath, tract)),
      create: (_) =>
          (createBloc?.call() ??
                TalmudDafBloc.forDatabase(
                  dbPath: dbPath,
                  tract: tract,
                  initialStem: initialStem,
                ))
            ..add(const TalmudDafOpened()),
      child: nav == null ? view : _NavigatorBridge(navigator: nav, child: view),
    );
  }
}

/// בקשה מבחוץ לעבור לעמוד במסכת. בקשה שמגיעה לפני שהמסכת נפתחה ממתינה עד
/// הפתיחה; כל בקשה מבוצעת גם אם היא לאותו עמוד כמו הקודמת.
class TalmudDafNavigator extends ChangeNotifier {
  String? _stem;

  /// העמוד שממתין, אם יש.
  String? get pendingStem => _stem;

  void goTo(String stem) {
    _stem = stem;
    notifyListeners();
  }

  String? _take() {
    final stem = _stem;
    _stem = null;
    return stem;
  }
}

class _NavigatorBridge extends StatefulWidget {
  const _NavigatorBridge({required this.navigator, required this.child});

  final TalmudDafNavigator navigator;
  final Widget child;

  @override
  State<_NavigatorBridge> createState() => _NavigatorBridgeState();
}

class _NavigatorBridgeState extends State<_NavigatorBridge> {
  @override
  void initState() {
    super.initState();
    widget.navigator.addListener(_apply);
  }

  @override
  void didUpdateWidget(_NavigatorBridge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.navigator != widget.navigator) {
      oldWidget.navigator.removeListener(_apply);
      widget.navigator.addListener(_apply);
      _apply();
    }
  }

  @override
  void dispose() {
    widget.navigator.removeListener(_apply);
    super.dispose();
  }

  void _apply() {
    final bloc = context.read<TalmudDafBloc>();
    final state = bloc.state;
    if (state is! TalmudDafReady || widget.navigator.pendingStem == null) {
      return;
    }
    final stem = widget.navigator._take();
    final index = state.pages.indexWhere((p) => p.page == stem);
    if (index >= 0) bloc.add(TalmudDafPageRequested(index));
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<TalmudDafBloc, TalmudDafState>(
      listenWhen: (a, b) => a is! TalmudDafReady && b is TalmudDafReady,
      listener: (_, _) => _apply(),
      child: widget.child,
    );
  }
}
