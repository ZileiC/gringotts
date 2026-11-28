import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gringotts/app/app.dart';
import 'package:gringotts/data/app_database.dart';
import 'package:gringotts/data/repositories/budget_repository.dart';
import 'package:gringotts/data/repositories/repositories.dart';
import 'package:gringotts/domain/models.dart';
import 'package:gringotts/domain/seed_ids.dart';
import 'package:gringotts/pages/home_page.dart';
import 'package:gringotts/services/budget_engine.dart';
import 'package:gringotts/ui/money_format.dart';
import 'package:gringotts/ui/tokens.dart';

class _FakeBudgetRepository implements BudgetRepository {
  _FakeBudgetRepository(this.row);

  final BudgetMonth? row;

  @override
  Stream<BudgetMonth?> watchByMonth(String yearMonth) => Stream.value(row);

  @override
  Future<BudgetMonth?> getByMonth(String yearMonth) async => row;

  @override
  Future<List<BudgetMonth>> listMonths() async =>
      row == null ? const [] : [row!];

  @override
  Stream<List<BudgetMonth>> watchMonths() =>
      Stream.value(row == null ? const [] : [row!]);

  @override
  Future<BudgetMonth> upsert({
    required String yearMonth,
    required int incomeCents,
    required int savingsTargetCents,
  }) =>
      throw UnimplementedError();

  @override
  Future<int> markSavingsConfirmed(String id, {DateTime? at}) =>
      throw UnimplementedError();

  @override
  Future<int> markSavingsSkipped(String id, {DateTime? at}) =>
      throw UnimplementedError();

  @override
  Future<int> softDelete(String id) => throw UnimplementedError();
}

class _FakeCategoryRepository implements CategoryRepository {
  _FakeCategoryRepository(this.categories);

  final List<Category> categories;

  @override
  Stream<List<Category>> watchAll() => Stream.value(categories);

  @override
  Future<Category> createCustom({
    required String name,
    String? icon,
    required int sort,
  }) =>
      throw UnimplementedError();

  @override
  List<String> get seedIds => const <String>[];
}

class _FakeTransactionRepository implements TransactionRepository {
  _FakeTransactionRepository(this.transactions);

  final List<Transaction> transactions;

  @override
  Stream<List<Transaction>> watchAll() => Stream.value(transactions);

  @override
  Stream<List<Transaction>> watchRecent({int windowDays = 14}) =>
      Stream.value(transactions);

  @override
  Future<List<String>> distinctMerchants({int limit = 50}) async => const [];

  @override
  Future<String?> merchantCategory(String merchant) async => null;

  @override
  Future<Transaction> create({
    required int amountCents,
    required TransactionType type,
    String? categoryId,
    String? merchant,
    String? note,
    required DateTime occurredAt,
    bool isDraft = false,
    TransactionSource source = TransactionSource.manual,
  }) =>
      throw UnimplementedError();

  @override
  Future<int> updateTransaction({
    required String id,
    required int amountCents,
    required TransactionType type,
    required String? categoryId,
    required String? merchant,
    required String? note,
    required DateTime occurredAt,
  }) =>
      throw UnimplementedError();

  @override
  Future<int> confirmedExpenseCentsInRange(DateTime start, DateTime end) async =>
      0;

  @override
  Future<int> softDelete(String id) => throw UnimplementedError();

  @override
  Future<int> restore(String id) => throw UnimplementedError();
}

/// Pins the shared month so the history branch is reachable in any year.
class _FixedSelectedMonth extends SelectedMonth {
  _FixedSelectedMonth(this.month);

  final DateTime month;

  @override
  DateTime build() => month;
}

Category _cat(String id, String name) => Category(
      id: id,
      name: name,
      icon: null,
      sort: 0,
      isCustom: false,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

Transaction _tx({
  required int amountCents,
  String? categoryId,
  DateTime? occurredAt,
}) {
  final at = occurredAt ?? DateTime.now();
  return Transaction(
    id: 'tx-$amountCents-${categoryId ?? 'none'}-${at.microsecondsSinceEpoch}',
    amountCents: amountCents,
    type: TransactionType.expense,
    categoryId: categoryId,
    merchant: null,
    note: null,
    occurredAt: at,
    isDraft: false,
    source: TransactionSource.manual,
    createdAt: at,
    updatedAt: at,
    deletedAt: null,
  );
}

BudgetMonth _budget({
  required int incomeCents,
  required int savingsTargetCents,
  DateTime? month,
}) {
  final at = month ?? DateTime.now();
  return BudgetMonth(
    id: 'b',
    yearMonth: BudgetEngine.monthKey(at),
    incomeCents: incomeCents,
    savingsTargetCents: savingsTargetCents,
    createdAt: at,
    updatedAt: at,
    deletedAt: null,
  );
}

Widget harness({
  BudgetMonth? budget,
  List<Transaction> transactions = const [],
  List<Category> categories = const [],
  DateTime? selectedMonth,
}) {
  final overrides = [
    budgetRepositoryProvider.overrideWithValue(_FakeBudgetRepository(budget)),
    transactionRepositoryProvider
        .overrideWithValue(_FakeTransactionRepository(transactions)),
    categoryRepositoryProvider
        .overrideWithValue(_FakeCategoryRepository(categories)),
    if (selectedMonth != null)
      selectedMonthProvider
          .overrideWith(() => _FixedSelectedMonth(selectedMonth)),
  ];
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      theme: buildAppTheme(),
      home: const HomePage(),
    ),
  );
}

void main() {
  final categories = [
    _cat(categoryIdDining, '餐饮'),
    _cat(categoryIdTransport, '交通'),
    _cat(categoryIdShopping, '购物'),
    _cat(categoryIdHousing, '居住'),
    _cat(categoryIdEntertainment, '娱乐'),
    _cat(categoryIdStudy, '学习'),
  ];

  testWidgets('no budget -> setup block, month and budget entries, empty today',
      (tester) async {
    await tester.pumpWidget(harness(categories: categories));
    await tester.pumpAndSettle();

    expect(find.text('先设置本月预算'), findsOneWidget);
    expect(find.byKey(const Key('home_set_budget')), findsOneWidget);
    expect(find.text('今天还没有支出'), findsOneWidget);
    expect(find.byKey(const Key('home_month_button')), findsOneWidget);
    expect(find.byKey(const Key('home_budget_entry')), findsOneWidget);
    // The redesign retired the old arrow controls.
    expect(find.byKey(const Key('home_month_prev')), findsNothing);
    expect(find.byKey(const Key('home_month_next')), findsNothing);
  });

  testWidgets('budget set -> hero allowance, four-figure ledger, month progress',
      (tester) async {
    final budget = _budget(incomeCents: 500000, savingsTargetCents: 200000);
    await tester.pumpWidget(harness(budget: budget, categories: categories));
    await tester.pumpAndSettle();

    final snapshot = BudgetEngine.compute(
      budget: budget,
      transactions: const [],
      now: DateTime.now(),
    );
    expect(find.text('今天还能花'), findsOneWidget);
    expect(
      find.text(MoneyFormat.yuan(snapshot.todayRemainingCents!)),
      findsWidgets,
      reason: 'the hero counts up to the live allowance',
    );
    // DESIGN_MAIN section 3.2, B layout: 今日已花 / 基准 / 剩余 / 剩 N 天.
    for (final label in const ['今日已花', '基准/天', '剩余', '还剩']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('${snapshot.remainingDays} 天'), findsWidgets);
    expect(find.text('本月已花'), findsOneWidget);
    expect(
      find.text('已用 ${MoneyFormat.percent(snapshot.spentCents, snapshot.budgetCents!)}'),
      findsOneWidget,
    );
    expect(find.text('先设置本月预算'), findsNothing);
  });

  testWidgets('history month -> baseline hero, 已结束 foot, 去明细 exit',
      (tester) async {
    // Tall surface: the history page ends with the footer, which a lazy list
    // only builds once it is inside the viewport.
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(400, 1600);
    addTearDown(tester.view.reset);

    final now = DateTime.now();
    final past = DateTime(now.year, now.month - 1, 1);
    final budget = _budget(
      incomeCents: 300000,
      savingsTargetCents: 50000,
      month: past,
    );
    await tester.pumpWidget(harness(
      budget: budget,
      categories: categories,
      selectedMonth: past,
    ));
    await tester.pumpAndSettle();

    expect(find.text('${past.month} 月基准日额度'), findsOneWidget);
    for (final label in const ['保底收入', '临时收入', '计划存款', '结余']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('已结束'), findsOneWidget);
    expect(find.text('${past.month} 月已结束'), findsOneWidget);
    expect(find.byKey(const Key('home_history_detail')), findsOneWidget);
    // A finished month has no today section.
    expect(find.text('今日支出'), findsNothing);
    expect(find.text('今天还能花'), findsNothing);
  });

  testWidgets('overspend -> hero says 今天已超 and the foot says 超出',
      (tester) async {
    final budget = _budget(incomeCents: 100000, savingsTargetCents: 0);
    await tester.pumpWidget(harness(
      budget: budget,
      transactions: [_tx(amountCents: 200000, categoryId: categoryIdDining)],
      categories: categories,
    ));
    await tester.pumpAndSettle();

    expect(find.text('今天已超'), findsOneWidget);
    expect(find.textContaining('超出 \u00a5'), findsOneWidget);
    expect(find.text('餐饮'), findsOneWidget);
    expect(find.text('¥2,000.00'), findsWidgets);
  });

  testWidgets('budget <= 0 -> 本月预算已不可行, never a plain overspend',
      (tester) async {
    final budget = _budget(incomeCents: 50000, savingsTargetCents: 80000);
    await tester.pumpWidget(harness(budget: budget, categories: categories));
    await tester.pumpAndSettle();

    expect(find.textContaining('本月预算已不可行'), findsOneWidget);
    expect(find.textContaining('已超支'), findsNothing);
    expect(find.text('基准/天'), findsOneWidget,
        reason: 'the hero still renders derived figures');
  });

  testWidgets('month popover: 12 cells, future disabled, 回到本月 returns',
      (tester) async {
    await tester.pumpWidget(harness(categories: categories));
    await tester.pumpAndSettle();

    final now = DateTime.now();
    await tester.tap(find.byKey(const Key('home_month_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('home_month_popover')), findsOneWidget);
    expect(find.text('${now.year} 年'), findsOneWidget);
    for (var month = 1; month <= 12; month++) {
      expect(find.byKey(Key('month_popover_cell_$month')), findsOneWidget);
    }

    // A future month is disabled: the popover stays open and nothing moves.
    if (now.month < 12) {
      await tester.tap(find.byKey(Key('month_popover_cell_${now.month + 1}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_month_popover')), findsOneWidget);
      expect(find.text('${now.year} 年 ${now.month} 月'), findsOneWidget);
    }

    // A guaranteed past month closes the popover and switches the page.
    if (now.month > 1) {
      final target = now.month - 1;
      await tester.tap(find.byKey(Key('month_popover_cell_$target')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_month_popover')), findsNothing);
      expect(find.text('${now.year} 年 $target 月'), findsOneWidget);

      // The exit back to the live month.
      await tester.tap(find.byKey(const Key('home_month_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('month_popover_this_month')));
      await tester.pumpAndSettle();
      expect(find.text('${now.year} 年 ${now.month} 月'), findsOneWidget);
    }

    // The scrim closes the popover without switching anything.
    await tester.tap(find.byKey(const Key('home_month_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('home_month_popover')), findsOneWidget);
    await tester.tap(find.byKey(const Key('home_month_scrim')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('home_month_popover')), findsNothing);
  });

  testWidgets('today stack merges beyond 3 categories into 其他',
      (tester) async {
    final budget = _budget(incomeCents: 500000, savingsTargetCents: 200000);
    await tester.pumpWidget(harness(
      budget: budget,
      transactions: [
        _tx(amountCents: 5000, categoryId: categoryIdDining),
        _tx(amountCents: 4000, categoryId: categoryIdTransport),
        _tx(amountCents: 3000, categoryId: categoryIdShopping),
        _tx(amountCents: 2000, categoryId: categoryIdHousing),
        _tx(amountCents: 1000, categoryId: categoryIdEntertainment),
      ],
      categories: categories,
    ));
    await tester.pumpAndSettle();

    expect(find.text('餐饮'), findsOneWidget);
    expect(find.text('交通'), findsOneWidget);
    expect(find.text('购物'), findsOneWidget);
    expect(find.text('居住'), findsNothing, reason: '4th category is merged');
    expect(find.text('其他'), findsOneWidget);
    // Merged remainder = housing 2000 + entertainment 1000 = ¥30; shopping
    // (kept as a named slice) is also ¥30, so the amount appears twice.
    expect(find.text('¥30.00'), findsNWidgets(2));
    expect(find.text('5 笔'), findsOneWidget);
  });
}
