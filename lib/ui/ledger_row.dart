import 'package:flutter/material.dart';

import 'tokens.dart';

/// One record of a ledger: label above value, four to a row.
typedef LedgerItem = ({String label, String value, bool danger});

/// Shared ledger row for the analysis and assets pages (UI rework P0).
///
/// Four hairline-free columns under the hero number: 11pt muted label, 13pt
/// tabular value. Long values scale down instead of wrapping, so a wide money
/// figure can never push the row into a second line.
class LedgerRow extends StatelessWidget {
  const LedgerRow({super.key, required this.items});

  final List<LedgerItem> items;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  items[i].label,
                  maxLines: 1,
                  style: const TextStyle(
                    fontFamily: AppFont.sansFamily,
                    fontSize: AppFont.ledgerLabel,
                    height: 14 / 11,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.2,
                    color: AppColors.inkSecondary,
                  ),
                ),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    items[i].value,
                    maxLines: 1,
                    style: TextStyle(
                      fontFamily: AppFont.sansFamily,
                      fontSize: AppFont.ledgerValue,
                      height: 18 / 13,
                      fontWeight: FontWeight.w500,
                      color: items[i].danger
                          ? AppColors.semanticExpense
                          : AppColors.ink,
                      fontFeatures: AppFont.tabularFigures,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
