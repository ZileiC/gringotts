import 'package:flutter/material.dart';

import 'motion.dart';
import 'tokens.dart';

/// Month picker used by the analysis page (UI rework P0).
///
/// A 280dp panel anchored under the month button: one year row, a 4x3 month
/// grid, and a footer that offers "回到本月". Months after today are disabled;
/// the selected month keeps the gold selection underline. The page owns the
/// scrim and positions this panel, so the widget is pure content.
class MonthPopover extends StatefulWidget {
  const MonthPopover({
    super.key,
    required this.selected,
    required this.today,
    required this.onPick,
  });

  /// Month currently displayed by the page (first day of the month).
  final DateTime selected;

  /// Today, for the footer and the future-month gate.
  final DateTime today;

  /// Called with the first day of the picked month.
  final ValueChanged<DateTime> onPick;

  @override
  State<MonthPopover> createState() => _MonthPopoverState();
}

class _MonthPopoverState extends State<MonthPopover> {
  static const int _minYear = 2000;

  /// Year currently shown by the grid, independent of the selected month so the
  /// arrows can walk back to any year.
  late int _year = widget.selected.year;

  @override
  void didUpdateWidget(covariant MonthPopover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected.year != widget.selected.year) {
      _year = widget.selected.year;
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: reduceMotion ? Duration.zero : AppMotion.popoverIn,
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, -4 * (1 - t)),
          child: Transform.scale(
            scale: 0.96 + 0.04 * t,
            alignment: Alignment.topLeft,
            child: child,
          ),
        ),
      ),
      child: _panel(context),
    );
  }

  Widget _panel(BuildContext context) {
    final today = widget.today;
    final year = _year;
    final isCurrentYear = year == today.year;
    return Semantics(
      label: '选择月份',
      child: Container(
        key: const Key('home_month_popover'),
        width: 280,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        decoration: BoxDecoration(
          color: AppColors.overlay,
          borderRadius: BorderRadius.circular(AppRadius.popover),
          border: Border.all(color: AppColors.edgeLight),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _yearRow(year),
              const SizedBox(height: 8),
              for (var row = 0; row < 3; row++) ...[
                if (row > 0) const SizedBox(height: 2),
                Row(
                  children: [
                    for (var col = 0; col < 4; col++) ...[
                      if (col > 0) const SizedBox(width: 2),
                      Expanded(
                        child: _cell(
                          month: row * 4 + col + 1,
                          year: year,
                          current:
                              year == widget.selected.year &&
                              row * 4 + col + 1 == widget.selected.month,
                          future:
                              isCurrentYear && row * 4 + col + 1 > today.month,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
              _foot(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _yearRow(int year) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _YearArrow(
          key: const Key('month_popover_year_prev'),
          icon: Icons.chevron_left,
          onTap: year > _minYear
              ? () => setState(() => _year = year - 1)
              : null,
        ),
        const SizedBox(width: 14),
        Text(
          '$year 年',
          key: const Key('month_popover_year'),
          style: const TextStyle(
            fontFamily: AppFont.serifFamily,
            fontSize: 19,
            height: 24 / 19,
            fontWeight: FontWeight.w500,
            color: AppColors.ink,
          ),
        ),
        const SizedBox(width: 14),
        _YearArrow(
          key: const Key('month_popover_year_next'),
          icon: Icons.chevron_right,
          onTap: year < widget.today.year
              ? () => setState(() => _year = year + 1)
              : null,
        ),
      ],
    );
  }

  Widget _cell({
    required int month,
    required int year,
    required bool current,
    required bool future,
  }) {
    return Opacity(
      opacity: future ? 0.3 : 1,
      child: TouchedScale(
        onTap: future ? null : () => widget.onPick(DateTime(year, month, 1)),
        pressedScale: 0.96,
        child: SizedBox(
          key: Key('month_popover_cell_$month'),
          height: 40,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Text(
                '$month 月',
                style: TextStyle(
                  fontFamily: AppFont.sansFamily,
                  fontSize: 14,
                  height: 20 / 14,
                  fontWeight: FontWeight.w500,
                  color: current ? AppColors.goldAccent : AppColors.ink,
                ),
              ),
              if (current)
                Positioned(
                  bottom: 3,
                  child: Container(
                    width: 16,
                    height: 1.5,
                    decoration: BoxDecoration(
                      color: AppColors.goldAccent,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _foot(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.only(top: 10),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.hairline)),
      ),
      child: Row(
        children: [
          Text(
            '今天 ${widget.today.month} 月 ${widget.today.day} 日',
            key: const Key('month_popover_today'),
            style: const TextStyle(
              fontFamily: AppFont.sansFamily,
              fontSize: AppFont.smallLine,
              height: 16 / 12,
              color: AppColors.inkSecondary,
            ),
          ),
          const Spacer(),
          TouchedScale(
            onTap: () => widget.onPick(
              DateTime(widget.today.year, widget.today.month, 1),
            ),
            pressedScale: 0.96,
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Text(
                '回到本月',
                key: Key('month_popover_this_month'),
                style: TextStyle(
                  fontFamily: AppFont.sansFamily,
                  fontSize: AppFont.smallLine,
                  height: 16 / 12,
                  fontWeight: FontWeight.w500,
                  color: AppColors.inkSecondary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Year stepper: walks the month grid back and forward across years.
class _YearArrow extends StatelessWidget {
  const _YearArrow({super.key, required this.icon, this.onTap});

  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return TouchedScale(
      onTap: onTap,
      pressedScale: 0.94,
      child: SizedBox(
        width: 32,
        height: 32,
        child: Icon(
          icon,
          size: 20,
          color: onTap == null
              ? AppColors.inkSecondary.withValues(alpha: 0.35)
              : AppColors.inkSecondary,
        ),
      ),
    );
  }
}
