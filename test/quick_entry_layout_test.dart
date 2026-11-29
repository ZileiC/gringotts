import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gringotts/app/app.dart';
import 'package:gringotts/data/app_database.dart';
import 'package:gringotts/data/repositories/budget_repository.dart';
import 'package:gringotts/data/repositories/repositories.dart';
import 'package:gringotts/domain/models.dart';
import 'package:gringotts/domain/seed_ids.dart';
import 'package:gringotts/pages/quick_entry_page.dart';
import 'package:gringotts/services/budget_engine.dart';
import 'package:gringotts/ui/motion.dart';
import 'package:gringotts/ui/tokens.dart';

class _CatRepo implements CategoryRepository {
  _CatRepo(this.categories);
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

class _TxRepo implements TransactionRepository {
  _TxRepo(this.transactions);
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
  Future<int> confirmedExpenseCentsInRange(DateTime start, DateTime end) async => 0;

  @override
  Future<int> softDelete(String id) => throw UnimplementedError();

  @override
  Future<int> restore(String id) => throw UnimplementedError();
}

class _BudgetRepo implements BudgetRepository {
  _BudgetRepo(this.row);
  final BudgetMonth? row;

  @override
  Stream<BudgetMonth?> watchByMonth(String yearMonth) => Stream.value(row);

  @override
  Future<BudgetMonth?> getByMonth(String yearMonth) async => row;

  @override
  Future<List<BudgetMonth>> listMonths() async => row == null ? const [] : [row!];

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

Category _cat(String id, String name, String icon) => Category(
      id: id,
      name: name,
      icon: icon,
      sort: 0,
      isCustom: false,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

final _seedCategories = <Category>[
  _cat(categoryIdDining, '餐饮', 'restaurant'),
  _cat(categoryIdTransport, '交通', 'commute'),
  _cat(categoryIdShopping, '购物', 'shopping_bag'),
  _cat(categoryIdHousing, '居住', 'home'),
  _cat(categoryIdEntertainment, '娱乐', 'sports_esports'),
  _cat(categoryIdStudy, '学习', 'school'),
  _cat(categoryIdMedical, '医疗', 'medical_services'),
  _cat(categoryIdGift, '人情', 'redeem'),
  _cat(categoryIdOther, '其他', 'category'),
];

Transaction _spend(String categoryId, DateTime at) => Transaction(
      id: 'tx-$categoryId-${at.microsecondsSinceEpoch}',
      amountCents: 1000,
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

Widget harness({
  required DateTime now,
  List<Transaction> transactions = const [],
  BudgetMonth? budget,
}) =>
    ProviderScope(
      overrides: [
        categoryRepositoryProvider.overrideWithValue(_CatRepo(_seedCategories)),
        transactionRepositoryProvider.overrideWithValue(_TxRepo(transactions)),
        budgetRepositoryProvider.overrideWithValue(_BudgetRepo(budget)),
      ],
      child: MaterialApp(
        theme: buildAppTheme(),
        home: QuickEntryPage(now: () => now),
      ),
    );

Future<void> tapKey(WidgetTester tester, String value) async {
  final finder = find.byKey(Key('key_$value'));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// The selected chip is a gold label plus a gold underline, no box at all.
Color? cellColor(WidgetTester tester, String id) => tester
    .widget<Text>(find.descendant(
      of: find.byKey(Key('category_cell_$id')),
      matching: find.byType(Text),
    ))
    .style
    ?.color;

TextStyle keyStyle(WidgetTester tester, String value) => tester
    .widget<Text>(find.descendant(
      of: find.byKey(Key('key_$value')),
      matching: find.byType(Text),
    ))
    .style!;

/// Plain text of the budget link row (it is a `Text.rich`, so `data` is null).
String linkRowText(WidgetTester tester) {
  final text = tester.widget<Text>(find.textContaining('记这笔后'));
  return text.data ?? text.textSpan!.toPlainText();
}

/// Mirrors the page's yuan formatting (70004 -> 700.04).
String money(int cents) {
  final abs = cents.abs();
  if (abs % 100 == 0) return (abs ~/ 100).toString();
  if (abs % 10 == 0) return (abs / 100).toStringAsFixed(1);
  return (abs / 100).toStringAsFixed(2);
}


/// The amount digits (the keypad also shows a bare `0`, so match by style).
String amountText(WidgetTester tester) {
  // The keypad digits are Playfair too; the amount is the biggest run, so pick
  // every Playfair text whose size is the amount size and join them.
  final size = AppFont.amountEntry;
  final texts = tester.widgetList<Text>(find.byType(Text)).where(
    (t) => t.style?.fontFamily == 'PlayfairDisplay' && t.style?.fontSize == size,
  );
  return texts.map((t) => t.data ?? '').join();
}

void main() {
  final midday = DateTime(2026, 9, 12, 12, 0); // lunch window -> dining
  // Mid-afternoon: no time-of-day rule (03:00 would be the late-night rule).
  final noRule = DateTime(2026, 9, 12, 15, 0);

  testWidgets('keypad: 4x3 with decimal and backspace, no C key',
      (tester) async {
    await tester.pumpWidget(harness(now: midday));
    await tester.pumpAndSettle();

    for (final key in <String>[
      '7', '8', '9', '4', '5', '6', '1', '2', '3', '.', '0', 'backspace',
    ]) {
      expect(find.byKey(Key('key_$key')), findsOneWidget, reason: 'key $key');
    }
    expect(find.byKey(const Key('key_C')), findsNothing,
        reason: 'the C key moved out of the keypad');
    expect(find.text('C'), findsNothing);
    expect(find.text('⌫'), findsOneWidget);
    expect(find.text('.'), findsOneWidget);
  });

  testWidgets('decimal input and clear text action', (tester) async {
    await tester.pumpWidget(harness(now: midday));
    await tester.pumpAndSettle();

    expect(amountText(tester), '0');
    expect(find.byKey(const Key('entry_clear')), findsNothing,
        reason: 'clear hides while the amount is zero');

    await tapKey(tester, '1');
    await tapKey(tester, '.');
    await tapKey(tester, '5');
    expect(amountText(tester), '1.5');

    expect(find.byKey(const Key('entry_clear')), findsOneWidget);
    // Keying scrolled the amount row out of the viewport: bring it back before
    // tapping (evidence clause: confirm visibility before the tap).
    await tester.ensureVisible(find.byKey(const Key('entry_clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry_clear')));
    await tester.pumpAndSettle();
    expect(amountText(tester), '0');
    expect(find.byKey(const Key('entry_clear')), findsNothing);
  });

  testWidgets('project name feeds the parser: 瑞幸 selects 餐饮', (tester) async {
    await tester.pumpWidget(harness(now: noRule));
    await tester.pumpAndSettle();

    // No clock rule and no history: nothing is pre-selected.
    expect(cellColor(tester, categoryIdDining), AppColors.inkSecondary);

    await tester.enterText(find.byKey(const Key('entry_name')), '瑞幸');
    await tester.pumpAndSettle();

    expect(cellColor(tester, categoryIdDining), AppColors.goldAccent);
  });

  testWidgets('category grid: nine cells, fixed order, never scrolls sideways',
      (tester) async {
    await tester.pumpWidget(harness(now: midday));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('category_grid')), findsOneWidget);
    for (final id in <String>[
      categoryIdDining, categoryIdTransport, categoryIdShopping,
      categoryIdHousing, categoryIdEntertainment, categoryIdStudy,
      categoryIdMedical, categoryIdGift, categoryIdOther,
    ]) {
      expect(find.byKey(Key('category_cell_$id')), findsOneWidget);
    }
    // Fixed order (muscle memory): read the grid's own row order.
    final names = tester
        .widgetList<Text>(find.descendant(
          of: find.byKey(const Key('category_grid')),
          matching: find.byType(Text),
        ))
        .map((t) => t.data)
        .toList();
    expect(names, ['餐饮', '交通', '购物', '居住', '娱乐', '学习', '医疗', '人情', '其他']);

    // All nine stay on screen: the grid owns no Scrollable, so the muscle
    // memory of the fixed 3x3 positions survives.
    expect(
      find.descendant(
        of: find.byKey(const Key('category_grid')),
        matching: find.byType(Scrollable),
      ),
      findsNothing,
      reason: 'the category grid must never scroll',
    );
  });

  testWidgets('smart default: time-of-day first, frequency fallback',
      (tester) async {
    // 1. clock rule (lunch) with no history.
    await tester.pumpWidget(harness(now: midday));
    await tester.pumpAndSettle();
    expect(cellColor(tester, categoryIdDining), AppColors.goldAccent);
    expect(cellColor(tester, categoryIdShopping), AppColors.inkSecondary);

    // 2. no clock rule -> recent frequency picks 购物.
    await tester.pumpWidget(harness(
      now: noRule,
      transactions: [
        _spend(categoryIdShopping, noRule.subtract(const Duration(days: 1))),
        _spend(categoryIdShopping, noRule.subtract(const Duration(days: 2))),
        _spend(categoryIdTransport, noRule.subtract(const Duration(days: 3))),
      ],
    ));
    await tester.pumpAndSettle();
    expect(cellColor(tester, categoryIdShopping), AppColors.goldAccent);

    // 3. no clock rule and no history -> nothing selected.
    await tester.pumpWidget(harness(now: noRule));
    await tester.pumpAndSettle();
    for (final id in <String>[categoryIdDining, categoryIdShopping]) {
      expect(cellColor(tester, id), AppColors.inkSecondary);
    }
  });

  testWidgets('lunch pattern hint still fires (weekday lunch, ~15)', (tester) async {
    final mondayLunch = DateTime(2026, 9, 14, 12, 0); // Monday 12:00
    await tester.pumpWidget(harness(now: mondayLunch));
    await tester.pumpAndSettle();

    // ¥15 -> 1500 cents, the lunch-pattern anchor.
    await tapKey(tester, '1');
    await tapKey(tester, '5');
    expect(find.text('这是午餐吗？'), findsOneWidget);

    await tester.tap(find.text('是'));
    await tester.pumpAndSettle();
    expect(cellColor(tester, categoryIdDining), AppColors.goldAccent);
  });

  testWidgets('tapping a cell overrides the smart default', (tester) async {
    await tester.pumpWidget(harness(now: midday));
    await tester.pumpAndSettle();
    expect(cellColor(tester, categoryIdDining), AppColors.goldAccent);

    await tester.tap(find.byKey(Key('category_cell_$categoryIdGift')));
    await tester.pumpAndSettle();
    expect(cellColor(tester, categoryIdGift), AppColors.goldAccent);
    expect(cellColor(tester, categoryIdDining), AppColors.inkSecondary);
  });

  testWidgets('budget link row: exists, reads 记这笔后, tracks the amount',
      (tester) async {
    final budget = BudgetMonth(
      id: 'b-2026-09',
      yearMonth: '2026-09',
      incomeCents: 560000,
      savingsTargetCents: 200000,
      createdAt: midday,
      updatedAt: midday,
    );
    await tester.pumpWidget(harness(now: midday, budget: budget));
    await tester.pumpAndSettle();

    // Retained capability: the row exists and carries the agreed copy.
    expect(find.textContaining('记这笔后'), findsOneWidget);
    final baseline = linkRowText(tester);

    final snapshot = BudgetEngine.compute(
      budget: budget,
      transactions: const <Transaction>[],
      now: midday,
    );
    final before = BudgetEngine.todayRemainingCents(
      todayQuotaCents: snapshot.todayQuotaCents!,
      todaySpentCents: snapshot.todaySpentCents,
    );
    expect(baseline, contains('记这笔后，今天还能花 ¥${money(before)}'));

    // Keying an amount updates the projection (¥15 -> 1500 cents).
    await tapKey(tester, '1');
    await tapKey(tester, '5');
    final after = linkRowText(tester);
    final projected = BudgetEngine.todayRemainingCents(
      todayQuotaCents: snapshot.todayQuotaCents!,
      todaySpentCents: snapshot.todaySpentCents + 1500,
    );
    expect(after, isNot(baseline), reason: 'the row must track the amount');
    expect(after, contains('记这笔后，今天还能花 ¥${money(projected)}'));
  });

  testWidgets('budget link row: income mode raises the allowance, never deducts',
      (tester) async {
    final budget = BudgetMonth(
      id: 'b-2026-09',
      yearMonth: '2026-09',
      incomeCents: 560000,
      savingsTargetCents: 200000,
      createdAt: midday,
      updatedAt: midday,
    );
    await tester.pumpWidget(harness(now: midday, budget: budget));
    await tester.pumpAndSettle();

    final snapshot = BudgetEngine.compute(
      budget: budget,
      transactions: const <Transaction>[],
      now: midday,
    );

    // Same amount under both modes: expense must drop it, income must raise it.
    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    await tapKey(tester, '1');
    await tapKey(tester, '5');

    final asIncome = BudgetEngine.projectedTodayRemainingCents(
      snapshot: snapshot,
      amountCents: 1500,
      isIncome: true,
    )!;
    final asExpense = BudgetEngine.projectedTodayRemainingCents(
      snapshot: snapshot,
      amountCents: 1500,
      isIncome: false,
    )!;
    expect(asIncome, greaterThan(asExpense),
        reason: 'an income entry must not be projected as an expense');
    expect(linkRowText(tester),
        contains('记这笔后，今天还能花 ¥${money(asIncome)}'));
  });

  testWidgets('typography: amount and key numbers use Playfair, symbols sans',
      (tester) async {
    await tester.pumpWidget(harness(now: midday));
    await tester.pumpAndSettle();

    final amount = tester
        .widgetList<Text>(find.byType(Text))
        .firstWhere(
          (t) =>
              t.style?.fontFamily == 'PlayfairDisplay' &&
              t.style?.fontSize == AppFont.amountEntry,
        )
        .style!;
    expect(amount.fontFamily, 'PlayfairDisplay');
    expect(amount.fontSize, AppFont.amountEntry);
    expect(amount.fontWeight, FontWeight.w600);

    final digit = keyStyle(tester, '9');
    expect(digit.fontFamily, 'PlayfairDisplay');
    expect(digit.fontSize, AppFont.keyNumber);
    expect(digit.fontWeight, FontWeight.w600);

    final dot = keyStyle(tester, '.');
    expect(dot.fontFamily, isNot('PlayfairDisplay'));
    expect(dot.fontSize, AppFont.keySymbol);
  });

  testWidgets('confirm key: solid gold when armed, quiet outline when empty',
      (tester) async {
    await tester.pumpWidget(harness(now: midday));
    await tester.pumpAndSettle();

    BoxDecoration confirmDecoration() => tester
        .widget<AnimatedContainer>(
          find.descendant(
            of: find.byKey(const Key('confirm_cta')),
            matching: find.byType(AnimatedContainer),
          ),
        )
        .decoration! as BoxDecoration;

    // Empty amount: no filled block, just a hairline outline.
    var deco = confirmDecoration();
    expect(deco.color, Colors.transparent);
    expect((deco.border! as Border).top.color, AppColors.hairline);
    expect(deco.gradient, isNull);

    // With an amount it becomes the page's one solid gold action.
    await tapKey(tester, '1');
    deco = confirmDecoration();
    expect(deco.color, AppColors.goldAccent);
    expect((deco.border! as Border).top.color, AppColors.goldAccent);
    expect(
      tester.getSize(find.byKey(const Key('confirm_cta'))).height,
      greaterThanOrEqualTo(48),
    );
  });

  testWidgets('top bar keeps back + expense/income switch, peer entries gone',
      (tester) async {
    await tester.pumpWidget(harness(now: midday));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('quick_back')), findsOneWidget);
    // T-12c Part A: assets/stats are peer tabs and the review page is removed,
    // so the speed-entry top bar carries no secondary-page entries.
    expect(find.byKey(const Key('quick_review')), findsNothing);
    expect(find.byKey(const Key('quick_assets')), findsNothing);
    expect(find.byKey(const Key('quick_stats')), findsNothing);
    // Expense/income switch lives in the top bar (default expense).
    expect(find.text('支出'), findsOneWidget);
    expect(find.text('收入'), findsOneWidget);
  });

  testWidgets('reduce-motion: no scale animation, chip switches instantly',
      (tester) async {
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue);

    await tester.pumpWidget(harness(now: midday));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(TouchedScale),
        matching: find.byType(ScaleTransition),
      ),
      findsNothing,
    );
    for (final AnimatedContainer box in tester.widgetList<AnimatedContainer>(
      find.descendant(
        of: find.byKey(const Key('category_grid')),
        matching: find.byType(AnimatedContainer),
      ),
    )) {
      expect(box.duration, Duration.zero);
    }
  });
}
