import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app.dart';
import '../data/app_database.dart';
import '../domain/models.dart';
import 'ai_client.dart';
import 'ai_context.dart';
import 'ai_evidence.dart';
import 'ai_prompts.dart';
import 'ai_providers.dart';
import 'budget_engine.dart';

/// One suggestion of a monthly analysis: a conclusion plus the numbers behind
/// it. Both lines come from the model; nothing is computed or invented here.
class AiSuggestion {
  const AiSuggestion({required this.text, this.basis});

  final String text;
  final String? basis;
}

/// What the AI page renders for the selected month.
class AiMonthlyAnalysis {
  const AiMonthlyAnalysis({
    this.suggestions = const <AiSuggestion>[],
    this.generatedAt,
    this.fromCache = false,
    this.staleCache = false,
    this.notice,
    this.scope = AiAnalysisScope.month,
    this.evidence = AiEvidence.empty,
  });

  final List<AiSuggestion> suggestions;
  final DateTime? generatedAt;

  /// True when the text came from the cache instead of a fresh request.
  final bool fromCache;

  /// True when a request failed and the previous text is still shown.
  final bool staleCache;

  /// One-line explanation for a failure that stopped the request.
  final String? notice;

  final AiAnalysisScope scope;

  /// The numbers behind the suggestions, read in the same pass as the request
  /// so a chart can never disagree with the sentence above it.
  final AiEvidence evidence;

  bool get isEmpty => suggestions.isEmpty;
}

/// Reads the cache, builds the aggregate, and only then asks the model.
///
/// The cost gate lives here: the same fingerprint never produces a second
/// request unless the caller passes [AiAnalysisRequest.force].
class AiAnalysisRequest {
  const AiAnalysisRequest({this.force = false});

  final bool force;
}

final NotifierProvider<AiAnalysisController, AiMonthlyAnalysis>
aiMonthlyAnalysisProvider =
    NotifierProvider<AiAnalysisController, AiMonthlyAnalysis>(
      AiAnalysisController.new,
    );

class AiAnalysisController extends Notifier<AiMonthlyAnalysis> {
  bool _busy = false;

  /// Writes state only while the provider is alive: a page can be disposed
  /// mid-request, and touching a dead Ref throws.
  void _emit(AiMonthlyAnalysis value) {
    if (!ref.mounted) return;
    state = value;
  }

  @override
  AiMonthlyAnalysis build() {
    // Deliberately no watch here: watching the async configuration would rebuild
    // the notifier the moment the key store resolves and wipe a result that
    // load() had just stored. The page calls load() when the month or the
    // configuration changes, which is the only invalidation this state needs.
    return const AiMonthlyAnalysis();
  }

  /// Cache-first load; a request only happens when the fingerprint changed or
  /// [force] is true.
  Future<void> load({bool force = false}) async {
    if (_busy) return;
    _busy = true;
    try {
      // Grab every dependency synchronously, before the first await: the page
      // can be disposed mid-request, and a Ref touched after that throws.
      final month = ref.read(selectedMonthProvider);
      final configFuture = ref.read(aiConfigProvider.future);
      final repo = ref.read(aiAnalysisRepositoryProvider);
      final budgetRepo = ref.read(budgetRepositoryProvider);
      final transactionRepo = ref.read(transactionRepositoryProvider);
      final categoryRepo = ref.read(categoryRepositoryProvider);
      final assetRepo = ref.read(assetRepositoryProvider);
      final client = ref.read(aiClientProvider);

      final config = await configFuture;
      if (!config.configured) {
        _emit(const AiMonthlyAnalysis());
        return;
      }

      // Analyses are only produced for the present month: a past month is
      // read-only history and must never be back-filled (DESIGN_AI.md s2.3).
      final now = DateTime.now();
      if (month.year < now.year ||
          (month.year == now.year && month.month < now.month)) {
        _emit(const AiMonthlyAnalysis());
        return;
      }

      final key = BudgetEngine.monthKey(month);
      final cached = await repo.read(
        yearMonth: key,
        scope: AiAnalysisScope.month,
      );
      final budget = await budgetRepo.watchByMonth(key).first;
      final transactions = await transactionRepo.watchAll().first;
      final categories = await categoryRepo.watchAll().first;
      final assets = await assetRepo.watchAll().first;

      final aggregate = AiContext.forMonth(
        month: month,
        budget: budget,
        monthTransactions: _inMonth(transactions, month),
        lastMonthTransactions: _inMonth(
          transactions,
          DateTime(month.year, month.month - 1, 1),
        ),
        categories: categories,
        now: now,
        assets: assets,
      );
      // The charts on the page come from the same pass as the request.
      final evidence = AiEvidence.forMonth(
        month: month,
        budget: budget,
        transactions: transactions,
        categories: categories,
        assets: assets,
      );

      final cacheFresh =
          cached != null && cached.fingerprint == aggregate.fingerprint;
      if (cacheFresh && !force) {
        _emit(
          AiMonthlyAnalysis(
            suggestions: parseReply(cached.body),
            generatedAt: cached.generatedAt,
            fromCache: true,
            evidence: evidence,
          ),
        );
        return;
      }

      if (aggregate.body['spend'] is Map &&
          ((aggregate.body['spend'] as Map)['totalYuan'] as num?) == 0) {
        // Nothing to analyse: no request, no invented advice.
        _emit(
          AiMonthlyAnalysis(
            suggestions: const <AiSuggestion>[],
            generatedAt: cached?.generatedAt,
            fromCache: cached != null,
            evidence: evidence,
          ),
        );
        return;
      }

      final settings = config.settings;
      try {
        final reply = await client.complete(
          settings: settings,
          apiKey: config.apiKey,
          messages: <Map<String, String>>[
            <String, String>{
              'role': 'system',
              'content': AiPrompts.analysisSystem,
            },
            <String, String>{
              'role': 'user',
              'content': AiContext.userPrompt(aggregate),
            },
          ],
        );
        final suggestions = parseReply(reply);
        if (suggestions.isEmpty) {
          _emit(
            AiMonthlyAnalysis(
              suggestions: cached == null
                  ? const <AiSuggestion>[]
                  : parseReply(cached.body),
              generatedAt: cached?.generatedAt,
              fromCache: cached != null,
              staleCache: cached != null,
              notice: '这次的回复不可用，已保留上一次',
              evidence: evidence,
            ),
          );
          return;
        }
        await repo.upsert(
          yearMonth: key,
          scope: AiAnalysisScope.month,
          fingerprint: aggregate.fingerprint,
          body: reply,
          model: settings.model,
          generatedAt: DateTime.now(),
        );
        _emit(
          AiMonthlyAnalysis(
            suggestions: suggestions,
            generatedAt: DateTime.now(),
            evidence: evidence,
          ),
        );
      } on AiTransportFailure catch (failure) {
        _emit(
          AiMonthlyAnalysis(
            suggestions: cached == null
                ? const <AiSuggestion>[]
                : parseReply(cached.body),
            generatedAt: cached?.generatedAt,
            fromCache: cached != null,
            staleCache: cached != null,
            notice: messageFor(failure.kind, detail: failure.detail),
            evidence: evidence,
          ),
        );
      }
    } catch (_) {
      // A disposed provider closes the repository streams it was awaiting; the
      // page is gone, so there is nobody to report to. Real failures while the
      // provider is alive still surface.
      if (ref.mounted) rethrow;
    } finally {
      _busy = false;
    }
  }

  static List<Transaction> _inMonth(List<Transaction> rows, DateTime month) {
    return rows
        .where(
          (t) =>
              t.deletedAt == null &&
              t.occurredAt.year == month.year &&
              t.occurredAt.month == month.month,
        )
        .toList();
  }

  /// The sentence for each failure kind (DESIGN_AI.md section 10).
  /// [detail] is the machine reason ("HTTP 400", "Socket errno 7") appended to
  /// the sentence: without it a refused request and a dead network read the
  /// same on the phone.
  static String messageFor(AiErrorKind kind, {String? detail}) {
    final sentence = _sentenceFor(kind);
    if (detail == null || detail.trim().isEmpty) return sentence;
    return '$sentence · ${detail.trim()}';
  }

  static String _sentenceFor(AiErrorKind kind) => switch (kind) {
    AiErrorKind.notConfigured => '还没配置 AI',
    AiErrorKind.unauthorized => '配置里的 key 好像无效，去检查一下',
    AiErrorKind.timeout => '上游超时，稍后再试',
    AiErrorKind.network => '连不上网络',
    AiErrorKind.rateLimited => '上游限流，过几分钟再试',
    AiErrorKind.emptyReply => '这次的回复不可用，已保留上一次',
    AiErrorKind.rejected => '接口拒绝了这次请求，检查模型名和接口地址',
  };

  /// Splits the model reply into 结论 + 依据 pairs.
  ///
  /// Lines beginning with 依据 are attached to the previous conclusion; bare
  /// lines start a new one. More than four items are cut, fewer than one means
  /// the reply is unusable.
  static List<AiSuggestion> parseReply(String reply) {
    final suggestions = <AiSuggestion>[];
    for (final raw in reply.split('\n')) {
      final line = raw.trim().replaceFirst(RegExp(r'^[-*\d.、\s]+'), '');
      if (line.isEmpty) continue;
      if (line.startsWith('依据')) {
        if (suggestions.isEmpty) continue;
        final basis = line.replaceFirst(RegExp(r'^依据[：:\s]*'), '').trim();
        final last = suggestions.removeLast();
        suggestions.add(
          AiSuggestion(
            text: last.text,
            basis: basis.isEmpty ? last.basis : basis,
          ),
        );
        continue;
      }
      suggestions.add(AiSuggestion(text: line));
      if (suggestions.length >= 4) break;
    }
    return suggestions;
  }
}
