// «إرسال رسالة واتساب» (المالك ٣٠ نوفمبر: «بزر إرسال المعلومات نغيره نسميه مثل إرسال رسالة واتساب. ويختار الوكيل الرسالة اللي يريدها،
// مثل رسالة تفعيل، رسالة تذكير دين، رسالة تمديد، رسالة انتهاء… الواتساب ينفصل فيريد… يدز له يدوي» + «معلم عليهم اثنيناتهم» + «بوضع اليدوي
// اعطي الوكيل امكانيه يعدل بالرساله كتابه»). يُفحص هنا: الزرّ بكرت المشترك، القائمة وحالات قوالبها، «إشعار التمديد» بقالبه 'renewal'
// ورسالة extension_notice، اليدويّ للرقمين بالترتيب، النصّ المعدَّل ونسخة التطبيق بلا كلمة السرّ، وتعبئة القالب من الكارت.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:rad_mysvcs/api/subscriber_contacts_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/api/whatsapp_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/wa_message_picker_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/manual_wa_prefs.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/services/wa_targets.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'sim_el/sim_harness.dart';

const _v = SimVariant(390, dark: false);
const _contacts = SubscriberContactsApi.path;
const _send = '/api/whatsapp/send-message';
const _templates = '/api/whatsapp/templates/2';
const _first = '07701234567';
const _second = '07801234567';

Subscriber _sub({String notes = '0'}) => Subscriber.fromJson({
      'idx': '900004',
      'username': 'ali.hasan',
      'firstname': 'علي حسن',
      'phone': _first,
      'profile_name': 'Economy',
      'profile_id': 7,
      'expiration': '2026-12-20 18:00:00',
      'remaining_days': 17,
      'enabled': 1,
      'notes': notes,
    });

Map<String, dynamic> _tpl(String type, String body, {bool active = true}) =>
    {'template_type': type, 'is_active': active ? 1 : 0, 'message_content': body, 'default_channel': 'auto'};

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

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@m'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    WhatsAppApi.clearCaches();
    SubscribersApi.clearAllCaches();
    WaTargets.reset();
    ManualWaPrefs.enabled.value = false;
  });

  tearDown(() {
    PermissionsService.debugReset();
    WaTargets.reset();
    ManualWaPrefs.enabled.value = false;
  });

  void contacts(String? wa2) =>
      server.reply('GET', _contacts, 200, {'success': true, 'enabled': true, 'contact': wa2 == null ? null : {'wa_phone2': wa2}});

  /// وقتٌ حقيقيّ لطلبات الخادم الوهميّ وإطاراتٌ بينها.
  Future<void> settleReal(WidgetTester t, {int rounds = 6}) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  _FakeLauncher fakeLauncher() {
    final fake = _FakeLauncher();
    final saved = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = fake;
    addTearDown(() => UrlLauncherPlatform.instance = saved);
    return fake;
  }

  String launchedText(String url) => Uri.parse(url).queryParameters['text'] ?? '';
  String launchedPhone(String url) => Uri.parse(url).queryParameters['phone'] ?? '';

  group('القائمة', () {
    Future<WaMessageKind?> pick(WidgetTester t, Subscriber sub, {String? tap}) async {
      WaMessageKind? out;
      await pumpSim(t, _v, home: (_) => simLauncher((ctx) async => out = await showWaMessagePicker(ctx, sub)));
      await t.tap(find.text(simOpenLabel));
      await settleReal(t);
      if (tap != null) {
        await t.tap(find.text(tap));
        await t.pumpAndSettle();
      }
      return out;
    }

    testWidgets('ستّ رسائل بأسماء «قوالب الواتساب»، وكلٌّ بحالة قالبها؛ «إشعار التمديد» قالبه renewal ورسالته extension_notice', (t) async {
      server.reply('GET', _templates, 200, {
        'success': true,
        'templates': [
          _tpl('subscriber_info', 'معلوماتك'),
          _tpl('activation_notice', 'تم التفعيل'),
          _tpl('renewal', 'تم التمديد'),
          _tpl('expiry_warning', 'قرب الانتهاء', active: false),
        ],
      });
      final out = await pick(t, _sub(notes: '-35000'), tap: 'إشعار التمديد');
      expect([out?.template, out?.intent, out?.label], ['renewal', 'extension_notice', 'إشعار التمديد']);
      await simDrain(t);
    });

    testWidgets('الحالات: معطَّل ⇒ «فعّله»، بلا قالب ⇒ «أضفه»، بلا دين ⇒ «ما عليه دين» — ولا تُختار', (t) async {
      server.reply('GET', _templates, 200, {
        'success': true,
        'templates': [
          _tpl('subscriber_info', 'معلوماتك'),
          _tpl('debt_reminder', 'عليك دين'),
          _tpl('expiry_warning', 'قرب الانتهاء', active: false),
        ],
      });
      await pick(t, _sub());
      for (final k in kWaMessageKinds) {
        expect(find.text(k.label), findsOneWidget, reason: k.label);
      }
      expect(find.text('ليس عليه دين'), findsOneWidget);
      expect(find.text('قالبها معطَّل — فعّله من «قوالب الرسائل»'), findsOneWidget);
      expect(find.text('لا قالب لها — أضفه من «قوالب الرسائل»'), findsNWidgets(3), reason: 'التفعيل والتمديد والانتهاء');
      // المعطَّلة لا تُغلق القائمة
      await t.tap(find.text('تذكير الدين'));
      await t.pumpAndSettle();
      expect(find.text('إرسال رسالة واتساب'), findsOneWidget);
      await t.tap(find.text('معلومات المشترك'));
      await t.pumpAndSettle();
      expect(find.text('إرسال رسالة واتساب'), findsNothing);
      await simDrain(t);
    });

    testWidgets('تعذّرت قراءة القوالب ⇒ كلّها متاحة (الإرسال يقول السبب إن لزم)، إلّا تذكير دينٍ بلا دين', (t) async {
      server.reply('GET', _templates, 500, {'success': false});
      await pick(t, _sub());
      expect(find.textContaining('«قوالب الرسائل»'), findsNothing);
      expect(find.text('ليس عليه دين'), findsOneWidget);
      await simDrain(t);
    });
  });

  group('كرت المشترك', () {
    const v = SimVariant(430, dark: false);

    Future<void> openMoreAndPick(WidgetTester t) async {
      await pumpSim(t, v, home: (_) => SubscriberDetailScreen(sub: _sub(notes: '-35000')), settle: false);
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      await t.tap(find.text('المزيد'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      final btn = find.byKey(const ValueKey('sub-send-wa-message'));
      await t.scrollUntilVisible(btn, 200,
          scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
      await t.pump();
      expect(find.text('إرسال رسالة واتساب'), findsOneWidget);
      expect(find.text('إرسال المعلومات'), findsNothing, reason: 'الاسم الجديد مكانه');
      await t.tap(btn);
      await settleReal(t);
    }

    testWidgets('«إرسال رسالة واتساب» ⇒ القائمة ⇒ «إشعار التمديد» ⇒ المعاينة ⇒ الخادم بقالب renewal ورسالة extension_notice', (t) async {
      contacts(null);
      server.reply('GET', _templates, 200, {
        'success': true,
        'templates': [_tpl('renewal', 'مرحباً {firstname}، تم تمديد اشتراكك حتى {expiry_date}')],
      });
      server.reply('POST', _send, 200, {'success': true, 'channel': 'whatsapp'});
      await openMoreAndPick(t);
      await t.tap(find.text('إشعار التمديد'));
      await settleReal(t);
      expect(find.text('إرسال تلقائي'), findsOneWidget, reason: 'ورقة المعاينة');
      await t.tap(find.text('إرسال تلقائي'));
      await settleReal(t);
      final b = server.bodies('POST', _send).single;
      expect([b['to'], b['intent']], [_first, 'extension_notice']);
      expect(b['message'], contains('تم تمديد اشتراكك'));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  });

  group('اليدويّ', () {
    testWidgets('الرقمان: واتسابك على الأوّل، ثمّ نافذةٌ تنتظر رجوعك ⇒ «افتح واتسابي» على الثاني؛ ونسخة التطبيق مرّةً واحدة', (t) async {
      final fake = fakeLauncher();
      ManualWaPrefs.enabled.value = true;
      contacts(_second);
      server.reply('GET', _templates, 200, {'success': true, 'templates': [_tpl('debt_reminder', 'مرحباً {firstname}، عليك {debt_amount}')]});
      server.reply('POST', _send, 200, {'success': true, 'channel': 'app'});
      WhatsSendResult? out;
      await pumpSim(t, _v,
          home: (_) => simLauncher((ctx) async =>
              out = await WhatsAppApi.sendTemplateWithPreview(context: ctx, sub: _sub(notes: '-35000'), templateType: 'debt_reminder')));
      await t.tap(find.text(simOpenLabel));
      await settleReal(t);
      await t.tap(find.text('افتح واتسابي'));
      await settleReal(t);
      expect(fake.launched, hasLength(1));
      expect(launchedPhone(fake.launched.single), '9647701234567');
      expect(find.byKey(const ValueKey('wa-next-number')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('wa-next-open')));
      await settleReal(t);
      expect(fake.launched, hasLength(2));
      expect(launchedPhone(fake.launched.last), '9647801234567');
      expect(launchedText(fake.launched.last), launchedText(fake.launched.first), reason: 'النصّ نفسه للرقمين');
      expect(out?.ok, isTrue);
      final copies = server.bodies('POST', _send);
      expect(copies, hasLength(1), reason: 'نسخة التطبيق وحدها');
      expect([copies.single['to'], copies.single['contactsChain']], ['', false]);
      await simDrain(t);
    });

    testWidgets('«إغلاق» بعد الأوّل ⇒ لا يُفتح الثاني', (t) async {
      final fake = fakeLauncher();
      ManualWaPrefs.enabled.value = true;
      contacts(_second);
      server.reply('GET', _templates, 200, {'success': true, 'templates': [_tpl('debt_reminder', 'عليك دين')]});
      server.reply('POST', _send, 200, {'success': true, 'channel': 'app'});
      await pumpSim(t, _v,
          home: (_) => simLauncher((ctx) async =>
              await WhatsAppApi.sendTemplateWithPreview(context: ctx, sub: _sub(notes: '-35000'), templateType: 'debt_reminder')));
      await t.tap(find.text(simOpenLabel));
      await settleReal(t);
      await t.tap(find.text('افتح واتسابي'));
      await settleReal(t);
      await t.tap(find.text('إغلاق'));
      await settleReal(t);
      expect(fake.launched, hasLength(1));
      await simDrain(t);
    });

    testWidgets('النصّ المعدَّل: واتسابك بنصّ الوكيل، ونسخة التطبيق بنصّه بلا سطر كلمة السرّ', (t) async {
      final fake = fakeLauncher();
      ManualWaPrefs.enabled.value = true;
      contacts(null);
      server.reply('GET', _templates, 200, {
        'success': true,
        'templates': [_tpl('debt_reminder', 'مرحباً {firstname}\nالباسورد: {password}\nعليك {debt_amount}')],
      });
      server.reply('GET', '/api/v2/subscribers/900004/password', 200, {'success': true, 'data': {'password': 'pw7788'}});
      server.reply('POST', _send, 200, {'success': true, 'channel': 'app'});
      await pumpSim(t, _v,
          home: (_) => simLauncher((ctx) async =>
              await WhatsAppApi.sendTemplateWithPreview(context: ctx, sub: _sub(notes: '-35000'), templateType: 'debt_reminder')));
      await t.tap(find.text(simOpenLabel));
      await settleReal(t);
      final field = t.widget<TextField>(find.byKey(const ValueKey('wa-preview-edit')));
      expect(field.controller!.text, contains('الباسورد: pw7788'), reason: 'المعاينة بالكلمة كاليدويّ');
      const edited = 'مرحباً علي\nالباسورد: pw7788\nسدّد اليوم رجاءً';
      await t.enterText(find.byKey(const ValueKey('wa-preview-edit')), edited);
      await t.pumpAndSettle();
      await t.tap(find.text('افتح واتسابي'));
      await settleReal(t);
      expect(launchedText(fake.launched.single), edited);
      final copy = server.bodies('POST', _send).single;
      expect(copy['to'], '');
      expect(copy['message'], 'مرحباً علي\nسدّد اليوم رجاءً', reason: 'المعدَّل بلا سطر الكلمة');
      await simDrain(t);
    });
  });

  // «معلومات الوكيل» (١١ ديسمبر — المالك: «تاكد من بقية المتغيرات هم»): المعاينة واليدويّ كانا يُريان {contact} حرفيّاً
  group('معلومات الوكيل من الكارت', () {
    const agentInfo = '/api/v2/whatsapp/templates/agent-info';
    const tplBody = 'مرحباً {firstname}، تم تفعيل اشتراكك\n\n{contact}';

    testWidgets('اليدويّ: {contact} بقيم الحساب كما يملؤها الخادم — لا متغيّر حرفيّاً', (t) async {
      final fake = fakeLauncher();
      ManualWaPrefs.enabled.value = true;
      contacts(null);
      server.reply('GET', _templates, 200, {'success': true, 'templates': [_tpl('activation_notice', tplBody)]});
      server.reply('GET', agentInfo, 200, {
        'success': true,
        'data': {
          'available': {'portal': false, 'pay': false, 'contact': true},
          'portal': {'enabled': true, 'code': null, 'qr_only': false, 'text': null},
          'pay': {'zaincash': null, 'master': null, 'note': null, 'text': null},
          'contact': {'phone': '07701234567', 'whatsapp': null, 'telegram': null, 'text': '📞 للتواصل:\nهاتف: 07701234567'},
        },
      });
      server.reply('POST', _send, 200, {'success': true, 'channel': 'app'});
      await pumpSim(t, _v,
          home: (_) => simLauncher((ctx) async =>
              await WhatsAppApi.sendTemplateWithPreview(context: ctx, sub: _sub(), templateType: 'activation_notice')));
      await t.tap(find.text(simOpenLabel));
      await settleReal(t);
      await t.tap(find.text('افتح واتسابي'));
      await settleReal(t);
      expect(launchedText(fake.launched.single), 'مرحباً علي حسن، تم تفعيل اشتراكك\n\n📞 للتواصل:\nهاتف: 07701234567');
      await simDrain(t);
    });

    testWidgets('تعذّرت قراءتها: التلقائيّ يرسل المتغيّر فيملؤه الخادم، واليدويّ يحذف سطره', (t) async {
      contacts(null);
      server.reply('GET', _templates, 200, {'success': true, 'templates': [_tpl('activation_notice', tplBody)]});
      server.reply('GET', agentInfo, 403, {'success': false, 'message': 'لا صلاحيّة'});
      server.reply('POST', _send, 200, {'success': true, 'channel': 'whatsapp'});
      await pumpSim(t, _v,
          home: (_) => simLauncher((ctx) async =>
              await WhatsAppApi.sendTemplateWithPreview(context: ctx, sub: _sub(), templateType: 'activation_notice')));
      await t.tap(find.text(simOpenLabel));
      await settleReal(t);
      await t.tap(find.text('إرسال تلقائي'));
      await settleReal(t);
      expect(server.bodies('POST', _send).single['message'], 'مرحباً علي حسن، تم تفعيل اشتراكك\n\n{contact}');
      await simDrain(t);

      final fake = fakeLauncher();
      ManualWaPrefs.enabled.value = true;
      await pumpSim(t, _v,
          home: (_) => simLauncher((ctx) async =>
              await WhatsAppApi.sendTemplateWithPreview(context: ctx, sub: _sub(), templateType: 'activation_notice')));
      await t.tap(find.text(simOpenLabel));
      await settleReal(t);
      await t.tap(find.text('افتح واتسابي'));
      await settleReal(t);
      expect(launchedText(fake.launched.single), 'مرحباً علي حسن، تم تفعيل اشتراكك');
      await simDrain(t);
    });
  });

  group('تعبئة القالب من الكارت', () {
    test('{has_debt} و{balance} كالخادم؛ وسطور العمليّة (المدفوع، تاريخ التسديد/التفعيل، مبلغ الحركة) تُحذف لا «0»', () {
      final text = WhatsAppApi.renderForSubscriber(
        'مرحباً {firstname}\nعليه دين: {has_debt}\nالرصيد: {balance}\n💵 المبلغ المدفوع: {paid_amount}\n📅 {activation_date}\n'
        'تاريخ الدفع: {payment_date}\nالمبلغ: {amount}\nالباقة: {package_name}',
        _sub(notes: '-35000'),
      );
      expect(text, 'مرحباً علي حسن\nعليه دين: نعم\nالرصيد: 35,000 IQD\nالباقة: Economy');
      expect(WhatsAppApi.renderForSubscriber('عليه دين: {has_debt}', _sub()), 'عليه دين: لا');
    });

    test('dropOpLines: نصٌّ لم يبقَ منه شيء يبقى كما هو؛ وبلا متغيّراتها لا يُمسّ', () {
      expect(WhatsAppApi.dropOpLines('المدفوع: {paid_amount}'), 'المدفوع: {paid_amount}');
      expect(WhatsAppApi.dropOpLines('سطر\n\nآخر'), 'سطر\n\nآخر');
      expect(WhatsAppApi.dropOpLines('أ\n{amount}\n\n\nب'), 'أ\n\nب');
    });

    test('withoutPassword: أسطر الكلمة تُحذف، و«{password}» الحرفيّ يتبع قاعدته، وبلا كلمة لا يُمسّ', () {
      expect(WhatsAppApi.withoutPassword('أ\nالباسورد: pw7788\nب', 'pw7788'), 'أ\nب');
      expect(WhatsAppApi.withoutPassword('أ\nالباسورد: {password}\nب', null), 'أ\nب');
      expect(WhatsAppApi.withoutPassword('أ\nب', 'pw7788'), 'أ\nب');
      expect(WhatsAppApi.withoutPassword('أ\nب', null), 'أ\nب');
    });
  });
}
