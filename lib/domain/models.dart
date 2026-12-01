/// Domain-level enums shared by the data layer and services.
///
/// All enums are persisted as text values so that adding new members never
/// breaks existing SQLite rows.
library;

/// Direction of a transaction.
///
/// `transfer` is a placeholder reserved for future bookkeeping flows.
/// There is no account system (B3 rejected), so no account field exists.
enum TransactionType { income, expense, transfer }

/// Lifecycle state of an asset.
enum AssetStatus { inService, retired, sold }

/// Asset classification (aligned with the "youshu" reference set).
enum AssetCategory { hardCurrency, digital, nonStandard, ordinary, savings }

/// Where a transaction came from.
///
/// `manual` is the only value used in M1.0; `screenshot` and `voice` are
/// reserved for future milestones.
enum TransactionSource { manual, screenshot, voice }

/// What an AI analysis was produced for (DESIGN_AI.md section 8).
///
/// `month` is the AI page's monthly analysis; the three `report*` values are the
/// statistics page's reading of one chart period.
enum AiAnalysisScope { month, reportDay, reportMonth, reportYear }

/// Who said one AI message (DESIGN_AI.md section 8).
enum AiMessageRole { user, assistant }

/// Billing frequency for recurring expenses (T-19).
enum RecurringPeriod { daily, weekly, monthly, yearly }
