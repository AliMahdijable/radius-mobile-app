import 'dart:async';
import 'dart:convert' show jsonEncode;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../../core/net/device_net.dart';
import '../../core/net/device_web_relay.dart';
import '../../core/net/web_proxy.dart';
import '../../core/platform/app_platform.dart';
import '../../core/platform/desk_ui_scale.dart';
import '../../core/util/bidi.dart';
import '../../core/util/clipboard_helper.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart' show showSheetSnack;
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'device_web_inapp.dart';
import 'device_web_logins.dart';
import 'device_web_windows.dart';
import 'widgets/device_ip_link.dart';

/// صفحة الجهاز داخل التطبيق (٧ ديسمبر ٢٠٢٦ — المالك: «بقسم الاجهزه نكدر نخلي النقر ع الجهاز ايبيه يفتح صفحه بداخل التطبيق»
/// ثمّ «اي … وابني صفحة الجهاز لـ206»). كان النقر على عنوان الجهاز ([DeviceIpLink]) يخرج للمتصفح؛ الآن واجهة إدارته نفسها
/// (`http://IP`) هنا: شريطٌ باسم الجهاز، وتحته العنوان الحاليّ ونسخه، و«تحديث»، و«افتح بالمتصفح» احتياطاً (رفع الفيرموير وحفظ
/// النسخة الاحتياطيّة يحتاجان المتصفح)، وشريط تحميل، ورسالةٌ واضحة حين لا يردّ الجهاز.
///
/// - أندرويد وآيفون والماك ([supported]) — ويندوز بلا WebView في التطبيق ⇒ المتصفح كما كان.
/// - شهادة https من صنع الجهاز (يونيفاي، بعض المايكروتك): عنوانٌ محلّيّ ([isLocalHost]) ⇒ نكمل ويظهر «شهادة غير موثّقة» بالشريط؛
///   عنوانٌ عامّ ⇒ يُسأل المدير أوّلاً.
/// - **تعبئة الدخول من المحفوظ** (٨ ديسمبر — المالك: «اي سوي تعبئة الدخول من الاعتمادات المحفوظة»، [logins]): حين تظهر خانتا
///   الدخول في صفحة الجهاز نفسه تُكتب فيهما بياناته المحفوظة ([DeviceWebSaved.sure]) — **ولا يُضغط «دخول»** بدل المدير (الدخول
///   الغلط يقفل بعض الأجهزة)، ومرّةً واحدة في أوّل الصفحة؛ ومفتاحٌ بسطر العنوان يعبّئها متى شاء أو يختار غيرها. ودخول HTTP
///   (Basic) تُعبّأ ورقته منها. لا تُعطى لعنوانٍ غير الجهاز، ولا تظهر كلمة المرور، ولا يُحفظ ما يكتبه المدير.
/// - رسائل الصفحة (alert / confirm / prompt — «Reboot?» في مايكروتك) بورقة التطبيق؛ بدونها يرفضها الآيفون صامتاً.
/// - **النوافذ** (١١ ديسمبر — «Select…» لمسح المحطّات في airOS، [InAppDeviceWebEngine]): ما تفتحه الصفحة يظهر فوقها ([_PopupPage])
///   مربوطاً بها فيصل اختيارها، و`window.close()` يغلقه.
/// - رجوع النظام يرجع داخل الصفحة أوّلاً ما دام لها سجلّ، و«✕» يغلقها.
class DeviceWebScreen extends StatefulWidget {
  const DeviceWebScreen({
    super.key,
    required this.url,
    required this.ip,
    this.title,
    this.engineFactory,
    this.logins,
  });

  /// رابط الجهاز ([DeviceIpLink.urlFor]).
  final Uri url;

  /// العنوان كما سُجّل — يُنسخ.
  final String ip;

  /// اسم الجهاز لشريط العنوان؛ غيابه ⇒ العنوان نفسه.
  final String? title;

  final DeviceWebEngineFactory? engineFactory;

  /// بيانات الدخول المحفوظة لهذا الجهاز ([DeviceWebSavedLogins]) — null ⇒ لا تعبئة.
  final DeviceWebSavedSource? logins;

  /// للاختبار وحده: متصفّحٌ بديل.
  @visibleForTesting
  static DeviceWebEngineFactory? debugEngineFactory;

  /// للاختبار وحده: تُفتح الصفحة داخل التطبيق؟ (null = حسب المنصّة).
  @visibleForTesting
  static bool? debugSupported;

  /// صفحةٌ داخل التطبيق ممكنة: أندرويد وآيفون والماك؛ ويندوز (بلا WebView) ⇒ المتصفح. الاختبارات على الماك ⇒ المتصفح ما لم
  /// يُطلب غيره ([debugSupported]).
  /// ويندوز الحقيقيّ (لا الاختبار): يُسأل أوّلاً هل Edge المدمج موجود ([WindowsWeb.available]).
  static bool get checkWindowsRuntime => debugSupported == null && AppPlatform.isWindows;

  static bool get supported {
    final d = debugSupported;
    if (d != null) return d;
    if (kIsWeb) return false;
    // ويندوز (٨ ديسمبر): متصفّح Edge المدمج (WebView2) — وإن لم يوجد فالمتصفّح الخارجيّ ([DeviceIpLink.openInside] يسأل)
    return Platform.isAndroid || Platform.isIOS || AppPlatform.isMacDesktop || AppPlatform.isWindows;
  }

  /// عنوانٌ من الشبكة المحلّيّة: IPv4 الخاصّة (10/8، 172.16/12، 192.168/16)، ومشتركة مزوّد الخدمة (100.64/10)، و169.254/16
  /// و127/8، وIPv6 المحلّيّة (fc00::/7، fe80::/10، ::1)، واسمٌ بلا نقطة أو بـ.local/.lan — شهادته غير الموثّقة طبيعيّة.
  @visibleForTesting
  static bool isLocalHost(String host) {
    var h = host.trim().toLowerCase();
    if (h.startsWith('[') && h.endsWith(']')) h = h.substring(1, h.length - 1);
    if (h.isEmpty) return false;
    final v4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(h);
    if (v4 != null) {
      final o = [for (var i = 1; i <= 4; i++) int.parse(v4.group(i)!)];
      if (o.any((x) => x > 255)) return false;
      return o[0] == 10 ||
          o[0] == 127 ||
          (o[0] == 172 && o[1] >= 16 && o[1] <= 31) ||
          (o[0] == 192 && o[1] == 168) ||
          (o[0] == 169 && o[1] == 254) ||
          (o[0] == 100 && o[1] >= 64 && o[1] <= 127);
    }
    if (h.contains(':')) {
      if (h == '::1') return true;
      final first = int.tryParse(h.split(':').first, radix: 16);
      if (first == null) return false;
      return (first & 0xfe00) == 0xfc00 || (first & 0xffc0) == 0xfe80;
    }
    if (RegExp(r'^[\d.]+$').hasMatch(h)) return false; // أرقامٌ ليست عنواناً سليماً
    if (!h.contains('.')) return true;
    return h.endsWith('.local') || h.endsWith('.lan');
  }

  /// اتّجاه نصٍّ من أوّل حرفٍ قويّ فيه — رسائل الأجهزة إنجليزيّة غالباً («Are you sure?» لا «?Are you sure»).
  @visibleForTesting
  static TextDirection directionOf(String s, {TextDirection fallback = TextDirection.rtl}) {
    for (final r in s.runes) {
      if ((r >= 0x0590 && r <= 0x08FF) || (r >= 0xFB1D && r <= 0xFDFF) || (r >= 0xFE70 && r <= 0xFEFF)) {
        return TextDirection.rtl;
      }
      if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A) || (r >= 0xC0 && r <= 0x24F)) return TextDirection.ltr;
    }
    return fallback;
  }

  /// سكربت تعبئة الدخول: يكتب [user] و[password] في خانتَي الدخول إن كانت الصفحة على [host] نفسه، ويُرجع نتيجته
  /// ([fillResultOf]). لا يضغط شيئاً. القيم نصوص JSON (لا تُحقن). [auto] (التلقائيّة): تُشترط علامة «دخول» في الصفحة، ولا تُمسّ
  /// خانةٌ كتب فيها المدير بيده ولا كلمة مرورٍ موجودة.
  @visibleForTesting
  static String fillScript({
    required String host,
    required String user,
    required String password,
    required bool auto,
  }) {
    String q(String v) => jsonEncode(v).replaceAll('\u2028', r'\u2028').replaceAll('\u2029', r'\u2029');
    final h = host.toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
    return '(function(H,U,P,A){$_fillJs})(${q(h)},${q(user)},${q(password)},$auto)';
  }

  /// سكربت المراقبة: يبدأ تسجيل الخانات التي يكتب فيها المدير بيده ([_pageJs]) — يُشغَّل والصفحة ما زالت تُحمَّل، فما يكتبه قبل
  /// اكتمالها معروفٌ للتعبئة التلقائيّة فلا تمسّه. لا يغيّر شيئاً في الصفحة ولا يعمل على عنوانٍ غير [host].
  @visibleForTesting
  static String watchScript({required String host}) {
    final h = host.toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
    return "(function(H){try{$_pageJs return 'ok';}catch(e){return 'error';}})(${jsonEncode(h)})";
  }

  /// أوّل السكربتين: الصفحة على المضيف نفسه، ووثائقها (الإطارات من الأصل نفسه أيضاً)، وسجلّ «كتبها المدير بيده» لكلّ وثيقة:
  /// خانةٌ وصلها حدث `input` **موثوق** (من لوحة المفاتيح — ما يرسله سكربتنا أو سكربت الصفحة غير موثوق) تُحفظ في `WeakSet` على
  /// نافذتها، من أوّل تشغيل.
  static const _pageJs = r'''
  var h = String(location.hostname || '').toLowerCase().replace(/^\[|\]$/g, '');
  if (h !== H) return 'host';
  var docs = [document];
  (function walk(d, depth) {
    if (depth > 2) return;
    var fr = d.querySelectorAll('iframe,frame');
    for (var i = 0; i < fr.length; i++) {
      try {
        var cd = fr[i].contentDocument;
        if (cd && cd.documentElement) { docs.push(cd); walk(cd, depth + 1); }
      } catch (e) {}
    }
  })(document, 0);
  function typedOf(d) {
    var w = d.defaultView || window;
    if (!w.__msvcsTyped && typeof w.WeakSet === 'function') {
      var set = new w.WeakSet();
      w.__msvcsTyped = set;
      d.addEventListener('input', function (ev) { if (ev && ev.isTrusted && ev.target) set.add(ev.target); }, true);
    }
    return w.__msvcsTyped || null;
  }
  for (var q = 0; q < docs.length; q++) { try { typedOf(docs[q]); } catch (e) {} }
''';

  /// جسم [fillScript]. خانة كلمة مرورٍ **واحدة** ظاهرة (اثنتان فأكثر = تغيير كلمة المرور؛ `new-password` كذلك)، في نموذجٍ لا
  /// يزيد على ثلاث خانات كتابة (الإعدادات خاناتها كثيرة — كلمة الواي فاي لا تُملأ بكلمة الجهاز)، واليوزر آخر خانة نصٍّ قبلها.
  /// خانات النموذج **بالانتساب** (`form.elements`) لا بالاحتواء: airOS ‏4–6 يضع `<form>` داخل `<table>` فيبنيه المتصفّح عنصراً فارغاً
  /// تنتسب له الخانات وليست تحته — فكان اليوزر لا يُوجد وتُكتب كلمة المرور وحدها (٨ ديسمبر، صفحة جهاز المالك). ونموذجٌ يلفّ كلمة
  /// المرور وحدها ⇒ خانة النصّ السابقة في الصفحة ما دامت صغيرة.
  /// القيمة بمُعيِّن المتصفّح نفسه + `input`/`change` كي تراها الواجهات المبنيّة بـReact وأخواتها. الإطارات من الأصل نفسه أيضاً.
  ///
  /// **«كُتب فيها قبلنا» (التلقائيّة، ٢١ ديسمبر):** كلمة مرورٍ موجودة، أو يوزرٌ **كتبه المدير بيده** ([_pageJs])، ⇒ لا تُمسّ.
  /// أمّا يوزرٌ وضعته الصفحة نفسها فيُعبّأ فوقه: صفحة دخول ميكروتك تكتب «admin» (أو آخر يوزر) في خانتها عند التحميل — كانت كلّ
  /// خانةٍ غير فارغة تُعدّ «مكتوبة» فلا يُعبّأ أيّ ميكروتك وحده (المالك: «بعض الاجهزه مجاي تنمنلي تلقائي»؛ جُرّب على صفحة
  /// RouterOS 7 الحقيقيّة بمتصفّحٍ حقيقيّ). متصفّحٌ بلا `WeakSet` (لا يُعرف من كتب) ⇒ كما كان: اليوزر الموجود يبقى.
  static const _fillJs = 'try {$_pageJs$_fillRestJs} catch (e) {\n  return \'error\';\n}\n';

  static const _fillRestJs = r'''
  function shown(e) {
    if (!e || e.disabled || e.readOnly) return false;
    var w = e.ownerDocument.defaultView || window;
    var s = w.getComputedStyle(e);
    if (!s || s.display === 'none' || s.visibility === 'hidden') return false;
    var r = e.getBoundingClientRect();
    return r.width > 0 && r.height > 0;
  }
  var pws = [];
  for (var i = 0; i < docs.length; i++) {
    var l = docs[i].querySelectorAll('input[type=password]');
    for (var j = 0; j < l.length; j++) if (shown(l[j])) pws.push(l[j]);
  }
  if (!pws.length) return 'none';
  if (pws.length > 1) return 'many';
  var pw = pws[0];
  if (String(pw.getAttribute('autocomplete') || '').toLowerCase() === 'new-password') return 'fresh';
  var form = pw.form;
  var scope = form && form.contains(pw) ? form : pw.ownerDocument;
  function scan(list) {
    var b = [], c = 0;
    for (var k = 0; k < list.length; k++) {
      var e = list[k];
      if (String(e.tagName).toUpperCase() !== 'INPUT' || !shown(e)) continue;
      var t = String(e.getAttribute('type') || 'text').toLowerCase();
      if (t === 'text' || t === 'email' || t === 'tel' || t === 'number' || t === 'password' || t === 'search') c++;
      if ((t === 'text' || t === 'email' || t === 'tel') && (e.compareDocumentPosition(pw) & 4)) b.push(e);
    }
    return [b, c];
  }
  var r = scan(form ? form.elements : pw.ownerDocument.querySelectorAll('input'));
  var before = r[0], n = r[1];
  if (n > 3) return 'shape';
  if (!before.length && form) {
    var d = scan(pw.ownerDocument.querySelectorAll('input'));
    if (d[1] <= 3) before = d[0];
  }
  var us = before.length ? before[before.length - 1] : null;
  if (A) {
    var bag = [pw.ownerDocument.title, location.pathname, location.hash, pw.form ? pw.form.getAttribute('action') : '', pw.id, pw.name];
    var bs = scope.querySelectorAll('button,input[type=submit],input[type=button],input[type=image],a,[role=button],[onclick]');
    for (var b = 0; b < bs.length && b < 80; b++) {
      var x = bs[b];
      bag.push(x.textContent || '', x.value || '', x.id || '', x.getAttribute('name') || '', String(x.className || ''),
        x.getAttribute('title') || '', x.getAttribute('alt') || '', x.getAttribute('onclick') || '');
    }
    if (!/log\s*-?\s*in|log\s*-?\s*on|sign\s*-?\s*in|دخول|登录|登入|connexion|anmelden|entrar|giriş/i.test(bag.join(' '))) return 'notlogin';
    if (pw.value) return 'kept';
    if (us && us.value) {
      var T = null;
      try { T = typedOf(us.ownerDocument); } catch (e) {}
      if (!T || T.has(us)) return 'kept';
    }
  }
  function put(e, v) {
    var w = e.ownerDocument.defaultView || window;
    var d = Object.getOwnPropertyDescriptor(w.HTMLInputElement.prototype, 'value');
    if (d && d.set) d.set.call(e, v); else e.value = v;
    e.dispatchEvent(new w.Event('input', { bubbles: true }));
    e.dispatchEvent(new w.Event('change', { bubbles: true }));
  }
  if (us && U) put(us, U);
  put(pw, P);
  return 'filled';
''';

  /// ما أرجعه [fillScript] — أندرويد يُرجع النصّ مقتبساً (JSON) والآيفون والماك بلا اقتباس.
  @visibleForTesting
  static DeviceWebFill fillResultOf(Object? r) {
    var s = (r ?? '').toString().trim();
    if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) s = s.substring(1, s.length - 1);
    return switch (s) {
      'filled' => DeviceWebFill.filled,
      'none' => DeviceWebFill.none,
      'many' => DeviceWebFill.many,
      'fresh' => DeviceWebFill.fresh,
      'shape' => DeviceWebFill.shape,
      'notlogin' => DeviceWebFill.notLogin,
      'kept' => DeviceWebFill.kept,
      'host' => DeviceWebFill.host,
      _ => DeviceWebFill.error,
    };
  }

  /// نوع الجهاز من صفحة دخوله — لجهاز مشتركٍ لم يقرأه التطبيق بعد (بياناته غير مؤكَّدة): airOS (كوكي `AIROS_` أو اسمه في
  /// الصفحة) · ONU هواوي/ZTE (خاناتهما) · ميكروتك · Tenda وTP-Link بلا يوزر (`tprouter`) · TP-Link بيوزر — أو '' لا يُعرف.
  @visibleForTesting
  static const familyScript = r'''(function(){try{
  var t = String(document.title || ''), p = String(location.pathname || ''), c = String(document.cookie || '');
  var h = (document.documentElement ? document.documentElement.innerHTML : '').slice(0, 40000);
  var has = function (id) { return !!document.getElementById(id); };
  var user = false, l = document.querySelectorAll('input');
  for (var i = 0; i < l.length; i++) {
    var ty = String(l[i].getAttribute('type') || 'text').toLowerCase(), r = l[i].getBoundingClientRect();
    if ((ty === 'text' || ty === 'email') && r.width > 0 && r.height > 0) user = true;
  }
  if (has('txt_Username') || has('txt_Password') || has('Frm_Username') || has('Frm_Password') || /HG8|HS85|EchoLife|ZXHN/i.test(t)) return 'ont';
  if (c.indexOf('AIROS_') >= 0 || /\bairos/i.test(t + ' ' + h)) return 'ubnt';
  if (/RouterOS|mikrotik|webfig/i.test(t + ' ' + p)) return 'mikrotik';
  if (/Tenda/i.test(t + ' ' + h)) return 'tprouter';
  if (/TP-?LINK|Pharos|Archer/i.test(t + ' ' + h)) return user ? 'tplink' : 'tprouter';
  return '';
}catch(e){return '';}})()''';

  /// ما أرجعه [familyScript] — بلا اقتباس.
  @visibleForTesting
  static String familyOf(Object? r) {
    var s = (r ?? '').toString().trim();
    if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) s = s.substring(1, s.length - 1);
    return const {'ubnt', 'ont', 'mikrotik', 'tprouter', 'tplink'}.contains(s) ? s : '';
  }

  /// الحاسبة (ماك وويندوز): صفحة الجهاز تُبنى بمقاسها الحقيقيّ على الشاشة ([_NativeScale]) — حيث يصغّر التطبيق واجهته أو
  /// يكبّرها ([DeskUiScaleScope] يعمل بـ[AppPlatform.isDesktop] نفسه). null = حسب المنصّة (للاختبار).
  @visibleForTesting
  static bool? debugUnscaleNative;

  static bool get unscaleNative => debugUnscaleNative ?? (!kIsWeb && AppPlatform.isDesktop);

  /// للاختبار: قرار الطريق بلا شبكة.
  @visibleForTesting
  static Future<bool> Function(Uri url)? debugNeedsPipe;

  /// للاختبار وفحص المتصفّح الحقيقيّ: الوسيط حين يبدأ.
  @visibleForTesting
  static void Function(DeviceWebRelay relay)? debugOnRelay;

  /// صفحة الجهاز عبر «الدرع» (٨ ديسمبر — المالك: «من يدوس الدرع ومن ينقر على الآي بي يفتح الآي بي مالته»، و«ما يحتاج يفتح VPN
  /// بتليفونه»): «وضع VPN» للأجهزة شغّال ([DeviceNet.vpnOn]) والعنوان خاصّ ⇒ عبر ممرّ الخادم ونفق الوكيل، **دائماً** — كقرّاء الأجهزة
  /// (المالك ٧ نوفمبر: «بمجرد نقر الوكيل ع وضع vpn كل الفحصوات تمر من vpn»). كان (٨ ديسمبر) يسأل الشبكة أوّلاً ويعدّ «رفض الاتّصال»
  /// أنّ الجهاز هنا، فشبكة الهاتف التي ترفض عناوين 100.x (المالك ١١ ديسمبر: سفاري «تعذّر الاتصال بالخادم» على 100.66.2.151)
  /// أخرجت الصفحة من الـVPN؛ والعنوان الخاصّ نفسه قد يكون جهازاً آخر على شبكة الهاتف. خارج الوضع ⇒ مباشرةً كما كانت.
  static Future<bool> needsPipe(Uri url) async {
    final f = debugNeedsPipe;
    if (f != null) return f(url);
    return DeviceNet.vpnOn() && DeviceNet.isPrivateV4(url.host);
  }

  /// مضيفان متساويان بلا قوسين ولا حروفٍ كبيرة — «فارغ» (المتصفّح لم يقل) يُعدّ الجهاز نفسه.
  @visibleForTesting
  static bool sameHost(String a, String b) {
    String n(String h) => h.trim().toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
    return n(a).isEmpty || n(a) == n(b);
  }

  @override
  State<DeviceWebScreen> createState() => _DeviceWebScreenState();
}

/// نتيجة محاولة تعبئة الدخول في الصفحة ([DeviceWebScreen.fillScript]).
enum DeviceWebFill {
  /// كُتبت البيانات في الخانتين.
  filled,

  /// لا خانة كلمة مرور ظاهرة (بعد) — صفحةٌ ما زالت تُرسم، أو ليست صفحة دخول.
  none,

  /// أكثر من خانة كلمة مرور (تغيير كلمة المرور) — لا تُمسّ.
  many,

  /// خانة «كلمة مرورٍ جديدة» — لا تُمسّ.
  fresh,

  /// نموذجٌ بخاناتٍ كثيرة — صفحة إعدادات لا دخول.
  shape,

  /// لا علامة «دخول» في الصفحة (التعبئة التلقائيّة وحدها تشترطها).
  notLogin,

  /// في الخانات ما كُتب قبلنا (التلقائيّة وحدها لا تكتب فوقه).
  kept,

  /// الصفحة الآن على عنوانٍ آخر — بيانات الجهاز لا تُعطى لغيره.
  host,

  error,
}

/// لماذا لم تظهر الصفحة.
enum DeviceWebFailure {
  /// لم يردّ الجهاز (مهلة، رفض، لا طريق) — الأغلب: الهاتف ليس على شبكة الجهاز.
  unreachable,

  /// اتّصالٌ آمن مرفوض (شهادةٌ رُفضت أو مصافحةٌ فشلت).
  secure,

  /// توقّفت الصفحة نفسها (عمليّة المتصفّح انتهت).
  stopped,
}

/// اسم المستخدم وكلمة المرور لدخول HTTP.
typedef DeviceWebLogin = ({String user, String password});

/// ما يبلّغ به المتصفّحُ الصفحةَ.
class DeviceWebCallbacks {
  const DeviceWebCallbacks({
    required this.onStarted,
    required this.onUrl,
    required this.onProgress,
    required this.onFinished,
    required this.onFailed,
    required this.onCertificate,
    required this.onLogin,
    required this.onAlert,
    required this.onConfirm,
    required this.onPrompt,
    this.onWindow,
    this.onClose,
    this.onTitle,
  });

  final void Function(String url) onStarted;

  /// تغيّر العنوان بلا تحميل (صفحاتٌ بمسارات # كـWebFig).
  final void Function(String url) onUrl;
  final void Function(int progress) onProgress;
  final void Function(String url) onFinished;
  final void Function(DeviceWebFailure failure) onFailed;

  /// شهادةٌ غير موثّقة ⇒ true: أكمل.
  final Future<bool> Function() onCertificate;

  /// الجهاز يطلب دخول HTTP ⇒ ما كتبه المدير، أو null: إلغاء.
  final Future<DeviceWebLogin?> Function(String host, String? realm) onLogin;
  final Future<void> Function(String message) onAlert;
  final Future<bool> Function(String message) onConfirm;
  final Future<String?> Function(String message, String? defaultText) onPrompt;

  /// الصفحة تفتح نافذة (`window.open`، رابطٌ بهدفٍ جديد) ⇒ true: عُرضت فوقها — [create] يبني متصفّحها المربوط بفاتحها، و[url] ما
  /// طلبته. null أو false ⇒ لا نافذة (النظام يفتح طلبها في الصفحة نفسها).
  final bool Function(DeviceWebEngine Function(DeviceWebCallbacks callbacks) create, String url)? onWindow;

  /// النافذة أغلقت نفسها (`window.close()`).
  final void Function()? onClose;

  /// عنوان الصفحة (`<title>`) — لشريط النافذة.
  final void Function(String title)? onTitle;
}

/// المتصفّح خلف الصفحة — WebView حقيقيّ في التطبيق، وبديلٌ في الاختبار.
abstract class DeviceWebEngine {
  Widget view(BuildContext context);
  Future<void> open(Uri url);
  Future<void> reload();
  Future<bool> canGoBack();
  Future<void> goBack();

  /// يشغّل جافاسكربت في الصفحة الحاليّة ويُرجع نتيجته (تعبئة الدخول).
  Future<Object?> runScript(String js);
}

typedef DeviceWebEngineFactory = DeviceWebEngine Function(DeviceWebCallbacks callbacks);

class _DeviceWebScreenState extends State<DeviceWebScreen> {
  /// المتصفّح — يُنشأ بعد قرار الطريق ([_start]).
  DeviceWebEngine? _engine;

  /// وسيط الدرع ما دامت الصفحة عبر الممرّ ([DeviceWebRelay]) — يُغلق ويُرفع توجيه المتصفّح عند الإغلاق.
  DeviceWebRelay? _relay;

  /// الصفحة عبر الدرع — بالشريط «عبر الدرع»، ولا «افتح بالمتصفح» (المتصفّح الخارجيّ لا يمرّ به).
  bool _viaShield = false;

  /// الدرع شغّال والجهاز ليس هنا، لكنّ النظام لا يدعم توجيه الصفحة (آيفون قبل 17، ماك قبل 14) ⇒ يقال ذلك إن لم تفتح.
  bool _shieldUnsupported = false;

  /// ويندوز: الوسيط الدائم الذي وجّهنا عنوان هذا الجهاز عبره ([WindowsWeb]) — يُعاد مباشراً عند الإغلاق.
  DeviceWebRelay? _winRelay;

  /// المتصفّح الحقيقيّ على ويندوز (لا بديل الاختبار).
  bool get _windows => AppPlatform.isWindows && widget.engineFactory == null && DeviceWebScreen.debugEngineFactory == null;
  int _progress = 0;
  bool _loading = true;
  DeviceWebFailure? _failure;

  /// أكملنا بشهادةٍ غير موثّقة — يظهر بالشريط.
  bool _untrusted = false;

  /// العنوان الحاليّ بالشريط.
  late String _shown = widget.url.toString();
  bool _canGoBack = false;

  /// قرار الشهادة لهذه الصفحة، وسؤالٌ جارٍ (لا ورقتان معاً).
  bool? _certOk;
  Future<bool>? _certAsk;

  /// أرسلنا دخولاً ولم تكتمل صفحةٌ بعده ⇒ طلبٌ ثانٍ = دخولٌ خاطئ.
  bool _loginSent = false;

  /// بيانات الدخول المحفوظة لهذا الجهاز ([DeviceWebScreen.logins]) — تُجلب مرّةً عند الفتح.
  late final Future<List<DeviceWebSaved>> _savedF;
  List<DeviceWebSaved> _saved = const [];

  /// عُبّئ الدخول (تلقائيّاً أو بالمفتاح) ⇒ لا تعبئة تلقائيّة بعدها في هذه الصفحة — دخولٌ رُفض لا يُعاد ملؤه في حلقة.
  bool _autoDone = false;

  /// تنقّلاتٌ منذ الفتح — التعبئة التلقائيّة في أوّلها وحدها (صفحة الدخول أوّل ما يظهر).
  int _navs = 0;
  int _fillGen = 0;

  /// الصفحة الحاليّة عُبّئت ⇒ المفتاح بلون التمييز.
  bool _filledHere = false;

  /// مرّات تشغيل سكربت المراقبة ([DeviceWebScreen.watchScript]) في التحميل الحاليّ — بضع مرّاتٍ والصفحة تُحمَّل (أوّلها قد يسبق
  /// استلام الوثيقة الجديدة).
  int _watchRuns = 0;
  static const _watchMax = 4;

  /// نوع الجهاز كما قالته صفحته (`ont` · `ubnt` · …) — يبقى للشاشة كلّها: الجهاز نفسه وإن تنقّلت داخل واجهته.
  String? _pageFam;

  /// متى تُجرَّب التعبئة التلقائيّة بعد اكتمال الصفحة (ميلّي ثانية) — واجهاتٌ ترسم خانة الدخول بعد التحميل (WebFig، airOS 8).
  static const _autoAt = [0, 500, 1200, 2500, 4500, 7000];
  static const _autoNavs = 8;

  String get _host => widget.url.host.contains(':') ? '[${widget.url.host}]' : widget.url.host;

  @override
  void initState() {
    super.initState();
    _savedF = _loadSaved();
    unawaited(_start());
  }

  /// الطريق أوّلاً ([DeviceWebScreen.needsPipe]) — عبر الدرع: الوسيط ثمّ توجيه المتصفّح إليه **قبل** إنشائه (الآيفون يقرأ الإعداد عند
  /// فتح اتّصالاته) — ثمّ المتصفّح والصفحة.
  Future<void> _start() async {
    var pipe = false;
    try {
      pipe = await DeviceWebScreen.needsPipe(widget.url);
    } catch (_) {
      pipe = false;
    }
    if (_windows) {
      // بيئة WebView2 موجَّهةٌ مرّةً لوسيطٍ دائم — هنا يُقال له وحده هل يمرّ هذا العنوان بالدرع
      final relay = await WindowsWeb.ensure();
      if (pipe && relay != null) {
        relay.pipeHost = widget.url.host;
        _winRelay = relay;
        _viaShield = true;
      } else {
        relay?.pipeHost = null;
        if (pipe) _shieldUnsupported = true;
      }
    } else if (pipe) {
      DeviceWebRelay? relay;
      try {
        relay = await DeviceWebRelay.start(widget.url.host);
        if (await WebProxy.set(relay.port)) {
          _relay = relay;
          _viaShield = true;
          DeviceWebScreen.debugOnRelay?.call(relay);
        } else {
          await relay.close();
          _shieldUnsupported = true;
        }
      } catch (_) {
        await relay?.close();
        _shieldUnsupported = true;
      }
    }
    if (!mounted) {
      await _teardown();
      return;
    }
    final factory = widget.engineFactory ??
        DeviceWebScreen.debugEngineFactory ??
        (AppPlatform.isWindows ? WindowsDeviceWebEngine.new : InAppDeviceWebEngine.new);
    setState(() {
      _engine = factory(DeviceWebCallbacks(
        onStarted: _onStarted,
        onUrl: _onUrl,
        onProgress: _onProgress,
        onFinished: _onFinished,
        onFailed: _onFailed,
        onCertificate: _onCertificate,
        onLogin: _onLogin,
        onAlert: _onAlert,
        onConfirm: _onConfirm,
        onPrompt: _onPrompt,
        onWindow: _onWindow,
      ));
    });
    await _open();
  }

  Future<void> _teardown() async {
    final w = _winRelay;
    _winRelay = null;
    if (w != null && w.pipeHost != null) w.pipeHost = null;
    final e = _engine;
    if (e is WindowsDeviceWebEngine) await e.dispose();
    final r = _relay;
    _relay = null;
    if (r == null) return;
    await WebProxy.clear();
    await r.close();
  }

  @override
  void dispose() {
    unawaited(_teardown());
    super.dispose();
  }

  Future<List<DeviceWebSaved>> _loadSaved() async {
    final src = widget.logins;
    if (src == null) return const [];
    try {
      final l = await src();
      if (mounted && l.isNotEmpty) setState(() => _saved = l);
      return l;
    } catch (_) {
      return const []; // لا صلاحيّة أو تعذّر الخادم ⇒ الصفحة كما كانت بلا تعبئة
    }
  }

  Future<void> _open() async {
    final e = _engine;
    if (e == null) return;
    try {
      await e.open(widget.url);
    } catch (_) {
      _onFailed(DeviceWebFailure.unreachable);
    }
  }

  void _onStarted(String url) {
    if (!mounted) return;
    _fillGen++; // صفحةٌ جديدة ⇒ محاولات السابقة تتوقّف
    _watchRuns = 0;
    setState(() {
      _loading = true;
      _progress = 0;
      _shown = url;
      _filledHere = false;
    });
  }

  void _onUrl(String url) {
    if (!mounted) return;
    final moved = url != _shown;
    if (moved) setState(() => _shown = url);
    unawaited(_syncBack());
    // تنقّلٌ داخل الصفحة بلا تحميل (مسارات # كـWebFig) — صفحة الدخول قد تظهر هكذا
    if (moved && !_loading) _autoFill();
  }

  void _onProgress(int p) {
    if (!mounted) return;
    setState(() => _progress = p.clamp(0, 100));
    // والصفحة تُحمَّل: يبدأ تسجيل ما يكتبه المدير بيده، فالتعبئة التلقائيّة عند اكتمالها لا تمسّه (٢١ ديسمبر)
    if (p >= 30 && _watchRuns < _watchMax && widget.logins != null && !_autoDone) {
      _watchRuns++;
      unawaited(_watch());
    }
  }

  Future<void> _watch() async {
    try {
      await _engine?.runScript(DeviceWebScreen.watchScript(host: widget.url.host));
    } catch (_) {
      // صفحةٌ لم تُستلم بعد أو متصفّحٌ أُغلق ⇒ سكربت التعبئة نفسه يبدأ التسجيل حين يعمل
    }
  }

  void _onFinished(String url) {
    if (!mounted) return;
    _loginSent = false;
    setState(() {
      _loading = false;
      _progress = 100;
      _shown = url;
    });
    unawaited(_syncBack());
    _autoFill();
  }

  /// التعبئة التلقائيّة: أوّل بيانات الدخول المثبّتة لهذا الجهاز ([_fitting]) حين تظهر خانتا الدخول — مرّةً واحدة، في أوّل
  /// تنقّلات الصفحة، ولا تكتب فوق ما في الخانات. صفحةٌ بلا خانة (أو لم تقل نوعها) بعد ⇒ تُعاد المحاولة بضع ثوانٍ.
  void _autoFill() {
    if (_autoDone || widget.logins == null || ++_navs > _autoNavs) return;
    final gen = ++_fillGen;
    unawaited(() async {
      final saved = await _savedF;
      if (saved.isEmpty) return;
      final subscriber = _isSubscriber(saved);
      if (!subscriber && !saved.first.sure) return;
      var waited = 0;
      for (final at in _autoAt) {
        if (at > waited) await Future<void>.delayed(Duration(milliseconds: at - waited));
        waited = at;
        if (!mounted || gen != _fillGen || _autoDone) return;
        if (subscriber && _pageFam == null) {
          final page = await _pageFamily();
          if (!mounted || gen != _fillGen || _autoDone) return;
          if (page.isNotEmpty) setState(() => _pageFam = page);
        }
        final fit = _fittingOf(saved);
        if (fit.isEmpty) {
          if (_pageFam != null) return; // نوعه معروف ولا بيانات مثبّتة له ⇒ لا شيء (لا تُكتب بياناتُ جهازٍ آخر)
          continue; // الصفحة لم تقل نوعها بعد
        }
        final r = await _fill(fit.first, auto: true);
        if (r == DeviceWebFill.filled) {
          _autoDone = true;
          return;
        }
        // ليست صفحة دخول، أو كُتب فيها قبلنا، أو عنوانٌ آخر ⇒ لا إعادة
        if (r != DeviceWebFill.none && r != DeviceWebFill.notLogin && r != DeviceWebFill.error) return;
      }
    }());
  }

  /// نوع الجهاز كما تقوله صفحته ([DeviceWebScreen.familyScript]) — '' لا يُعرف (أو لم تُرسم بعد).
  Future<String> _pageFamily() async {
    try {
      final e = _engine;
      if (e == null) return '';
      return DeviceWebScreen.familyOf(await e.runScript(DeviceWebScreen.familyScript));
    } catch (_) {
      return '';
    }
  }

  /// قائمة جهاز مشترك (بأنواعها)؛ وقائمة جهاز القسم بلا أنواع — بياناته له وحده.
  static bool _isSubscriber(List<DeviceWebSaved> saved) => saved.any((e) => e.family != null);

  /// بيانات الدخول **المثبّتة لهذا الجهاز وحده** — المالك ٨ ديسمبر بعد صورة ONU هواوي عُبّئت ببيانات Ubiquiti: «مفترض هو يجلب
  /// حسب المثبت اله بالاعتمادات وان لم يكن مثبت ميظهر شي». جهاز القسم ⇒ بياناته. جهاز المشترك ⇒ ما يصلح لنوعه ([DeviceWebSaved.fits]):
  /// نوعه من صفحته أوّلاً، وإلّا من ذاكرة الفحص (ما دخل به التطبيق عليه أو نوعه المعروف)؛ ونوعٌ لا يُعرف ⇒ بيانات المشترك وحدها.
  /// فارغة ⇒ لا تعبئة ولا مفتاح.
  List<DeviceWebSaved> _fittingOf(List<DeviceWebSaved> saved) {
    if (!_isSubscriber(saved)) return saved;
    String? fam = _pageFam;
    if (fam == null) {
      for (final e in saved) {
        final f = e.family;
        if (e.sure && f != null && !f.startsWith('own')) {
          fam = f;
          break;
        }
      }
    }
    if (fam == null) return [for (final e in saved) if ((e.family ?? '').startsWith('own')) e];
    final page = fam;
    return [for (final e in saved) if (e.fits(page)) e];
  }

  List<DeviceWebSaved> get _fitting => _fittingOf(_saved);

  Future<DeviceWebFill> _fill(DeviceWebSaved s, {required bool auto}) async {
    Object? r;
    try {
      final e = _engine;
      if (e == null) return DeviceWebFill.error;
      r = await e.runScript(DeviceWebScreen.fillScript(
        host: widget.url.host,
        user: s.user,
        password: s.password,
        auto: auto,
      ));
    } catch (_) {
      return DeviceWebFill.error;
    }
    final f = DeviceWebScreen.fillResultOf(r);
    if (f == DeviceWebFill.filled && mounted && !_filledHere) setState(() => _filledHere = true);
    return f;
  }

  /// مفتاح سطر العنوان: بياناتٌ واحدة ⇒ تُعبّأ الآن؛ أكثر ⇒ قائمةٌ يختار منها. لا يُضغط «دخول».
  Future<void> _fillPressed() async {
    // جهاز المشترك: نوعه من صفحته إن لم يُعرف بعد ⇒ المثبّتة له وحدها
    if (_pageFam == null && _isSubscriber(_saved)) {
      final page = await _pageFamily();
      if (!mounted) return;
      if (page.isNotEmpty) setState(() => _pageFam = page);
    }
    final saved = _fitting;
    if (saved.isEmpty) return;
    final pick = saved.length == 1
        ? saved.first
        : await showAppSheet<DeviceWebSaved>(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            barrierColor: AppColors.scrim,
            builder: (_) => _SavedPickerSheet(host: _host, saved: saved),
          );
    if (pick == null || !mounted) return;
    _autoDone = true; // اختار بنفسه ⇒ لا تلقائيّة بعده
    _fillGen++;
    final r = await _fill(pick, auto: false);
    if (!mounted || r == DeviceWebFill.filled) return;
    final msg = switch (r) {
      DeviceWebFill.host => tl('الصفحة الحاليّة ليست صفحة الجهاز — لا تُعبّأ فيها بياناته'),
      DeviceWebFill.error => tl('تعذّرت التعبئة — أعد المحاولة'),
      _ => tl('لا توجد خانات دخول في هذه الصفحة'),
    };
    unawaited(showSheetSnack(context, msg, isError: true));
  }

  void _onFailed(DeviceWebFailure f) {
    if (!mounted) return;
    setState(() {
      _failure = f;
      _loading = false;
    });
  }

  Future<void> _syncBack() async {
    var b = false;
    try {
      b = await (_engine?.canGoBack() ?? Future.value(false));
    } catch (_) {
      b = false;
    }
    if (mounted && b != _canGoBack) setState(() => _canGoBack = b);
  }

  Future<bool> _onCertificate() {
    final known = _certOk;
    if (known != null) return Future.value(known);
    return _certAsk ??= _decideCertificate();
  }

  Future<bool> _decideCertificate() async {
    var ok = DeviceWebScreen.isLocalHost(widget.url.host);
    if (!ok && mounted) {
      ok = await showConfirmSheet(
            context,
            title: tl('شهادة الصفحة غير موثّقة'),
            message: tl('عنوان {0} ليس من شبكتك المحلّيّة وشهادته غير موثّقة — أكمل فقط إذا كان هذا جهازك.', [iso(_host)]),
            confirmLabel: tl('أكمل'),
            cancelLabel: tl('رجوع'),
            icon: LucideIcons.shieldAlert300,
            tone: AppTone.warning,
          ) ==
          true;
    }
    _certOk = ok;
    _certAsk = null;
    if (ok && mounted && !_untrusted) setState(() => _untrusted = true);
    return ok;
  }

  Future<DeviceWebLogin?> _onLogin(String host, String? realm) async {
    if (!mounted) return null;
    final wrong = _loginSent;
    // بيانات الجهاز لطلب دخولٍ منه وحده — لا لموردٍ من عنوانٍ آخر داخل صفحته
    var saved = const <DeviceWebSaved>[];
    if (DeviceWebScreen.sameHost(host, widget.url.host)) {
      final all = await _savedF.timeout(const Duration(seconds: 3), onTimeout: () => const <DeviceWebSaved>[]);
      if (!mounted) return null;
      saved = _fittingOf(all); // المثبّتة لهذا الجهاز وحده (نوعه من ذاكرة الفحص — طلب الدخول بلا صفحة)
    }
    // دخولٌ رُفض ⇒ لا تُعاد تعبئته (قد يكون هو الخاطئ) — والقائمة باقية للاختيار
    final initial = !wrong && saved.isNotEmpty && (saved.first.sure || _isSubscriber(saved)) ? saved.first : null;
    final login = await showAppSheet<DeviceWebLogin>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (_) => _LoginSheet(
        host: host.isEmpty ? _host : host,
        realm: realm,
        wrong: wrong,
        saved: saved,
        initial: initial,
      ),
    );
    _loginSent = login != null;
    return login;
  }

  Future<void> _onAlert(String message) async {
    if (!mounted) return;
    await _pageMessage(message, ask: false);
  }

  Future<bool> _onConfirm(String message) async {
    if (!mounted) return false;
    return await _pageMessage(message, ask: true) == true;
  }

  Future<bool?> _pageMessage(String message, {required bool ask}) => showAppSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: AppColors.scrim,
        builder: (_) => _PageMessageSheet(host: _host, message: message, ask: ask),
      );

  Future<String?> _onPrompt(String message, String? defaultText) async {
    if (!mounted) return null;
    return showAppSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (_) => _PromptSheet(host: _host, message: message, initial: defaultText ?? ''),
    );
  }

  /// نافذةٌ من صفحة الجهاز (أو من نافذةٍ فوقها) ⇒ فوقها ([_PopupPage]) — صفحةٌ أُغلقت ⇒ لا نافذة.
  bool _onWindow(DeviceWebEngine Function(DeviceWebCallbacks callbacks) create, String url) {
    if (!mounted) return false;
    unawaited(Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _PopupPage(create: create, url: url, page: this),
    )));
    return true;
  }

  /// «تحديث»: الصفحة الحاليّة من جديد — وبعد عطلٍ من أوّلها (الآيفون لا يعيد تحميل صفحةٍ لم تفتح أصلاً).
  Future<void> _refresh() async {
    final failed = _failure != null;
    setState(() {
      _failure = null;
      _loading = true;
      _progress = 0;
    });
    try {
      if (failed) {
        await _engine?.open(widget.url);
      } else {
        await _engine?.reload();
      }
    } catch (_) {
      _onFailed(DeviceWebFailure.unreachable);
    }
  }

  /// المتصفّح الخارجيّ على الصفحة نفسها (جلسة الجهاز لا تنتقل — قد يطلب الدخول ثانيةً).
  void _openOutside() {
    final u = Uri.tryParse(_shown);
    final target = u != null && (u.scheme == 'http' || u.scheme == 'https') && u.host.isNotEmpty ? _shown : widget.ip;
    unawaited(DeviceIpLink.open(context, target));
  }

  Future<void> _back() async {
    try {
      await _engine?.goBack();
    } catch (_) {
      if (mounted) Navigator.of(context).maybePop();
    }
    unawaited(_syncBack());
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final rawTitle = (widget.title ?? '').trim();
    final title = rawTitle.isEmpty ? widget.ip : rawTitle;
    final barH = (MediaQuery.textScalerOf(context).scale(12.5) * 1.4 + 16).clamp(34.0, 48.0);
    return PopScope(
      canPop: !_canGoBack || _failure != null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        backgroundColor: AppColors.pageSurface,
        appBar: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          automaticallyImplyLeading: false,
          titleSpacing: Sp.xs,
          leading: IconButton(
            key: const ValueKey('device-web-close'),
            // يغلق الصفحة ولو كان لها سجلّ (maybePop يمرّ بـPopScope فيرجع داخلها)
            onPressed: () => Navigator.of(context).pop(),
            tooltip: tl('إغلاق'),
            icon: Icon(LucideIcons.x300, color: AppColors.textHi, size: 22),
          ),
          title: _BarTitle(title, ltr: rawTitle.isEmpty),
          actions: [
            IconButton(
              key: const ValueKey('device-web-refresh'),
              onPressed: _refresh,
              tooltip: tl('تحديث'),
              icon: Icon(LucideIcons.rotateCw300, color: AppColors.textHi, size: 20),
            ),
            // عبر الدرع: المتصفّح الخارجيّ لا يمرّ به — لا زرّ يفتح ما لن يصل
            if (!_viaShield)
              IconButton(
                key: const ValueKey('device-web-browser'),
                onPressed: _openOutside,
                tooltip: tl('افتح بالمتصفح'),
                icon: Icon(LucideIcons.externalLink300, color: AppColors.textHi, size: 20),
              ),
            const SizedBox(width: Sp.xs),
          ],
          bottom: PreferredSize(
            preferredSize: Size.fromHeight(barH + 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: barH,
                  child: _AddressBar(
                    url: _shown,
                    untrusted: _untrusted,
                    shield: _viaShield,
                    onCopy: () => copyToClipboard(context, widget.ip.trim(), label: 'IP'),
                    onFill: _fitting.isEmpty ? null : _fillPressed,
                    filled: _filledHere,
                  ),
                ),
                SizedBox(
                  height: 2,
                  child: _loading && _failure == null
                      ? LinearProgressIndicator(
                          key: const ValueKey('device-web-progress'),
                          value: _progress <= 0 || _progress >= 100 ? null : _progress / 100,
                          minHeight: 2,
                          color: AppColors.brandAccent,
                          backgroundColor: Colors.transparent,
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
        body: Stack(
          children: [
            Positioned.fill(
              child: _engine == null
                  ? const Center(child: CircularProgressIndicator(key: ValueKey('device-web-preparing')))
                  : _NativeScale(child: _engine!.view(context)),
            ),
            if (_failure != null)
              Positioned.fill(
                child: _Failed(
                  failure: _failure!,
                  host: _host,
                  onRetry: _refresh,
                  onBrowser: _viaShield ? null : _openOutside,
                  viaShield: _viaShield,
                  shieldUnsupported: _shieldUnsupported,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// نافذةٌ فتحتها صفحة الجهاز (١١ ديسمبر — «Select…» لمسح المحطّات في airOS وأخواتها): متصفّحها مربوطٌ بفاتحها
/// ([DeviceWebCallbacks.onWindow]) فيصل اختيارها للصفحة تحتها. شريطٌ باسمها وعنوانها وتحميلها، و«✕» يغلقها كما يغلقها
/// `window.close()` منها. الشهادة والدخول والرسائل ونوافذها هي بقرارات صفحة الجهاز نفسها ([page]).
class _PopupPage extends StatefulWidget {
  const _PopupPage({required this.create, required this.url, required this.page});

  final DeviceWebEngine Function(DeviceWebCallbacks callbacks) create;

  /// ما طلبته الصفحة — يظهر بالشريط حتى يبدأ التحميل.
  final String url;

  final _DeviceWebScreenState page;

  @override
  State<_PopupPage> createState() => _PopupPageState();
}

class _PopupPageState extends State<_PopupPage> {
  late final DeviceWebEngine _engine = widget.create(DeviceWebCallbacks(
    onStarted: (u) => _set(() {
      _loading = true;
      _progress = 0;
      if (u.isNotEmpty) _shown = u;
    }),
    onUrl: (u) => _set(() => _shown = u),
    onProgress: (p) => _set(() => _progress = p.clamp(0, 100)),
    onFinished: (u) => _set(() {
      _loading = false;
      _progress = 100;
      if (u.isNotEmpty) _shown = u;
    }),
    onFailed: (f) => _set(() {
      _failure = f;
      _loading = false;
    }),
    onCertificate: widget.page._onCertificate,
    onLogin: widget.page._onLogin,
    onAlert: widget.page._onAlert,
    onConfirm: widget.page._onConfirm,
    onPrompt: widget.page._onPrompt,
    onWindow: widget.page._onWindow,
    onClose: _close,
    onTitle: (t) => _set(() => _title = t),
  ));

  late String _shown = widget.url;
  String _title = '';
  bool _loading = true;
  int _progress = 0;
  DeviceWebFailure? _failure;
  bool _closed = false;

  void _set(VoidCallback f) {
    if (mounted) setState(f);
  }

  /// يغلق هذه النافذة وحدها — ولو فوقها ورقة (لا تُغلق الورقة بدلها).
  void _close() {
    if (_closed || !mounted) return;
    final r = ModalRoute.of(context);
    if (r == null || !r.isActive) return;
    _closed = true;
    final nav = Navigator.of(context);
    if (r.isCurrent) {
      nav.pop();
    } else {
      nav.removeRoute(r);
    }
  }

  Future<void> _refresh() async {
    final failed = _failure != null;
    _set(() {
      _failure = null;
      _loading = true;
      _progress = 0;
    });
    try {
      final u = Uri.tryParse(_shown);
      if (failed && u != null && u.hasScheme) {
        await _engine.open(u);
      } else {
        await _engine.reload();
      }
    } catch (_) {
      _set(() {
        _failure = DeviceWebFailure.unreachable;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final page = widget.page;
    final title = _title.isEmpty ? tl('نافذة من الجهاز') : _title;
    final barH = (MediaQuery.textScalerOf(context).scale(12.5) * 1.4 + 16).clamp(34.0, 48.0);
    return Scaffold(
      key: const ValueKey('device-web-popup'),
      backgroundColor: AppColors.pageSurface,
      appBar: AppBar(
        backgroundColor: AppColors.appBar,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        titleSpacing: Sp.xs,
        leading: IconButton(
          key: const ValueKey('device-web-popup-close'),
          onPressed: _close,
          tooltip: tl('إغلاق النافذة'),
          icon: Icon(LucideIcons.x300, color: AppColors.textHi, size: 22),
        ),
        title: _BarTitle(title, ltr: DeviceWebScreen.directionOf(title) == TextDirection.ltr),
        actions: [
          IconButton(
            key: const ValueKey('device-web-popup-refresh'),
            onPressed: _refresh,
            tooltip: tl('تحديث'),
            icon: Icon(LucideIcons.rotateCw300, color: AppColors.textHi, size: 20),
          ),
          const SizedBox(width: Sp.xs),
        ],
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(barH + 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: barH,
                child: _AddressBar(
                  url: _shown,
                  untrusted: page._untrusted,
                  shield: page._viaShield,
                  onCopy: () => copyToClipboard(context, page.widget.ip.trim(), label: 'IP'),
                ),
              ),
              SizedBox(
                height: 2,
                child: _loading && _failure == null
                    ? LinearProgressIndicator(
                        key: const ValueKey('device-web-popup-progress'),
                        value: _progress <= 0 || _progress >= 100 ? null : _progress / 100,
                        minHeight: 2,
                        color: AppColors.brandAccent,
                        backgroundColor: Colors.transparent,
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
      body: Stack(
        children: [
          Positioned.fill(child: _NativeScale(child: _engine.view(context))),
          if (_failure != null)
            Positioned.fill(
              child: _Failed(
                failure: _failure!,
                host: page._host,
                onRetry: _refresh,
                onBrowser: null,
                viaShield: page._viaShield,
              ),
            ),
        ],
      ),
    );
  }
}

/// صفحة الجهاز على الحاسبة بلا تحويلٍ صافٍ من حجم الواجهة ([DeskUiScale]):
/// - ماك: الصفحة (WKWebView) نافذةٌ أصليّة لا تعرف حجم الواجهة — تُرسم مصغَّرةً معها، لكنّ النقر يصلها بإحداثيّاتٍ غير مصغّرة
///   فيقع بعيداً عن الزرّ والخانة بقدر التصغير (المالك ٨ ديسمبر: «ميتقبل نقر زر او شي»؛ قيس بنقرٍ حقيقيّ: عند ٩٠٪ تقع النقرة
///   أبعد بعُشر المسافة، وعند ١٠٠٪ في مكانها).
/// - ويندوز (المالك ١٩ ديسمبر: «في وضع الحاسوب عند فتح ايبي مشترك او جهاز الدقة تكون جدا رديئة»): الصفحة (WebView2) صورةٌ
///   يرسمها المتصفّح بمقاس منظرها × كثافة الشاشة، ومقاس المنظر بوحدات الواجهة المصغَّرة — فالصورة أكبر من مكانها على الشاشة
///   (عند ٨٠٪ بالرُّبع) ثمّ يصغّرها التحويل بلا تنعيم (أقرب نقطة، [Texture] بـFilterQuality.none) فتسقط صفوفٌ وأعمدةٌ من كلّ
///   حرف. والتصغير تلقائيٌّ على أغلب المحمولة (1280×720 ⇐ ٨٠٪، 1366×768 ⇐ ٨٥٪، 1536×864 ⇐ ٩٥٪)، والتكبير (Ctrl و+) يكبّر
///   الصورة بالطريقة نفسها.
/// فتُبنى بمقاسها على الشاشة (مقاسها × الحجم) ثمّ تُكبَّر بعكسه: نقطة الصورة نقطة الشاشة، والنقر في مكانه، وتظهر بحجمها
/// الطبيعيّ كما في المتصفّح. أندرويد والآيفون بلا [DeskUiScale] كما كانا.
class _NativeScale extends StatelessWidget {
  const _NativeScale({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!DeviceWebScreen.unscaleNative) return child;
    return ValueListenableBuilder<double?>(
      valueListenable: DeskUiScale.choice,
      builder: (context, _, __) => LayoutBuilder(builder: (context, c) {
        if (!c.hasBoundedWidth || !c.hasBoundedHeight) return child;
        final s = DeskUiScale.current;
        // ١٠٠٪ (أو حجمٌ غير صالح) ⇒ تحويلٌ بواحد **بالشكل نفسه**: تغيير الحجم والصفحة مفتوحة (Ctrl/⌘ و+ أو −، أو نقل النافذة
        // لشاشةٍ أخرى) لا ينقل المنظر إلى موضعٍ آخر من الشجرة — نقله يُنشئ منظراً أصليّاً جديداً بلا صفحة على الماك (قيس على
        // الماك ١٩ ديسمبر: الصفحة مفتوحة بـ٨٥٪ ثمّ ١٠٠٪ ⇒ سوداء، وبين ٨٠ و١٢٥٪ دون المرور بـ١٠٠ ⇒ تبقى). بواحدٍ لا طبقة تحويل.
        final k = (s - 1).abs() < 0.001 || s <= 0 ? 1.0 : s;
        // من البداية (يمين العربيّة): المنظر يملأ مكانه تماماً فالربط بين نقطةٍ فيه ونقطةٍ على الشاشة واحدٌ أيّاً كانت الزاوية
        return OverflowBox(
          alignment: AlignmentDirectional.topStart,
          minWidth: c.maxWidth * k,
          maxWidth: c.maxWidth * k,
          minHeight: c.maxHeight * k,
          maxHeight: c.maxHeight * k,
          child: Transform.scale(
            key: const ValueKey('device-web-native-scale'),
            scale: 1 / k,
            alignment: AlignmentDirectional.topStart,
            child: child,
          ),
        );
      }),
    );
  }
}

/// اسم الجهاز بلا «…»: بحجمه إن وسعه سطره، وإلّا أصغر قليلاً، وإلّا على سطرين أصغر — و«…» لاسمٍ لا يسعه شيء من ذلك.
class _BarTitle extends StatelessWidget {
  const _BarTitle(this.text, {required this.ltr});

  final String text;

  /// العنوان نفسه (لا اسم) ⇒ من اليسار لليمين.
  final bool ltr;

  static const _tries = <(double, int)>[(1.0, 1), (0.92, 1), (0.84, 1), (0.84, 2), (0.76, 2), (0.68, 2)];

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final style = AppType.title(color: AppColors.textHi).copyWith(fontSize: 16);
    final ambient = MediaQuery.textScalerOf(context).scale(16) / 16;
    final dir = ltr ? TextDirection.ltr : Directionality.of(context);
    return LayoutBuilder(builder: (context, c) {
      final maxH = c.maxHeight.isFinite ? c.maxHeight : kToolbarHeight;
      var pick = _tries.last;
      for (final t in _tries) {
        final tp = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: dir,
          textScaler: TextScaler.linear(ambient * t.$1),
          maxLines: t.$2,
        )..layout(maxWidth: c.maxWidth);
        final ok = !tp.didExceedMaxLines && tp.height <= maxH;
        tp.dispose();
        if (ok) {
          pick = t;
          break;
        }
      }
      return Text(
        text,
        key: const ValueKey('device-web-title'),
        maxLines: pick.$2,
        overflow: TextOverflow.ellipsis,
        textDirection: dir,
        textScaler: TextScaler.linear(ambient * pick.$1),
        style: style,
      );
    });
  }
}

/// سطر العنوان تحت الشريط: أيقونة الحال (عاديّ · مشفّر · «شهادة غير موثّقة»)، ثمّ العنوان — المضيف أوّلاً كاملاً والمسار
/// باهتاً بعده (يُختصر آخره وحده؛ والمضيف الذي لا يسعه السطر وحده يصغر قليلاً ولا يُقصّ) — ثمّ مفتاح «تعبئة الدخول» (لجهازٍ
/// له بياناتٌ محفوظة؛ بلون التمييز بعد التعبئة، كمفتاح كلمات المرور في المتصفّحات) ونسخ عنوان الجهاز.
class _AddressBar extends StatelessWidget {
  const _AddressBar({
    required this.url,
    required this.untrusted,
    required this.onCopy,
    this.onFill,
    this.filled = false,
    this.shield = false,
  });

  final String url;
  final bool untrusted;

  /// الصفحة عبر الدرع (ممرّ الخادم ونفق الوكيل).
  final bool shield;
  final VoidCallback onCopy;
  final VoidCallback? onFill;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final u = Uri.tryParse(url);
    final rawHost = u?.host ?? '';
    final host = rawHost.isEmpty
        ? url
        : '${rawHost.contains(':') ? '[$rawHost]' : rawHost}${u!.hasPort ? ':${u.port}' : ''}';
    var rest = '';
    if (u != null && rawHost.isNotEmpty) {
      rest = u.path == '/' ? '' : u.path;
      if (u.hasQuery) rest += '?${u.query}';
      if (u.hasFragment) rest += '#${u.fragment}';
    }
    final https = u?.scheme == 'https';
    final (IconData icon, Color tint) = untrusted
        ? (LucideIcons.triangleAlert300, AppColors.warning)
        : https
            ? (LucideIcons.lock300, AppColors.textMid)
            : (LucideIcons.globe300, AppColors.textLow);
    return Container(
      decoration: BoxDecoration(
        color: AppColors.appBar,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      padding: const EdgeInsetsDirectional.only(start: Sp.lg, end: Sp.xs),
      child: Row(
        children: [
          Icon(icon, size: 13, color: tint),
          const SizedBox(width: Sp.xs),
          if (shield) ...[
            Icon(LucideIcons.shieldCheck300, size: 13, color: AppColors.brandAccent),
            const SizedBox(width: 2),
            Text(
              tl('عبر VPN'),
              key: const ValueKey('device-web-shield'),
              maxLines: 1,
              style: AppType.micro(color: AppColors.brandAccent),
            ),
            const SizedBox(width: Sp.sm),
          ],
          if (untrusted) ...[
            Text(
              tl('شهادة غير موثّقة'),
              key: const ValueKey('device-web-untrusted'),
              maxLines: 1,
              style: AppType.micro(color: AppColors.warning),
            ),
            const SizedBox(width: Sp.sm),
          ],
          Expanded(
            child: LayoutBuilder(builder: (context, c) {
              final hostStyle = AppType.bodyStrong(color: AppColors.textBody);
              final hostText = Text(
                host,
                key: const ValueKey('device-web-host'),
                maxLines: 1,
                softWrap: false,
                textDirection: TextDirection.ltr,
                style: hostStyle,
              );
              final tp = TextPainter(
                text: TextSpan(text: host, style: hostStyle),
                textDirection: TextDirection.ltr,
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: 1,
              )..layout();
              final hostW = tp.width;
              tp.dispose();
              final Widget line = hostW > c.maxWidth
                  // المضيف وحده لا يسعه السطر (٣٢٠ × ١٢٠٪ بجانب «شهادة غير موثّقة» ومنفذ) ⇒ يصغر قليلاً، ولا رقم يُقصّ
                  ? FittedBox(fit: BoxFit.scaleDown, child: hostText)
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      textDirection: TextDirection.ltr,
                      children: [
                        hostText,
                        if (rest.isNotEmpty)
                          Flexible(
                            child: Text(
                              rest,
                              key: const ValueKey('device-web-path'),
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              textDirection: TextDirection.ltr,
                              style: AppType.body(color: AppColors.textLow),
                            ),
                          ),
                      ],
                    );
              return Align(alignment: AlignmentDirectional.centerStart, child: line);
            }),
          ),
          if (onFill != null)
            IconButton(
              key: const ValueKey('device-web-fill'),
              onPressed: onFill,
              tooltip: tl('تعبئة الدخول'),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 32),
              padding: EdgeInsets.zero,
              icon: Icon(LucideIcons.keyRound300, size: 15, color: filled ? AppColors.brandAccent : AppColors.textMid),
            ),
          IconButton(
            key: const ValueKey('device-web-copy'),
            onPressed: onCopy,
            tooltip: tl('نسخ العنوان'),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 32),
            padding: EdgeInsets.zero,
            icon: Icon(LucideIcons.copy300, size: 15, color: AppColors.textMid),
          ),
        ],
      ),
    );
  }
}

/// الصفحة لم تظهر: السبب بكلامٍ واضح، و«إعادة المحاولة»، و«افتح بالمتصفح».
class _Failed extends StatelessWidget {
  const _Failed({
    required this.failure,
    required this.host,
    required this.onRetry,
    required this.onBrowser,
    this.viaShield = false,
    this.shieldUnsupported = false,
  });

  final DeviceWebFailure failure;
  final String host;
  final VoidCallback onRetry;

  /// null ⇒ لا «افتح بالمتصفح» (الصفحة عبر الدرع).
  final VoidCallback? onBrowser;

  /// الصفحة عبر الدرع ⇒ «الجهاز ما ردّ» يقول النفق لا الشبكة.
  final bool viaShield;

  /// الدرع شغّال لكنّ النظام لا يوجّه الصفحة (آيفون قبل 17، ماك قبل 14).
  final bool shieldUnsupported;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final (IconData icon, String title, String body) = switch (failure) {
      DeviceWebFailure.unreachable when viaShield => (
          LucideIcons.shieldAlert300,
          tl('الجهاز ما ردّ عبر VPN'),
          tl('تعذّر فتح صفحة {0} عبر «وضع VPN». تأكّد أنّ VPN حسابك متّصل وأنّ الجهاز يعمل، ثمّ أعد المحاولة.', [iso(host)]),
        ),
      DeviceWebFailure.unreachable when shieldUnsupported => (
          LucideIcons.wifiOff300,
          tl('الجهاز ما ردّ'),
          tl('«وضع VPN» لا يشمل صفحة الجهاز على هذا الإصدار من النظام — افتح صفحة {0} وأنت على شبكة الجهاز نفسها.', [iso(host)]),
        ),
      DeviceWebFailure.unreachable => (
          LucideIcons.wifiOff300,
          tl('الجهاز ما ردّ'),
          tl('تعذّر فتح صفحة {0}. تأكّد أنّك متّصل بشبكة الجهاز نفسها، ثمّ أعد المحاولة.', [iso(host)]),
        ),
      DeviceWebFailure.secure => (
          LucideIcons.shieldAlert300,
          tl('تعذّر الاتّصال الآمن بالجهاز'),
          tl('رُفض الاتّصال الآمن بصفحة {0}. جرّبها بالمتصفح.', [iso(host)]),
        ),
      DeviceWebFailure.stopped => (
          LucideIcons.triangleAlert300,
          tl('توقّفت الصفحة'),
          tl('أعد المحاولة، أو افتحها بالمتصفح.'),
        ),
    };
    return ColoredBox(
      key: ValueKey('device-web-failed-${failure.name}'),
      color: AppColors.bgSolid,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Sp.xxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 36, color: AppColors.textLow),
              const SizedBox(height: Sp.md),
              Text(title, textAlign: TextAlign.center, style: AppType.cardTitleBold(color: AppColors.textHi)),
              const SizedBox(height: Sp.xs),
              Text(body, textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid)),
              const SizedBox(height: Sp.lg),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: Sp.sm,
                runSpacing: Sp.sm,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('device-web-retry'),
                    onPressed: onRetry,
                    icon: const Icon(LucideIcons.rotateCw300, size: 16),
                    label: Text(tl('إعادة المحاولة')),
                  ),
                  if (onBrowser != null)
                    OutlinedButton.icon(
                      key: const ValueKey('device-web-failed-browser'),
                      onPressed: onBrowser,
                      icon: const Icon(LucideIcons.externalLink300, size: 16),
                      label: Text(tl('افتح بالمتصفح')),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// الجهاز يطلب الدخول (HTTP): اسم المستخدم وكلمة المرور — معبّأان من بيانات الجهاز المحفوظة ([initial]) أو يختارهما المدير
/// منها ([saved]) أو يكتبهما. يذهبان للجهاز وحده، وما يكتبه لا يُحفظ، وكلمة المرور المحفوظة لا تظهر (لا زرّ إظهار حتى يكتب غيرها).
class _LoginSheet extends StatefulWidget {
  const _LoginSheet({
    required this.host,
    required this.realm,
    required this.wrong,
    this.saved = const [],
    this.initial,
  });

  final String host;
  final String? realm;

  /// الدخول السابق لم يُقبل.
  final bool wrong;

  /// بيانات الدخول المحفوظة للاختيار منها.
  final List<DeviceWebSaved> saved;

  /// تُعبّأ بها الورقة من أوّلها.
  final DeviceWebSaved? initial;

  @override
  State<_LoginSheet> createState() => _LoginSheetState();
}

class _LoginSheetState extends State<_LoginSheet> {
  late final _user = TextEditingController(text: widget.initial?.user ?? '');
  late final _pass = TextEditingController(text: widget.initial?.password ?? '');
  bool _hide = true;

  /// ما في الخانتين من المحفوظ (لا ممّا كتبه) — كلمة المرور لا تُظهر.
  late DeviceWebSaved? _from = widget.initial;

  @override
  void initState() {
    super.initState();
    _pass.addListener(() {
      final f = _from;
      if (f != null && _pass.text != f.password) setState(() => _from = null);
    });
  }

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _use(DeviceWebSaved s) {
    setState(() {
      _from = s;
      _hide = true;
    });
    _user.text = s.user;
    _pass.text = s.password;
  }

  void _submit() => Navigator.of(context).pop<DeviceWebLogin>((user: _user.text, password: _pass.text));

  InputDecoration get _plain => const InputDecoration(
        isDense: true,
        border: InputBorder.none,
        contentPadding: EdgeInsets.zero,
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final realm = (widget.realm ?? '').trim();
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.keyRound300,
        title: tl('الجهاز يطلب الدخول'),
        subtitle: realm.isEmpty ? widget.host : '${widget.host} · $realm',
        subtitleLtr: true,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: tl('دخول'),
        icon: LucideIcons.logIn300,
        onPressed: _submit,
        leading: SheetSecondaryButton(label: tl('إلغاء'), onTap: () => Navigator.of(context).pop()),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.wrong) ...[
            Text(
              tl('اسم المستخدم أو كلمة المرور غير صحيحة — جرّب مرّةً ثانية'),
              key: const ValueKey('device-web-login-wrong'),
              style: AppType.body(color: AppColors.error),
            ),
            const SizedBox(height: Sp.md),
          ],
          if (widget.saved.length > 1 || (widget.saved.isNotEmpty && widget.initial == null)) ...[
            Text(tl('من بيانات الدخول المحفوظة'), style: AppType.label()),
            const SizedBox(height: Sp.xs),
            Wrap(
              spacing: Sp.xs,
              runSpacing: Sp.xs,
              children: [
                for (var i = 0; i < widget.saved.length; i++)
                  SheetQuickChip(
                    key: ValueKey('device-web-login-saved-$i'),
                    label: iso(widget.saved[i].label),
                    icon: LucideIcons.keyRound300,
                    selected: identical(_from, widget.saved[i]),
                    onTap: () => _use(widget.saved[i]),
                  ),
              ],
            ),
            const SizedBox(height: Sp.md),
          ],
          Text(tl('اسم المستخدم'), style: AppType.label()),
          const SizedBox(height: Sp.xs),
          SheetBox(
            icon: LucideIcons.user300,
            child: TextField(
              key: const ValueKey('device-web-login-user'),
              controller: _user,
              autofocus: widget.initial == null,
              autocorrect: false,
              enableSuggestions: false,
              textDirection: TextDirection.ltr,
              textInputAction: TextInputAction.next,
              style: AppType.input(),
              decoration: _plain,
            ),
          ),
          const SizedBox(height: Sp.md),
          Text(tl('كلمة المرور'), style: AppType.label()),
          const SizedBox(height: Sp.xs),
          SheetBox(
            icon: LucideIcons.lock300,
            padding: const EdgeInsetsDirectional.only(start: 15, end: Sp.xs, top: 4, bottom: 4).resolve(Directionality.of(context)),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('device-web-login-pass'),
                    controller: _pass,
                    obscureText: _hide,
                    autocorrect: false,
                    enableSuggestions: false,
                    textDirection: TextDirection.ltr,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    style: AppType.input(),
                    decoration: _plain,
                  ),
                ),
                if (_from == null)
                  IconButton(
                    key: const ValueKey('device-web-login-eye'),
                    onPressed: () => setState(() => _hide = !_hide),
                    tooltip: _hide ? tl('إظهار') : tl('إخفاء'),
                    visualDensity: VisualDensity.compact,
                    icon: Icon(_hide ? LucideIcons.eye300 : LucideIcons.eyeOff300, size: 18, color: AppColors.textMid),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Sp.sm),
          Text(
            _from != null
                ? tl('عُبّئت من «{0}» — تُرسل للجهاز وحده.', [iso(_from!.label)])
                : tl('تُرسل للجهاز وحده ولا تُحفظ في التطبيق.'),
            key: const ValueKey('device-web-login-note'),
            style: AppType.muted(),
          ),
        ],
      ),
    );
  }
}

/// «تعبئة الدخول» حين تُحفظ أكثر من بيانات: مصدر كلّ واحدةٍ واسم مستخدمها (لا كلمة مرورها)، و«مجرَّبة» لما دخل به التطبيق على
/// هذا الجهاز. الاختيار يكتبها في خانتَي الدخول بالصفحة — والمدير يضغط «دخول» فيها بنفسه.
class _SavedPickerSheet extends StatelessWidget {
  const _SavedPickerSheet({required this.host, required this.saved});

  final String host;
  final List<DeviceWebSaved> saved;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.keyRound300,
        title: tl('تعبئة الدخول'),
        subtitle: host,
        subtitleLtr: true,
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < saved.length; i++) ...[
            if (i > 0) const SizedBox(height: Sp.sm),
            _SavedRow(key: ValueKey('device-web-saved-$i'), saved: saved[i], onTap: () => Navigator.of(context).pop(saved[i])),
          ],
          const SizedBox(height: Sp.md),
          Text(tl('تُكتب في خانتَي الدخول بالصفحة، واضغط «دخول» فيها بنفسك.'), style: AppType.muted()),
        ],
      ),
    );
  }
}

class _SavedRow extends StatelessWidget {
  const _SavedRow({super.key, required this.saved, required this.onTap});

  final DeviceWebSaved saved;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final user = saved.user.trim();
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(R.lg),
        side: BorderSide(color: AppColors.border),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(R.lg),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
          child: Row(
            children: [
              Icon(LucideIcons.keyRound300, size: 18, color: AppColors.textMid),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(iso(saved.label), style: AppType.bodyStrong(color: AppColors.textHi)),
                    const SizedBox(height: 2),
                    user.isEmpty
                        ? Text(tl('كلمة مرور فقط'), style: AppType.muted())
                        : Text(
                            user,
                            textDirection: TextDirection.ltr,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.body(color: AppColors.textMid),
                          ),
                  ],
                ),
              ),
              if (saved.proven) ...[
                const SizedBox(width: Sp.sm),
                ToneChip(label: tl('مجرَّبة'), tone: AppTone.success, icon: LucideIcons.check300, dense: true),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// رسالة الصفحة (alert) أو سؤالها (confirm) — نصّها بلغة الجهاز واتّجاهها منه.
class _PageMessageSheet extends StatelessWidget {
  const _PageMessageSheet({required this.host, required this.message, required this.ask});

  final String host;
  final String message;

  /// confirm ⇒ «موافق» و«إلغاء»؛ alert ⇒ «حسناً».
  final bool ask;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: ask ? LucideIcons.circleHelp300 : LucideIcons.messageSquare300,
        title: ask ? tl('الجهاز يسأل') : tl('رسالة من الجهاز'),
        subtitle: host,
        subtitleLtr: true,
        onClose: () => Navigator.of(context).pop(false),
      ),
      footer: SheetFooterBar(
        label: ask ? tl('موافق') : tl('حسناً'),
        icon: Icons.check_rounded,
        onPressed: () => Navigator.of(context).pop(true),
        leading: ask ? SheetSecondaryButton(label: tl('إلغاء'), onTap: () => Navigator.of(context).pop(false)) : null,
      ),
      body: Text(
        message,
        key: const ValueKey('device-web-message'),
        textDirection: DeviceWebScreen.directionOf(message, fallback: Directionality.of(context)),
        style: AppType.rowValue(color: AppColors.textBody).copyWith(height: 1.6),
      ),
    );
  }
}

/// الصفحة تطلب نصّاً (prompt).
class _PromptSheet extends StatefulWidget {
  const _PromptSheet({required this.host, required this.message, required this.initial});

  final String host;
  final String message;
  final String initial;

  @override
  State<_PromptSheet> createState() => _PromptSheetState();
}

class _PromptSheetState extends State<_PromptSheet> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final dir = DeviceWebScreen.directionOf(widget.message, fallback: Directionality.of(context));
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.textCursorInput300,
        title: tl('الجهاز يسأل'),
        subtitle: widget.host,
        subtitleLtr: true,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: tl('موافق'),
        icon: Icons.check_rounded,
        onPressed: () => Navigator.of(context).pop(_text.text),
        leading: SheetSecondaryButton(label: tl('إلغاء'), onTap: () => Navigator.of(context).pop()),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.message.trim().isNotEmpty) ...[
            Text(
              widget.message,
              textDirection: dir,
              style: AppType.rowValue(color: AppColors.textBody).copyWith(height: 1.6),
            ),
            const SizedBox(height: Sp.md),
          ],
          SheetBox(
            child: TextField(
              key: const ValueKey('device-web-prompt'),
              controller: _text,
              autofocus: true,
              textDirection: dir,
              style: AppType.input(),
              decoration: const InputDecoration(isDense: true, border: InputBorder.none, contentPadding: EdgeInsets.zero),
            ),
          ),
        ],
      ),
    );
  }
}
