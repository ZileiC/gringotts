import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../data/app_database.dart';
import '../domain/models.dart';
import 'budget_engine.dart';
import 'cpd_calculator.dart';
import 'statistics_service.dart';

/// The one aggregate the model is ever allowed to see (DESIGN_AI.md section 9).
///
/// Nothing here is a transaction: no id, no merchant, no note, no photo path,
/// no draft flag. Money is yuan with two decimals; dates stop at the day.
class AiAggregate {
  const AiAggregate({required this.body, required this.fingerprint});

  /// The exact map that goes into the request body.
  final Map<String, Object?> body;

  /// Stable hash of [body]; unchanged input means the cache can be reused.
  final String fingerprint;

  /// Wire form, used by the request and by the test that asserts the field set.
  String get json => jsonEncode(body);
}

/// Builds [AiAggregate] values. This is the only constructor of the model
/// payload: later tickets (report reading, home suggestions) call it too.
abstract final class AiContext {
  /// Upper bound on the wire form (DESIGN_AI.md section 9).
  ///
  /// Raised from 2KB when per-day spending and the asset net value joined the
  /// payload: the model is asked about single days and about the balance, and
  /// neither can be answered from a monthly total.
  static const int maxBodyBytes = 4096;

  /// Named category slices before everything else folds into 其他.
  static const int maxNamedCategories = 6;

  /// Heaviest spending days listed in `spend.topDays`.
  static const int maxTopDays = 3;

  static AiAggregate forMonth({
    required DateTime month,
    required BudgetMonth? budget,
    required List<Transaction> monthTransactions,
    required List<Transaction> lastMonthTransactions,
    required List<Category> categories,
    required DateTime now,
    List<Asset> assets = const <Asset>[],
  }) {
    final daysInMonth = BudgetEngine.daysInMonth(month.year, month.month);
    final spent = _sumCents(monthTransactions, TransactionType.expense);
    final income = _sumCents(monthTransactions, TransactionType.income);

    final budgetCentsValue = budget == null
        ? null
        : BudgetEngine.budgetCents(
            incomeCents: budget.incomeCents,
            savingsTargetCents: budget.savingsTargetCents,
          );
    final snapshot = budget == null
        ? null
        : BudgetEngine.compute(
            budget: budget,
            transactions: monthTransactions,
            now: now,
          );

    final monthKey =
        '${month.year.toString().padLeft(4, '0')}-'
        '${month.month.toString().padLeft(2, '0')}';

    final byCategory = _categorySlices(monthTransactions, categories, spent);
    final topDays = _topDays(monthTransactions, month);
    final elapsedDays = _elapsedDays(month, now, daysInMonth);
    final liveAssets = assets
        .where((a) => a.deletedAt == null)
        .toList(growable: false);
    final netWorthCents = AssetPortfolio.breakdown(liveAssets).netCents;
    final overDays = _daysOverAllowance(
      monthTransactions,
      snapshot?.todayQuotaCents,
      daysInMonth,
    );

    final lastSpent = _sumCents(lastMonthTransactions, TransactionType.expense);
    final deltaPercent = lastSpent <= 0
        ? null
        : _round1((spent - lastSpent) * 100 / lastSpent);

    final body = <String, Object?>{
      'period': 'month',
      'month': monthKey,
      'budget': <String, Object?>{
        'incomeYuan': _yuan(budget?.incomeCents),
        'savingsTargetYuan': _yuan(budget?.savingsTargetCents),
        'spendableYuan': _yuan(budgetCentsValue),
        'dailyAllowanceYuan': _yuan(snapshot?.todayQuotaCents),
        'remainingYuan': _yuan(snapshot?.remainingCents),
        'daysLeft': snapshot?.remainingDays,
      },
      'spend': <String, Object?>{
        'totalYuan': _yuan(spent),
        'byCategory': byCategory,
        // A question about one day cannot be answered from a monthly total, so
        // the per-day shape travels too: the average, how many days have
        // happened, and the heaviest days by amount.
        'dailyAvgYuan': elapsedDays <= 0
            ? null
            : _yuan((spent / elapsedDays).round()),
        'daysElapsed': elapsedDays,
        'topDays': topDays,
        'daysOverAllowance': overDays,
      },
      'income': <String, Object?>{
        'guaranteeYuan': _yuan(budget?.incomeCents),
        'oneOffYuan': _yuan(income),
        'oneOffCount': _incomeCount(monthTransactions),
      },
      // What the user actually owns right now. Without this the model can only
      // see the month's flow and has to invent any answer about the balance.
      'assets': <String, Object?>{
        'netWorthYuan': _yuan(netWorthCents),
        'liveCount': liveAssets.length,
      },
      'compare': <String, Object?>{
        'vsLastMonth': <String, Object?>{'totalDeltaPercent': deltaPercent},
      },
    };

    final canonical = _canonical(body);
    final wire = jsonEncode(canonical);
    assert(
      utf8.encode(wire).length <= maxBodyBytes,
      'aggregate body exceeds the byte budget',
    );
    return AiAggregate(
      body: canonical,
      fingerprint: sha256.convert(utf8.encode(wire)).toString(),
    );
  }

  /// Builds [AiAggregate] for periodic report interpretations (T-19).
  static AiAggregate forReport({
    required AiAnalysisScope scope,
    required DateTime month,
    required BudgetMonth? budget,
    required List<Transaction> transactions,
    required List<Category> categories,
    required DateTime now,
    List<Asset> assets = const <Asset>[],
    List<BudgetMonth> allBudgets = const <BudgetMonth>[],
  }) {
    final periodName = switch (scope) {
      AiAnalysisScope.reportDay => 'reportDay',
      AiAnalysisScope.reportMonth => 'reportMonth',
      AiAnalysisScope.reportYear => 'reportYear',
      AiAnalysisScope.month => 'month',
    };

    final monthKey =
        '${month.year.toString().padLeft(4, '0')}-'
        '${month.month.toString().padLeft(2, '0')}';

    // The chart this reading sits under decides the payload: the day view is
    // the month's days, the month view the year's months, the year view the
    // years. Handing month totals to a yearly chart is how an interpretation
    // turns into invented advice.
    final scoped = _reportTransactions(scope, month, transactions);
    final series = _reportSeries(
      scope: scope,
      month: month,
      transactions: scoped,
      budget: budget,
      allBudgets: allBudgets,
    );

    final spent = series.fold<int>(0, (sum, p) => sum + p.expenseCents);
    final tempIncome = series.fold<int>(0, (sum, p) => sum + p.incomeCents);
    final baseline = series.fold<int>(
      0,
      (sum, p) => sum + p.baselineIncomeCents,
    );

    PeriodPoint? peak;
    for (final point in series) {
      if (point.expenseCents <= 0) continue;
      if (peak == null || point.expenseCents > peak.expenseCents) {
        peak = point;
      }
    }

    final budgetRows = _reportBudgets(scope, month, budget, allBudgets);
    var spendableCents = 0;
    for (final row in budgetRows) {
      spendableCents += BudgetEngine.budgetCents(
        incomeCents: row.incomeCents,
        savingsTargetCents: row.savingsTargetCents,
      );
    }

    final byCategory = _categorySlices(scoped, categories, spent);
    final liveAssets =
        assets.where((a) => a.deletedAt == null).toList(growable: false);
    final netWorthCents = AssetPortfolio.breakdown(liveAssets).netCents;

    final body = <String, Object?>{
      'period': periodName,
      'month': monthKey,
      'scope': periodName,
      'series': <Map<String, Object?>>[
        for (final point in series)
          <String, Object?>{
            'k': point.label,
            'spendYuan': _yuan(point.expenseCents),
            'incomeYuan': _yuan(point.baselineIncomeCents + point.incomeCents),
          },
      ],
      'summary': <String, Object?>{
        'buckets': series.length,
        'spendTotalYuan': _yuan(spent),
        'incomeTotalYuan': _yuan(baseline + tempIncome),
        'avgSpendYuan':
            series.isEmpty ? null : _yuan((spent / series.length).round()),
        'peakLabel': peak?.label,
        'peakYuan': _yuan(peak?.expenseCents),
      },
      'budget': <String, Object?>{
        'periodsWithBudget': budgetRows.length,
        'spendableYuan': budgetRows.isEmpty ? null : _yuan(spendableCents),
      },
      'spend': <String, Object?>{
        'totalYuan': _yuan(spent),
        'byCategory': byCategory,
      },
      'income': <String, Object?>{
        'guaranteeYuan': _yuan(baseline),
        'oneOffYuan': _yuan(tempIncome),
        'oneOffCount': _incomeCount(scoped),
      },
      'assets': <String, Object?>{
        'netWorthYuan': _yuan(netWorthCents),
        'liveCount': liveAssets.length,
      },
    };

    final canonical = _canonical(body);
    final wire = jsonEncode(canonical);
    assert(
      utf8.encode(wire).length <= maxBodyBytes,
      'aggregate body exceeds the budget',
    );
    return AiAggregate(
      body: canonical,
      fingerprint: sha256.convert(utf8.encode(wire)).toString(),
    );
  }

  /// The transactions a report scope actually covers, drafts and tombstones
  /// dropped so the reading can never describe a row the pages do not count.
  static List<Transaction> _reportTransactions(
    AiAnalysisScope scope,
    DateTime month,
    List<Transaction> transactions,
  ) {
    final live = transactions
        .where((t) => t.deletedAt == null && !t.isDraft)
        .toList(growable: false);
    switch (scope) {
      case AiAnalysisScope.reportMonth:
        return live
            .where((t) => t.occurredAt.year == month.year)
            .toList(growable: false);
      case AiAnalysisScope.reportYear:
        return live;
      case AiAnalysisScope.reportDay:
      case AiAnalysisScope.month:
        return live
            .where((t) =>
                t.occurredAt.year == month.year &&
                t.occurredAt.month == month.month)
            .toList(growable: false);
    }
  }

  /// The budget rows that apply to a report scope.
  static List<BudgetMonth> _reportBudgets(
    AiAnalysisScope scope,
    DateTime month,
    BudgetMonth? budget,
    List<BudgetMonth> allBudgets,
  ) {
    switch (scope) {
      case AiAnalysisScope.reportMonth:
        final prefix = '${month.year}-';
        return <BudgetMonth>[
          for (final row in allBudgets)
            if (row.deletedAt == null && row.yearMonth.startsWith(prefix)) row,
        ];
      case AiAnalysisScope.reportYear:
        return <BudgetMonth>[
          for (final row in allBudgets)
            if (row.deletedAt == null) row,
        ];
      case AiAnalysisScope.reportDay:
      case AiAnalysisScope.month:
        return budget == null ? const <BudgetMonth>[] : <BudgetMonth>[budget];
    }
  }

  /// One point per x tick of the chart the reading belongs to.
  static List<PeriodPoint> _reportSeries({
    required AiAnalysisScope scope,
    required DateTime month,
    required List<Transaction> transactions,
    required BudgetMonth? budget,
    required List<BudgetMonth> allBudgets,
  }) {
    switch (scope) {
      case AiAnalysisScope.reportMonth:
        final incomeByMonth = <int, int>{};
        for (final row in allBudgets) {
          if (row.deletedAt != null) continue;
          final parts = row.yearMonth.split('-');
          if (parts.length != 2) continue;
          if (int.tryParse(parts[0]) != month.year) continue;
          final m = int.tryParse(parts[1]);
          if (m == null) continue;
          incomeByMonth[m] = row.incomeCents;
        }
        return StatisticsService.monthlyTrend(
          transactions,
          year: month.year,
          baselineIncomeByMonth: incomeByMonth,
        );
      case AiAnalysisScope.reportYear:
        final incomeByYear = <int, int>{};
        for (final row in allBudgets) {
          if (row.deletedAt != null) continue;
          final y = int.tryParse(row.yearMonth.split('-').first);
          if (y == null) continue;
          incomeByYear[y] = (incomeByYear[y] ?? 0) + row.incomeCents;
        }
        return StatisticsService.yearlyTrend(
          transactions,
          baselineIncomeByYear: incomeByYear,
        );
      case AiAnalysisScope.reportDay:
      case AiAnalysisScope.month:
        return StatisticsService.monthDays(
          transactions,
          month: month,
          baselineIncomeByDayCents: StatisticsService.incomeBaselineByDay(
            budget: budget,
            month: month,
          ),
        );
    }
  }

  /// The system prompt that frames the aggregate for the model.
  static const String systemPrompt =
      '你是一个记账助手的分析模块。用户只给你聚合统计（月、预算、支出、收入、同比），'
      '你看不到任何原始流水、商户名或备注。'
      '请输出 2 到 4 条建议，每条一行结论，再用一行写「依据：」加你实际用到的数字。'
      '不要编造数据，不要复述所有数字，不要使用表情，每条不超过 60 字。';

  /// The user message: the aggregate as JSON, nothing else.
  static String userPrompt(AiAggregate aggregate) =>
      '这是本月的聚合统计：\n${aggregate.json}\n\n'
      '请按格式给出 2 到 4 条建议。每条写成：\n'
      '结论\n依据：数字\n';

  /// The user prompt for periodic report interpretation (T-19).
  static String userReportPrompt(AiAggregate aggregate, AiAnalysisScope scope) {
    final scopeLabel = switch (scope) {
      AiAnalysisScope.reportDay => '日视图（整月按日展开）',
      AiAnalysisScope.reportMonth => '月视图（年度各月对比）',
      AiAnalysisScope.reportYear => '年视图（全部年份对比）',
      AiAnalysisScope.month => '月度总览',
    };
    return '这是统计页 $scopeLabel 的图表聚合统计，series 里每一格就是图表上的一根柱子，'
        'k 是刻度，spendYuan 是支出，incomeYuan 是收入。\n${aggregate.json}\n\n'
        '请基于上述数据，输出最多三句话的精炼图表解读，说明收支现状与消费趋势。';
  }

  static List<Map<String, Object?>> _categorySlices(
    List<Transaction> transactions,
    List<Category> categories,
    int totalCents,
  ) {
    final totals = StatisticsService.expenseByCategory(transactions);
    final names = <String?, String>{for (final c in categories) c.id: c.name};
    final slices = <Map<String, Object?>>[];
    var restCents = 0;
    for (var i = 0; i < totals.length; i++) {
      final row = totals[i];
      if (i < maxNamedCategories) {
        slices.add(<String, Object?>{
          'name': names[row.categoryId] ?? '未分类',
          'yuan': _yuan(row.cents),
          'sharePercent': totalCents <= 0
              ? 0.0
              : _round1(row.cents * 100 / totalCents),
        });
      } else {
        restCents += row.cents;
      }
    }
    if (restCents > 0) {
      slices.add(<String, Object?>{
        'name': '其他',
        'yuan': _yuan(restCents),
        'sharePercent': totalCents <= 0
            ? 0.0
            : _round1(restCents * 100 / totalCents),
      });
    }
    return slices;
  }

  /// The heaviest [maxTopDays] spending days, heaviest first, as `MM-DD` + yuan.
  static List<Map<String, Object?>> _topDays(
    List<Transaction> transactions,
    DateTime month,
  ) {
    final perDay = <int, int>{};
    for (final t in transactions) {
      if (!_counts(t) || t.type != TransactionType.expense) continue;
      perDay[t.occurredAt.day] =
          (perDay[t.occurredAt.day] ?? 0) + t.amountCents;
    }
    final days = perDay.entries.toList()
      ..sort((a, b) {
        final byCents = b.value.compareTo(a.value);
        return byCents != 0 ? byCents : a.key.compareTo(b.key);
      });
    return <Map<String, Object?>>[
      for (final entry in days.take(maxTopDays))
        <String, Object?>{
          'day':
              '${month.month.toString().padLeft(2, '0')}-'
              '${entry.key.toString().padLeft(2, '0')}',
          'yuan': _yuan(entry.value),
        },
    ];
  }

  /// Days of [month] that have happened: the whole month when it is past, the
  /// current day when it is the present month, zero when it is still ahead.
  static int _elapsedDays(DateTime month, DateTime now, int daysInMonth) {
    if (month.year == now.year && month.month == now.month) {
      return now.day.clamp(1, daysInMonth);
    }
    final isPast =
        month.year < now.year ||
        (month.year == now.year && month.month < now.month);
    return isPast ? daysInMonth : 0;
  }

  static int _daysOverAllowance(
    List<Transaction> transactions,
    int? dailyAllowanceCents,
    int daysInMonth,
  ) {
    if (dailyAllowanceCents == null || dailyAllowanceCents <= 0) return 0;
    final perDay = <int, int>{};
    for (final t in transactions) {
      if (!_counts(t) || t.type != TransactionType.expense) continue;
      final key = t.occurredAt.day;
      perDay[key] = (perDay[key] ?? 0) + t.amountCents;
    }
    var over = 0;
    for (final entry in perDay.entries) {
      if (entry.key < 1 || entry.key > daysInMonth) continue;
      if (entry.value > dailyAllowanceCents) over++;
    }
    return over;
  }

  static int _incomeCount(List<Transaction> transactions) {
    var count = 0;
    for (final t in transactions) {
      if (_counts(t) && t.type == TransactionType.income) count++;
    }
    return count;
  }

  static bool _counts(Transaction t) => !t.isDraft && t.deletedAt == null;

  static int _sumCents(List<Transaction> transactions, TransactionType type) {
    var total = 0;
    for (final t in transactions) {
      if (_counts(t) && t.type == type) total += t.amountCents;
    }
    return total;
  }

  /// Yuan with two decimals; null stays null (no invented numbers).
  static double? _yuan(int? cents) =>
      cents == null ? null : _round2(cents / 100);

  static double _round2(num value) => double.parse(value.toStringAsFixed(2));

  static double _round1(num value) => double.parse(value.toStringAsFixed(1));

  /// Sorts every map key so the same data always serialises the same way.
  static Map<String, Object?> _canonical(Map<String, Object?> value) {
    final keys = value.keys.toList()..sort();
    final out = <String, Object?>{};
    for (final key in keys) {
      final child = value[key];
      if (child is Map<String, Object?>) {
        out[key] = _canonical(child);
      } else if (child is List) {
        out[key] = [
          for (final item in child)
            if (item is Map<String, Object?>) _canonical(item) else item,
        ];
      } else {
        out[key] = child;
      }
    }
    return out;
  }
}
