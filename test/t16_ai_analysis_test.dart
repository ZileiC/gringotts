import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gringotts/app/app.dart';
import 'package:gringotts/data/app_database.dart';
import 'package:gringotts/data/repositories/budget_repository.dart';
import 'package:gringotts/data/repositories/repositories.dart';
import 'package:gringotts/domain/models.dart';
import 'package:gringotts/pages/ai_page.dart';
import 'package:gringotts/services/ai_analysis.dart';
import 'package:gringotts/services/ai_client.dart';
import 'package:gringotts/services/ai_context.dart';
import 'package:gringotts/services/ai_key_store.dart';
import 'package:gringotts/services/ai_providers.dart';
import 'package:gringotts/services/budget_engine.dart';
import 'package:gringotts/ui/tokens.dart';

/// T-16 acceptance (DESIGN_AI.md section 14 / TICKETS_M2A T-16):
/// - the request body carries the section 9 aggregate and nothing else,
/// - the same fingerprint never produces a second request,
/// - a refresh does produce one,
/// - 2-4 conclusions render with their 依据 lines,
/// - a month before the current one shows the history note and no regenerate,
/// - the month button drives the shared selected month.

class _RecordingTransport implements AiTransport {
  _RecordingTransport({this.status = 200});

  static const String _reply =
      '餐饮占比偏高，先给这类设个上限\n'
      '依据：餐饮 ¥1,240.00 / 总支出 ¥3,145.00\n'
      '本月还剩 12 天，日均可用 ¥26.00\n'
      '依据：剩余 ¥312.00 / 12 天';

  String reply = _reply;
  int status;
  final List<String> bodies = <String>[];

  @override
  Future<AiHttpResponse> send({
    required Uri uri,
    required String apiKey,
    required String body,
    required Duration timeout,
  }) async {
    bodies.add(body);
    if (status != 200) return AiHttpResponse(status, '{}');
    return AiHttpResponse(
      200,
      jsonEncode(<String, Object?>{
        'choices': <Object?>[
          <String, Object?>{
            'message': <String, Object?>{'content': reply},
          },
        ],
      }),
    );
  }
}

/// A controller with a finished analysis, so the widget test can pin rendering
/// without racing the async pipeline (the pipeline has its own tests above).
class _ReadyController extends AiAnalysisController {
  @override
  AiMonthlyAnalysis build() => AiMonthlyAnalysis(
    suggestions: const <AiSuggestion>[
      AiSuggestion(text: '餐饮占比偏高，先给这类设个上限', basis: '餐饮 ¥1,240.00'),
      AiSuggestion(text: '本月还剩 12 天，日均可用 ¥26.00', basis: '剩余 ¥312.00'),
    ],
    generatedAt: DateTime(2026, 11, 20, 22, 41),
  );

  @override
  Future<void> load({bool force = false}) async {}
}

Future<AppDatabase> _db() async {
  final db = AppDatabase(NativeDatabase.memory());
  final migrator = db.createMigrator();
  await migrator.createAll();
  await db.migration.onCreate(migrator);
  return db;
}

/// One month of data: a budget, a few expenses, one one-off income.
Future<void> _seed(AppDatabase db, DateTime month) async {
  await BudgetRepository(db).upsert(
    yearMonth: BudgetEngine.monthKey(month),
    incomeCents: 600000,
    savingsTargetCents: 0,
  );
  final repo = TransactionRepository(db);
  for (final cents in <int>[124000, 90000, 60000, 40500]) {
    await repo.create(
      amountCents: cents,
      type: TransactionType.expense,
      occurredAt: DateTime(month.year, month.month, 4, 12),
    );
  }
  await repo.create(
    amountCents: 80000,
    type: TransactionType.income,
    occurredAt: DateTime(month.year, month.month, 5, 9),
  );
}

void main() {
  final now = DateTime.now();
  final month = DateTime(now.year, now.month, 1);

  group('T-16 aggregate', () {
    test('body carries exactly the section 9 fields and no ledger rows', () async {
      final db = await _db();
      addTearDown(db.close);
      await _seed(db, month);

      final transactions = await TransactionRepository(db).watchAll().first;
      final budget = await BudgetRepository(db)
          .watchByMonth(BudgetEngine.monthKey(month))
          .first;
      final categories = await CategoryRepository(db).watchAll().first;

      final aggregate = AiContext.forMonth(
        month: month,
        budget: budget,
        monthTransactions: transactions,
        lastMonthTransactions: const <Transaction>[],
        categories: categories,
        now: now,
      );

      expect(aggregate.body.keys.toSet(), <String>{
        'period',
        'month',
        'budget',
        'spend',
        'income',
        'assets',
        'compare',
      });
      final wire = aggregate.json;
      for (final banned in <String>[
        'merchant',
        'note',
        'photo',
        'is_draft',
        'occurredAt',
        'categoryId',
      ]) {
        expect(wire, isNot(contains(banned)), reason: 'must not leak $banned');
      }
      expect(wire.contains('"id"'), isFalse);
      expect(
        utf8.encode(wire).length,
        lessThanOrEqualTo(AiContext.maxBodyBytes),
      );

      final spend = aggregate.body['spend']! as Map<String, Object?>;
      expect(spend['totalYuan'], 3145.0);
      final income = aggregate.body['income']! as Map<String, Object?>;
      expect(income['oneOffYuan'], 800.0);
      expect(income['oneOffCount'], 1);

      // A question about one day cannot be answered from the monthly total, so
      // the per-day shape has to be in the payload.
      final topDays = spend['topDays']! as List<Object?>;
      expect(topDays, isNotEmpty);
      final heaviest = topDays.first! as Map<String, Object?>;
      expect(heaviest['day'], matches(RegExp(r'^\d{2}-\d{2}$')));
      expect(heaviest['yuan'], greaterThan(0));
      expect(spend['daysElapsed'], isA<int>());
      expect(spend['dailyAvgYuan'], isA<double>());

      // No assets seeded here: the balance is zero, not missing.
      final balance = aggregate.body['assets']! as Map<String, Object?>;
      expect(balance['netWorthYuan'], 0.0);
      expect(balance['liveCount'], 0);
    });

    test('the balance follows the assets the user actually owns', () async {
      final db = await _db();
      addTearDown(db.close);
      final repo = AssetRepository(db);
      await repo.create(
        name: '现金',
        category: AssetCategory.hardCurrency,
        valueCents: 500000,
        purchasedAt: DateTime(month.year, month.month, 1),
      );
      final assets = await repo.watchAll().first;

      final aggregate = AiContext.forMonth(
        month: month,
        budget: null,
        monthTransactions: const <Transaction>[],
        lastMonthTransactions: const <Transaction>[],
        categories: const <Category>[],
        now: now,
        assets: assets,
      );

      final balance = aggregate.body['assets']! as Map<String, Object?>;
      expect(balance['netWorthYuan'], 5000.0);
      expect(balance['liveCount'], 1);
    });

    test(
      'the same data yields the same fingerprint; a change moves it',
      () async {
        final db = await _db();
        addTearDown(db.close);
        await _seed(db, month);
        final transactions = await TransactionRepository(db).watchAll().first;
        final budget = await BudgetRepository(db)
            .watchByMonth(BudgetEngine.monthKey(month))
            .first;
        final categories = await CategoryRepository(db).watchAll().first;

        AiAggregate build() => AiContext.forMonth(
          month: month,
          budget: budget,
          monthTransactions: transactions,
          lastMonthTransactions: const <Transaction>[],
          categories: categories,
          now: DateTime(month.year, month.month, 20),
        );

        expect(build().fingerprint, build().fingerprint);

        await TransactionRepository(db).create(
          amountCents: 1000,
          type: TransactionType.expense,
          occurredAt: DateTime(month.year, month.month, 6, 12),
        );
        final after = await TransactionRepository(db).watchAll().first;
        final changed = AiContext.forMonth(
          month: month,
          budget: budget,
          monthTransactions: after,
          lastMonthTransactions: const <Transaction>[],
          categories: categories,
          now: DateTime(month.year, month.month, 20),
        );
        expect(changed.fingerprint, isNot(build().fingerprint));
      },
    );

    test('reply parsing keeps the 结论 and attaches its 依据', () {
      final parsed = AiAnalysisController.parseReply(
        '餐饮占比偏高，先给这类设个上限\n'
        '依据：餐饮 ¥1,240.00 / 总支出 ¥3,145.00\n'
        '本月还剩 12 天，日均可用 ¥26.00\n'
        '依据：剩余 ¥312.00 / 12 天',
      );
      expect(parsed.length, 2);
      expect(parsed.first.text, contains('餐饮占比偏高'));
      expect(parsed.first.basis, contains('¥1,240.00'));
      expect(parsed.last.basis, contains('¥312.00'));
    });
  });

  group('T-16 cost gate', () {
    test('same fingerprint -> one request; refresh -> a second one', () async {
      final db = await _db();
      addTearDown(db.close);
      await _seed(db, month);

      final transport = _RecordingTransport();
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          aiKeyStoreProvider.overrideWithValue(
            InMemoryAiKeyStore(apiKey: 'sk-test'),
          ),
          aiClientProvider.overrideWithValue(AiClient(transport: transport)),
        ],
      );
      addTearDown(container.dispose);
      container.read(selectedMonthProvider.notifier).select(month);

      final controller = container.read(aiMonthlyAnalysisProvider.notifier);
      await controller.load();
      expect(transport.bodies.length, 1, reason: 'first load requests');
      expect(container.read(aiMonthlyAnalysisProvider).suggestions.length, 2);

      await controller.load();
      expect(
        transport.bodies.length,
        1,
        reason: 'an unchanged fingerprint must reuse the cache',
      );
      expect(container.read(aiMonthlyAnalysisProvider).fromCache, isTrue);

      await controller.load(force: true);
      expect(transport.bodies.length, 2, reason: 'refresh requests again');
    });

    test('a 401 keeps the page on a notice and writes no cache', () async {
      final db = await _db();
      addTearDown(db.close);
      await _seed(db, month);

      final transport = _RecordingTransport(status: 401);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          aiKeyStoreProvider.overrideWithValue(
            InMemoryAiKeyStore(apiKey: 'sk-test'),
          ),
          aiClientProvider.overrideWithValue(AiClient(transport: transport)),
        ],
      );
      addTearDown(container.dispose);
      container.read(selectedMonthProvider.notifier).select(month);

      await container.read(aiMonthlyAnalysisProvider.notifier).load();
      final state = container.read(aiMonthlyAnalysisProvider);
      // The notice carries the machine reason after the sentence.
      expect(state.notice, contains('配置里的 key 好像无效'));
      expect(state.notice, contains('HTTP 401'));
      expect(state.suggestions, isEmpty);
      expect(transport.bodies.length, 1);
    });
  });

  group('T-16 page', () {
    Future<void> pump(
      WidgetTester tester, {
      required AppDatabase db,
      required AiTransport transport,
      bool ready = false,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            aiKeyStoreProvider.overrideWithValue(
              InMemoryAiKeyStore(apiKey: 'sk-test'),
            ),
            aiClientProvider.overrideWithValue(AiClient(transport: transport)),
            if (ready)
              aiMonthlyAnalysisProvider.overrideWith(_ReadyController.new),
          ],
          child: MaterialApp(theme: buildAppTheme(), home: const AiPage()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('renders conclusions with their 依据 lines', (tester) async {
      final db = await _db();
      addTearDown(db.close);
      await _seed(db, month);
      final transport = _RecordingTransport();
      await pump(tester, db: db, transport: transport, ready: true);

      expect(find.byKey(const Key('ai_analysis_card')), findsOneWidget);
      expect(find.byKey(const Key('ai_suggestion_0')), findsOneWidget);
      expect(find.byKey(const Key('ai_basis_0')), findsOneWidget);
      expect(find.byKey(const Key('ai_refresh')), findsOneWidget);
      expect(find.text('数据为聚合统计，不含原始流水'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });

    testWidgets('a past month shows the history note and no regenerate', (
      tester,
    ) async {
      final db = await _db();
      addTearDown(db.close);
      final past = DateTime(now.year, now.month - 1, 1);
      await _seed(db, past);
      final transport = _RecordingTransport();
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          aiKeyStoreProvider.overrideWithValue(
            InMemoryAiKeyStore(apiKey: 'sk-test'),
          ),
          aiClientProvider.overrideWithValue(AiClient(transport: transport)),
        ],
      );
      addTearDown(container.dispose);
      container.read(selectedMonthProvider.notifier).select(past);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(theme: buildAppTheme(), home: const AiPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ai_history_note')), findsOneWidget);
      expect(find.text('${past.month} 月没有生成过分析。'), findsOneWidget);
      expect(find.byKey(const Key('ai_reanalyze')), findsNothing);
      expect(find.byKey(const Key('ai_analysis_card')), findsNothing);
      expect(
        transport.bodies,
        isEmpty,
        reason: 'a past month never triggers a request',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });
}
