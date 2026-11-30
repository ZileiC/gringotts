import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app.dart';
import '../data/app_database.dart';
import '../data/repositories/repositories.dart';
import '../domain/models.dart';
import '../domain/seed_ids.dart';
import '../services/budget_engine.dart';
import '../services/smart_parser.dart';
import '../services/smart_prefill.dart';
import '../ui/category_icons.dart';
import '../ui/motion.dart';
import '../ui/tokens.dart';

/// Speed-entry page (T-11, DESIGN_MAIN section 4): B+C hybrid.
///
/// Two inputs (project name + keypad amount), a 3x3 always-visible category
/// grid and a redesigned 4x3 keypad. It is the analysis page's child (T-12c):
/// pushed from the shell's 记一笔 button, with a back action returning to it.
///
/// T-12c Part B: the confirm key writes a formal record directly
/// (`is_draft = false`), so the entry lands in statistics / budget / ledger
/// immediately. The draft pipeline was abolished; category selection is
/// optional and never blocks the record.
class QuickEntryPage extends ConsumerStatefulWidget {
  const QuickEntryPage({super.key, this.now});

  /// Injectable clock (tests pin time-of-day prefill deterministically).
  final DateTime Function()? now;

  @override
  ConsumerState<QuickEntryPage> createState() => _QuickEntryPageState();
}

class _QuickEntryPageState extends ConsumerState<QuickEntryPage> {
  final TextEditingController _nameController = TextEditingController();
  String _name = '';
  String _input = '';
  String? _manualCategoryId;
  bool _lunchHintVisible = false;
  bool _isIncome = false;
  final FocusNode _focusNode = FocusNode();

  TransactionRepository get _txRepo => ref.read(transactionRepositoryProvider);

  DateTime _now() => widget.now?.call() ?? DateTime.now();

  /// Amount is parsed with the shared parser so `.5` / `15.5` behave exactly
  /// as they did in the old mixed-input line.
  int? get _amountCents {
    if (_input.isEmpty) return null;
    return SmartParser.parse(_input, history: const []).amountCents;
  }

  bool get _showClear {
    final amount = _amountCents;
    return amount != null && amount > 0;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onKey(String key) {
    setState(() {
      switch (key) {
        case 'backspace':
          if (_input.isNotEmpty) {
            _input = _input.substring(0, _input.length - 1);
          }
        case '.':
          if (!_input.contains('.')) _input += '.';
        default:
          if (_input.length < 10) _input += key;
      }
      _updateLunchHint();
    });
  }

  void _clearAmount() {
    setState(() {
      _input = '';
      _lunchHintVisible = false;
    });
  }

  void _updateLunchHint() {
    final amount = _amountCents;
    if (amount == null || _isIncome) {
      _lunchHintVisible = false;
      return;
    }
    _lunchHintVisible = LunchPattern.matches(now: _now(), amountCents: amount);
  }

  /// Effective category for the current inputs (see [QuickEntryDefaults]).
  String? _effectiveCategoryId(List<Transaction> transactions, DateTime now) {
    final history = _historyEntries(transactions);
    final trimmedName = _name.trim();
    final nameSuggestion = trimmedName.isEmpty
        ? null
        : SmartParser.parse(trimmedName, history: history).categoryId;
    final ranked = HighFrequencyCategories.ranked(
      transactions.map(
        (t) => (categoryId: t.categoryId, occurredAt: t.occurredAt),
      ),
      now: now,
    );
    return QuickEntryDefaults.resolve(
      explicitId: _manualCategoryId,
      nameSuggestionId: nameSuggestion,
      // Income mode carries no time-of-day prefill (management addendum).
      timeDefaultId: _isIncome
          ? null
          : TimeOfDayDefaults.defaultCategoryId(now),
      topFrequencyId: ranked.isEmpty ? null : ranked.first,
    );
  }

  List<MerchantHistoryEntry> _historyEntries(List<Transaction> transactions) {
    final seen = <String>{};
    final entries = <MerchantHistoryEntry>[];
    for (final t in transactions) {
      final merchant = t.merchant;
      if (merchant == null || merchant.isEmpty) continue;
      if (seen.add(merchant)) {
        entries.add(MerchantHistoryEntry(merchant, t.categoryId));
      }
    }
    return entries;
  }

  Future<void> _confirm(String? categoryId) async {
    final amount = _amountCents;
    if (amount == null || amount <= 0) return;

    final trimmedName = _name.trim();
    await _txRepo.create(
      amountCents: amount,
      type: _isIncome ? TransactionType.income : TransactionType.expense,
      categoryId: categoryId,
      merchant: trimmedName.isEmpty ? null : trimmedName,
      occurredAt: _now(),
      isDraft: false,
      source: TransactionSource.manual,
    );

    if (mounted) {
      final display = amount % 100 == 0
          ? (amount ~/ 100).toString()
          : (amount / 100).toStringAsFixed(2);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${_isIncome ? '已入账' : '已记'} ¥$display'),
          duration: const Duration(seconds: 1),
          // Floating with a bottom inset so it never covers the confirm key.
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(
            AppSpacing.m,
            0,
            AppSpacing.m,
            AppSpacing.snackBarCtaInset,
          ),
        ),
      );
    }
    setState(() {
      _input = '';
      _name = '';
      _nameController.clear();
      _manualCategoryId = null;
      _lunchHintVisible = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return KeyboardListener(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        // The keypad owns the bottom of this page; letting the system keyboard
        // resize the body would drag it upward, which is the bug the owner
        // reported twice. The name field sits at the top, so nothing is hidden.
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          child: StreamBuilder<List<Transaction>>(
            stream: ref.watch(transactionRepositoryProvider).watchAll(),
            builder: (context, txSnapshot) {
              final transactions = txSnapshot.data ?? const <Transaction>[];
              return StreamBuilder<BudgetMonth?>(
                stream: ref
                    .watch(budgetRepositoryProvider)
                    .watchByMonth(BudgetEngine.monthKey(_now())),
                builder: (context, budgetSnapshot) {
                  final budget = budgetSnapshot.data;
                  return StreamBuilder<List<Category>>(
                    stream: ref.watch(categoryRepositoryProvider).watchAll(),
                    builder: (context, catSnapshot) {
                      final categories = catSnapshot.data ?? const <Category>[];
                      return _buildBody(
                        context,
                        transactions,
                        budget,
                        categories,
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    List<Transaction> transactions,
    BudgetMonth? budget,
    List<Category> categories,
  ) {
    final now = _now();
    final amount = _amountCents;
    final effectiveId = _effectiveCategoryId(transactions, now);

    return Column(
      children: [
        _TopBar(
          isIncome: _isIncome,
          onModeChanged: (income) => setState(() {
            _isIncome = income;
            _updateLunchHint();
          }),
        ),
        Expanded(
          child: Column(
            children: [
              // Content hugs its own height: no distributed white space, so the
              // grid sits right above the keypad and the leftover height stays
              // at the bottom as thumb room instead of opening a gap mid-page.
              Expanded(
                child: SingleChildScrollView(
                  physics: const InertialScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.entryPagePadH,
                    AppSpacing.entryPagePadV,
                    AppSpacing.entryPagePadH,
                    AppSpacing.s,
                  ),
                  child: _Entrance(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _NameField(
                          controller: _nameController,
                          onChanged: (value) => setState(() => _name = value),
                        ),
                        const SizedBox(height: 16),
                        _AmountRow(
                          input: _input,
                          isIncome: _isIncome,
                          overLimit:
                              budget != null &&
                              !_isIncome &&
                              (amount ?? 0) >
                                  _todayRemaining(transactions, budget, now),
                          showClear: _showClear,
                          onClear: _clearAmount,
                        ),
                        const SizedBox(height: 12),
                        if (budget != null)
                          _BudgetLinkRow(
                            budget: budget,
                            transactions: transactions,
                            amountCents: amount ?? 0,
                            now: now,
                            isIncome: _isIncome,
                          ),
                        if (budget != null) const SizedBox(height: 16),
                        _CategoryGrid(
                          categories: categories,
                          selectedId: effectiveId,
                          onSelected: (id) =>
                              setState(() => _manualCategoryId = id),
                        ),
                        if (_lunchHintVisible)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: _LunchHint(
                              onConfirm: () => setState(
                                () => _manualCategoryId = categoryIdDining,
                              ),
                            ),
                          ),
                        const SizedBox(height: 16),
                        _Keypad(onKey: _onKey),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        _ConfirmBar(
          enabled: amount != null && amount > 0,
          onPressed: () => _confirm(effectiveId),
        ),
      ],
    );
  }

  /// Today's remaining allowance for the red-number check; 0 when unknown.
  int _todayRemaining(
    List<Transaction> transactions,
    BudgetMonth budget,
    DateTime now,
  ) {
    final snapshot = BudgetEngine.compute(
      budget: budget,
      transactions: transactions,
      now: now,
    );
    return snapshot.todayRemainingCents ?? 0;
  }

  void _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    final key = event.logicalKey;
    final digitKeys = <LogicalKeyboardKey, String>{
      LogicalKeyboardKey.digit0: '0',
      LogicalKeyboardKey.digit1: '1',
      LogicalKeyboardKey.digit2: '2',
      LogicalKeyboardKey.digit3: '3',
      LogicalKeyboardKey.digit4: '4',
      LogicalKeyboardKey.digit5: '5',
      LogicalKeyboardKey.digit6: '6',
      LogicalKeyboardKey.digit7: '7',
      LogicalKeyboardKey.digit8: '8',
      LogicalKeyboardKey.digit9: '9',
      LogicalKeyboardKey.numpad0: '0',
      LogicalKeyboardKey.numpad1: '1',
      LogicalKeyboardKey.numpad2: '2',
      LogicalKeyboardKey.numpad3: '3',
      LogicalKeyboardKey.numpad4: '4',
      LogicalKeyboardKey.numpad5: '5',
      LogicalKeyboardKey.numpad6: '6',
      LogicalKeyboardKey.numpad7: '7',
      LogicalKeyboardKey.numpad8: '8',
      LogicalKeyboardKey.numpad9: '9',
    };
    if (digitKeys.containsKey(key)) {
      _onKey(digitKeys[key]!);
    } else if (key == LogicalKeyboardKey.period ||
        key == LogicalKeyboardKey.numpadDecimal) {
      _onKey('.');
    } else if (key == LogicalKeyboardKey.backspace) {
      _onKey('backspace');
    } else if (key == LogicalKeyboardKey.escape) {
      _clearAmount();
    } else if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _confirm(_effectiveCategoryId(const <Transaction>[], _now()));
    }
  }
}

/// Top bar: back + title + expense/income switch.
class _TopBar extends StatelessWidget {
  const _TopBar({required this.isIncome, required this.onModeChanged});

  final bool isIncome;
  final ValueChanged<bool> onModeChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: AppSpacing.analysisTopBar,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.analysisPadH,
        ),
        child: Row(
          children: [
            GestureDetector(
              key: const Key('quick_back'),
              onTap: () => Navigator.of(context).maybePop(),
              behavior: HitTestBehavior.opaque,
              child: const SizedBox(
                width: 36,
                height: 44,
                child: Icon(Icons.arrow_back, size: 18, color: AppColors.ink),
              ),
            ),
            const SizedBox(width: 8),
            const Text(
              '记一笔',
              style: TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: 15,
                height: 20 / 15,
                fontWeight: FontWeight.w500,
                color: AppColors.ink,
              ),
            ),
            const Spacer(),
            // T-12c: assets/stats are peer tabs now and the review page is gone,
            // so the top bar keeps only the expense/income switch.
            _ModePill(isIncome: isIncome, onChanged: onModeChanged),
          ],
        ),
      ),
    );
  }
}

/// Expense / income segmented pill: one hairline track, gold for the active
/// half, in the analysis-page language.
class _ModePill extends StatelessWidget {
  const _ModePill({required this.isIncome, required this.onChanged});

  final bool isIncome;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 34,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.recordPill),
        border: Border.all(color: AppColors.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _half(label: '支出', on: !isIncome, onTap: () => onChanged(false)),
          _half(label: '收入', on: isIncome, onTap: () => onChanged(true)),
        ],
      ),
    );
  }

  Widget _half({
    required String label,
    required bool on,
    required VoidCallback onTap,
  }) {
    return TouchedScale(
      pressedScale: 0.97,
      onTap: onTap,
      child: Container(
        height: 34,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: on ? AppColors.goldContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.recordPill),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: AppFont.sansFamily,
            fontSize: 13,
            height: 18 / 13,
            fontWeight: on ? FontWeight.w500 : FontWeight.w400,
            color: on ? AppColors.goldAccent : AppColors.inkSecondary,
          ),
        ),
      ),
    );
  }
}

/// Project-name input (the parser's new home; amount lives on the keypad).
class _NameField extends StatefulWidget {
  const _NameField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  State<_NameField> createState() => _NameFieldState();
}

class _NameFieldState extends State<_NameField> {
  final FocusNode _focus = FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() => _focused = _focus.hasFocus));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // No box: a single rule under the text, gold while editing. The theme's
    // outline input border is inherited by every field, so it is disabled here
    // explicitly rather than fought with padding.
    return Container(
      padding: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: _focused ? AppColors.goldAccent : AppColors.hairline,
            width: _focused ? 1.5 : 1,
          ),
        ),
      ),
      child: TextField(
        key: const Key('entry_name'),
        controller: widget.controller,
        focusNode: _focus,
        onChanged: widget.onChanged,
        textInputAction: TextInputAction.done,
        cursorColor: AppColors.goldAccent,
        style: const TextStyle(
          fontFamily: AppFont.sansFamily,
          fontSize: 16,
          height: 24 / 16,
          color: AppColors.ink,
        ),
        decoration: const InputDecoration(
          hintText: '项目名',
          hintStyle: TextStyle(
            fontFamily: AppFont.sansFamily,
            fontSize: 16,
            height: 24 / 16,
            color: AppColors.inkSecondary,
          ),
          filled: false,
          isDense: true,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: EdgeInsets.zero,
        ),
      ),
    );
  }
}

/// The one number the page exists for: `¥` small, digits in Playfair, and the
/// value rolls when a key lands instead of snapping. Over-limit spends turn red.
class _AmountRow extends StatelessWidget {
  const _AmountRow({
    required this.input,
    required this.isIncome,
    required this.overLimit,
    required this.showClear,
    required this.onClear,
  });

  final String input;
  final bool isIncome;
  final bool overLimit;
  final bool showClear;
  final VoidCallback onClear;

  String get _display => input.isEmpty ? '0' : input;

  @override
  Widget build(BuildContext context) {
    final color = overLimit && !isIncome
        ? AppColors.semanticExpense
        : AppColors.ink;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          key: const Key('entry_amount_row'),
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              '\u00a5',
              style: TextStyle(
                fontFamily: 'PlayfairDisplay',
                fontWeight: FontWeight.w600,
                fontSize: AppFont.amountEntry * 0.62,
                color: color,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: AnimatedSwitcher(
                  duration: AppMotion.pressFast,
                  switchInCurve: Curves.easeOutCubic,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.12),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: Text(
                    _display,
                    key: ValueKey<String>(_display),
                    maxLines: 1,
                    style: TextStyle(
                      fontFamily: 'PlayfairDisplay',
                      fontWeight: FontWeight.w600,
                      fontSize: AppFont.amountEntry,
                      height: 1.1,
                      color: color,
                      fontFeatures: AppFont.tabularFigures,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        if (showClear)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('entry_clear'),
              onPressed: onClear,
              style: TextButton.styleFrom(
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(vertical: 4),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: AppColors.inkSecondary,
              ),
              child: const Text(
                '清空',
                style: TextStyle(
                  fontFamily: AppFont.sansFamily,
                  fontSize: AppFont.smallLine,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Budget link: what today's allowance becomes once this entry is recorded.
///
/// The projection follows the entry type: an expense grows 今日已花 (1:1), an
/// income grows 临时收入 I and therefore re-derives Q_d over the days left.
class _BudgetLinkRow extends StatelessWidget {
  const _BudgetLinkRow({
    required this.budget,
    required this.transactions,
    required this.amountCents,
    required this.now,
    required this.isIncome,
  });

  final BudgetMonth budget;
  final List<Transaction> transactions;
  final int amountCents;
  final DateTime now;
  final bool isIncome;

  @override
  Widget build(BuildContext context) {
    final snapshot = BudgetEngine.compute(
      budget: budget,
      transactions: transactions,
      now: now,
    );
    // T-15c: the projection goes through the same derived function the Hero
    // reads (DESIGN_MAIN section 2.2 v2) - one formula, two call sites.
    final after = BudgetEngine.projectedTodayRemainingCents(
      snapshot: snapshot,
      amountCents: amountCents,
      isIncome: isIncome,
    );
    if (after == null) return const SizedBox.shrink();
    // The bar shows how much of today's allowance this one entry eats.
    final remainingBefore = snapshot.todayRemainingCents ?? 0;
    final spentShare = remainingBefore <= 0
        ? 1.0
        : (amountCents / remainingBefore).clamp(0.0, 1.0);
    final negative = after < 0;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.linkRowPadding),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            TextSpan(
              style: const TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: AppFont.smallLine,
                height: 16 / 12,
                color: AppColors.inkSecondary,
              ),
              children: [
                TextSpan(text: negative ? '记这笔后，今天已超 ' : '记这笔后，今天还能花 '),
                TextSpan(
                  text: '\u00a5${_money(negative ? -after : after)}',
                  style: TextStyle(
                    color: negative
                        ? AppColors.semanticExpense
                        : AppColors.goldAccent,
                    fontWeight: FontWeight.w500,
                    fontFeatures: AppFont.tabularFigures,
                  ),
                ),
              ],
            ),
            // T-16 P1: pinned to one line. This row sits between the amount and
            // the keypad; when its copy wrapped it grew and pushed the keypad's
            // bottom row out of the hit-test area.
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(1),
            child: SizedBox(
              height: 2,
              child: Stack(
                children: [
                  Container(color: AppColors.hairline),
                  AnimatedFractionallySizedBox(
                    duration: AppMotion.pressFast,
                    curve: Curves.easeOut,
                    widthFactor: spentShare,
                    alignment: Alignment.centerLeft,
                    child: Container(
                      color: negative
                          ? AppColors.semanticExpense
                          : AppColors.goldAccent,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One entrance for the whole page: fade and a 8dp rise over 240ms. The amount
/// is the first thing that lands, so the eye knows where the number is.
class _Entrance extends StatelessWidget {
  const _Entrance({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: AppMotion.entryReveal,
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, t, built) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - t)),
          child: built,
        ),
      ),
    );
  }
}

/// The nine fixed categories, restored as a 3x3 grid: muscle memory keeps the
/// positions, and the grid fills the space between the amount and the keypad so
/// there is no dead band. No box per cell at rest; only the selected one takes
/// the faint gold plate, which is what keeps nine cells from reading as nine
/// identical cards.
class _CategoryGrid extends StatelessWidget {
  const _CategoryGrid({
    required this.categories,
    required this.selectedId,
    required this.onSelected,
  });

  final List<Category> categories;
  final String? selectedId;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('category_grid'),
      children: [
        for (var row = 0; row < 3; row++) ...[
          if (row > 0) const SizedBox(height: 2),
          Row(
            children: [
              for (var col = 0; col < 3; col++) ...[
                if (col > 0) const SizedBox(width: 2),
                Expanded(
                  child: _CategoryCell(
                    seed: _seedCategories[row * 3 + col],
                    categories: categories,
                    selected: selectedId == _seedCategories[row * 3 + col].id,
                    onTap: () => onSelected(_seedCategories[row * 3 + col].id),
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

/// Icon over label. Rest is air; the selection is a faint gold plate with gold
/// ink, so the grid reads as one quiet block with one lit cell.
class _CategoryCell extends StatelessWidget {
  const _CategoryCell({
    required this.seed,
    required this.categories,
    required this.selected,
    required this.onTap,
  });

  final _SeedCategory seed;
  final List<Category> categories;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final animationsDisabled = MediaQuery.disableAnimationsOf(context);
    String name = seed.name;
    String iconName = seed.icon;
    for (final c in categories) {
      if (c.id == seed.id) {
        name = c.name;
        iconName = c.icon ?? seed.icon;
        break;
      }
    }
    final color = selected ? AppColors.goldAccent : AppColors.inkSecondary;
    return TouchedScale(
      pressedScale: 0.96,
      onTap: onTap,
      child: AnimatedContainer(
        key: Key('category_cell_${seed.id}'),
        duration: animationsDisabled
            ? Duration.zero
            : const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        height: 56,
        decoration: BoxDecoration(
          color: selected ? AppColors.goldContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.m),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(CategoryIcons.forName(iconName), size: 20, color: color),
            const SizedBox(height: 4),
            Text(
              name,
              style: TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: 12,
                height: 16 / 12,
                fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 4x3 keypad: 7 8 9 / 4 5 6 / 1 2 3 / . 0 ⌫ (no C key).
class _Keypad extends StatelessWidget {
  const _Keypad({required this.onKey});

  final ValueChanged<String> onKey;

  static const List<List<String>> _rows = <List<String>>[
    <String>['7', '8', '9'],
    <String>['4', '5', '6'],
    <String>['1', '2', '3'],
    <String>['.', '0', 'backspace'],
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.entryPagePadH),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var row = 0; row < _rows.length; row++) ...[
            if (row > 0) const SizedBox(height: AppSpacing.keypadGapY),
            Row(
              children: [
                for (var col = 0; col < 3; col++) ...[
                  if (col > 0) const SizedBox(width: AppSpacing.keypadGapX),
                  Expanded(
                    child: _KeyButton(
                      value: _rows[row][col],
                      onTap: () => onKey(_rows[row][col]),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// One key. No border and no fill at rest: the digit sits on the canvas, and a
/// faint gold wash fades out on press. Twelve outlined boxes read as a template;
/// bare digits with one shared press feedback read as a keypad.
class _KeyButton extends StatefulWidget {
  const _KeyButton({required this.value, required this.onTap});

  final String value;
  final VoidCallback onTap;

  @override
  State<_KeyButton> createState() => _KeyButtonState();
}

class _KeyButtonState extends State<_KeyButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: AppMotion.pressFast,
  );

  bool get _isDigit => widget.value != '.' && widget.value != 'backspace';

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _handleTap() {
    HapticFeedback.selectionClick();
    _press.forward(from: 1).then((_) => _press.reverse());
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.value == 'backspace' ? '⌫' : widget.value;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return GestureDetector(
      onTap: _handleTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        key: Key('key_${widget.value}'),
        height: AppSpacing.keyHeight,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (!reduceMotion)
              FadeTransition(
                opacity: _press,
                child: Container(
                  decoration: BoxDecoration(
                    color: AppColors.goldContainer,
                    borderRadius: BorderRadius.circular(AppRadius.m),
                  ),
                ),
              ),
            Text(
              label,
              style: _isDigit
                  ? const TextStyle(
                      fontFamily: 'PlayfairDisplay',
                      fontWeight: FontWeight.w600,
                      fontSize: AppFont.keyNumber,
                      color: AppColors.ink,
                      fontFeatures: AppFont.tabularFigures,
                    )
                  : const TextStyle(
                      fontFamily: AppFont.sansFamily,
                      fontSize: AppFont.keySymbol,
                      color: AppColors.inkSecondary,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The page's one primary action: solid gold while it can be pressed, and a
/// quiet hairline outline while there is nothing to record. A disabled button
/// that still looks filled is the reason the old one read as a muddy block.
class _ConfirmBar extends StatelessWidget {
  const _ConfirmBar({required this.enabled, required this.onPressed});

  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.entryPagePadH,
        8,
        AppSpacing.entryPagePadH,
        AppSpacing.s,
      ),
      child: SizedBox(
        key: const Key('confirm_cta'),
        width: double.infinity,
        height: 50,
        child: TouchedScale(
          pressedScale: 0.98,
          onPressHaptic: () => HapticFeedback.mediumImpact(),
          child: AnimatedContainer(
            duration: AppMotion.pressFast,
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              color: enabled ? AppColors.goldAccent : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: enabled ? AppColors.goldAccent : AppColors.hairline,
              ),
            ),
            child: TextButton(
              onPressed: enabled ? onPressed : null,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.onGold,
                disabledForegroundColor: AppColors.inkSecondary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: const TextStyle(
                  fontFamily: AppFont.sansFamily,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                ),
              ),
              child: const Text('记一笔'),
            ),
          ),
        ),
      ),
    );
  }
}

/// Inline lunch pattern hint with one-tap confirm.
class _LunchHint extends StatelessWidget {
  const _LunchHint({required this.onConfirm});

  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.goldContainer,
        borderRadius: BorderRadius.circular(AppRadius.recordPill),
        border: Border.all(color: AppColors.goldLine),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.m,
          vertical: AppSpacing.xs,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '这是午餐吗？',
                style: const TextStyle(
                  fontFamily: AppFont.sansFamily,
                  fontSize: AppFont.smallLine,
                  height: 16 / 12,
                  color: AppColors.ink,
                ),
              ),
            ),
            TextButton(onPressed: onConfirm, child: const Text('是')),
            TextButton(onPressed: () {}, child: const Text('否')),
          ],
        ),
      ),
    );
  }
}

/// Fixed seed order (never re-ordered by frequency - muscle memory).
class _SeedCategory {
  const _SeedCategory(this.id, this.name, this.icon);

  final String id;
  final String name;
  final String icon;
}

const List<_SeedCategory> _seedCategories = <_SeedCategory>[
  _SeedCategory(categoryIdDining, '餐饮', 'restaurant'),
  _SeedCategory(categoryIdTransport, '交通', 'commute'),
  _SeedCategory(categoryIdShopping, '购物', 'shopping_bag'),
  _SeedCategory(categoryIdHousing, '居住', 'home'),
  _SeedCategory(categoryIdEntertainment, '娱乐', 'sports_esports'),
  _SeedCategory(categoryIdStudy, '学习', 'school'),
  _SeedCategory(categoryIdMedical, '医疗', 'medical_services'),
  _SeedCategory(categoryIdGift, '人情', 'redeem'),
  _SeedCategory(categoryIdOther, '其他', 'category'),
];

/// Formats integer cents as yuan, trimming trailing zeros (70004 -> 700.04).
String _money(int cents) {
  final abs = cents.abs();
  final String text;
  if (abs % 100 == 0) {
    text = (abs ~/ 100).toString();
  } else if (abs % 10 == 0) {
    text = (abs / 100).toStringAsFixed(1);
  } else {
    text = (abs / 100).toStringAsFixed(2);
  }
  return text;
}
