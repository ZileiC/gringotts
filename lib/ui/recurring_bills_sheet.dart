import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app.dart';
import '../data/app_database.dart';
import '../data/repositories/recurring_bill_repository.dart';
import '../domain/models.dart';
import '../services/recurring_bill_service.dart';
import 'tokens.dart';

/// Modal sheet for recurring bills and subscriptions management (T-19).
class RecurringBillsSheet extends ConsumerStatefulWidget {
  const RecurringBillsSheet({super.key});

  @override
  ConsumerState<RecurringBillsSheet> createState() =>
      _RecurringBillsSheetState();
}

class _RecurringBillsSheetState extends ConsumerState<RecurringBillsSheet> {
  bool _showAddForm = false;
  final _nameCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _dayCtrl = TextEditingController();
  RecurringPeriod _period = RecurringPeriod.monthly;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _amountCtrl.dispose();
    _dayCtrl.dispose();
    super.dispose();
  }

  String _formatMoney(int cents) {
    if (cents % 100 == 0) return (cents ~/ 100).toString();
    if (cents % 10 == 0) return (cents / 100).toStringAsFixed(1);
    return (cents / 100).toStringAsFixed(2);
  }

  Future<void> _submitAdd() async {
    final name = _nameCtrl.text.trim();
    final amountText = _amountCtrl.text.trim();
    if (name.isEmpty || amountText.isEmpty) return;

    final parsedAmount = double.tryParse(amountText);
    if (parsedAmount == null || parsedAmount <= 0) return;
    final amountCents = (parsedAmount * 100).round();

    final dayText = _dayCtrl.text.trim();
    final billingDay = int.tryParse(dayText);

    final repo = ref.read(recurringBillRepositoryProvider);
    await repo.create(
      name: name,
      amountCents: amountCents,
      period: _period,
      billingDay: billingDay,
      autoDetected: false,
    );

    _nameCtrl.clear();
    _amountCtrl.clear();
    _dayCtrl.clear();
    setState(() => _showAddForm = false);
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(recurringBillRepositoryProvider);
    final txRepo = ref.watch(transactionRepositoryProvider);
    final recurringService = ref.watch(recurringBillServiceProvider);

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollCtrl) {
        return StreamBuilder<List<RecurringBill>>(
          stream: repo.watchAll(),
          builder: (context, billSnap) {
            final bills = billSnap.data ?? const <RecurringBill>[];
            final monthlyTotal = RecurringBillService.monthlyTotalCents(bills);

            return StreamBuilder<List<Transaction>>(
              stream: txRepo.watchAll(),
              builder: (context, txSnap) {
                final txs = txSnap.data ?? const <Transaction>[];
                final candidates = recurringService.detectCandidates(
                  transactions: txs,
                  existingBills: bills,
                );

                return Container(
                  color: AppColors.overlay,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: ListView(
                    controller: scrollCtrl,
                    children: [
                      const SizedBox(height: 12),
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppColors.hairline,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Header
                      Row(
                        children: [
                          const Text(
                            '周期账单与固定支出',
                            style: TextStyle(
                              fontFamily: 'NotoSerifSC',
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                              color: AppColors.ink,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            key: const Key('add_recurring_bill_toggle'),
                            icon: Icon(
                              _showAddForm ? Icons.close : Icons.add,
                              color: AppColors.goldAccent,
                            ),
                            onPressed: () => setState(
                              () => _showAddForm = !_showAddForm,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      // Monthly summary card
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(AppRadius.l),
                          border: Border.all(color: AppColors.hairline),
                        ),
                        child: Row(
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '月均固定支出',
                                  style: TextStyle(
                                    fontFamily: AppFont.sansFamily,
                                    fontSize: 12,
                                    color: AppColors.inkSecondary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '¥ ${_formatMoney(monthlyTotal)}',
                                  style: const TextStyle(
                                    fontFamily: 'PlayfairDisplay',
                                    fontSize: 24,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.goldAccent,
                                  ),
                                ),
                              ],
                            ),
                            const Spacer(),
                            Text(
                              '共 ${bills.where((b) => b.isActive).length} 笔生效中',
                              style: const TextStyle(
                                fontFamily: AppFont.sansFamily,
                                fontSize: 13,
                                color: AppColors.inkSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Add form
                      if (_showAddForm) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: AppColors.elevated,
                            borderRadius: BorderRadius.circular(AppRadius.l),
                            border: Border.all(color: AppColors.goldAccent),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '添加周期账单',
                                style: TextStyle(
                                  fontFamily: 'NotoSerifSC',
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.ink,
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                key: const Key('recurring_name_input'),
                                controller: _nameCtrl,
                                style: const TextStyle(color: AppColors.ink),
                                decoration: const InputDecoration(
                                  labelText: '名称 如 视频会员 / 房租',
                                  labelStyle: TextStyle(
                                    color: AppColors.inkSecondary,
                                  ),
                                  enabledBorder: UnderlineInputBorder(
                                    borderSide: BorderSide(
                                      color: AppColors.hairline,
                                    ),
                                  ),
                                  focusedBorder: UnderlineInputBorder(
                                    borderSide: BorderSide(
                                      color: AppColors.goldAccent,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      key: const Key('recurring_amount_input'),
                                      controller: _amountCtrl,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                      style: const TextStyle(
                                        color: AppColors.ink,
                                      ),
                                      decoration: const InputDecoration(
                                        labelText: '金额 (元)',
                                        labelStyle: TextStyle(
                                          color: AppColors.inkSecondary,
                                        ),
                                        enabledBorder: UnderlineInputBorder(
                                          borderSide: BorderSide(
                                            color: AppColors.hairline,
                                          ),
                                        ),
                                        focusedBorder: UnderlineInputBorder(
                                          borderSide: BorderSide(
                                            color: AppColors.goldAccent,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: TextField(
                                      key: const Key('recurring_day_input'),
                                      controller: _dayCtrl,
                                      keyboardType: TextInputType.number,
                                      style: const TextStyle(
                                        color: AppColors.ink,
                                      ),
                                      decoration: const InputDecoration(
                                        labelText: '扣款日 (1-31)',
                                        labelStyle: TextStyle(
                                          color: AppColors.inkSecondary,
                                        ),
                                        enabledBorder: UnderlineInputBorder(
                                          borderSide: BorderSide(
                                            color: AppColors.hairline,
                                          ),
                                        ),
                                        focusedBorder: UnderlineInputBorder(
                                          borderSide: BorderSide(
                                            color: AppColors.goldAccent,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  const Text(
                                    '周期: ',
                                    style: TextStyle(
                                      color: AppColors.inkSecondary,
                                    ),
                                  ),
                                  ChoiceChip(
                                    label: const Text('每月'),
                                    selected:
                                        _period == RecurringPeriod.monthly,
                                    onSelected: (_) => setState(
                                      () => _period = RecurringPeriod.monthly,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  ChoiceChip(
                                    label: const Text('每周'),
                                    selected: _period == RecurringPeriod.weekly,
                                    onSelected: (_) => setState(
                                      () => _period = RecurringPeriod.weekly,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  ChoiceChip(
                                    label: const Text('每年'),
                                    selected: _period == RecurringPeriod.yearly,
                                    onSelected: (_) => setState(
                                      () => _period = RecurringPeriod.yearly,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              SizedBox(
                                width: double.infinity,
                                child: ElevatedButton(
                                  key: const Key('save_recurring_bill_btn'),
                                  onPressed: _submitAdd,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppColors.goldAccent,
                                    foregroundColor: AppColors.canvas,
                                  ),
                                  child: const Text('保存'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      // Detected candidates section
                      if (candidates.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        const Text(
                          '智能识别的疑似周期扣款',
                          style: TextStyle(
                            fontFamily: 'NotoSerifSC',
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final c in candidates)
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.goldContainer,
                              borderRadius:
                                  BorderRadius.circular(AppRadius.l),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        c.name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.ink,
                                        ),
                                      ),
                                      Text(
                                        '¥${_formatMoney(c.amountCents)} / 每月'
                                        '${c.suggestedBillingDay != null ? ' · 每月 ${c.suggestedBillingDay} 日' : ''}'
                                        ' · 已出现 ${c.occurrenceCount} 次',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppColors.onGoldContainer,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                OutlinedButton(
                                  onPressed: () async {
                                    await recurringService.registerCandidate(c);
                                  },
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppColors.goldAccent,
                                    side: const BorderSide(
                                      color: AppColors.goldAccent,
                                    ),
                                  ),
                                  child: const Text('登记'),
                                ),
                              ],
                            ),
                          ),
                      ],

                      // Bills list
                      const SizedBox(height: 20),
                      const Text(
                        '全部周期账单',
                        style: TextStyle(
                          fontFamily: 'NotoSerifSC',
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),

                      if (bills.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 24),
                          child: Center(
                            child: Text(
                              '暂未登记周期账单\n点击右上角 + 可手动添加，或记账满两个月自动识别',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: AppColors.inkSecondary,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        )
                      else
                        for (final bill in bills)
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius:
                                  BorderRadius.circular(AppRadius.l),
                              border: Border.all(color: AppColors.hairline),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        bill.name,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w500,
                                          fontSize: 15,
                                          color: bill.isActive
                                              ? AppColors.ink
                                              : AppColors.inkSecondary,
                                          decoration: bill.isActive
                                              ? null
                                              : TextDecoration.lineThrough,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '¥${_formatMoney(bill.amountCents)} · ${_periodLabel(bill.period)}'
                                        '${bill.billingDay != null ? ' · 每月 ${bill.billingDay} 日' : ''}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppColors.inkSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Switch(
                                  value: bill.isActive,
                                  activeThumbColor: AppColors.goldAccent,
                                  onChanged: (val) =>
                                      repo.toggleActive(bill.id, val),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 20,
                                    color: AppColors.inkSecondary,
                                  ),
                                  onPressed: () => repo.softDelete(bill.id),
                                ),
                              ],
                            ),
                          ),
                      const SizedBox(height: 32),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  String _periodLabel(RecurringPeriod period) => switch (period) {
        RecurringPeriod.monthly => '每月',
        RecurringPeriod.weekly => '每周',
        RecurringPeriod.yearly => '每年',
        RecurringPeriod.daily => '每日',
      };
}
