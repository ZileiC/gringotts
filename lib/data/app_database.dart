import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../domain/models.dart';
import '../domain/seed_ids.dart';

part 'app_database.g.dart';

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// Generates a new UUID string for text primary keys.
String _newUuid() => const Uuid().v4();

// ---------------------------------------------------------------------------
// Tables
// ---------------------------------------------------------------------------

/// Bookkeeping transactions. Amounts are stored as integer cents only.
class Transactions extends Table {
  @override
  String get tableName => 'transactions';

  TextColumn get id => text().clientDefault(_newUuid)();

  /// Amount stored as integer cents. Never store money as floating point.
  IntColumn get amountCents => integer()();

  /// expense / income / transfer (placeholder).
  TextColumn get type => textEnum<TransactionType>()();

  /// Nullable: category can be backfilled later (record-first philosophy).
  TextColumn get categoryId => text().nullable().references(Categories, #id)();

  TextColumn get merchant => text().nullable()();
  TextColumn get note => text().nullable()();

  DateTimeColumn get occurredAt => dateTime()();

  /// True while the record is a quick-capture draft (record-first workflow).
  BoolColumn get isDraft => boolean().withDefault(const Constant(false))();

  /// manual (M1.0) / screenshot / voice (reserved).
  TextColumn get source =>
      textEnum<TransactionSource>().clientDefault(() => TransactionSource.manual.name)();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  /// Tombstone timestamp; null means the row is alive. Never physically delete.
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Transaction categories. Nine fixed seeds are inserted on database creation;
/// users may add custom categories later.
class Categories extends Table {
  @override
  String get tableName => 'categories';

  TextColumn get id => text().clientDefault(_newUuid)();
  TextColumn get name => text()();
  TextColumn get icon => text().nullable()();
  IntColumn get sort => integer()();

  /// False for the nine built-in seeds, true for user-defined categories.
  BoolColumn get isCustom => boolean().withDefault(const Constant(false))();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Asset records. Value and sale price are stored as integer cents.
class Assets extends Table {
  @override
  String get tableName => 'assets';

  TextColumn get id => text().clientDefault(_newUuid)();
  TextColumn get name => text()();

  /// hardCurrency / digital / nonStandard / ordinary.
  TextColumn get category => textEnum<AssetCategory>()();

  /// Current value in integer cents.
  IntColumn get valueCents => integer()();
  DateTimeColumn get purchasedAt => dateTime()();

  /// Free-form note (T-21: a generated planned-savings asset records its
  /// origin here; the column is nullable for every hand-made asset).
  TextColumn get note => text().nullable()();

  /// Local file path only; photo files use content-hash naming.
  TextColumn get photoPath => text().nullable()();

  /// inService / retired / sold.
  TextColumn get status =>
      textEnum<AssetStatus>().clientDefault(() => AssetStatus.inService.name)();

  IntColumn get soldPriceCents => integer().nullable()();
  DateTimeColumn get soldAt => dateTime().nullable()();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

// ---------------------------------------------------------------------------
// Database
// ---------------------------------------------------------------------------

/// Asset photos (T-09B): multiple photos per asset, first by sort = cover.
///
/// Tombstone pattern: removals mark [deletedAt], rows are never deleted.
class AssetPhotos extends Table {
  @override
  String get tableName => 'asset_photos';

  TextColumn get id => text().clientDefault(_newUuid)();

  /// Owning asset (FK to assets.id).
  TextColumn get assetId => text().references(Assets, #id)();

  /// Absolute file path; files are content-hash named by PhotoService.
  TextColumn get path => text()();

  /// Display order; the lowest sort is the cover (main) photo.
  IntColumn get sort => integer()();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Monthly budgets (T-10). One row per calendar month, keyed by `YYYY-MM`.
///
/// `income_cents` and `savings_target_cents` are integer cents only; the
/// spendable budget (`income - savings`) is derived, never stored.
class BudgetMonths extends Table {
  @override
  String get tableName => 'budget_months';

  TextColumn get id => text().clientDefault(_newUuid)();

  /// Calendar month key in `YYYY-MM` form (e.g. `2026-09`). Unique.
  TextColumn get yearMonth => text()();

  /// Total income entered by the user for the month, in integer cents.
  IntColumn get incomeCents => integer()();

  /// Planned savings for the month, in integer cents.
  IntColumn get savingsTargetCents => integer()();

  /// When the user turned this month's plan into a savings asset (T-21).
  DateTimeColumn get savingsConfirmedAt => dateTime().nullable()();

  /// When the user answered 这个月没攒够: the month stops prompting (T-21).
  DateTimeColumn get savingsSkippedAt => dateTime().nullable()();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  /// Tombstone timestamp; null means the row is alive. Never physically delete.
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
        {yearMonth},
      ];
}

/// Cached AI analysis text, one live row per month + scope (DESIGN_AI.md s8).
///
/// Only the model's words and the input fingerprint live here - never money and
/// never a transaction, so the cache cannot rebuild a ledger from the AI side.
class AiAnalyses extends Table {
  TextColumn get id => text().clientDefault(_newUuid)();

  /// Calendar month key `YYYY-MM`.
  TextColumn get yearMonth => text()();

  /// What the text analyses: the month, or one report period.
  TextColumn get scope => textEnum<AiAnalysisScope>()();

  /// Stable hash of the aggregate input; equal means the cache stays valid.
  TextColumn get fingerprint => text()();

  /// The model's reply, as plain text.
  TextColumn get body => text()();

  /// Model id that produced [body].
  TextColumn get model => text().withDefault(const Constant(''))();

  DateTimeColumn get generatedAt => dateTime()();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  /// Tombstone timestamp; null means alive.
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
        {yearMonth, scope},
      ];
}

/// One AI conversation; the title is the first user line, shortened.
class AiConversations extends Table {
  TextColumn get id => text().clientDefault(_newUuid)();

  /// Month the first turn belongs to (`YYYY-MM`); the AI page groups by it.
  TextColumn get yearMonth => text()();

  TextColumn get title => text()();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One message inside a conversation, in order of [createdAt].
class AiMessages extends Table {
  TextColumn get id => text().clientDefault(_newUuid)();

  TextColumn get conversationId =>
      text().references(AiConversations, #id)();

  TextColumn get role => textEnum<AiMessageRole>()();

  TextColumn get content => text()();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Recurring bills and subscriptions (T-19).
///
/// Detected from repeating transactions or registered manually by the user.
/// Fixed spending does not distort statistics; derived totals stay unpersisted.
class RecurringBills extends Table {
  TextColumn get id => text().clientDefault(_newUuid)();

  TextColumn get name => text()();

  IntColumn get amountCents => integer()();

  TextColumn get categoryId => text().nullable()();

  TextColumn get period =>
      textEnum<RecurringPeriod>().withDefault(const Constant('monthly'))();

  IntColumn get billingDay => integer().nullable()();

  BoolColumn get isActive => boolean().withDefault(const Constant(true))();

  BoolColumn get autoDetected =>
      boolean().withDefault(const Constant(false))();

  DateTimeColumn get createdAt =>
      dateTime().withDefault(currentDateAndTime)();

  DateTimeColumn get updatedAt =>
      dateTime().withDefault(currentDateAndTime)();

  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(tables: [
  Transactions,
  Categories,
  Assets,
  AssetPhotos,
  BudgetMonths,
  AiAnalyses,
  AiConversations,
  AiMessages,
  RecurringBills,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 7;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await _seedCategories();
        },
        onUpgrade: (m, from, to) async {
          if (from < 7) {
            // V6 -> V7 (T-19): recurring bills and subscriptions. Additive only.
            await m.createTable(recurringBills);
          }
          if (from < 2) {
            // V1 -> V2: introduce asset_photos. Legacy single-photo assets
            // migrate their photoPath into the new table as sort 0 (cover).
            await m.createTable(assetPhotos);
            final legacy = await select(assets).get();
            final rows = <AssetPhotosCompanion>[];
            for (final asset in legacy) {
              final path = asset.photoPath;
              if (path == null || path.isEmpty) continue;
              rows.add(
                AssetPhotosCompanion.insert(
                  assetId: asset.id,
                  path: path,
                  sort: 0,
                ),
              );
            }
            if (rows.isNotEmpty) {
              await batch((b) => b.insertAll(assetPhotos, rows));
            }
          }
          if (from < 3) {
            // V2 -> V3: introduce budget_months. No backfill: months without a
            // budget are a normal state (home shows the onboarding card).
            await m.createTable(budgetMonths);
          }
          if (from < 6) {
            // V5 -> V6 (T-17): conversations and their messages. Additive only.
            await m.createTable(aiConversations);
            await m.createTable(aiMessages);
          }
          if (from < 5) {
            // V4 -> V5 (T-16): the AI analysis cache. Additive only.
            await m.createTable(aiAnalyses);
          }
          if (from < 4) {
            // V3 -> V4 (T-21): planned-savings confirmation state plus the
            // note of the generated savings asset. All added columns are
            // nullable, so existing rows keep reading without a backfill.
            //
            // assets exists since V1, so its column is always added. The two
            // budget_months columns are only missing on a genuine V3 file: a
            // V1/V2 upgrade creates that table above with the full current
            // shape, and adding them again would fail.
            await m.addColumn(assets, assets.note);
            if (from >= 3) {
              await m.addColumn(budgetMonths, budgetMonths.savingsConfirmedAt);
              await m.addColumn(budgetMonths, budgetMonths.savingsSkippedAt);
            }
          }
        },
      );

  /// Inserts the nine fixed categories (v1 seed).
  Future<void> _seedCategories() async {
    final now = DateTime.now().toUtc();
    final seeds = <CategoriesCompanion>[
      _seedRow(categoryIdDining, '餐饮', 'restaurant', 0, now),
      _seedRow(categoryIdTransport, '交通', 'commute', 1, now),
      _seedRow(categoryIdShopping, '购物', 'shopping_bag', 2, now),
      _seedRow(categoryIdHousing, '居住', 'home', 3, now),
      _seedRow(categoryIdEntertainment, '娱乐', 'sports_esports', 4, now),
      _seedRow(categoryIdStudy, '学习', 'school', 5, now),
      _seedRow(categoryIdMedical, '医疗', 'medical_services', 6, now),
      _seedRow(categoryIdGift, '人情', 'redeem', 7, now),
      _seedRow(categoryIdOther, '其他', 'category', 8, now),
    ];
    await batch((b) {
      b.insertAll(categories, seeds, mode: InsertMode.insertOrIgnore);
    });
  }

  CategoriesCompanion _seedRow(
    String id,
    String name,
    String icon,
    int sort,
    DateTime now,
  ) =>
      CategoriesCompanion.insert(
        id: Value(id),
        name: name,
        icon: Value(icon),
        sort: sort,
        isCustom: const Value(false),
        createdAt: Value(now),
        updatedAt: Value(now),
      );

  // -------------------------------------------------------------------------
  // Queries
  // -------------------------------------------------------------------------

  /// All non-deleted transactions, newest first.
  Selectable<Transaction> get liveTransactions =>
      (select(transactions)
            ..where((t) => t.deletedAt.isNull())
            ..orderBy([(u) => OrderingTerm.desc(u.occurredAt)]));

  /// All non-deleted categories ordered by the fixed sort field.
  Selectable<Category> get liveCategories =>
      (select(categories)
            ..where((c) => c.deletedAt.isNull())
            ..orderBy([(u) => OrderingTerm.asc(u.sort)]));

  /// All non-deleted assets, newest purchase first.
  Selectable<Asset> get liveAssets =>
      (select(assets)
            ..where((a) => a.deletedAt.isNull())
            ..orderBy([(u) => OrderingTerm.desc(u.purchasedAt)]));
}

// ---------------------------------------------------------------------------
// Platform connection
// ---------------------------------------------------------------------------

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, 'gringotts.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}

/// Opens the production database connection for the current platform.
AppDatabase openConnection() => AppDatabase(_openConnection());
