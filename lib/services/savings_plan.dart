/// T-21 / DESIGN_MAIN 11.5 (revised 2026-11-27): month-end actual savings.
///
/// The planned figure on the budget row (`savings_target_cents`) is only an
/// input to the daily allowance. What a month actually saves is the money left
/// when it ends: 保底收入 + 临时收入 - 支出, the DESIGN_MAIN 11.7 net balance.
/// The plan and the outcome are therefore allowed to differ, and the asset is
/// created from the outcome, never from the plan.
///
/// Nothing is written until the user decides: confirming stamps
/// `savingsConfirmedAt` and creates exactly one savings-category asset,
/// skipping only stamps `savingsSkippedAt` and writes zero assets. The derived
/// figures stay computed - this feature adds confirmation timestamps only.
library;

import '../data/app_database.dart';
import '../data/repositories/budget_repository.dart';
import '../data/repositories/repositories.dart';
import '../domain/models.dart';
import 'budget_engine.dart';
import 'statistics_service.dart';

/// What one month leaves over, broken down the way the settlement card explains
/// it. [netCents] is the savings figure; the other three are its working.
typedef MonthSavings = ({
  int netCents,
  int baselineIncomeCents,
  int tempIncomeCents,
  int expenseCents,
});

/// Pure rules of the month-end savings flow (unit-testable without a database).
class SavingsPlan {
  SavingsPlan._();

  /// Note written on the generated asset.
  static const String assetNote = '由当月结余确认生成';

  /// The month's confirmed flows aggregated into the 11.7 net balance.
  ///
  /// Null when the month has no live budget row: without one there is no
  /// 保底收入 and nowhere to record the decision, so no card is offered.
  static MonthSavings? monthSavings({
    required BudgetMonth? budget,
    required List<Transaction> transactions,
  }) {
    if (budget == null || budget.deletedAt != null) return null;
    final month = monthOfKey(budget.yearMonth);
    final inMonth = transactions
        .where((t) =>
            t.occurredAt.year == month.year && t.occurredAt.month == month.month)
        .toList();
    final totals = StatisticsService.totals(
      inMonth,
      baselineIncomeCents: budget.incomeCents,
    );
    return (
      netCents: totals.netCents,
      baselineIncomeCents: totals.baselineIncomeCents,
      tempIncomeCents: totals.incomeCents,
      expenseCents: totals.expenseCents,
    );
  }

  /// The settlement card shows only for a month that has ended, that leaves
  /// money over, and that the user has not already confirmed or skipped.
  static bool shouldPrompt({
    required BudgetMonth? budget,
    required int? actualSavingsCents,
    required bool monthEnded,
  }) =>
      budget != null &&
      budget.deletedAt == null &&
      monthEnded &&
      actualSavingsCents != null &&
      actualSavingsCents > 0 &&
      budget.savingsConfirmedAt == null &&
      budget.savingsSkippedAt == null;

  /// True when [month] lies before [today]'s calendar month.
  static bool hasEnded(DateTime month, DateTime today) =>
      today.year > month.year ||
      (today.year == month.year && today.month > month.month);

  /// Purchase date of the generated asset: the month's last day, 12:00.
  static DateTime lastDayNoon(DateTime month) {
    final days = BudgetEngine.daysInMonth(month.year, month.month);
    return DateTime(month.year, month.month, days, 12);
  }

  /// Name of the generated asset, e.g. "9 月存款".
  static String assetName(DateTime month) => '${month.month} 月存款';

  /// Parses the `YYYY-MM` budget key back to the month's first day.
  static DateTime monthOfKey(String yearMonth) {
    final parts = yearMonth.split('-');
    final y = parts.length == 2 ? int.tryParse(parts[0]) : null;
    final m = parts.length == 2 ? int.tryParse(parts[1]) : null;
    if (y == null || m == null) return DateTime.now();
    return DateTime(y, m, 1);
  }
}

/// Repository orchestration of the two confirmation actions.
class SavingsPlanService {
  SavingsPlanService({required this.budgetRepo, required this.assetRepo});

  final BudgetRepository budgetRepo;
  final AssetRepository assetRepo;

  /// Confirms the month's outcome and returns the savings asset.
  ///
  /// [valueCents] is the month's actual net balance, computed by the caller
  /// from the same 11.7 aggregation the card renders. Idempotent: when the
  /// month already produced an asset, that row is returned and no second asset
  /// is ever created.
  Future<Asset> confirm(BudgetMonth budget, {required int valueCents}) async {
    assert(valueCents >= 0, 'a savings asset cannot carry a negative value');
    final month = SavingsPlan.monthOfKey(budget.yearMonth);
    final lastDayNoon = SavingsPlan.lastDayNoon(month);
    final existing = await assetRepo.findPlannedSavingsAsset(lastDayNoon);
    if (existing != null) {
      if (budget.savingsConfirmedAt == null) {
        await budgetRepo.markSavingsConfirmed(budget.id);
      }
      return existing;
    }
    final asset = await assetRepo.create(
      name: SavingsPlan.assetName(month),
      category: AssetCategory.savings,
      valueCents: valueCents,
      purchasedAt: lastDayNoon,
      note: SavingsPlan.assetNote,
    );
    await budgetRepo.markSavingsConfirmed(budget.id);
    return asset;
  }

  /// Answers "这个月不存": only the timestamp is written, zero assets land.
  Future<void> skip(BudgetMonth budget) =>
      budgetRepo.markSavingsSkipped(budget.id);
}
