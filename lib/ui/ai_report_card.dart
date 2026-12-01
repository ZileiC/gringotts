import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app.dart';
import '../data/app_database.dart';
import '../domain/models.dart';
import '../pages/ai_config_page.dart';
import '../services/ai_providers.dart';
import '../services/ai_report_analysis.dart';
import '../services/recurring_bill_service.dart';
import '../data/repositories/recurring_bill_repository.dart';
import 'line_icons.dart';
import 'recurring_bills_sheet.dart';
import 'tokens.dart';

/// AI periodic report interpretation card for the statistics page (T-19).
///
/// Renders a concise, at most 3-sentence economic insight based on the
/// current chart view (daily / monthly / yearly). Cost-gated and cached.
class AiReportCard extends ConsumerStatefulWidget {
  const AiReportCard({
    super.key,
    required this.scope,
    required this.periodLabel,
  });

  final AiAnalysisScope scope;
  final String periodLabel;

  @override
  ConsumerState<AiReportCard> createState() => _AiReportCardState();
}

class _AiReportCardState extends ConsumerState<AiReportCard> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(aiReportAnalysisProvider.notifier).load(widget.scope);
    });
  }

  @override
  void didUpdateWidget(covariant AiReportCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(aiReportAnalysisProvider.notifier).load(widget.scope);
      });
    }
  }

  String _formatTime(DateTime? dt) {
    if (dt == null) return '';
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  @override
  Widget build(BuildContext context) {
    final reportState = ref.watch(aiReportAnalysisProvider);
    final analysis = reportState.forScope(widget.scope);
    final isBusy = reportState.isBusy(widget.scope);
    final configAsync = ref.watch(aiConfigProvider);
    final isConfigured = configAsync.asData?.value.configured ?? false;

    // Watch transactions and existing bills for recurring detection
    final txRepo = ref.watch(transactionRepositoryProvider);
    final recurringRepo = ref.watch(recurringBillRepositoryProvider);
    final recurringService = ref.watch(recurringBillServiceProvider);

    return StreamBuilder<List<RecurringBill>>(
      stream: recurringRepo.watchAll(),
      builder: (context, billSnap) {
        final existingBills = billSnap.data ?? const <RecurringBill>[];
        return StreamBuilder<List<Transaction>>(
          stream: txRepo.watchAll(),
          builder: (context, txSnap) {
            final allTxs = txSnap.data ?? const <Transaction>[];
            final candidates = recurringService.detectCandidates(
              transactions: allTxs,
              existingBills: existingBills,
            );
            final monthlyFixedCents = RecurringBillService.monthlyTotalCents(
              existingBills,
            );

            return Container(
              key: const Key('stats_ai_report_card'),
              margin: const EdgeInsets.only(top: 8),
              // The statistics page is a ledger, not a stack of cards: the
              // reading sits on the page under a hairline like every other
              // section instead of inside a plate of its own.
              padding: const EdgeInsets.only(top: 14),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.hairline)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Title row
                  Row(
                    children: [
                      const LineTabIconView(
                        icon: LineTabIcon.ai,
                        color: AppColors.goldAccent,
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'AI 图表解读 · ${widget.periodLabel}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'NotoSerifSC',
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                          ),
                        ),
                      ),
                      if (isConfigured && !isBusy)
                        GestureDetector(
                          key: const Key('report_ai_refresh_btn'),
                          onTap: () => ref
                              .read(aiReportAnalysisProvider.notifier)
                              .load(widget.scope, force: true),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 2,
                            ),
                            child: Text(
                              '重新解读',
                              style: TextStyle(
                                fontFamily: AppFont.sansFamily,
                                fontSize: 12,
                                color: AppColors.goldAccent,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Body content
                  if (isBusy)
                    // No spinner: the design language forbids looping animation,
                    // and a static line reads the same at a glance.
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        '经济学家正在解读当前图表…',
                        style: TextStyle(
                          fontFamily: AppFont.sansFamily,
                          fontSize: 13,
                          color: AppColors.inkSecondary,
                        ),
                      ),
                    )
                  else if (!isConfigured)
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '接上 AI 即可获得智能图表解读与消费趋势分析',
                            style: TextStyle(
                              fontFamily: AppFont.sansFamily,
                              fontSize: 13,
                              color: AppColors.inkSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          key: const Key('report_ai_config_btn'),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const AiConfigPage(),
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.goldAccent,
                            side: const BorderSide(color: AppColors.goldAccent),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                AppRadius.recordPill,
                              ),
                            ),
                          ),
                          child: const Text(
                            '去配置',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    )
                  else if (!analysis.isEmpty) ...[
                    Text(
                      analysis.text!,
                      style: const TextStyle(
                        fontFamily: AppFont.sansFamily,
                        fontSize: 13.5,
                        height: 1.55,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text(
                          '基于聚合统计'
                          '${analysis.generatedAt != null ? ' · ${_formatTime(analysis.generatedAt)}' : ''}'
                          '${analysis.fromCache ? ' (缓存)' : ''}',
                          style: const TextStyle(
                            fontFamily: AppFont.sansFamily,
                            fontSize: 11,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ] else if (analysis.notice != null)
                    Text(
                      analysis.notice!,
                      style: const TextStyle(
                        fontFamily: AppFont.sansFamily,
                        fontSize: 13,
                        color: AppColors.inkSecondary,
                      ),
                    )
                  else
                    const Text(
                      '当前周期暂无足够数据进行图表解读',
                      style: TextStyle(
                        fontFamily: AppFont.sansFamily,
                        fontSize: 13,
                        color: AppColors.inkSecondary,
                      ),
                    ),

                  // Candidate recurring banner
                  if (candidates.isNotEmpty) ...[
                    const Divider(color: AppColors.hairline, height: 24),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.goldContainer,
                        borderRadius: BorderRadius.circular(AppRadius.s),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.repeat,
                            size: 14,
                            color: AppColors.goldAccent,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '发现周期扣款: ${candidates.first.name} '
                              '¥${(candidates.first.amountCents / 100).toStringAsFixed(candidates.first.amountCents % 100 == 0 ? 0 : 2)}',
                              style: const TextStyle(
                                fontFamily: AppFont.sansFamily,
                                fontSize: 12,
                                color: AppColors.onGoldContainer,
                              ),
                            ),
                          ),
                          GestureDetector(
                            key: const Key('report_one_tap_recurring_btn'),
                            onTap: () async {
                              final bill = await recurringService
                                  .registerCandidate(candidates.first);
                              if (context.mounted && bill != null) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('已登记周期账单: ${bill.name}'),
                                    duration: const Duration(seconds: 2),
                                  ),
                                );
                              }
                            },
                            child: const Text(
                              '一键登记',
                              style: TextStyle(
                                fontFamily: AppFont.sansFamily,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.goldAccent,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Recurring bills manager link
                  const SizedBox(height: 10),
                  GestureDetector(
                    key: const Key('open_recurring_bills_btn'),
                    onTap: () => showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: AppColors.overlay,
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(AppRadius.l),
                        ),
                      ),
                      builder: (_) => const RecurringBillsSheet(),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          existingBills.isEmpty
                              ? '周期账单管理 ›'
                              : '周期账单 (${existingBills.length} 笔 · 月固定 ¥${(monthlyFixedCents / 100).toStringAsFixed(monthlyFixedCents % 100 == 0 ? 0 : 2)}) ›',
                          style: const TextStyle(
                            fontFamily: AppFont.sansFamily,
                            fontSize: 12,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
