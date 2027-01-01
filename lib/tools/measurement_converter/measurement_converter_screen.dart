// lib/tools/measurement_converter/measurement_converter_screen.dart

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/services.dart';

import 'measurement_data.dart';
import 'measurement_history_panel.dart';
import 'measurement_history_store.dart';
import 'measurement_link.dart';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/controls/copy_feedback.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/shortcuts/current_window_search_activator.dart';
import 'package:otzaria/widgets/navigation/sidebar_nav_item.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/utils/link_helpers.dart';
import 'package:otzaria/tools/tool_query.dart';

const List<String> modernLengthUnits = ['מ"מ', 'ס"מ', 'מטר', 'ק"מ'];
const List<String> modernAreaUnits = ['ס"מ רבוע', 'מ"ר', 'ק"מ רבוע', 'דונם'];
const List<String> modernVolumeUnits = [
  'מ"מ מעוקב',
  'ס"מ מעוקב',
  'סמ"ק',
  'מ"ל',
  'ליטר',
  'מטר מעוקב',
  'קוב',
];
const List<String> modernWeightUnits = ['מ"ג', 'גרם', 'ק"ג', 'טון'];
const List<String> modernTimeUnits = ['שניות', 'חלקים', 'דקות', 'שעות', 'ימים'];

/// מידות אמריקאיות לפי יחידת הבסיס של הקטגוריה (ס"מ, מ"ר, סמ"ק, גרם).
/// היחסים מוגדרים בתקן, ולכן ההמרה בינן לבין המידות המודרניות אינה תלויה בשיטה.
const Map<String, Map<String, double>> americanUnitFactors = {
  'אורך': {"אינץ'": 2.54, 'רגל': 30.48, 'יארד': 91.44, 'מייל': 160934.4},
  'שטח': {
    'רגל רבועה': 0.09290304,
    'אקר': 4046.8564224,
    'מייל רבוע': 2589988.110336,
  },
  'נפח': {
    'אונקיית נוזל': 29.5735295625,
    'כוס': 236.5882365,
    'פיינט': 473.176473,
    'קווארט': 946.352946,
    'גלון': 3785.411784,
  },
  'משקל': {'אונקיה': 28.349523125, 'פאונד': 453.59237},
};

// Basic ancient time units (first row)
const List<String> basicAncientTimeUnits = [
  'הילוך אמה',
  'הילוך מיל',
  'הילוך פרסה',
];

// Complex ancient time units (second row) - ordered by size
const List<String> complexAncientTimeUnits = [
  'הילוך ארבע אמות',
  'הילוך מאה אמה',
  'הילוך שלושה רבעי מיל',
  'הילוך ארבעה מילים',
  'הילוך עשרה פרסאות',
];

class MeasurementConverterScreen extends StatefulWidget {
  const MeasurementConverterScreen({super.key, this.queryInbox});

  final ToolQueryInbox? queryInbox;

  @override
  State<MeasurementConverterScreen> createState() =>
      _MeasurementConverterScreenState();
}

class _MeasurementConverterScreenState extends State<MeasurementConverterScreen>
    with ToolQueryConsumer {
  static const _categories = ['אורך', 'שטח', 'נפח', 'משקל', 'זמן'];
  static const double _wideMinWidth = 700;

  /// מרוחב זה ההיסטוריה מוצגת לצד התוכן; מתחתיו היא נפתחת מעליו.
  static const double _historyWideMinWidth = 1100;

  /// חישוב נרשם בהיסטוריה אחרי שנשאר כך בלי שינוי, כדי שהקלדת 120 לא תרשום
  /// גם את 1 ואת 12.
  static const _historyDelay = Duration(milliseconds: 1500);

  String _selectedCategory = 'אורך';
  String? _selectedFromUnit;
  String? _selectedToUnit;
  String? _selectedOpinion;
  final TextEditingController _inputController = TextEditingController();
  final TextEditingController _resultController = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();
  bool _inputHadFocusOnPress = false;
  final FocusNode _screenFocusNode = FocusNode();

  // sidebar state: wide=toggle, narrow=auto panel
  bool _sidebarVisible = true;
  bool _narrowShowCategories = false;
  double _categoriesPaneWidth = 170.0;

  bool _historyVisible = true;
  bool _narrowShowHistory = false;
  bool _historyUsesPushLayout = false;
  double _historyPaneWidth = 260.0;
  List<MeasurementHistoryEntry> _history = const [];
  Timer? _historyTimer;
  int? _historyClearGeneration;
  StreamSubscription<String>? _historyChanges;

  // Maps to remember user selections for each category
  final Map<String, String> _rememberedFromUnits = {};
  final Map<String, String> _rememberedToUnits = {};
  final Map<String, String> _rememberedOpinions = {};
  final Map<String, String> _rememberedInputValues = {};

  final Map<String, List<String>> _units = {
    'אורך': [
      ...lengthConversionFactors.keys,
      ...modernLengthUnits,
      ...americanUnitFactors['אורך']!.keys,
    ],
    'שטח': [
      ...areaConversionFactors.keys,
      ...modernAreaUnits,
      ...americanUnitFactors['שטח']!.keys,
    ],
    'נפח': [
      ...volumeConversionFactors.keys,
      ...modernVolumeUnits,
      ...americanUnitFactors['נפח']!.keys,
    ],
    'משקל': [
      ...weightConversionFactors.keys,
      ...modernWeightUnits,
      ...americanUnitFactors['משקל']!.keys,
    ],
    'זמן': [
      ...basicAncientTimeUnits,
      ...complexAncientTimeUnits,
      ...modernTimeUnits,
    ],
  };

  // ברירת המחדל היא היחידה הראשונה, חוץ ממשקל: שם המטבעות הקטנים לפני הדינר.
  static const _defaultUnits = {'משקל': 'דינרים'};

  final Map<String, List<String>> _opinions = {
    'אורך': modernLengthFactors.keys.toList(),
    'שטח': modernAreaFactors.keys.toList(),
    'נפח': modernVolumeFactors.keys.toList(),
    'משקל': modernWeightFactors.keys.toList(),
    'זמן': modernTimeFactors.keys.toList(),
  };

  @override
  void initState() {
    super.initState();
    _restoreSelectionsForCurrentCategory();
    if (_inputController.text.isNotEmpty) {
      _convert(record: false);
    }
    _history = _loadHistory();
    // הכלי יכול להיות פתוח גם בחלון או בטאב אחר.
    _historyChanges = Settings.changes
        .where((key) => key == MeasurementHistoryStore.key)
        .listen((_) => _reloadHistory());
  }

  @override
  void dispose() {
    _historyChanges?.cancel();
    if (_historyTimer?.isActive ?? false) _writeToHistory();
    _historyTimer?.cancel();
    _inputController.dispose();
    _resultController.dispose();
    _inputFocusNode.dispose();
    _screenFocusNode.dispose();
    super.dispose();
  }

  void _restoreSelectionsForCurrentCategory() {
    // Restore remembered selections or use defaults
    final defaultUnit =
        _defaultUnits[_selectedCategory] ?? _units[_selectedCategory]!.first;
    _selectedFromUnit = _rememberedFromUnits[_selectedCategory] ?? defaultUnit;
    _selectedToUnit = _rememberedToUnits[_selectedCategory] ?? defaultUnit;
    _selectedOpinion =
        _rememberedOpinions[_selectedCategory] ??
        _opinions[_selectedCategory]?.first;

    // Validate that remembered selections are still valid for current category
    if (!_units[_selectedCategory]!.contains(_selectedFromUnit)) {
      _selectedFromUnit = defaultUnit;
    }
    if (!_units[_selectedCategory]!.contains(_selectedToUnit)) {
      _selectedToUnit = defaultUnit;
    }
    if (_opinions[_selectedCategory] != null &&
        !_opinions[_selectedCategory]!.contains(_selectedOpinion)) {
      _selectedOpinion = _opinions[_selectedCategory]?.first;
    }

    // Restore remembered input value or use default '1'
    _inputController.text = _rememberedInputValues[_selectedCategory] ?? '1';
    _resultController.clear();
  }

  void _selectCategory(String category, {required bool closeOnSelect}) {
    if (category == _selectedCategory) {
      if (closeOnSelect) {
        setState(() => _narrowShowCategories = false);
      }
      return;
    }

    _flushHistory();
    _saveCurrentSelections();
    setState(() {
      _selectedCategory = category;
      if (closeOnSelect) {
        _narrowShowCategories = false;
      }
      _restoreSelectionsForCurrentCategory();
    });

    if (_inputController.text.isNotEmpty) {
      _convert(record: false);
    }
  }

  @override
  ToolQueryInbox? get toolQueryInbox => widget.queryInbox;

  @override
  void applyToolQuery(ToolQuery query) {
    final link = query.measurement;
    if (link != null && _openCalculation(link)) _scheduleHistory();
  }

  /// תוצאת החישוב שב-[link], או `null` כשהוא אינו תקף מול נתוני הכלי.
  double? _resultOf(MeasurementLink link) {
    final units = _units[link.category];
    final opinions = _opinions[link.category];
    final input = double.tryParse(link.value);
    if (units == null ||
        opinions == null ||
        !units.contains(link.fromUnit) ||
        !units.contains(link.toUnit) ||
        input == null ||
        !input.isFinite ||
        (link.opinion != null && !opinions.contains(link.opinion))) {
      return null;
    }

    final result = _calculateConversion(
      input,
      link.category,
      link.fromUnit,
      link.toUnit,
      link.opinion ?? opinions.first,
    );
    return result != null && result.isFinite ? result : null;
  }

  /// מציג את החישוב שב-[link] במסך. מחזיר `false`, בלי לשנות דבר, כשאינו תקף.
  bool _openCalculation(MeasurementLink link) {
    final result = _resultOf(link);
    if (result == null) return false;

    _flushHistory();
    _saveCurrentSelections();
    setState(() {
      _selectedCategory = link.category;
      _restoreSelectionsForCurrentCategory();
      _selectedFromUnit = link.fromUnit;
      _selectedToUnit = link.toUnit;
      if (link.opinion != null || _shouldShowOpinionSelector()) {
        _selectedOpinion = link.opinion ?? _opinions[link.category]!.first;
      }
      _inputController.text = link.value;
    });
    _showResult(result);
    return true;
  }

  MeasurementLink _currentLink() => MeasurementLink(
    category: _selectedCategory,
    value: _inputController.text,
    fromUnit: _selectedFromUnit!,
    toUnit: _selectedToUnit!,
    opinion: _shouldShowOpinionSelector() ? _selectedOpinion : null,
  );

  // ── היסטוריה ────────────────────────────────────────────────────────────────
  List<MeasurementHistoryEntry> _loadHistory() => [
    for (final entry in MeasurementHistoryStore.load())
      if (_resultOf(entry.link) != null) entry,
  ];

  void _reloadHistory() {
    if (mounted) setState(() => _history = _loadHistory());
  }

  void _scheduleHistory() {
    _historyTimer?.cancel();
    _historyClearGeneration = MeasurementHistoryStore.clearGeneration;
    _historyTimer = Timer(_historyDelay, () {
      _writeToHistory();
      _reloadHistory();
    });
  }

  /// רושם מיד חישוב שעדיין ממתין לרישום.
  void _flushHistory() {
    if (!(_historyTimer?.isActive ?? false)) return;
    _historyTimer?.cancel();
    _writeToHistory();
    _reloadHistory();
  }

  void _writeToHistory() {
    if (_historyClearGeneration != MeasurementHistoryStore.clearGeneration) {
      return;
    }
    final result = _resultController.text;
    if (_selectedFromUnit == _selectedToUnit ||
        double.tryParse(result) == null) {
      return;
    }
    unawaited(
      MeasurementHistoryStore.add(
        MeasurementHistoryEntry(link: _currentLink(), result: result),
      ),
    );
  }

  void _deleteFromHistory(MeasurementHistoryEntry entry) {
    unawaited(MeasurementHistoryStore.remove(entry));
    _reloadHistory();
  }

  Future<void> _clearHistory() async {
    final confirmed = await showWarningDialog(
      context: context,
      title: 'למחוק את כל ההיסטוריה?',
      content: 'כל החישובים השמורים יימחקו. לא ניתן לשחזר היסטוריה שנמחקה.',
      confirmText: 'מחק',
    );
    if (confirmed != true) return;
    unawaited(MeasurementHistoryStore.clear());
    _reloadHistory();
  }

  bool _isHistoryOpen(double width) =>
      width >= _historyWideMinWidth ? _historyVisible : _narrowShowHistory;

  void _setHistoryOpen(double width, bool open) => setState(() {
    if (width >= _historyWideMinWidth) {
      _historyVisible = open;
    } else {
      _narrowShowHistory = open;
    }
  });

  Widget _withHistoryPane({required double width, required Widget child}) {
    const spec = SidePaneSpecs.measurementHistory;
    return AdaptiveSidePane(
      isOpen: _isHistoryOpen(width),
      alignment: AlignmentDirectional.centerStart,
      paneWidth: _historyPaneWidth,
      minMainContentWidth: spec.minMainContentWidth,
      onClose: () => _setHistoryOpen(width, false),
      onOpen: () => _setHistoryOpen(width, true),
      isResizable: true,
      minPaneWidth: spec.minPaneWidth,
      maxPaneWidth: spec.maxPaneWidth,
      onPaneWidthChanged: (nextWidth) => _historyPaneWidth = nextWidth,
      onLayoutModeChanged: (usesPushLayout) {
        _historyUsesPushLayout = usesPushLayout;
      },
      framelessInWideLayout: true,
      mainContent: child,
      paneContent: ExcludeFocus(
        excluding: !_isHistoryOpen(width),
        child: MeasurementHistoryPanel(
          entries: _history,
          onOpen: (entry) {
            _openCalculation(entry.link);
            if (!_historyUsesPushLayout) _setHistoryOpen(width, false);
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _screenFocusNode.requestFocus(),
            );
          },
          onDelete: _deleteFromHistory,
          onClear: _clearHistory,
        ),
      ),
    );
  }

  void _saveCurrentSelections() {
    if (_selectedFromUnit != null) {
      _rememberedFromUnits[_selectedCategory] = _selectedFromUnit!;
    }
    if (_selectedToUnit != null) {
      _rememberedToUnits[_selectedCategory] = _selectedToUnit!;
    }
    if (_selectedOpinion != null) {
      _rememberedOpinions[_selectedCategory] = _selectedOpinion!;
    }
    // Save the current input value
    if (_inputController.text.isNotEmpty) {
      _rememberedInputValues[_selectedCategory] = _inputController.text;
    }
  }

  // Helper function to handle small inconsistencies in unit names
  // e.g., 'אצבעות' vs 'אצבע', 'רביעיות' vs 'רביעית'
  String _normalizeUnitName(String unit) {
    const Map<String, String> normalizationMap = {
      'אצבעות': 'אצבע',
      'טפחים': 'טפח',
      'זרתות': 'זרת',
      'אמות': 'אמה',
      'קנים': 'קנה',
      'מילים': 'מיל',
      'פרסאות': 'פרסה',
      'בית רובע': 'בית רובע',
      'בית קב': 'בית קב',
      'בית סאה': 'בית סאה',
      'בית סאתיים': 'בית סאתיים',
      'בית לתך': 'בית לתך',
      'בית כור': 'בית כור',
      'רביעיות': 'רביעית',
      'לוגים': 'לוג',
      'קבים': 'קב',
      'עשרונות': 'עשרון',
      'הינים': 'הין',
      'סאים': 'סאה',
      'איפות': 'איפה',
      'לתכים': 'לתך',
      'כורים': 'כור',
      'פרוטות': 'פרוטה',
      'איסרים': 'איסר',
      'פונדיונים': 'פונדיון',
      'מעות': 'מעה',
      'דינרים': 'דינר',
      'שקלים': 'שקל',
      'סלעים': 'סלע',
      'טרטימרים': 'טרטימר',
      'מנים': 'מנה',
      'ככרות': 'כיכר',
      'קנטרים': 'קנטר',
    };
    return normalizationMap[unit] ?? unit;
  }

  // Core logic to get the conversion factor from any unit to a base modern unit
  double? _getFactorToBaseUnit(String category, String unit, String opinion) {
    final american = americanUnitFactors[category]?[unit];
    if (american != null) return american;
    final normalizedUnit = _normalizeUnitName(unit);

    switch (category) {
      case 'אורך': // Base unit: cm
        if (modernLengthUnits.contains(unit)) {
          if (unit == 'מ"מ') return 0.1;
          if (unit == 'ס"מ') return 1.0;
          if (unit == 'מטר') return 100.0;
          if (unit == 'ק"מ') return 100000.0;
        } else {
          if (opinion.isEmpty) {
            return null; // Opinion required for ancient units
          }
          final value = modernLengthFactors[opinion]![normalizedUnit];
          if (value == null) return null;
          // Units in data are cm, m, km. Convert all to cm.
          if (['קנה', 'מיל'].contains(normalizedUnit)) {
            return value * 100; // m to cm
          }
          if (['פרסה'].contains(normalizedUnit)) {
            return value * 100000; // km to cm
          }
          return value; // Already in cm
        }
        break;
      case 'שטח': // Base unit: m^2
        if (modernAreaUnits.contains(unit)) {
          if (unit == 'ס"מ רבוע') return 0.0001;
          if (unit == 'מ"ר') return 1.0;
          if (unit == 'ק"מ רבוע') return 1000000.0;
          if (unit == 'דונם') return 1000.0;
        } else {
          if (opinion.isEmpty) {
            return null; // Opinion required for ancient units
          }
          final value = modernAreaFactors[opinion]![normalizedUnit];
          if (value == null) return null;
          // Units in data are m^2, dunam. Convert all to m^2
          if (['בית סאתיים', 'בית לתך', 'בית כור'].contains(normalizedUnit) ||
              (opinion == 'חתם סופר' && normalizedUnit == 'בית סאה')) {
            return value * 1000; // dunam to m^2
          }
          return value; // Already in m^2
        }
        break;
      case 'נפח': // Base unit: cm^3
        if (modernVolumeUnits.contains(unit)) {
          if (unit == 'מ"מ מעוקב') return 0.001;
          if (unit == 'ס"מ מעוקב') return 1.0;
          if (unit == 'סמ"ק') return 1.0;
          if (unit == 'מ"ל') return 1.0;
          if (unit == 'ליטר') return 1000.0;
          if (unit == 'מטר מעוקב') return 1000000.0;
          if (unit == 'קוב') return 1000000.0;
        } else {
          if (opinion.isEmpty) {
            return null; // Opinion required for ancient units
          }
          final value = modernVolumeFactors[opinion]![normalizedUnit];
          if (value == null) return null;
          // Units in data are cm^3, L. Convert all to cm^3
          if ([
            'קב',
            'עשרון',
            'הין',
            'סאה',
            'איפה',
            'לתך',
            'כור',
          ].contains(normalizedUnit)) {
            return value * 1000; // L to cm^3
          }
          return value; // Already in cm^3
        }
        break;
      case 'משקל': // Base unit: g
        if (modernWeightUnits.contains(unit)) {
          if (unit == 'מ"ג') return 0.001;
          if (unit == 'גרם') return 1.0;
          if (unit == 'ק"ג') return 1000.0;
          if (unit == 'טון') return 1000000.0;
        } else {
          if (opinion.isEmpty) {
            return null; // Opinion required for ancient units
          }
          final value = modernWeightFactors[opinion]![_normalizeUnitName(unit)];
          if (value == null) return null;
          // Units in data are g, kg. Convert all to g
          if (['כיכר', 'קנטר'].contains(normalizedUnit)) {
            return value * 1000; // kg to g
          }
          return value; // Already in g
        }
        break;
      case 'זמן': // Base unit: seconds
        if (modernTimeUnits.contains(unit)) {
          if (unit == 'שניות') return 1.0;
          if (unit == 'חלקים') {
            return 10.0 / 3.0; // 3.333... seconds (3 seconds and 1/3)
          }
          if (unit == 'דקות') return 60.0;
          if (unit == 'שעות') return 3600.0;
          if (unit == 'ימים') return 86400.0;
        } else {
          if (opinion.isEmpty) {
            return null; // Opinion required for ancient units
          }
          final value = modernTimeFactors[opinion]![unit];
          if (value == null) return null;
          return value; // Already in seconds
        }
        break;
    }
    return null;
  }

  double? _calculateConversion(
    double input,
    String category,
    String fromUnit,
    String toUnit,
    String? opinion,
  ) {
    final ancientFactors = switch (category) {
      'אורך' => lengthConversionFactors,
      'שטח' => areaConversionFactors,
      'נפח' => volumeConversionFactors,
      'משקל' => weightConversionFactors,
      'זמן' => timeConversionFactors,
      _ => null,
    };
    final ancientFactor = ancientFactors?[fromUnit]?[toUnit];
    if (ancientFactor != null) return input * ancientFactor;

    final factorFrom = _getFactorToBaseUnit(category, fromUnit, opinion ?? '');
    final factorTo = _getFactorToBaseUnit(category, toUnit, opinion ?? '');
    if (factorFrom == null || factorTo == null) return null;
    return (input * factorFrom) / factorTo;
  }

  void _convert({bool record = true}) {
    if (record) _scheduleHistory();
    final input = double.tryParse(_inputController.text);
    final fromUnit = _selectedFromUnit;
    final toUnit = _selectedToUnit;
    if (input == null || fromUnit == null || toUnit == null) {
      setState(_resultController.clear);
      return;
    }

    // Check if both units are ancient
    final fixedUnits = _fixedUnitsForCategory(_selectedCategory);
    bool fromIsAncient = !fixedUnits.contains(_selectedFromUnit);
    bool toIsAncient = !fixedUnits.contains(_selectedToUnit);

    if (_selectedOpinion == null && fromIsAncient != toIsAncient) {
      _resultController.text = "נא לבחור שיטה";
      return;
    }

    final result = _calculateConversion(
      input,
      _selectedCategory,
      fromUnit,
      toUnit,
      _selectedOpinion,
    );
    if (result == null) {
      _resultController.clear();
      return;
    }
    _showResult(result);
  }

  void _showResult(double result) {
    setState(() {
      if (result.isNaN || result.isInfinite) {
        _resultController.clear();
      } else {
        final rounded = result.toStringAsFixed(4);
        _resultController.text = result != 0 && result.abs() < 0.01
            ? double.parse(result.toStringAsPrecision(6)).toString()
            : rounded.replaceAll(RegExp(r'([.]*0+)(?!.*\d)'), '');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return CallbackShortcuts(
      bindings: {
        currentWindowSearchActivator(context): () {
          _inputFocusNode.requestFocus();
        },
      },
      child: Focus(
        focusNode: _screenFocusNode,
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: Column(
          children: [
            LayoutBuilder(
              builder: (context, barConstraints) {
                final isWideBar = barConstraints.maxWidth >= _wideMinWidth;
                final sidebarOpen = isWideBar
                    ? _sidebarVisible
                    : _narrowShowCategories;
                final historyOpen = _isHistoryOpen(barConstraints.maxWidth);
                return AppTopBar(
                  leadingItems: [
                    AppTopBarItem(
                      widget: IconButton(
                        icon: AnimatedSwitcher(
                          duration: AppMotion.duration(
                            context,
                            AppTokens.animFast,
                          ),
                          // החלפה חלקה בין שני הפאנלים: מעבר שקוף והגדלה קלה, בלי סיבוב.
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                                opacity: animation,
                                child: ScaleTransition(
                                  scale: animation,
                                  child: child,
                                ),
                              ),
                          // panel_right_expand הוא ה"Pane Open" של
                          // פלואנט — הפאנל עם חץ שפותח אותו, ולא פאנל
                          // סתום שאינו אומר מה הלחיצה תעשה.
                          child: Icon(
                            sidebarOpen
                                ? OtzariaIcons.panel_right_contract_24_regular
                                : OtzariaIcons.panel_right_expand_24_regular,
                            key: ValueKey(sidebarOpen),
                            size: AppTokens.iconLG,
                          ),
                        ),
                        tooltip: sidebarOpen ? 'הסתר קטגוריות' : 'הצג קטגוריות',
                        onPressed: () => setState(() {
                          if (isWideBar) {
                            _sidebarVisible = !_sidebarVisible;
                          } else {
                            _narrowShowCategories = !_narrowShowCategories;
                          }
                        }),
                        visualDensity: VisualDensity.standard,
                        splashRadius: 22,
                      ),
                    ),
                  ],
                  center: Row(
                    children: [
                      Icon(
                        _getCategoryIcon(_selectedCategory),
                        size: AppTokens.iconMD,
                        color: cs.primary,
                      ),
                      const SizedBox(width: AppTokens.spaceSM),
                      Text(
                        'המרת $_selectedCategory',
                        style: TextStyle(
                          fontSize: AppTokens.fontLG,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                    ],
                  ),
                  trailingItems: [
                    AppTopBarItem(
                      widget: BarButton.icon(
                        compact: AppDensity.of(context).isCompact,
                        tooltip: historyOpen ? 'הסתר היסטוריה' : 'הצג היסטוריה',
                        icon: FluentIcons.history_24_regular,
                        selected: historyOpen,
                        onPressed: () => _setHistoryOpen(
                          barConstraints.maxWidth,
                          !historyOpen,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth >= _wideMinWidth;
                  return _withHistoryPane(
                    width: constraints.maxWidth,
                    child: _buildAdaptiveContent(isWide: isWide),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── אייקוני קטגוריה ─────────────────────────────────────────────────────
  IconData _getCategoryIcon(String category) {
    return switch (category) {
      'אורך' => FluentIcons.ruler_24_regular,
      'שטח' => FluentIcons.square_24_regular,
      'נפח' => FluentIcons.cube_24_regular,
      'משקל' => FluentIcons.scales_24_regular,
      'זמן' => FluentIcons.clock_24_regular,
      _ => FluentIcons.apps_24_regular,
    };
  }

  IconData _getCategoryIconFilled(String category) {
    return switch (category) {
      'אורך' => FluentIcons.ruler_24_filled,
      'שטח' => FluentIcons.square_24_filled,
      'נפח' => FluentIcons.cube_24_filled,
      'משקל' => FluentIcons.scales_24_filled,
      'זמן' => FluentIcons.clock_24_filled,
      _ => FluentIcons.apps_24_filled,
    };
  }

  // ════════════════════════════════════════════════════════════════════════════
  //  אדפטיבי: AdaptiveSidePane
  // ════════════════════════════════════════════════════════════════════════════

  Widget _buildAdaptiveContent({required bool isWide}) {
    return AdaptiveSidePane(
      isOpen: isWide ? _sidebarVisible : _narrowShowCategories,
      alignment:
          AlignmentDirectional.centerEnd, // ימין בעברית (RTL) - סרגל ניווט
      paneWidth: _categoriesPaneWidth,
      minMainContentWidth:
          SidePaneSpecs.measurementConverter.minMainContentWidth,
      onClose: () {
        setState(() {
          if (isWide) {
            _sidebarVisible = false;
          } else {
            _narrowShowCategories = false;
          }
        });
      },
      onOpen: () {
        setState(() {
          if (isWide) {
            _sidebarVisible = true;
          } else {
            _narrowShowCategories = true;
          }
        });
      },
      isResizable: true,
      minPaneWidth: SidePaneSpecs.measurementConverter.minPaneWidth,
      maxPaneWidth: SidePaneSpecs.measurementConverter.maxPaneWidth,
      onPaneWidthChanged: (nextWidth) {
        _categoriesPaneWidth = nextWidth;
      },
      framelessInWideLayout: true,
      mainContent: SingleChildScrollView(
        padding: const EdgeInsets.all(AppTokens.spaceMD),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildInputCard(),
                const SizedBox(height: AppTokens.spaceMD),
                _buildResultCard(),
                const SizedBox(height: AppTokens.spaceMD),
                _buildUnitColumns(),
              ],
            ),
          ),
        ),
      ),
      paneContent: _buildCategoriesPane(closeOnSelect: !isWide),
    );
  }

  Widget _buildCategoriesPane({required bool closeOnSelect}) {
    return Container(
      padding: const EdgeInsets.symmetric(
        vertical: AppTokens.spaceMD,
        horizontal: AppTokens.spaceSM,
      ),
      child: Column(
        children: _categories.map((cat) {
          final isSelected = _selectedCategory == cat;
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceXS),
            child: SidebarNavItem(
              icon: _getCategoryIcon(cat),
              iconFilled: _getCategoryIconFilled(cat),
              label: cat,
              isSelected: isSelected,
              onTap: () {
                _selectCategory(cat, closeOnSelect: closeOnSelect);
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => _screenFocusNode.requestFocus(),
                );
              },
              verticalPadding: 0,
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _swapUnitsButton() => AppIconButton(
    icon: const Icon(FluentIcons.arrow_swap_24_regular),
    fill: AppIconButtonFill.tonal,
    onPressed: () {
      setState(() {
        final temp = _selectedFromUnit;
        _selectedFromUnit = _selectedToUnit;
        _selectedToUnit = temp;
        _convert();
      });
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _screenFocusNode.requestFocus(),
      );
    },
    tooltip: 'החלף יחידות',
  );

  // ── קלט ──────────────────────────────────────────────────────────────────────
  Widget _buildInputCard() {
    final cs = Theme.of(context).colorScheme;
    final showOpinion = _shouldShowOpinionSelector();

    return Builder(
      builder: (context) {
        final isCompact = AppDensity.of(context).isCompact;
        final fieldHeight = isCompact ? AppInputTokens.compactHeight : 40.0;
        final fieldFontSize = AppInputTokens.fontSize(isCompact);

        final labeledInput = _labeled(
          'ערך להמרה',
          SizedBox(
            height: fieldHeight,
            child: RtlTextField(
              controller: _inputController,
              focusNode: _inputFocusNode,
              onTap: () {
                if (_inputHadFocusOnPress) return;
                _inputController.selection = TextSelection(
                  baseOffset: 0,
                  extentOffset: _inputController.text.length,
                );
              },
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*')),
              ],
              onChanged: (value) {
                setState(() {});
                if (value.isNotEmpty) {
                  _rememberedInputValues[_selectedCategory] = value;
                } else {
                  _rememberedInputValues.remove(_selectedCategory);
                }
                _convert();
              },
              onSubmitted: (_) {
                _flushHistory();
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _screenFocusNode.canRequestFocus) {
                    _screenFocusNode.requestFocus();
                  }
                });
              },
              textAlign: TextAlign.start,
              style: TextStyle(
                fontSize: fieldFontSize,
                color: cs.onSurface,
                height: 1.0,
                leadingDistribution: TextLeadingDistribution.even,
              ),
              decoration: InputDecoration(
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: AppTokens.spaceMD,
                  vertical: (fieldHeight - fieldFontSize) / 2,
                ),
                suffixIconConstraints: BoxConstraints(
                  minWidth: 36,
                  minHeight: fieldHeight,
                  maxWidth: 36,
                  maxHeight: fieldHeight,
                ),
                // משבצת הסיומת קובעת את גובה המילוי; בלעדיה התיבה
                // מתכווצת לגובה השורה.
                suffixIcon: _inputController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(
                          FluentIcons.dismiss_24_regular,
                          size: AppTokens.iconSM,
                        ),
                        tooltip: 'נקה',
                        padding: EdgeInsets.zero,
                        onPressed: () {
                          _flushHistory();
                          setState(() {
                            _inputController.clear();
                            _resultController.clear();
                            _rememberedInputValues.remove(_selectedCategory);
                          });
                          WidgetsBinding.instance.addPostFrameCallback(
                            (_) => _screenFocusNode.requestFocus(),
                          );
                        },
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        );

        // בעכבר הפוקוס עובר לשדה לפני onTap, ולכן מצבו נרשם ברגע הלחיצה.
        final valueField = Listener(
          onPointerDown: (_) =>
              _inputHadFocusOnPress = _inputFocusNode.hasFocus,
          child: labeledInput,
        );

        final opinionField = AnimatedOpacity(
          opacity: showOpinion ? 1.0 : 0.4,
          duration: AppMotion.duration(context, AppTokens.animFast),
          child: _labeled(
            'שיטה',
            AppDropdownField<String>(
              enabled: showOpinion,
              value: _selectedOpinion,
              entries: _opinions[_selectedCategory]!
                  .map((o) => AppMenuEntry(value: o, label: o))
                  .toList(),
              onSelected: showOpinion
                  ? (value) {
                      setState(() {
                        _selectedOpinion = value;
                        if (value != null) {
                          _rememberedOpinions[_selectedCategory] = value;
                        }
                        _convert();
                      });
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => _screenFocusNode.requestFocus(),
                      );
                    }
                  : null,
            ),
          ),
        );

        return _sectionCard(
          child: LayoutBuilder(
            builder: (context, constraints) {
              const rowMinWidth = 520.0;
              if (constraints.maxWidth >= rowMinWidth) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: valueField),
                    const SizedBox(width: AppTokens.spaceMD),
                    SizedBox(width: 220, child: opinionField),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  valueField,
                  const SizedBox(height: AppTokens.spaceMD),
                  opinionField,
                ],
              );
            },
          ),
        );
      },
    );
  }

  /// שדה עם כותרת קטנה מעליו.
  Widget _labeled(String label, Widget field) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: AppTokens.fontSM,
            fontWeight: FontWeight.w500,
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppTokens.spaceXS),
        field,
      ],
    );
  }

  // ── תוצאה ─────────────────────────────────────────────────────────────────
  Widget _buildResultCard() {
    final cs = Theme.of(context).colorScheme;
    final text = _resultController.text;
    final hasResult = text.isNotEmpty;
    // ההודעה "נא לבחור שיטה" נכתבת לאותו שדה כמו התוצאה.
    final isNumber = double.tryParse(text) != null;
    final copyText =
        '${_inputController.text} $_selectedFromUnit = '
        '$text $_selectedToUnit';
    final onColor = cs.onPrimaryContainer;

    return DecoratedBox(
      key: const ValueKey('measurement-result'),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withValues(alpha: 0.6),
        borderRadius: AppTokens.borderRadiusAll,
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTokens.spaceMD),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hasResult && isNumber
                        ? '${_inputController.text} $_selectedFromUnit ='
                        : 'תוצאה',
                    style: TextStyle(
                      fontSize: AppTokens.fontMD,
                      color: onColor.withValues(alpha: 0.75),
                    ),
                  ),
                  const SizedBox(height: AppTokens.spaceXS),
                  Text(
                    !hasResult
                        ? '—'
                        : isNumber
                        ? '$text $_selectedToUnit'
                        : text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isNumber || !hasResult ? 32 : AppTokens.fontXL,
                      fontWeight: FontWeight.w700,
                      color: hasResult
                          ? onColor
                          : onColor.withValues(alpha: 0.3),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppTokens.spaceSM),
            AnimatedOpacity(
              opacity: hasResult && isNumber ? 1.0 : 0.3,
              duration: AppMotion.duration(context, AppTokens.animFast),
              child: IgnorePointer(
                ignoring: !(hasResult && isNumber),
                child: CopyFeedbackBuilder(
                  copyIdentity: copyText,
                  onCopy: () => CopyUtils.copyPlainTextToClipboard(copyText),
                  builder: (context, icon, onPressed) => SecondaryIconButton(
                    icon: icon,
                    tooltip: 'העתק',
                    onPressed: onPressed!,
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppTokens.spaceXS),
            AnimatedOpacity(
              opacity: hasResult && isNumber ? 1.0 : 0.3,
              duration: AppMotion.duration(context, AppTokens.animFast),
              child: IgnorePointer(
                ignoring: !(hasResult && isNumber),
                child: SecondaryIconButton(
                  icon: OtzariaIcons.link_24_regular,
                  tooltip: 'העתק קישור לחישוב',
                  onPressed: () {
                    if (hasResult && isNumber) {
                      copyLinkToClipboard(_currentLink().toUri());
                    }
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionCard({required Widget child}) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: AppSurfaces.card(context),
      shape: RoundedRectangleBorder(
        borderRadius: AppTokens.borderRadiusAll,
        side: BorderSide(color: cs.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTokens.spaceMD),
        child: child,
      ),
    );
  }

  // ── עמודות יחידות ────────────────────────────────────────────────────────────
  Widget _buildUnitColumns() {
    final swapButton = _swapUnitsButton();

    final fromCard = _buildUnitCard(
      title: 'המר מ:',
      icon: FluentIcons.arrow_up_24_regular,
      selectedValue: _selectedFromUnit,
      onChanged: (val) {
        setState(() => _selectedFromUnit = val);
        _rememberedFromUnits[_selectedCategory] = val!;
        _convert();
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _screenFocusNode.requestFocus(),
        );
      },
    );

    final toCard = _buildUnitCard(
      title: 'המר ל:',
      icon: FluentIcons.arrow_down_24_regular,
      selectedValue: _selectedToUnit,
      onChanged: (val) {
        setState(() => _selectedToUnit = val);
        _rememberedToUnits[_selectedCategory] = val!;
        _convert();
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _screenFocusNode.requestFocus(),
        );
      },
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        const rowMinWidth = 560.0;
        if (constraints.maxWidth >= rowMinWidth) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: fromCard),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTokens.spaceSM,
                  vertical: AppTokens.spaceXL,
                ),
                child: swapButton,
              ),
              Expanded(child: toCard),
            ],
          );
        }
        return Column(
          children: [
            fromCard,
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceSM),
              child: swapButton,
            ),
            toCard,
          ],
        );
      },
    );
  }

  // ── כרטיס יחידה ────────────────────────────────────────────────────────────
  Widget _buildUnitCard({
    required String title,
    required IconData icon,
    required String? selectedValue,
    required ValueChanged<String?> onChanged,
  }) {
    final cs = Theme.of(context).colorScheme;
    final units = _units[_selectedCategory]!;
    final modernUnits = _getModernUnitsForCategory(_selectedCategory);
    final americanUnits =
        americanUnitFactors[_selectedCategory]?.keys.toList() ?? const [];
    final fixedUnits = _fixedUnitsForCategory(_selectedCategory);
    final ancientUnits = units.where((u) => !fixedUnits.contains(u)).toList();

    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppSurfaces.card(context),
        borderRadius: AppTokens.borderRadiusAll,
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppTokens.spaceMD,
              vertical: AppTokens.spaceSM + AppTokens.spaceXS,
            ),
            child: Row(
              children: [
                Icon(icon, size: AppTokens.iconSM, color: cs.primary),
                const SizedBox(width: AppTokens.spaceSM),
                Text(
                  title,
                  style: TextStyle(
                    fontSize: AppTokens.fontMD,
                    fontWeight: FontWeight.w600,
                    color: cs.primary,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(AppTokens.spaceMD),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (ancientUnits.isNotEmpty) ...[
                  _sectionLabel('חז"ל'),
                  const SizedBox(height: AppTokens.spaceSM),
                  Wrap(
                    spacing: AppTokens.spaceSM,
                    runSpacing: AppTokens.spaceSM,
                    children: ancientUnits
                        .map(
                          (u) => _buildChip(u, selectedValue == u, onChanged),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: AppTokens.spaceMD),
                ],
                if (modernUnits.isNotEmpty) ...[
                  _sectionLabel('מודרני'),
                  const SizedBox(height: AppTokens.spaceSM),
                  Wrap(
                    spacing: AppTokens.spaceSM,
                    runSpacing: AppTokens.spaceSM,
                    children: modernUnits
                        .map(
                          (u) => _buildChip(u, selectedValue == u, onChanged),
                        )
                        .toList(),
                  ),
                ],
                if (americanUnits.isNotEmpty) ...[
                  const SizedBox(height: AppTokens.spaceMD),
                  _sectionLabel('אמריקאי'),
                  const SizedBox(height: AppTokens.spaceSM),
                  Wrap(
                    spacing: AppTokens.spaceSM,
                    runSpacing: AppTokens.spaceSM,
                    children: americanUnits
                        .map(
                          (u) => _buildChip(u, selectedValue == u, onChanged),
                        )
                        .toList(),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Chip יחידה ──────────────────────────────────────────────────────────────
  Widget _buildChip(
    String unit,
    bool isSelected,
    ValueChanged<String?> onChanged,
  ) {
    return ChoiceChip(
      label: Text(unit),
      selected: isSelected,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      onSelected: (_) {
        onChanged(unit);
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _screenFocusNode.requestFocus(),
        );
      },
    );
  }

  // ── כותרת קבוצה ─────────────────────────────────────────────────────────────
  Widget _sectionLabel(String label) {
    final cs = Theme.of(context).colorScheme;
    return Text(
      label,
      style: TextStyle(
        fontSize: AppTokens.fontSM,
        fontWeight: FontWeight.w600,
        color: cs.onSurface.withValues(alpha: 0.6),
      ),
    );
  }

  // ── לוגיקת הצגת בחירת שיטה ───────────────────────────────────────────────
  bool _shouldShowOpinionSelector() {
    if (!_opinions.containsKey(_selectedCategory) ||
        _opinions[_selectedCategory]!.isEmpty) {
      return false;
    }

    final moderns = _fixedUnitsForCategory(_selectedCategory);
    final bool isFromModern = moderns.contains(_selectedFromUnit);
    final bool isToModern = moderns.contains(_selectedToUnit);

    return (isFromModern || isToModern) && !(isFromModern && isToModern);
  }

  List<String> _getModernUnitsForCategory(String category) {
    switch (category) {
      case 'אורך':
        return modernLengthUnits;
      case 'שטח':
        return modernAreaUnits;
      case 'נפח':
        return modernVolumeUnits;
      case 'משקל':
        return modernWeightUnits;
      case 'זמן':
        return modernTimeUnits;
      default:
        return [];
    }
  }

  /// יחידות שערכן קבוע ואינו תלוי בשיטה: מודרניות ואמריקאיות.
  List<String> _fixedUnitsForCategory(String category) => [
    ..._getModernUnitsForCategory(category),
    ...?americanUnitFactors[category]?.keys,
  ];

  // ── טיפול במקלדת ────────────────────────────────────────────────────────────
  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent) {
      final String character = event.character ?? '';

      // Check if the pressed key is a number or decimal point
      if (RegExp(r'[0-9.]').hasMatch(character)) {
        // Auto-focus the input field and add the character
        if (!_inputFocusNode.hasFocus) {
          _inputFocusNode.requestFocus();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final currentText = _inputController.text;
            final newText = currentText + character;
            _inputController.text = newText;
            _inputController.selection = TextSelection.fromPosition(
              TextPosition(offset: newText.length),
            );
            setState(() {});
            _convert();
          });
          return KeyEventResult.handled;
        }
      }
      // Check if the pressed key is a delete/backspace key
      else if (event.logicalKey == LogicalKeyboardKey.backspace ||
          event.logicalKey == LogicalKeyboardKey.delete) {
        // Auto-focus the input field and handle deletion
        if (!_inputFocusNode.hasFocus) {
          _inputFocusNode.requestFocus();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final currentText = _inputController.text;
            if (currentText.isNotEmpty) {
              final newText = currentText.substring(0, currentText.length - 1);
              _inputController.text = newText;
              _inputController.selection = TextSelection.fromPosition(
                TextPosition(offset: newText.length),
              );
              setState(() {});
              _convert();
            }
          });
          return KeyEventResult.handled;
        }
      }
    }
    return KeyEventResult.ignored;
  }
}
