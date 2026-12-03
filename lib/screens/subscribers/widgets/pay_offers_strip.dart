import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/pay_offers_api.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/format.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../models/subscriber.dart';
import '../../../services/active_company.dart';
import '../../../services/employee_visibility.dart';
import '../../../services/provider_limits.dart';
import '../../../services/subscriber_events.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../sheets/activate_sheet.dart';
import 'pay_offer_card.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «عرض الشهرين الخاص» (فايبر الجزيرة، ٢ ديسمبر) — شريطٌ أعلى قائمة المشتركين: «N طلبات «عرض الشهرين» بانتظار موافقتك» ⇒ قائمتها،
/// و«موافقة» تفتح شيت التفعيل بالطلب (نقدي/دين/جزئي عندنا، والتأكيد من محفظة الوكيل بموقع الشحن). لا سؤال لغير صفحات فايبر
/// الجزيرة، ولا شيء يظهر حين الميزة مطفأة للصفحة (`on:false`) أو بلا طلبات أو بلا صلاحيّة «تفعيل». يُقرأ عند الفتح، وكلّ دقيقةٍ
/// والتطبيق ظاهر، وعند الرجوع إليه، وبعد كلّ عمليّةٍ على مشترك.
class PayOffersStrip extends StatefulWidget {
  const PayOffersStrip({super.key});

  @override
  State<PayOffersStrip> createState() => _PayOffersStripState();
}

class _PayOffersStripState extends State<PayOffersStrip> {
  List<PayOffer> _items = const [];
  Timer? _poll;
  AppLifecycleListener? _life;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_fetch());
    _poll = Timer.periodic(const Duration(seconds: 60), (_) => _fetch());
    _life = AppLifecycleListener(onResume: _onChange);
    SubscriberEvents.dataChanged.addListener(_onChange);
    ActiveCompany.listenable.addListener(_onChange);
  }

  @override
  void dispose() {
    _poll?.cancel();
    _life?.dispose();
    SubscriberEvents.dataChanged.removeListener(_onChange);
    ActiveCompany.listenable.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() => unawaited(_fetch());

  Future<void> _fetch({bool fresh = false}) async {
    // صفحات فايبر الجزيرة وحدها ([sessionIsJazeeraFiber]) — كالموقع (`user.id` بـ`ftth:`)
    if (!sessionIsJazeeraFiber) {
      if (_items.isNotEmpty && mounted) setState(() => _items = const []);
      return;
    }
    // في الخلفيّة لا سؤال (الإشعار يصل من الخادم) — والرجوع يسأل ([AppLifecycleListener.onResume])
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) return;
    if (_busy) return;
    _busy = true;
    try {
      final r = await PayOffersApi.list(fresh: fresh);
      // تعذّرت القراءة ⇒ يبقى ما يُعرض حتى القراءة التالية
      if (!mounted || r == null) return;
      setState(() => _items = r.items);
    } finally {
      _busy = false;
    }
  }

  Future<void> _open() async {
    await showPayOffersSheet(context, initial: _items);
    if (mounted) unawaited(_fetch(fresh: true));
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (_items.isEmpty) return const SizedBox.shrink();
    const tone = AppTone.info;
    final n = _items.length;
    return Material(
      key: const ValueKey('pay-offers-strip'),
      color: tone.softBg,
      child: InkWell(
        onTap: _open,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.sm),
          child: Row(
            children: [
              Icon(LucideIcons.gift300, size: 14, color: tone.fill),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Text(
                  n == 1 ? tl('طلب «عرض الشهرين» بانتظار موافقتك') : tl('{0} طلبات «عرض الشهرين» بانتظار موافقتك', [iso('$n')]),
                  style: AppType.bodyStrong(color: tone.onSoft),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: Sp.sm),
              Icon(tlChevronFwd, size: 16, color: tone.fill),
            ],
          ),
        ),
      ),
    );
  }
}

/// قائمة الطلبات المعلّقة («عرض الشهرين») — تُقرأ طازجةً عند الفتح وبعد كلّ موافقة. [initial] ما يعرضه الشريط حتى تصل.
Future<void> showPayOffersSheet(BuildContext context, {List<PayOffer>? initial}) => showAppSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _PayOffersSheet(initial: initial),
    );

/// إشعار «طلب عرض الشهرين» (`type: pay_offer` — يرسله الخادم لصاحب الصفحة عند كلّ طلبٍ جديد) ⇒ قائمة الطلبات. لشركةٍ أخرى من شركات
/// الحساب: الموجِّه يبدّل إليها أوّلاً ([CompanyPush]) ثمّ يصل هنا.
Future<bool> openPayOfferPush(NavigatorState nav, Map<String, String> data) async {
  if (data['type'] != 'pay_offer') return false;
  if (!nav.mounted) return true;
  await showPayOffersSheet(nav.context);
  return true;
}

class _PayOffersSheet extends StatefulWidget {
  const _PayOffersSheet({this.initial});
  final List<PayOffer>? initial;

  @override
  State<_PayOffersSheet> createState() => _PayOffersSheetState();
}

class _PayOffersSheetState extends State<_PayOffersSheet> {
  List<PayOffer>? _items;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _items = widget.initial;
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    final r = await PayOffersApi.list(fresh: true);
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (r == null) {
        _failed = true;
      } else {
        _items = r.items;
      }
    });
  }

  Future<void> _approve(PayOffer o) async {
    final idx = o.idx;
    if (idx == null) return;
    final sub = Subscriber.fromJson({
      'idx': idx,
      'username': o.username,
      'firstname': o.name ?? '',
      if (o.profileName != null) 'profile_name': o.profileName,
      if (o.expiration != null) 'expiration': o.expiration,
    });
    await showActivateSheet(context, sub, offerId: o.id);
    // وافق أو أغلق — حال الطلب عند الموقع قد تغيّر (تأكّد، سقطت مهلته، رفضه الموقع): القائمة تقوله
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final items = _items;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.gift300,
        // قصيرٌ يتّسع بأضيق شاشة وخطٍّ ١٫٢ — وكلّ صفٍّ يقول «عرض الشهرين الخاص — شهران»
        title: tl('طلبات العرض'),
        subtitle: tl('من تطبيق المشترك — المبلغ يُخصم من محفظتك بموقع الشحن'),
        subtitleMaxLines: 2,
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (items == null && _loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Sp.mega),
              child: Center(child: CircularProgressIndicator(color: AppColors.brandAccent, strokeWidth: 2.5)),
            )
          else if (items == null && _failed)
            _note(tl('تعذّرت قراءة الطلبات من موقع الشحن الآن'), retry: true)
          else if (items == null || items.isEmpty)
            _note(tl('لا طلبات بانتظار موافقتك الآن'))
          else ...[
            if (_failed) ...[
              _note(tl('تعذّر تحديث القائمة — المعروض آخر ما قُرئ'), retry: true),
              const SizedBox(height: Sp.sm),
            ],
            for (final o in items) ...[
              _row(o),
              const SizedBox(height: Sp.sm),
            ],
          ],
        ],
      ),
    );
  }

  Widget _note(String text, {bool retry = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Sp.lg),
        child: Column(
          children: [
            Text(text, style: AppType.body(color: AppColors.textMid), textAlign: TextAlign.center),
            if (retry) TextButton(onPressed: _loading ? null : _load, child: Text('common.retry'.tr())),
          ],
        ),
      );

  Widget _row(PayOffer o) {
    final name = o.name ?? (Sees.usernames ? o.username : tl('مشترك'));
    final sub = <String>[
      if (Sees.usernames && o.name != null) iso(o.username),
      // التاريخ والساعة لا يفترقان على سطرين (مسافةٌ لا تنكسر)
      if (o.expiresAt != null) tl('المهلة حتى {0}', [iso(o.expiresAt!.replaceAll(' ', '\u00a0'))]),
    ];
    return Container(
      key: ValueKey('pay-offer-${o.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: AppType.listName(), maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text('${o.title} — ${offerMonthsLabel(o.months)}', style: AppType.muted(color: AppColors.textMid)),
                    for (final l in sub) Text(l, style: AppType.muted(color: AppColors.textMid)),
                  ],
                ),
              ),
              if (Sees.prices) ...[
                const SizedBox(width: Sp.sm),
                Text(withCurrency(formatIQD(o.amount)), style: AppType.bodyStrong()),
              ],
            ],
          ),
          const SizedBox(height: Sp.md),
          SizedBox(
            height: H.button,
            child: FilledButton.icon(
              key: ValueKey('pay-offer-approve-${o.id}'),
              onPressed: o.idx == null ? null : () => _approve(o),
              icon: const Icon(LucideIcons.gift300, size: 18),
              label: Text(tl('موافقة')),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.brand,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Look.radius(R.button))),
              ),
            ),
          ),
          if (o.idx == null)
            Padding(
              padding: const EdgeInsets.only(top: Sp.xs),
              child: Text(tl('تعذّر إيجاد المشترك في الساس الآن — أعد بعد قليل'), style: AppType.muted(color: AppColors.textMid)),
            ),
        ],
      ),
    );
  }
}
