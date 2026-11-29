import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app.dart';
import '../data/repositories/ai_conversation_repository.dart';
import '../domain/models.dart';
import '../services/ai_analysis.dart';
import '../services/ai_chat_providers.dart';
import '../services/ai_client.dart';
import '../services/ai_context.dart';
import '../services/ai_providers.dart';
import '../services/budget_engine.dart';
import '../ui/motion.dart';
import '../ui/tokens.dart';

/// Opens the AI conversation sheet (DESIGN_AI.md section 4).
///
/// Three entries converge here:
/// - no arguments: a new conversation from scratch;
/// - [seed] set: a new conversation whose first message is that suggestion, so
///   asking about one recommendation keeps its context;
/// - [conversationId] set: continue that conversation, no new record.
Future<void> showAiChatSheet(
  BuildContext context, {
  String? conversationId,
  String? seed,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => AiChatSheet(
      conversationId: conversationId,
      seed: seed,
    ),
  );
}

/// Half-screen chat, drag to resize, release to settle at a detent.
class AiChatSheet extends ConsumerStatefulWidget {
  const AiChatSheet({super.key, this.conversationId, this.seed});

  final String? conversationId;
  final String? seed;

  @override
  ConsumerState<AiChatSheet> createState() => _AiChatSheetState();
}

class _AiChatSheetState extends ConsumerState<AiChatSheet> {
  static const double _minExtent = 0.32;

  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<({AiMessageRole role, String text})> _messages = [];
  final DraggableScrollableController _drag = DraggableScrollableController();

  String? _conversationId;
  bool _busy = false;
  String? _error;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _conversationId = widget.conversationId;
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    _drag.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    if (_conversationId != null) {
      final repo = ref.read(aiConversationRepositoryProvider);
      final stored = await repo.messages(_conversationId!);
      if (!mounted) return;
      setState(() {
        _messages.addAll(
          stored.map((m) => (role: m.role, text: m.content)),
        );
        _loaded = true;
      });
      _scrollToEnd();
      return;
    }
    setState(() => _loaded = true);
    final seed = widget.seed;
    if (seed != null && seed.trim().isNotEmpty) {
      // The suggestion enters as the first user turn, unsent until confirmed.
      _input.text = seed;
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _busy) return;
    // The key store resolves asynchronously; awaiting it keeps the very first
    // send from being rejected as unconfigured.
    final config = await ref.read(aiConfigProvider.future);
    if (!config.configured) {
      if (!mounted) return;
      setState(() => _error = '还没配置 AI');
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _messages.add((role: AiMessageRole.user, text: text));
      _input.clear();
    });
    _scrollToEnd();

    try {
      // Persist the conversation on its first saved turn, titled by this line.
      var conversationId = _conversationId;
      if (conversationId == null) {
        final month = ref.read(selectedMonthProvider);
        final created =
            await ref.read(aiConversationRepositoryProvider).create(
                  yearMonth: BudgetEngine.monthKey(month),
                  title: AiConversationRepository.titleFor(text),
                );
        conversationId = created.id;
        _conversationId = created.id;
      }
      await ref.read(aiConversationRepositoryProvider).append(
            conversationId: conversationId,
            role: AiMessageRole.user,
            content: text,
          );

      final reply = await ref.read(aiClientProvider).complete(
        settings: config.settings,
        apiKey: config.apiKey,
        messages: <Map<String, String>>[
          <String, String>{
            'role': 'system',
            'content': AiContext.systemPrompt,
          },
          for (final m in _messages)
            <String, String>{
              'role': m.role == AiMessageRole.user ? 'user' : 'assistant',
              'content': m.text,
            },
        ],
      );

      if (!mounted) return;
      setState(() {
        _messages.add((role: AiMessageRole.assistant, text: reply));
        _busy = false;
      });
      _scrollToEnd();
      await ref.read(aiConversationRepositoryProvider).append(
            conversationId: conversationId,
            role: AiMessageRole.assistant,
            content: reply,
          );
    } on AiTransportFailure catch (failure) {
      if (!mounted) return;
      // A failed turn never writes an assistant message: no fake reply, no
      // record of something the model never said.
      final kind = failure.kind;
      if (kind == AiErrorKind.emptyReply) {
        await ref.read(aiConversationRepositoryProvider).append(
              conversationId: _conversationId!,
              role: AiMessageRole.assistant,
              content: '（这次的回复不可用）',
            );
      }
      setState(() {
        _busy = false;
        _error = AiAnalysisController.messageFor(kind);
      });
    }
    ref.invalidate(
      aiConversationsProvider(
        BudgetEngine.monthKey(ref.read(selectedMonthProvider)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    return DraggableScrollableSheet(
      controller: _drag,
      initialChildSize: 0.55,
      minChildSize: _minExtent,
      maxChildSize: 0.92,
      snap: true,
      snapSizes: const <double>[0.55, 0.92],
      builder: (context, scrollController) =>
          _sheetBody(context, height, scrollController),
    );
  }

  Widget _sheetBody(
    BuildContext context,
    double screenHeight,
    ScrollController scrollController,
  ) {
    return Container(
      key: const Key('ai_chat_sheet'),
      decoration: const BoxDecoration(
        color: AppColors.overlay,
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        border: Border(
          top: BorderSide(color: AppColors.edgeLight),
        ),
      ),
      child: Column(
        children: [
          // Handle: 40x4, the only affordance that says "drag me".
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 6),
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.hairline,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Row(
              children: [
                Text(
                  '问 AI',
                  style: TextStyle(
                    fontFamily: AppFont.sansFamily,
                    fontSize: 13,
                    height: 18 / 13,
                    fontWeight: FontWeight.w500,
                    color: AppColors.ink,
                  ),
                ),
                SizedBox(width: 8),
                Text(
                  '本次会记在 AI 页',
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
          const Divider(height: 1, thickness: 1, color: AppColors.hairline),
          Expanded(
            child: _messages.isEmpty && _loaded
                ? _EmptyChatHint(seed: widget.seed)
                : ListView.builder(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
                    itemCount: _messages.length + (_busy ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index >= _messages.length) {
                        return const _PendingBubble();
                      }
                      final m = _messages[index];
                      return _Bubble(
                        key: Key('ai_bubble_$index'),
                        role: m.role,
                        text: m.text,
                      );
                    },
                  ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _error!,
                  key: const Key('ai_chat_error'),
                  style: const TextStyle(
                    fontFamily: AppFont.sansFamily,
                    fontSize: AppFont.smallLine,
                    height: 16 / 12,
                    color: AppColors.semanticExpense,
                  ),
                ),
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.hairline),
                      ),
                      child: TextField(
                        key: const Key('ai_chat_input'),
                        controller: _input,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        cursorColor: AppColors.goldAccent,
                        style: const TextStyle(
                          fontFamily: AppFont.sansFamily,
                          fontSize: 14,
                          height: 20 / 14,
                          color: AppColors.ink,
                        ),
                        decoration: const InputDecoration(
                          hintText: '问一句，或者说说这个月',
                          hintStyle: TextStyle(
                            fontFamily: AppFont.sansFamily,
                            fontSize: 14,
                            height: 20 / 14,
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
                    ),
                  ),
                  const SizedBox(width: 8),
                  TouchedScale(
                    pressedScale: 0.96,
                    onTap: _busy ? null : _send,
                    child: Container(
                      key: const Key('ai_chat_send'),
                      width: 56,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _busy
                            ? AppColors.goldContainer
                            : AppColors.goldAccent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _busy ? '…' : '发送',
                        style: TextStyle(
                          fontFamily: AppFont.sansFamily,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: _busy
                              ? AppColors.inkSecondary
                              : AppColors.onGold,
                        ),
                      ),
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

class _Bubble extends StatelessWidget {
  const _Bubble({super.key, required this.role, required this.text});

  final AiMessageRole role;
  final String text;

  @override
  Widget build(BuildContext context) {
    final mine = role == AiMessageRole.user;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        constraints: BoxConstraints(
          maxWidth: math.min(MediaQuery.sizeOf(context).width * 0.78, 340),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: mine ? AppColors.goldContainer : AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: mine ? AppColors.goldDeep : AppColors.hairline,
          ),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontFamily: AppFont.sansFamily,
            fontSize: 13,
            height: 20 / 13,
            color: mine ? AppColors.onGoldContainer : AppColors.ink,
          ),
        ),
      ),
    );
  }
}

class _PendingBubble extends StatelessWidget {
  const _PendingBubble();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.hairline),
        ),
        child: const Text(
          '…',
          key: Key('ai_chat_pending'),
          style: TextStyle(color: AppColors.inkSecondary),
        ),
      ),
    );
  }
}

class _EmptyChatHint extends StatelessWidget {
  const _EmptyChatHint({this.seed});

  final String? seed;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Text(
          seed == null ? '问点具体的，比如这个月还剩多少能花。' : '这条建议已经填在下面，直接发送就行。',
          key: const Key('ai_chat_empty'),
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontFamily: AppFont.sansFamily,
            fontSize: 13,
            height: 20 / 13,
            color: AppColors.inkSecondary,
          ),
        ),
      ),
    );
  }
}
