import 'package:drift/drift.dart';

import '../app_database.dart';
import '../../domain/models.dart';

/// Data access for the analysis cache (DESIGN_AI.md section 8 / 11).
///
/// One live row per (`year_month`, `scope`): a refresh overwrites the body and
/// the fingerprint in place instead of piling up history. Reads never touch a
/// tombstoned row, and nothing here stores money or a transaction.
class AiAnalysisRepository {
  AiAnalysisRepository(this._db);

  final AppDatabase _db;

  /// Live cached analysis for one month + scope, or null.
  Future<AiAnalyse?> read({
    required String yearMonth,
    required AiAnalysisScope scope,
  }) {
    return (_db.select(_db.aiAnalyses)
          ..where(
            (row) =>
                row.yearMonth.equals(yearMonth) &
                row.scope.equalsValue(scope) &
                row.deletedAt.isNull(),
          ))
        .getSingleOrNull();
  }

  /// Live cache rows for one month, keyed by scope.
  Future<Map<AiAnalysisScope, AiAnalyse>> readMonth(String yearMonth) async {
    final rows = await (_db.select(_db.aiAnalyses)
          ..where(
            (row) =>
                row.yearMonth.equals(yearMonth) & row.deletedAt.isNull(),
          ))
        .get();
    return {for (final row in rows) row.scope: row};
  }

  /// Writes (or overwrites) the cache row for one month + scope.
  Future<void> upsert({
    required String yearMonth,
    required AiAnalysisScope scope,
    required String fingerprint,
    required String body,
    required String model,
    required DateTime generatedAt,
  }) {
    return _db.transaction(() async {
      final now = DateTime.now().toUtc();
      final existing = await (_db.select(_db.aiAnalyses)
            ..where(
              (row) =>
                  row.yearMonth.equals(yearMonth) & row.scope.equalsValue(scope),
            ))
          .getSingleOrNull();
      if (existing == null) {
        await _db.into(_db.aiAnalyses).insert(
              AiAnalysesCompanion.insert(
                yearMonth: yearMonth,
                scope: scope,
                fingerprint: fingerprint,
                body: body,
                model: Value(model),
                generatedAt: generatedAt,
              ),
            );
        return;
      }
      await (_db.update(_db.aiAnalyses)
            ..where((row) => row.id.equals(existing.id)))
          .write(
        AiAnalysesCompanion(
          fingerprint: Value(fingerprint),
          body: Value(body),
          model: Value(model),
          generatedAt: Value(generatedAt),
          updatedAt: Value(now),
          deletedAt: const Value(null),
        ),
      );
    });
  }
}
