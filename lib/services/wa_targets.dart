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
  const WaTarget(this.phone, {this.second = false, this.primary = false, this.ordinal = 0});

  /// كما يُرسَل (الخادم و[waPhone] يطبّعانه) — ويُعرض بصيغته المحلّيّة.
  final String phone;

  /// «الواتساب الثاني» لا رقمه بالشركة.
  final bool second;

  /// «رقم الإرسال» (١٠ ديسمبر — المالك: «يصير الثانوي هو الاساسي للارسال، يتجاهل الاول النظام»): الثاني اختاره الوكيل رقماً
  /// للإرسال ⇒ الورقة تبدأ عليه وحده، والأوّل «متجاهَل» يُختار صراحةً إن أراده.
  final bool primary;

  /// ترتيبه بين أرقام المشترك — للتسمية وحدها (لا يدخل المساواة): «رقمان بحقلٍ واحد» (١٧ ديسمبر) ⇒ رقماه بالشركة الأوّل والثاني،
  /// و«الواتساب الثاني» بعدهما الثالث.
  final int ordinal;

  String get label => ordinal >= 2
      ? tl('الرقم الثالث')
      : (second || ordinal == 1)
          ? tl('الرقم الثاني')
          : tl('الرقم الأوّل');

  @override
  bool operator ==(Object other) => other is WaTarget && other.phone == phone && other.second == second && other.primary == primary;

  @override
  int get hashCode => Object.hash(phone, second, primary);

  @override
  String toString() => 'WaTarget($phone${second ? ', second' : ''}${primary ? ', primary' : ''})';
}

/// «على أيّ رقمٍ يُرسل» (المالك ٣٠ نوفمبر: «بلارسال اليدوي كذلك لازم قبل لايرسل نخيره على اي رقم يرسل»): قبل كلّ إرسالٍ يدويٍّ لمشترك
/// (أزرار الكارت، رسالة العمليّة، «تنبيه المشترك»، رمز QR) يختار الوكيل بين رقمه و«الواتساب الثاني» بورقة المعاينة، والمختار يُرسَل إليه
/// بالوضعين: «افتح واتسابي» يفتح محادثته، و«إرسال تلقائي» يرسله الخادم إليه (وإن لم يكن على واتساب: تلغرام المشترك ثمّ تطبيقه).
/// بلا رقمٍ ثانٍ — أو المفتاح مطفأ، أو الهاتف مخفيٌّ عن الموظّف ([Sees.phones])، أو تعذّر الجلب — رقمه وحده كما كان.
abstract final class WaTargets {
  static const _ttl = Duration(minutes: 2);
  static const _timeout = Duration(seconds: 4);
  static final _cache = <String, ({DateTime at, String? wa2, bool primary})>{};

  /// شركة المشترك ويوزره: «كل الشركات» تجمع مشتركين بيوزرٍ واحد من شركاتٍ مختلفة.
  static String _key(Subscriber s) => '${s.companyKey ?? ''}|${s.username.trim().toLowerCase()}';

  static String? _clean(String? v) {
    final t = v?.trim() ?? '';
    return t.isEmpty ? null : t;
  }

  /// ما جلبته شاشة المشترك أو حفظته ورقة الأرقام (SubscriberContactsController) — فلا يُجلب ثانيةً عند الإرسال، والمحفوظ يظهر فوراً.
  static void remember(Subscriber s, String? wa2, {bool primary = false}) {
    if (s.username.trim().isEmpty) return;
    final w = _clean(wa2);
    _cache[_key(s)] = (at: DateTime.now(), wa2: w, primary: w != null && primary);
    // وخريطة الصفحة (البحث بالرقم الثاني وعمود الهاتف بالجدول) — المحفوظ يظهر فيهما فوراً
    SubscriberContactsIndex.remember(s, wa2, primary: primary);
  }

  @visibleForTesting
  static void reset() => _cache.clear();

  /// «الواتساب الثاني» لـ[s] (بصيغة الخادم المحلّيّة 07…) أو null. لا يرمي، ولا ينتظر أكثر من ٤ ثوانٍ: الإرسال لا يتعطّل لأجله.
  static Future<String?> secondOf(Subscriber s) async => (await infoOf(s))?.wa2;

  /// «الواتساب الثاني» و«رقم الإرسال» لـ[s] — أو null (لا يُعرف). لا يرمي، ولا ينتظر أكثر من ٤ ثوانٍ.
  static Future<({String? wa2, bool primary})?> infoOf(Subscriber s) async {
    if (!Sees.phones || s.username.trim().isEmpty) return null;
    final hit = _cache[_key(s)];
    if (hit != null && DateTime.now().difference(hit.at) < _ttl) return (wa2: hit.wa2, primary: hit.primary);
    try {
      // «كل الشركات»: أرقام مشترك الصفّ من شركته (كالبطاقة)
      final r = await MergedOps.run(s, () => SubscriberContactsApi.get(s.username)).timeout(_timeout);
      if (!r.ok) return null;
      final wa2 = r.enabled ? _clean(r.contact?.waPhone2) : null;
      final primary = wa2 != null && (r.contact?.sendToSecond ?? false);
      remember(s, wa2, primary: primary);
      return (wa2: wa2, primary: primary);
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
  /// «رقمان بحقلٍ واحد» (١٧ ديسمبر — المالك: «لازم يرسلون للاثنين … يدوي تلقائي مجدولات أي شيء»): حقل هاتفه فيه رقمان ⇒ كلٌّ هدفٌ
  /// بصيغته المحلّيّة (الورقة تعلّمها كلّها من البداية)، ثمّ «الواتساب الثاني» إن اختلف عنهما.
  static Future<List<WaTarget>> of(Subscriber s, String phone) async {
    final first = phone.trim();
    final info = await infoOf(s);
    final wa2 = info?.wa2;
    final company = _companyOf(first);
    if (company.length >= 2) {
      return [
        for (var i = 0; i < company.length; i++) WaTarget(company[i], ordinal: i),
        if (wa2 != null && !company.any((c) => same(c, wa2)))
          WaTarget(wa2, second: true, primary: info!.primary, ordinal: company.length),
      ];
    }
    return [
      if (first.isNotEmpty) WaTarget(first),
      if (wa2 != null && !same(wa2, first)) WaTarget(wa2, second: true, primary: info!.primary),
    ];
  }

  /// أرقام حقل الهاتف بصيغتها المحلّيّة حين يكون فيه رقمان أو أكثر ([waPhones]) — وإلّا [] (رقمٌ واحد كما هو).
  static List<String> _companyOf(String raw) {
    final many = raw.isEmpty ? const <String>[] : waPhones(raw);
    return many.length >= 2 ? [for (final n in many) localPhone(n)] : const <String>[];
  }

  /// معاينة رسالة العمليّة: الخادم اختار رقمها [serverPhone] — رقم المشترك، أو «الثاني» حين رقمه غائبٌ أو ليس على واتساب. ⇒ رقمه ثمّ
  /// الثاني، والمختار أوّلاً ما اختاره الخادم (الورقة تبدأ عليه). رقمٌ غيرهما (حامل اليوزر الفري، الرقم البديل) ⇒ هو وحده كما كان.
  static Future<List<WaTarget>> forPreview(Subscriber s, String serverPhone) async {
    final p = serverPhone.trim();
    final info = await infoOf(s);
    final wa2 = info?.wa2;
    final primary = info?.primary ?? false;
    // «رقمان بحقلٍ واحد» (١٧ ديسمبر): الخادم اختار أحد رقميه ⇒ الورقة بكلّ أرقامه (والثاني إن اختلف)، رقمه المختار أوّلاً
    final company = _companyOf(s.displayPhone.trim());
    if (p.isNotEmpty && company.length >= 2 && company.any((c) => same(c, p))) {
      final ordered = [p, for (final c in company) if (!same(c, p)) c];
      return [
        for (var i = 0; i < ordered.length; i++) WaTarget(ordered[i], ordinal: i),
        if (wa2 != null && !company.any((c) => same(c, wa2)))
          WaTarget(wa2, second: true, primary: primary, ordinal: ordered.length),
      ];
    }
    if (wa2 == null || p.isEmpty) return [if (p.isNotEmpty) WaTarget(p)];
    final first = s.displayPhone.trim();
    if (same(p, wa2)) {
      return [
        if (first.isNotEmpty && !same(first, wa2)) WaTarget(first),
        WaTarget(p, second: true, primary: primary),
      ];
    }
    // «رقم الإرسال» الثاني وخادمٌ أقدم اختار رقمه بالشركة ⇒ الورقة تبدأ على الثاني (primary)
    if (first.isNotEmpty && same(p, first)) return [WaTarget(p), WaTarget(wa2, second: true, primary: primary)];
    return [WaTarget(p)];
  }
}
