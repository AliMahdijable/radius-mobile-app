import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/subscriber_contacts_api.dart';
import '../core/util/phone.dart';
import '../models/subscriber.dart';
import 'employee_visibility.dart';
import 'merged_mode.dart';
import 'subscriber_contacts_index.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// رقمٌ يُرسَل إليه يدويّاً: رقم المشترك («الرقم الأوّل») أو «الواتساب الثاني» من «أرقام تواصل إضافيّة».
@immutable
class WaTarget {
  const WaTarget(this.phone, {this.second = false});

  /// كما يُرسَل (الخادم و[waPhone] يطبّعانه) — ويُعرض بصيغته المحلّيّة.
  final String phone;

  /// «الواتساب الثاني» لا رقمه بالشركة.
  final bool second;

  String get label => second ? tl('الرقم الثاني') : tl('الرقم الأوّل');

  @override
  bool operator ==(Object other) => other is WaTarget && other.phone == phone && other.second == second;

  @override
  int get hashCode => Object.hash(phone, second);

  @override
  String toString() => 'WaTarget($phone${second ? ', second' : ''})';
}

/// «على أيّ رقمٍ يُرسل» (المالك ٣٠ نوفمبر: «بلارسال اليدوي كذلك لازم قبل لايرسل نخيره على اي رقم يرسل»): قبل كلّ إرسالٍ يدويٍّ لمشترك
/// (أزرار الكارت، رسالة العمليّة، «تنبيه المشترك»، رمز QR) يختار الوكيل بين رقمه و«الواتساب الثاني» بورقة المعاينة، والمختار يُرسَل إليه
/// بالوضعين: «افتح واتسابي» يفتح محادثته، و«إرسال تلقائي» يرسله الخادم إليه (وإن لم يكن على واتساب: تلغرام المشترك ثمّ تطبيقه).
/// بلا رقمٍ ثانٍ — أو المفتاح مطفأ، أو الهاتف مخفيٌّ عن الموظّف ([Sees.phones])، أو تعذّر الجلب — رقمه وحده كما كان.
abstract final class WaTargets {
  static const _ttl = Duration(minutes: 2);
  static const _timeout = Duration(seconds: 4);
  static final _cache = <String, ({DateTime at, String? wa2})>{};

  /// شركة المشترك ويوزره: «كل الشركات» تجمع مشتركين بيوزرٍ واحد من شركاتٍ مختلفة.
  static String _key(Subscriber s) => '${s.companyKey ?? ''}|${s.username.trim().toLowerCase()}';

  static String? _clean(String? v) {
    final t = v?.trim() ?? '';
    return t.isEmpty ? null : t;
  }

  /// ما جلبته شاشة المشترك أو حفظته ورقة الأرقام (SubscriberContactsController) — فلا يُجلب ثانيةً عند الإرسال، والمحفوظ يظهر فوراً.
  static void remember(Subscriber s, String? wa2) {
    if (s.username.trim().isEmpty) return;
    _cache[_key(s)] = (at: DateTime.now(), wa2: _clean(wa2));
    // وخريطة الصفحة (البحث بالرقم الثاني وعمود الهاتف بالجدول) — المحفوظ يظهر فيهما فوراً
    SubscriberContactsIndex.remember(s, wa2);
  }

  @visibleForTesting
  static void reset() => _cache.clear();

  /// «الواتساب الثاني» لـ[s] (بصيغة الخادم المحلّيّة 07…) أو null. لا يرمي، ولا ينتظر أكثر من ٤ ثوانٍ: الإرسال لا يتعطّل لأجله.
  static Future<String?> secondOf(Subscriber s) async {
    if (!Sees.phones || s.username.trim().isEmpty) return null;
    final hit = _cache[_key(s)];
    if (hit != null && DateTime.now().difference(hit.at) < _ttl) return hit.wa2;
    try {
      // «كل الشركات»: أرقام مشترك الصفّ من شركته (كالبطاقة)
      final r = await MergedOps.run(s, () => SubscriberContactsApi.get(s.username)).timeout(_timeout);
      if (!r.ok) return null;
      final wa2 = r.enabled ? _clean(r.contact?.waPhone2) : null;
      remember(s, wa2);
      return wa2;
    } catch (_) {
      return null;
    }
  }

  /// تسميات [phones] («الرقم الأوّل»/«الرقم الثاني») كما في [targets] — رقمٌ ليس فيها ⇒ «الرقم الأوّل».
  static List<String> labelsOf(List<WaTarget> targets, List<String> phones) => [
        for (final p in phones) targets.firstWhere((t) => t.phone == p, orElse: () => WaTarget(p)).label,
      ];

  /// الرقم نفسه بصيغتين (07… و9647… و+964 …).
  static bool same(String a, String b) {
    final x = waPhone(a);
    return x.isNotEmpty && x == waPhone(b);
  }

  /// أرقام الإرسال لـ[s] ورقمه [phone] (قد يكون فارغاً): رقمه ثمّ الثاني إن اختلف. فارغةٌ ⇒ لا رقم أصلاً.
  static Future<List<WaTarget>> of(Subscriber s, String phone) async {
    final first = phone.trim();
    final wa2 = await secondOf(s);
    return [
      if (first.isNotEmpty) WaTarget(first),
      if (wa2 != null && !same(wa2, first)) WaTarget(wa2, second: true),
    ];
  }

  /// معاينة رسالة العمليّة: الخادم اختار رقمها [serverPhone] — رقم المشترك، أو «الثاني» حين رقمه غائبٌ أو ليس على واتساب. ⇒ رقمه ثمّ
  /// الثاني، والمختار أوّلاً ما اختاره الخادم (الورقة تبدأ عليه). رقمٌ غيرهما (حامل اليوزر الفري، الرقم البديل) ⇒ هو وحده كما كان.
  static Future<List<WaTarget>> forPreview(Subscriber s, String serverPhone) async {
    final p = serverPhone.trim();
    final wa2 = await secondOf(s);
    if (wa2 == null || p.isEmpty) return [if (p.isNotEmpty) WaTarget(p)];
    final first = s.displayPhone.trim();
    if (same(p, wa2)) {
      return [
        if (first.isNotEmpty && !same(first, wa2)) WaTarget(first),
        WaTarget(p, second: true),
      ];
    }
    if (first.isNotEmpty && same(p, first)) return [WaTarget(p), WaTarget(wa2, second: true)];
    return [WaTarget(p)];
  }
}
