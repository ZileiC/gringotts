import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app.dart';
import '../domain/models.dart';
import 'ai_analysis.dart';
import 'ai_client.dart';
import 'ai_context.dart';
import 'ai_prompts.dart';
import 'ai_providers.dart';
import 'budget_engine.dart';

/// State of an AI periodic report reading (T-19).
class AiReportAnalysis {
  const AiReportAnalysis({
    this.text,
    this.generatedAt,
    this.fromCache = false,
    this.staleCache = false,
    this.notice,
    this.scope = AiAnalysisScope.reportDay,
    this.isLoading = false,
  });

  final String? text;
  final DateTime? generatedAt;
  final bool fromCache;
  final bool staleCache;
  final String? notice;
  final AiAnalysisScope scope;
  final bool isLoading;

  bool get isEmpty => text == null || text!.trim().isEmpty;
}

class AiReportState {
  const AiReportState({
    this.reports = const <AiAnalysisScope, AiReportAnalysis>{},
    this.busyScopes = const <AiAnalysisScope>{},
  });

  final Map<AiAnalysisScope, AiReportAnalysis> reports;
  final Set<AiAnalysisScope> busyScopes;

  AiReportAnalysis forScope(AiAnalysisScope scope) =>
      reports[scope] ?? AiReportAnalysis(scope: scope);

  bool isBusy(AiAnalysisScope scope) => busyScopes.contains(scope);
}

final aiReportAnalysisProvider =
    NotifierProvider<AiReportController, AiReportState>(AiReportController.new);

class AiReportController extends Notifier<AiReportState> {
  void _emit(AiReportState value) {
    if (!ref.mounted) return;
    state = value;
  }

  @override
  AiReportState build() {
    return const AiReportState();
  }

  /// Loads report reading for [scope] (cache-first, cost-gated).
  Future<void> load(AiAnalysisScope scope, {bool force = false}) async {
    if (state.isBusy(scope)) return;
    _emit(
      AiReportState(
        reports: state.reports,
        busyScopes: {...state.busyScopes, scope},
      ),
    );

    try {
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
        _updateScope(scope, AiReportAnalysis(scope: scope));
        return;
      }

      final key = BudgetEngine.monthKey(month);
      final cached = await repo.read(yearMonth: key, scope: scope);
      final budget = await budgetRepo.watchByMonth(key).first;
      final transactions = await transactionRepo.watchAll().first;
      final categories = await categoryRepo.watchAll().first;
      final assets = await assetRepo.watchAll().first;
      final allBudgets = await budgetRepo.listMonths();

      final now = DateTime.now();
      final aggregate = AiContext.forReport(
        scope: scope,
        month: month,
        budget: budget,
        transactions: transactions,
        categories: categories,
        now: now,
        assets: assets,
        allBudgets: allBudgets,
      );

      final cacheFresh =
          cached != null && cached.fingerprint == aggregate.fingerprint;
      if (cacheFresh && !force) {
        _updateScope(
          scope,
          AiReportAnalysis(
            text: cached.body,
            generatedAt: cached.generatedAt,
            fromCache: true,
            scope: scope,
          ),
        );
        return;
      }

      final spendObj = aggregate.body['spend'];
      if (spendObj is Map && (spendObj['totalYuan'] as num?) == 0) {
        _updateScope(
          scope,
          AiReportAnalysis(
            text: null,
            generatedAt: cached?.generatedAt,
            fromCache: cached != null,
            scope: scope,
            notice: '当前周期暂无支出记录',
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
              'content': AiPrompts.reportSystem,
            },
            <String, String>{
              'role': 'user',
              'content': AiContext.userReportPrompt(aggregate, scope),
            },
          ],
        );

        final text = reply.trim();
        final generatedAt = DateTime.now();

        await repo.upsert(
          yearMonth: key,
          scope: scope,
          fingerprint: aggregate.fingerprint,
          body: text,
          model: settings.model,
          generatedAt: generatedAt,
        );

        _updateScope(
          scope,
          AiReportAnalysis(
            text: text,
            generatedAt: generatedAt,
            fromCache: false,
            scope: scope,
          ),
        );
      } on AiTransportFailure catch (failure) {
        final prev = state.forScope(scope);
        _updateScope(
          scope,
          AiReportAnalysis(
            text: prev.text,
            generatedAt: prev.generatedAt,
            fromCache: prev.fromCache,
            staleCache: prev.text != null,
            notice: AiAnalysisController.messageFor(
              failure.kind,
              detail: failure.detail,
            ),
            scope: scope,
          ),
        );
      }
    } catch (_) {
      if (ref.mounted) rethrow;
    } finally {
      final nextBusy = Set<AiAnalysisScope>.from(state.busyScopes)
        ..remove(scope);
      _emit(AiReportState(reports: state.reports, busyScopes: nextBusy));
    }
  }

  void _updateScope(AiAnalysisScope scope, AiReportAnalysis analysis) {
    if (!ref.mounted) return;
    final nextReports = Map<AiAnalysisScope, AiReportAnalysis>.from(
      state.reports,
    );
    nextReports[scope] = analysis;
    final nextBusy = Set<AiAnalysisScope>.from(state.busyScopes)..remove(scope);
    _emit(AiReportState(reports: nextReports, busyScopes: nextBusy));
  }
}
