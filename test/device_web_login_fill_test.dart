import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_config_api.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/core/platform/desk_ui_scale.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_logins.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_ip_link.dart';
import 'package:rad_mysvcs/theme/colors.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «تعبئة الدخول من الاعتمادات المحفوظة» (٨ ديسمبر — المالك: «اي سوي تعبئة الدخول من الاعتمادات المحفوظة»): صفحة الجهاز داخل
/// التطبيق تكتب بيانات الجهاز المحفوظة في خانتَي الدخول — ولا تضغط «دخول» — ومفتاحٌ بسطر العنوان يعبّئها أو يختار غيرها، وورقة
/// دخول HTTP تُعبّأ منها. المتصفّح هنا بديلٌ يسجّل السكربتات ويجيب بما يُطلب؛ والسكربت نفسه جُرّب على متصفّحٍ حقيقيّ (أندرويد،
/// آيفون، ماك) بعدّة `~/release_work/devweb_206/probe/`. القيم كلّها وهميّة.
class _Engine implements DeviceWebEngine {
  _Engine(this.cb, this.answer, this.family);

  final DeviceWebCallbacks cb;
  final Object? Function(int n) answer;

  /// نوع الجهاز الذي «تقوله» الصفحة ([DeviceWebScreen.familyScript]).
  final String Function() family;
  final scripts = <String>[];

  /// سكربتات المراقبة ([DeviceWebScreen.watchScript]) — تُسجَّل وحدها: ليست تعبئة.
  final watches = <String>[];
  var familyAsks = 0;

  @override
  Widget view(BuildContext context) => const SizedBox.expand(key: ValueKey('fake-web'));

  @override
  Future<void> open(Uri url) async {}

  @override
  Future<void> reload() async {}

  @override
  Future<bool> canGoBack() async => false;

  @override
  Future<void> goBack() async {}

  @override
  Future<Object?> runScript(String js) async {
    if (js == DeviceWebScreen.familyScript) {
      familyAsks++;
      return family();
    }
    if (js.startsWith('(function(H){try{')) {
      watches.add(js);
      return 'ok';
    }
    scripts.add(js);
    return answer(scripts.length);
  }
}

/// معطيات السكربت: [المضيف، اليوزر، كلمة المرور، تلقائيّة؟].
List<Object?> _args(String js) {
  final at = js.lastIndexOf('})(');
  expect(at > 0 && js.endsWith(')'), isTrue, reason: 'شكل السكربت');
  return jsonDecode('[${js.substring(at + 3, js.length - 1)}]') as List<Object?>;
}

const _sure = DeviceWebSaved(user: 'admin', password: 'Pa"ss\\1', label: 'بيانات الجهاز', sure: true);
const _proven = DeviceWebSaved(user: 'ubnt-op', password: 'u-pass', label: 'Ubiquiti (UBNT)', sure: true, proven: true);
const _other = DeviceWebSaved(user: 'telecomadmin2', password: 'ont-pass', label: 'ONT — Huawei / ZTE');
const _passOnly = DeviceWebSaved(user: '', password: 'router-pass', label: 'راوتر — كلمة مرور فقط');

const _narrow = VisualDevice('_320', Size(320, 760), 3);
const _narrowDark = VisualDevice('_320_dark', Size(320, 760), 3, dark: true);

Future<void> _shot(WidgetTester t, String name) async {
  final out = Platform.environment['VISUAL_OUT'] ?? '';
  if (out.isEmpty) return;
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('$out/devfill_$name.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
}

void main() {
  setUpAll(visualSetUpAll);

  _Engine? engine;
  Object? Function(int n) answer = (_) => 'filled';
  var pageFamily = '';

  setUp(() {
    engine = null;
    answer = (_) => 'filled';
    pageFamily = '';
    DeviceIpLink.launcher = (u) async => true;
    DeviceWebScreen.debugSupported = true;
    DeviceWebScreen.debugEngineFactory = (cb) => engine = _Engine(cb, (n) => answer(n), () => pageFamily);
  });

  tearDown(() async {
    DeviceWebScreen.debugSupported = null;
    DeviceWebScreen.debugEngineFactory = null;
    DeviceWebScreen.debugUnscaleNative = null;
    DeskUiScale.current = 1;
    DeviceWebSavedLogins.debugDevices = null;
    NetworkDevicesApi.invalidateCredentialsCache();
    DeviceProbeApi.debugAdminDefaults(null);
    await DeviceProbeApi.clearAllCaches();
  });

  Future<void> scale(WidgetTester t, double s) async {
    t.platformDispatcher.textScaleFactorTestValue = s;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  }

  Future<void> settleSheet(WidgetTester t) async {
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
  }

  /// يفتح صفحة الجهاز من عنوانه، وبياناته المحفوظة [saved] (null ⇒ مصدر العنوان الافتراضيّ).
  Future<_Engine> openWith(
    WidgetTester t, {
    List<DeviceWebSaved>? saved,
    DeviceWebSavedSource? source,
    String ip = '192.168.88.1',
    VisualDevice d = phone,
  }) async {
    await pumpVisual(
      t,
      d,
      home: (_) => Scaffold(
        body: Center(
          child: DeviceIpLink(
            ip,
            title: 'سكتر البرج',
            logins: source ?? (saved == null ? null : () async => saved),
          ),
        ),
      ),
    );
    await settle(t, seconds: 1);
    await t.tap(find.text(ip));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(DeviceWebScreen), findsOneWidget);
    return engine!;
  }

  void loaded(_Engine e, [String url = 'http://192.168.88.1/']) {
    e.cb.onStarted(url);
    e.cb.onFinished(url);
  }

  Color? keyColor(WidgetTester t) => t
      .widget<Icon>(find.descendant(of: find.byKey(const ValueKey('device-web-fill')), matching: find.byType(Icon)))
      .color;

  group('السكربت والقواعد', () {
    test('القيم نصوص JSON لا تُحقن (اقتباس، شرطة مائلة، سطر، U+2028) — والمضيف بلا قوسين وبحروفٍ صغيرة', () {
      const pass = 'a\'b"c\\d\n</script> x';
      final js = DeviceWebScreen.fillScript(host: '[FE80::1]', user: 'ad"min', password: pass, auto: true);
      expect(_args(js), ['fe80::1', 'ad"min', pass, true]);
      expect(js, isNot(contains(' ')), reason: 'فاصل السطر الخامّ يكسر الجافاسكربت القديم');
      expect(js, isNot(contains('c\\d\n')), reason: 'سطرٌ خامّ داخل النصّ');
      final manual = DeviceWebScreen.fillScript(host: '192.168.1.1', user: '', password: 'p', auto: false);
      expect(_args(manual), ['192.168.1.1', '', 'p', false]);
    });

    test('السكربت: كلمة مرورٍ واحدة، ونموذجٌ صغير، وعلامة «دخول» للتلقائيّة، ولا ضغط على شيء', () {
      final js = DeviceWebScreen.fillScript(host: 'h', user: 'u', password: 'p', auto: true);
      expect(js, contains("if (h !== H) return 'host';"));
      expect(js, contains("if (pws.length > 1) return 'many';"));
      expect(js, contains("=== 'new-password') return 'fresh';"));
      expect(js, contains("if (n > 3) return 'shape';"));
      expect(js, contains("return 'notlogin';"));
      expect(js, contains("if (pw.value) return 'kept';"), reason: 'كلمة مرورٍ موجودة لا تُمسّ');
      expect(js, contains("if (!T || T.has(us)) return 'kept';"), reason: 'يوزرٌ كتبه المدير بيده لا يُمسّ');
      expect(js, isNot(contains('(us && us.value) || pw.value')),
          reason: 'يوزرٌ وضعته الصفحة نفسها (admin في ميكروتك) لم يعد يمنع التعبئة');
      expect(js, contains('ev.isTrusted'), reason: 'المكتوب بيده = حدث input موثوق، لا ما يرسله سكربت');
      for (final banned in ['.click(', '.submit(', 'requestSubmit', 'KeyboardEvent', 'localStorage', 'XMLHttpRequest', 'fetch(']) {
        expect(js, isNot(contains(banned)), reason: 'السكربت لا يضغط ولا يرسل: $banned');
      }
    });

    test('سكربت المراقبة: يسجّل ما يُكتب باليد على المضيف نفسه وحده، ولا يكتب ولا يضغط', () {
      final js = DeviceWebScreen.watchScript(host: '[FE80::1]');
      expect(js, startsWith('(function(H){try{'));
      expect(js, endsWith('("fe80::1")'));
      expect(js, contains("if (h !== H) return 'host';"));
      expect(js, contains('__msvcsTyped'));
      expect(js, contains("addEventListener('input'"));
      for (final banned in ['put(', '.value =', '.click(', '.submit(', 'dispatchEvent', 'localStorage', 'fetch(']) {
        expect(js, isNot(contains(banned)), reason: 'سكربت المراقبة لا يغيّر الصفحة: $banned');
      }
      // السكربتان بسجلٍّ واحد: ما سجّلته المراقبة تقرؤه التعبئة
      expect(DeviceWebScreen.fillScript(host: 'h', user: 'u', password: 'p', auto: true), contains('__msvcsTyped'));
    });

    test('خانات النموذج بالانتساب لا بالاحتواء (airOS: النموذج داخل جدول فارغٌ في الشجرة)', () {
      final js = DeviceWebScreen.fillScript(host: 'h', user: 'u', password: 'p', auto: true);
      expect(js, contains('scan(form ? form.elements : pw.ownerDocument.querySelectorAll'));
      expect(js, contains('var scope = form && form.contains(pw) ? form : pw.ownerDocument;'));
      expect(js, contains('if (d[1] <= 3) before = d[0];'), reason: 'نموذجٌ يلفّ كلمة المرور وحدها');
    });

    test('نوع الجهاز من صفحته: الكوكي واسم airOS، خانات هواوي/ZTE، ميكروتك، Tenda وTP-Link — والمجهول فارغ', () {
      expect(DeviceWebScreen.familyOf('"ubnt"'), 'ubnt');
      expect(DeviceWebScreen.familyOf('ont'), 'ont');
      expect(DeviceWebScreen.familyOf('"tprouter"'), 'tprouter');
      expect(DeviceWebScreen.familyOf('mikrotik'), 'mikrotik');
      expect(DeviceWebScreen.familyOf('"cisco"'), '');
      expect(DeviceWebScreen.familyOf(null), '');
      const js = DeviceWebScreen.familyScript;
      expect(js, contains("c.indexOf('AIROS_') >= 0"));
      expect(js, contains("has('txt_Username')"));
      expect(js, contains("has('Frm_Username')"));
      expect(js, contains("return user ? 'tplink' : 'tprouter';"));
    });

    test('نتيجة السكربت: مقتبسة (أندرويد) وبلا اقتباس (الآيفون)، والمجهول عطل', () {
      expect(DeviceWebScreen.fillResultOf('"filled"'), DeviceWebFill.filled);
      expect(DeviceWebScreen.fillResultOf('filled'), DeviceWebFill.filled);
      expect(DeviceWebScreen.fillResultOf('"notlogin"'), DeviceWebFill.notLogin);
      expect(DeviceWebScreen.fillResultOf('shape'), DeviceWebFill.shape);
      expect(DeviceWebScreen.fillResultOf('"host"'), DeviceWebFill.host);
      expect(DeviceWebScreen.fillResultOf(null), DeviceWebFill.error);
      expect(DeviceWebScreen.fillResultOf('<null>'), DeviceWebFill.error);
    });

    test('مضيف طلب الدخول: الجهاز نفسه (والفارغ) نعم، وغيره لا', () {
      expect(DeviceWebScreen.sameHost('192.168.88.1', '192.168.88.1'), isTrue);
      expect(DeviceWebScreen.sameHost('', '192.168.88.1'), isTrue);
      expect(DeviceWebScreen.sameHost('[FE80::1]', 'fe80::1'), isTrue);
      expect(DeviceWebScreen.sameHost('Router.LAN', 'router.lan'), isTrue);
      expect(DeviceWebScreen.sameHost('10.9.9.9', '192.168.88.1'), isFalse);
    });

    test('بيانات جهاز القسم: دخول الصفحة (HSGQ) أوّلاً، وإلّا اليوزر وكلمة المرور، والـSNMP وحده لا شيء', () {
      final web = DeviceWebSavedLogins.fromDeviceCredentials(
          {'community': 'pub', 'version': 'v2c', 'web_user': ' root ', 'web_pass': 'w-pass'});
      expect(web.map((e) => (e.user, e.password, e.sure)), [('root', 'w-pass', true)]);
      final std = DeviceWebSavedLogins.fromDeviceCredentials({'user': 'admin', 'pass': ''});
      expect(std.map((e) => (e.user, e.password, e.sure)), [('admin', '', true)], reason: 'ميكروتك admin بلا كلمة');
      final passOnly = DeviceWebSavedLogins.fromDeviceCredentials({'user': '', 'pass': 'af-pass'});
      expect(passOnly.single.user, '');
      expect(DeviceWebSavedLogins.fromDeviceCredentials({'community': 'public', 'version': 'v2c'}), isEmpty);
      expect(DeviceWebSavedLogins.fromDeviceCredentials({}), isEmpty);
    });
  });

  group('ترتيب بيانات جهاز المشترك', () {
    const ont1 = DeviceCred('ont-a', 'ont-a-p');
    const ont2 = DeviceCred('ont-b', 'ont-b-p');
    const ub1 = DeviceCred('ub-a', 'ub-a-p');
    const defaults = AdminDeviceDefaults(
      ontUsername: 'ont-a',
      ontPassword: 'ont-a-p',
      ontExtra: [ont2],
      ubntUsername: 'ub-a',
      ubntPassword: 'ub-a-p',
      tprouterPassword: 'r-p',
      mikrotikExtra: [DeviceCred('mt', '')],
    );
    List<(String, String, String, bool, bool)> flat(
            List<({String user, String pass, String family, bool sure, bool proven})> l) =>
        [for (final e in l) (e.family, e.user, e.pass, e.sure, e.proven)];

    test('ما دخل به التطبيق على العنوان نفسه أوّلاً (مؤكَّدٌ ومجرَّب)، ثمّ المشترك، ثمّ العامّة بلا تكرار', () {
      final l = DeviceProbeApi.webLoginsOrder(
        winners: [(family: 'ont', cred: ont2, exact: true)],
        family: 'ont',
        cfg: const DeviceConfig(username: 'sub-u', password: 'sub-p'),
        defaults: defaults,
      );
      expect(flat(l).take(4), [
        ('ont', 'ont-b', 'ont-b-p', true, true),
        ('own', 'sub-u', 'sub-p', false, false),
        ('ont', 'ont-a', 'ont-a-p', false, false),
        ('ubnt', 'ub-a', 'ub-a-p', false, false),
      ]);
      expect(l.where((e) => e.user == 'ont-b'), hasLength(1), reason: 'الفائز من الإضافيّة لا يتكرّر');
      expect(l.where((e) => e.sure), hasLength(1));
      expect(flat(l).firstWhere((e) => e.$1 == 'tprouter'), ('tprouter', '', 'r-p', false, false));
      expect(flat(l).firstWhere((e) => e.$1 == 'mikrotik'), ('mikrotik', 'mt', '', false, false));
    });

    test('بيانات المشترك بنوع إعداد جهازه: تلقائي own، ONT own-ont، Ubiquiti own-radio', () {
      expect(flat(DeviceProbeApi.webLoginsOrder(cfg: const DeviceConfig(deviceType: DeviceKind.ont, username: 'a', password: 'b'))).single.$1,
          'own-ont');
      expect(
          flat(DeviceProbeApi.webLoginsOrder(cfg: const DeviceConfig(deviceType: DeviceKind.ubiquiti, username: 'a', password: 'b')))
              .single
              .$1,
          'own-radio');
      expect(DeviceWebSavedLogins.labelOf('own-ont'), DeviceWebSavedLogins.labelOf('own'));
    });

    test('ما يصلح لنوع الصفحة: نوعه، وبيانات المشترك بنوعٍ يشمله، وTP-Link لصفحة «كلمة مرور فقط»', () {
      DeviceWebSaved e(String? f) => DeviceWebSaved(user: 'u', password: 'p', label: 'l', family: f);
      expect(e('ubnt').fits('ont'), isFalse);
      expect(e('ont').fits('ont'), isTrue);
      expect(e('own').fits('ont'), isTrue);
      expect(e('own').fits('ubnt'), isTrue);
      expect(e('own-ont').fits('ont'), isTrue);
      expect(e('own-ont').fits('ubnt'), isFalse);
      expect(e('own-radio').fits('ont'), isFalse);
      expect(e('own-radio').fits('mikrotik'), isTrue);
      expect(e('tplink').fits('tprouter'), isTrue);
      expect(e('tprouter').fits('tplink'), isFalse);
      expect(e(null).fits('ont'), isTrue, reason: 'جهاز القسم: بياناته له');
    });

    test('بلا فائز: بيانات المشترك مؤكَّدة', () {
      final l = DeviceProbeApi.webLoginsOrder(
          cfg: const DeviceConfig(username: 'sub-u', password: 'sub-p'), defaults: defaults);
      expect(flat(l).first, ('own', 'sub-u', 'sub-p', true, false));
    });

    test('بلا فائزٍ ولا مشترك: نوع الجهاز المعروف أوّلاً ومؤكَّد، والمجهول بأنواعٍ عدّة لا يؤكَّد', () {
      final known = DeviceProbeApi.webLoginsOrder(family: 'ubnt', defaults: defaults);
      expect(flat(known).first, ('ubnt', 'ub-a', 'ub-a-p', true, false));
      final unknown = DeviceProbeApi.webLoginsOrder(defaults: defaults);
      expect(unknown.any((e) => e.sure), isFalse, reason: 'لا يُعرف أيّها لهذا الجهاز — يختار المدير');
      expect(flat(unknown).first.$1, 'ont');
      final single = DeviceProbeApi.webLoginsOrder(
          defaults: const AdminDeviceDefaults(tplinkUsername: 'tp', tplinkPassword: 'tp-p'));
      expect(flat(single), [('tplink', 'tp', 'tp-p', false, false)],
          reason: '٨ ديسمبر: نوعٌ وحيدٌ محفوظ لا يعني أنّ الجهاز منه (ONU هواوي عُبّئت ببيانات Ubiquiti) — الصفحة تقول');
    });

    test('ما دخل به على المضيف نفسه بمنفذٍ آخر: مجرَّبٌ غير مؤكَّد، وبعد بيانات المشترك', () {
      final l = DeviceProbeApi.webLoginsOrder(
        winners: [(family: 'ubnt', cred: ub1, exact: false)],
        cfg: const DeviceConfig(username: 'sub-u', password: 'sub-p', secondUsername: 's2', secondPassword: 's2-p'),
        defaults: AdminDeviceDefaults.empty,
      );
      expect(flat(l), [
        ('own', 'sub-u', 'sub-p', true, false),
        ('ubnt', 'ub-a', 'ub-a-p', false, true),
        ('own2', 's2', 's2-p', false, false),
      ]);
      final noOwn = DeviceProbeApi.webLoginsOrder(winners: [(family: 'ubnt', cred: ub1, exact: false)], defaults: defaults);
      expect(noOwn.any((e) => e.sure), isFalse, reason: 'جهازٌ آخر على منفذٍ آخر ربّما — لا تعبئة تلقائيّة');
    });

    test('الفارغ يُترك، ولا افتراض مصنّع', () {
      final l = DeviceProbeApi.webLoginsOrder(
          cfg: const DeviceConfig(username: '  ', password: ''), defaults: AdminDeviceDefaults.empty);
      expect(l, isEmpty);
    });

    test('العنوان: فائز العنوان نفسه وفائز منفذٍ آخر للمضيف نفسه، ولا يعبر للشركات الأخرى', () async {
      DeviceProbeApi.debugSeedWinner(address: '10.0.0.5', family: 'ont', cred: ont1);
      DeviceProbeApi.debugSeedWinner(address: '10.0.0.5:8443', family: 'tplink', cred: const DeviceCred('', 'agile'), vendor: 'tpagile');
      DeviceProbeApi.debugSeedWinner(address: '10.0.0.50', family: 'ubnt', cred: ub1);
      DeviceProbeApi.debugSeedWinner(company: 'c2', address: '10.0.0.5', family: 'ubnt', cred: ub1);
      final l = await DeviceProbeApi.webLoginsFor(address: '10.0.0.5', winnersOnly: true);
      expect(flat(l), [
        ('ont', 'ont-a', 'ont-a-p', true, true),
        ('tprouter', '', 'agile', false, true),
      ]);
      final c2 = await DeviceProbeApi.webLoginsFor(address: '10.0.0.5', company: 'c2', winnersOnly: true);
      expect(flat(c2), [('ubnt', 'ub-a', 'ub-a-p', true, true)]);
      expect(await DeviceProbeApi.webLoginsFor(address: '10.0.0.9', winnersOnly: true), isEmpty);
    });

    test('بلا مشترك: «بيانات الدخول» العامّة تُقرأ مرّةً — ونوع العنوان المعروف من الفحص يقدّم قائمته', () async {
      DeviceProbeApi.debugAdminDefaults(defaults);
      DeviceProbeApi.debugSeedWinner(address: '10.0.0.6:443', family: 'ubnt', cred: ub1);
      final l = await DeviceProbeApi.webLoginsFor(address: '10.0.0.6');
      expect(flat(l).first, ('ubnt', 'ub-a', 'ub-a-p', false, true), reason: 'منفذٌ آخر ⇒ مجرَّبٌ غير مؤكَّد');
      expect(l.any((e) => e.sure), isFalse);
      expect(l.map((e) => e.family).toSet(), containsAll(['ont', 'ubnt', 'tprouter', 'mikrotik']));
    });
  });

  group('الصفحة', () {
    testWidgets('بيانات الجهاز تُكتب حين تكتمل الصفحة — مرّةً واحدة، والمفتاح بلون التمييز', (t) async {
      final e = await openWith(t, saved: [_sure]);
      expect(find.byKey(const ValueKey('device-web-fill')), findsOneWidget);
      expect(keyColor(t), AppColors.textMid);
      loaded(e);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(e.scripts, hasLength(1));
      expect(_args(e.scripts.single), ['192.168.88.1', 'admin', 'Pa"ss\\1', true]);
      expect(keyColor(t), AppColors.brandAccent);
      // صفحةٌ أخرى (دخولٌ رُفض فعادت صفحته) ⇒ لا تعبئة ثانية في حلقة
      loaded(e, 'http://192.168.88.1/login?err=1');
      await t.pump(const Duration(seconds: 8));
      expect(e.scripts, hasLength(1));
      expect(keyColor(t), AppColors.textMid, reason: 'الصفحة الجديدة لم تُعبّأ');
    });

    testWidgets('خانة الدخول تُرسم بعد التحميل ⇒ تُعاد المحاولة حتى تظهر', (t) async {
      answer = (n) => n < 3 ? '"none"' : '"filled"';
      final e = await openWith(t, saved: [_sure]);
      loaded(e);
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(e.scripts, hasLength(2));
      await t.pump(const Duration(milliseconds: 800));
      expect(e.scripts, hasLength(3));
      await t.pump(const Duration(seconds: 8));
      expect(e.scripts, hasLength(3), reason: 'عُبّئت ⇒ توقّف');
      expect(keyColor(t), AppColors.brandAccent);
    });

    testWidgets('ليست صفحة دخول (نموذجٌ كبير، تغيير كلمة المرور، كُتب فيها قبلنا، عنوانٌ آخر) ⇒ محاولةٌ واحدة لا غير', (t) async {
      for (final r in ['shape', 'many', 'fresh', 'kept', 'host']) {
        answer = (_) => r;
        final e = await openWith(t, saved: [_sure]);
        loaded(e);
        await t.pump();
        await t.pump(const Duration(seconds: 8));
        expect(e.scripts, hasLength(1), reason: r);
        expect(keyColor(t), AppColors.textMid, reason: r);
        await t.tap(find.byKey(const ValueKey('device-web-close')));
        await t.pump(const Duration(milliseconds: 800));
      }
    });

    testWidgets('بلا علامة «دخول» تُعاد المحاولة بضع ثوانٍ ثمّ تتوقّف', (t) async {
      answer = (_) => 'notlogin';
      final e = await openWith(t, saved: [_sure]);
      loaded(e);
      await t.pump();
      await t.pump(const Duration(seconds: 10));
      expect(e.scripts, hasLength(6));
      await t.pump(const Duration(seconds: 10));
      expect(e.scripts, hasLength(6));
    });

    testWidgets('مساراتٌ داخل الصفحة بلا تحميل (WebFig) تُعدّ تنقّلاً', (t) async {
      answer = (n) => n == 1 ? 'none' : 'filled';
      final e = await openWith(t, saved: [_sure]);
      loaded(e, 'http://192.168.88.1/webfig/');
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(e.scripts, hasLength(1));
      e.cb.onUrl('http://192.168.88.1/webfig/#Login');
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(e.scripts, hasLength(2));
      expect(keyColor(t), AppColors.brandAccent);
      await t.pump(const Duration(seconds: 8)); // محاولات الصفحة الأولى تنتهي بلا شيء (أُبطلت)
      expect(e.scripts, hasLength(2));
    });

    testWidgets('بياناتٌ غير مؤكَّدة ⇒ لا تعبئة وحدها؛ المفتاح يعبّئها بطلبه', (t) async {
      final e = await openWith(t, saved: [_other]);
      loaded(e);
      await t.pump(const Duration(seconds: 8));
      expect(e.scripts, isEmpty);
      await t.tap(find.byKey(const ValueKey('device-web-fill')));
      await t.pump();
      expect(e.scripts, hasLength(1));
      expect(_args(e.scripts.single), ['192.168.88.1', 'telecomadmin2', 'ont-pass', false]);
      expect(keyColor(t), AppColors.brandAccent);
    });

    testWidgets('أكثر من بيانات ⇒ قائمةٌ بمصدر كلٍّ ويوزره (لا كلمة مروره)، و«مجرَّبة»، و«كلمة مرور فقط»', (t) async {
      answer = (_) => 'kept';
      final e = await openWith(t, saved: [_proven, _other, _passOnly]);
      loaded(e);
      await t.pump(const Duration(seconds: 1));
      expect(e.scripts, hasLength(1), reason: 'الأولى مؤكَّدة ⇒ محاولةٌ تلقائيّة');
      await t.tap(find.byKey(const ValueKey('device-web-fill')));
      await settleSheet(t);
      expect(find.text('تعبئة الدخول'), findsWidgets);
      for (var i = 0; i < 3; i++) {
        expect(find.byKey(ValueKey('device-web-saved-$i')), findsOneWidget);
      }
      expect(find.text('ubnt-op'), findsOneWidget);
      expect(find.text('telecomadmin2'), findsOneWidget);
      expect(find.text('كلمة مرور فقط'), findsOneWidget);
      expect(find.text('مجرَّبة'), findsOneWidget);
      for (final p in ['u-pass', 'ont-pass', 'router-pass']) {
        expect(find.textContaining(p), findsNothing, reason: 'كلمة المرور لا تظهر');
      }
      answer = (_) => 'filled';
      await t.tap(find.byKey(const ValueKey('device-web-saved-2')));
      await settleSheet(t);
      expect(_args(e.scripts.last), ['192.168.88.1', '', 'router-pass', false]);
      loaded(e, 'http://192.168.88.1/again');
      await t.pump(const Duration(seconds: 8));
      expect(e.scripts, hasLength(2), reason: 'اختار بنفسه ⇒ لا تلقائيّة بعده');
    });

    testWidgets('المفتاح بلا خانات دخول ⇒ رسالةٌ لا صمت؛ وعنوانٌ آخر ⇒ لا تُعطى بياناته', (t) async {
      answer = (_) => 'none';
      final e = await openWith(t, saved: [_other]);
      await t.tap(find.byKey(const ValueKey('device-web-fill')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('لا توجد خانات دخول في هذه الصفحة'), findsOneWidget);
      await t.pump(const Duration(seconds: 4));
      answer = (_) => '"host"';
      await t.tap(find.byKey(const ValueKey('device-web-fill')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('الصفحة الحاليّة ليست صفحة الجهاز — لا تُعبّأ فيها بياناته'), findsOneWidget);
      expect(e.scripts, hasLength(2));
      await t.pump(const Duration(seconds: 4));
    });

    testWidgets('لا بيانات (أو تعذّر جلبها) ⇒ لا مفتاح والصفحة كما كانت', (t) async {
      var e = await openWith(t, saved: const []);
      loaded(e);
      await t.pump(const Duration(seconds: 8));
      expect(find.byKey(const ValueKey('device-web-fill')), findsNothing);
      expect(e.scripts, isEmpty);
      await t.tap(find.byKey(const ValueKey('device-web-close')));
      await t.pump(const Duration(milliseconds: 800));
      e = await openWith(t, source: () async => throw Exception('403'));
      loaded(e);
      await t.pump(const Duration(seconds: 8));
      expect(find.byKey(const ValueKey('device-web-fill')), findsNothing);
      expect(e.scripts, isEmpty);
      expect(t.takeException(), isNull);
    });

    testWidgets('عنوانٌ بلا مصدر وليس جهازاً مسجَّلاً (متّصلٌ بسكتر): ما دخل به التطبيق عليه يُعبّأ', (t) async {
      DeviceWebSavedLogins.debugDevices = (_) async => const [];
      DeviceProbeApi.debugAdminDefaults(AdminDeviceDefaults.empty);
      DeviceProbeApi.debugSeedWinner(address: '192.168.88.7', family: 'ubnt', cred: const DeviceCred('nano-u', 'nano-p'));
      final e = await openWith(t, ip: '192.168.88.7');
      expect(find.byKey(const ValueKey('device-web-fill')), findsOneWidget);
      loaded(e, 'http://192.168.88.7/');
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(_args(e.scripts.single), ['192.168.88.7', 'nano-u', 'nano-p', true]);
    });
  });

  group('عنوانٌ وحده (سطر «السكتر» بكارت المشترك، متّصلٌ بسكتر): الجهاز المسجَّل بقسم الأجهزة أوّلاً', () {
    NetworkDevice dev(int id, String ip, {String name = 'diyaa@5', bool creds = true}) => NetworkDevice(
          id: id,
          adminId: '2',
          name: name,
          type: 'sector',
          brand: 'ubnt',
          ip: ip,
          port: 22,
          hasCredentials: creds,
          lastStatus: 'online',
          createdAt: DateTime(2026, 12, 1),
        );
    void seed(int id, String user, String pass) =>
        NetworkDevicesApi.debugSeedCredentials(id, {'user': user, 'pass': pass}, DateTime.now());

    testWidgets('السكتر مسجَّلٌ ببياناته ⇒ تُعبّأ وحدها (صورة المالك ٢١ ديسمبر: كانت الخانتان فارغتين)', (t) async {
      String? asked = 'x';
      DeviceWebSavedLogins.debugDevices = (c) async {
        asked = c;
        return [dev(5121, '10.179.171.15'), dev(7, '10.179.171.16', name: 'غيره')];
      };
      seed(5121, 'ubnt-admin', 'sec-p');
      seed(7, 'other', 'other-p');
      final e = await openWith(t, ip: '10.179.171.15');
      expect(asked, isNull, reason: 'بلا شركة ⇒ الشركة المفتوحة');
      expect(find.byKey(const ValueKey('device-web-fill')), findsOneWidget);
      // السكتر يحوّل إلى https وصفحة login.cgi — المضيف نفسه
      loaded(e, 'https://10.179.171.15/login.cgi?uri=/');
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(_args(e.scripts.single), ['10.179.171.15', 'ubnt-admin', 'sec-p', true]);
      expect(e.familyAsks, 0, reason: 'بيانات الجهاز له وحده — لا يُسأل عن نوع الصفحة');
    });

    test('المطابقة: العنوان نفسه (80 و443 = بلا منفذ) مؤكَّد؛ والمضيف بمنفذٍ آخر للاختيار باسمه لا تلقائيّاً', () async {
      DeviceWebSavedLogins.debugDevices = (_) async => [
            dev(1, '10.0.0.1'),
            dev(2, '10.0.0.2:8080', name: 'نانو المنفذ'),
            dev(3, 'http://10.0.0.3/', name: 'برابط'),
          ];
      seed(1, 'a', 'pa');
      seed(2, 'b', 'pb');
      seed(3, 'c', 'pc');
      for (final addr in ['10.0.0.1', ' 10.0.0.1 ', '10.0.0.1:80', 'https://10.0.0.1/', '10.0.0.1:443']) {
        final l = await DeviceWebSavedLogins.registered(addr);
        expect(l.single.user, 'a', reason: addr);
        expect(l.single.sure, isTrue, reason: addr);
        expect(l.single.family, isNull);
      }
      expect((await DeviceWebSavedLogins.registered('10.0.0.3')).single.sure, isTrue);
      final exact = await DeviceWebSavedLogins.registered('10.0.0.2:8080');
      expect((exact.single.user, exact.single.sure), ('b', true));
      // المسجَّل بمنفذ 8080 والرابط بلا منفذ ⇒ خدمةٌ أخرى على المضيف: لا تُعبّأ وحدها
      final other = await DeviceWebSavedLogins.registered('10.0.0.2');
      expect((other.single.user, other.single.sure), ('b', false));
      expect(other.single.label, contains('نانو المنفذ'));
      expect(await DeviceWebSavedLogins.registered('10.0.0.9'), isEmpty);
      expect(await DeviceWebSavedLogins.registered('—'), isEmpty);
      expect(await DeviceWebSavedLogins.registered(''), isEmpty);
    });

    test('جهازان على العنوان ببياناتٍ مختلفة ⇒ للاختيار بأسمائهما (لا مؤكَّد)؛ ببياناتٍ واحدة ⇒ مؤكَّدة مرّةً', () async {
      DeviceWebSavedLogins.debugDevices = (_) async => [dev(1, '10.0.0.1', name: 'سكتر أ'), dev(2, '10.0.0.1', name: 'لنك ب')];
      seed(1, 'a', 'pa');
      seed(2, 'b', 'pb');
      final two = await DeviceWebSavedLogins.registered('10.0.0.1');
      expect(two.map((e) => (e.user, e.sure)).toList(), [('a', false), ('b', false)]);
      expect(two.first.label, contains('سكتر أ'));
      expect(two.last.label, contains('لنك ب'));
      seed(2, 'a', 'pa');
      final one = await DeviceWebSavedLogins.registered('10.0.0.1');
      expect((one.single.user, one.single.sure), ('a', true));
    });

    test('بلا بيانات (SNMP وحده)، أو تعذّر القسم، أو تعذّرت بياناته ⇒ فارغة (الصفحة تكمل بما بعدها)', () async {
      DeviceWebSavedLogins.debugDevices = (_) async => [dev(1, '10.0.0.1', creds: false), dev(2, '10.0.0.2')];
      NetworkDevicesApi.debugSeedCredentials(2, {'community': 'public'}, DateTime.now());
      expect(await DeviceWebSavedLogins.registered('10.0.0.1'), isEmpty, reason: 'has_credentials = لا');
      expect(await DeviceWebSavedLogins.registered('10.0.0.2'), isEmpty, reason: 'الـcommunity ليست دخولاً');
      DeviceWebSavedLogins.debugDevices = (_) async => throw Exception('403');
      expect(await DeviceWebSavedLogins.registered('10.0.0.1'), isEmpty);
    });

    testWidgets('جهازان ببياناتٍ مختلفة ⇒ لا تعبئة وحدها، والمفتاح يعرضهما باسمَيهما', (t) async {
      DeviceWebSavedLogins.debugDevices = (_) async => [dev(1, '10.0.0.1', name: 'سكتر أ'), dev(2, '10.0.0.1', name: 'لنك ب')];
      seed(1, 'a', 'pa');
      seed(2, 'b', 'pb');
      final e = await openWith(t, ip: '10.0.0.1');
      loaded(e, 'http://10.0.0.1/');
      await t.pump(const Duration(seconds: 8));
      expect(e.scripts, isEmpty, reason: 'لا يُعرف أيّهما الجهاز ⇒ لا تُكتب بيانات أحدهما وحدها');
      await t.tap(find.byKey(const ValueKey('device-web-fill')));
      await settleSheet(t);
      expect(find.textContaining('سكتر أ'), findsOneWidget);
      expect(find.textContaining('لنك ب'), findsOneWidget);
    });

    testWidgets('ليس مسجَّلاً وصفحته airOS ⇒ بيانات Ubiquiti من «بيانات الدخول» تُعبّأ (كجهاز المشترك)', (t) async {
      DeviceWebSavedLogins.debugDevices = (_) async => const [];
      DeviceProbeApi.debugAdminDefaults(const AdminDeviceDefaults(
        ontUsername: 'ont-u',
        ontPassword: 'ont-p',
        ubntUsername: 'ub-u',
        ubntPassword: 'ub-p',
      ));
      pageFamily = 'ubnt';
      final e = await openWith(t, ip: '10.50.0.9');
      loaded(e, 'http://10.50.0.9/login.cgi');
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(_args(e.scripts.single), ['10.50.0.9', 'ub-u', 'ub-p', true]);
    });

    testWidgets('ليس مسجَّلاً وصفحته لا تعرّف نفسها ⇒ لا يظهر شيء (لا تعبئة ولا مفتاح)', (t) async {
      DeviceWebSavedLogins.debugDevices = (_) async => const [];
      DeviceProbeApi.debugAdminDefaults(const AdminDeviceDefaults(ubntUsername: 'ub-u', ubntPassword: 'ub-p'));
      final e = await openWith(t, ip: '10.50.0.9');
      loaded(e, 'http://10.50.0.9/');
      await t.pump(const Duration(seconds: 8));
      expect(e.scripts, isEmpty);
      expect(find.byKey(const ValueKey('device-web-fill')), findsNothing);
    });

    testWidgets('المسجَّل يتقدّم على «بيانات الدخول» العامّة ولو قالت الصفحة نوعها', (t) async {
      DeviceWebSavedLogins.debugDevices = (_) async => [dev(9, '10.50.0.9')];
      seed(9, 'sector-u', 'sector-p');
      DeviceProbeApi.debugAdminDefaults(const AdminDeviceDefaults(ubntUsername: 'ub-u', ubntPassword: 'ub-p'));
      pageFamily = 'ubnt';
      final e = await openWith(t, ip: '10.50.0.9');
      loaded(e, 'http://10.50.0.9/login.cgi');
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(_args(e.scripts.single), ['10.50.0.9', 'sector-u', 'sector-p', true]);
    });
  });

  group('والصفحة تُحمَّل: ما يكتبه المدير بيده يُسجَّل فلا تمسّه التعبئة', () {
    testWidgets('سكربت المراقبة يعمل أثناء التحميل (بضع مرّات)، وليس تعبئة', (t) async {
      final e = await openWith(t, saved: const [_sure]);
      e.cb.onStarted('http://192.168.88.1/');
      for (final p in [10, 20, 30, 45, 60, 75, 90, 100]) {
        e.cb.onProgress(p);
      }
      await t.pump();
      expect(e.watches, hasLength(4), reason: 'من ٣٠٪ فصاعداً، أربعٌ على الأكثر لكلّ تحميل');
      expect(e.watches.first, endsWith('("192.168.88.1")'));
      expect(e.scripts, isEmpty, reason: 'لا تعبئة قبل اكتمال الصفحة');
      e.cb.onFinished('http://192.168.88.1/');
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(_args(e.scripts.single), ['192.168.88.1', 'admin', 'Pa"ss\\1', true]);
      // تحميلٌ جديد ⇒ يُعاد العدّ — لكن بعد التعبئة لا تلقائيّة فلا مراقبة
      e.cb.onStarted('http://192.168.88.1/status');
      e.cb.onProgress(50);
      await t.pump();
      expect(e.watches, hasLength(4));
    });

    testWidgets('بلا بيانات محفوظة ⇒ لا مراقبة أصلاً', (t) async {
      DeviceWebSavedLogins.debugDevices = (_) async => const [];
      await pumpVisual(t, phone,
          home: (_) => Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => DeviceWebScreen(url: Uri.parse('http://192.168.88.1/'), ip: '192.168.88.1'),
                    )),
                    child: const Text('open'),
                  ),
                ),
              ));
      await settle(t, seconds: 1);
      await t.tap(find.text('open'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      final e = engine!;
      e.cb.onStarted('http://192.168.88.1/');
      e.cb.onProgress(60);
      await t.pump();
      expect(e.watches, isEmpty);
    });
  });

  group('جهاز مشتركٍ لم يقرأه التطبيق بعد: نوعه من صفحته', () {
    const ont = DeviceWebSaved(user: 'ont-u', password: 'ont-p', label: 'ONT — Huawei / ZTE', family: 'ont');
    const ub = DeviceWebSaved(user: 'ub-u', password: 'ub-p', label: 'Ubiquiti (UBNT)', family: 'ubnt');
    const tpr = DeviceWebSaved(user: '', password: 'r-p', label: 'راوتر — كلمة مرور فقط', family: 'tprouter');

    testWidgets('صفحة airOS ⇒ بيانات Ubiquiti تُعبّأ وحدها', (t) async {
      pageFamily = '"ubnt"';
      final e = await openWith(t, saved: [ont, ub, tpr]);
      loaded(e);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(e.scripts, hasLength(1));
      expect(_args(e.scripts.single), ['192.168.88.1', 'ub-u', 'ub-p', true]);
      expect(keyColor(t), AppColors.brandAccent);
    });

    testWidgets('الصفحة تُرسم بعد التحميل ⇒ يُسأل عن نوعها حتى يظهر', (t) async {
      final e = await openWith(t, saved: [ont, ub]);
      loaded(e);
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(e.scripts, isEmpty);
      expect(e.familyAsks, 2);
      pageFamily = 'ont';
      await t.pump(const Duration(milliseconds: 800));
      expect(_args(e.scripts.single), ['192.168.88.1', 'ont-u', 'ont-p', true]);
    });

    testWidgets('نوعٌ لا يُعرف ولا بيانات للمشترك، أو نوعٌ لا بيانات له ⇒ لا يظهر شيء (لا تعبئة ولا مفتاح)', (t) async {
      pageFamily = '';
      var e = await openWith(t, saved: [ont, ub]);
      loaded(e);
      await t.pump(const Duration(seconds: 8));
      expect(e.scripts, isEmpty);
      expect(e.familyAsks, 6);
      expect(find.byKey(const ValueKey('device-web-fill')), findsNothing,
          reason: 'المالك: «حسب المثبت اله بالاعتمادات وان لم يكن مثبت ميظهر شي»');
      await t.tap(find.byKey(const ValueKey('device-web-close')));
      await t.pump(const Duration(milliseconds: 800));
      pageFamily = 'mikrotik';
      e = await openWith(t, saved: [ont, ub]);
      loaded(e);
      await t.pump(const Duration(seconds: 8));
      expect(e.scripts, isEmpty);
      expect(find.byKey(const ValueKey('device-web-fill')), findsNothing);
    });

    testWidgets('نوعٌ لا يُعرف ⇒ بيانات المشترك وحدها (ثُبّتت له)', (t) async {
      const own = DeviceWebSaved(user: 'own-u', password: 'own-p', label: 'بيانات المشترك', family: 'own', sure: true);
      pageFamily = '';
      final e = await openWith(t, saved: [own, ub, ont]);
      loaded(e);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(_args(e.scripts.single)[1], 'own-u');
      expect(find.byKey(const ValueKey('device-web-fill')), findsOneWidget);
    });

    // صورة المالك ٨ ديسمبر: صفحة ONU هواوي (HS8545M) عُبّئت ببيانات Ubiquiti لأنّ أوّل القائمة كان «مؤكَّداً» بالتخمين
    const ubSure = DeviceWebSaved(user: 'ub-sure', password: 'ub-sure-p', label: 'Ubiquiti (UBNT)', family: 'ubnt', sure: true);

    testWidgets('صفحة ONU وأوّل القائمة Ubiquiti «مؤكَّدة» ⇒ تُعبّأ بيانات ONT — الصفحة تتقدّم', (t) async {
      pageFamily = 'ont';
      final e = await openWith(t, saved: [ubSure, ub, ont, tpr]);
      loaded(e);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(_args(e.scripts.single), ['192.168.88.1', 'ont-u', 'ont-p', true]);
    });

    testWidgets('صفحة ONU ولا بيانات ONT محفوظة ⇒ لا تُكتب بيانات Ubiquiti ولا يظهر المفتاح', (t) async {
      pageFamily = 'ont';
      final e = await openWith(t, saved: [ubSure, tpr]);
      loaded(e);
      await t.pump(const Duration(seconds: 8));
      expect(e.scripts, isEmpty);
      expect(e.familyAsks, 1, reason: 'عرف النوع فتوقّف');
      expect(find.byKey(const ValueKey('device-web-fill')), findsNothing);
    });

    testWidgets('صفحةٌ لا تعرّف نفسها ⇒ المؤكَّدة كما كانت', (t) async {
      pageFamily = '';
      final e = await openWith(t, saved: [ubSure, ont]);
      loaded(e);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(_args(e.scripts.single)[1], 'ub-sure');
    });

    testWidgets('جهاز القسم (بياناته له) ⇒ لا يُسأل عن نوع الصفحة', (t) async {
      pageFamily = 'ont';
      final e = await openWith(t, saved: [_sure]);
      loaded(e);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(e.familyAsks, 0);
      expect(_args(e.scripts.single)[1], 'admin');
    });

    testWidgets('المفتاح: المثبّتة لنوع الصفحة وحدها — لا صفوف Ubiquiti لصفحة ONU', (t) async {
      const ont2 = DeviceWebSaved(user: 'ont-u2', password: 'ont-p2', label: 'ONT — Huawei / ZTE', family: 'ont');
      pageFamily = 'ont';
      answer = (_) => 'kept';
      final e = await openWith(t, saved: [ubSure, ub, ont, ont2, tpr]);
      loaded(e);
      await t.pump(const Duration(seconds: 1));
      await t.tap(find.byKey(const ValueKey('device-web-fill')));
      await settleSheet(t);
      final first = find.descendant(of: find.byKey(const ValueKey('device-web-saved-0')), matching: find.text('ont-u'));
      expect(first, findsOneWidget, reason: 'ONT أوّل الصفوف');
      expect(find.byKey(const ValueKey('device-web-saved-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('device-web-saved-2')), findsNothing, reason: 'صفّان لا خمسة');
      expect(find.text('ub-u'), findsNothing);
      expect(find.text('ub-sure'), findsNothing);
      expect(e.familyAsks, greaterThanOrEqualTo(1));
      answer = (_) => 'filled';
      await t.tap(find.byKey(const ValueKey('device-web-saved-0')));
      await settleSheet(t);
      expect(_args(e.scripts.last), ['192.168.88.1', 'ont-u', 'ont-p', false]);
      expect(keyColor(t), AppColors.brandAccent);
    });
  });

  group('الحاسبة (ماك وويندوز): صفحة الجهاز بحجمها الحقيقيّ مهما كان حجم الواجهة', () {
    testWidgets('حجم ٨٠٪ ⇒ تُبنى بمقاسها على الشاشة (× ٠٫٨) وتُكبَّر بعكسه فتملأ مكانها', (t) async {
      DeviceWebScreen.debugUnscaleNative = true;
      DeskUiScale.current = 0.8;
      await openWith(t, saved: const []);
      final web = find.byKey(const ValueKey('fake-web'));
      final box = t.renderObject<RenderBox>(web);
      final body = t.getRect(find.descendant(of: find.byType(DeviceWebScreen), matching: find.byType(OverflowBox)));
      expect(box.size.width, closeTo(body.width * 0.8, 0.5));
      expect(box.size.height, closeTo(body.height * 0.8, 0.5));
      final r = t.getRect(web);
      expect(r.left, closeTo(body.left, 0.5));
      expect(r.top, closeTo(body.top, 0.5));
      expect(r.width, closeTo(body.width, 0.5));
      expect(r.height, closeTo(body.height, 0.5));
    });

    testWidgets('حجم ١٠٠٪ ⇒ الشكل نفسه بتحويلٍ بواحد (لا تغيير)، وغير الحاسبة ⇒ كما كانت بلا غلاف', (t) async {
      DeviceWebScreen.debugUnscaleNative = true;
      DeskUiScale.current = 1;
      await openWith(t, saved: const []);
      // الغلاف باقٍ بواحد: تغيير الحجم والصفحة مفتوحة لا يُنشئ منظراً جديداً (الماك: صفحةٌ سوداء — ١٩ ديسمبر)
      final wrap = t.widget<Transform>(find.byKey(const ValueKey('device-web-native-scale')));
      expect(wrap.transform.isIdentity(), isTrue);
      final web = find.byKey(const ValueKey('fake-web'));
      final body = t.getRect(find.descendant(of: find.byType(DeviceWebScreen), matching: find.byType(OverflowBox)));
      expect(t.renderObject<RenderBox>(web).size, body.size);
      expect(t.getRect(web), body);
      await t.tap(find.byKey(const ValueKey('device-web-close')));
      await t.pump(const Duration(milliseconds: 800));
      DeviceWebScreen.debugUnscaleNative = false;
      DeskUiScale.current = 0.8;
      await openWith(t, saved: const []);
      expect(find.byKey(const ValueKey('device-web-native-scale')), findsNothing);
    });
  });

  group('دخول HTTP', () {
    testWidgets('يُعبّأ من بيانات الجهاز، وكلمة المرور لا تُظهر حتى يكتب غيرها', (t) async {
      final e = await openWith(t, saved: [_sure, _other]);
      final first = e.cb.onLogin('192.168.88.1', 'Basic realm');
      await settleSheet(t);
      expect(t.widget<TextField>(find.byKey(const ValueKey('device-web-login-user'))).controller!.text, 'admin');
      final pass = t.widget<TextField>(find.byKey(const ValueKey('device-web-login-pass')));
      expect(pass.controller!.text, 'Pa"ss\\1');
      expect(pass.obscureText, isTrue);
      expect(find.byKey(const ValueKey('device-web-login-eye')), findsNothing);
      expect(t.widget<Text>(find.byKey(const ValueKey('device-web-login-note'))).data, contains('بيانات الجهاز'));
      expect(find.byKey(const ValueKey('device-web-login-saved-1')), findsOneWidget, reason: 'غيرها للاختيار');
      await t.tap(find.text('دخول'));
      await settleSheet(t);
      expect(await first, (user: 'admin', password: 'Pa"ss\\1'));

      // رُفض ⇒ لا تُعاد تعبئته، والقائمة للاختيار
      final second = e.cb.onLogin('192.168.88.1', 'Basic realm');
      await settleSheet(t);
      expect(find.byKey(const ValueKey('device-web-login-wrong')), findsOneWidget);
      expect(t.widget<TextField>(find.byKey(const ValueKey('device-web-login-pass'))).controller!.text, isEmpty);
      await t.tap(find.byKey(const ValueKey('device-web-login-saved-1')));
      await t.pump();
      expect(t.widget<TextField>(find.byKey(const ValueKey('device-web-login-user'))).controller!.text, 'telecomadmin2');
      expect(find.byKey(const ValueKey('device-web-login-eye')), findsNothing);
      await t.enterText(find.byKey(const ValueKey('device-web-login-pass')), 'typed');
      await t.pump();
      expect(find.byKey(const ValueKey('device-web-login-eye')), findsOneWidget, reason: 'كتب كلمته ⇒ يُظهرها');
      await t.tap(find.text('دخول'));
      await settleSheet(t);
      expect(await second, (user: 'telecomadmin2', password: 'typed'));
    });

    testWidgets('جهاز مشترك: ورقة الدخول بالمثبّتة لنوعه وحده (من ذاكرة الفحص)', (t) async {
      const tpc = DeviceWebSaved(user: 'tp-u', password: 'tp-p', label: 'TP-Link', family: 'tplink', sure: true, proven: true);
      const ontx = DeviceWebSaved(user: 'ont-u', password: 'ont-p', label: 'ONT — Huawei / ZTE', family: 'ont');
      final e = await openWith(t, saved: [tpc, ontx]);
      final r = e.cb.onLogin('192.168.88.1', 'TP-LINK Wireless N Router');
      await settleSheet(t);
      expect(t.widget<TextField>(find.byKey(const ValueKey('device-web-login-user'))).controller!.text, 'tp-u');
      expect(find.byKey(const ValueKey('device-web-login-saved-0')), findsNothing, reason: 'واحدةٌ مثبّتة ⇒ بلا اختيارات');
      expect(find.text('ONT — Huawei / ZTE'), findsNothing);
      await t.tap(find.text('دخول'));
      await settleSheet(t);
      expect(await r, (user: 'tp-u', password: 'tp-p'));
    });

    testWidgets('طلب دخولٍ من عنوانٍ آخر داخل الصفحة ⇒ لا تُعرض بيانات الجهاز', (t) async {
      final e = await openWith(t, saved: [_sure, _other]);
      final r = e.cb.onLogin('10.9.9.9', 'other');
      await settleSheet(t);
      expect(t.widget<TextField>(find.byKey(const ValueKey('device-web-login-user'))).controller!.text, isEmpty);
      expect(find.byKey(const ValueKey('device-web-login-saved-0')), findsNothing);
      await t.tap(find.text('إلغاء'));
      await settleSheet(t);
      expect(await r, isNull);
    });
  });

  group('الشكل — ٣٢٠ × خطّ ١٢٠٪ فاتحاً وداكناً', () {
    const longOwn = DeviceWebSaved(user: 'administrator.account.long', password: 'p', label: 'بيانات المشترك — الجهاز الثاني');
    for (final d in [_narrow, _narrowDark]) {
      testWidgets('سطر العنوان بالمفتاح، والقائمة، وورقة الدخول بالاختيارات ${d.dark ? 'داكن' : 'فاتح'}', (t) async {
        await scale(t, 1.2);
        final e = await openWith(t, saved: [_proven, longOwn, _other, _passOnly], ip: '192.168.100.254', d: d);
        e.cb.onStarted('https://192.168.100.254:8443/webfig/#Login');
        expect(await e.cb.onCertificate(), isTrue);
        e.cb.onFinished('https://192.168.100.254:8443/webfig/#Login');
        await t.pump(const Duration(milliseconds: 100));
        for (final k in ['device-web-fill', 'device-web-copy', 'device-web-host']) {
          final r = t.getRect(find.byKey(ValueKey(k)));
          expect(r.left >= 0 && r.right <= d.size.width + 0.5, isTrue, reason: '$k خارج الشاشة');
        }
        final host = t.renderObject<RenderParagraph>(find.byKey(const ValueKey('device-web-host')));
        expect(host.didExceedMaxLines, isFalse, reason: 'المضيف قُصّ');
        await _shot(t, 'bar_${d.dark ? 'dark' : 'light'}');
        await t.tap(find.byKey(const ValueKey('device-web-fill')));
        await settleSheet(t);
        await _shot(t, 'picker_${d.dark ? 'dark' : 'light'}');
        for (var i = 0; i < 4; i++) {
          final r = t.getRect(find.byKey(ValueKey('device-web-saved-$i')));
          expect(r.left >= 0 && r.right <= d.size.width + 0.5, isTrue, reason: 'الصفّ $i خارج الشاشة');
        }
        await t.tap(find.byKey(const ValueKey('device-web-saved-0')));
        await settleSheet(t);
        final login = e.cb.onLogin('192.168.100.254', 'RouterOS Web Management');
        await settleSheet(t);
        await _shot(t, 'login_${d.dark ? 'dark' : 'light'}');
        for (var i = 0; i < 4; i++) {
          final r = t.getRect(find.byKey(ValueKey('device-web-login-saved-$i')));
          expect(r.left >= 0 && r.right <= d.size.width + 0.5, isTrue, reason: 'الاختيار $i خارج الشاشة');
        }
        await t.tap(find.text('إلغاء'));
        await settleSheet(t);
        expect(await login, isNull);
        expect(t.takeException(), isNull);
      });
    }
  });
}
