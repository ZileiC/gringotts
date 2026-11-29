import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gringotts/app/app.dart';
import 'package:gringotts/data/app_database.dart';
import 'package:gringotts/data/repositories/ai_conversation_repository.dart';
import 'package:gringotts/domain/models.dart';
import 'package:gringotts/pages/ai_page.dart';
import 'package:gringotts/pages/ai_suggestion_page.dart';
import 'package:gringotts/services/ai_analysis.dart';
import 'package:gringotts/services/ai_client.dart';
import 'package:gringotts/services/ai_key_store.dart';
import 'package:gringotts/services/ai_providers.dart';
import 'package:gringotts/ui/ai_chat_sheet.dart';
import 'package:gringotts/ui/tokens.dart';

/// T-17 acceptance (DESIGN_AI.md section 4.3 / TICKETS_M2A T-17):
/// every turn is stored, the title is the first user line, deleting tombstones
/// both tables, an unconfigured sheet writes nothing, and a suggestion opens
/// its own page.

class _FakeTransport implements AiTransport {
  _FakeTransport({this.status = 200});

  int status;
  String reply = '这个月餐饮花得最多，先看这里';
  final List<String> bodies = <String>[];

  @override
  Future<AiHttpResponse> send({
    required Uri uri,
    required String apiKey,
    required String body,
    required Duration timeout,
  }) async {
    bodies.add(body);
    if (status != 200) return AiHttpResponse(status, '{}');
    return AiHttpResponse(
      200,
      jsonEncode(<String, Object?>{
        'choices': <Object?>[
          <String, Object?>{
            'message': <String, Object?>{'content': reply},
          },
        ],
      }),
    );
  }
}

class _ReadyController extends AiAnalysisController {
  @override
  AiMonthlyAnalysis build() => AiMonthlyAnalysis(
    suggestions: const <AiSuggestion>[
      AiSuggestion(text: '餐饮占比偏高', basis: '餐饮 ¥1,240.00'),
      AiSuggestion(text: '日均可用 26 元', basis: '剩余 ¥312.00'),
      AiSuggestion(text: '周末花得比工作日多', basis: '周末 ¥980.00'),
    ],
    generatedAt: DateTime(2026, 11, 20, 22, 41),
  );

  @override
  Future<void> load({bool force = false}) async {}
}

class _NoopController extends AiAnalysisController {
  @override
  AiMonthlyAnalysis build() => const AiMonthlyAnalysis();

  @override
  Future<void> load({bool force = false}) async {}
}

Future<AppDatabase> _db() async {
  final db = AppDatabase(NativeDatabase.memory());
  final migrator = db.createMigrator();
  await migrator.createAll();
  await db.migration.onCreate(migrator);
  return db;
}

void main() {
  group('T-17 storage', () {
    test('title keeps the first 16 characters of the first user line', () {
      expect(
        AiConversationRepository.titleFor('这个月餐饮为什么涨得这么快'),
        '这个月餐饮为什么涨得这么快',
      );
      expect(
        AiConversationRepository.titleFor('一二三四五六七八九十一二三四五六七八'),
        '一二三四五六七八九十一二三四五六',
      );
      expect(AiConversationRepository.titleFor('  多  空格\n换行 '), '多 空格 换行');
    });

    test('one turn stores the user line and the reply, in order', () async {
      final db = await _db();
      addTearDown(db.close);
      final repo = AiConversationRepository(db);

      final conversation = await repo.create(
        yearMonth: '2026-11',
        title: '这个月还剩多少能花',
      );
      await repo.append(
        conversationId: conversation.id,
        role: AiMessageRole.user,
        content: '这个月还剩多少能花',
      );
      await repo.append(
        conversationId: conversation.id,
        role: AiMessageRole.assistant,
        content: '还剩 ¥312.00',
      );

      final rows = await repo.messages(conversation.id);
      expect(rows.length, 2);
      expect(rows.first.role, AiMessageRole.user);
      expect(rows.last.role, AiMessageRole.assistant);
      expect(rows.last.content, '还剩 ¥312.00');
      expect(await repo.listMonth('2026-11'), hasLength(1));
    });

    test('deleting a conversation tombstones its messages too', () async {
      final db = await _db();
      addTearDown(db.close);
      final repo = AiConversationRepository(db);
      final conversation = await repo.create(yearMonth: '2026-11', title: 't');
      await repo.append(
        conversationId: conversation.id,
        role: AiMessageRole.user,
        content: 'q',
      );

      await repo.softDelete(conversation.id);

      expect(await repo.listMonth('2026-11'), isEmpty);
      expect(await repo.messages(conversation.id), isEmpty);
      // The rows still exist, marked: the project never deletes physically.
      final all = await db.select(db.aiMessages).get();
      expect(all, hasLength(1));
      expect(all.single.deletedAt, isNotNull);
    });
  });

  group('T-17 sheet', () {
    Future<ProviderContainer> pumpSheet(
      WidgetTester tester, {
      required AppDatabase db,
      required AiTransport transport,
      bool configured = true,
      String? seed,
    }) async {
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          aiKeyStoreProvider.overrideWithValue(
            InMemoryAiKeyStore(apiKey: configured ? 'sk-test' : ''),
          ),
          aiClientProvider.overrideWithValue(AiClient(transport: transport)),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => showAiChatSheet(context, seed: seed),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('a sent turn writes one conversation and two messages', (
      tester,
    ) async {
      final db = await _db();
      addTearDown(db.close);
      final transport = _FakeTransport();
      await pumpSheet(tester, db: db, transport: transport);

      await tester.enterText(
        find.byKey(const Key('ai_chat_input')),
        '这个月还剩多少能花',
      );
      // A turn walks through the database and the transport, both real async,
      // so the tap and the wait belong inside runAsync.
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('ai_chat_send')));
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });
      await tester.pumpAndSettle();

      final conversations = await db.select(db.aiConversations).get();
      expect(conversations, hasLength(1));
      expect(conversations.single.title, '这个月还剩多少能花');

      final messages = await db.select(db.aiMessages).get();
      expect(messages, hasLength(2));
      expect(messages.first.role, AiMessageRole.user);
      expect(messages.first.content, '这个月还剩多少能花');
      expect(messages.last.role, AiMessageRole.assistant);
      expect(messages.last.content, contains('餐饮'));
      expect(transport.bodies, hasLength(1));

      // The request shape is the cache contract: exactly one system message,
      // carrying the prompt first and the month's aggregate behind it, then the
      // history, then the bare question. Nothing volatile may sit in front of
      // the history or the prefix cache loses it.
      final request =
          jsonDecode(transport.bodies.single) as Map<String, Object?>;
      final sent = (request['messages']! as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(sent.first['role'], 'system');
      expect(
        sent.where((m) => m['role'] == 'system'),
        hasLength(1),
        reason: 'a second system message is what the model ignored',
      );
      final system = sent.first['content']! as String;
      expect(system, contains('本月聚合统计'));
      expect(system, contains('"spend"'), reason: 'the data has to be real');
      final question = sent.last;
      expect(question['role'], 'user');
      expect(
        question['content'],
        '这个月还剩多少能花',
        reason: 'a bare question keeps the prefix stable across turns',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });

    testWidgets('a failed call writes no assistant message', (tester) async {
      final db = await _db();
      addTearDown(db.close);
      await pumpSheet(tester, db: db, transport: _FakeTransport(status: 401));

      await tester.enterText(find.byKey(const Key('ai_chat_input')), '问一句');
      // A turn walks through the database and the transport, both real async,
      // so the tap and the wait belong inside runAsync.
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('ai_chat_send')));
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ai_chat_error')), findsOneWidget);
      final messages = await db.select(db.aiMessages).get();
      expect(messages, hasLength(1), reason: 'only the user line is stored');
      expect(messages.single.role, AiMessageRole.user);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });

    testWidgets('an unconfigured sheet writes nothing', (tester) async {
      final db = await _db();
      addTearDown(db.close);
      await pumpSheet(
        tester,
        db: db,
        transport: _FakeTransport(),
        configured: false,
      );

      await tester.enterText(find.byKey(const Key('ai_chat_input')), '问一句');
      // A turn walks through the database and the transport, both real async,
      // so the tap and the wait belong inside runAsync.
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('ai_chat_send')));
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });
      await tester.pumpAndSettle();

      expect(await db.select(db.aiConversations).get(), isEmpty);
      expect(await db.select(db.aiMessages).get(), isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });

  group('T-17 AI page', () {
    testWidgets('a suggestion opens its own page with the basis', (
      tester,
    ) async {
      final db = await _db();
      addTearDown(db.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            aiKeyStoreProvider.overrideWithValue(
              InMemoryAiKeyStore(apiKey: 'sk-test'),
            ),
            aiClientProvider.overrideWithValue(
              AiClient(transport: _FakeTransport()),
            ),
            aiMonthlyAnalysisProvider.overrideWith(_ReadyController.new),
          ],
          child: MaterialApp(theme: buildAppTheme(), home: const AiPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('ai_suggestion_0')));
      await tester.pumpAndSettle();

      expect(find.byType(AiSuggestionPage), findsOneWidget);
      expect(find.byKey(const Key('suggestion_text')), findsOneWidget);
      expect(find.text('餐饮 ¥1,240.00'), findsOneWidget);

      await tester.tap(find.byKey(const Key('suggestion_back')));
      await tester.pumpAndSettle();
      expect(find.byType(AiSuggestionPage), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });

    testWidgets('this month keeps only the analysis and no history note', (
      tester,
    ) async {
      final db = await _db();
      addTearDown(db.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            aiKeyStoreProvider.overrideWithValue(
              InMemoryAiKeyStore(apiKey: 'sk-test'),
            ),
            aiClientProvider.overrideWithValue(
              AiClient(transport: _FakeTransport()),
            ),
            aiMonthlyAnalysisProvider.overrideWith(_NoopController.new),
          ],
          child: MaterialApp(theme: buildAppTheme(), home: const AiPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ai_records_empty')), findsOneWidget);
      expect(find.byKey(const Key('ai_history_note')), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });
}
