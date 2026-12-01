import 'dart:io';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app.dart';
import '../data/app_database.dart';
import '../data/repositories/repositories.dart';
import '../data/repositories/budget_repository.dart';
import '../services/budget_engine.dart';
import '../pages/ledger_page.dart';
import '../services/export_service.dart';
import '../services/chart_scale.dart';
import '../services/statistics_service.dart';
import '../ui/ledger_row.dart';
import '../ui/money_format.dart';
import '../ui/month_popover.dart';
import '../ui/motion.dart';
import '../ui/tokens.dart';
import '../domain/models.dart';
import '../ui/ai_report_card.dart';

enum StatsRange { daily, monthly, yearly }

/// Statistics page: range switch, category pie, dual-line trend
/// (expense/income) + net balance. Drafts never counted.
class StatsPage extends ConsumerStatefulWidget {
  const StatsPage({super.key});

  @override
  ConsumerState<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends ConsumerState<StatsPage>
    with SingleTickerProviderStateMixin {
  StatsRange _range = StatsRange.daily;
  final ScrollController _scroll = ScrollController();

  TransactionRepository get _txRepo => ref.read(transactionRepositoryProvider);

  /// Monthly budgets for the chart allowances and the amortised baseline.
  BudgetRepository get _budgetRepo => ref.read(budgetRepositoryProvider);

  /// Shared selected month: analysis / ledger / stats are one source
  /// (DESIGN_MAIN 11.4).
  DateTime get _month => ref.watch(selectedMonthProvider);

  /// Month picker popover (same component as the analysis page).
  bool _monthOpen = false;

  /// Month button: opens the shared anchored popover, not the old sheet.
  void _toggleMonth() => setState(() => _monthOpen = !_monthOpen);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  CategoryRepository get _categoryRepo => ref.read(categoryRepositoryProvider);

  /// T-12c Part A: the ledger is the statistics page's child (明细 >).
  void _openLedger() {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const LedgerPage()));
  }

  Future<void> _export() async {
    final db = ref.read(databaseProvider);
    final dir = await _exportDirectory();
    final paths = await ExportService.exportAll(db: db, directory: dir);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已导出 ${paths.length} 个文件到文档目录'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<String> _exportDirectory() async {
    // Windows: documents; Android: Download. path_provider covers both.
    if (Theme.of(context).platform == TargetPlatform.android) {
      return '/storage/emulated/0/Download';
    }
    // Default to the user profile Documents directory on desktop.
    final home =
        Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        '.';
    return '$home${Platform.pathSeparator}Documents';
  }

  /// The live budget row of [month], or null.
  static BudgetMonth? _budgetOf(List<BudgetMonth> budgets, DateTime month) {
    final key = BudgetEngine.monthKey(month);
    for (final b in budgets) {
      if (b.yearMonth == key) return b;
    }
    return null;
  }

  /// Spendable budget of a row (income - planned savings); null = no row.
  static int? _spendableOf(BudgetMonth? b) => b == null
      ? null
      : BudgetEngine.budgetCents(
          incomeCents: b.incomeCents,
          savingsTargetCents: b.savingsTargetCents,
        );

  String get _periodLabel => switch (_range) {
    StatsRange.daily => '${_month.year} 年 ${_month.month} 月',
    StatsRange.monthly => '${_month.year} 年',
    StatsRange.yearly => '全部年份',
  };

  /// Chart series for the selected range: the points (one per x tick), the
  /// spendable allowance that applies to each index (null = 无预算) and the
  /// period's spendable budget (null = the period has no budget row).
  ({List<PeriodPoint> points, List<int?> allowances, int? spendableCents})
  _series(List<Transaction> txs, List<BudgetMonth> budgets) {
    switch (_range) {
      case StatsRange.daily:
        final budget = _budgetOf(budgets, _month);
        final spendable = _spendableOf(budget);
        final days = BudgetEngine.daysInMonth(_month.year, _month.month);
        final dayAllowance = spendable == null
            ? null
            : BudgetEngine.fixedDailyCents(
                budgetCents: spendable,
                daysInMonth: days,
              );
        final points = StatisticsService.monthDays(
          txs,
          month: _month,
          baselineIncomeByDayCents: StatisticsService.incomeBaselineByDay(
            budget: budget,
            month: _month,
          ),
        );
        return (
          points: points,
          allowances: List<int?>.filled(points.length, dayAllowance),
          spendableCents: spendable,
        );
      case StatsRange.monthly:
        final year = _month.year;
        final incomeByMonth = <int, int>{};
        final allowanceByMonth = <int, int?>{};
        int? spendableSum;
        for (final b in budgets) {
          final parts = b.yearMonth.split('-');
          if (parts.length != 2) continue;
          final y = int.tryParse(parts[0]);
          final m = int.tryParse(parts[1]);
          if (y != year || m == null) continue;
          incomeByMonth[m] = b.incomeCents;
          allowanceByMonth[m] = _spendableOf(b);
          spendableSum = (spendableSum ?? 0) + (_spendableOf(b) ?? 0);
        }
        final points = StatisticsService.monthlyTrend(
          txs,
          year: year,
          baselineIncomeByMonth: incomeByMonth,
        );
        return (
          points: points,
          allowances: [
            for (var i = 0; i < points.length; i++) allowanceByMonth[i + 1],
          ],
          spendableCents: spendableSum,
        );
      case StatsRange.yearly:
        final incomeByYear = <int, int>{};
        final spendableByYear = <int, int>{};
        for (final b in budgets) {
          final y = int.tryParse(b.yearMonth.split('-').first);
          if (y == null) continue;
          incomeByYear[y] = (incomeByYear[y] ?? 0) + b.incomeCents;
          spendableByYear[y] =
              (spendableByYear[y] ?? 0) + (_spendableOf(b) ?? 0);
        }
        final points = StatisticsService.yearlyTrend(
          txs,
          baselineIncomeByYear: incomeByYear,
        );
        return (
          points: points,
          allowances: [
            for (final p in points)
              spendableByYear[int.tryParse(p.label.replaceAll('年', '')) ?? 0],
          ],
          spendableCents: spendableByYear.isEmpty
              ? null
              : spendableByYear.values.fold<int>(0, (a, b) => a + b),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: StreamBuilder<List<BudgetMonth>>(
          stream: _budgetRepo.watchMonths(),
          builder: (context, budgetSnapshot) {
            final budgets = budgetSnapshot.data ?? const <BudgetMonth>[];
            return StreamBuilder<List<Transaction>>(
              stream: _txRepo.watchAll(),
              builder: (context, snapshot) {
                final transactions = snapshot.data ?? const <Transaction>[];
                final series = _series(transactions, budgets);
                final summary = StatisticsService.summarize(series.points);
                final bars = StatisticsService.spendBars(
                  series.points,
                  allowanceByIndex: series.allowances,
                );

                return Stack(
                  children: [
                    Column(
                      children: [
                        _StatsTopBar(
                          month: _month,
                          open: _monthOpen,
                          onMonth: _toggleMonth,
                          onLedger: _openLedger,
                        ),
                        Expanded(
                          child: ListView(
                            controller: _scroll,
                            physics: const InertialScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.analysisPadH,
                              AppSpacing.analysisTop,
                              AppSpacing.analysisPadH,
                              AppSpacing.analysisTail,
                            ),
                            children: [
                              SinkAwayHeader(
                                controller: _scroll,
                                child: _StatsHero(
                                  netCents: summary.netCents,
                                  baselineIncomeCents:
                                      summary.baselineIncomeCents,
                                  tempIncomeCents: summary.tempIncomeCents,
                                  expenseCents: summary.expenseCents,
                                  spendableCents: series.spendableCents,
                                ),
                              ),
                              const SizedBox(
                                height: AppSpacing.analysisSectionGap,
                              ),
                              _RangePills(
                                range: _range,
                                onChanged: (r) => setState(() => _range = r),
                              ),
                              const SizedBox(
                                height: AppSpacing.analysisSectionGap,
                              ),
                              _SpendChartCard(
                                range: _range,
                                bars: bars,
                                periodLabel: _periodLabel,
                              ),
                              const SizedBox(
                                height: AppSpacing.analysisSectionGap,
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('收支趋势', style: _St.serifTitle),
                                  const SizedBox(height: 6),
                                  _FadeRise(
                                    delayFactor: 0.18,
                                    child: _TrendChart(
                                      points: series.points,
                                      range: _range,
                                      hasBudget: bars.any(
                                        (b) => b.allowanceCents != null,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(
                                height: AppSpacing.analysisSectionGap,
                              ),
                              _FadeRise(
                                delayFactor: 0.22,
                                child: AiReportCard(
                                  scope: switch (_range) {
                                    StatsRange.daily =>
                                      AiAnalysisScope.reportDay,
                                    StatsRange.monthly =>
                                      AiAnalysisScope.reportMonth,
                                    StatsRange.yearly =>
                                      AiAnalysisScope.reportYear,
                                  },
                                  periodLabel: _periodLabel,
                                ),
                              ),
                              const SizedBox(
                                height: AppSpacing.analysisSectionGap,
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('支出类别占比', style: _St.serifTitle),
                                  const SizedBox(height: 6),
                                  _FadeRise(
                                    delayFactor: 0.3,
                                    child: _CategoryPieCard(
                                      transactions: transactions,
                                      monthTransactions: LedgerGrouping.inMonth(
                                        transactions,
                                        _month,
                                      ),
                                      categoryRepo: _categoryRepo,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(
                                height: AppSpacing.analysisSectionGap,
                              ),
                              SizedBox(
                                width: double.infinity,
                                height: 44,
                                child: OutlinedButton(
                                  key: const Key('stats_export_button'),
                                  onPressed: _export,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppColors.goldAccent,
                                    side: const BorderSide(
                                      color: AppColors.goldAccent,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        AppRadius.recordPill,
                                      ),
                                    ),
                                    textStyle: const TextStyle(
                                      fontFamily: AppFont.sansFamily,
                                      fontSize: 13,
                                    ),
                                  ),
                                  child: const Text('导出 CSV / JSON（带 BOM）'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (_monthOpen) ...[
                      Positioned.fill(
                        child: GestureDetector(
                          key: const Key('stats_month_scrim'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _monthOpen = false),
                        ),
                      ),
                      Positioned(
                        left: AppSpacing.analysisPadH,
                        top: AppSpacing.analysisTopBar,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight:
                                MediaQuery.sizeOf(context).height -
                                AppSpacing.analysisTopBar -
                                AppSpacing.m,
                          ),
                          child: MonthPopover(
                            selected: _month,
                            today: DateTime.now(),
                            onPick: (m) {
                              ref
                                  .read(selectedMonthProvider.notifier)
                                  .select(m);
                              setState(() => _monthOpen = false);
                            },
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

/// Money label with thousands separators (DESIGN_MAIN 11.2: 1,200).
String statsMoney(int cents) {
  final sign = cents < 0 ? '-' : '';
  final abs = cents.abs();
  final yuan = (abs ~/ 100).toString();
  final buf = StringBuffer();
  for (var i = 0; i < yuan.length; i++) {
    if (i > 0 && (yuan.length - i) % 3 == 0) buf.write(',');
    buf.write(yuan[i]);
  }
  final rest = abs % 100;
  if (rest == 0) return '$sign\u00a5$buf';
  return '$sign\u00a5$buf.${rest.toString().padLeft(2, '0')}';
}

/// Bottom axis: integer x positions only, so labels can never drift away from
/// the bars / points (T-21 diagnosis 2: the old length/6 interval is banned).
/// [step] sets the density; the first and last data points always get a label.
AxisTitles _bottomAxis(
  List<String> labels, {
  required int step,
  required TextStyle? style,
}) {
  final last = labels.length - 1;
  return AxisTitles(
    sideTitles: SideTitles(
      showTitles: true,
      reservedSize: 22,
      interval: 1,
      getTitlesWidget: (value, meta) {
        final index = value.round();
        if ((value - index).abs() > 0.001) return const SizedBox.shrink();
        if (index < 0 || index >= labels.length) return const SizedBox.shrink();
        final show = index == 0 || index == last || index % step == 0;
        if (!show) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(labels[index], style: style),
        );
      },
    ),
  );
}

/// Left axis: four money ticks (0 / 1/3 / 2/3 / max), tabular figures.
AxisTitles _leftAxis(double maxY, {required TextStyle? style}) {
  final interval = maxY > 0 ? maxY / 3 : 1.0;
  return AxisTitles(
    sideTitles: SideTitles(
      showTitles: true,
      reservedSize: 58,
      interval: interval,
      getTitlesWidget: (value, meta) {
        if (value < -0.001 || value > maxY * 1.0001) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Text(statsMoney(value.round()), style: style),
        );
      },
    ),
  );
}

TextStyle? _axisStyle(BuildContext context) => const TextStyle(
  fontFamily: AppFont.sansFamily,
  fontSize: 10,
  height: 14 / 10,
  color: AppColors.inkSecondary,
  fontFeatures: AppFont.tabularFigures,
);

/// Shared text styles for the B ledger layout.
abstract final class _St {
  static const TextStyle serifTitle = TextStyle(
    fontFamily: AppFont.serifFamily,
    fontSize: AppFont.sectionTitle,
    height: AppFont.sectionTitleLine / AppFont.sectionTitle,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.2,
    color: AppColors.ink,
  );

  static const TextStyle eyebrow = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: AppFont.eyebrow,
    height: 16 / 12,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.2,
    color: AppColors.inkSecondary,
  );

  static const TextStyle body = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: AppFont.smallLine,
    height: 16 / 12,
    color: AppColors.inkSecondary,
  );
}

/// Fixed 56dp top bar: page title + month button (shared popover) + 明细 exit.
class _StatsTopBar extends StatelessWidget {
  const _StatsTopBar({
    required this.month,
    required this.open,
    required this.onMonth,
    required this.onLedger,
  });

  final DateTime month;
  final bool open;
  final VoidCallback onMonth;
  final VoidCallback onLedger;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return SizedBox(
      height: AppSpacing.analysisTopBar,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.analysisPadH,
        ),
        child: Row(
          children: [
            const Text(
              '统计',
              style: TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: 15,
                height: 20 / 15,
                fontWeight: FontWeight.w500,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(width: AppSpacing.m),
            GestureDetector(
              onTap: onMonth,
              child: SizedBox(
                key: const Key('stats_month_button'),
                height: 44,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${month.year} 年 ${month.month} 月',
                      style: const TextStyle(
                        fontFamily: AppFont.sansFamily,
                        fontSize: 15,
                        height: 20 / 15,
                        fontWeight: FontWeight.w500,
                        color: AppColors.ink,
                        fontFeatures: AppFont.tabularFigures,
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnimatedRotation(
                      turns: open ? 0.5 : 0,
                      duration: reduceMotion
                          ? Duration.zero
                          : AppMotion.caretTurn,
                      curve: Curves.easeOutCubic,
                      child: const Icon(
                        Icons.keyboard_arrow_down,
                        size: 18,
                        color: AppColors.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Spacer(),
            TextButton(
              key: const Key('stats_ledger_entry'),
              onPressed: onLedger,
              style: TextButton.styleFrom(
                minimumSize: Size.zero,
                padding: const EdgeInsets.fromLTRB(8, 6, 0, 6),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: AppColors.inkSecondary,
                textStyle: const TextStyle(
                  fontFamily: AppFont.sansFamily,
                  fontSize: 13,
                  height: 19 / 13,
                ),
              ),
              child: const Text('明细 ›'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Net-balance hero: the page's brand number + the four figures behind it.
class _StatsHero extends StatelessWidget {
  const _StatsHero({
    required this.netCents,
    required this.baselineIncomeCents,
    required this.tempIncomeCents,
    required this.expenseCents,
    required this.spendableCents,
  });

  final int netCents;
  final int baselineIncomeCents;
  final int tempIncomeCents;
  final int expenseCents;
  final int? spendableCents;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '净结余（保底 + 临时 − 支出）',
          key: Key('stats_net_label'),
          style: _St.eyebrow,
        ),
        const SizedBox(height: 6),
        CountUpNumber(
          key: const Key('stats_net_value'),
          valueCents: netCents,
          builder: (context, cents) {
            final text = Text(
              _yuanStatic(cents),
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontFamily: AppFont.numberFamily,
                fontSize: AppFont.brandNumber,
                height: AppFont.heroLine / AppFont.heroNumber,
                fontWeight: FontWeight.w600,
                color: cents < 0 ? AppColors.semanticExpense : AppColors.ink,
                fontFeatures: AppFont.tabularFigures,
              ),
            );
            final rendered = cents < 0
                ? text
                : ShaderMask(
                    shaderCallback: (bounds) =>
                        AppGradient.goldText.createShader(bounds),
                    child: text,
                  );
            return FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: rendered,
            );
          },
        ),
        const SizedBox(height: AppSpacing.analysisLedgerGap),
        const Divider(height: 1, thickness: 1, color: AppColors.hairline),
        const SizedBox(height: AppSpacing.analysisLedgerPadTop),
        LedgerRow(
          items: [
            (
              label: '保底收入',
              value: _yuanStatic(baselineIncomeCents),
              danger: false,
            ),
            (label: '临时收入', value: _yuanStatic(tempIncomeCents), danger: false),
            (label: '支出', value: _yuanStatic(expenseCents), danger: false),
            (
              label: '可花预算',
              value: spendableCents == null
                  ? '未设预算'
                  : _yuanStatic(spendableCents!),
              danger: false,
            ),
          ],
        ),
      ],
    );
  }
}

/// 日 / 月 / 年 pills (B language, replaces SegmentedButton).
class _RangePills extends StatelessWidget {
  const _RangePills({required this.range, required this.onChanged});

  final StatsRange range;
  final ValueChanged<StatsRange> onChanged;

  static const _labels = <StatsRange, String>{
    StatsRange.daily: '日',
    StatsRange.monthly: '月',
    StatsRange.yearly: '年',
  };

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final entry in _labels.entries) ...[
          if (entry.key != StatsRange.daily) const SizedBox(width: 8),
          TouchedScale(
            pressedScale: 0.97,
            onTap: () => onChanged(entry.key),
            child: Container(
              height: 36,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                color: entry.key == range
                    ? AppColors.goldContainer
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(AppRadius.recordPill),
                border: Border.all(
                  color: entry.key == range
                      ? AppColors.goldLine
                      : AppColors.hairline,
                ),
              ),
              child: Text(
                entry.value,
                style: TextStyle(
                  fontFamily: AppFont.sansFamily,
                  fontSize: 13,
                  height: 18 / 13,
                  color: entry.key == range
                      ? AppColors.goldAccent
                      : AppColors.inkSecondary,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Section shell without a card: the chart draws straight on the page.
class _SectionPanel extends StatelessWidget {
  const _SectionPanel({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// Staged chart entry: values grow from zero over 640ms, one curve, and the
/// whole thing collapses to the final frame when motion is reduced.
class _Reveal extends StatelessWidget {
  const _Reveal({required this.builder});

  final Widget Function(BuildContext context, double t) builder;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return builder(context, 1);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: AppMotion.chartReveal,
      curve: Curves.easeOutCubic,
      builder: (context, t, _) => builder(context, t),
    );
  }
}

/// Entry for a section whose content must NOT rebuild per frame: the child is
/// built once and only its opacity and offset animate.
class _FadeRise extends StatelessWidget {
  const _FadeRise({required this.child, this.delayFactor = 0.0});

  final Widget child;
  final double delayFactor;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: AppMotion.chartReveal,
      curve: Interval(
        delayFactor.clamp(0.0, 0.9),
        1,
        curve: Curves.easeOutCubic,
      ),
      builder: (context, t, builtChild) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - t)),
          child: builtChild,
        ),
      ),
      child: child,
    );
  }
}

/// One-line readout that appears when a chart element is touched.
class _ChartReadout extends StatelessWidget {
  const _ChartReadout({required this.label, required this.value, this.note});

  final String label;
  final String value;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('stats_chart_readout'),
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Text(
            label,
            style: const TextStyle(
              fontFamily: AppFont.sansFamily,
              fontSize: AppFont.smallLine,
              height: 16 / 12,
              color: AppColors.inkSecondary,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: const TextStyle(
              fontFamily: AppFont.sansFamily,
              fontSize: 13,
              height: 18 / 13,
              fontWeight: FontWeight.w500,
              color: AppColors.ink,
              fontFeatures: AppFont.tabularFigures,
            ),
          ),
          if (note != null) ...[
            const SizedBox(width: 8),
            Text(
              note!,
              style: const TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: AppFont.smallLine,
                height: 16 / 12,
                color: AppColors.inkSecondary,
                fontFeatures: AppFont.tabularFigures,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _yuanStatic(int cents) {
  final display = cents % 100 == 0
      ? (cents ~/ 100).toString()
      : (cents / 100).toStringAsFixed(2);
  return '\u00a5$display';
}

String _tempIncomeLabel(StatsRange range, int index, String label, int cents) {
  final amount = statsMoney(cents);
  return range == StatsRange.daily
      ? '${index + 1} 号 临时收入 +$amount'
      : '$label 临时收入 +$amount';
}

/// Chart 1 (A): 每日支出 - 额度对照 (bars + allowance baseline + temp income).
///
/// Month / year views draw paired expense / income bars instead of the day
/// bars; the allowance rule stays (month budget vs month spend, year budget vs
/// year spend).
class _SpendChartCard extends StatefulWidget {
  const _SpendChartCard({
    required this.range,
    required this.bars,
    required this.periodLabel,
  });

  final StatsRange range;
  final List<SpendBar> bars;
  final String periodLabel;

  @override
  State<_SpendChartCard> createState() => _SpendChartCardState();
}

class _SpendChartCardState extends State<_SpendChartCard> {
  /// Touched bar index; drives the readout under the chart.
  int? _touched;

  StatsRange get range => widget.range;
  List<SpendBar> get bars => widget.bars;
  String get periodLabel => widget.periodLabel;

  bool get _paired => range != StatsRange.daily;

  String get _title => switch (range) {
    StatsRange.daily => '每日支出 \u00b7 额度对照',
    StatsRange.monthly => '每月支出 \u00b7 预算对照',
    StatsRange.yearly => '每年支出 \u00b7 预算对照',
  };

  @override
  Widget build(BuildContext context) {
    final style = _axisStyle(context);
    final hasBudget = bars.any((b) => b.allowanceCents != null);
    final flatAllowance = range == StatsRange.daily && bars.isNotEmpty
        ? bars.first.allowanceCents
        : null;
    final tempBars = [
      for (final b in bars)
        if (b.hasTempIncome) b,
    ];
    final hasRecords = bars.any(
      (b) => b.expenseCents > 0 || b.tempIncomeCents > 0,
    );

    return _SectionPanel(
      key: const Key('stats_spend_chart'),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_title, style: _St.serifTitle),
            const SizedBox(height: AppSpacing.xs),
            if (!hasBudget)
              Text(
                '先设置本月预算',
                key: const Key('stats_no_budget_hint'),
                style: _St.body.copyWith(color: AppColors.inkSecondary),
              ),
            const SizedBox(height: AppSpacing.s),
            if (!hasRecords)
              SizedBox(
                height: 150,
                child: Center(
                  child: Text(
                    '这个周期还没有记录',
                    key: const Key('stats_spend_empty'),
                    style: _St.body,
                  ),
                ),
              )
            else
              _Reveal(
                builder: (context, t) => SizedBox(
                  height: 210,
                  child: _barChart(context, style, flatAllowance, reveal: t),
                ),
              ),
            if (_touched != null && _touched! >= 0 && _touched! < bars.length)
              _ChartReadout(
                label: bars[_touched!].label,
                value: statsMoney(bars[_touched!].expenseCents),
                note: bars[_touched!].allowanceCents == null
                    ? null
                    : '额度 ${statsMoney(bars[_touched!].allowanceCents!)}',
              ),
            if (!_paired && tempBars.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.s),
              for (final b in tempBars)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(
                    key: Key('stats_temp_income_${b.index}'),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: AppColors.semanticIncome,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Text(
                        _tempIncomeLabel(
                          range,
                          b.index,
                          b.label,
                          b.tempIncomeCents,
                        ),
                        style: _St.body,
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _barChart(
    BuildContext context,
    TextStyle? style,
    int? flatAllowance, {
    double reveal = 1,
  }) {
    final scaleValues = <num>[
      for (final b in bars) b.expenseCents,
      if (_paired)
        for (final b in bars) b.tempIncomeCents,
      if (!_paired && flatAllowance != null && flatAllowance > 0) flatAllowance,
    ];
    final scale = ChartScale.resolve(scaleValues);
    final maxY = scale.maxY;
    final clamped = scale.clampedIndexes;
    final tempBars = [
      for (final b in bars)
        if (b.hasTempIncome) b,
    ];
    final allowanceScaleIndex =
        !_paired && flatAllowance != null && flatAllowance > 0
        ? bars.length
        : null;
    final clampedAllowance =
        allowanceScaleIndex != null && clamped.contains(allowanceScaleIndex);
    final drawnAllowance = flatAllowance == null
        ? null
        : math.min(flatAllowance.toDouble(), maxY);

    return LayoutBuilder(
      builder: (context, constraints) {
        final plot = _ChartPlot(
          width: constraints.maxWidth,
          height: constraints.maxHeight,
        );
        final clampedLabels = <Widget>[
          if (clampedAllowance && flatAllowance != null)
            _ClampBadge(
              key: const Key('stats_clamped_allowance'),
              text: '额度 ${statsMoney(flatAllowance)} \u2191',
            ),
          for (final b in bars)
            if (clamped.contains(b.index) && b.expenseCents > 0)
              _ClampBadge(
                key: Key('stats_clamped_expense_${b.index}'),
                text: '支出 ${statsMoney(b.expenseCents)} \u2191',
              ),
          if (_paired)
            for (final b in bars)
              if (clamped.contains(bars.length + b.index) &&
                  b.tempIncomeCents > 0)
                _ClampBadge(
                  key: Key('stats_clamped_temp_${b.index}'),
                  text: '临时收入 ${statsMoney(b.tempIncomeCents)} \u2191',
                ),
        ];

        return Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned.fill(
              child: BarChart(
                duration: Duration.zero,
                BarChartData(
                  minY: 0,
                  maxY: maxY,
                  alignment: BarChartAlignment.spaceAround,
                  gridData: const FlGridData(
                    show: true,
                    drawVerticalLine: false,
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    leftTitles: _leftAxis(maxY, style: style),
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    bottomTitles: _bottomAxis(
                      [for (final b in bars) b.label],
                      step: _paired ? 2 : 5,
                      style: style,
                    ),
                  ),
                  barTouchData: BarTouchData(
                    enabled: true,
                    touchTooltipData: BarTouchTooltipData(
                      getTooltipItem: (group, groupIndex, rod, rodIndex) =>
                          null,
                    ),
                    touchCallback: (event, response) {
                      if (event is! FlTapUpEvent) return;
                      final index = response?.spot?.touchedBarGroupIndex;
                      if (index == null) return;
                      setState(() => _touched = index);
                    },
                  ),
                  extraLinesData: ExtraLinesData(
                    horizontalLines: [
                      if (drawnAllowance != null && drawnAllowance > 0)
                        HorizontalLine(
                          y: drawnAllowance * reveal,
                          color: AppColors.goldAccent,
                          strokeWidth: 1,
                          dashArray: const <int>[4, 3],
                        ),
                    ],
                  ),
                  barGroups: [
                    for (final b in bars)
                      BarChartGroupData(
                        x: b.index,
                        barsSpace: 2,
                        barRods: [
                          _expenseRod(b, maxY: maxY, reveal: reveal),
                          if (_paired)
                            _incomeRod(b, maxY: maxY, reveal: reveal),
                        ],
                      ),
                  ],
                ),
              ),
            ),
            if (!_paired)
              for (final b in tempBars)
                Positioned(
                  left: plot.xForBar(b.index, bars.length) - 3.5,
                  top:
                      plot.yForValue(
                        math.min(b.expenseCents.toDouble(), maxY),
                        maxY,
                      ) -
                      3.5,
                  child: SizedBox(
                    key: Key('stats_temp_marker_${b.index}'),
                    width: 7,
                    height: 7,
                    child: const DecoratedBox(
                      decoration: BoxDecoration(
                        color: AppColors.semanticIncome,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
            if (clampedLabels.isNotEmpty)
              Positioned(
                left: plot.plotLeft,
                right: 4,
                top: 2,
                child: IgnorePointer(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    children: clampedLabels,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  /// Expense rod: inside-allowance segment (elevated + hairline) + the part
  /// past the allowance (semanticExpense). Temporary income is an overlay
  /// marker (pixel-positioned), never a data-unit stack segment.
  BarChartRodData _expenseRod(
    SpendBar b, {
    required double maxY,
    double reveal = 1,
  }) {
    final drawn = math.min(b.expenseCents.toDouble(), maxY);
    final allowance = b.allowanceCents?.toDouble();
    final drawnAllowance = allowance == null
        ? drawn
        : math.min(allowance, maxY);
    final base = math.min(drawn, drawnAllowance) * reveal;
    final over =
        math.max(0.0, drawn - math.min(drawn, drawnAllowance)) * reveal;
    final items = <BarChartRodStackItem>[
      BarChartRodStackItem(0, base, AppColors.goldDeep),
      if (over > 0)
        BarChartRodStackItem(base, base + over, AppColors.semanticExpense),
    ];
    return BarChartRodData(
      toY: base + over,
      width: _paired ? 7 : 11,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
      rodStackItems: items,
    );
  }

  BarChartRodData _incomeRod(
    SpendBar b, {
    required double maxY,
    double reveal = 1,
  }) {
    final drawn = math.min(b.tempIncomeCents.toDouble(), maxY) * reveal;
    return BarChartRodData(
      toY: drawn,
      color: AppColors.semanticIncome,
      width: 7,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
    );
  }
}

/// Chart 2 (B): 收支趋势 (dual line).
///
/// The income line only plots amortised guaranteed income
/// (`baselineIncomeCents`); temporary income never enters the line or y-scale.
/// It is an overlay annotation: dashed leader + 3.5px dot + label.
class _TrendChart extends StatefulWidget {
  const _TrendChart({
    required this.points,
    required this.range,
    required this.hasBudget,
  });

  final List<PeriodPoint> points;
  final StatsRange range;
  final bool hasBudget;

  @override
  State<_TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<_TrendChart> {
  /// Touched point index; drives the readout under the chart.
  int? _touched;

  List<PeriodPoint> get points => widget.points;
  StatsRange get range => widget.range;
  bool get hasBudget => widget.hasBudget;

  @override
  Widget build(BuildContext context) {
    final style = _axisStyle(context);
    final hasRecords = points.any(
      (p) =>
          p.expenseCents > 0 || p.incomeCents > 0 || p.baselineIncomeCents > 0,
    );
    if (points.isEmpty || !hasRecords) {
      return _SectionPanel(
        child: SizedBox(
          height: 150,
          child: Center(
            child: Text(
              '这个周期还没有记录',
              key: const Key('stats_trend_empty'),
              style: _St.body,
            ),
          ),
        ),
      );
    }

    final showIncomeLine =
        hasBudget && points.any((p) => p.baselineIncomeCents > 0);
    final scaleValues = <num>[
      for (final p in points) p.expenseCents,
      if (showIncomeLine)
        for (final p in points) p.baselineIncomeCents,
    ];
    final scale = ChartScale.resolve(scaleValues);
    final maxY = scale.maxY;
    final clamped = scale.clampedIndexes;
    final baselineOffset = points.length;
    final maxX = points.length <= 1 ? 1.0 : (points.length - 1).toDouble();

    final tempPoints = <({int index, int cents})>[
      for (var i = 0; i < points.length; i++)
        if (points[i].incomeCents > 0) (index: i, cents: points[i].incomeCents),
    ];

    final clampedBaselineValues = <int>{};
    final clampedExpenseValues = <int>{};
    for (var i = 0; i < points.length; i++) {
      if (clamped.contains(i)) {
        clampedExpenseValues.add(points[i].expenseCents);
      }
      if (showIncomeLine && clamped.contains(baselineOffset + i)) {
        clampedBaselineValues.add(points[i].baselineIncomeCents);
      }
    }
    final baselineLabels = clampedBaselineValues.toList()..sort();
    final expenseLabels = clampedExpenseValues.toList()..sort();
    final clampedLabels = <Widget>[
      for (final value in baselineLabels)
        _ClampBadge(
          key: Key('stats_clamped_baseline_$value'),
          text: '保底收入 ${statsMoney(value)} \u2191',
        ),
      for (final value in expenseLabels)
        _ClampBadge(
          key: Key('stats_clamped_expense_$value'),
          text: '支出 ${statsMoney(value)} \u2191',
        ),
    ];

    return _SectionPanel(
      key: const Key('stats_trend_card'),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 210,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final plot = _ChartPlot(
                    width: constraints.maxWidth,
                    height: constraints.maxHeight,
                  );
                  return Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      Positioned.fill(
                        child: LineChart(
                          duration: Duration.zero,
                          LineChartData(
                            minY: 0,
                            maxY: maxY,
                            minX: 0,
                            maxX: maxX,
                            gridData: const FlGridData(
                              show: true,
                              drawVerticalLine: false,
                            ),
                            borderData: FlBorderData(show: false),
                            lineTouchData: LineTouchData(
                              enabled: true,
                              touchTooltipData: LineTouchTooltipData(
                                getTooltipItems: (spots) =>
                                    <LineTooltipItem?>[],
                              ),
                              touchCallback: (event, response) {
                                if (event is! FlTapUpEvent) return;
                                final spot =
                                    response?.lineBarSpots?.firstOrNull;
                                if (spot == null) return;
                                setState(() => _touched = spot.spotIndex);
                              },
                            ),
                            titlesData: FlTitlesData(
                              leftTitles: _leftAxis(maxY, style: style),
                              topTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false),
                              ),
                              rightTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false),
                              ),
                              bottomTitles: _bottomAxis(
                                [for (final p in points) p.label],
                                step: range == StatsRange.daily
                                    ? 5
                                    : (range == StatsRange.monthly ? 2 : 1),
                                style: style,
                              ),
                            ),
                            lineBarsData: [
                              LineChartBarData(
                                spots: [
                                  for (var i = 0; i < points.length; i++)
                                    FlSpot(
                                      i.toDouble(),
                                      math.min(
                                        points[i].expenseCents.toDouble(),
                                        maxY,
                                      ),
                                    ),
                                ],
                                isCurved: true,
                                preventCurveOverShooting: true,
                                color: AppColors.goldAccent,
                                barWidth: 2,
                                dotData: FlDotData(show: points.length < 14),
                              ),
                              if (showIncomeLine)
                                LineChartBarData(
                                  spots: [
                                    for (var i = 0; i < points.length; i++)
                                      FlSpot(
                                        i.toDouble(),
                                        math.min(
                                          points[i].baselineIncomeCents
                                              .toDouble(),
                                          maxY,
                                        ),
                                      ),
                                  ],
                                  isCurved: true,
                                  preventCurveOverShooting: true,
                                  color: AppColors.semanticIncome,
                                  barWidth: 2,
                                  dotData: FlDotData(show: points.length < 14),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (tempPoints.isNotEmpty)
                        Positioned.fill(
                          child: CustomPaint(
                            key: const Key('stats_trend_temp_leaders'),
                            painter: _TempIncomeLeaderPainter(
                              tempIndexes: [
                                for (final t in tempPoints) t.index,
                              ],
                              baselineValues: [
                                for (final p in points)
                                  showIncomeLine
                                      ? p.baselineIncomeCents.toDouble()
                                      : 0.0,
                              ],
                              maxY: maxY,
                              maxX: maxX,
                              plot: plot,
                            ),
                          ),
                        ),
                      for (final t in tempPoints)
                        Positioned(
                          left: plot.xForPoint(t.index.toDouble(), maxX) - 3.5,
                          top: 8.0 - 3.5,
                          child: SizedBox(
                            key: Key('stats_trend_temp_marker_${t.index}'),
                            width: 7,
                            height: 7,
                            child: const DecoratedBox(
                              decoration: BoxDecoration(
                                color: AppColors.semanticIncome,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        ),
                      if (clampedLabels.isNotEmpty)
                        Positioned(
                          left: plot.plotLeft,
                          right: 4,
                          top: 2,
                          child: IgnorePointer(
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 2,
                              children: clampedLabels,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            if (!hasBudget) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                '未设本月预算；绿点/标注为临时收入',
                key: const Key('stats_no_budget_note'),
                style: _St.body.copyWith(color: AppColors.inkSecondary),
              ),
            ],
            if (tempPoints.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.s),
              for (final t in tempPoints)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    _tempIncomeLabel(
                      range,
                      t.index,
                      points[t.index].label,
                      t.cents,
                    ),
                    style: _St.body,
                  ),
                ),
            ],
            if (_touched != null && _touched! >= 0 && _touched! < points.length)
              _ChartReadout(
                label: points[_touched!].label,
                value: statsMoney(points[_touched!].expenseCents),
                note: hasBudget
                    ? '保底 ${statsMoney(points[_touched!].baselineIncomeCents)}'
                    : null,
              ),
          ],
        ),
      ),
    );
  }
}

/// Pixel-space geometry for the chart overlays.
///
/// It mirrors the axis reservations used by [_leftAxis] (58) and [_bottomAxis]
/// (22), then clamps every point back inside the plot. No visual size is ever
/// converted into a data unit here.
class _ChartPlot {
  _ChartPlot({required this.width, required this.height})
    : plotLeft = 58,
      plotTop = 0,
      plotWidth = math.max(0.0, width - 58),
      plotHeight = math.max(0.0, height - 22);

  final double width;
  final double height;
  final double plotLeft;
  final double plotTop;
  final double plotWidth;
  final double plotHeight;

  double xForBar(int index, int count) {
    if (count <= 0) return plotLeft;
    final groupWidth = plotWidth / count;
    return _clamp(
      plotLeft + groupWidth * (index + 0.5),
      plotLeft + 3.5,
      plotLeft + plotWidth - 3.5,
    );
  }

  double xForPoint(double index, double maxX) {
    final span = maxX <= 0 ? 1.0 : maxX;
    return _clamp(
      plotLeft + (index / span) * plotWidth,
      plotLeft + 3.5,
      plotLeft + plotWidth - 3.5,
    );
  }

  double yForValue(double value, double maxY, {double minY = 11.5}) {
    if (maxY <= 0) return plotHeight;
    final raw = plotHeight - (value / maxY) * plotHeight;
    return _clamp(raw, minY, plotHeight - 3.5);
  }

  static double _clamp(double value, double min, double max) {
    if (value < min) return min;
    if (value > max) return max;
    return value;
  }
}

/// Small top-of-chart annotation for a clamped element, for example
/// `额度 250 `.
class _ClampBadge extends StatelessWidget {
  const _ClampBadge({required this.text, super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: AppColors.inkSecondary, fontSize: 10),
    );
  }
}

/// Draws the dashed vertical leader for chart-2 temporary income annotations.
class _TempIncomeLeaderPainter extends CustomPainter {
  _TempIncomeLeaderPainter({
    required this.tempIndexes,
    required this.baselineValues,
    required this.maxY,
    required this.maxX,
    required this.plot,
  });

  final List<int> tempIndexes;
  final List<double> baselineValues;
  final double maxY;
  final double maxX;
  final _ChartPlot plot;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.semanticIncome
      ..strokeWidth = 1;
    for (final index in tempIndexes) {
      final x = plot.xForPoint(index.toDouble(), maxX);
      final startY = plot.yForValue(baselineValues[index], maxY, minY: 8.0);
      _drawDashedVerticalLine(canvas, x, startY, 8.0, paint);
    }
  }

  void _drawDashedVerticalLine(
    Canvas canvas,
    double x,
    double fromY,
    double toY,
    Paint paint,
  ) {
    const dash = 4.0;
    const gap = 3.0;
    final total = (toY - fromY).abs();
    if (total <= 0) return;
    final direction = toY >= fromY ? 1.0 : -1.0;
    var travelled = 0.0;
    while (travelled < total) {
      final start = fromY + direction * travelled;
      final end = fromY + direction * math.min(travelled + dash, total);
      canvas.drawLine(Offset(x, start), Offset(x, end), paint);
      travelled += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _TempIncomeLeaderPainter oldDelegate) {
    return oldDelegate.tempIndexes != tempIndexes ||
        oldDelegate.baselineValues != baselineValues ||
        oldDelegate.maxY != maxY ||
        oldDelegate.maxX != maxX ||
        oldDelegate.plot != plot;
  }
}

/// Category pie card with legend.
class _CategoryPieCard extends ConsumerStatefulWidget {
  const _CategoryPieCard({
    required this.transactions,
    required this.monthTransactions,
    required this.categoryRepo,
  });

  final List<Transaction> transactions;
  final List<Transaction> monthTransactions;
  final CategoryRepository categoryRepo;

  @override
  ConsumerState<_CategoryPieCard> createState() => _CategoryPieCardState();
}

class _CategoryPieCardState extends ConsumerState<_CategoryPieCard> {
  /// Touched slice index; the centre readout and the slice radius follow it.
  int? _touched;

  /// Default view is the selected month; the toggle opens the all-time total.
  bool _monthly = true;

  /// Category names are looked up once per repository, not per rebuild.
  late Future<List<Category>> _categories;

  @override
  void initState() {
    super.initState();
    _categories = widget.categoryRepo.watchAll().first;
  }

  @override
  void didUpdateWidget(covariant _CategoryPieCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.categoryRepo, widget.categoryRepo)) {
      _categories = widget.categoryRepo.watchAll().first;
    }
  }

  List<Transaction> get transactions => widget.transactions;
  List<Transaction> get monthTransactions => widget.monthTransactions;
  CategoryRepository get categoryRepo => widget.categoryRepo;

  @override
  Widget build(BuildContext context) {
    final scoped = _monthly ? monthTransactions : transactions;
    final totals = StatisticsService.expenseByCategory(scoped);
    final grand = totals.fold<int>(0, (sum, t) => sum + t.cents);
    // Single shared slicing function (home donut uses the same one, capped at
    // 3 named slices there); this page keeps every category.
    final slices = StatisticsService.chartSlices(
      totals,
      maxNamed: totals.length,
    );
    final allTotals = StatisticsService.expenseByCategory(transactions);
    final allSlices = StatisticsService.chartSlices(
      allTotals,
      maxNamed: allTotals.length,
    );
    if (allSlices.isEmpty) {
      return const _SectionPanel(
        child: Padding(
          padding: EdgeInsets.all(AppSpacing.l),
          child: Center(child: Text('暂无支出数据')),
        ),
      );
    }

    return FutureBuilder<List<Category>>(
      future: _categories,
      builder: (context, snapshot) {
        final categories = snapshot.data ?? const <Category>[];
        String name(String? id) {
          for (final c in categories) {
            if (c.id == id) return c.name;
          }
          return '未分类';
        }

        final touched = (_touched != null && _touched! < slices.length)
            ? _touched!
            : null;
        return _SectionPanel(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Scope switch only: the page already renders the section title.
                Row(
                  children: [
                    const Spacer(),
                    _PieScopeToggle(
                      monthly: _monthly,
                      onChanged: (v) {
                        setState(() {
                          _monthly = v;
                          _touched = null;
                        });
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                if (slices.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 40),
                    child: Center(
                      child: Text(
                        _monthly ? '这个月还没有支出' : '还没有支出记录',
                        key: const Key('stats_pie_empty'),
                        style: _St.body,
                      ),
                    ),
                  )
                else ...[
                  _Reveal(
                    builder: (context, t) => SizedBox(
                      height: 180,
                      child: Opacity(
                        opacity: t,
                        child: Transform.scale(
                          scale: 0.96 + 0.04 * t,
                          child: Stack(
                        alignment: Alignment.center,
                        children: [
                          PieChart(
                            duration: Duration.zero,
                            PieChartData(
                              centerSpaceRadius: 42,
                              sectionsSpace: 0,
                              pieTouchData: PieTouchData(
                                enabled: true,
                                touchCallback: (event, response) {
                                  if (event is! FlTapUpEvent) return;
                                  final index = response
                                      ?.touchedSection
                                      ?.touchedSectionIndex;
                                  // Tapping beside the ring reports -1 (or
                                  // null); that clears the selection instead of
                                  // indexing outside the slice list.
                                  if (index == null ||
                                      index < 0 ||
                                      index >= slices.length) {
                                    if (_touched != null) {
                                      setState(() => _touched = null);
                                    }
                                    return;
                                  }
                                  setState(() {
                                    _touched = index == _touched ? null : index;
                                  });
                                },
                              ),
                              sections: [
                                for (final slice in slices)
                                  PieChartSectionData(
                                    value: slice.cents.toDouble(),
                                    title: '',
                                    color: AppColors.chartSliceColor(
                                      slice.colorIndex,
                                    ),
                                    radius: touched == slices.indexOf(slice)
                                        ? 68
                                        : 60,
                                  ),
                              ],
                            ),
                          ),
                          IgnorePointer(
                            child: Opacity(
                              opacity: t,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    touched == null
                                        ? (_monthly ? '本月支出' : '累计支出')
                                        : name(slices[touched].categoryId),
                                    style: _St.body,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    MoneyFormat.yuan(
                                      touched == null
                                          ? grand
                                          : slices[touched].cents,
                                    ),
                                    key: const Key('stats_pie_total'),
                                    style: const TextStyle(
                                      fontFamily: AppFont.numberFamily,
                                      fontSize: 20,
                                      height: 26 / 20,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.ink,
                                      fontFeatures: AppFont.tabularFigures,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  // Ranked ledger: name, share bar, amount, percent.
                  for (var i = 0; i < slices.length; i++)
                    _PieRankRow(
                      key: Key('stats_pie_row_$i'),
                      name: name(slices[i].categoryId),
                      amount: MoneyFormat.yuan(slices[i].cents),
                      percent: MoneyFormat.percent(slices[i].cents, grand),
                      color: AppColors.chartSliceColor(slices[i].colorIndex),
                      share: grand <= 0 ? 0 : slices[i].cents / grand,
                      selected: touched == i,
                      onTap: () =>
                          setState(() => _touched = _touched == i ? null : i),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// "This month / total" switch of the category chart.
class _PieScopeToggle extends StatelessWidget {
  const _PieScopeToggle({required this.monthly, required this.onChanged});

  final bool monthly;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 30,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.recordPill),
        border: Border.all(color: AppColors.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _half('本月', monthly, () => onChanged(true)),
          _half('总计', !monthly, () => onChanged(false)),
        ],
      ),
    );
  }

  Widget _half(String label, bool on, VoidCallback onTap) {
    return TouchedScale(
      pressedScale: 0.96,
      onTap: onTap,
      child: Container(
        height: 30,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: on ? AppColors.goldContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.recordPill),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: AppFont.sansFamily,
            fontSize: AppFont.smallLine,
            height: 16 / 12,
            fontWeight: on ? FontWeight.w500 : FontWeight.w400,
            color: on ? AppColors.goldAccent : AppColors.inkSecondary,
          ),
        ),
      ),
    );
  }
}

/// One category line: name, thin share bar, amount, percent.
class _PieRankRow extends StatelessWidget {
  const _PieRankRow({
    super.key,
    required this.name,
    required this.amount,
    required this.percent,
    required this.color,
    required this.share,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final String amount;
  final String percent;
  final Color color;
  final double share;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TouchedScale(
      pressedScale: 0.99,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppFont.sansFamily,
                      fontSize: 13,
                      height: 18 / 13,
                      fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                      color: AppColors.ink,
                    ),
                  ),
                ),
                Text(
                  amount,
                  style: const TextStyle(
                    fontFamily: AppFont.sansFamily,
                    fontSize: 13,
                    height: 18 / 13,
                    color: AppColors.ink,
                    fontFeatures: AppFont.tabularFigures,
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 44,
                  child: Text(
                    percent,
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontFamily: AppFont.sansFamily,
                      fontSize: AppFont.smallLine,
                      height: 18 / 12,
                      color: AppColors.inkSecondary,
                      fontFeatures: AppFont.tabularFigures,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: Container(
                height: 3,
                color: AppColors.hairline,
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: share.clamp(0.0, 1.0),
                  child: Container(color: color),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
