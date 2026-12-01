import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gringotts/app/app.dart';
import 'package:gringotts/data/app_database.dart';
import 'package:gringotts/data/repositories/recurring_bill_repository.dart';
import 'package:gringotts/domain/models.dart';
import 'package:gringotts/services/ai_context.dart';
import 'package:gringotts/services/ai_prompts.dart';
import 'package:gringotts/services/recurring_bill_service.dart';
import 'package:gringotts/ui/ai_report_card.dart';
import 'package:gringotts/ui/tokens.dart';

void main() {
  group('T-19 AiContext.forReport', () {
    final now = DateTime(2026, 9, 15, 10, 0);
    final month = DateTime(2026, 9, 1);
    final budget = BudgetMonth(
      id: 'b-2026-09',
      yearMonth: '2026-09',
      incomeCents: 800000,
      savingsTargetCents: 200000,
      createdAt: now,
      updatedAt: now,
    );
    final txs = <Transaction>[
      Transaction(
        id: 'tx-1',
        amountCents: 3500,
        type: TransactionType.expense,
        occurredAt: DateTime(2026, 9, 2),
        source: TransactionSource.manual,
        isDraft: false,
        createdAt: now,
        updatedAt: now,
      ),
      Transaction(
        id: 'tx-2',
        amountCents: 5000,
        type: TransactionType.expense,
        occurredAt: DateTime(2026, 9, 10),
        source: TransactionSource.manual,
        isDraft: false,
        createdAt: now,
        updatedAt: now,
      ),
      Transaction(
        id: 'tx-3',
        amountCents: 10000,
        type: TransactionType.income,
        occurredAt: DateTime(2026, 9, 5),
        source: TransactionSource.manual,
        isDraft: false,
        createdAt: now,
        updatedAt: now,
      ),
    ];

    test('builds report aggregate for reportDay, reportMonth, and reportYear', () {
      for (final scope in [
        AiAnalysisScope.reportDay,
        AiAnalysisScope.reportMonth,
        AiAnalysisScope.reportYear,
      ]) {
        final agg = AiContext.forReport(
          scope: scope,
          month: month,
          budget: budget,
          transactions: txs,
          categories: const [],
          now: now,
        );

        expect(agg.fingerprint.length, 64, reason: 'SHA256 hex string');
        final decoded = jsonDecode(agg.json) as Map<String, dynamic>;
        expect(decoded['period'], scope.name);
        expect(decoded['month'], '2026-09');
        expect(decoded.containsKey('spend'), isTrue);
        expect(decoded.containsKey('income'), isTrue);
        expect(decoded.containsKey('budget'), isTrue);
        expect(decoded.containsKey('assets'), isTrue);

        // Raw transactions, notes, IDs must never be present
        expect(decoded.containsKey('transactions'), isFalse);
        expect(decoded.containsKey('id'), isFalse);
        expect(agg.json.contains('tx-1'), isFalse);

        // User prompt generation
        final prompt = AiContext.userReportPrompt(agg, scope);
        expect(prompt, contains('图表聚合统计'));
        expect(prompt, contains(agg.json));
      }
    });

    test('the series matches the chart the reading sits under', () {
      Map<String, dynamic> build(AiAnalysisScope scope) => jsonDecode(
            AiContext.forReport(
              scope: scope,
              month: month,
              budget: budget,
              transactions: txs,
              categories: const [],
              now: now,
            ).json,
          ) as Map<String, dynamic>;

      // The day view carries the month's days, so a "which day" question has an
      // answer; the month view carries twelve months; the year view the years.
      final day = build(AiAnalysisScope.reportDay)['series']! as List<Object?>;
      expect(day, hasLength(30), reason: 'September has thirty days');
      final dayPoint = day[1]! as Map<String, Object?>;
      expect(dayPoint['k'], '9/2');
      expect(dayPoint['spendYuan'], 35.0);

      final monthView =
          build(AiAnalysisScope.reportMonth)['series']! as List<Object?>;
      expect(monthView, hasLength(12));

      final yearView =
          build(AiAnalysisScope.reportYear)['series']! as List<Object?>;
      expect(yearView, isNotEmpty);
      final yearPoint = yearView.first! as Map<String, Object?>;
      expect(yearPoint['k'], contains('年'));
    });

    test('reportSystem prompt contains economist and voice directives', () {
      final prompt = AiPrompts.reportSystem;
      expect(prompt, contains('这一次的任务是统计图表解读'));
      expect(prompt, contains('最多三句话'));
      expect(prompt, contains('不要复述所有数字'));
    });
  });

  group('T-19 Recurring bills detection & repository', () {
    late AppDatabase db;
    late RecurringBillRepository repo;
    late RecurringBillService service;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = RecurringBillRepository(db);
      service = RecurringBillService(repo);
    });

    tearDown(() async {
      await db.close();
    });

    test('CRUD operations and soft deletion', () async {
      final bill = await repo.create(
        name: '视频会员',
        amountCents: 2500,
        billingDay: 15,
        period: RecurringPeriod.monthly,
      );

      expect(bill.id, isNotEmpty);
      expect(bill.name, '视频会员');
      expect(bill.amountCents, 2500);
      expect(bill.billingDay, 15);
      expect(bill.isActive, isTrue);
      expect(bill.deletedAt, isNull);

      // Check existing
      final found = await repo.findExisting('视频会员', 2500);
      expect(found?.id, bill.id);

      // Toggle active
      await repo.toggleActive(bill.id, false);
      final list1 = await repo.getAll();
      expect(list1.first.isActive, isFalse);

      // Soft delete
      await repo.softDelete(bill.id);
      final listAfterDelete = await repo.getAll();
      expect(listAfterDelete, isEmpty);
    });

    test('detectCandidates detects recurring expenses across 2+ months', () async {
      final now = DateTime(2026, 9, 15);
      final txs = <Transaction>[
        Transaction(
          id: '1',
          merchant: '视频会员',
          amountCents: 2500,
          type: TransactionType.expense,
          occurredAt: DateTime(2026, 7, 15),
          source: TransactionSource.manual,
          isDraft: false,
          createdAt: now,
          updatedAt: now,
        ),
        Transaction(
          id: '2',
          merchant: '视频会员',
          amountCents: 2500,
          type: TransactionType.expense,
          occurredAt: DateTime(2026, 8, 15),
          source: TransactionSource.manual,
          isDraft: false,
          createdAt: now,
          updatedAt: now,
        ),
        Transaction(
          id: '3',
          merchant: '一顿午餐',
          amountCents: 3500,
          type: TransactionType.expense,
          occurredAt: DateTime(2026, 8, 10),
          source: TransactionSource.manual,
          isDraft: false,
          createdAt: now,
          updatedAt: now,
        ),
      ];

      final candidates = service.detectCandidates(
        transactions: txs,
        existingBills: const [],
      );

      expect(candidates.length, 1);
      expect(candidates.first.name, '视频会员');
      expect(candidates.first.amountCents, 2500);
      expect(candidates.first.occurrenceCount, 2);
      expect(candidates.first.suggestedBillingDay, 15);

      // Idempotency: when already registered, it is excluded
      final bill = await service.registerCandidate(candidates.first);
      expect(bill, isNotNull);

      final candidatesAfter = service.detectCandidates(
        transactions: txs,
        existingBills: [bill!],
      );
      expect(candidatesAfter, isEmpty, reason: 'Already registered bills are excluded');

      // Second registration returns existing row without duplication
      final duplicateAttempt = await service.registerCandidate(candidates.first);
      expect(duplicateAttempt?.id, bill.id);
      final allBills = await repo.getAll();
      expect(allBills.length, 1);
    });

    test('monthlyTotalCents calculates correct totals across periods', () {
      final now = DateTime.now();
      final bills = [
        RecurringBill(
          id: '1',
          name: 'Monthly Rent',
          amountCents: 300000,
          period: RecurringPeriod.monthly,
          isActive: true,
          autoDetected: false,
          createdAt: now,
          updatedAt: now,
        ),
        RecurringBill(
          id: '2',
          name: 'Weekly Gym',
          amountCents: 10000,
          period: RecurringPeriod.weekly,
          isActive: true,
          autoDetected: false,
          createdAt: now,
          updatedAt: now,
        ),
        RecurringBill(
          id: '3',
          name: 'Yearly Cloud',
          amountCents: 120000,
          period: RecurringPeriod.yearly,
          isActive: true,
          autoDetected: false,
          createdAt: now,
          updatedAt: now,
        ),
        RecurringBill(
          id: '4',
          name: 'Inactive Bill',
          amountCents: 50000,
          period: RecurringPeriod.monthly,
          isActive: false,
          autoDetected: false,
          createdAt: now,
          updatedAt: now,
        ),
      ];

      final total = RecurringBillService.monthlyTotalCents(bills);
      // 300000 + (10000 * 52 ~/ 12) + (120000 ~/ 12) = 300000 + 43333 + 10000 = 353333
      expect(total, 353333);
    });
  });

  group('T-19 AiReportCard widget', () {
    testWidgets('renders unconfigured state when AI not configured',
        (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: buildAppTheme(),
            home: const Scaffold(
              body: AiReportCard(
                scope: AiAnalysisScope.reportDay,
                periodLabel: '2026 年 9 月',
              ),
            ),
          ),
        ),
      );
      // The config read is a real async round trip; inside fake time it never
      // completes, so let it run before settling.
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('stats_ai_report_card')), findsOneWidget);
      expect(find.textContaining('AI 图表解读 · 2026 年 9 月'), findsOneWidget);
      expect(find.byKey(const Key('report_ai_config_btn')), findsOneWidget);
      expect(find.byKey(const Key('open_recurring_bills_btn')), findsOneWidget);

      // Unmount and let drift's stream-cancel timers drain, or the binding
      // reports pending timers after the tree is gone.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });
}
