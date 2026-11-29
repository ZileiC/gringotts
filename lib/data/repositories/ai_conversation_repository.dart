import 'package:drift/drift.dart';

import '../app_database.dart';
import '../../domain/models.dart';

/// One stored conversation with its messages (DESIGN_AI.md section 4.3).
///
/// A conversation is created on the first saved turn, its month comes from that
/// first turn, and its title is the first user line shortened. Deleting a
/// conversation tombstones both rows at once.
class AiConversationRepository {
  AiConversationRepository(this._db);

  final AppDatabase _db;

  /// Title length cap for the record list.
  static const int titleLength = 16;

  /// Shortens [text] to the title the AI page shows.
  static String titleFor(String text) {
    final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.length <= titleLength) return flat;
    return flat.substring(0, titleLength);
  }

  /// Live conversations of one month, newest first.
  Future<List<AiConversation>> listMonth(String yearMonth) {
    return (_db.select(_db.aiConversations)
          ..where(
            (row) =>
                row.yearMonth.equals(yearMonth) & row.deletedAt.isNull(),
          )
          ..orderBy([(row) => OrderingTerm.desc(row.createdAt)]))
        .get();
  }

  /// Live messages of one conversation, oldest first.
  Future<List<AiMessage>> messages(String conversationId) {
    return (_db.select(_db.aiMessages)
          ..where(
            (row) =>
                row.conversationId.equals(conversationId) &
                row.deletedAt.isNull(),
          )
          ..orderBy([(row) => OrderingTerm.asc(row.createdAt)]))
        .get();
  }

  /// How many live messages a conversation holds.
  Future<int> messageCount(String conversationId) async {
    final rows = await messages(conversationId);
    return rows.length;
  }

  /// Creates a conversation for [yearMonth] with [title].
  Future<AiConversation> create({
    required String yearMonth,
    required String title,
  }) {
    return _db
        .into(_db.aiConversations)
        .insertReturning(
          AiConversationsCompanion.insert(
            yearMonth: yearMonth,
            title: title,
          ),
        );
  }

  /// Appends one message and touches the conversation's updatedAt.
  Future<AiMessage> append({
    required String conversationId,
    required AiMessageRole role,
    required String content,
  }) async {
    final row = await _db
        .into(_db.aiMessages)
        .insertReturning(
          AiMessagesCompanion.insert(
            conversationId: conversationId,
            role: role,
            content: content,
          ),
        );
    await (_db.update(_db.aiConversations)
          ..where((c) => c.id.equals(conversationId)))
        .write(AiConversationsCompanion(updatedAt: Value(DateTime.now())));
    return row;
  }

  /// Tombstones the conversation and every message under it.
  Future<void> softDelete(String conversationId) async {
    final now = DateTime.now();
    await _db.transaction(() async {
      await (_db.update(_db.aiMessages)
            ..where(
              (row) =>
                  row.conversationId.equals(conversationId) &
                  row.deletedAt.isNull(),
            ))
          .write(
        AiMessagesCompanion(deletedAt: Value(now), updatedAt: Value(now)),
      );
      await (_db.update(_db.aiConversations)
            ..where((row) => row.id.equals(conversationId)))
          .write(
        AiConversationsCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
        ),
      );
    });
  }
}
