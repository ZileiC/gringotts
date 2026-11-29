import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app.dart';
import '../data/app_database.dart';
import '../data/repositories/ai_conversation_repository.dart';

/// Conversation storage (T-17).
final Provider<AiConversationRepository> aiConversationRepositoryProvider =
    Provider<AiConversationRepository>((ref) {
  return AiConversationRepository(ref.watch(databaseProvider));
});

/// Live conversations of one `YYYY-MM`, newest first.
final aiConversationsProvider =
    FutureProvider.family<List<AiConversation>, String>((ref, yearMonth) {
  return ref.watch(aiConversationRepositoryProvider).listMonth(yearMonth);
});

/// Live messages of one conversation, oldest first.
final aiMessagesProvider =
    FutureProvider.family<List<AiMessage>, String>((ref, conversationId) {
  return ref.watch(aiConversationRepositoryProvider).messages(conversationId);
});
