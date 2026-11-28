import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gringotts/app/app.dart';
import 'package:gringotts/data/app_database.dart';
import 'package:gringotts/data/repositories/budget_repository.dart';
import 'package:gringotts/data/repositories/repositories.dart';
import 'package:gringotts/domain/models.dart';
import 'package:gringotts/pages/home_page.dart';
import 'package:gringotts/services/budget_engine.dart';
import 'package:gringotts/services/savings_plan.dart';
import 'package:gringotts/ui/tokens.dart';
import 'package:path/path.dart' as p;

BudgetMonth _budget({
  int incomeCents = 300000,
  int savingsTargetCents = 50000,
  String yearMonth = '2026-09',
  DateTime? confirmedAt,
  DateTime? skippedAt,
  DateTime? deletedAt,
}) =>
    BudgetMonth(
      id: 'b1',
      yearMonth: yearMonth,
      incomeCents: incomeCents,
      savingsTargetCents: savingsTargetCents,
      createdAt: DateTime(2026, 9, 1),
      updatedAt: DateTime(2026, 9, 1),
      savingsConfirmedAt: confirmedAt,
      savingsSkippedAt: skippedAt,
      deletedAt: deletedAt,
    );

Transaction _tx({
  required int amountCents,
  required DateTime occurredAt,
  TransactionType type = TransactionType.expense,
  bool isDraft = false,
  DateTime? deletedAt,
}) =>
    Transaction(
      id: 'tx-$amountCents-${type.name}-${occurredAt.microsecondsSinceEpoch}-'
          '${deletedAt?.microsecondsSinceEpoch ?? 0}',
      amountCents: amountCents,
      type: type,
      categoryId: null,
      merchant: null,
      note: null,
      occurredAt: occurredAt,
      isDraft: isDraft,
      source: TransactionSource.manual,
      createdAt: occurredAt,
      updatedAt: occurredAt,
      deletedAt: deletedAt,
    );

/// Pins the shared month so a widget test can open an ended month.
class _FixedSelectedMonth extends SelectedMonth {
  _FixedSelectedMonth(this.fixed);

  final DateTime fixed;

  @override
  DateTime build() => DateTime(fixed.year, fixed.month, 1);
}

void main() {
  group('SavingsPlan (pure rules)', () {
    test('actual savings = 保底 + 临时 - 支出; the plan never enters it', () {
      final budget = _budget(savingsTargetCents: 50000);
      final summary = SavingsPlan.monthSavings(
        budget: budget,
        transactions: <Transaction>[
          _tx(amountCents: 100000, occurredAt: DateTime(2026, 9, 10)),
          _tx(
            amountCents: 20000,
            occurredAt: DateTime(2026, 9, 12),
            type: TransactionType.income,
          ),
          _tx(
            amountCents: 9999,
            occurredAt: DateTime(2026, 9, 12),
            type: TransactionType.income,
            isDraft: true,
          ),
          _tx(
            amountCents: 8888,
            occurredAt: DateTime(2026, 9, 13),
            deletedAt: DateTime(2026, 9, 14),
          ),
          // Another month must never leak in.
          _tx(amountCents: 70000, occurredAt: DateTime(2026, 10, 1)),
        ],
      )!;
      expect(summary.netCents, 300000 + 20000 - 100000);
      expect(summary.baselineIncomeCents, 300000);
      expect(summary.tempIncomeCents, 20000);
      expect(summary.expenseCents, 100000);
    });

    test('a month without a live budget row has no savings figure', () {
      expect(
        SavingsPlan.monthSavings(budget: null, transactions: const []),
        isNull,
      );
      expect(
        SavingsPlan.monthSavings(
          budget: _budget(deletedAt: DateTime(2026, 9, 5)),
          transactions: const [],
        ),
        isNull,
      );
    });

    test('an overspent month yields a negative figure', () {
      final summary = SavingsPlan.monthSavings(
        budget: _budget(incomeCents: 10000),
        transactions: <Transaction>[
          _tx(amountCents: 25000, occurredAt: DateTime(2026, 9, 3)),
        ],
      )!;
      expect(summary.netCents, -15000);
    });

    test('prompt only after the month ends, with money left and no decision',
        () {
      final live = _budget();
      expect(
        SavingsPlan.shouldPrompt(
            budget: live, actualSavingsCents: 100, monthEnded: false),
        isFalse,
        reason: 'a running month has not settled yet',
      );
      expect(
        SavingsPlan.shouldPrompt(
            budget: live, actualSavingsCents: 0, monthEnded: true),
        isFalse,
        reason: 'nothing left over, nothing to save',
      );
      expect(
        SavingsPlan.shouldPrompt(
            budget: live, actualSavingsCents: 100, monthEnded: true),
        isTrue,
      );
      expect(
        SavingsPlan.shouldPrompt(
          budget: _budget(savingsTargetCents: 0),
          actualSavingsCents: 100,
          monthEnded: true,
        ),
        isTrue,
        reason: 'the plan is irrelevant: leftover money is still savings',
      );
      expect(
        SavingsPlan.shouldPrompt(
          budget: _budget(confirmedAt: DateTime(2026, 9, 30, 12)),
          actualSavingsCents: 100,
          monthEnded: true,
        ),
        isFalse,
      );
      expect(
        SavingsPlan.shouldPrompt(
          budget: _budget(skippedAt: DateTime(2026, 9, 30, 12)),
          actualSavingsCents: 100,
          monthEnded: true,
        ),
        isFalse,
      );
      expect(
        SavingsPlan.shouldPrompt(
          budget: _budget(deletedAt: DateTime(2026, 9, 5)),
          actualSavingsCents: 100,
          monthEnded: true,
        ),
        isFalse,
        reason: 'a tombstoned budget row never prompts',
      );
      expect(
        SavingsPlan.shouldPrompt(
            budget: null, actualSavingsCents: 100, monthEnded: true),
        isFalse,
      );
    });

    test('hasEnded compares calendar months, including year rollover', () {
      final sept = DateTime(2026, 9, 1);
      expect(SavingsPlan.hasEnded(sept, DateTime(2026, 9, 30)), isFalse);
      expect(SavingsPlan.hasEnded(sept, DateTime(2026, 10, 1)), isTrue);
      expect(SavingsPlan.hasEnded(sept, DateTime(2027, 1, 2)), isTrue);
      expect(SavingsPlan.hasEnded(DateTime(2025, 12, 1), DateTime(2026, 1, 1)),
          isTrue);
      expect(SavingsPlan.hasEnded(sept, DateTime(2026, 8, 31)), isFalse);
    });

    test('asset date = last day of the month at 12:00', () {
      expect(SavingsPlan.lastDayNoon(DateTime(2026, 9, 1)),
          DateTime(2026, 9, 30, 12));
      expect(SavingsPlan.lastDayNoon(DateTime(2026, 2, 1)),
          DateTime(2026, 2, 28, 12));
      expect(SavingsPlan.lastDayNoon(DateTime(2024, 2, 1)),
          DateTime(2024, 2, 29, 12));
    });

    test('asset name follows the month', () {
      expect(SavingsPlan.assetName(DateTime(2026, 9, 1)), '9 月存款');
      expect(SavingsPlan.assetName(DateTime(2026, 12, 1)), '12 月存款');
    });

    test('month key parses back to the first day', () {
      expect(SavingsPlan.monthOfKey('2026-09'), DateTime(2026, 9, 1));
      expect(SavingsPlan.monthOfKey('2026-12'), DateTime(2026, 12, 1));
    });
  });

  group('SavingsPlanService (confirmation flow, real database)', () {
    late AppDatabase db;
    late BudgetRepository budgetRepo;
    late AssetRepository assetRepo;
    late SavingsPlanService service;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      budgetRepo = BudgetRepository(db);
      assetRepo = AssetRepository(db);
      service = SavingsPlanService(budgetRepo: budgetRepo, assetRepo: assetRepo);
    });

    tearDown(() async => db.close());

    test('confirm writes exactly one asset worth the actual balance',
        () async {
      final budget = await budgetRepo.upsert(
        yearMonth: '2026-09',
        incomeCents: 300000,
        savingsTargetCents: 50000,
      );
      expect(await assetRepo.getLiveAssets(), isEmpty,
          reason: 'T-21 acceptance 5: nothing lands before the user acts');

      final asset = await service.confirm(budget, valueCents: 220000);
      expect(asset.name, '9 月存款');
      expect(asset.category, AssetCategory.savings);
      expect(asset.valueCents, 220000);
      expect(asset.purchasedAt, DateTime(2026, 9, 30, 12));
      expect(asset.note, SavingsPlan.assetNote);

      final live = await assetRepo.getLiveAssets();
      expect(live, hasLength(1), reason: 'exactly one asset, never two');
      final after = await budgetRepo.getByMonth('2026-09');
      expect(after!.savingsConfirmedAt, isNotNull);
      expect(after.savingsSkippedAt, isNull);
      expect(
        SavingsPlan.shouldPrompt(
          budget: after,
          actualSavingsCents: 220000,
          monthEnded: true,
        ),
        isFalse,
        reason: 'the card must stop prompting once confirmed',
      );
    });

    test('重复确认 returns the existing asset and creates no second row',
        () async {
      final budget = await budgetRepo.upsert(
        yearMonth: '2026-09',
        incomeCents: 300000,
        savingsTargetCents: 50000,
      );
      final first = await service.confirm(budget, valueCents: 220000);
      final confirmed = await budgetRepo.getByMonth('2026-09');
      final second = await service.confirm(confirmed!, valueCents: 999999);
      expect(second.id, first.id);
      final live = await assetRepo.getLiveAssets();
      expect(live, hasLength(1));
      expect(live.single.valueCents, 220000);
    });

    test('skip writes only the timestamp: zero assets', () async {
      final budget = await budgetRepo.upsert(
        yearMonth: '2026-09',
        incomeCents: 300000,
        savingsTargetCents: 50000,
      );
      await service.skip(budget);
      final after = await budgetRepo.getByMonth('2026-09');
      expect(after!.savingsSkippedAt, isNotNull);
      expect(after.savingsConfirmedAt, isNull);
      expect(await assetRepo.getLiveAssets(), isEmpty,
          reason: '这个月不存 must not fabricate an asset');
      expect(
        SavingsPlan.shouldPrompt(
          budget: after,
          actualSavingsCents: 220000,
          monthEnded: true,
        ),
        isFalse,
      );
    });
  });

  group('V3 -> V4 migration', () {
    test('addColumn keeps V3 rows readable and adds the new columns', () async {
      final dir = Directory.systemTemp.createTempSync('gringotts_t21_v4');
      final file = File(p.join(dir.path, 'v3.sqlite'));
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      // Build a real V3 database: create the current schema, then drop every
      // V4 column again and set user_version back to 3.
      final v3 = AppDatabase(NativeDatabase(file));
      await v3.customStatement('SELECT 1');
      await v3.customStatement(
          'ALTER TABLE budget_months DROP COLUMN savings_confirmed_at');
      await v3.customStatement(
          'ALTER TABLE budget_months DROP COLUMN savings_skipped_at');
      await v3.customStatement('ALTER TABLE assets DROP COLUMN note');
      await v3.customStatement(
          "INSERT INTO budget_months (id, year_month, income_cents, "
          "savings_target_cents, created_at, updated_at) "
          "VALUES ('b1', '2026-08', 300000, 50000, 0, 0)");
      await v3.customStatement('PRAGMA user_version = 3');
      await v3.close();

      // Reopen with T-21 code: onUpgrade(3 -> 4) must add the three columns.
      final migrated = AppDatabase(NativeDatabase(file));
      final rows = await migrated.select(migrated.budgetMonths).get();
      expect(rows, hasLength(1), reason: 'old data survives the migration');
      expect(rows.first.yearMonth, '2026-08');
      expect(rows.first.incomeCents, 300000);
      expect(rows.first.savingsTargetCents, 50000);
      expect(rows.first.savingsConfirmedAt, isNull);
      expect(rows.first.savingsSkippedAt, isNull);
      expect(await migrated.select(migrated.assets).get(), isEmpty);

      // The new columns are writable after the migration.
      await BudgetRepository(migrated).markSavingsSkipped('b1');
      final after = await migrated.select(migrated.budgetMonths).getSingle();
      expect(after.savingsSkippedAt, isNotNull);
      await migrated.close();
    });
  });

  group('home savings card (widget + real database)', () {
    testWidgets('ended month: card values the actual balance, not the plan',
        (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(() async => db.close());
      final now = DateTime.now();
      final past = DateTime(now.year, now.month - 1, 1);
      await BudgetRepository(db).upsert(
        yearMonth: BudgetEngine.monthKey(past),
        incomeCents: 300000,
        savingsTargetCents: 50000,
      );
      final txRepo = TransactionRepository(db);
      await txRepo.create(
        amountCents: 100000,
        type: TransactionType.expense,
        occurredAt: DateTime(past.year, past.month, 10),
      );
      await txRepo.create(
        amountCents: 20000,
        type: TransactionType.income,
        occurredAt: DateTime(past.year, past.month, 12),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            selectedMonthProvider.overrideWith(() => _FixedSelectedMonth(past)),
          ],
          child: MaterialApp(
            theme: buildAppTheme(),
            home: const HomePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_savings_card')), findsOneWidget);
      expect(find.text('本月实际存款'), findsOneWidget);
      expect(
          find.textContaining('按结余存成资产「${SavingsPlan.assetName(past)}」'),
          findsOneWidget);
      expect(
          find.text(
              '保底 \u00a53,000.00 \u00b7 临时 \u00a5200.00 \u00b7 支出 \u00a51,000.00'),
          findsOneWidget);
      expect(find.text('存进资产'), findsOneWidget);
      expect(find.text('这个月不存'), findsOneWidget);
      expect(await AssetRepository(db).getLiveAssets(), isEmpty,
          reason: 'nothing lands until the user taps 存进资产');

      await tester.tap(find.byKey(const Key('savings_confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_savings_card')), findsNothing,
          reason: 'the refreshed budget row stops prompting');
      final live = await AssetRepository(db).getLiveAssets();
      expect(live, hasLength(1));
      expect(live.single.category, AssetCategory.savings);
      expect(live.single.valueCents, 220000,
          reason: 'the asset carries the real balance, 3000 + 200 - 1000');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });

    testWidgets('running month never shows the settlement card', (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(() async => db.close());
      await BudgetRepository(db).upsert(
        yearMonth: BudgetEngine.monthKey(DateTime.now()),
        incomeCents: 300000,
        savingsTargetCents: 50000,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: buildAppTheme(),
            home: const HomePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_savings_card')), findsNothing,
          reason: 'a running month has not settled; the amount would drift');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });

    testWidgets('skip clears the card without writing an asset',
        (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(() async => db.close());
      final now = DateTime.now();
      final past = DateTime(now.year, now.month - 1, 1);
      await BudgetRepository(db).upsert(
        yearMonth: BudgetEngine.monthKey(past),
        incomeCents: 300000,
        savingsTargetCents: 50000,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            selectedMonthProvider.overrideWith(() => _FixedSelectedMonth(past)),
          ],
          child: MaterialApp(
            theme: buildAppTheme(),
            home: const HomePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_savings_card')), findsOneWidget);
      await tester.tap(find.byKey(const Key('savings_skip')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_savings_card')), findsNothing);
      expect(await AssetRepository(db).getLiveAssets(), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });
}
