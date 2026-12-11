import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'app_status.dart';

import '../theme/colors.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'brand_glyphs.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// قنوات إرسال الرسائل للمشترك (١٨ نوفمبر ٢٠٢٦ — المالك: «يكدر يختار اكثر من نوع او نوعين او نوع او ثلاث او تلقائي»، و«تلقائي
/// خلي يكون بالاولية… للواتساب ثم تلي ثم التطبيق… اذا لا واتساب ولا تلي متوفر يلجا للتطبيق»).
///
/// ثلاث قنوات: واتساب · تلغرام · تطبيق MyServices. الوكيل يختار «تلقائي» (رسالةٌ واحدة لكلّ مشترك بأوّل قناةٍ عنده بهذا الترتيب،
/// وينتقل للتالية إن لم تكن عنده أو فشلت) أو قناةً أو اثنتين أو الثلاث (تصل من كلّ قناةٍ مختارة موجودة عنده). كلّ قناةٍ تُقفل وحدها
/// ما دام إرسالها جارياً ([ChannelLock]) — لا حملتان فوق بعض.
enum DeliveryChannel { whatsapp, telegram, app }

extension DeliveryChannelX on DeliveryChannel {
  String get label => switch (this) {
        DeliveryChannel.whatsapp => tl('واتساب'),
        DeliveryChannel.telegram => tl('تلغرام'),
        DeliveryChannel.app => tl('التطبيق'),
      };

  /// رمز القناة (٦ ديسمبر — المالك اختار «ب»: «التي تنصح بها»): شعارا واتساب وتلغرام الأصليّان برسمٍ رفيع يأخذ اللون كأيّ أيقونة،
  /// وجرس إشعارٍ للتطبيق (القناة = إشعارٌ بتطبيق المشترك). اللون يقرّره المستدعي: رماديٌّ للمعروض، ولون القناة للمختار.
  Widget glyph({double size = 20, required Color color}) => switch (this) {
        DeliveryChannel.whatsapp => BrandGlyph(BrandGlyphKind.whatsapp, size: size, color: color, semanticLabel: label),
        DeliveryChannel.telegram =>
          BrandGlyph(BrandGlyphKind.telegramPlane, size: size * 0.95, color: color, semanticLabel: label),
        DeliveryChannel.app => Icon(LucideIcons.bellRing300, size: size, color: color, semanticLabel: label),
      };

  Color get color => switch (this) {
        DeliveryChannel.whatsapp => AppColors.channelWhatsApp,
        DeliveryChannel.telegram => AppColors.channelTelegram,
        DeliveryChannel.app => AppColors.channelApp,
      };
}

/// أولويّة «تلقائي» (قرار المالك): واتساب ثمّ تلغرام ثمّ التطبيق.
const autoChannelOrder = [DeliveryChannel.whatsapp, DeliveryChannel.telegram, DeliveryChannel.app];

/// اختيار الوكيل: «تلقائي»، أو مجموعة قنوات (واحدة فأكثر).
@immutable
class DeliveryChoice {
  const DeliveryChoice.auto()
      : auto = true,
        channels = const {};
  const DeliveryChoice.only(this.channels) : auto = false;

  final bool auto;
  final Set<DeliveryChannel> channels;

  bool has(DeliveryChannel c) => !auto && channels.contains(c);

  /// للخادم: «auto» أو قائمة أسماء القنوات بترتيبها الثابت.
  Object toJson() => auto ? 'auto' : [for (final c in DeliveryChannel.values) if (channels.contains(c)) c.name];

  /// من الخادم/التخزين: «auto»، اسم قناة، «both» (واتساب + تلغرام القديمة)، أو قائمة. ما لا يُفهم ⇒ تلقائي.
  static DeliveryChoice fromJson(Object? v) {
    if (v is List) {
      final set = <DeliveryChannel>{
        for (final x in v)
          for (final c in DeliveryChannel.values)
            if (c.name == '$x') c,
      };
      return set.isEmpty ? const DeliveryChoice.auto() : DeliveryChoice.only(set);
    }
    final s = '${v ?? ''}'.trim();
    if (s == 'both') return const DeliveryChoice.only({DeliveryChannel.whatsapp, DeliveryChannel.telegram});
    for (final c in DeliveryChannel.values) {
      if (c.name == s) return DeliveryChoice.only({c});
    }
    return const DeliveryChoice.auto();
  }

  /// قناةٌ تُضاف أو تُزال؛ آخر قناةٍ تُزال ⇒ «تلقائي» (لا اختيار فارغ).
  DeliveryChoice toggle(DeliveryChannel c) {
    final next = {...channels};
    if (auto) return DeliveryChoice.only({c});
    if (!next.remove(c)) next.add(c);
    return next.isEmpty ? const DeliveryChoice.auto() : DeliveryChoice.only(next);
  }

  @override
  bool operator ==(Object other) =>
      other is DeliveryChoice && other.auto == auto && other.channels.length == channels.length && other.channels.containsAll(channels);

  @override
  int get hashCode => Object.hash(auto, Object.hashAllUnordered(channels));
}

/// حال قناةٍ لمشتركٍ بعينه («إرسال تبليغ» — ٩ ديسمبر): هل تصله، ونصّها القصير تحت البلاطة؛ [warn] = تصل بشرط (واتساب الصفحة مفصول).
@immutable
class ChannelStatus {
  const ChannelStatus({required this.ok, required this.note, this.warn = false});
  final bool ok;
  final String note;
  final bool warn;
}

/// «أيّ قناةٍ تصل لهذا المشترك؟» (٩ ديسمبر — المالك على نافذة «إرسال تبليغ»: «يحتاج فد هنت للوكيل انه يابوابه صالحه مثلا مجان مسجل
/// بالتطبيق او ماعنده رقم او ماعنده تلي … او يكون زر معطل او بي موشر»). من GET /api/whatsapp/subscriber-notice/channels — أحكام مرسِل
/// القنوات نفسه بالخادم: واتساب يُقبل لمن له رقم (ولو كان واتساب الصفحة مفصولاً — صفّه ينتظر)، تلغرام لمن ربط البوت أو لوكيلٍ على
/// «حسابي» وللمشترك رقم، والتطبيق لمن سجّل به والقناة مفعّلة للوكيل. [auto] = أوّل قناةٍ يمرّ بها «تلقائي» الآن (null: لا قناة).
@immutable
class SubscriberReach {
  const SubscriberReach({
    required this.ok,
    this.reasons = const {},
    this.whatsappConnected = true,
    this.auto,
    this.excluded,
    this.routedWrites,
  });

  /// هل تصله كلّ قناة.
  final Map<DeliveryChannel, bool> ok;

  /// سبب ما لا يصله: no_phone · not_linked · no_app · channel_off.
  final Map<DeliveryChannel, String> reasons;
  final bool whatsappConnected;
  final DeliveryChannel? auto;

  /// ضمن «المستثنين من الرسائل» — null: تعذّر السؤال (الإرسال يعيده).
  final bool? excluded;

  /// «كل الشركات» (١١ ديسمبر — الدفعة ج): هل يقبل الخادم تبليغ هذه الشركة **الموجَّه** الآن (مفتاحه notice_routed)؟ — يعلنه للطلب
  /// الموجَّه وحده؛ null في الوضع العاديّ (وخادمٌ أقدم) ⇒ لا تبليغ موجَّه.
  final bool? routedWrites;

  bool reachedBy(DeliveryChannel c) => ok[c] == true;

  /// ردّ الخادم (`data`) ⇒ الحال؛ ما لا يُفهم (خادمٌ أقدم يردّ شكلاً آخر) ⇒ null: النافذة كما كانت والإرسال يحكم.
  static SubscriberReach? fromJson(Object? data) {
    if (data is! Map) return null;
    final ok = <DeliveryChannel, bool>{};
    final reasons = <DeliveryChannel, String>{};
    for (final c in DeliveryChannel.values) {
      final v = data[c.name];
      if (v is! Map || v['ok'] is! bool) return null;
      ok[c] = v['ok'] as bool;
      final r = v['reason'];
      if (r is String && r.isNotEmpty) reasons[c] = r;
    }
    final w = data['whatsapp'] as Map;
    DeliveryChannel? auto;
    for (final c in DeliveryChannel.values) {
      if (c.name == '${data['auto'] ?? ''}') auto = c;
    }
    return SubscriberReach(
      ok: ok,
      reasons: reasons,
      whatsappConnected: w['connected'] == true,
      auto: auto,
      excluded: data['excluded'] is bool ? data['excluded'] as bool : null,
      routedWrites: data['routed_writes'] is bool ? data['routed_writes'] as bool : null,
    );
  }

  static String _short(String? reason) => switch (reason) {
        'no_phone' => tl('بلا رقم'),
        'not_linked' => tl('غير مربوط'),
        'no_app' => tl('بلا تطبيق'),
        'channel_off' => tl('غير مفعّلة'),
        _ => tl('لا يصله'),
      };

  static String _why(String? reason) => switch (reason) {
        'no_phone' => tl('ليس لديه رقم'),
        'not_linked' => tl('غير مربوط بتلغرام'),
        'no_app' => tl('غير مسجّل بالتطبيق'),
        'channel_off' => tl('قناة التطبيق غير مفعّلة لحسابك'),
        _ => tl('لا يصله'),
      };

  /// حال بلاطة القناة: «يوصله» · سببٌ قصير (والبلاطة مقفولة) · «مفصول» للواتساب المتاح بصفحةٍ مفصولة.
  ChannelStatus statusOf(DeliveryChannel c) {
    if (!reachedBy(c)) return ChannelStatus(ok: false, note: _short(reasons[c]));
    if (c == DeliveryChannel.whatsapp && !whatsappConnected) return ChannelStatus(ok: true, note: tl('مفصول'), warn: true);
    return ChannelStatus(ok: true, note: tl('يصله'));
  }

  /// حال «تلقائي»: باسم قناته، أو «لا قناة».
  ChannelStatus get autoStatus => auto != null ? ChannelStatus(ok: true, note: auto!.label) : ChannelStatus(ok: false, note: tl('لا قناة'));

  /// الاختيار يصل لهذا المشترك: «تلقائي» له قناة، أو قناةٌ مختارة واحدة على الأقلّ تصله — وليس مستثنىً من الرسائل.
  bool reaches(DeliveryChoice v) => excluded != true && (v.auto ? auto != null : v.channels.any(reachedBy));

  /// يُسقط من الاختيار ما لا يصله (قناةٌ اختارها قبل وصول الحال) — لا شيء يبقى ⇒ «تلقائي».
  DeliveryChoice fit(DeliveryChoice v) {
    if (v.auto) return v;
    final keep = {for (final c in v.channels) if (reachedBy(c)) c};
    return keep.isEmpty ? const DeliveryChoice.auto() : DeliveryChoice.only(keep);
  }

  /// ما سيحدث لهذا المشترك بالضبط — يحلّ محلّ سطر [deliveryChoiceHint] العامّ.
  String hint(DeliveryChoice v) {
    if (excluded == true) return tl('هذا المشترك ضمن «المستثنين من الرسائل» — لا يُرسَل له شيء');
    if (v.auto) return auto == null ? tl('لا قناة تصل لهذا المشترك الآن') : tl('تلقائي: يصله عبر {0}', [auto!.label]);
    final names = [for (final c in DeliveryChannel.values) if (v.channels.contains(c) && reachedBy(c)) c.label];
    if (names.isEmpty) return tl('القناة المختارة لا تصل لهذا المشترك');
    final joined = names.length == 1
        ? names.first
        : names.length == 2
            ? tl('{0} و{1}', [names[0], names[1]])
            : tl('{0} و{1} و{2}', [names[0], names[1], names[2]]);
    final waits = v.channels.contains(DeliveryChannel.whatsapp) && reachedBy(DeliveryChannel.whatsapp) && !whatsappConnected;
    return waits ? tl('يصله عبر {0} — واتساب صفحتك مفصول، تنتظر رسالته حتى تربطه', [joined]) : tl('يصله عبر {0}', [joined]);
  }

  /// «لا يصله: واتساب (ليس لديه رقم) · تلغرام (غير مربوط بتلغرام)» — '' إن كانت كلّها تصله.
  String get why {
    final parts = [for (final c in DeliveryChannel.values) if (!reachedBy(c)) tl('{0} ({1})', [c.label, _why(reasons[c])])];
    return parts.isEmpty ? '' : tl('لا يصله: {0}', [parts.join(' · ')]);
  }

  /// لماذا لا يُرسل بهذا الاختيار (null = يُرسل): مستثنى · واتساب الصفحة مفصول و«تلقائي» بلا قناة · لا قناة تصله.
  String? blocked(DeliveryChoice v) {
    if (reaches(v)) return null;
    if (excluded == true) return tl('هذا المشترك ضمن «المستثنين من الرسائل» — لا يُرسَل له شيء');
    if (reachedBy(DeliveryChannel.whatsapp)) return tl('واتساب صفحتك مفصول الآن — اختر «واتساب» إن أردت أن تنتظر رسالته حتى تربطه');
    return tl('لا قناة تصل لهذا المشترك الآن — أضف رقمه، أو يربط تلغرام، أو يسجّل بالتطبيق');
  }
}

/// قناةٌ إرسالها جارٍ: كم أُرسل من كم — مقفولةٌ حتى يكتمل.
@immutable
class ChannelLock {
  const ChannelLock({required this.sent, required this.total});
  final int sent;
  final int total;
}

/// سطر الشرح تحت الاختيار — ماذا سيحدث بالضبط. [app]: قناة «التطبيق» مفعّلة للحساب (وإلّا «تلقائي» القديم: تلغرام لمن ربطه والباقي
/// واتساب — كما كان قبلها حرفاً).
String deliveryChoiceHint(DeliveryChoice v, {bool app = true}) {
  // بلا أسهم (⇒): خطّ التطبيق لا يرسمها — مربّعٌ فارغ مكانها
  if (v.auto && !app) return tl('رسالة وحدة لكل مشترك: تلغرام للي رابطه، والباقي واتساب');
  if (v.auto) return tl('رسالةٌ واحدة لكلّ مشترك: واتساب، فإن لم يكن لديه أو فشل فتلغرام، ثمّ التطبيق');
  final names = [for (final c in DeliveryChannel.values) if (v.channels.contains(c)) c.label];
  if (names.length == 1) return tl('يصل عبر {0} وحده — ومن ليس لديه {1} لا يصله شيء', [names.first, names.first]);
  final joined = names.length == 2 ? tl('{0} و{1}', [names[0], names[1]]) : tl('{0} و{1} و{2}', [names[0], names[1], names[2]]);
  return tl('يصل عبر {0} — ومن لديه أكثر من قناة يستلمه من كلّ واحدة', [joined]);
}

/// «قناة الإرسال» (المالك: «حسن تصميمها»): صفٌّ واحد من أربع بلاطات — «تلقائي» (اختيارٌ وحده) ثمّ واتساب وتلغرام والتطبيق (تُختار معاً
/// أو منفردة) — وتحتها سطر الشرح لما سيحدث بالضبط (وترتيب التلقائيّ فيه)، وسطرٌ للمقفولة. [reach]: كم مشتركاً يصله بكلّ قناة
/// (التبليغات — null بالرسائل التلقائيّة). [locks]: قنواتٌ إرسالها جارٍ (مقفولة، بتقدّمها).
class DeliveryChannelsPicker extends StatelessWidget {
  const DeliveryChannelsPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.reach,
    this.locks = const {},
    this.enabled = true,
    this.available = DeliveryChannel.values,
    this.appOff = 0,
    this.status,
    this.autoStatus,
    this.hint,
  });

  /// «إرسال تبليغ» لمشتركٍ واحد (٩ ديسمبر): حال كلّ بلاطةٍ لهذا المشترك ([SubscriberReach.statusOf]) — سطرٌ تحت اسمها، والتي لا تصله
  /// مقفولة. null = كما كان (التبليغات والرسائل التلقائيّة).
  final Map<DeliveryChannel, ChannelStatus>? status;

  /// حال «تلقائي» لهذا المشترك (باسم قناته) — لا يقفلها.
  final ChannelStatus? autoStatus;

  /// سطر ما سيحدث لهذا المشترك — يحلّ محلّ السطر العامّ؛ '' = بلا سطر.
  final String? hint;

  /// «إشعارات هاتفه متوقّفة» (٢ ديسمبر): من مستخدمي التطبيق، كم واحداً إشعارات هاتفه متوقّفة — سطرٌ تحت الشرح حين يمرّ الاختيار
  /// بالتطبيق (هؤلاء يجدون التبليغ بصندوقهم بلا إشعار). 0 = لا سطر.
  final int appOff;

  /// القنوات المعروضة — بلا «التطبيق» حين لم تُفعَّل قناته للحساب (أو خادمٌ أقدم): الاختيار كما كان قبلها.
  final List<DeliveryChannel> available;

  final DeliveryChoice value;
  final ValueChanged<DeliveryChoice> onChanged;
  final Map<DeliveryChannel, int>? reach;
  final Map<DeliveryChannel, ChannelLock> locks;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final locked = [for (final c in DeliveryChannel.values) if (locks[c] != null) c];
    final viaApp = available.contains(DeliveryChannel.app) &&
        locks[DeliveryChannel.app] == null &&
        (value.auto || value.has(DeliveryChannel.app));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _Tile(
                  key: const ValueKey('channel-auto'),
                  // «تلقائي» = ترتيب الأولويّة (واتساب ثمّ تلغرام ثمّ التطبيق) — بدل التفرّع، والنجوم رفضها المالك
                  icon: (col) => Icon(LucideIcons.listOrdered300, size: 20, color: col, semanticLabel: tl('تلقائي')),
                  color: AppColors.brand,
                  label: tl('تلقائي'),
                  selected: value.auto,
                  radio: true,
                  status: autoStatus,
                  lockWhenOff: false,
                  onTap: enabled ? () => onChanged(const DeliveryChoice.auto()) : null,
                ),
              ),
              for (final c in available) ...[
                const SizedBox(width: 5),
                Expanded(
                  child: _Tile(
                    key: ValueKey('channel-${c.name}'),
                    icon: (col) => c.glyph(color: col),
                    color: c.color,
                    label: c.label,
                    selected: value.has(c),
                    count: reach?[c],
                    lock: locks[c],
                    status: status?[c],
                    onTap: enabled && locks[c] == null && status?[c]?.ok != false ? () => onChanged(value.toggle(c)) : null,
                  ),
                ),
              ],
            ],
          ),
        ),
        // السطر الفارغ ('') = لا سطر (المستدعي يقول ما سيحدث بتنبيهه هو)
        if (hint == null || hint!.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(hint ?? deliveryChoiceHint(value, app: available.contains(DeliveryChannel.app)),
              key: const ValueKey('channel-hint'), style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5)),
        ],
        if (appOff > 0 && viaApp)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(tl('{0} ممّن لديهم التطبيق إشعارات هاتفهم متوقّفة — يصلهم في الصندوق بلا إشعار', [appOff]),
                key: const ValueKey('channel-app-off'), style: AppType.muted(color: AppColors.warning).copyWith(height: 1.5)),
          ),
        // «حالة تطبيق المشترك» (١٠ ديسمبر): «عرض الأسماء» لمن فُتح له portal_app_status (widgets/app_status.dart)
        if (appOff > 0 && viaApp) const AppOffNamesButton(),
        for (final c in locked)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            // التقدّم بالبلاطة نفسها (120/800) — السطر يقول السبب وحده، فلا يلتفّ على 320
            child: Text(tl('{0} مقفل حتى ينتهي تبليغه الحاليّ', [c.label]),
                key: ValueKey('channel-lock-${c.name}'), style: AppType.muted(color: AppColors.warning).copyWith(height: 1.5)),
          ),
      ],
    );
  }
}

/// بلاطةٌ واحدة: أيقونة القناة وعلامة الاختيار (دائرةٌ لـ«تلقائي» ومربّعٌ للقنوات) فوق الاسم، وتحته العدد أو «120/800» للمقفولة.
class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
    this.radio = false,
    this.count,
    this.lock,
    this.status,
    this.lockWhenOff = true,
  });

  /// حالها لمشتركٍ بعينه: سطرٌ تحت الاسم؛ ولا تصله ⇒ مقفولة ([lockWhenOff] — «تلقائي» يبقى مفتوحاً).
  final ChannelStatus? status;
  final bool lockWhenOff;

  /// الرمز بلونه: رماديٌّ ما لم يُختر، ولون القناة مختاراً (الهادئ — «ب»)، وباهتٌ للمقفولة.
  final Widget Function(Color color) icon;
  final Color color;
  final String label;
  final bool selected;
  final bool radio;
  final int? count;
  final ChannelLock? lock;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final off = lockWhenOff && status != null && !status!.ok; // لا تصل لهذا المشترك
    final locked = lock != null || off;
    final on = selected && !locked;
    final fg = locked ? AppColors.textLow : (on ? color : AppColors.textMid);
    final mark = locked
        ? LucideIcons.lock300
        : radio
            ? (on ? LucideIcons.circleCheck300 : LucideIcons.circle300)
            : (on ? LucideIcons.squareCheck300 : LucideIcons.square300);
    final sub = lock != null ? '${lock!.sent}/${lock!.total}' : (count != null ? '$count' : null);
    return Material(
      color: on ? color.withValues(alpha: 0.12) : AppColors.surfaceInput,
      borderRadius: BorderRadius.circular(R.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.md),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(7, 7, 7, 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: on ? color : AppColors.border, width: on ? 1.2 : 0.6),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                icon(locked ? AppColors.textLow : (on ? color : AppColors.textMid)),
                const Spacer(),
                Icon(mark, size: 14, color: on ? color : AppColors.textLow),
              ]),
              const SizedBox(height: 5),
              // الاسم لا يُقصّ: يصغر قليلاً إن ضاق (320 × خطّ 1.2)
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(label, maxLines: 1, style: AppType.labelBold(color: fg)),
              ),
              if (sub != null)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(sub,
                      maxLines: 1,
                      textDirection: TextDirection.ltr,
                      style: AppType.micro(color: lock != null ? AppColors.warning : AppColors.textMid)),
                ),
              // حالها لهذا المشترك — لا يُقصّ (يصغر إن ضاق كالاسم)
              if (status != null)
                FittedBox(
                  key: const ValueKey('channel-note'),
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(status!.note,
                      maxLines: 1,
                      style: AppType.micro(color: !status!.ok ? AppColors.textLow : (status!.warn ? AppColors.warning : AppColors.success))
                          .copyWith(fontWeight: FontWeight.w700)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
