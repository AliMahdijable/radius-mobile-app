import '../../api/debt_cutoff_api.dart' show dcDay;
import '../../api/debt_cutoff_schedule_api.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// نصوص «مواعيد الإيقاف» (فصحى، والعدد بتمييزه) — مشتركةٌ بين الشاشة والورقة والتقرير.

/// اسم السبب بلغة التطبيق (الخادم يرسل العربيّ؛ هنا نصوصٌ ثابتة تُترجم).
String dcReasonText(String? code, [String? label]) => switch (code) {
      'promise' => tl('وعد بالتسديد'),
      'partial' => tl('سدّد جزءاً'),
      'special' => tl('ظرف خاص'),
      'manager' => tl('بطلب المدير'),
      'other' => tl('أخرى'),
      null => tl('بلا سبب'),
      _ => label ?? code,
    };

/// «مرّةً واحدة» · «مرّتين» · «3 مرّات» · «11 مرّة».
String dcTimesText(int n) {
  if (n == 1) return tl('مرّةً واحدة');
  if (n == 2) return tl('مرّتين');
  if (n >= 3 && n <= 10) return tl('{0} مرّات', [n]);
  return tl('{0} مرّة', [n]);
}

/// سبب القرار مع ملاحظته: «وعد بالتسديد — يسدّد الخميس»، و«أخرى» بملاحظتها وحدها.
String dcWhyText(DcPostponeRow r) {
  final n = (r.note ?? '').trim();
  if (r.reason == null) return n.isEmpty ? tl('بلا سبب') : n;
  if (r.reason == 'other') return n.isEmpty ? dcReasonText('other') : n;
  final l = dcReasonText(r.reason, r.reasonLabel);
  return n.isEmpty ? l : '$l — $n';
}

/// من فعله: اسم الموظّف، أو «المدير».
String dcByText(DcPostponeRow r) => r.byEmployee ? (r.by ?? tl('موظّف')) : tl('المدير');

/// سطر قرارٍ بسجلّ المشترك: «أُجّل يومين حتى 2026/12/18 — وعد بالتسديد · علي · 2026/12/16».
String dcDecisionLine(DcPostponeRow r) {
  final what = switch (r.action) {
    'cancel' => tl('أُلغي الموعد'),
    'exempt' => r.toMs == null ? tl('لا يُوقَف أبداً') : tl('لا يُوقَف حتى {0}', [dcDay(r.toMs! - 1)]),
    _ => r.toMs == null ? tl('أُجّل') : tl('أُجّل حتى {0}', [dcDay(r.toMs)]),
  };
  return tl('{0} — {1} · {2} · {3}', [what, dcWhyText(r), dcByText(r), dcDay(r.atMs)]);
}

/// نوع الموعد: «مهلة الدين» · «إيقاف بتاريخ» · «موعد التسديد».
String dcKindText(DcScheduleItem it) => switch (it.kind) {
      'manual' => tl('إيقاف بتاريخ'),
      'due' => it.mode == 'remind' ? tl('تذكير بموعد التسديد') : tl('موعد التسديد'),
      _ => it.ruleName != null ? tl('جدولة: {0}', [it.ruleName]) : tl('مهلة الدين'),
    };

/// سطر موعده: متى يُوقَف أو ما حاله.
String dcWhenText(DcScheduleItem it, {DateTime? now}) {
  final t = (now ?? DateTime.now()).millisecondsSinceEpoch;
  if (it.disabled) return it.atMs == null ? tl('موقوفٌ للدين') : tl('موقوفٌ للدين منذ {0}', [dcDay(it.atMs)]);
  if (it.overdue) return it.mode == 'auto' ? tl('انتهت مهلته — يُوقَف اليوم تلقائيّاً') : tl('انتهت مهلته — بانتظار قرارك');
  final at = it.atMs;
  if (at == null) return '';
  // بيوم بغداد لا بكسر اليوم: «بعد ساعتين» اليوم لا «غداً»
  int dayNo(int ms) => ((ms + 3 * Duration.millisecondsPerHour) / Duration.millisecondsPerDay).floor();
  final days = dayNo(at) - dayNo(t);
  final when = days <= 0 ? tl('اليوم') : days == 1 ? tl('غداً') : days == 2 ? tl('بعد يومين') : days <= 10 ? tl('بعد {0} أيّام', [days]) : tl('بعد {0} يوماً', [days]);
  final hm = DateTime.fromMillisecondsSinceEpoch(at, isUtc: true).add(const Duration(hours: 3));
  final clock = '${hm.hour.toString().padLeft(2, '0')}:${hm.minute.toString().padLeft(2, '0')}';
  if (it.postponed && it.isGrace) return tl('مؤجَّل — يُوقَف {0} ({1})', [dcDay(at), when]);
  if (it.isManual && it.mode == 'remind') return tl('يُذكَّر {0} ({1})', [dcDay(at), when]);
  return it.isManual ? tl('يُوقَف {0} الساعة {1} ({2})', [dcDay(at), clock, when]) : tl('يُوقَف {0} ({1})', [dcDay(at), when]);
}

/// «يومٌ واحد» · «يومان» · «3 أيّام» · «11 يوماً».
String dcDaysText(int n) {
  if (n == 1) return tl('يومٌ واحد');
  if (n == 2) return tl('يومان');
  if (n >= 3 && n <= 10) return tl('{0} أيّام', [n]);
  return tl('{0} يوماً', [n]);
}

/// «مشتركٌ واحد» · «مشتركان» · «3 مشتركين» · «11 مشتركاً».
String dcSubsText(int n) {
  if (n == 1) return tl('مشتركٌ واحد');
  if (n == 2) return tl('مشتركان');
  if (n >= 3 && n <= 10) return tl('{0} مشتركين', [n]);
  return tl('{0} مشتركاً', [n]);
}
