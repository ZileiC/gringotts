import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app.dart';
import '../services/ai_analysis.dart';
import '../services/ai_chat_providers.dart';
import '../services/ai_providers.dart';
import '../ui/ai_chat_sheet.dart';
import 'ai_suggestion_page.dart';
import '../ui/month_popover.dart';
import '../ui/motion.dart';
import '../ui/tokens.dart';
import '../data/app_database.dart';
import 'ai_config_page.dart';

/// AI tab: the fourth peer tab of the M2.0 IA (分析  AI  资产  统计).
///
/// T-16 renders the monthly analysis for the shared selected month: cache
/// first, one request only when the aggregate fingerprint changed. The
/// conversation list and the 唤醒 AI key arrive with T-17.
class AiPage extends ConsumerStatefulWidget {
  const AiPage({super.key});

  @override
  ConsumerState<AiPage> createState() => _AiPageState();
}

class _AiPageState extends ConsumerState<AiPage> {
  bool _monthOpen = false;
  bool _busy = false;
  String? _loadedKey;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureLoaded());
  }

  /// One load per (month, configured) pair; month changes and configuration
  /// changes both re-run it.
  void _ensureLoaded() {
    if (!mounted) return;
    final month = ref.read(selectedMonthProvider);
    final configured = ref.read(aiConfigProvider).value?.configured ?? false;
    final key = '${month.year}-${month.month}-$configured';
    if (_loadedKey == key) return;
    _loadedKey = key;
    if (configured) {
      unawaited(ref.read(aiMonthlyAnalysisProvider.notifier).load());
    }
  }

  Future<void> _regenerate() async {
    if (_busy) return;
    setState(() => _busy = true);
    await ref.read(aiMonthlyAnalysisProvider.notifier).load(force: true);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(selectedMonthProvider, (_, _) => _ensureLoaded());
    ref.listen(aiConfigProvider, (_, _) => _ensureLoaded());

    final month = ref.watch(selectedMonthProvider);
    final config = ref.watch(aiConfigProvider).value;
    final configured = config?.configured ?? false;
    final analysis = ref.watch(aiMonthlyAnalysisProvider);
    final now = DateTime.now();
    final isCurrentMonth = month.year == now.year && month.month == now.month;

    return Scaffold(
      key: const Key('ai_page'),
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                _AiTopBar(
                  month: month,
                  open: _monthOpen,
                  configured: configured,
                  canRegenerate: isCurrentMonth,
                  busy: _busy,
                  onMonth: () => setState(() => _monthOpen = !_monthOpen),
                  onRegenerate: _regenerate,
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.analysisPadH,
                      AppSpacing.analysisTop,
                      AppSpacing.analysisPadH,
                      AppSpacing.analysisTail,
                    ),
                    children: [
                      if (!configured) ...[
                        const _UnconfiguredGuide(),
                        const SizedBox(height: AppSpacing.m),
                        const _ComingCard(),
                      ] else if (!isCurrentMonth)
                        _HistoryNote(month: month)
                      else
                        _AnalysisCard(
                          analysis: analysis,
                          busy: _busy,
                          onRefresh: _regenerate,
                        ),
                      if (configured) ...[
                        const SizedBox(height: AppSpacing.analysisSectionGap),
                        _ConversationSection(
                          yearMonth:
                              '${month.year.toString().padLeft(4, '0')}-'
                              '${month.month.toString().padLeft(2, '0')}',
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (_monthOpen) ...[
              Positioned.fill(
                child: GestureDetector(
                  key: const Key('ai_month_scrim'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _monthOpen = false),
                ),
              ),
              Positioned(
                left: AppSpacing.analysisPadH,
                top: AppSpacing.analysisTopBar,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight:
                        MediaQuery.sizeOf(context).height -
                        AppSpacing.analysisTopBar -
                        AppSpacing.m,
                  ),
                  child: MonthPopover(
                    selected: month,
                    today: now,
                    onPick: (picked) {
                      ref.read(selectedMonthProvider.notifier).select(picked);
                      setState(() => _monthOpen = false);
                    },
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AiTopBar extends StatelessWidget {
  const _AiTopBar({
    required this.month,
    required this.open,
    required this.configured,
    required this.canRegenerate,
    required this.busy,
    required this.onMonth,
    required this.onRegenerate,
  });

  final DateTime month;
  final bool open;
  final bool configured;
  final bool canRegenerate;
  final bool busy;
  final VoidCallback onMonth;
  final VoidCallback onRegenerate;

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
            const Text(
              'AI',
              style: TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: 15,
                height: 20 / 15,
                fontWeight: FontWeight.w500,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(width: AppSpacing.m),
            GestureDetector(
              onTap: onMonth,
              child: SizedBox(
                key: const Key('ai_month_button'),
                height: 44,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${month.year} 年 ${month.month} 月',
                      style: const TextStyle(
                        fontFamily: AppFont.sansFamily,
                        fontSize: 15,
                        height: 20 / 15,
                        fontWeight: FontWeight.w500,
                        color: AppColors.ink,
                        fontFeatures: AppFont.tabularFigures,
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnimatedRotation(
                      turns: open ? 0.5 : 0,
                      duration: AppMotion.caretTurn,
                      curve: Curves.easeOutCubic,
                      child: const Icon(
                        Icons.keyboard_arrow_down,
                        size: 18,
                        color: AppColors.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Spacer(),
            if (configured && canRegenerate)
              TextButton(
                key: const Key('ai_reanalyze'),
                onPressed: busy ? null : onRegenerate,
                style: TextButton.styleFrom(
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: AppColors.goldAccent,
                  disabledForegroundColor: AppColors.inkSecondary,
                  textStyle: const TextStyle(
                    fontFamily: AppFont.sansFamily,
                    fontSize: 13,
                  ),
                ),
                child: Text(busy ? '分析中…' : '重新分析'),
              ),
            IconButton(
              key: const Key('ai_config_entry'),
              tooltip: 'AI 配置',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const AiConfigPage()),
              ),
              icon: const Icon(
                Icons.settings_outlined,
                size: 20,
                color: AppColors.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The monthly analysis: title + generation time, 2-4 conclusions with their
/// basis lines, and the one-line privacy reminder with the refresh action.
class _AnalysisCard extends StatelessWidget {
  const _AnalysisCard({
    required this.analysis,
    required this.busy,
    required this.onRefresh,
  });

  final AiMonthlyAnalysis analysis;
  final bool busy;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final time = analysis.generatedAt;
    final clock = time == null
        ? null
        : '${time.hour.toString().padLeft(2, '0')}:'
              '${time.minute.toString().padLeft(2, '0')}';
    final count = analysis.suggestions.length;
    return Column(
      key: const Key('ai_analysis_card'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Editorial header: a serif title, and the state on the right.
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            const Text(
              '本月分析',
              style: TextStyle(
                fontFamily: AppFont.serifFamily,
                fontSize: AppFont.sectionTitle,
                height: AppFont.sectionTitleLine / AppFont.sectionTitle,
                fontWeight: FontWeight.w500,
                color: AppColors.ink,
              ),
            ),
            const Spacer(),
            Text(
              busy
                  ? '分析中'
                  : clock == null
                  ? '未生成'
                  : '$clock · $count 条',
              key: const Key('ai_analysis_time'),
              style: const TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: AppFont.smallLine,
                height: 16 / 12,
                color: AppColors.inkSecondary,
                fontFeatures: AppFont.tabularFigures,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        const Divider(height: 1, thickness: 1, color: AppColors.hairline),
        if (analysis.isEmpty && !busy)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Text(
              '这个月还没有记录，先记一笔再来问。',
              key: const Key('ai_empty_month'),
              style: _St.body,
            ),
          )
        else
          for (var i = 0; i < count; i++)
            _SuggestionRow(
              key: Key('ai_suggestion_$i'),
              ordinal: i + 1,
              suggestion: analysis.suggestions[i],
              basisKey: Key('ai_basis_$i'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AiSuggestionPage(
                    suggestion: analysis.suggestions[i],
                    generatedAt: analysis.generatedAt,
                    index: i,
                    total: count,
                  ),
                ),
              ),
            ),
        if (analysis.notice != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              analysis.notice!,
              key: const Key('ai_notice'),
              style: const TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: AppFont.smallLine,
                height: 16 / 12,
                color: AppColors.semanticExpense,
              ),
            ),
          ),
        const SizedBox(height: 14),
        const Divider(height: 1, thickness: 1, color: AppColors.hairline),
        const SizedBox(height: 10),
        Row(
          children: [
            const Expanded(
              child: Text(
                '数据为聚合统计，不含原始流水',
                style: TextStyle(
                  fontFamily: AppFont.sansFamily,
                  fontSize: AppFont.smallLine,
                  height: 16 / 12,
                  color: AppColors.inkSecondary,
                ),
              ),
            ),
            TouchedScale(
              pressedScale: 0.96,
              onTap: busy ? null : onRefresh,
              child: Text(
                busy ? '分析中…' : '刷新',
                key: const Key('ai_refresh'),
                style: TextStyle(
                  fontFamily: AppFont.sansFamily,
                  fontSize: 13,
                  height: 18 / 13,
                  fontWeight: FontWeight.w500,
                  color: busy ? AppColors.inkSecondary : AppColors.goldAccent,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// One conclusion: a quiet gold ordinal, the sentence, its numbers, and a
/// chevron that says the row opens. The ordinal carries the rhythm that a plain
/// stack of paragraphs lacks.
class _SuggestionRow extends StatelessWidget {
  const _SuggestionRow({
    super.key,
    required this.ordinal,
    required this.suggestion,
    required this.basisKey,
    required this.onTap,
  });

  final int ordinal;
  final AiSuggestion suggestion;
  final Key basisKey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AppColors.hairline)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 28,
              child: Text(
                ordinal.toString().padLeft(2, '0'),
                style: const TextStyle(
                  fontFamily: AppFont.numberFamily,
                  fontSize: 13,
                  height: 22 / 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.goldAccent,
                  fontFeatures: AppFont.tabularFigures,
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    suggestion.text,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AppFont.sansFamily,
                      fontSize: 15,
                      height: 22 / 15,
                      color: AppColors.ink,
                    ),
                  ),
                  if (suggestion.basis != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      suggestion.basis!,
                      key: basisKey,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppFont.sansFamily,
                        fontSize: AppFont.smallLine,
                        height: 16 / 12,
                        color: AppColors.inkSecondary,
                        fontFeatures: AppFont.tabularFigures,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(
                Icons.chevron_right,
                size: 18,
                color: AppColors.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Conversations of the selected month, grouped by the day they started.
class _ConversationSection extends ConsumerWidget {
  const _ConversationSection({required this.yearMonth});

  final String yearMonth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(aiConversationsProvider(yearMonth));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            const Text(
              '对话记录',
              style: TextStyle(
                fontFamily: AppFont.serifFamily,
                fontSize: AppFont.sectionTitle,
                height: AppFont.sectionTitleLine / AppFont.sectionTitle,
                fontWeight: FontWeight.w500,
                color: AppColors.ink,
              ),
            ),
            const Spacer(),
            Text(
              async.maybeWhen(data: (r) => '${r.length} 段', orElse: () => ''),
              style: const TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: AppFont.smallLine,
                height: 16 / 12,
                color: AppColors.inkSecondary,
                fontFeatures: AppFont.tabularFigures,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        const Divider(height: 1, thickness: 1, color: AppColors.hairline),
        async.when(
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text('加载中', style: _St.body),
          ),
          error: (_, _) => const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text('记录没读出来，稍后再看', style: _St.body),
          ),
          data: (rows) {
            if (rows.isEmpty) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  '还没有对话。按下面的「唤醒 AI」开始第一次。',
                  key: Key('ai_records_empty'),
                  style: _St.body,
                ),
              );
            }
            final groups = _groupByDay(rows);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final entry in groups) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 16, bottom: 2),
                    child: Text(
                      '${entry.label} · ${entry.rows.length}',
                      style: const TextStyle(
                        fontFamily: AppFont.sansFamily,
                        fontSize: AppFont.smallLine,
                        height: 16 / 12,
                        color: AppColors.inkSecondary,
                        fontFeatures: AppFont.tabularFigures,
                      ),
                    ),
                  ),
                  for (final row in entry.rows)
                    _ConversationRow(conversation: row),
                ],
              ],
            );
          },
        ),
      ],
    );
  }

  static List<({String label, List<AiConversation> rows})> _groupByDay(
    List<AiConversation> rows,
  ) {
    const weekdays = <String>['一', '二', '三', '四', '五', '六', '日'];
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final buckets = <String, List<AiConversation>>{};
    for (final row in rows) {
      final at = row.createdAt.toLocal();
      final day = DateTime(at.year, at.month, at.day);
      final diff = today.difference(day).inDays;
      final label = switch (diff) {
        0 => '今天',
        1 => '昨天',
        _ => '${at.month} 月 ${at.day} 日 周${weekdays[at.weekday - 1]}',
      };
      buckets.putIfAbsent(label, () => <AiConversation>[]).add(row);
    }
    return [
      for (final entry in buckets.entries)
        (label: entry.key, rows: entry.value),
    ];
  }
}

/// One conversation row: title, time and turn count, tap to continue,
/// long-press to delete.
class _ConversationRow extends ConsumerWidget {
  const _ConversationRow({required this.conversation});

  final AiConversation conversation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final at = conversation.createdAt.toLocal();
    final clock =
        '${at.hour.toString().padLeft(2, '0')}:'
        '${at.minute.toString().padLeft(2, '0')}';
    return GestureDetector(
      key: Key('ai_conversation_${conversation.id}'),
      onTap: () => showAiChatSheet(context, conversationId: conversation.id),
      onLongPress: () => _confirmDelete(context, ref),
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AppColors.hairline)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    conversation.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AppFont.sansFamily,
                      fontSize: 15,
                      height: 22 / 15,
                      fontWeight: FontWeight.w500,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    clock,
                    style: const TextStyle(
                      fontFamily: AppFont.sansFamily,
                      fontSize: AppFont.smallLine,
                      height: 16 / 12,
                      color: AppColors.inkSecondary,
                      fontFeatures: AppFont.tabularFigures,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right,
              size: 18,
              color: AppColors.inkSecondary,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除这段对话？'),
        content: const Text('对话和里面的消息都会一起删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('ai_conversation_delete_confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref
        .read(aiConversationRepositoryProvider)
        .softDelete(conversation.id);
    ref.invalidate(aiConversationsProvider(conversation.yearMonth));
  }
}

/// A month before the current one: the analysis is never back-filled.
class _HistoryNote extends StatelessWidget {
  const _HistoryNote({required this.month});

  final DateTime month;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('ai_history_note'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${month.month} 月没有生成过分析。',
          style: const TextStyle(
            fontFamily: AppFont.sansFamily,
            fontSize: 15,
            height: 22 / 15,
            fontWeight: FontWeight.w500,
            color: AppColors.ink,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          '分析只对当下生成的月份保存。',
          style: TextStyle(
            fontFamily: AppFont.sansFamily,
            fontSize: AppFont.smallLine,
            height: 16 / 12,
            color: AppColors.inkSecondary,
          ),
        ),
      ],
    );
  }
}

abstract final class _St {
  static const TextStyle body = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: AppFont.smallLine,
    height: 16 / 12,
    color: AppColors.inkSecondary,
  );
}

class _UnconfiguredGuide extends StatelessWidget {
  const _UnconfiguredGuide();

  @override
  Widget build(BuildContext context) {
    return _AiCard(
      key: const Key('ai_unconfigured_guide'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '先接一个 AI 服务商',
            style: TextStyle(
              fontFamily: AppFont.sansFamily,
              fontSize: AppFont.title,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: AppSpacing.s),
          const Text(
            '自带一个 key；key 只存在手机的安全存储里，我们不会拿走它。',
            style: TextStyle(
              fontFamily: AppFont.sansFamily,
              fontSize: AppFont.bodySm,
              color: AppColors.inkSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.m),
          SizedBox(
            height: AppSpacing.controlHeight,
            child: OutlinedButton(
              key: const Key('ai_go_configure'),
              onPressed: () => _openConfig(context),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.ink,
                side: const BorderSide(color: AppColors.hairline),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.m),
                ),
              ),
              child: const Text('去配置'),
            ),
          ),
        ],
      ),
    );
  }

  void _openConfig(BuildContext context) {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const AiConfigPage()));
  }
}

class _ComingCard extends StatelessWidget {
  const _ComingCard();

  @override
  Widget build(BuildContext context) {
    return const _AiCard(
      key: Key('ai_coming_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '配好之后这页会有',
            style: TextStyle(
              fontFamily: AppFont.sansFamily,
              fontSize: AppFont.body,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          SizedBox(height: AppSpacing.s),
          _ComingRow(label: '本月分析'),
          SizedBox(height: AppSpacing.xs),
          _ComingRow(label: '对话记录'),
          SizedBox(height: AppSpacing.xs),
          _ComingRow(label: '只发聚合统计'),
        ],
      ),
    );
  }
}

class _ComingRow extends StatelessWidget {
  const _ComingRow({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 4,
          height: 4,
          decoration: const BoxDecoration(
            color: AppColors.goldAccent,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: AppSpacing.s),
        Text(
          label,
          style: const TextStyle(
            fontFamily: AppFont.sansFamily,
            fontSize: AppFont.bodySm,
            color: AppColors.inkSecondary,
          ),
        ),
      ],
    );
  }
}

class _AiCard extends StatelessWidget {
  const _AiCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.m),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.m),
        border: Border.all(color: AppColors.hairline),
      ),
      child: child,
    );
  }
}
