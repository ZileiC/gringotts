import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app.dart';
import '../data/app_database.dart';
import '../data/repositories/budget_repository.dart';
import '../domain/models.dart';
import '../services/budget_engine.dart';
import '../services/savings_plan.dart';
import '../services/statistics_service.dart';
import '../ui/ledger_pill.dart';
import '../ui/ledger_row.dart';
import '../ui/money_format.dart';
import '../ui/month_popover.dart';
import '../services/ai_analysis.dart';
import '../services/ai_providers.dart';
import '../ui/motion.dart';
import '../ui/tokens.dart';
import 'ai_suggestion_page.dart';
import 'ledger_page.dart';

/// Home = analysis page (UI rework P0, the "ledger" layout).
///
/// One of the four peer tabs hosted by [HomeShell]. The page answers "how much
/// can I still spend today" from the month budget and the confirmed records,
/// then reads the month top to bottom: hero allowance, month progress with a
/// day ruler, today's composition, and the AI teaser.
///
/// The redesign drops every card in favour of hairline groups on the page
/// itself: no container edges, a 24dp gutter, serif section headings and the
/// Playfair number for the one brand moment. The month picker is a 280dp
/// popover anchored under the month button; switching months crossfades the
/// content (260ms, skipped when animations are disabled).
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key, this.onRecord, this.onOpenAi});

  /// Pushes the speed-entry page (the analysis page's child). Owned by
  /// HomeShell so the shell can pin the analysis tab before the push; the pill
  /// still renders when the page is mounted stand-alone in a test.
  final VoidCallback? onRecord;

  /// Switches the shell to the AI tab. Null when mounted stand-alone.
  final VoidCallback? onOpenAi;

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage>
    with SingleTickerProviderStateMixin {
  final ScrollController _scroll = ScrollController();

  /// Fades the content in after a month switch.
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: AppMotion.monthFade,
    value: 1,
  );

  bool _monthOpen = false;

  /// True once the content has scrolled past the top bar's own height; keeps
  /// the hairline under the bar invisible while the page sits at the top.
  bool _scrolled = false;

  DateTime get _month {
    final month = ref.watch(selectedMonthProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureAi());
    return month;
  }

  /// Last (month, configured) pair the analysis was loaded for.
  String? _aiKey;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureAi());
  }

  /// The analysis slot reads the same cache as the AI page, so the analysis
  /// page has to start the first load itself instead of waiting for that tab.
  void _ensureAi() {
    if (!mounted) return;
    final month = ref.read(selectedMonthProvider);
    final configured = ref.read(aiConfigProvider).value?.configured ?? false;
    final key = '${month.year}-${month.month}-$configured';
    if (_aiKey == key) return;
    _aiKey = key;
    if (configured) {
      unawaited(ref.read(aiMonthlyAnalysisProvider.notifier).load());
    }
  }

  void _onScroll() {
    final next = _scroll.offset > 6;
    if (next != _scrolled) setState(() => _scrolled = next);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _fade.dispose();
    super.dispose();
  }

  Future<void> _openBudgetSheet(BudgetMonth? current) async {
    final now = DateTime.now();
    final isCurrentMonth = _month.year == now.year && _month.month == now.month;
    if (!isCurrentMonth) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('历史月份只读，仅可查看'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _BudgetSheet(month: _month, current: current),
    );
  }

  void _pickMonth(DateTime month) {
    ref.read(selectedMonthProvider.notifier).select(month);
    setState(() => _monthOpen = false);
  }

  void _openDetail() {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const LedgerPage()));
  }

  /// Confirms the month's outcome: one savings asset valued at the month's
  /// actual net balance, then the budget row stops prompting (the block
  /// disappears with the refreshed stream).
  Future<void> _confirmSavings(BudgetMonth budget, int valueCents) async {
    final service = SavingsPlanService(
      budgetRepo: ref.read(budgetRepositoryProvider),
      assetRepo: ref.read(assetRepositoryProvider),
    );
    final asset = await service.confirm(budget, valueCents: valueCents);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已生成资产 ${MoneyFormat.yuan(asset.valueCents)}'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// 这个月不存: only the timestamp is written.
  Future<void> _skipSavings(BudgetMonth budget) =>
      ref.read(budgetRepositoryProvider).markSavingsSkipped(budget.id);

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final month = ref.watch(selectedMonthProvider);
    final isCurrentMonth = month.year == now.year && month.month == now.month;
    final days = BudgetEngine.daysInMonth(month.year, month.month);
    // Current month: live figures as of now. History: a read-only month-end
    // summary (the last day stands in for now, so the month is complete).
    final asOf = isCurrentMonth ? now : DateTime(month.year, month.month, days);
    final monthKey = BudgetEngine.monthKey(month);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    ref.listen<DateTime>(selectedMonthProvider, (previous, next) {
      if (previous == null) return;
      if (previous.year == next.year && previous.month == next.month) return;
      if (reduceMotion) return;
      _fade.forward(from: 0);
    });

    final budgetRepo = ref.watch(budgetRepositoryProvider);
    final txRepo = ref.watch(transactionRepositoryProvider);

    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                _TopBar(
                  month: month,
                  open: _monthOpen,
                  scrolled: _scrolled,
                  onMonth: () => setState(() => _monthOpen = !_monthOpen),
                  onRecord: widget.onRecord,
                  onBudget: () => _openBudgetSheet(null),
                ),
                Expanded(
                  child: StreamBuilder<List<Transaction>>(
                    stream: txRepo.watchAll(),
                    builder: (context, txSnapshot) {
                      final transactions =
                          txSnapshot.data ?? const <Transaction>[];
                      return StreamBuilder<BudgetMonth?>(
                        stream: budgetRepo.watchByMonth(monthKey),
                        builder: (context, budgetSnapshot) {
                          final budget = budgetSnapshot.data;
                          final snapshot = BudgetEngine.compute(
                            budget: budget,
                            transactions: transactions,
                            now: asOf,
                            isCurrentMonth: isCurrentMonth,
                          );
                          final savings = SavingsPlan.monthSavings(
                            budget: budget,
                            transactions: transactions,
                          );
                          final hasBudget =
                              budget != null && budget.deletedAt == null;
                          return FadeTransition(
                            opacity: _fade,
                            child: _AnalysisBody(
                              controller: _scroll,
                              month: month,
                              today: now,
                              isCurrentMonth: isCurrentMonth,
                              hasBudget: hasBudget,
                              budget: budget,
                              snapshot: snapshot,
                              transactions: transactions,
                              savings: savings,
                              savingsPrompt: SavingsPlan.shouldPrompt(
                                budget: budget,
                                actualSavingsCents: savings?.netCents,
                                monthEnded: SavingsPlan.hasEnded(month, now),
                              ),
                              onSetBudget: () => _openBudgetSheet(budget),
                              onSavingsConfirm: savings == null
                                  ? null
                                  : () => _confirmSavings(
                                      budget!,
                                      savings.netCents,
                                    ),
                              onSavingsSkip: budget == null
                                  ? null
                                  : () => _skipSavings(budget),
                              onOpenAi: widget.onOpenAi,
                              onOpenDetail: _openDetail,
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
            if (_monthOpen) ...[
              Positioned.fill(
                child: GestureDetector(
                  key: const Key('home_month_scrim'),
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
                    selected: month,
                    today: now,
                    onPick: _pickMonth,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Fixed 56dp top bar: month button on the left, 记一笔 pill + budget entry on
/// the right. The hairline under the bar only appears once content scrolls.
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.month,
    required this.open,
    required this.scrolled,
    required this.onMonth,
    required this.onRecord,
    required this.onBudget,
  });

  final DateTime month;
  final bool open;
  final bool scrolled;
  final VoidCallback onMonth;
  final VoidCallback? onRecord;
  final VoidCallback onBudget;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedContainer(
      key: const Key('home_top_bar'),
      height: AppSpacing.analysisTopBar,
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.analysisPadH),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: scrolled ? AppColors.hairline : Colors.transparent,
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: [
          TouchedScale(
            onTap: onMonth,
            pressedScale: 0.97,
            pressDuration: AppMotion.pressFast,
            child: SizedBox(
              key: const Key('home_month_button'),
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
                  const SizedBox(width: 7),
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
          LedgerPill(
            pillKey: const Key('home_record_key'),
            label: '记一笔',
            onTap: onRecord,
          ),
          const SizedBox(width: AppSpacing.s),
          TouchedScale(
            onTap: onBudget,
            pressedScale: 0.94,
            pressDuration: AppMotion.pressFast,
            child: const SizedBox(
              key: Key('home_budget_entry'),
              width: AppSpacing.analysisIconHit,
              height: AppSpacing.analysisIconHit,
              child: Icon(Icons.tune, size: 20, color: AppColors.inkSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

/// 记一笔: a hairline pill with a gold plus. The record entry belongs to the
/// analysis page only (DESIGN_MAIN section 8.2), so no other tab renders it.

/// The scrollable page body. All data arrives from the page; nothing here
/// watches the database except the category names for today's legend.
class _AnalysisBody extends StatelessWidget {
  const _AnalysisBody({
    required this.controller,
    required this.month,
    required this.today,
    required this.isCurrentMonth,
    required this.hasBudget,
    required this.budget,
    required this.snapshot,
    required this.transactions,
    required this.savings,
    required this.savingsPrompt,
    required this.onSetBudget,
    required this.onSavingsConfirm,
    required this.onSavingsSkip,
    required this.onOpenAi,
    required this.onOpenDetail,
  });

  final ScrollController controller;
  final DateTime month;
  final DateTime today;
  final bool isCurrentMonth;
  final bool hasBudget;
  final BudgetMonth? budget;
  final BudgetSnapshot snapshot;
  final List<Transaction> transactions;
  final MonthSavings? savings;
  final bool savingsPrompt;
  final VoidCallback onSetBudget;
  final VoidCallback? onSavingsConfirm;
  final VoidCallback? onSavingsSkip;
  final VoidCallback? onOpenAi;
  final VoidCallback onOpenDetail;

  @override
  Widget build(BuildContext context) {
    return ListView(
      controller: controller,
      physics: const InertialScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.analysisPadH,
        AppSpacing.analysisTop,
        AppSpacing.analysisPadH,
        AppSpacing.analysisTail,
      ),
      children: [
        if (!hasBudget)
          _SetupBlock(onSetBudget: onSetBudget)
        else if (isCurrentMonth)
          _HeroLive(snapshot: snapshot)
        else
          _HeroHistory(month: month, budget: budget!, snapshot: snapshot),
        if (hasBudget) ...[
          const SizedBox(height: AppSpacing.analysisSectionGap),
          _ProgressBlock(
            snapshot: snapshot,
            isCurrentMonth: isCurrentMonth,
            dayOfMonth: isCurrentMonth ? today.day : snapshot.daysInMonth,
          ),
          if (savingsPrompt && savings != null) ...[
            const SizedBox(height: AppSpacing.analysisAiGap),
            _SavingsBlock(
              month: month,
              savings: savings!,
              onConfirm: onSavingsConfirm,
              onSkip: onSavingsSkip,
            ),
          ],
        ],
        if (isCurrentMonth) ...[
          const SizedBox(height: AppSpacing.analysisSectionGap),
          _TodayBlock(transactions: transactions, today: today),
        ],
        const SizedBox(height: AppSpacing.analysisAiGap),
        _AiBlock(
          month: month,
          isCurrentMonth: isCurrentMonth,
          onOpenAi: onOpenAi,
        ),
        if (hasBudget && !isCurrentMonth)
          _HistoryFoot(month: month, onDetail: onOpenDetail),
      ],
    );
  }
}

/// Empty state: the month has no budget row yet.
class _SetupBlock extends StatelessWidget {
  const _SetupBlock({required this.onSetBudget});

  final VoidCallback onSetBudget;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('先设置本月预算', style: _Text.sectionTitle),
        const SizedBox(height: 6),
        Text('填入本月收入与计划存款，主页会算出每天还能花多少', style: _Text.body),
        const SizedBox(height: AppSpacing.m),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const Key('home_set_budget'),
            onPressed: onSetBudget,
            child: const Text('设置预算'),
          ),
        ),
      ],
    );
  }
}

/// Live hero: today's remaining allowance, counted up, on the page itself.
class _HeroLive extends StatelessWidget {
  const _HeroLive({required this.snapshot});

  final BudgetSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final today = snapshot.todayRemainingCents ?? 0;
    final over = today < 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(over ? '今天已超' : '今天还能花', style: _Text.eyebrow),
        const SizedBox(height: 6),
        if (over)
          _heroNumber(today.abs(), over: true)
        else
          CountUpNumber(
            valueCents: today,
            builder: (context, shown) => _heroNumber(shown),
          ),
        const SizedBox(height: AppSpacing.analysisLedgerGap),
        const Divider(height: 1, thickness: 1, color: AppColors.hairline),
        const SizedBox(height: AppSpacing.analysisLedgerPadTop),
        LedgerRow(
          items: [
            (
              label: '今日已花',
              value: MoneyFormat.yuan(snapshot.todaySpentCents),
              danger: false,
            ),
            (
              label: '基准/天',
              value: MoneyFormat.yuan(snapshot.fixedDailyCents ?? 0),
              danger: false,
            ),
            (
              label: '剩余',
              value: MoneyFormat.signed(snapshot.remainingCents ?? 0),
              danger: (snapshot.remainingCents ?? 0) < 0,
            ),
            (label: '还剩', value: '${snapshot.remainingDays} 天', danger: false),
          ],
        ),
      ],
    );
  }
}

/// History hero: the month has no "today", so the page leads with the month's
/// baseline day allowance and the four figures that produced it.
class _HeroHistory extends StatelessWidget {
  const _HeroHistory({
    required this.month,
    required this.budget,
    required this.snapshot,
  });

  final DateTime month;
  final BudgetMonth budget;
  final BudgetSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${month.month} 月基准日额度', style: _Text.eyebrow),
        const SizedBox(height: 6),
        _heroNumber(snapshot.fixedDailyCents ?? 0),
        const SizedBox(height: AppSpacing.analysisLedgerGap),
        const Divider(height: 1, thickness: 1, color: AppColors.hairline),
        const SizedBox(height: AppSpacing.analysisLedgerPadTop),
        LedgerRow(
          items: [
            (
              label: '保底收入',
              value: MoneyFormat.yuan(budget.incomeCents),
              danger: false,
            ),
            (
              label: '临时收入',
              value: MoneyFormat.yuan(snapshot.tempIncomeCents),
              danger: false,
            ),
            (
              label: '计划存款',
              value: MoneyFormat.yuan(budget.savingsTargetCents),
              danger: false,
            ),
            (
              label: '结余',
              value: MoneyFormat.signed(snapshot.remainingCents ?? 0),
              danger: (snapshot.remainingCents ?? 0) < 0,
            ),
          ],
        ),
      ],
    );
  }
}

/// The Playfair brand number: gold gradient when in credit, flat red when the
/// day is already over budget.
Widget _heroNumber(int cents, {bool over = false}) {
  final text = Text(
    MoneyFormat.yuan(cents),
    maxLines: 1,
    softWrap: false,
    style: TextStyle(
      fontFamily: AppFont.numberFamily,
      fontSize: AppFont.heroNumber,
      height: AppFont.heroLine / AppFont.heroNumber,
      fontWeight: FontWeight.w600,
      color: over ? AppColors.semanticExpense : AppColors.goldAccent,
      fontFeatures: AppFont.tabularFigures,
    ),
  );
  return FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: over
        ? text
        : ShaderMask(
            shaderCallback: (bounds) =>
                AppGradient.goldText.createShader(bounds),
            child: text,
          ),
  );
}

/// Month spend against the budget, the day ruler, and the month's balance.
class _ProgressBlock extends StatelessWidget {
  const _ProgressBlock({
    required this.snapshot,
    required this.isCurrentMonth,
    required this.dayOfMonth,
  });

  final BudgetSnapshot snapshot;
  final bool isCurrentMonth;
  final int dayOfMonth;

  @override
  Widget build(BuildContext context) {
    final budget = snapshot.budgetCents ?? 0;
    final spent = snapshot.spentCents;
    final remaining = snapshot.remainingCents ?? 0;
    final impossible = budget <= 0;
    final over = spent > budget && budget > 0;
    final overBudget = remaining < 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('本月已花', style: _Text.smallLine),
            const Spacer(),
            Text(
              '已用 ${MoneyFormat.percent(spent, budget)}',
              style: _Text.smallLine.copyWith(
                color: over
                    ? AppColors.semanticExpense
                    : AppColors.inkSecondary,
                fontFeatures: AppFont.tabularFigures,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              MoneyFormat.yuan(spent),
              style: const TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: AppFont.bigNumber,
                height: AppFont.bigNumberLine / AppFont.bigNumber,
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
                fontFeatures: AppFont.tabularFigures,
              ),
            ),
            const Spacer(),
            Text('预算 ${MoneyFormat.yuan(budget)}', style: _Text.smallLine),
          ],
        ),
        const SizedBox(height: 14),
        _MonthRuler(
          daysInMonth: snapshot.daysInMonth,
          dayOfMonth: dayOfMonth,
          allPassed: !isCurrentMonth,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text(
              overBudget
                  ? '超出 ${MoneyFormat.yuan(-remaining)}'
                  : '还剩 ${MoneyFormat.yuan(remaining)}',
              style: _Text.foot.copyWith(
                color: overBudget
                    ? AppColors.semanticExpense
                    : AppColors.inkSecondary,
                fontFeatures: AppFont.tabularFigures,
              ),
            ),
            const Spacer(),
            Text(
              isCurrentMonth ? '${snapshot.remainingDays} 天' : '已结束',
              style: _Text.foot.copyWith(fontFeatures: AppFont.tabularFigures),
            ),
          ],
        ),
        if (impossible) ...[
          const SizedBox(height: AppSpacing.s),
          Text(
            '本月预算已不可行：计划存款不低于收入',
            style: _Text.basis.copyWith(color: AppColors.semanticExpense),
          ),
        ],
      ],
    );
  }
}

/// One tick per day of the month: passed days sit at half gold, today is the
/// tallest gold tick, future days fade into the overlay grey.
class _MonthRuler extends StatelessWidget {
  const _MonthRuler({
    required this.daysInMonth,
    required this.dayOfMonth,
    required this.allPassed,
  });

  final int daysInMonth;
  final int dayOfMonth;
  final bool allPassed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: AppSpacing.analysisRulerHeight,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var day = 1; day <= daysInMonth; day++)
            Container(
              width: day == dayOfMonth && !allPassed ? 2 : 1,
              height: day == dayOfMonth && !allPassed
                  ? AppSpacing.analysisRulerHeight
                  : (allPassed || day < dayOfMonth ? 9 : 7),
              decoration: BoxDecoration(
                color: day == dayOfMonth && !allPassed
                    ? AppColors.goldAccent
                    : (allPassed || day < dayOfMonth
                          ? AppColors.goldAccent.withValues(alpha: 0.5)
                          : AppColors.overlay),
                borderRadius: BorderRadius.circular(1),
              ),
            ),
        ],
      ),
    );
  }
}

/// Today's expense composition: one stacked hairline bar plus its legend.
class _TodayBlock extends ConsumerWidget {
  const _TodayBlock({required this.transactions, required this.today});

  final List<Transaction> transactions;
  final DateTime today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final todayExpenses = transactions.where((t) {
      if (t.isDraft || t.deletedAt != null) return false;
      if (t.type != TransactionType.expense) return false;
      final at = t.occurredAt;
      return at.year == today.year &&
          at.month == today.month &&
          at.day == today.day;
    }).toList();

    // Same slicing function and palette index as the statistics pie
    // (DESIGN_MAIN section 3.5).
    final totals = StatisticsService.expenseByCategory(todayExpenses);
    final slices = StatisticsService.chartSlices(totals, maxNamed: 3);
    final categoryRepo = ref.watch(categoryRepositoryProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('今日支出', style: _Text.sectionTitle),
            const Spacer(),
            Text(
              '${todayExpenses.length} 笔',
              style: _Text.smallLine.copyWith(
                fontFeatures: AppFont.tabularFigures,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (slices.isEmpty)
          Text('今天还没有支出', style: _Text.body)
        else ...[
          _StackedBar(slices: slices),
          const SizedBox(height: 12),
          StreamBuilder<List<Category>>(
            stream: categoryRepo.watchAll(),
            builder: (context, catSnapshot) {
              final categories = catSnapshot.data ?? const <Category>[];
              String nameOf(CategorySlice slice) {
                if (slice.isOther) return '其他';
                for (final c in categories) {
                  if (c.id == slice.categoryId) return c.name;
                }
                return '未分类';
              }

              return Row(
                children: [
                  for (var i = 0; i < slices.length; i++) ...[
                    if (i > 0) const SizedBox(width: AppSpacing.s),
                    Flexible(
                      child: _LegendItem(
                        name: nameOf(slices[i]),
                        cents: slices[i].cents,
                        color: AppColors.analysisStackColor(i),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

/// Hairline stacked bar: slice widths follow amounts, 2dp canvas gaps keep the
/// bands readable without borders.
class _StackedBar extends StatelessWidget {
  const _StackedBar({required this.slices});

  final List<CategorySlice> slices;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.stack),
      child: SizedBox(
        height: AppSpacing.analysisStackHeight,
        child: Row(
          children: [
            for (var i = 0; i < slices.length; i++)
              Expanded(
                flex: slices[i].cents <= 0 ? 1 : slices[i].cents,
                child: Container(
                  decoration: BoxDecoration(
                    color: AppColors.analysisStackColor(i),
                    border: i == slices.length - 1
                        ? null
                        : const Border(
                            right: BorderSide(
                              color: AppColors.canvas,
                              width: 2,
                            ),
                          ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Colour dot + category + amount, one per slice.
class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.name,
    required this.cents,
    required this.color,
  });

  final String name;
  final int cents;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _Text.smallLine,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          MoneyFormat.yuan(cents),
          maxLines: 1,
          style: _Text.smallLine.copyWith(
            color: AppColors.ink,
            fontWeight: FontWeight.w500,
            fontFeatures: AppFont.tabularFigures,
          ),
        ),
      ],
    );
  }
}

/// AI slot. Reads the very same monthly analysis the AI page shows (one cache,
/// two surfaces): the top two conclusions, each opening its own detail page,
/// plus the count of what did not fit.
class _AiBlock extends ConsumerWidget {
  const _AiBlock({
    required this.month,
    required this.isCurrentMonth,
    required this.onOpenAi,
  });

  final DateTime month;
  final bool isCurrentMonth;
  final VoidCallback? onOpenAi;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final analysis = ref.watch(aiMonthlyAnalysisProvider);
    final configured = ref.watch(aiConfigProvider).value?.configured ?? false;
    final shown = analysis.suggestions.take(2).toList();
    final rest = analysis.suggestions.length - shown.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('AI 建议', style: _Text.sectionTitle),
            const Spacer(),
            if (analysis.generatedAt != null)
              Text(
                '${analysis.generatedAt!.hour.toString().padLeft(2, '0')}:'
                '${analysis.generatedAt!.minute.toString().padLeft(2, '0')}',
                key: const Key('home_ai_time'),
                style: _Text.smallLine,
              )
            else
              Text(
                isCurrentMonth ? '本月' : '${month.month} 月',
                style: _Text.smallLine,
              ),
          ],
        ),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.only(top: 4),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.hairline)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!configured)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    '接上 AI 才能给建议',
                    key: const Key('home_ai_unconfigured'),
                    style: _Text.body,
                  ),
                )
              else if (!isCurrentMonth)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    '${month.month} 月没有生成过分析。分析只对当下生成的月份保存。',
                    key: const Key('home_ai_history'),
                    style: _Text.body,
                  ),
                )
              else if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    analysis.notice ?? '这个月还没有分析，去 AI 页生成一次。',
                    key: const Key('home_ai_empty'),
                    style: _Text.body,
                  ),
                )
              else
                for (var i = 0; i < shown.length; i++)
                  GestureDetector(
                    key: Key('home_ai_suggestion_$i'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => AiSuggestionPage(
                          suggestion: shown[i],
                          generatedAt: analysis.generatedAt,
                          index: i,
                          total: analysis.suggestions.length,
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            shown[i].text,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: AppFont.sansFamily,
                              fontSize: 15,
                              height: 22 / 15,
                              fontWeight: FontWeight.w500,
                              color: AppColors.ink,
                            ),
                          ),
                          if (shown[i].basis != null) ...[
                            const SizedBox(height: 3),
                            Text(
                              '依据：${shown[i].basis}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: _Text.smallLine,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              if (onOpenAi != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (rest > 0)
                      Text(
                        '还有 $rest 条',
                        key: const Key('home_ai_rest'),
                        style: _Text.smallLine,
                      ),
                    const Spacer(),
                    TouchedScale(
                      onTap: onOpenAi,
                      pressedScale: 0.96,
                      pressDuration: AppMotion.pressFast,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          '去 AI 页 ›',
                          key: Key('home_ai_link'),
                          style: TextStyle(
                            fontFamily: AppFont.sansFamily,
                            fontSize: 13,
                            height: 18 / 13,
                            fontWeight: FontWeight.w500,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// A finished month ends with a way out: the month is over, the detail list is
/// where the records live.
class _HistoryFoot extends StatelessWidget {
  const _HistoryFoot({required this.month, required this.onDetail});

  final DateTime month;
  final VoidCallback onDetail;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.analysisAiGap),
      padding: const EdgeInsets.only(top: 16),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.hairline)),
      ),
      child: Row(
        children: [
          Text('${month.month} 月已结束', style: _Text.foot),
          const Spacer(),
          TouchedScale(
            onTap: onDetail,
            pressedScale: 0.96,
            pressDuration: AppMotion.pressFast,
            child: const Padding(
              padding: EdgeInsets.fromLTRB(8, 8, 0, 8),
              child: Text(
                '去明细',
                key: Key('home_history_detail'),
                style: TextStyle(
                  fontFamily: AppFont.sansFamily,
                  fontSize: 13,
                  height: 19 / 13,
                  fontWeight: FontWeight.w500,
                  color: AppColors.inkSecondary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Month-end settlement (T-25): the amount is the month's actual net balance,
/// never the planned savings target. Two decisions only.
class _SavingsBlock extends StatelessWidget {
  const _SavingsBlock({
    required this.month,
    required this.savings,
    required this.onConfirm,
    required this.onSkip,
  });

  final DateTime month;
  final MonthSavings savings;
  final VoidCallback? onConfirm;
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('home_savings_card'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('本月实际存款', style: _Text.sectionTitle),
            const Spacer(),
            Text('${month.month} 月', style: _Text.smallLine),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          MoneyFormat.yuan(savings.netCents),
          style: const TextStyle(
            fontFamily: AppFont.sansFamily,
            fontSize: AppFont.bigNumber,
            height: AppFont.bigNumberLine / AppFont.bigNumber,
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
            fontFeatures: AppFont.tabularFigures,
          ),
        ),
        const SizedBox(height: 4),
        Text('按结余存成资产「${SavingsPlan.assetName(month)}」', style: _Text.body),
        const SizedBox(height: 4),
        Text(
          '保底 ${MoneyFormat.yuan(savings.baselineIncomeCents)} · '
          '临时 ${MoneyFormat.yuan(savings.tempIncomeCents)} · '
          '支出 ${MoneyFormat.yuan(savings.expenseCents)}',
          key: const Key('home_savings_breakdown'),
          style: _Text.basis,
        ),
        const SizedBox(height: AppSpacing.m),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                key: const Key('savings_confirm'),
                onPressed: onConfirm,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  foregroundColor: AppColors.goldAccent,
                  side: const BorderSide(color: AppColors.goldLine),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.recordPill),
                  ),
                  textStyle: const TextStyle(
                    fontFamily: AppFont.sansFamily,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                child: const Text('存进资产'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextButton(
                key: const Key('savings_skip'),
                onPressed: onSkip,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  foregroundColor: AppColors.inkSecondary,
                  textStyle: const TextStyle(
                    fontFamily: AppFont.sansFamily,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                child: const Text('这个月不存'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Shared text styles for this page. Values come from tokens; keeping them in
/// one place stops the ledger from drifting line by line.
abstract final class _Text {
  static const TextStyle eyebrow = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: AppFont.eyebrow,
    height: 16 / 12,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.2,
    color: AppColors.inkSecondary,
  );

  static const TextStyle smallLine = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: AppFont.smallLine,
    height: 16 / 12,
    color: AppColors.inkSecondary,
  );

  static const TextStyle foot = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: 13,
    height: 19 / 13,
    color: AppColors.inkSecondary,
  );

  static const TextStyle body = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: AppFont.aiBody,
    height: AppFont.aiBodyLine / AppFont.aiBody,
    color: AppColors.inkSecondary,
  );

  static const TextStyle basis = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: AppFont.basis,
    height: AppFont.basisLine / AppFont.basis,
    color: AppColors.inkSecondary,
  );

  static const TextStyle sectionTitle = TextStyle(
    fontFamily: AppFont.serifFamily,
    fontSize: AppFont.sectionTitle,
    height: AppFont.sectionTitleLine / AppFont.sectionTitle,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.2,
    color: AppColors.ink,
  );
}

/// Monthly budget entry sheet: income + planned savings, with "reuse last month".
class _BudgetSheet extends ConsumerStatefulWidget {
  const _BudgetSheet({required this.month, required this.current});

  final DateTime month;
  final BudgetMonth? current;

  @override
  ConsumerState<_BudgetSheet> createState() => _BudgetSheetState();
}

class _BudgetSheetState extends ConsumerState<_BudgetSheet> {
  late final TextEditingController _income;
  late final TextEditingController _savings;
  BudgetMonth? _previous;
  bool _loadingPrevious = true;

  BudgetRepository get _repo => ref.read(budgetRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _income = TextEditingController(
      text: _yuanText(widget.current?.incomeCents),
    );
    _savings = TextEditingController(
      text: _yuanText(widget.current?.savingsTargetCents),
    );
    _loadPrevious();
  }

  static String _yuanText(int? cents) => cents == null
      ? ''
      : (cents / 100).toStringAsFixed(cents % 100 == 0 ? 0 : 2);

  Future<void> _loadPrevious() async {
    final prev = DateTime(widget.month.year, widget.month.month - 1, 1);
    final row = await _repo.getByMonth(BudgetEngine.monthKey(prev));
    if (mounted) {
      setState(() {
        _previous = row;
        _loadingPrevious = false;
      });
    }
  }

  void _reusePrevious() {
    final row = _previous;
    if (row == null) return;
    setState(() {
      _income.text = _yuanText(row.incomeCents);
      _savings.text = _yuanText(row.savingsTargetCents);
    });
  }

  Future<void> _save() async {
    final incomeYuan = double.tryParse(_income.text.trim());
    final savingsYuan = double.tryParse(_savings.text.trim());
    if (incomeYuan == null || savingsYuan == null) return;
    await _repo.upsert(
      yearMonth: BudgetEngine.monthKey(widget.month),
      incomeCents: (incomeYuan * 100).round(),
      savingsTargetCents: (savingsYuan * 100).round(),
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _income.dispose();
    _savings.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: AppSpacing.l,
        right: AppSpacing.l,
        top: AppSpacing.l,
        bottom: MediaQuery.of(context).viewInsets.bottom + AppSpacing.l,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${widget.month.year} 年 ${widget.month.month} 月预算',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: AppSpacing.m),
          TextField(
            key: const Key('budget_income'),
            controller: _income,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: '本月收入（元）'),
          ),
          const SizedBox(height: AppSpacing.m),
          TextField(
            key: const Key('budget_savings'),
            controller: _savings,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: '计划存款（元）'),
          ),
          const SizedBox(height: AppSpacing.m),
          Row(
            children: [
              TextButton(
                key: const Key('budget_reuse_previous'),
                onPressed: (!_loadingPrevious && _previous != null)
                    ? _reusePrevious
                    : null,
                child: const Text('沿用上月数值'),
              ),
              const Spacer(),
              FilledButton(
                key: const Key('budget_save'),
                onPressed: _save,
                child: const Text('保存'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
