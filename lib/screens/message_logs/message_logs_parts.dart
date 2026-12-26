import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';

import '../../api/broadcast_api.dart';
import '../../core/util/server_time.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// قطع «حالة الرسائل» بتصميمها الجديد (١٢ ديسمبر ٢٠٢٦؛ المالك: «اني قصدت حالات الارسال مال رسائل تصميمها تعيده وترتبها اكثر» ثمّ
/// «تمام التصميم بس لون الحركات ايقونتهن وابدي») — تبنيها [MessageLogsScreen] بمنطقها كما كان (الصفحات، التحديث كلّ ١٥ث ما دامت رسالةٌ
/// تنتظر، البحث، إعادة المحاولة، ورقة الرسالة، «كل الشركات»).
///   • فوقٌ واحد بدل أربعة صفوف: المدّة (اليوم · 7 أيام · الكلّ) وعدد رسائلها، وثلاث خانات «وصلت · تنتظر · فشلت» هي نفسها التصفية.
///   • النوع بزرٍّ واحد يفتح قائمةً من الأسفل، والبحث برمزٍ بالشريط العلويّ.
///   • القائمة مجمّعة باليوم، وكلّ رسالةٍ سطرٌ واحد: الاسم، النوع واليوزر، الوقت والقناة والحالة — والنصّ الكامل بالضغط.
///   • سبب الفشل بالكلام لا برموز الخادم.
/// الطلبات نفسها (GET /api/whatsapp/message-logs/:adminId بفلاتره، والمدّة بـdateFrom) — لا تغيير بالخادم.

enum MlPeriod { today, week, all }

/// سبب الفشل بكلامٍ يفهمه الوكيل (رموز الخادم ⇒ جملة).
String mlReasonText(String? raw) {
  final e = (raw ?? '').trim();
  if (e.isEmpty) return tl('تعذّر الإرسال');
  final low = e.toLowerCase();
  if (low.contains('no_lid_found') || low.contains('not_on_whatsapp') || e.contains('غير مسجّل على واتساب')) {
    return tl('الرقم ليس على واتساب');
  }
  if (low.contains('server_403')) return tl('المشترك لا يستقبل رسائل هذا الرقم');
  if (low.contains('missing_phone') || low.contains('no_phone')) return tl('لا رقم هاتف للمشترك');
  if (low.contains('disconnected') || low.contains('session')) return tl('واتساب الصفحة كان مفصولاً');
  if (RegExp(r'[؀-ۿ]').hasMatch(e)) return e.replaceFirst(RegExp(r'^لم يُرسَل\s*—\s*'), '');
  return tl('تعذّر الإرسال');
}

String mlTypeLabel(String? t) => switch (t ?? '') {
      'general' || 'broadcast' || 'manual' || '' => tl('تبليغ'),
      'debtors' || 'debt_reminder' => tl('تذكير دين'),
      'expired' || 'service_end' => tl('انتهاء الخدمة'),
      'expiring' || 'expiry_warning' => tl('قرب الانتهاء'),
      'activation' || 'activation_direct' || 'activation_notice' => tl('تفعيل'),
      'renewal' || 'extension' || 'extension_notice' => tl('تمديد'),
      'payment_receipt' || 'payment' || 'payment_confirmation' => tl('تسديد'),
      'welcome_message' => tl('ترحيب'),
      'subscriber_info' => tl('معلومات الاشتراك'),
      'connection_alert' || 'conn_alert_cable' => tl('تنبيه الاتصال'),
      _ => tl('رسالة'),
    };

IconData mlTypeIcon(String? t) => switch (t ?? '') {
      'activation' || 'activation_direct' || 'activation_notice' => LucideIcons.zap300,
      'renewal' || 'extension' || 'extension_notice' => LucideIcons.repeat300,
      'payment_receipt' || 'payment' || 'payment_confirmation' => LucideIcons.banknote300,
      'debtors' || 'debt_reminder' => LucideIcons.bellRing300,
      'expiring' || 'expiry_warning' => LucideIcons.alarmClock300,
      'expired' || 'service_end' => LucideIcons.calendarX300,
      'welcome_message' => LucideIcons.handshake300,
      'subscriber_info' => LucideIcons.info300,
      'connection_alert' || 'conn_alert_cable' => LucideIcons.wifiOff300,
      'general' || 'broadcast' || 'manual' || '' => LucideIcons.megaphone300,
      _ => LucideIcons.messageSquare300,
    };

/// لون النوع — ألوان «سجل الحركات» نفسها (التفعيل بلون العلامة، التمديد بدرجتها الفاتحة، التسديد أخضر) والتذكيرات كهرمانيّة كـ«المدينون»
/// و«قاربوا الانتهاء» بالرئيسيّة. الأحمر محجوزٌ للفشل بهذه الشاشة فلا يأخذه نوع.
Color mlTypeColor(String? t) => switch (t ?? '') {
      'activation' || 'activation_direct' || 'activation_notice' => AppColors.brand,
      'renewal' || 'extension' || 'extension_notice' => AppColors.brandAccent,
      'payment_receipt' || 'payment' || 'payment_confirmation' => AppColors.success,
      'debtors' || 'debt_reminder' => AppColors.warning,
      'expiring' || 'expiry_warning' => AppColors.warning,
      'expired' || 'service_end' => AppColors.info,
      'welcome_message' => AppColors.success,
      'connection_alert' || 'conn_alert_cable' => AppColors.warning,
      'general' || 'broadcast' || 'manual' || '' => AppColors.anomaly,
      _ => AppColors.textMid,
    };

/// أنواع التصفية (قيمة الخادم ⇒ اسمها).
List<(String, String)> get kMlTypes => _kMlTypesTl.value;
final _kMlTypesTl = TlMemo<List<(String, String)>>(() => [
  ('all', tl('كلّ الأنواع')),
  ('activation', tl('تفعيل')),
  ('extension', tl('تمديد')),
  ('payment', tl('تسديد')),
  ('expiry_warning', tl('قرب الانتهاء')),
  ('service_end', tl('انتهاء الخدمة')),
  ('debt_reminder', tl('تذكير دين')),
  ('broadcast', tl('تبليغ')),
]);

const _dayNames = ['الأحد', 'الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];
String _pad(int n) => n.toString().padLeft(2, '0');

/// «11:15 مساءً»
String mlClock(DateTime d) {
  final h12 = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final hm = '$h12:${_pad(d.minute)}';
  return (d.hour < 12 ? tl('{0} صباحاً', [hm]) : tl('{0} مساءً', [hm])).replaceAll(' ', ' ');
}

/// عنوان اليوم: «اليوم» · «أمس» · «الأربعاء» (خلال الأسبوع) · «2026/11/28»
String mlDayTitle(DateTime day, DateTime now) {
  final diff = DateTime(now.year, now.month, now.day).difference(DateTime(day.year, day.month, day.day)).inDays;
  if (diff == 0) return tl('اليوم');
  if (diff == 1) return tl('أمس');
  if (diff > 1 && diff < 7) return tl(_dayNames[day.weekday % 7]);
  return '${day.year}/${day.month}/${day.day}';
}

String mlCountMsgs(int n) {
  if (n == 1) return tl('رسالة');
  if (n == 2) return tl('رسالتان');
  final r = n % 100;
  final w = (r >= 3 && r <= 10) ? tl('رسائل') : tl('رسالة');
  return '$n $w';
}

/// الساعة (تُحقن في الاختبار) — «اليوم» والمدّة وعناوين الأيّام.
DateTime Function() mlNow = DateTime.now;

/// بداية المدّة بتاريخ اليوم المحلّيّ («YYYY-MM-DD») — null للكلّ.
String? mlDateFrom(MlPeriod p, DateTime now) {
  switch (p) {
    case MlPeriod.today:
      return '${now.year}-${_pad(now.month)}-${_pad(now.day)}';
    case MlPeriod.week:
      final d = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 6));
      return '${d.year}-${_pad(d.month)}-${_pad(d.day)}';
    case MlPeriod.all:
      return null;
  }
}

String mlTypeFilterLabel(String key) => kMlTypes.firstWhere((t) => t.$1 == key, orElse: () => kMlTypes.first).$2;

/// ورقة «نوع الرسالة» — المختار يعود، أو null.
Future<String?> showMlTypeSheet(BuildContext context, String current) {
  return showAppSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (ctx) => DesignSheet(
      key: const ValueKey('ml-type-sheet'),
      header: SheetHeaderBar(
        icon: LucideIcons.tag300,
        title: tl('نوع الرسالة'),
        subtitle: tl('اعرض نوعاً واحداً'),
        tint: AppColors.textMid,
        tintBg: AppColors.surfaceInput,
        onClose: () => Navigator.of(ctx).maybePop(),
      ),
      body: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          children: [
            for (var i = 0; i < kMlTypes.length; i++) ...[
              if (i > 0) Divider(height: 1, thickness: 1, indent: Sp.lg, endIndent: Sp.lg, color: AppColors.divider),
              InkWell(
                key: ValueKey('ml-type-${kMlTypes[i].$1}'),
                onTap: () => Navigator.of(ctx).pop(kMlTypes[i].$1),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
                  child: Row(
                    children: [
                      Icon(i == 0 ? LucideIcons.listFilter300 : mlTypeIcon(kMlTypes[i].$1),
                          size: 18, color: i == 0 ? AppColors.textMid : mlTypeColor(kMlTypes[i].$1)),
                      const SizedBox(width: Sp.md),
                      Expanded(
                        child: Text(kMlTypes[i].$2,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi)),
                      ),
                      if (current == kMlTypes[i].$1) Icon(LucideIcons.check300, size: 18, color: AppColors.brand),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// القائمة مجمّعةً باليوم: عنوان اليوم وعدده ثمّ بطاقةٌ بأسطرها.
List<Widget> mlDayGroups(List<MessageLog> rows, DateTime now, {required ValueChanged<MessageLog> onTap}) {
  final groups = <DateTime, List<MessageLog>>{};
  for (final m in rows) {
    final t = parseServerUtc(m.createdAt)?.toLocal();
    final key = t == null ? DateTime(1970) : DateTime(t.year, t.month, t.day);
    groups.putIfAbsent(key, () => []).add(m);
  }
  return [
    for (final e in groups.entries) ...[
      MlDayHeader(title: e.key.year == 1970 ? tl('بلا تاريخ') : mlDayTitle(e.key, now), count: e.value.length),
      const SizedBox(height: Sp.x6),
      MlDayCard(rows: e.value, onTap: onTap),
      const SizedBox(height: Sp.lg),
    ],
  ];
}

class MlSummary extends StatelessWidget {
  const MlSummary({super.key, required this.period, required this.stats, required this.status, required this.onPeriod, required this.onStatus});
  final MlPeriod period;
  final LogsStats? stats;
  final String status;
  final ValueChanged<MlPeriod> onPeriod;
  final ValueChanged<String> onStatus;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final periodWord = switch (period) {
      MlPeriod.today => tl('اليوم'),
      MlPeriod.week => tl('آخر 7 أيام'),
      MlPeriod.all => tl('كلّ السجلّ'),
    };
    return Container(
      key: const ValueKey('ml-summary'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // المدّة: ثلاثة أزرارٍ بعرضٍ متساوٍ
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: AppColors.surfaceInput, borderRadius: BorderRadius.circular(R.md)),
            child: Row(
              children: [
                for (final (p, label) in [(MlPeriod.today, tl('اليوم')), (MlPeriod.week, tl('7 أيام')), (MlPeriod.all, tl('الكلّ'))])
                  Expanded(
                    child: GestureDetector(
                      key: ValueKey('ml-period-${p.name}'),
                      onTap: () => onPeriod(p),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: Sp.x6),
                        decoration: BoxDecoration(
                          color: p == period ? AppColors.surface : Colors.transparent,
                          borderRadius: BorderRadius.circular(R.sm),
                          border: p == period ? Border.all(color: AppColors.border) : null,
                        ),
                        alignment: Alignment.center,
                        child: Text(label,
                            maxLines: 1,
                            style: p == period ? AppType.labelBold(color: AppColors.textHi) : AppType.label(color: AppColors.textMid)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Sp.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('${s?.total ?? 0}', style: AppType.statValue(color: AppColors.textHi).copyWith(fontSize: 24)),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Text(tl('رسالة — {0}', [periodWord]),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.muted(color: AppColors.textMid)),
              ),
            ],
          ),
          const SizedBox(height: Sp.md),
          Row(
            children: [
              Expanded(
                child: _StatusTile(
                  keyName: 'ml-st-sent',
                  icon: LucideIcons.checkCheck300,
                  label: tl('وصلت'),
                  value: s?.sent ?? 0,
                  color: AppColors.success,
                  selected: status == 'sent',
                  onTap: () => onStatus('sent'),
                ),
              ),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: _StatusTile(
                  keyName: 'ml-st-pending',
                  icon: LucideIcons.clock300,
                  label: tl('تنتظر'),
                  value: (s?.pending ?? 0) + (s?.processing ?? 0),
                  color: AppColors.warning,
                  selected: status == 'pending',
                  onTap: () => onStatus('pending'),
                ),
              ),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: _StatusTile(
                  keyName: 'ml-st-failed',
                  icon: LucideIcons.circleAlert300,
                  label: tl('فشلت'),
                  value: s?.failed ?? 0,
                  color: AppColors.error,
                  selected: status == 'failed',
                  onTap: () => onStatus('failed'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// خانة حالة: العدد بلون حالته (الصفر رماديّ)، والمختارة بإطار العلامة.
class _StatusTile extends StatelessWidget {
  const _StatusTile({
    required this.keyName,
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
    required this.selected,
    required this.onTap,
  });
  final String keyName;
  final IconData icon;
  final String label;
  final int value;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = value == 0 ? AppColors.textLow : color;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey(keyName),
        borderRadius: BorderRadius.circular(R.md),
        onTap: onTap,
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.sm),
          decoration: BoxDecoration(
            color: selected ? AppColors.brand.withValues(alpha: 0.08) : AppColors.surfaceInput,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: selected ? AppColors.brand.withValues(alpha: 0.6) : Colors.transparent),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 14, color: c),
                  const SizedBox(width: Sp.xs),
                  Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid))),
                ],
              ),
              const SizedBox(height: 2),
              Text('$value', style: AppType.bodyBold(color: c).copyWith(fontSize: 16, fontFeatures: const [FontFeature.tabularFigures()])),
            ],
          ),
        ),
      ),
    );
  }
}

class MlTypeButton extends StatelessWidget {
  const MlTypeButton({super.key, required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = active ? AppColors.brand : AppColors.textMid;
    return Flexible(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('ml-type'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(R.pill),
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.x6),
            decoration: BoxDecoration(
              color: active ? AppColors.brand.withValues(alpha: 0.08) : AppColors.surface,
              borderRadius: BorderRadius.circular(R.pill),
              border: Border.all(color: active ? AppColors.brand.withValues(alpha: 0.5) : AppColors.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(LucideIcons.tag300, size: 14, color: c),
                const SizedBox(width: Sp.x6),
                Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.labelBold(color: c))),
                const SizedBox(width: Sp.xs),
                Icon(LucideIcons.chevronDown300, size: 14, color: c),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MlFailNotice extends StatelessWidget {
  const MlFailNotice({super.key, required this.count, required this.onOpen});
  final int count;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const ValueKey('ml-fail-notice'),
        onTap: onOpen,
        borderRadius: BorderRadius.circular(R.md),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          decoration: BoxDecoration(
            color: AppColors.error.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: AppColors.error.withValues(alpha: 0.25)),
          ),
          child: Row(
            children: [
              Icon(LucideIcons.circleAlert300, size: 16, color: AppColors.error),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Text(tl('فشلت {0} بهذه المدّة', [mlCountMsgs(count)]),
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textHi)),
              ),
              Text(tl('عرضها'), style: AppType.labelBold(color: AppColors.error)),
            ],
          ),
        ),
      ),
    );
  }
}

class MlDayHeader extends StatelessWidget {
  const MlDayHeader({super.key, required this.title, required this.count});
  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Sp.xxs),
      child: Row(
        children: [
          Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.labelBold(color: AppColors.textMid))),
          Text(mlCountMsgs(count), style: AppType.micro(color: AppColors.textLow)),
        ],
      ),
    );
  }
}

class MlDayCard extends StatelessWidget {
  const MlDayCard({super.key, required this.rows, required this.onTap});
  final List<MessageLog> rows;
  final ValueChanged<MessageLog> onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, indent: 58, endIndent: Sp.md, color: AppColors.divider),
            _Row(m: rows[i], onTap: () => onTap(rows[i])),
          ],
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.m, required this.onTap});
  final MessageLog m;
  final VoidCallback onTap;

  String get _name {
    if ((m.recipientName ?? '').isNotEmpty) return m.recipientName!;
    if ((m.recipientUsername ?? '').isNotEmpty) return m.recipientUsername!;
    if ((m.recipientPhone ?? '').isNotEmpty) return m.recipientPhone!;
    return '—';
  }

  @override
  Widget build(BuildContext context) {
    final t = parseServerUtc(m.createdAt)?.toLocal();
    final failed = m.isFailed;
    final pending = m.isPending;
    final user = (m.recipientName ?? '').isNotEmpty ? m.recipientUsername : null;
    final sub = failed
        ? mlReasonText(m.errorMessage)
        : [mlTypeLabel(m.messageType), if ((user ?? '').isNotEmpty) user!].join(' · ');
    final (sIcon, sColor) = failed
        ? (LucideIcons.circleAlert300, AppColors.error)
        : pending
            ? (LucideIcons.clock300, AppColors.warning)
            : m.isCancelled
                ? (LucideIcons.ban300, AppColors.textLow)
                : (LucideIcons.checkCheck300, AppColors.success);
    final ch = (m.channel ?? '').toLowerCase();
    return InkWell(
      key: ValueKey('ml-row-${m.source}-${m.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm + 2),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: mlTypeColor(m.messageType).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(R.sm)),
              child: Icon(mlTypeIcon(m.messageType), size: 17, color: mlTypeColor(m.messageType)),
            ),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi)),
                  const SizedBox(height: 2),
                  Text(
                    failed ? '${mlTypeLabel(m.messageType)} · $sub' : sub,
                    // سطران بالعرض الضيّق: اليوزر لا يُقصّ (320 × 1.2)
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.muted(color: failed ? AppColors.error : AppColors.textMid),
                  ),
                ],
              ),
            ),
            const SizedBox(width: Sp.sm),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(t == null ? '—' : mlClock(t), style: AppType.micro(color: AppColors.textLow)),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (ch == 'whatsapp' || ch == 'telegram') ...[
                      Icon(ch == 'telegram' ? ChannelIcons.telegram : ChannelIcons.whatsapp, size: 13, color: AppColors.textLow),
                      const SizedBox(width: Sp.x6),
                    ],
                    Icon(sIcon, size: 15, color: sColor),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class MlEmpty extends StatelessWidget {
  const MlEmpty({super.key, required this.status, this.searching = false});
  final String status;
  final bool searching;

  @override
  Widget build(BuildContext context) {
    final text = searching ? tl('لا رسالة تطابق بحثك') : switch (status) {
      'failed' => tl('لا رسالة فشلت بهذه المدّة'),
      'pending' => tl('لا رسالة تنتظر الآن'),
      _ => tl('لا رسائل بهذه المدّة'),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.huge),
      child: Column(
        children: [
          Icon(LucideIcons.inbox300, size: 28, color: AppColors.textLow),
          const SizedBox(height: Sp.sm),
          Text(text, style: AppType.muted(color: AppColors.textMid)),
        ],
      ),
    );
  }
}
