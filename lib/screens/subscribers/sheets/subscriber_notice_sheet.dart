import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/broadcast_api.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../models/subscriber.dart';
import '../../../services/merged_mode.dart';
import '../../../services/merged_text.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../widgets/delivery_channels.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// أقصى نصّ التبليغ — كحدّ الخادم (NOTICE_MAX_LEN).
const int kNoticeMaxLength = 2000;

/// «إرسال تبليغ» لمشتركٍ واحد (٩ ديسمبر — المالك: «زر ارسال اشعار او ارسال رسالة للمشترك … يكتب كتابة ويحدد القناة اللي يريدها»):
/// نصٌّ حرّ + «قناة الإرسال» ([DeliveryChannelsPicker] نفسه: تلقائي، أو واتساب/تلغرام/التطبيق معاً أو منفردة) ⇒
/// [BroadcastApi.subscriberNotice]. الخادم يرسله بلا قفل حملات (صفٌّ يسبق التبليغات). ⇒ نصّ النجاح من الخادم (يعرضه المستدعي)، أو null
/// إن أُغلقت. الخطأ يبقى داخل الورقة بنصّ الخادم كما هو (المستثنون من الرسائل، لا قناة تصله، ضغطتان معاً).
///
/// ٩ ديسمبر (ملاحظة المالك على نسخة 207: «تصميم المودل يحتاج تعديل ويحتاج فد هنت للوكيل انه يابوابه صالحه مثلا مجان مسجل بالتطبيق او
/// ماعنده رقم او ماعنده تلي … او يكون زر معطل او بي موشر»): عند الفتح تُقرأ قنوات هذا المشترك ([BroadcastApi.subscriberNoticeChannels] —
/// أحكام مرسِل القنوات نفسه) ⇒ تحت كلّ بلاطةٍ حالها («يوصله» · «بلا رقم» · «غير مربوط» · «بلا تطبيق»)، والتي لا تصله مقفولة، وسطرٌ بما
/// سيحدث وسطرٌ بالأسباب؛ لا قناة تصله أو مستثنىً من الرسائل ⇒ «إرسال» مقفلٌ بسببه. والزرّ شريط الورقة ([SheetFooterBar]) كبقيّة الأوراق.
/// خادمٌ أقدم أو تعذّرت القراءة ⇒ بلا مؤشّرات والإرسال يحكم كما كان.
///
/// «كل الشركات» (١١ ديسمبر — الدفعة ج): صفّ شركةٍ بمفتاحها ⇒ التبليغ يخرج من قنوات **شركته** (اسمها برأس الورقة) بطلبٍ موجَّه بمرجع
/// نافذته — و«إرسال» مفتوحٌ حين يعلن الخادم قبول تبليغها الموجَّه في قراءة قنواته وحده (routed_writes ⇐ notice_routed)؛ وإلّا فمقفلٌ
/// بسببه، وتعذّر القراءة ⇒ «أعد المحاولة» (لا إرسال بلا إعلان).
Future<String?> showSubscriberNoticeSheet(BuildContext context, Subscriber sub) {
  return showAppSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => SubscriberNoticeSheet(sub: sub),
  );
}

class SubscriberNoticeSheet extends StatefulWidget {
  const SubscriberNoticeSheet({super.key, required this.sub, this.send, this.channels});
  final Subscriber sub;

  /// للاختبار: بديل [BroadcastApi.subscriberNoticeChannels].
  final Future<SubscriberReach?> Function({String? idx, String? username, String? phone})? channels;

  /// للاختبار: بديل [BroadcastApi.subscriberNotice].
  final Future<({bool ok, List<String> via, String? message, String? code})> Function({
    String? idx,
    String? username,
    String? phone,
    required String text,
    required DeliveryChoice channels,
  })? send;

  @override
  State<SubscriberNoticeSheet> createState() => _SubscriberNoticeSheetState();
}

class _SubscriberNoticeSheetState extends State<SubscriberNoticeSheet> {
  final _ctrl = TextEditingController();
  DeliveryChoice _choice = const DeliveryChoice.auto();
  bool _busy = false;
  String? _err;

  /// قنوات هذا المشترك: [_reachLoading] حتى تصل؛ null بعدها = تعذّرت (أو خادمٌ أقدم) ⇒ بلا مؤشّرات.
  SubscriberReach? _reach;
  bool _reachLoading = true;

  @override
  void initState() {
    super.initState();
    _loadReach();
  }

  /// شركة صفّ المشترك في «كل الشركات» (null = الوضع العاديّ، أو صفٌّ بلا مفتاح) — التبليغ يخرج من قنواتها بطلبٍ موجَّه.
  String? get _co => widget.sub.companyKey;

  /// سبب قفل التبليغ الموجَّه (null = مفتوح، أو صفٌّ عاديّ، أو القراءة جارية): الخادم لم يعلن قبوله لهذه الشركة الآن، أو تعذّر سؤاله.
  String? get _routedLock {
    if (_co == null || _reachLoading) return null;
    final r = _reach;
    if (r == null) return tl('تعذّر التحقّق من قنوات شركة المشترك الآن');
    if (r.routedWrites == true) return null;
    return mergedWord(
      tl('تبليغ مشترك هذه الشركة من صفحتها الآن — افتح الشركة وحدها'),
      tl('تبليغ مشترك هذه الصفحة منها الآن — انتقل إليها من «صفحاتي»'),
    );
  }

  /// صفّ شركةٍ بمفتاحها لا يُرسل له إلّا بعد إعلان الخادم قبول تبليغها الموجَّه (وقبل وصول القراءة كذلك).
  bool get _routedOk => _co == null || _reach?.routedWrites == true;

  Future<void> _retryReach() async {
    if (_reachLoading) return;
    setState(() => _reachLoading = true);
    await _loadReach();
  }

  Future<void> _loadReach() async {
    final s = widget.sub;
    SubscriberReach? r;
    try {
      // قراءةٌ لمشترك الصفّ بشركته (كالإرسال) — صفٌّ بلا مفتاح في «كل الشركات» ⇒ المفتوحة صراحةً
      r = await MergedOps.run(
        widget.sub,
        () => (widget.channels ?? BroadcastApi.subscriberNoticeChannels)(idx: s.idx, username: s.username, phone: s.phone),
      );
    } catch (_) {
      r = null;
    }
    if (!mounted) return;
    setState(() {
      _reach = r;
      _reachLoading = false;
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  /// الاختيار الفعليّ: قناةٌ اختارها قبل وصول الحال ولا تصله تسقط (بالعرض والإرسال معاً).
  DeliveryChoice get _eff => _reach?.fit(_choice) ?? _choice;

  /// سبب منع الإرسال بهذا الاختيار (null = يُرسل).
  String? get _blocked => _reach?.blocked(_eff);

  bool get _canSend =>
      !_busy && _routedOk && _blocked == null && _ctrl.text.trim().isNotEmpty && _ctrl.text.trim().length <= kNoticeMaxLength;

  Future<void> _send() async {
    if (!_canSend) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final s = widget.sub;
    final text = _ctrl.text.trim();
    // بشركة صفّ المشترك (MergedOps.write: مفتاحها ومرجع نافذته) — وصفّ شركةٍ لم يعلن الخادم قبول تبليغها مقفلٌ قبل هنا (_routedOk).
    final r = await MergedOps.write(
      widget.sub,
      () => (widget.send ?? BroadcastApi.subscriberNotice)(
        idx: s.idx,
        username: s.username,
        phone: s.phone,
        text: text,
        channels: _eff,
      ),
    );
    if (!mounted) return;
    if (r.ok) {
      Navigator.of(context).pop(r.message ?? tl('أُرسل التبليغ'));
      return;
    }
    setState(() {
      _busy = false;
      _err = r.message ?? tl('تعذّر إرسال التبليغ');
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final name = widget.sub.fullName.trim().isNotEmpty ? widget.sub.fullName.trim() : widget.sub.username;
    final reach = _reach;
    final routedLock = _routedLock;
    // قفل الشركة يسبق أسباب القنوات (لا تنبيهان معاً)
    final blocked = routedLock == null ? _blocked : null;
    final why = reach?.why ?? '';
    final coName = _co == null ? null : MergedMode.rowCompanyName(_co);
    final len = _ctrl.text.trim().length;
    final muted = AppType.muted(color: AppColors.textMid);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.megaphone300,
        title: tl('إرسال تبليغ'),
        // «كل الشركات»: التبليغ يخرج من قنوات شركة الصفّ — اسمها أوّل السطر (إن طال السطر فالقصّ يقع على آخره لا عليها)
        subtitle: coName == null ? tl('{0} — اكتب الرسالة واختر القناة', [name]) : tl('يُرسل من قنوات «{0}» — {1}', [coName, name]),
        subtitleMaxLines: coName == null ? 2 : 3,
        tint: AppColors.brand,
        tintBg: AppColors.brand.withValues(alpha: 0.12),
        onClose: () {
          if (!_busy) Navigator.of(context).pop();
        },
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(tl('نصّ التبليغ'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textMid)),
              ),
              // «66/2000» من اليسار لليمين (بالعربيّ ينقلب) — بجانب العنوان لا تحت الخانة
              Text(
                '$len/$kNoticeMaxLength',
                key: const ValueKey('notice-count'),
                textDirection: TextDirection.ltr,
                style: AppType.micro(color: len > kNoticeMaxLength ? AppColors.error : AppColors.textLow),
              ),
            ],
          ),
          const SizedBox(height: Sp.x6),
          TextField(
            key: const ValueKey('notice-text'),
            controller: _ctrl,
            enabled: !_busy,
            minLines: 4,
            maxLines: 8,
            maxLength: kNoticeMaxLength,
            maxLengthEnforcement: MaxLengthEnforcement.enforced,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            style: AppType.body(color: AppColors.textHi),
            decoration: InputDecoration(
              hintText: tl('نصّ التبليغ…'),
              border: const OutlineInputBorder(),
              counterText: '',
            ),
            onChanged: (_) => setState(() => _err = null),
          ),
          const SizedBox(height: Sp.md),
          Text(tl('قناة الإرسال'), style: AppType.label(color: AppColors.textMid)),
          const SizedBox(height: Sp.x6),
          DeliveryChannelsPicker(
            key: const ValueKey('notice-channels'),
            value: _eff,
            enabled: !_busy,
            status: reach == null ? null : {for (final c in DeliveryChannel.values) c: reach.statusOf(c)},
            autoStatus: reach?.autoStatus,
            // ممنوعٌ بسببه ⇒ التنبيه تحته يقول ما يلزم (لا يتكرّر السطر)
            hint: _reachLoading ? tl('يتحقّق من قنوات هذا المشترك…') : (blocked != null || routedLock != null ? '' : reach?.hint(_eff)),
            onChanged: (v) => setState(() {
              _choice = v;
              _err = null;
            }),
          ),
          if (why.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(why, key: const ValueKey('notice-reach-why'), style: muted.copyWith(height: 1.5)),
            ),
          if (routedLock != null) ...[
            const SizedBox(height: Sp.sm),
            Container(
              key: const ValueKey('notice-routed-lock'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.10),
                border: Border.all(color: AppColors.warning.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(routedLock, style: AppType.label(color: AppColors.textHi).copyWith(height: 1.5)),
                // تعذّر السؤال (لا رفض): يُعاد بلا إغلاق الورقة ولا ضياع النصّ
                if (reach == null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      key: const ValueKey('notice-retry'),
                      onPressed: _busy ? null : _retryReach,
                      child: Text(tl('أعد المحاولة'), style: AppType.label(color: AppColors.brand).copyWith(fontWeight: FontWeight.w700)),
                    ),
                  ),
              ]),
            ),
          ],
          if (blocked != null) ...[
            const SizedBox(height: Sp.sm),
            Container(
              key: const ValueKey('notice-blocked'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.10),
                border: Border.all(color: AppColors.warning.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Text(blocked, style: AppType.label(color: AppColors.textHi).copyWith(height: 1.5)),
            ),
          ],
          if (_err != null) ...[
            const SizedBox(height: Sp.md),
            Container(
              key: const ValueKey('notice-error'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                color: AppColors.dangerSoftBg,
                border: Border.all(color: AppColors.dangerSoftBorder),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Text(_err!, style: AppType.label(color: AppColors.dangerOnSoft)),
            ),
          ],
        ],
      ),
      footer: SheetFooterBar(
        key: const ValueKey('notice-send'),
        label: _busy ? tl('جارٍ الإرسال…') : tl('إرسال'),
        icon: LucideIcons.send300,
        busy: _busy,
        enabled: _canSend,
        onPressed: _send,
      ),
    );
  }
}
