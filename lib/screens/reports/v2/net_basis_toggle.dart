import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../services/report_net_basis.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'report_kit.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «احسب كلفة الباقات» (١٨ ديسمبر ٢٠٢٦ — المالك: «تمام بلش اي ضمنه وي ٢٢٠»): مفتاح أساس «الصافي» تحت البطاقة الكبرى.
/// مُشغَّل = بعد كلفة الباقات (كما كان)، مطفأ = النقديّ (المال المستلم − المصاريف). الاختيار لحساب صاحبه ([ReportNetBasis])
/// فيتبعه الموقع والتقرير الماليّ وتقرير توزيع الباقات معاً. يُعرض حين تُعرف الكلفة لصاحب الحساب وحده.
class NetBasisToggle extends StatefulWidget {
  const NetBasisToggle({super.key, this.offText, this.onText});

  /// سطر الشرح والمفتاح مطفأ / مُشغَّل — الافتراضيّ صيغة التقرير الماليّ.
  final String? offText;
  final String? onText;

  @override
  State<NetBasisToggle> createState() => _NetBasisToggleState();
}

class _NetBasisToggleState extends State<NetBasisToggle> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    ReportNetBasis.cash.addListener(_changed);
  }

  @override
  void dispose() {
    ReportNetBasis.cash.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _set(bool withCost) async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await ReportNetBasis.set(!withCost);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tl('تعذّر حفظ اختيارك الآن — أعد المحاولة'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final withCost = !ReportNetBasis.cash.value;
    return RpCard(
      padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
      child: Row(
        children: [
          const RpIconBox(icon: LucideIcons.package300, tone: RpTone.neutral, size: 30),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tl('احسب كلفة الباقات'), style: AppType.bodyBold(color: AppColors.textHi)),
                const SizedBox(height: 2),
                Text(
                  withCost
                      ? (widget.onText ?? tl('الصافي = المبيعات − المصاريف − كلفة الباقات'))
                      : (widget.offText ?? tl('الصافي = المال المستلم − المصاريف، بلا طرح كلفة الباقات')),
                  style: AppType.muted(color: AppColors.textMid),
                ),
              ],
            ),
          ),
          const SizedBox(width: Sp.sm),
          Semantics(
            label: tl('احسب كلفة الباقات'),
            child: Switch.adaptive(
              key: const ValueKey('net-basis-switch'),
              value: withCost,
              onChanged: _busy ? null : _set,
            ),
          ),
        ],
      ),
    );
  }
}
