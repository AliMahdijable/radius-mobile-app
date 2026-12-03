import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/util/server_time.dart';
import '../../../services/op_wa_notice.dart';
import '../../../theme/colors.dart';
import '../../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «حالات الإرسال بسجلّ الحركات» (٢٩ نوفمبر — المالك: «نبين كيف انرسلت الرساله للمشترك ويا نوع رساله ومن ياقناه»).
///
/// الخادم (`/api/reports/account-statement`، server/opMessages.js) يضع لكلّ حركةٍ لها رسالة `msg`:
/// `{type, status: sent|failed|skipped|pending|none, reason?, channels: [{ch, at}], app?: {status, at, read_at, off?}}` — حقلٌ
/// زائد يتجاهله ما قبله. هنا قراءته وسطره تحت الحركة: نوع الرسالة، وقنواتها بحالها ووقتها، أو لماذا لم تُرسل.
/// `app.off` (٢ ديسمبر — الخادم 27fd823): نسخة التطبيق دُفعت لكنّ إشعارات هاتف المشترك متوقّفة (الحالة muted) ⇒ «إشعارات هاتفه
/// متوقّفة» بلا ✓، لا «وصلت».
@immutable
class OpMessageInfo {
  const OpMessageInfo(
      {required this.type, required this.status, this.reason, this.channels = const [], this.app, this.appOff = false});

  final String? type;
  final String status;
  final String? reason;
  final List<({String ch, DateTime? at})> channels;
  final ({String status, DateTime? at, DateTime? readAt})? app;

  /// نسخة التطبيق دُفعت وحُفظت بصندوقه، لكنّ إشعارات هاتفه متوقّفة (app.off مع الحالة muted).
  final bool appOff;

  static DateTime? _at(Object? v) => v == null ? null : parseServerUtc(v.toString());

  /// `msg` الحركة ⇒ نموذج، أو null (لا رسالة لهذه الحركة / شكلٌ غير معروف).
  static OpMessageInfo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final status = (raw['status'] ?? '').toString();
    if (!const {'sent', 'failed', 'skipped', 'pending', 'none'}.contains(status)) return null;
    final chs = <({String ch, DateTime? at})>[];
    final rc = raw['channels'];
    if (rc is List) {
      for (final c in rc) {
        if (c is Map && c['ch'] is String && (c['ch'] as String).isNotEmpty) chs.add((ch: c['ch'] as String, at: _at(c['at'])));
      }
    }
    final ra = raw['app'];
    final app = ra is Map && ra['status'] is String
        ? (status: ra['status'] as String, at: _at(ra['at']), readAt: _at(ra['read_at']))
        : null;
    if (status == 'none' && app == null) return null;
    final t = raw['type'];
    final r = raw['reason'];
    return OpMessageInfo(
      type: t is String && t.isNotEmpty ? t : null,
      status: status,
      reason: r is String && r.trim().isNotEmpty ? r.trim() : null,
      channels: chs,
      app: app,
      appOff: app != null && app.status == 'muted' && ra is Map && ra['off'] == true,
    );
  }
}

/// «رسالة التفعيل» · «رسالة التسديد» … — والمجهول «الرسالة».
String opMessageTypeLabel(String? type) => switch (type) {
      'activation_notice' => tl('رسالة التفعيل'),
      'extension_notice' => tl('رسالة التمديد'),
      'payment_confirmation' => tl('رسالة التسديد'),
      'welcome_message' => tl('رسالة الترحيب'),
      _ => tl('الرسالة'),
    };

/// اسم القناة كما يعرفها الوكيل.
String opChannelLabel(String ch) => switch (ch) {
      'whatsapp' => tl('واتساب'),
      'whatsapp2' => tl('واتساب (الرقم الثاني)'),
      'telegram' || 'tg_account' => tl('تلغرام'),
      'app' => tl('التطبيق'),
      _ => ch,
    };

/// حال نسخة التطبيق. [off]: دُفعت وإشعارات هاتفه متوقّفة (مع muted وحدها).
String opAppStatusLabel(String s, {bool off = false}) => switch (s) {
      'read' => tl('قُرئت'),
      'sent' => tl('وصلت'),
      'no_device' => tl('لم تصل — لا جهاز'),
      'muted' => off ? tl('إشعارات هاتفه متوقّفة') : tl('وصلت — كاتم'),
      'failed' => tl('تعذّرت'),
      _ => tl('بالانتظار'),
    };

/// لماذا لم تُرسل: ما يختاره المدير (إشعارٌ مطفأ، مستثنى، لا قالب) بجملته، وغيره بنصّ «هل أُرسلت رسالة العمليّة؟» نفسه.
String opMessageReasonText(String? reason) {
  final r = (reason ?? '').trim();
  if (r.isEmpty) return tl('تعذّر الإرسال');
  if (r == 'feature_off:subscriber_excluded') return tl('المشترك مستثنى من الرسائل');
  if (r == OpWaNotice.employeeNoPermission) return OpWaNotice.reasonText(r);
  if (r == 'notifications_disabled') return tl('الإشعارات مطفأة');
  if (r == 'no_template') return tl('لا قالب لهذه الرسالة');
  if (r.startsWith('feature_off')) return tl('إشعار هذه العمليّة مطفأ');
  if (r == 'no_admin_id') return tl('تعذّر الإرسال');
  return OpWaNotice.reasonText(r);
}

String _hm(DateTime? t) => t == null ? '' : ' ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// السطر تحت الحركة: «رسالة التفعيل: واتساب ✓ 22:21 · التطبيق ✓ قُرئت» أو «… لم تُرسل — لا رقم للمشترك».
class OpMessageLine extends StatelessWidget {
  const OpMessageLine({super.key, required this.info});

  final OpMessageInfo info;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final i = info;
    final base = AppType.label(color: AppColors.textMid).copyWith(fontSize: 11.5, fontWeight: FontWeight.w600);
    final ok = base.copyWith(color: AppColors.success);
    final bad = base.copyWith(color: AppColors.error);
    final wait = base.copyWith(color: AppColors.warning);
    final spans = <InlineSpan>[TextSpan(text: '${opMessageTypeLabel(i.type)}: ', style: base.copyWith(color: AppColors.textHi))];
    void sep() => spans.add(TextSpan(text: '  ·  ', style: base));
    switch (i.status) {
      case 'sent':
        if (i.channels.isEmpty) {
          spans.add(TextSpan(text: tl('أُرسلت ✓'), style: ok));
        } else {
          for (final c in i.channels) {
            if (spans.length > 1) sep();
            spans.add(TextSpan(text: '${opChannelLabel(c.ch)} ✓${_hm(c.at)}', style: ok));
          }
        }
      case 'failed':
        spans.add(TextSpan(text: tl('لم تُرسل — {0}', [opMessageReasonText(i.reason)]), style: bad));
      case 'skipped':
        spans.add(TextSpan(text: tl('لم تُرسل — {0}', [opMessageReasonText(i.reason)]), style: base));
      case 'pending':
        spans.add(TextSpan(text: tl('بالانتظار…'), style: wait));
    }
    final a = i.app;
    if (a != null && a.status != 'no_device') {
      if (spans.length > 1) sep();
      // دُفعت وحُفظت بصندوقه، لكنّ هاتفه لا يعرض إشعارات التطبيق ⇒ ليست «✓» (المدير يعرف أنّها لم تظهر له)
      final quiet = i.appOff && a.status == 'muted';
      final good = !quiet && (a.status == 'read' || a.status == 'sent' || a.status == 'muted');
      spans.add(TextSpan(
        text: tl('التطبيق {0}{1}'
            '{2}', [good ? '✓ ' : (quiet ? '— ' : ''), opAppStatusLabel(a.status, off: quiet), a.status == 'read' ? _hm(a.readAt) : '']),
        style: good ? ok : (a.status == 'failed' ? bad : wait),
      ));
    }
    final icon = switch (i.status) {
      'failed' => (LucideIcons.messageSquareX300, AppColors.error),
      'skipped' => (LucideIcons.messageSquareOff300, AppColors.textLow),
      'pending' => (LucideIcons.messageSquareDot300, AppColors.warning),
      _ => (LucideIcons.messageSquareText300, AppColors.success),
    };
    return Row(
      key: const ValueKey('op-msg-line'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon.$1, size: 12, color: icon.$2)),
        const SizedBox(width: 4),
        Expanded(
          child: Text.rich(
            TextSpan(children: spans),
            key: const ValueKey('op-msg-text'),
            // أطول سطر («لم تُرسل — السبب · التطبيق — إشعارات هاتفه متوقّفة») على 320 بخطٍّ مكبَّر يحتاج أربعة أسطر
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: base.copyWith(height: 1.45),
          ),
        ),
      ],
    );
  }
}
