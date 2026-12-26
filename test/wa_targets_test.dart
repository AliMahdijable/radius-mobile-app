// «على أيّ رقمٍ يُرسل» (المالك ٣٠ نوفمبر: «بلارسال اليدوي كذلك لازم قبل لايرسل نخيره على اي رقم يرسل»): قبل كلّ إرسالٍ يدويٍّ لمشترك
// له «واتسابٌ ثانٍ» (أرقام تواصل إضافيّة) يختار الوكيل بينه وبين رقمه بورقة المعاينة، والمختار يُرسَل إليه — «افتح واتسابي» يفتح محادثته،
// و«إرسال تلقائي» يرسله الخادم إليه. يُفحص هنا: الأرقام (WaTargets)، الورقة، أزرار الكارت، رسالة العمليّة، «تنبيه المشترك» ورمز QR.
import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/api/subscriber_contacts_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/api/whatsapp_api.dart';
import 'package:rad_mysvcs/core/util/phone.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/connection_alert_flow.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/qr_login_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_contacts_card.dart';
import 'package:rad_mysvcs/services/connection_alerts.dart';
import 'package:rad_mysvcs/services/manual_wa_prefs.dart';
import 'package:rad_mysvcs/services/manual_wa_sender.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/services/wa_targets.dart';
import 'package:rad_mysvcs/widgets/manual_wa_chip.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'sim_el/sim_harness.dart';

const _v = SimVariant(390, dark: false);
const _contacts = SubscriberContactsApi.path;
const _send = '/api/whatsapp/send-message';
const _risk = '/api/v2/whatsapp/contact-risk';
const _first = '07701234567';
const _second = '07801234567';
const _danger = 'إرسالٌ يعرّضك للحظر';

/// محارف العزل الاتّجاهيّ (U+2066–2069) تُبنى بأرقامها لا بهروبها في المصدر.
final _isolates = RegExp('[${String.fromCharCode(0x2066)}-${String.fromCharCode(0x2069)}]');

Subscriber _sub({String phone = _first, String? company}) => Subscriber.fromJson({
      'idx': '900004',
      'username': 'ali.hasan',
      'firstname': 'علي حسن',
      'phone': phone,
      'expiration': '2026-12-01 18:00:00',
      'remaining_days': 17,
    }).withCompany(company);

class _FakeLauncher extends UrlLauncherPlatform with MockPlatformInterfaceMixin {
  final launched = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    return true;
  }
}

/// الصفوف المعلَّمة بالورقة (مربّعها المعلَّم) — «الاثنين معاً» أو واحد.
List<int> _checked(WidgetTester t) => [
      for (final i in [0, 1])
        if (find
            .descendant(of: find.byKey(ValueKey('wa-target-$i')), matching: find.byIcon(LucideIcons.squareCheck300))
            .evaluate()
            .isNotEmpty)
          i,
    ];

/// نصّ «إلى:» بلا محارف العزل.
String _toLine(WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey('wa-preview-to'))).data!.replaceAll(_isolates, '');

/// يقطع نداء [name] من [src] عند [at] حتى قوسه المقابل.
String _callAt(String src, int at) {
  final open = src.indexOf('(', at);
  var depth = 0;
  for (var i = open; i < src.length; i++) {
    final c = src[i];
    if (c == '(') depth++;
    if (c == ')' && --depth == 0) return src.substring(at, i + 1);
  }
  return src.substring(at);
}

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@m'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    WhatsAppApi.clearCaches();
    WaTargets.reset();
    ManualWaPrefs.enabled.value = false;
  });

  tearDown(() {
    PermissionsService.debugReset();
    WaTargets.reset();
    ManualWaPrefs.enabled.value = false;
    DeviceProbeApi.debugRunProbe = null;
  });

  void contacts(String? wa2, {bool enabled = true}) => server.reply(
      'GET', _contacts, 200, {'success': true, 'enabled': enabled, 'contact': wa2 == null ? null : {'wa_phone2': wa2}});

  Future<T> real<T>(WidgetTester t, Future<T> Function() body) async => (await t.runAsync(body)) as T;

  /// وقتٌ حقيقيّ لطلبات الخادم الوهميّ وإطاراتٌ بينها.
  Future<void> settleReal(WidgetTester t, {int rounds = 6}) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  group('WaTargets — الأرقام قبل الإرسال', () {
    testWidgets('رقمه ثمّ الثاني؛ والثاني بصيغةٍ أخرى للرقم نفسه ⇒ رقمه وحده', (t) async {
      contacts(_second);
      expect(await real(t, () => WaTargets.of(_sub(), _first)), const [WaTarget(_first), WaTarget(_second, second: true)]);
      WaTargets.reset();
      contacts('9647701234567');
      expect(await real(t, () => WaTargets.of(_sub(), _first)), const [WaTarget(_first)]);
    });

    testWidgets('بلا رقمٍ بالشركة ⇒ الثاني وحده؛ المفتاح مطفأ أو لا ثانٍ أو تعذّر الجلب ⇒ رقمه وحده (كما كان)', (t) async {
      contacts(_second);
      expect(await real(t, () => WaTargets.of(_sub(phone: ''), '')), const [WaTarget(_second, second: true)]);
      for (final setup in <void Function()>[
        () => contacts(_second, enabled: false),
        () => contacts(null),
        () => server.reply('GET', _contacts, 500, {'success': false, 'message': 'تعذّر'}),
      ]) {
        WaTargets.reset();
        setup();
        expect(await real(t, () => WaTargets.of(_sub(), _first)), const [WaTarget(_first)]);
      }
      WaTargets.reset();
      expect(await real(t, () => WaTargets.of(_sub(phone: ''), '')), isEmpty, reason: 'بلا رقمٍ وتعذّر الجلب ⇒ لا رقم');
    });

    testWidgets('موظّفٌ هاتف المشترك مخفيٌّ عنه («ما يراه الموظّف»): لا ثانٍ ولا سؤال', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true}, hidden: const {'phones'});
      contacts(_second);
      expect(await real(t, () => WaTargets.of(_sub(phone: ''), '')), isEmpty);
      expect(server.calls('GET', _contacts), isEmpty);
    });

    testWidgets('جلبٌ واحد لدقيقتين، وما حفظته ورقة الأرقام يصل فوراً — ومشترك شركةٍ أخرى باليوزر نفسه لا يختلط', (t) async {
      contacts(_second);
      final s = _sub();
      await real(t, () => WaTargets.of(s, _first));
      await real(t, () => WaTargets.of(s, _first));
      expect(server.calls('GET', _contacts), hasLength(1));
      WaTargets.remember(s, '07901234567');
      expect(await real(t, () => WaTargets.of(s, _first)), const [WaTarget(_first), WaTarget('07901234567', second: true)]);
      WaTargets.remember(s, null);
      expect(await real(t, () => WaTargets.of(s, _first)), const [WaTarget(_first)], reason: 'حُذف الثاني ⇒ رقمه وحده');
      WaTargets.remember(_sub(company: 'c0000000000b2'), '07911111111');
      expect(await real(t, () => WaTargets.of(s, _first)), const [WaTarget(_first)], reason: 'شركةٌ أخرى لا تخلط');
      expect(server.calls('GET', _contacts), hasLength(1));
    });

    testWidgets('شاشة المشترك جلبت أرقامه ⇒ الإرسال بلا جلبٍ ثانٍ؛ وما حفظته ورقة الأرقام يصل الإرسال فوراً', (t) async {
      contacts(_second);
      server.on('PUT', _contacts, (o) => SimReply(200, {'success': true, 'contact': {'wa_phone2': (o.data as Map)['wa_phone2']}}));
      final c = SubscriberContactsController(_sub());
      addTearDown(c.dispose);
      await pumpSim(t, _v, home: (_) => simLauncher((ctx) => c.edit(ctx)));
      await real(t, c.load);
      expect(await real(t, () => WaTargets.of(_sub(), _first)), const [WaTarget(_first), WaTarget(_second, second: true)]);
      expect(server.calls('GET', _contacts), hasLength(1), reason: 'جلب الشاشة وحده');
      await simOpen(t);
      await t.enterText(find.byKey(const ValueKey('sub-contacts-wa_phone2')), '07901234567');
      await t.pumpAndSettle();
      await t.tap(find.text('حفظ'));
      await settleReal(t);
      expect(await real(t, () => WaTargets.of(_sub(), _first)), const [WaTarget(_first), WaTarget('07901234567', second: true)]);
      expect(server.calls('GET', _contacts), hasLength(1));
      await simDrain(t);
    });

    testWidgets('رسالة العمليّة: الخادم أخذ الثاني ⇒ يبدأ عليه ورقمه خيار؛ رقمٌ ثالث (حامل اليوزر الفري) ⇒ وحده كما كان', (t) async {
      contacts(_second);
      final s = _sub();
      expect(await real(t, () => WaTargets.forPreview(s, '9647701234567')),
          const [WaTarget('9647701234567'), WaTarget(_second, second: true)]);
      expect(await real(t, () => WaTargets.forPreview(s, '9647801234567')),
          const [WaTarget(_first), WaTarget('9647801234567', second: true)]);
      expect(await real(t, () => WaTargets.forPreview(s, '9647911111111')), const [WaTarget('9647911111111')]);
      expect(await real(t, () => WaTargets.forPreview(_sub(phone: ''), '9647801234567')),
          const [WaTarget('9647801234567', second: true)]);
    });
  });

  group('«رقمان بحقلٍ واحد» (١٧ ديسمبر — المالك: «لازم يرسلون للاثنين … يدوي تلقائي مجدولات أي شيء»)', () {
    testWidgets('حقل الهاتف فيه رقمان ⇒ كلٌّ هدفٌ (الأوّل والثاني) ثمّ «الواتساب الثاني» الثالث', (t) async {
      contacts(_second);
      final s = _sub(phone: '07812180744 / 07701234567');
      final got = await real(t, () => WaTargets.of(s, s.displayPhone));
      expect(got, const [WaTarget('07812180744'), WaTarget('07701234567'), WaTarget(_second, second: true)]);
      expect(got.map((x) => x.label).toList(), ['الرقم الأوّل', 'الرقم الثاني', 'الرقم الثالث']);
    });

    testWidgets('رقمان ملصوقان بلا ثانٍ ⇒ رقماه؛ رقمٌ واحد ⇒ كما كان حرفاً (والتسمية)', (t) async {
      contacts(null);
      final glued = await real(t, () => WaTargets.of(_sub(phone: '0781218074407701234567'), '0781218074407701234567'));
      expect(glued, const [WaTarget('07812180744'), WaTarget('07701234567')]);
      WaTargets.reset();
      contacts(_second);
      final one = await real(t, () => WaTargets.of(_sub(), _first));
      expect(one, const [WaTarget(_first), WaTarget(_second, second: true)]);
      expect(one.map((x) => x.label).toList(), ['الرقم الأوّل', 'الرقم الثاني']);
    });

    testWidgets('رسالة العمليّة: الخادم اختار أحد رقميه ⇒ المختار أوّلاً ثمّ الآخر ثمّ الثاني', (t) async {
      contacts(_second);
      final s = _sub(phone: '07812180744 07701234567');
      final got = await real(t, () => WaTargets.forPreview(s, '9647701234567'));
      expect(got, const [WaTarget('9647701234567'), WaTarget('07812180744'), WaTarget(_second, second: true)]);
    });
  });

  group('ورقة المعاينة — «أرسل إلى» (الاثنين معاً أو واحد)', () {
    Future<void> show(WidgetTester t, void Function(ManualWaChoice?) done,
        {required String phone, List<WaTarget> targets = const [], String message = 'مرحباً علي حسن، عليك دين'}) async {
      await pumpSim(t, _v,
          home: (_) => simLauncher((ctx) async => done(await showManualWaPreviewSheet(ctx,
              title: 'تذكير بالدين', phone: phone, messagePreview: message, targets: targets))));
      await simOpen(t);
    }

    testWidgets('رسالةٌ طويلة: كاملةٌ في صندوقها وتُمرَّر فيه، وزرّ الإرسال ظاهرٌ بلا تمرير الورقة', (t) async {
      final long = [for (var i = 1; i <= 40; i++) 'السطر $i من الرسالة'].join('\n');
      await show(t, (_) {}, phone: _first, targets: const [WaTarget(_first)], message: long);
      final text = find.byKey(const ValueKey('wa-preview-text'));
      expect((t.widget<Text>(text).data, t.widget<Text>(text).maxLines), (long, null));
      expect(t.getRect(find.text('إرسال تلقائي')).bottom, lessThan(kSimHeight));
      final box = find.ancestor(of: text, matching: find.byType(SingleChildScrollView)).first;
      expect(t.getRect(text).bottom, greaterThan(t.getRect(box).bottom), reason: 'أطول من صندوقها');
      await t.drag(box, const Offset(0, -2000));
      await t.pumpAndSettle();
      expect(t.getRect(text).bottom, lessThanOrEqualTo(t.getRect(box).bottom), reason: 'آخر سطرٍ يُرى');
      expect(t.takeException(), isNull);
      await simDrain(t);
    });

    testWidgets('رقمان: «أرسل إلى» بعلامتين — الاثنان معلَّمان من البداية ويعودان بالترتيب', (t) async {
      ManualWaChoice? out;
      await show(t, (c) => out = c, phone: _first, targets: const [WaTarget(_first), WaTarget(_second, second: true)]);
      expect(find.text('أرسل إلى'), findsOneWidget);
      expect(find.byKey(const ValueKey('wa-preview-to')), findsNothing);
      expect(find.text('الرقم الأوّل'), findsOneWidget);
      expect(find.text('الرقم الثاني'), findsOneWidget);
      expect(find.text(_first), findsOneWidget);
      expect(find.text(_second), findsOneWidget);
      expect(_checked(t), [0, 1]);
      expect(find.byKey(const ValueKey('wa-both-note')), findsOneWidget);
      await t.tap(find.text('إرسال تلقائي'));
      await t.pumpAndSettle();
      expect([out?.confirmed, out?.manualMode, out?.phone, out?.phones], [true, false, _first, [_first, _second]]);
      expect(out?.message, isNull, reason: 'التلقائيّ بالنصّ كما هو');
      await simDrain(t);
    });

    testWidgets('يُشال أيٌّ منهما، والأخير لا يُشال (واحدٌ على الأقلّ)', (t) async {
      ManualWaChoice? out;
      await show(t, (c) => out = c, phone: _first, targets: const [WaTarget(_first), WaTarget(_second, second: true)]);
      await t.tap(find.byKey(const ValueKey('wa-target-0')));
      await t.pumpAndSettle();
      expect(_checked(t), [1]);
      expect(find.byKey(const ValueKey('wa-both-note')), findsNothing);
      await t.tap(find.byKey(const ValueKey('wa-target-1')));
      await t.pumpAndSettle();
      expect(_checked(t), [1], reason: 'الأخير يبقى');
      await t.tap(find.text('إرسال تلقائي'));
      await t.pumpAndSettle();
      expect([out?.phone, out?.phones], [_second, [_second]]);
      await simDrain(t);
    });

    testWidgets('بدأ المستدعي على «الرقم الثاني» (الخادم اختاره) ⇒ هو وحده معلَّم، والرقم بصيغته المحلّيّة', (t) async {
      ManualWaChoice? out;
      await show(t, (c) => out = c,
          phone: '9647801234567', targets: const [WaTarget(_first), WaTarget('9647801234567', second: true)]);
      expect(_checked(t), [1]);
      expect(find.text(_second), findsOneWidget, reason: '9647… يُعرض 07…');
      await t.tap(find.text('إرسال تلقائي'));
      await t.pumpAndSettle();
      expect(out?.phones, ['9647801234567'], reason: 'يُرسل كما اختاره الخادم');
      await simDrain(t);
    });

    testWidgets('رقمٌ واحد هو الثاني: «إلى الرقم الثاني: 0780…»', (t) async {
      ManualWaChoice? out;
      await show(t, (c) => out = c, phone: _second, targets: const [WaTarget(_second, second: true)]);
      expect(find.text('أرسل إلى'), findsNothing);
      expect(_toLine(t), 'إلى الرقم الثاني: $_second');
      await t.tap(find.text('إرسال تلقائي'));
      await t.pumpAndSettle();
      expect([out?.phone, out?.phones], [_second, [_second]]);
      await simDrain(t);
    });

    testWidgets('بلا أرقام (رسائل المدراء وغيرها): «إلى:» كما كان بصيغةٍ محلّيّة، والاختيار بلا رقم', (t) async {
      ManualWaChoice? out;
      await show(t, (c) => out = c, phone: '9647701234567');
      expect(find.text('أرسل إلى'), findsNothing);
      expect(_toLine(t), 'إلى: $_first');
      await t.tap(find.text('إرسال تلقائي'));
      await t.pumpAndSettle();
      expect([out?.confirmed, out?.phone, out?.phones], [true, null, isEmpty]);
      expect(out!.sendTo('9647701234567'), ['9647701234567']);
      await simDrain(t);
    });

    testWidgets('لافتة الحظر لأخطر المعلَّمين ومن هو: الأوّل ليس على واتساب ⇒ «الرقم الأوّل: …»، شيله ⇒ تزول، وأعده ⇒ بلا سؤالٍ ثالث', (t) async {
      server.on('POST', _risk, (o) {
        final p = ((o.data as Map)['phones'] as List).single.toString();
        final dead = waPhone(p) == '9647701234567';
        return SimReply(200, {
          'success': true,
          'risks': {
            waPhone(p): {'tier': dead ? 'confirm' : 'safe', 'dead': dead, 'ignored': 0},
          },
        });
      });
      await show(t, (_) {}, phone: _first, targets: const [WaTarget(_first), WaTarget(_second, second: true)]);
      await t.pumpAndSettle();
      expect(find.text(_danger), findsOneWidget);
      expect(find.textContaining('الرقم الأوّل: هذا الرقم لا يستقبل رسائلك'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('wa-target-0')));
      await t.pumpAndSettle();
      expect(find.text(_danger), findsNothing, reason: 'الثاني وحده يستقبل');
      await t.tap(find.byKey(const ValueKey('wa-target-0')));
      await t.pumpAndSettle();
      expect(find.text(_danger), findsOneWidget);
      expect(server.calls('POST', _risk), hasLength(2), reason: 'سؤالٌ لكلّ رقمٍ مرّةً واحدة');
      await t.tap(find.byIcon(LucideIcons.x300));
      await t.pumpAndSettle();
      await simDrain(t);
    });

    testWidgets('اليدويّ: النصّ حقلٌ يُعدَّل، و«النصّ الأصليّ» يعيده، والمعدَّل يعود؛ والتلقائيّ يرسل الأصل ويقولها', (t) async {
      ManualWaChoice? out;
      await show(t, (c) => out = c, phone: _first, targets: const [WaTarget(_first)]);
      expect(find.byKey(const ValueKey('wa-preview-edit')), findsNothing, reason: 'التلقائيّ: معاينةٌ لا حقل');
      await t.tap(find.text('وضع تلقائي'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('wa-preview-edit')), findsOneWidget);
      expect(find.byKey(const ValueKey('wa-edit-reset')), findsNothing);
      await t.enterText(find.byKey(const ValueKey('wa-preview-edit')), 'مرحباً علي، باقي عليك ٥٠٠٠ — سدّدها اليوم');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('wa-edit-reset')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('wa-edit-reset')));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(find.byKey(const ValueKey('wa-preview-edit'))).controller!.text, 'مرحباً علي حسن، عليك دين');
      await t.enterText(find.byKey(const ValueKey('wa-preview-edit')), 'نصٌّ كتبه الوكيل');
      await t.pumpAndSettle();
      // بدّل للتلقائيّ: المعاينة بالأصل وسطرٌ يقول إنّ التعديل لليدويّ وحده
      await t.tap(find.text('وضع يدوي'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('wa-preview-edit')), findsNothing);
      expect(find.byKey(const ValueKey('wa-edit-auto-note')), findsOneWidget);
      await t.tap(find.text('وضع تلقائي'));
      await t.pumpAndSettle();
      await t.tap(find.text('افتح واتسابي'));
      await t.pumpAndSettle();
      expect([out?.manualMode, out?.message], [true, 'نصٌّ كتبه الوكيل']);
      await simDrain(t);
    });

    testWidgets('اليدويّ بنصٍّ فارغ ⇒ الزرّ معطَّل؛ وبلا تعديل ⇒ message فارغة (النصّ كما عاينه)', (t) async {
      ManualWaPrefs.enabled.value = true;
      ManualWaChoice? out;
      await show(t, (c) => out = c, phone: _first, targets: const [WaTarget(_first)]);
      await t.enterText(find.byKey(const ValueKey('wa-preview-edit')), '   ');
      await t.pumpAndSettle();
      final btn = t.widget<ButtonStyleButton>(find.ancestor(of: find.text('افتح واتسابي'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)));
      expect(btn.onPressed, isNull);
      await t.tap(find.byKey(const ValueKey('wa-edit-reset')));
      await t.pumpAndSettle();
      await t.tap(find.text('افتح واتسابي'));
      await t.pumpAndSettle();
      expect([out?.manualMode, out?.message], [true, null]);
      await simDrain(t);
    });
  });

  group('أزرار الكارت (sendTemplateWithPreview)', () {
    setUp(() {
      server.reply('GET', '/api/whatsapp/templates/2', 200, {
        'success': true,
        'templates': [
          {'template_type': 'debt_reminder', 'is_active': 1, 'message_content': 'مرحباً {firstname}، عليك دين', 'default_channel': 'auto'},
        ],
      });
      server.reply('POST', _send, 200, {'success': true, 'channel': 'whatsapp', 'message': 'تم إرسال الرسالة بنجاح'});
    });

    Future<WhatsSendResult?> card(WidgetTester t, Subscriber sub, {int? pick, String button = 'إرسال تلقائي'}) async {
      WhatsSendResult? out;
      await pumpSim(t, _v,
          home: (_) => simLauncher(
              (ctx) async => out = await WhatsAppApi.sendTemplateWithPreview(context: ctx, sub: sub, templateType: 'debt_reminder')));
      await t.tap(find.text(simOpenLabel));
      await settleReal(t);
      if (pick != null) {
        await t.tap(find.byKey(ValueKey('wa-target-$pick')));
        await t.pumpAndSettle();
      }
      await t.tap(find.text(button));
      await settleReal(t);
      return out;
    }

    testWidgets('القالب عُدّل (من الموقع أو جهازٍ آخر) بين إرسالين ⇒ الثاني بنصّه الجديد لا كاش الـ١٠ دقائق؛ وتعذّر جلبه ⇒ آخر نسخة', (t) async {
      contacts(null);
      await card(t, _sub());
      expect(server.bodies('POST', _send).last['message'], contains('عليك دين'));
      server.reply('GET', '/api/whatsapp/templates/2', 200, {
        'success': true,
        'templates': [
          {'template_type': 'debt_reminder', 'is_active': 1, 'message_content': 'نصٌّ جديد {firstname} — سدّد دينك', 'default_channel': 'auto'},
        ],
      });
      await card(t, _sub());
      expect(server.bodies('POST', _send).last['message'], contains('سدّد دينك'), reason: 'ما حُفظ الآن هو ما يُرسل');
      server.reply('GET', '/api/whatsapp/templates/2', 500, {'success': false});
      final r = await card(t, _sub());
      expect(r?.ok, isTrue, reason: 'تعذّر الجلب ⇒ آخر نسخةٍ معنا لا «تعذّر جلب القوالب»');
      expect(server.bodies('POST', _send).last['message'], contains('سدّد دينك'));
      await simDrain(t);
    });

    testWidgets('برقمين، شيل الأوّل ⇒ الخادم يرسل للثاني وحده (بسلسلته كما كان)', (t) async {
      contacts(_second);
      final r = await card(t, _sub(), pick: 0);
      expect(r?.ok, isTrue);
      final b = server.bodies('POST', _send).single;
      expect([b['to'], b['sas4Idx'], b['intent']], [_second, '900004', 'debt_reminder']);
      expect(b.containsKey('contactsChain'), isFalse, reason: 'إن لم يكن على واتساب: سلسلة الخادم (تلغرامه ثمّ تطبيقه)');
      await simDrain(t);
    });

    testWidgets('برقمين، شيل الثاني ⇒ رقمه وحده كما كان', (t) async {
      contacts(_second);
      await card(t, _sub(), pick: 1);
      final b = server.bodies('POST', _send).single;
      expect([b['to'], b.containsKey('contactsChain')], [_first, false]);
      await simDrain(t);
    });

    testWidgets('برقمين بلا تغيير: الاثنان معاً — رسالةٌ لكلٍّ بلا سلسلة الخادم (لا تصل الثاني مرّتين)', (t) async {
      contacts(_second);
      final r = await card(t, _sub());
      expect([r?.ok, r?.message], [true, 'أُرسلت للرقمين']);
      final bodies = server.bodies('POST', _send);
      expect([for (final b in bodies) b['to']], [_first, _second]);
      expect([for (final b in bodies) b['contactsChain']], [false, false]);
      expect([for (final b in bodies) b['message']], everyElement(contains('عليك دين')));
      await simDrain(t);
    });

    testWidgets('برقمين: الأوّل وصل والثاني تعذّر ⇒ نجاحٌ يقول لمن تعذّرت', (t) async {
      contacts(_second);
      server.on('POST', _send, (o) => (o.data as Map)['to'] == _second
          ? const SimReply(200, {'success': false, 'message': 'الرقم ليس على واتساب'})
          : const SimReply(200, {'success': true, 'channel': 'whatsapp'}));
      final r = await card(t, _sub());
      expect(r?.ok, isTrue);
      expect(r?.message, 'أُرسلت لـالرقم الأوّل — وتعذّرت لـالرقم الثاني: الرقم ليس على واتساب');
      await simDrain(t);
    });

    testWidgets('بلا رقمٍ بالشركة وله ثانٍ: ورقة المعاينة (لا سؤال التطبيق) وإليه', (t) async {
      contacts(_second);
      final r = await card(t, _sub(phone: ''));
      expect(r?.ok, isTrue);
      expect(server.bodies('POST', _send).single['to'], _second);
      await simDrain(t);
    });

    testWidgets('بلا رقمٍ ولا ثانٍ: سؤال التطبيق كما كان', (t) async {
      contacts(null);
      await pumpSim(t, _v,
          home: (_) => simLauncher((ctx) =>
              unawaited(WhatsAppApi.sendTemplateWithPreview(context: ctx, sub: _sub(phone: ''), templateType: 'debt_reminder'))));
      await t.tap(find.text(simOpenLabel));
      await settleReal(t);
      expect(find.byKey(const ValueKey('no-phone-app-confirm')), findsOneWidget);
      expect(find.text('أرسل إلى'), findsNothing);
      await t.tap(find.text('إلغاء'));
      await settleReal(t);
      expect(server.calls('POST', _send), isEmpty);
      await simDrain(t);
    });

    testWidgets('«افتح واتسابي»: يفتح محادثة المختار، ونسخة التطبيق للخادم بلا «الرقم الثاني» (لا تتكرّر له)', (t) async {
      final fake = _FakeLauncher();
      final saved = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = fake;
      addTearDown(() => UrlLauncherPlatform.instance = saved);
      ManualWaPrefs.enabled.value = true;
      contacts(_second);
      final r = await card(t, _sub(), pick: 0, button: 'افتح واتسابي');
      expect(r?.ok, isTrue);
      expect(Uri.parse(fake.launched.single).queryParameters['phone'], '9647801234567');
      final b = server.bodies('POST', _send).single;
      expect([b['to'], b['contactsChain'], b['sas4Idx']], ['', false, '900004']);
      await simDrain(t);
    });
  });

  group('رسالة العمليّة (handleWaPreviewAfterOp)', () {
    const preview = WaPreview(phone: '9647801234567', message: 'تم تفعيل اشتراكك', intent: 'activation_notice');

    Future<bool?> op(WidgetTester t, {int? pick}) async {
      bool? out;
      await pumpSim(t, _v,
          home: (_) => simLauncher((ctx) async =>
              out = await handleWaPreviewAfterOp(context: ctx, preview: preview, opTitle: 'تأكيد التفعيل', sub: _sub())));
      await t.tap(find.text(simOpenLabel));
      await settleReal(t);
      if (pick != null) {
        await t.tap(find.byKey(ValueKey('wa-target-$pick')));
        await t.pumpAndSettle();
      }
      await t.tap(find.text('إرسال تلقائي'));
      await settleReal(t);
      return out;
    }

    testWidgets('الخادم أخذ الثاني (رقمه ليس على واتساب) ⇒ الورقة عليه ويُرسل إليه', (t) async {
      contacts(_second);
      server.reply('POST', _send, 200, {'success': true, 'channel': 'whatsapp'});
      expect(await op(t), isTrue);
      final b = server.bodies('POST', _send).single;
      expect([b['to'], b['intent'], b['message']], ['9647801234567', 'activation_notice', 'تم تفعيل اشتراكك']);
      await simDrain(t);
    });

    testWidgets('وعلّم رقمه معه ⇒ للاثنين بالنصّ نفسه، لكلٍّ بلا سلسلة الخادم', (t) async {
      contacts(_second);
      server.reply('POST', _send, 200, {'success': true, 'channel': 'whatsapp'});
      expect(await op(t, pick: 0), isTrue);
      final bodies = server.bodies('POST', _send);
      expect([for (final b in bodies) b['to']], [_first, '9647801234567']);
      expect([for (final b in bodies) b['message']], everyElement('تم تفعيل اشتراكك'));
      expect([for (final b in bodies) b['contactsChain']], [false, false]);
      await simDrain(t);
    });
  });

  testWidgets('«تنبيه المشترك»: «الرقم الثاني» ⇒ send-message إليه بالواتساب', (t) async {
    contacts(_second);
    server.reply('GET', '/api/v2/connection-alerts/settings', 200,
        {'success': true, 'data': {'enabled': true, 'fiber_rx_dbm': -27, 'name_mode': 'name'}});
    server.reply('GET', '/api/whatsapp/templates/2', 200, {'success': true, 'templates': []});
    server.reply('POST', _send, 200, {'success': true, 'channel': 'whatsapp'});
    ConnectionAlertSettings.resetCompanies();
    DeviceProbeApi.debugRunProbe = (ip) async => DeviceHealthSnapshot(
          kind: DeviceKind.ont,
          ip: ip,
          ont: const OntOpticalInfo(txPower: '2.0', rxPower: '-30.5', voltage: '3300', temperature: '48', bias: '10', sendStatus: ''),
        );
    await pumpSim(t, _v,
        home: (_) => simLauncher(
            (ctx) => unawaited(showConnectionAlertFlow(ctx, _sub().copyWithOnline(online: true, ip: '10.9.0.9')))));
    await t.tap(find.text(simOpenLabel));
    await settleReal(t, rounds: 10);
    expect(find.text('أرسل إلى'), findsOneWidget);
    expect(_checked(t), [0, 1], reason: 'الاثنان معاً من البداية');
    await t.tap(find.byKey(const ValueKey('wa-target-0')));
    await t.pumpAndSettle();
    await t.tap(find.text('إرسال تلقائي'));
    await settleReal(t, rounds: 8);
    final b = server.bodies('POST', _send).single;
    expect([b['to'], b['intent'], b['forceChannel']], [_second, 'connection_alert', 'whatsapp']);
    await simDrain(t);
  });

  testWidgets('رمز QR: «الرقم الثاني» ⇒ send-media إليه', (t) async {
    contacts(_second);
    server.reply('POST', '/api/v2/subscribers/900004/portal-qr-token', 200,
        {'success': true, 'data': {'linkUrl': 'https://pro.example/mysub/q/abc', 'expiresAt': '2026-11-10T10:00:00Z'}});
    server.reply('POST', '/api/whatsapp/send-media', 200, {'success': true, 'channel': 'whatsapp'});
    await pumpSim(t, _v, home: (_) => simLauncher((ctx) => unawaited(showQrLoginSheet(ctx, _sub()))));
    await t.tap(find.text(simOpenLabel));
    await settleReal(t, rounds: 10);
    final send = find.text('qr_login.send_wa'.tr());
    await t.ensureVisible(send);
    await t.pump();
    await t.tap(send);
    await settleReal(t);
    // زرّ «إرسال بواتساب» يدور ما دامت الورقة مفتوحة ⇒ إطاراتٌ معدودة لا pumpAndSettle
    expect(_checked(t), [0, 1]);
    await t.tap(find.byKey(const ValueKey('wa-target-0')));
    await t.pump(const Duration(milliseconds: 300));
    expect(_checked(t), [1]);
    await t.tap(find.text('إرسال تلقائي'));
    await settleReal(t, rounds: 10);
    expect(server.bodies('POST', '/api/whatsapp/send-media').single['to'], _second);
    await simDrain(t);
  });

  /// كلّ ورقة معاينةٍ لرسالةٍ إلى مشتركٍ تأخذ أرقامه — ورقةٌ جديدة بلا `targets:` تُسقط هذا قبل أن تصل وكيلاً. رسائل المدراء وحدها
  /// بلا (ليس لهم «واتسابٌ ثانٍ»).
  test('🚨 حارس: كلّ ورقة معاينةٍ لمشتركٍ تعرض أرقامه (targets:) والمُرسَل هم المختارون (choice.sendTo)', () {
    final calls = <String>{};
    final missing = <String>{};
    final noChoice = <String>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final src = f.readAsStringSync();
      for (final m in RegExp(r'showManualWaPreviewSheet\(').allMatches(src)) {
        if (src.substring(0, m.start).trimRight().endsWith('Future<ManualWaChoice?>')) continue; // التعريف نفسه
        calls.add(f.path);
        if (!_callAt(src, m.start).contains('targets:')) missing.add(f.path);
        if (!src.contains('choice.sendTo(')) noChoice.add(f.path);
      }
    }
    expect(calls, containsAll(<String>{
      'lib/api/whatsapp_api.dart',
      'lib/services/manual_wa_sender.dart',
      'lib/screens/subscribers/connection_alert_flow.dart',
      'lib/screens/subscribers/sheets/qr_login_sheet.dart',
    }), reason: 'الحارس لم يجد الأوراق (تغيّر شكلها؟): $calls');
    expect(missing, {'lib/screens/managers/sheets/send_info_sheet.dart'}, reason: 'أوراقٌ لمشتركين بلا أرقامه: $missing');
    expect(noChoice, {'lib/screens/managers/sheets/send_info_sheet.dart'}, reason: 'يُرسل لغير المختار: $noChoice');
  });

  group('«رقم الإرسال» (١٠ ديسمبر) — الثاني رقم الإرسال', () {
    void contactsP(String wa2) =>
        server.reply('GET', _contacts, 200, {'success': true, 'enabled': true, 'contact': {'wa_phone2': wa2, 'send_to': 'wa2'}});

    testWidgets('of/forPreview: الثاني primary — وخادمٌ أقدم اختار رقمه بالشركة ⇒ الثاني primary كذلك؛ بلا send_to كما كان', (t) async {
      contactsP(_second);
      expect(await real(t, () => WaTargets.of(_sub(), _first)), const [WaTarget(_first), WaTarget(_second, second: true, primary: true)]);
      expect(await real(t, () => WaTargets.forPreview(_sub(), '9647701234567')),
          const [WaTarget('9647701234567'), WaTarget(_second, second: true, primary: true)]);
      expect(await real(t, () => WaTargets.forPreview(_sub(), '9647801234567')),
          const [WaTarget(_first), WaTarget('9647801234567', second: true, primary: true)]);
      WaTargets.reset();
      contacts(_second);
      expect(await real(t, () => WaTargets.of(_sub(), _first)), const [WaTarget(_first), WaTarget(_second, second: true)]);
    });

    testWidgets('الورقة: تبدأ على «رقم الإرسال» وحده بوسميه، والأوّل يُعلَّم صراحةً إن أراده الوكيل', (t) async {
      ManualWaChoice? out;
      await pumpSim(t, _v,
          home: (_) => simLauncher((ctx) async => out = await showManualWaPreviewSheet(ctx,
              title: 'تذكير بالدين', phone: _first, messagePreview: 'مرحباً علي حسن، عليك دين',
              targets: const [WaTarget(_first), WaTarget(_second, second: true, primary: true)])));
      await simOpen(t);
      expect(_checked(t), [1], reason: 'رقم الإرسال وحده');
      expect(find.byKey(const ValueKey('send-tag-send')), findsOneWidget);
      expect(find.byKey(const ValueKey('send-tag-ignored')), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.text('إرسال تلقائي'));
      await t.pumpAndSettle();
      expect([out?.phone, out?.phones], [_second, [_second]]);
      await simDrain(t);
    });
  });
}
