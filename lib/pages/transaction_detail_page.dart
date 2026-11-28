import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app.dart';
import '../data/app_database.dart';
import '../domain/models.dart';
import '../ui/category_icons.dart';
import '../ui/money_format.dart';
import '../ui/motion.dart';
import '../ui/tokens.dart';
import 'ledger_page.dart';

/// One record, read as a page rather than a bottom sheet.
///
/// The ledger row opens this; 编辑 hands off to the shared edit sheet and the
/// page rebuilds from the repository stream, so the figure never goes stale.
class TransactionDetailPage extends ConsumerWidget {
  const TransactionDetailPage({
    super.key,
    required this.transactionId,
    required this.categories,
  });

  final String transactionId;
  final List<Category> categories;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(transactionRepositoryProvider);
    return Scaffold(
      body: SafeArea(
        child: StreamBuilder<List<Transaction>>(
          stream: repo.watchAll(),
          builder: (context, snapshot) {
            final rows = snapshot.data ?? const <Transaction>[];
            Transaction? tx;
            for (final row in rows) {
              if (row.id == transactionId) {
                tx = row;
                break;
              }
            }
            return Column(
              children: [
                _TopBar(),
                Expanded(
                  child: tx == null
                      ? const Center(
                          child: Text(
                            '这条记录已删除',
                            style: TextStyle(
                              fontFamily: AppFont.sansFamily,
                              fontSize: 14,
                              color: AppColors.inkSecondary,
                            ),
                          ),
                        )
                      : _Body(transaction: tx, categories: categories),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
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
              key: const Key('record_detail_back'),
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
              '记录',
              style: TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: 15,
                height: 20 / 15,
                fontWeight: FontWeight.w500,
                color: AppColors.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.transaction, required this.categories});

  final Transaction transaction;
  final List<Category> categories;

  Category? get _category {
    for (final c in categories) {
      if (c.id == transaction.categoryId) return c;
    }
    return null;
  }

  bool get _isIncome => transaction.type == TransactionType.income;

  String get _title {
    final merchant = transaction.merchant?.trim() ?? '';
    if (merchant.isNotEmpty) return merchant;
    final note = transaction.note?.trim() ?? '';
    if (note.isNotEmpty) return note;
    return _category?.name ?? '未分类';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final at = transaction.occurredAt;
    final time =
        '${at.year}-${at.month.toString().padLeft(2, '0')}-'
        '${at.day.toString().padLeft(2, '0')} '
        '${at.hour.toString().padLeft(2, '0')}:'
        '${at.minute.toString().padLeft(2, '0')}';
    final note = transaction.note?.trim() ?? '';

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.analysisPadH,
        AppSpacing.analysisTop,
        AppSpacing.analysisPadH,
        AppSpacing.analysisTail,
      ),
      children: [
        Text(
          _isIncome ? '收入金额' : '支出金额',
          style: const TextStyle(
            fontFamily: AppFont.sansFamily,
            fontSize: AppFont.smallLine,
            height: 16 / 12,
            color: AppColors.inkSecondary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          MoneyFormat.yuan(transaction.amountCents),
          key: const Key('record_detail_amount'),
          maxLines: 1,
          style: TextStyle(
            fontFamily: AppFont.numberFamily,
            fontSize: 44,
            height: 52 / 44,
            fontWeight: FontWeight.w600,
            color: _isIncome ? AppColors.semanticIncome : AppColors.ink,
            fontFeatures: AppFont.tabularFigures,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _title,
          style: const TextStyle(
            fontFamily: AppFont.sansFamily,
            fontSize: 15,
            height: 22 / 15,
            fontWeight: FontWeight.w500,
            color: AppColors.ink,
          ),
        ),
        const SizedBox(height: AppSpacing.analysisSectionGap),
        const Divider(height: 1, thickness: 1, color: AppColors.hairline),
        _Row(
          icon: CategoryIcons.forName(_category?.icon),
          label: '类别',
          value: _category?.name ?? '未分类',
        ),
        _Row(icon: Icons.schedule, label: '时间', value: time),
        _Row(
          icon: _isIncome ? Icons.south_west : Icons.north_east,
          label: '类型',
          value: _isIncome ? '收入' : '支出',
        ),
        _Row(icon: Icons.notes, label: '备注', value: note.isEmpty ? '无' : note),
        const SizedBox(height: AppSpacing.analysisSectionGap),
        SizedBox(
          height: 44,
          child: TouchedScale(
            pressedScale: 0.98,
            onTap: () => showLedgerEditSheet(
              context,
              transaction: transaction,
              categories: categories,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadius.recordPill),
                border: Border.all(color: AppColors.goldLine),
              ),
              child: const Center(
                child: Text(
                  '编辑',
                  key: Key('record_detail_edit'),
                  style: TextStyle(
                    fontFamily: AppFont.sansFamily,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: AppColors.goldAccent,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: TextButton(
            key: const Key('record_detail_delete'),
            onPressed: () => _confirmDelete(context, ref),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.semanticExpense,
              textStyle: const TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: 13,
              ),
            ),
            child: const Text('删除这笔记录'),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除这笔记录？'),
        content: const Text('删除后不再出现在明细与统计中（数据库保留墓碑行）。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('record_detail_delete_confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(transactionRepositoryProvider).softDelete(transaction.id);
    if (!context.mounted) return;
    Navigator.of(context).pop();
  }
}

/// Label + value row with a leading icon column, hairline bottom.
class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.hairline)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 20,
            child: Icon(icon, size: 18, color: AppColors.inkSecondary),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 48,
            child: Text(
              label,
              style: const TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: AppFont.smallLine,
                height: 18 / 12,
                color: AppColors.inkSecondary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: 14,
                height: 20 / 14,
                color: AppColors.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
