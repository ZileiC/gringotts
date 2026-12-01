import '../data/app_database.dart';
import '../domain/models.dart';
import 'budget_engine.dart';
import 'cpd_calculator.dart';
import 'statistics_service.dart';

/// One category slice of the month, as the evidence strip draws it.
class AiEvidenceSlice {
  const AiEvidenceSlice({
    required this.name,
    required this.cents,
    required this.share,
  });

  final String name;
  final int cents;

  /// 0..1 of the month's spending.
  final double share;
}

/// The numbers behind one month's reading (AI page, direction B).
///
/// Each conclusion on the AI page carries the chart that produced it, so the
/// analysis ships the same aggregates it was built from: spending per category,
/// spending per day, the savings target, the balance. Built alongside the
/// request rather than read again by the page: a second read could disagree
/// with the words above it.
class AiEvidence {
  const AiEvidence({
    required this.yearMonth,
    required this.daysInMonth,
    required this.dailyCents,
    required this.categories,
    required this.savingsTargetCents,
    required this.savingsSavedCents,
    required this.netWorthCents,
  });

  final String yearMonth;
  final int daysInMonth;

  /// One entry per calendar day; index 0 is day 1.
  final List<int> dailyCents;

  final List<AiEvidenceSlice> categories;
  final int? savingsTargetCents;
  final int? savingsSavedCents;
  final int? netWorthCents;

  static const AiEvidence empty = AiEvidence(
    yearMonth: '',
    daysInMonth: 0,
    dailyCents: <int>[],
    categories: <AiEvidenceSlice>[],
    savingsTargetCents: null,
    savingsSavedCents: null,
    netWorthCents: null,
  );

  int get totalSpentCents =>
      dailyCents.fold<int>(0, (sum, cents) => sum + cents);

  /// Builds the evidence for [month] from the rows the analysis already holds.
  static AiEvidence forMonth({
    required DateTime month,
    required BudgetMonth? budget,
    required List<Transaction> transactions,
    required List<Category> categories,
    required List<Asset> assets,
  }) {
    final yearMonth = BudgetEngine.monthKey(month);
    final daysInMonth = BudgetEngine.daysInMonth(month.year, month.month);

    final inMonth = transactions
        .where(
          (t) =>
              t.deletedAt == null &&
              !t.isDraft &&
              t.occurredAt.year == month.year &&
              t.occurredAt.month == month.month,
        )
        .toList(growable: false);

    final daily = List<int>.filled(daysInMonth, 0);
    for (final t in inMonth) {
      if (t.type != TransactionType.expense) continue;
      final day = t.occurredAt.day;
      if (day < 1 || day > daysInMonth) continue;
      daily[day - 1] += t.amountCents;
    }

    final total = daily.fold<int>(0, (sum, cents) => sum + cents);
    final names = <String?, String>{for (final c in categories) c.id: c.name};
    final slices = <AiEvidenceSlice>[
      for (final row in StatisticsService.expenseByCategory(inMonth))
        AiEvidenceSlice(
          name: names[row.categoryId] ?? '未分类',
          cents: row.cents,
          share: total <= 0 ? 0 : (row.cents / total).clamp(0.0, 1.0),
        ),
    ];

    final liveAssets = assets
        .where((a) => a.deletedAt == null)
        .toList(growable: false);
    final savingsSaved = liveAssets
        .where(
          (a) =>
              a.category == AssetCategory.savings &&
              a.purchasedAt.year == month.year &&
              a.purchasedAt.month == month.month,
        )
        .fold<int>(0, (sum, a) => sum + a.valueCents);

    return AiEvidence(
      yearMonth: yearMonth,
      daysInMonth: daysInMonth,
      dailyCents: daily,
      categories: slices,
      savingsTargetCents: budget?.savingsTargetCents,
      savingsSavedCents: savingsSaved,
      netWorthCents: AssetPortfolio.breakdown(liveAssets).netCents,
    );
  }
}
