import 'package:flutter/foundation.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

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

  /// نوعها لجهاز المشترك: `ont` · `ubnt` · `tplink` · `tprouter` · `mikrotik` · بيانات المشترك `own` (تلقائي) / `own-ont` /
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
  static DeviceWebSavedSource ofDevice(NetworkDevice d) => () async {
        if (!d.hasCredentials) return const [];
        final c = await NetworkDevicesApi.getCredentials(d.id);
        return fromDeviceCredentials(c);
      };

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

  /// عنوانٌ بلا جهازٍ مسجّل (متّصلٌ بسكتر، طرفٌ مقابل): ما دخل به التطبيق عليه وحده، إن فحصه كجهاز مشترك.
  static DeviceWebSavedSource ofAddress(String address) =>
      () async => _map(await DeviceProbeApi.webLoginsFor(address: address, winnersOnly: true));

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
        _ => tl('بيانات محفوظة'),
      };
}
