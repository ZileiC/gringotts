import 'package:flutter/material.dart';

import 'motion.dart';
import 'tokens.dart';

/// The one pill control of the ledger pages (UI rework P0): 记一笔 on the
/// analysis page, 添加 on the assets page.
///
/// 36dp tall, hairline border, 10dp radius, a 14pt label and a gold glyph.
/// The key lands on the pill body so size and label assertions can find it.
class LedgerPill extends StatelessWidget {
  const LedgerPill({
    super.key,
    required this.pillKey,
    required this.label,
    required this.onTap,
    this.icon = Icons.add,
  });

  final Key pillKey;
  final String label;
  final VoidCallback? onTap;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return TouchedScale(
      onTap: onTap,
      pressedScale: 0.97,
      pressDuration: AppMotion.pressFast,
      child: Container(
        key: pillKey,
        height: AppSpacing.analysisRecordHeight,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.recordPill),
          border: Border.all(color: AppColors.hairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontFamily: AppFont.sansFamily,
                fontSize: 14,
                height: 20 / 14,
                fontWeight: FontWeight.w500,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(width: 6),
            Icon(icon, size: 16, color: AppColors.goldAccent),
          ],
        ),
      ),
    );
  }
}
