import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/util/bidi.dart';
import '../../../core/util/format.dart';
import '../../../services/employee_visibility.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';

/// «شهران»، «٣ أشهر»… — كالموقع.
String offerMonthsLabel(int m) => m == 1 ? 'شهر' : m == 2 ? 'شهران' : m <= 10 ? '$m أشهر' : '$m شهراً';

/// بطاقة الطلب أعلى شيت الموافقة («عرض الشهرين الخاص»): اسم العرض ومدّته، مهلته، ما يُخصم من محفظة الوكيل بموقع الشحن ورصيدها،
/// وتنبيه «لا يكفي» — الموقع لا يمنع تأكيداً بلا رصيد بل يرفض طلب المشترك نفسه (رُئي حيّاً ١ ديسمبر)، فالزرّ يُقفل قبله.
class PayOfferSheetCard extends StatelessWidget {
  const PayOfferSheetCard({super.key, required this.offer, this.walletBalance});

  /// `pay_offer` من activation-data: {id, name, type, amount, months, expires_at, created_at, balance_enough}.
  final Map<String, dynamic> offer;

  /// رصيد محفظة الوكيل بموقع الشحن (`pay_rail.balance`).
  final num? walletBalance;

  bool get short => offer['balance_enough'] == false;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    const tone = AppTone.info;
    final name = (offer['name']?.toString().trim().isNotEmpty ?? false) ? offer['name'].toString().trim() : 'عرض الشهرين الخاص';
    final months = offer['months'] is num ? (offer['months'] as num).toInt() : 2;
    final amount = offer['amount'] is num ? (offer['amount'] as num).round() : 0;
    final expires = offer['expires_at']?.toString().trim() ?? '';
    final bal = walletBalance;
    Widget row(String label, String value, {Color? color, Key? key}) => Padding(
          key: key,
          padding: const EdgeInsets.only(top: Sp.xs),
          child: Row(
            children: [
              Expanded(child: Text(label, style: AppType.muted(color: tone.onSoft), maxLines: 2, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: Sp.sm),
              Text(value, style: AppType.bodyStrong(color: color ?? tone.onSoft)),
            ],
          ),
        );
    return Container(
      key: const ValueKey('pay-offer-card'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      // تنبيهٌ ملوّن داخل الورقة: زاويته بسلّم النمط، بلا ظلّ (V4)
      decoration: Look.decor(
        BoxDecoration(
          color: tone.softBg,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: tone.softBorder),
        ),
        shadow: false,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(LucideIcons.gift300, size: 16, color: tone.fill),
              ),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Text('طلب «$name» — ${offerMonthsLabel(months)}', style: AppType.bodyStrong(color: tone.onSoft)),
              ),
            ],
          ),
          if (expires.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Sp.xs),
              child: Text('بانتظار موافقتك حتى ${iso(expires.replaceAll(' ', '\u00a0'))}', style: AppType.muted(color: tone.onSoft)),
            ),
          if (Sees.prices) row('يُخصم من محفظتك بموقع الشحن', withCurrency(formatIQD(amount))),
          if (Sees.balance && bal != null)
            row('رصيد محفظتك', withCurrency(formatIQDSigned(bal.round())),
                color: short ? AppColors.error : null, key: const ValueKey('pay-offer-wallet')),
          if (short)
            Padding(
              key: const ValueKey('pay-offer-short'),
              padding: const EdgeInsets.only(top: Sp.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(LucideIcons.triangleAlert300, size: 14, color: AppColors.error),
                  ),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: Text(
                      'رصيد محفظتك لا يكفي — اشحنها ثمّ وافق. لا تؤكّد من موقع الشحن قبل الشحن: يرفض طلب المشترك فيطلبه من جديد',
                      style: AppType.body(color: AppColors.error),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
