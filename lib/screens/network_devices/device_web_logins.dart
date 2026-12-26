import 'package:flutter/foundation.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../../api/company_route.dart';
import '../../api/device_probe_api.dart';
import '../../api/network_devices_api.dart';
import '../../models/network_device.dart';

/// بيانات دخولٍ محفوظة تُعبّأ في صفحة الجهاز داخل التطبيق ([DeviceWebScreen]) — المالك ٨ ديسمبر ٢٠٢٦: «اي سوي تعبئة الدخول
/// من الاعتمادات المحفوظة». تُكتب في خانتَي الدخول ولا يُضغط «دخول» بدل المدير (الدخول الغلط يقفل بعض الأجهزة: ZTE وTP-Link
/// وميكروتك تعدّ المحاولات)، ولا تظهر كلمة المرور في التطبيق.
@immutable
class DeviceWebSaved {
  const DeviceWebSaved({
    required this.user,
    required this.password,
    required this.label,
    this.sure = false,
    this.proven = false,
    this.family,
  });

  /// فارغ ⇒ كلمة مرور وحدها (راوترات Archer الحديثة وTenda).
  final String user;
  final String password;

  /// من أين — «بيانات الجهاز»، «بيانات المشترك»، «Ubiquiti (UBNT)»…
  final String label;

  /// تخصّ هذا الجهاز بعينه (بياناته، أو دخل بها التطبيق عليه، أو بيانات المشترك، أو نوعه المعروف) ⇒ تُعبّأ وحدها حين تظهر
  /// خانات الدخول. غير ذلك ⇒ تُعرض للاختيار فقط.
  final bool sure;

  /// دخل بها التطبيق على هذا الجهاز (فحص جهاز المشترك) — «مجرَّبة» في القائمة.
  final bool proven;

  /// نوعها لجهاز المشترك: `ont` · `ubnt` · `tplink` · `tprouter` · `mikrotik` · `generic` («راوترات أخرى») · بيانات المشترك `own` (تلقائي) / `own-ont` /
  /// `own-radio` · `own2` — يطابق نوع الجهاز الذي تقوله صفحته ([fits]). null لجهاز القسم (بياناته له وحده).
  final String? family;

  /// تصلح لجهازٍ تقول صفحته إنّه [page] (`ont` · `ubnt` · `tplink` · `tprouter` · `mikrotik`): من نوعه، أو بيانات المشترك بنوعٍ
  /// يشمله (التلقائيّ يشمل الكلّ)، وصفحة «كلمة مرور فقط» تقبل بيانات TP-Link (كلمتها).
  bool fits(String page) {
    final f = family;
    if (f == null) return true;
    if (f == page) return true;
    if (f == 'own' || f == 'own2') return true;
    if (f == 'own-ont') return page == 'ont';
    if (f == 'own-radio') return page != 'ont';
    if (f == 'generic') return proven; // «راوترات أخرى» لا نوع لها: ما دخل به التطبيق على هذا الجهاز نفسه وحده
    return page == 'tprouter' && f == 'tplink';
  }

  @override
  bool operator ==(Object other) =>
      other is DeviceWebSaved && other.user == user && other.password == password && other.label == label;

  @override
  int get hashCode => Object.hash(user, password, label);
}

/// يجلب بيانات الدخول المحفوظة لصفحةٍ تُفتح — بترتيب الأرجح أوّلاً. يُنادى مرّةً عند فتحها.
typedef DeviceWebSavedSource = Future<List<DeviceWebSaved>> Function();

/// مصادر [DeviceWebSavedSource]: جهازٌ من قسم الأجهزة، وجهاز مشترك، وعنوانٌ وحده.
abstract final class DeviceWebSavedLogins {
  /// جهازٌ من قسم الأجهزة: بيانات صفحته المحفوظة معه (أولت HSGQ: `web_user`/`web_pass`)، وإلّا يوزره وكلمة مروره (مايكروتك،
  /// يوبيكويتي، ميموزا، سيسكو…) — وهي نفسها دخول واجهته. جهازٌ بالـSNMP وحده (الـcommunity ليست دخولاً) ⇒ لا شيء.
  static DeviceWebSavedSource ofDevice(NetworkDevice d) => () => _forDevice(d);

  static Future<List<DeviceWebSaved>> _forDevice(NetworkDevice d) async {
    if (!d.hasCredentials) return const [];
    final c = await NetworkDevicesApi.getCredentials(d.id);
    return fromDeviceCredentials(c);
  }

  /// بيانات جهازٍ من الخادم ⇒ ما يُعبّأ.
  @visibleForTesting
  static List<DeviceWebSaved> fromDeviceCredentials(Map<String, dynamic> c) {
    String s(String k) => (c[k] ?? '').toString();
    final wu = s('web_user').trim();
    final wp = s('web_pass');
    if (wu.isNotEmpty || wp.isNotEmpty) {
      return [DeviceWebSaved(user: wu, password: wp, label: tl('بيانات صفحة الجهاز'), sure: true)];
    }
    final u = s('user').trim();
    final p = s('pass');
    if (u.isEmpty && p.isEmpty) return const [];
    return [DeviceWebSaved(user: u, password: p, label: tl('بيانات الجهاز'), sure: true)];
  }

  /// جهاز مشترك (جدول المشتركين، كارت المشترك): ما دخل به التطبيق على هذا العنوان، ثمّ بيانات المشترك، ثمّ «بيانات الدخول»
  /// العامّة — [DeviceProbeApi.webLoginsFor].
  static DeviceWebSavedSource ofSubscriber({required String address, required String username, String? company}) =>
      () async => _map(await DeviceProbeApi.webLoginsFor(
            address: address,
            subscriberUsername: username,
            company: company,
          ));

  /// عنوانٌ وحده (سطر «السكتر» بكارت المشترك، متّصلٌ بسكتر، طرفٌ مقابل) — ٢١ ديسمبر، المالك بصورة صفحة سكترٍ فارغة الخانات
  /// فُتحت من كارت مشترك: «مشكلة ملئ الباسورد بعض الاجهزه مجاي تنمنلي تلقائي»:
  /// ① العنوان **جهازٌ مسجَّل بقسم الأجهزة** ⇒ بياناته هو، كأنّه فُتح من القسم ([registered]) — كان الرابط لا يسأل القسم أصلاً،
  ///   فسكترٌ محفوظٌ ببياناته يفتح بخانتين فارغتين؛
  /// ② وإلّا ⇒ ما دخل به التطبيق عليه، ثمّ «بيانات الدخول» العامّة — وتُعبّأ منها المثبّتة لنوع صفحته وحده
  ///   ([DeviceWebScreen.familyScript])، كجهاز المشترك تماماً: نوعٌ لا يُعرف ⇒ لا يظهر شيء.
  /// [company]: شركة الصفّ في «كل الشركات» (null = المفتوحة).
  static DeviceWebSavedSource ofAddress(String address, {String? company}) =>
      () => _forAddress(address, company);

  static Future<List<DeviceWebSaved>> _forAddress(String address, String? company) async {
    final own = await registered(address, company: company);
    if (own.isNotEmpty) return own;
    return _map(await DeviceProbeApi.webLoginsFor(address: address, company: company));
  }

  /// بيانات الجهاز المسجَّل بقسم الأجهزة على [address]:
  /// - مسجَّلٌ **بالعنوان نفسه** (المنفذ نفسه — 80 و443 وبلا منفذ سواء) وبياناته واحدة ⇒ مؤكَّدة، تُعبّأ وحدها؛
  /// - أكثر من جهازٍ على العنوان ببياناتٍ مختلفة، أو مسجَّلٌ على المضيف بمنفذٍ آخر (خدمةٌ غيرها) ⇒ بأسمائها للاختيار
  ///   بالمفتاح، لا تلقائيّاً (لا تُكتب بيانات جهازٍ في صفحة آخر)؛
  /// - لا جهاز، أو بلا بيانات (SNMP وحده)، أو تعذّر القسم (موظّفٌ بلا صلاحيّته، خادمٌ بطيء، شركةٌ أخرى في «كل الشركات»
  ///   لا تُعطى بيانات أجهزتها) ⇒ فارغة، والصفحة تكمل بما بعدها.
  @visibleForTesting
  static Future<List<DeviceWebSaved>> registered(String address, {String? company}) async {
    final want = _hostPort(address);
    if (want == null) return const [];
    final List<NetworkDevice> all;
    try {
      // قائمة القسم لا تؤخّر الصفحة: خادمٌ بطيء ⇒ تكمل بلا بيانات الجهاز (والمفتاح يبقى لما بعدها)
      all = await _devicesOf(company).timeout(_devicesWait);
    } catch (_) {
      return const [];
    }
    final same = <NetworkDevice>[];
    final exact = <NetworkDevice>[];
    for (final d in all) {
      if (!d.hasCredentials) continue;
      final hp = _hostPort(d.ip);
      if (hp == null || hp.host != want.host) continue;
      same.add(d);
      if (hp.port == want.port) exact.add(d);
    }
    final pick = exact.isNotEmpty ? exact : same;
    final found = <({NetworkDevice d, DeviceWebSaved s})>[];
    for (final d in pick) {
      try {
        final c = await CompanyRoute.pin(company, () => NetworkDevicesApi.getCredentials(d.id));
        for (final s in fromDeviceCredentials(c)) {
          if (found.any((e) => e.s.user == s.user && e.s.password == s.password)) continue;
          found.add((d: d, s: s));
        }
      } catch (_) {
        // بيانات هذا الجهاز لم تُعطَ ⇒ يُترك (لا تخمين)
      }
    }
    // مؤكَّدة (تُعبّأ وحدها): جهازٌ واحد على العنوان نفسه بمنفذه. غير ذلك ⇒ بأسمائها للاختيار بالمفتاح.
    if (exact.isNotEmpty && found.length == 1) return [found.single.s];
    return [
      for (final e in found)
        DeviceWebSaved(user: e.s.user, password: e.s.password, label: '${e.s.label} — ${e.d.name}'),
    ];
  }

  /// المضيف (بحروفٍ صغيرة، بلا قوسَي IPv6) والمنفذ الصريح (0 = منفذ الويب: بلا منفذ أو 80 أو 443) لعنوانٍ كما يُكتب: `10.0.0.1` · `10.0.0.1:8080` ·
  /// `http://10.0.0.1/` · `fe80::1`. غير عنوان ⇒ null. (تحليل [DeviceIpLink.urlFor] نفسه — بلا استيراده: هو يستورد هذا الملفّ.)
  static ({String host, int port})? _hostPort(String raw) {
    final v = raw.trim();
    if (v.isEmpty || v == '—' || v == '-' || RegExp(r'\s').hasMatch(v)) return null;
    Uri? u;
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(v)) {
      u = Uri.tryParse(v);
    } else {
      final host = ':'.allMatches(v).length > 1 && !v.startsWith('[') ? '[$v]' : v;
      u = Uri.tryParse('http://$host');
    }
    if (u == null || u.host.isEmpty) return null;
    final port = u.hasPort ? u.port : 0;
    return (host: u.host.toLowerCase(), port: port == 80 || port == 443 ? 0 : port);
  }

  static const _devicesWait = Duration(seconds: 5);

  static Future<List<NetworkDevice>> _devicesOf(String? company) =>
      debugDevices?.call(company) ?? NetworkDevicesApi.recentList(company: company);

  /// للاختبار: قائمة أجهزة القسم بلا خادم (null ⇒ الخادم).
  @visibleForTesting
  static Future<List<NetworkDevice>> Function(String? company)? debugDevices;

  static List<DeviceWebSaved> _map(List<({String user, String pass, String family, bool sure, bool proven})> l) => [
        for (final e in l)
          DeviceWebSaved(
            user: e.user,
            password: e.pass,
            label: labelOf(e.family),
            sure: e.sure,
            proven: e.proven,
            family: e.family,
          ),
      ];

  /// اسم المصدر بالقائمة — أسماء شاشة «بيانات الدخول» نفسها كي تُعرف.
  @visibleForTesting
  static String labelOf(String family) => switch (family) {
        'own' || 'own-ont' || 'own-radio' => tl('بيانات المشترك'),
        'own2' => tl('بيانات المشترك — الجهاز الثاني'),
        'ont' => 'ONT — Huawei / ZTE',
        'ubnt' => 'Ubiquiti (UBNT)',
        'tplink' => 'TP-Link',
        'tprouter' => tl('راوتر — كلمة مرور فقط'),
        'mikrotik' => 'MikroTik',
        'generic' => tl('راوترات أخرى'),
        _ => tl('بيانات محفوظة'),
      };
}
