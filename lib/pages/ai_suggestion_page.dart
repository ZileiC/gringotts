import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/ai_analysis.dart';
import '../ui/ai_chat_sheet.dart';
import '../ui/motion.dart';
import '../ui/tokens.dart';

/// One recommendation, read as a page.
///
/// The AI page and the analysis page both open this: the suggestion is the
/// headline, the numbers it was built from sit under it, and the only action
/// hands the whole sentence to the conversation sheet so the question keeps
/// its context.
class AiSuggestionPage extends ConsumerWidget {
  const AiSuggestionPage({
    super.key,
    required this.suggestion,
    this.generatedAt,
    this.index = 0,
    this.total = 0,
  });

  final AiSuggestion suggestion;
  final DateTime? generatedAt;
  final int index;
  final int total;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clock = generatedAt == null
        ? null
        : '${generatedAt!.hour.toString().padLeft(2, '0')}:'
            '${generatedAt!.minute.toString().padLeft(2, '0')}';
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: AppSpacing.analysisTopBar,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.analysisPadH,
                ),
                child: Row(
                  children: [
                    GestureDetector(
                      key: const Key('suggestion_back'),
                      onTap: () => Navigator.of(context).maybePop(),
                      behavior: HitTestBehavior.opaque,
                      child: const SizedBox(
                        width: 36,
                        height: 44,
                        child: Icon(
                          Icons.arrow_back,
                          size: 18,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      '建议',
                      style: TextStyle(
                        fontFamily: AppFont.sansFamily,
                        fontSize: 15,
                        height: 20 / 15,
                        fontWeight: FontWeight.w500,
                        color: AppColors.ink,
                      ),
                    ),
                    const Spacer(),
                    if (total > 0)
                      Text(
                        '${index + 1} / $total',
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
                  Text(
                    suggestion.text,
                    key: const Key('suggestion_text'),
                    style: const TextStyle(
                      fontFamily: AppFont.sansFamily,
                      fontSize: 21,
                      height: 32 / 21,
                      fontWeight: FontWeight.w500,
                      color: AppColors.ink,
                    ),
                  ),
                  if (suggestion.basis != null) ...[
                    const SizedBox(height: 14),
                    const Divider(
                      height: 1,
                      thickness: 1,
                      color: AppColors.hairline,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '依据',
                      style: const TextStyle(
                        fontFamily: AppFont.sansFamily,
                        fontSize: AppFont.smallLine,
                        height: 16 / 12,
                        color: AppColors.inkSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      suggestion.basis!,
                      key: const Key('suggestion_basis'),
                      style: const TextStyle(
                        fontFamily: AppFont.sansFamily,
                        fontSize: 14,
                        height: 22 / 14,
                        color: AppColors.ink,
                        fontFeatures: AppFont.tabularFigures,
                      ),
                    ),
                  ],
                  if (clock != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      '生成于 $clock',
                      style: const TextStyle(
                        fontFamily: AppFont.sansFamily,
                        fontSize: AppFont.smallLine,
                        height: 16 / 12,
                        color: AppColors.inkSecondary,
                        fontFeatures: AppFont.tabularFigures,
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.analysisSectionGap),
                  SizedBox(
                    height: 46,
                    child: TouchedScale(
                      pressedScale: 0.98,
                      onTap: () => showAiChatSheet(
                        context,
                        seed: suggestion.basis == null
                            ? suggestion.text
                            : '${suggestion.text}\n依据：${suggestion.basis}',
                      ),
                      child: Container(
                        key: const Key('suggestion_ask_ai'),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: AppColors.goldAccent,
                          borderRadius: BorderRadius.circular(AppRadius.m),
                        ),
                        child: const Text(
                          '就这条问问 AI',
                          style: TextStyle(
                            fontFamily: AppFont.sansFamily,
                            fontSize: 15,
                            height: 20 / 15,
                            fontWeight: FontWeight.w600,
                            color: AppColors.onGold,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    '建议来自聚合统计，不含原始流水',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: AppFont.sansFamily,
                      fontSize: AppFont.smallLine,
                      height: 16 / 12,
                      color: AppColors.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
