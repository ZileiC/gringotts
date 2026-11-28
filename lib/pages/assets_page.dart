import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../app/app.dart';
import '../data/app_database.dart';
import '../data/repositories/asset_photo_repository.dart';
import '../data/repositories/repositories.dart';
import '../domain/models.dart';
import '../pages/asset_detail_page.dart';
import '../services/cpd_calculator.dart';
import '../services/photo_service.dart';
import '../ui/ledger_pill.dart';
import '../ui/ledger_row.dart';
import '../ui/money_format.dart';
import '../ui/motion.dart';
import '../ui/tokens.dart';

/// Asset portfolio page (UI rework P0, ledger layout).
///
/// Same language as the analysis page: a hairline top bar, the net value as
/// the page's one brand number, a four-figure ledger, then the holdings as
/// hairline rows with their real cost per day. Actions (edit / sell / retire /
/// delete) live on the detail page; the list row is a navigation target.
class AssetsPage extends ConsumerStatefulWidget {
  const AssetsPage({super.key});

  @override
  ConsumerState<AssetsPage> createState() => _AssetsPageState();
}

class _AssetsPageState extends ConsumerState<AssetsPage> {
  final ScrollController _scroll = ScrollController();

  /// True once the list scrolls: the top bar then grows its hairline.
  bool _scrolled = false;

  AssetRepository get _repo => ref.read(assetRepositoryProvider);
  AssetPhotoRepository get _photoRepo => ref.read(assetPhotoRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    final next = _scroll.offset > 6;
    if (next != _scrolled) setState(() => _scrolled = next);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _AssetsTopBar(
              scrolled: _scrolled,
              onAdd: () => _openAddSheet(context),
            ),
            Expanded(
              child: StreamBuilder<List<Asset>>(
                stream: _repo.watchAll(),
                builder: (context, snapshot) {
                  final assets = snapshot.data ?? const <Asset>[];
                  final portfolio = AssetPortfolio.breakdown(assets);
                  final inService = assets
                      .where((a) => a.status == AssetStatus.inService)
                      .toList();
                  final sold = assets
                      .where((a) => a.status == AssetStatus.sold)
                      .toList();
                  final retired = assets
                      .where((a) => a.status == AssetStatus.retired)
                      .toList();

                  return ListView(
                    controller: _scroll,
                    physics: const InertialScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.analysisPadH,
                      AppSpacing.analysisTop,
                      AppSpacing.analysisPadH,
                      AppSpacing.analysisTail,
                    ),
                    children: [
                      // Sink-away hero (DESIGN_T09 5B): the number lifts away
                      // as the list scrolls, the list stays the page.
                      SinkAwayHeader(
                        controller: _scroll,
                        child: _NetValueHero(
                          portfolio: portfolio,
                          inServiceCount: inService.length,
                        ),
                      ),
                      if (assets.isEmpty)
                        _EmptyAssets(onAdd: () => _openAddSheet(context))
                      else ...[
                        if (inService.isNotEmpty) ...[
                          const SizedBox(height: AppSpacing.analysisSectionGap),
                          _SectionHead('服役中', count: inService.length),
                          ..._withDividers(
                            inService
                                .map(
                                  (a) => _AssetRow(
                                    asset: a,
                                    photoRepo: _photoRepo,
                                  ),
                                )
                                .toList(),
                          ),
                        ],
                        if (retired.isNotEmpty) ...[
                          const SizedBox(height: AppSpacing.analysisSectionGap),
                          _SectionHead('已退役', count: retired.length),
                          ..._withDividers(
                            retired
                                .map(
                                  (a) => _AssetRow(
                                    asset: a,
                                    photoRepo: _photoRepo,
                                  ),
                                )
                                .toList(),
                          ),
                        ],
                        if (sold.isNotEmpty) ...[
                          const SizedBox(height: AppSpacing.analysisSectionGap),
                          _SectionHead('已卖出', count: sold.length),
                          ..._withDividers(
                            sold
                                .map(
                                  (a) =>
                                      _SoldRow(asset: a, photoRepo: _photoRepo),
                                )
                                .toList(),
                          ),
                        ],
                      ],
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Hairlines between records, never after the last one.
  List<Widget> _withDividers(List<Widget> rows) {
    final widgets = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) {
        widgets.add(
          const Divider(height: 1, thickness: 1, color: AppColors.hairline),
        );
      }
      widgets.add(rows[i]);
    }
    return widgets;
  }

  void _openAddSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      barrierColor: const Color(0x9E050505),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const _AddAssetSheet(),
    );
  }
}

/// Fixed 56dp top bar: page title on the left, 添加 pill on the right.
class _AssetsTopBar extends StatelessWidget {
  const _AssetsTopBar({required this.scrolled, required this.onAdd});

  final bool scrolled;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedContainer(
      key: const Key('assets_top_bar'),
      height: AppSpacing.analysisTopBar,
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.analysisPadH),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: scrolled ? AppColors.hairline : Colors.transparent,
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: [
          const Text(
            '资产档案',
            style: TextStyle(
              fontFamily: AppFont.sansFamily,
              fontSize: 15,
              height: 20 / 15,
              fontWeight: FontWeight.w500,
              color: AppColors.ink,
            ),
          ),
          const Spacer(),
          LedgerPill(
            pillKey: const Key('assets_add_button'),
            label: '添加',
            onTap: onAdd,
          ),
        ],
      ),
    );
  }
}

/// Net value hero: the page's one brand number plus the four portfolio figures.
class _NetValueHero extends StatelessWidget {
  const _NetValueHero({required this.portfolio, required this.inServiceCount});

  final ({
    int inServiceCents,
    int soldRealizedCents,
    int retiredCents,
    int netCents,
  })
  portfolio;
  final int inServiceCount;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('总资产净值', style: _Text.eyebrow),
        const SizedBox(height: 6),
        CountUpNumber(
          key: const Key('assets_net_value'),
          valueCents: portfolio.netCents,
          builder: (context, cents) => FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: ShaderMask(
              shaderCallback: (bounds) =>
                  AppGradient.goldText.createShader(bounds),
              child: Text(
                MoneyFormat.yuan(cents),
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  fontFamily: AppFont.numberFamily,
                  fontSize: AppFont.brandNumber,
                  height: AppFont.heroLine / AppFont.heroNumber,
                  fontWeight: FontWeight.w600,
                  color: AppColors.goldAccent,
                  fontFeatures: AppFont.tabularFigures,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.analysisLedgerGap),
        const Divider(height: 1, thickness: 1, color: AppColors.hairline),
        const SizedBox(height: AppSpacing.analysisLedgerPadTop),
        LedgerRow(
          items: [
            (
              label: '服役',
              value: MoneyFormat.yuan(portfolio.inServiceCents),
              danger: false,
            ),
            (
              label: '退役',
              value: MoneyFormat.yuan(portfolio.retiredCents),
              danger: false,
            ),
            (
              label: '已实现',
              value: MoneyFormat.yuan(portfolio.soldRealizedCents),
              danger: false,
            ),
            (label: '在用', value: '$inServiceCount 件', danger: false),
          ],
        ),
      ],
    );
  }
}

/// Section heading: serif title, count on the right.
class _SectionHead extends StatelessWidget {
  const _SectionHead(this.title, {required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(title, style: _Text.sectionTitle),
        const Spacer(),
        Text(
          '$count 件',
          style: _Text.smallLine.copyWith(fontFeatures: AppFont.tabularFigures),
        ),
      ],
    );
  }
}

/// One holding: cover, name + category/held days, value + cost per day.
class _AssetRow extends StatelessWidget {
  const _AssetRow({required this.asset, required this.photoRepo});

  final Asset asset;
  final AssetPhotoRepository photoRepo;

  @override
  Widget build(BuildContext context) {
    final days = CpdCalculator.heldDays(
      purchasedAt: asset.purchasedAt,
      asOf: DateTime.now(),
      soldAt: asset.soldAt,
    );
    final cpd = CpdCalculator.cpdForAsset(asset);
    final retired = asset.status == AssetStatus.retired;
    final meta = retired
        ? '已退役 · 持有 $days 天'
        : '${_categoryLabel(asset.category)} · 持有 $days 天';

    return TouchedScale(
      pressedScale: 0.98,
      onTap: () => Navigator.of(context).push(
        HeroRelayRoute<void>(
          builder: (_) => AssetDetailPage(assetId: asset.id),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Hero(
              tag: 'asset_photo_${asset.id}_0',
              curve: Curves.easeOutCubic,
              child: _AssetCover(asset: asset, photoRepo: photoRepo),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    asset.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _Text.rowTitle,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _Text.rowMeta,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(MoneyFormat.yuan(asset.valueCents), style: _Text.rowValue),
                const SizedBox(height: 3),
                Text(
                  '${MoneyFormat.yuan(cpd)}/天',
                  style: retired ? _Text.rowMeta : _Text.rowCpd,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Sold row: realization on the right, buy → sell in the meta line.
class _SoldRow extends StatelessWidget {
  const _SoldRow({required this.asset, required this.photoRepo});

  final Asset asset;
  final AssetPhotoRepository photoRepo;

  @override
  Widget build(BuildContext context) {
    final profit = CpdCalculator.realizedProfitCents(asset);
    final retention = CpdCalculator.retentionPermille(asset);
    final netCost = CpdCalculator.netCostCentsForAsset(asset);
    final profitText = profit >= 0
        ? '+${MoneyFormat.yuan(profit)}'
        : MoneyFormat.signed(profit);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Hero(
            tag: 'asset_photo_${asset.id}_0',
            curve: Curves.easeOutCubic,
            child: _AssetCover(asset: asset, photoRepo: photoRepo),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  asset.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _Text.rowTitle,
                ),
                const SizedBox(height: 3),
                Text(
                  '保值率 ${(retention / 10).toStringAsFixed(1)}%',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _Text.rowMeta,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                profitText,
                style: _Text.rowValue.copyWith(
                  color: profit >= 0
                      ? AppColors.semanticIncome
                      : AppColors.semanticExpense,
                ),
              ),
              const SizedBox(height: 3),
              Text('净成本 ${MoneyFormat.yuan(netCost)}/天', style: _Text.rowMeta),
            ],
          ),
        ],
      ),
    );
  }
}

/// Empty portfolio: say what an asset is and offer the one action.
class _EmptyAssets extends StatelessWidget {
  const _EmptyAssets({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpacing.analysisSectionGap),
        const Text('还没有记录资产', style: _Text.sectionTitle),
        const SizedBox(height: 6),
        Text('相机、主机、黄金这类东西都算。记进来就能看到真实日成本。', style: _Text.body),
        const SizedBox(height: AppSpacing.m),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            key: const Key('assets_empty_add'),
            onPressed: onAdd,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 44),
              foregroundColor: AppColors.goldAccent,
              side: const BorderSide(color: AppColors.goldLine),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.recordPill),
              ),
              textStyle: const TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
            child: const Text('添加资产'),
          ),
        ),
      ],
    );
  }
}

/// Cover thumbnail of an asset row.
///
/// Reads asset_photos (cover = lowest sort) through the shared
/// [AssetPhotoRepository.displayPaths] helper, falling back to the legacy
/// single `Asset.photoPath`. The detail hero wall uses the same helper, so a
/// set-cover swap can never diverge between the list and the detail page.
class _AssetCover extends StatelessWidget {
  const _AssetCover({required this.asset, required this.photoRepo});

  final Asset asset;
  final AssetPhotoRepository photoRepo;

  static const double _size = 48;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<AssetPhoto>>(
      stream: photoRepo.watchForAsset(asset.id).watch(),
      builder: (context, snapshot) {
        final paths = AssetPhotoRepository.displayPaths(
          photos: snapshot.data ?? const <AssetPhoto>[],
          legacyPath: asset.photoPath,
        );
        final cover = paths.isEmpty ? null : paths.first;
        if (cover == null || !File(cover).existsSync()) {
          return Container(
            width: _size,
            height: _size,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.recordPill),
            ),
            child: const Icon(
              Icons.inventory_2,
              size: 18,
              color: AppColors.inkSecondary,
            ),
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.recordPill),
          child: Image.file(
            File(cover),
            key: Key('asset_cover_${asset.id}'),
            width: _size,
            height: _size,
            fit: BoxFit.cover,
          ),
        );
      },
    );
  }
}

String _categoryLabel(AssetCategory category) => switch (category) {
  AssetCategory.hardCurrency => '硬通货',
  AssetCategory.digital => '数码',
  AssetCategory.nonStandard => '非标品',
  AssetCategory.ordinary => '普通',
  AssetCategory.savings => '存款',
};

/// Text styles for this page; values come from tokens.
abstract final class _Text {
  static const TextStyle eyebrow = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: AppFont.eyebrow,
    height: 16 / 12,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.2,
    color: AppColors.inkSecondary,
  );

  static const TextStyle sectionTitle = TextStyle(
    fontFamily: AppFont.serifFamily,
    fontSize: AppFont.sectionTitle,
    height: AppFont.sectionTitleLine / AppFont.sectionTitle,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.2,
    color: AppColors.ink,
  );

  static const TextStyle rowTitle = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: 15,
    height: 22 / 15,
    fontWeight: FontWeight.w500,
    color: AppColors.ink,
  );

  static const TextStyle rowValue = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: 15,
    height: 22 / 15,
    fontWeight: FontWeight.w500,
    color: AppColors.ink,
    fontFeatures: AppFont.tabularFigures,
  );

  static const TextStyle rowMeta = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: AppFont.smallLine,
    height: 16 / 12,
    color: AppColors.inkSecondary,
  );

  static const TextStyle rowCpd = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: AppFont.ledgerValue,
    height: 18 / 13,
    fontWeight: FontWeight.w500,
    color: AppColors.goldAccent,
    fontFeatures: AppFont.tabularFigures,
  );

  static const TextStyle body = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: AppFont.aiBody,
    height: AppFont.aiBodyLine / AppFont.aiBody,
    color: AppColors.inkSecondary,
  );

  static const TextStyle smallLine = TextStyle(
    fontFamily: AppFont.sansFamily,
    fontSize: AppFont.smallLine,
    height: 16 / 12,
    color: AppColors.inkSecondary,
  );
}

/// Bottom-sheet form to add an asset with photo pipeline.
class _AddAssetSheet extends ConsumerStatefulWidget {
  const _AddAssetSheet();

  @override
  ConsumerState<_AddAssetSheet> createState() => _AddAssetSheetState();
}

class _AddAssetSheetState extends ConsumerState<_AddAssetSheet> {
  final _nameController = TextEditingController();
  final _valueController = TextEditingController();
  AssetCategory _category = AssetCategory.ordinary;
  DateTime _purchasedAt = DateTime.now();
  final List<String> _photoPaths = <String>[];
  bool _saving = false;

  AssetRepository get _repo => ref.read(assetRepositoryProvider);
  AssetPhotoRepository get _photoRepo => ref.read(assetPhotoRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _nameController.addListener(_onFieldChanged);
    _valueController.addListener(_onFieldChanged);
  }

  void _onFieldChanged() => setState(() {});

  bool get _canSave {
    final yuan = double.tryParse(_valueController.text.trim());
    return !_saving &&
        _nameController.text.trim().isNotEmpty &&
        yuan != null &&
        yuan > 0;
  }

  String get _dateText =>
      '${_purchasedAt.year}-'
      '${_purchasedAt.month.toString().padLeft(2, '0')}-'
      '${_purchasedAt.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _purchasedAt,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (date != null) setState(() => _purchasedAt = date);
  }

  @override
  void dispose() {
    _nameController.removeListener(_onFieldChanged);
    _valueController.removeListener(_onFieldChanged);
    _nameController.dispose();
    _valueController.dispose();
    super.dispose();
  }

  Future<void> _pickPhotos(ImageSource source) async {
    final picker = ImagePicker();
    final dir = await getApplicationSupportDirectory();
    final photosDir = '${dir.path}${Platform.pathSeparator}photos';
    if (source == ImageSource.camera) {
      final picked = await picker.pickImage(source: source, imageQuality: 95);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      final saved = await PhotoService.saveCompressed(
        bytes,
        directory: photosDir,
      );
      setState(() => _photoPaths.add(saved));
      return;
    }
    final picked = await picker.pickMultiImage(imageQuality: 95);
    if (picked.isEmpty) return;
    for (final x in picked) {
      final bytes = await x.readAsBytes();
      final saved = await PhotoService.saveCompressed(
        bytes,
        directory: photosDir,
      );
      _photoPaths.add(saved);
    }
    setState(() {});
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    final yuan = double.tryParse(_valueController.text.trim());
    if (name.isEmpty || yuan == null || yuan <= 0 || _saving) return;
    setState(() => _saving = true);
    final asset = await _repo.create(
      name: name,
      category: _category,
      valueCents: (yuan * 100).round(),
      purchasedAt: _purchasedAt,
      photoPath: _photoPaths.isEmpty ? null : _photoPaths.first,
    );
    if (_photoPaths.isNotEmpty) {
      await _photoRepo.createAll(asset.id, _photoPaths);
    }
    if (mounted) Navigator.of(context).pop();
  }

  static const List<AssetCategory> _categories = <AssetCategory>[
    AssetCategory.hardCurrency,
    AssetCategory.digital,
    AssetCategory.nonStandard,
    AssetCategory.ordinary,
  ];

  /// One hairline field: label above, borderless input, gold focus underline.
  Widget _field({
    required String label,
    required String hint,
    required TextEditingController controller,
    bool number = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: TextField(
        controller: controller,
        keyboardType: number
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        style: const TextStyle(
          fontFamily: AppFont.sansFamily,
          fontSize: 17,
          height: 24 / 17,
          color: AppColors.ink,
        ),
        cursorColor: AppColors.goldAccent,
        decoration: InputDecoration(
          filled: false,
          labelText: label,
          floatingLabelBehavior: FloatingLabelBehavior.always,
          labelStyle: const TextStyle(
            fontFamily: AppFont.sansFamily,
            fontSize: 12,
            height: 16 / 12,
            color: AppColors.inkSecondary,
          ),
          hintText: hint,
          hintStyle: const TextStyle(
            fontFamily: AppFont.sansFamily,
            fontSize: 17,
            height: 24 / 17,
            color: Color(0xFF5C5546),
          ),
          isDense: true,
          contentPadding: const EdgeInsets.only(top: 4, bottom: 10),
          border: const UnderlineInputBorder(
            borderSide: BorderSide(color: AppColors.hairline),
          ),
          enabledBorder: const UnderlineInputBorder(
            borderSide: BorderSide(color: AppColors.hairline),
          ),
          focusedBorder: const UnderlineInputBorder(
            borderSide: BorderSide(color: AppColors.goldLine),
          ),
        ),
      ),
    );
  }

  Widget _categoryChip(AssetCategory category) {
    final selected = category == _category;
    return GestureDetector(
      onTap: () => setState(() => _category = category),
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppColors.goldContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.s),
          border: Border.all(
            color: selected ? AppColors.goldLine : AppColors.hairline,
          ),
        ),
        child: Text(
          _categoryLabel(category),
          style: TextStyle(
            fontFamily: AppFont.sansFamily,
            fontSize: 13,
            height: 18 / 13,
            color: selected ? AppColors.goldAccent : AppColors.inkSecondary,
          ),
        ),
      ),
    );
  }

  Widget _link(String label, VoidCallback onTap) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        minimumSize: Size.zero,
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: AppColors.goldAccent,
        textStyle: const TextStyle(
          fontFamily: AppFont.sansFamily,
          fontSize: 13,
          height: 19 / 13,
        ),
      ),
      child: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.86,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: AppColors.edgeLight,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  const Text('添加资产', style: _Text.sectionTitle),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.fromLTRB(8, 6, 0, 6),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: AppColors.inkSecondary,
                      textStyle: const TextStyle(
                        fontFamily: AppFont.sansFamily,
                        fontSize: 13,
                        height: 19 / 13,
                      ),
                    ),
                    child: const Text('取消'),
                  ),
                ],
              ),
              _field(
                label: '名称',
                hint: '富士 X100VI',
                controller: _nameController,
              ),
              _field(
                label: '价值（元）',
                hint: '0.00',
                controller: _valueController,
                number: true,
              ),
              const Padding(
                padding: EdgeInsets.only(top: 18, bottom: 8),
                child: Text('类别', style: _Text.smallLine),
              ),
              Row(
                children: [
                  for (var i = 0; i < _categories.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(child: _categoryChip(_categories[i])),
                  ],
                ],
              ),
              InkWell(
                onTap: _pickDate,
                child: Container(
                  margin: const EdgeInsets.only(top: 18),
                  padding: const EdgeInsets.only(bottom: 12),
                  decoration: const BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: AppColors.hairline),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Text('购入日期', style: _Text.smallLine),
                      const Spacer(),
                      Text(
                        _dateText,
                        style: const TextStyle(
                          fontFamily: AppFont.sansFamily,
                          fontSize: 15,
                          height: 22 / 15,
                          color: AppColors.ink,
                          fontFeatures: AppFont.tabularFigures,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(
                        Icons.chevron_right,
                        size: 16,
                        color: AppColors.inkSecondary,
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 18),
                child: Row(
                  children: [
                    _link('相册', () => _pickPhotos(ImageSource.gallery)),
                    const SizedBox(width: 18),
                    _link('拍照', () => _pickPhotos(ImageSource.camera)),
                    const Spacer(),
                    const Text('可多选，自动压缩', style: _Text.smallLine),
                  ],
                ),
              ),
              if (_photoPaths.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.s),
                  child: SizedBox(
                    height: 72,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _photoPaths.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(width: AppSpacing.s),
                      itemBuilder: (context, index) {
                        return Stack(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(AppRadius.s),
                              child: Image.file(
                                File(_photoPaths[index]),
                                width: 64,
                                height: 64,
                                fit: BoxFit.cover,
                              ),
                            ),
                            Positioned(
                              top: 0,
                              right: 0,
                              child: GestureDetector(
                                onTap: () =>
                                    setState(() => _photoPaths.removeAt(index)),
                                child: const Icon(
                                  Icons.cancel,
                                  size: 20,
                                  color: AppColors.inkSecondary,
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              const SizedBox(height: 24),
              SizedBox(
                height: 48,
                child: OutlinedButton(
                  key: const Key('asset_save'),
                  onPressed: _canSave ? _save : null,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.goldAccent,
                    disabledForegroundColor: AppColors.goldAccent.withValues(
                      alpha: 0.4,
                    ),
                    side: BorderSide(
                      color: _canSave
                          ? AppColors.goldLine
                          : AppColors.goldLine.withValues(alpha: 0.4),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.recordPill),
                    ),
                    textStyle: const TextStyle(
                      fontFamily: AppFont.sansFamily,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  child: const Text('保存'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
