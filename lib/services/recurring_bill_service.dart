import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/app_database.dart';
import '../data/repositories/recurring_bill_repository.dart';
import '../domain/models.dart';

class DetectedRecurringCandidate {
  const DetectedRecurringCandidate({
    required this.name,
    required this.amountCents,
    this.categoryId,
    required this.occurrenceCount,
    this.suggestedBillingDay,
    this.period = RecurringPeriod.monthly,
  });

  final String name;
  final int amountCents;
  final String? categoryId;
  final int occurrenceCount;
  final int? suggestedBillingDay;
  final RecurringPeriod period;
}

final recurringBillServiceProvider = Provider<RecurringBillService>((ref) {
  final repo = ref.watch(recurringBillRepositoryProvider);
  return RecurringBillService(repo);
});

/// Service for recurring bills detection, registration and reminders (T-19).
class RecurringBillService {
  RecurringBillService(this._repo);

  final RecurringBillRepository _repo;

  /// Detects candidate recurring bills from transaction history.
  ///
  /// Criteria:
  /// - Non-draft expenses with a merchant name or note
  /// - Same (name, amount) appearing in at least 2 distinct months
  /// - Idempotent: excludes anything already registered in [existingBills]
  List<DetectedRecurringCandidate> detectCandidates({
    required List<Transaction> transactions,
    required List<RecurringBill> existingBills,
  }) {
    final liveExpenses = transactions.where(
      (t) =>
          !t.isDraft &&
          t.deletedAt == null &&
          t.type == TransactionType.expense &&
          t.amountCents > 0,
    );

    // Group by normalized name + amount
    final groups = <String, List<Transaction>>{};
    for (final t in liveExpenses) {
      final rawName = (t.merchant?.trim().isNotEmpty == true)
          ? t.merchant!.trim()
          : (t.note?.trim().isNotEmpty == true)
              ? t.note!.trim()
              : '';
      if (rawName.isEmpty) continue;
      final key = '${rawName.toLowerCase()}#${t.amountCents}';
      (groups[key] ??= []).add(t);
    }

    final candidates = <DetectedRecurringCandidate>[];
    for (final entry in groups.entries) {
      final txs = entry.value;
      if (txs.length < 2) continue;

      // Check distinct months
      final distinctMonths = <String>{};
      final days = <int>[];
      for (final t in txs) {
        final ym = '${t.occurredAt.year}-${t.occurredAt.month}';
        distinctMonths.add(ym);
        days.add(t.occurredAt.day);
      }

      if (distinctMonths.length >= 2) {
        final sample = txs.first;
        final name = (sample.merchant?.trim().isNotEmpty == true)
            ? sample.merchant!.trim()
            : sample.note!.trim();
        final amountCents = sample.amountCents;

        // Idempotency: skip if already registered
        final alreadyRegistered = existingBills.any(
          (b) =>
              b.deletedAt == null &&
              b.name.trim().toLowerCase() == name.toLowerCase() &&
              b.amountCents == amountCents,
        );
        if (alreadyRegistered) continue;

        // Calculate most frequent day of month
        final dayCounts = <int, int>{};
        for (final d in days) {
          dayCounts[d] = (dayCounts[d] ?? 0) + 1;
        }
        var bestDay = days.first;
        var maxCount = 0;
        dayCounts.forEach((day, count) {
          if (count > maxCount) {
            maxCount = count;
            bestDay = day;
          }
        });

        candidates.add(
          DetectedRecurringCandidate(
            name: name,
            amountCents: amountCents,
            categoryId: sample.categoryId,
            occurrenceCount: txs.length,
            suggestedBillingDay: bestDay,
            period: RecurringPeriod.monthly,
          ),
        );
      }
    }

    return candidates;
  }

  /// One-tap registration of a detected candidate (idempotent).
  Future<RecurringBill?> registerCandidate(
    DetectedRecurringCandidate candidate,
  ) async {
    final existing = await _repo.findExisting(
      candidate.name,
      candidate.amountCents,
    );
    if (existing != null) return existing;

    return _repo.create(
      name: candidate.name,
      amountCents: candidate.amountCents,
      categoryId: candidate.categoryId,
      period: candidate.period,
      billingDay: candidate.suggestedBillingDay,
      autoDetected: true,
    );
  }

  /// Total monthly equivalent in integer cents for all active bills.
  static int monthlyTotalCents(List<RecurringBill> bills) {
    var sum = 0;
    for (final bill in bills) {
      if (!bill.isActive || bill.deletedAt != null) continue;
      switch (bill.period) {
        case RecurringPeriod.monthly:
          sum += bill.amountCents;
        case RecurringPeriod.weekly:
          sum += (bill.amountCents * 52) ~/ 12;
        case RecurringPeriod.yearly:
          sum += bill.amountCents ~/ 12;
        case RecurringPeriod.daily:
          sum += bill.amountCents * 30;
      }
    }
    return sum;
  }
}
