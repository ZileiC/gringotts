import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app.dart';
import '../../domain/models.dart';
import '../app_database.dart';

final recurringBillRepositoryProvider =
    Provider<RecurringBillRepository>((ref) {
  return RecurringBillRepository(ref.watch(databaseProvider));
});

/// Data access layer for recurring bills and subscriptions (T-19).
///
/// Idempotent creation (same name and amount does not duplicate).
/// Removals follow the tombstone pattern (deletedAt != null).
class RecurringBillRepository {
  RecurringBillRepository(this._db);

  final AppDatabase _db;

  /// Creates a recurring bill. Amount must be non-negative integer cents.
  Future<RecurringBill> create({
    required String name,
    required int amountCents,
    String? categoryId,
    RecurringPeriod period = RecurringPeriod.monthly,
    int? billingDay,
    bool autoDetected = false,
  }) {
    assert(amountCents >= 0, 'amount_cents must be a non-negative integer');
    return _db.into(_db.recurringBills).insertReturning(
          RecurringBillsCompanion.insert(
            name: name,
            amountCents: amountCents,
            categoryId: Value(categoryId),
            period: Value(period),
            billingDay: Value(billingDay),
            autoDetected: Value(autoDetected),
          ),
        );
  }

  /// Checks if an active (non-tombstoned) bill with matching name and amount exists (idempotency).
  Future<RecurringBill?> findExisting(String name, int amountCents) {
    return (_db.select(_db.recurringBills)
          ..where((b) =>
              b.deletedAt.isNull() &
              b.name.equals(name) &
              b.amountCents.equals(amountCents)))
        .getSingleOrNull();
  }

  /// Updates an existing bill's fields.
  Future<int> updateBill({
    required String id,
    required String name,
    required int amountCents,
    String? categoryId,
    RecurringPeriod period = RecurringPeriod.monthly,
    int? billingDay,
    bool? isActive,
  }) {
    final now = DateTime.now().toUtc();
    return (_db.update(_db.recurringBills)..where((b) => b.id.equals(id))).write(
      RecurringBillsCompanion(
        name: Value(name),
        amountCents: Value(amountCents),
        categoryId: Value(categoryId),
        period: Value(period),
        billingDay: Value(billingDay),
        isActive: isActive != null ? Value(isActive) : const Value.absent(),
        updatedAt: Value(now),
      ),
    );
  }

  /// Toggles a bill's active status.
  Future<int> toggleActive(String id, bool active) {
    return (_db.update(_db.recurringBills)..where((b) => b.id.equals(id))).write(
      RecurringBillsCompanion(
        isActive: Value(active),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  /// Soft-deletes a bill (tombstone pattern).
  Future<int> softDelete(String id) {
    final now = DateTime.now().toUtc();
    return (_db.update(_db.recurringBills)..where((b) => b.id.equals(id))).write(
      RecurringBillsCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
      ),
    );
  }

  /// Live stream of all non-deleted recurring bills, newest first.
  Stream<List<RecurringBill>> watchAll() {
    return (_db.select(_db.recurringBills)
          ..where((b) => b.deletedAt.isNull())
          ..orderBy([(b) => OrderingTerm.desc(b.createdAt)]))
        .watch();
  }

  /// One-shot fetch of all non-deleted recurring bills.
  Future<List<RecurringBill>> getAll() {
    return (_db.select(_db.recurringBills)
          ..where((b) => b.deletedAt.isNull())
          ..orderBy([(b) => OrderingTerm.desc(b.createdAt)]))
        .get();
  }
}
