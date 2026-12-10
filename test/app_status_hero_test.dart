import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/app_status_api.dart';
import 'package:rad_mysvcs/api/device_config_api.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/api/subscriber_contacts_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «حالة تطبيق المشترك» رمزاً ببطاقة الهويّة (المالك ١٠ ديسمبر، بلقطة صفحة المشترك: «شنو هذا متصلاق؟ … حاول تقلها اكثر حتى لو
/// تسويها برمز ليش هيج مستهلك مساحه»): لا بطاقة تحت الإجراءات؛ هاتفٌ صغير ونقطة الحال بسطر الهاتف (ولمن لا هاتف له بالتذييل قبل
/// التاريخ)؛ الرقم لا يُقصّ ولا شيء يفيض على ٣٢٠–٤٨٠ بخطّ ١ و١٫٢؛ والمفتاح المطفأ و«كل الشركات» ⇒ لا رمز.
const _path = '/api/v2/portal/app-status';

Subscriber _sub({String phone = '9647765670141', String? companyKey}) => Subscriber.fromJson({
      'idx': '7',
      'username': 'user7',
      'firstname': 'اثير',
      'lastname': 'الركابي',
      'phone': phone,
      'profile_name': '3--Standard',
      'profile_id': 7,
      'expiration': '2026-11-20 14:30:00',
      'online_status': 0,
      'enabled': 1,
      'notes': '-55000',
      'parent_username': 'admin@popq',
      'package_price': 45000,
    }).withCompany(companyKey);

final _hero = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_SubscriberHero');
final _icon = find.byKey(const ValueKey('sub-app-status'));

void main() {
  late SimServer server;
  setUpAll(simSetUpAll);
  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'myservices'});
    SubscribersApi.clearAllCaches();
    DeviceConfigApi.clearAllCaches();
    await DeviceProbeApi.clearAllCaches();
    AppStatusStore.debugReset();
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    server.reply('GET', SubscriberContactsApi.path, 200, {'success': true, 'enabled': true, 'contact': null});
  });
  tearDown(() {
    AppStatusStore.debugReset();
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  Future<void> status(WidgetTester t, {bool enabled = true, String s = 'off'}) async {
    server.reply('GET', _path, 200, {
      'success': true,
      'enabled': enabled,
      'fresh_days': 60,
      if (enabled) ...{
        'summary': {'on': 0, 'off': 1, 'old': 0, 'total': 1, 'android': 1, 'iphone': 0},
        'subscribers': [
          {'co': 'supernet', 'idx': '7', 's': s, 'seen': DateTime.now().millisecondsSinceEpoch - 86400000, 'android': 1, 'iphone': 0, 'label': 'user7'},
        ],
      },
    });
    await t.runAsync(() => AppStatusStore.load(force: true));
  }

  Future<void> open(WidgetTester t, SimVariant v, {Subscriber? sub, double scale = 1.0}) async {
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSim(t, v, home: (_) => SubscriberDetailScreen(sub: sub ?? _sub()), settle: false);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  }

  testWidgets('رمزٌ بسطر الهاتف داخل بطاقة الهويّة — لا بطاقة «تطبيق MyServices» بالصفحة؛ والنقرة تُظهر الحال', (t) async {
    await status(t);
    await open(t, const SimVariant(390, dark: false));
    expect(find.descendant(of: _hero, matching: _icon), findsOneWidget);
    expect(find.text('تطبيق MyServices'), findsNothing, reason: 'البطاقة القديمة أُزيلت');
    expect(find.byKey(const ValueKey('sub-app-dot')), findsOneWidget);
    // بسطر الهاتف نفسه، بعد واتساب (أقصى اليسار بالعربيّ)
    final phone = t.getRect(find.text('9647765670141'));
    final icon = t.getRect(_icon);
    final wa = t.getRect(find.descendant(of: _hero, matching: find.byIcon(Icons.chat_rounded)).first);
    expect((icon.center.dy - phone.center.dy).abs() < 4, isTrue, reason: 'الرمز $icon والرقم $phone');
    expect(icon.right <= wa.left, isTrue, reason: 'بعد واتساب: $icon / $wa');
    await t.tap(_icon);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('تطبيق MyServices: الإشعارات متوقّفة بهاتفه\nفتحه أمس · أندرويد'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    expect(t.takeException(), isNull);
    await close(t);
  });

  for (final w in [320.0, 360.0, 390.0, 480.0]) {
    for (final scale in [1.0, 1.2]) {
      testWidgets('لا قصّ ولا فيضان: عرض ${w.toInt()} × خطّ $scale — الرقم كاملٌ والرمز داخل البطاقة', (t) async {
        await status(t);
        await open(t, SimVariant(w, dark: scale > 1), scale: scale);
        expect(t.takeException(), isNull);
        final f = find.descendant(of: _hero, matching: find.text('9647765670141'));
        expect(f, findsOneWidget);
        final para = t.renderObject<RenderParagraph>(find.descendant(of: f, matching: find.byType(RichText)));
        expect(para.didExceedMaxLines, isFalse, reason: 'الرقم يُقصّ');
        // يصغر ولا يُقصّ: المرسوم (بعد التصغير) كاملٌ بين الاتصال والنسخ، والتصغير لا ينزل عن ٨٥٪
        final drawn = t.getRect(f);
        final shrink = drawn.width / t.getSize(f).width;
        expect(shrink >= 0.85, isTrue, reason: 'صغر كثيراً: $shrink');
        // أيقونات سطر الهاتف نفسه (بطاقة الهويّة فيها نسخٌ آخر لبيانات الدخول)
        final row = find.ancestor(of: f, matching: find.byType(Row)).first;
        final call = t.getRect(find.descendant(of: row, matching: find.byIcon(Icons.call_rounded)));
        final copy = t.getRect(find.descendant(of: row, matching: find.byIcon(Icons.content_copy_rounded)));
        expect(find.descendant(of: row, matching: _icon), findsOneWidget, reason: 'الرمز بسطر الهاتف');
        expect(drawn.right <= call.left + 0.5 && drawn.left >= copy.right - 0.5, isTrue, reason: 'الرقم $drawn بين $copy و$call');
        final hero = t.getRect(_hero);
        final icon = t.getRect(_icon);
        expect(icon.left >= hero.left - 0.5 && icon.right <= hero.right + 0.5, isTrue, reason: '$icon خارج $hero');
        await close(t);
      });
    }
  }

  testWidgets('بلا هاتف: الرمز بالتذييل قبل التاريخ', (t) async {
    await status(t, s: 'on');
    await open(t, const SimVariant(360, dark: false), sub: _sub(phone: ''));
    expect(find.descendant(of: _hero, matching: _icon), findsOneWidget);
    final date = t.getRect(find.text('2026/11/20 14:30'));
    final icon = t.getRect(_icon);
    expect((icon.center.dy - date.center.dy).abs() < 4, isTrue, reason: 'بسطر التاريخ: $icon / $date');
    expect(icon.left >= date.right - 0.5, isTrue, reason: 'قبل التاريخ (يمينه بالعربيّ): $icon / $date');
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('المفتاح مطفأ ⇒ لا رمز؛ و«كل الشركات» ⇒ لا رمز كما كانت البطاقة', (t) async {
    await status(t, enabled: false);
    await open(t, const SimVariant(390, dark: false));
    expect(_icon, findsNothing);
    await close(t);

    await status(t);
    await open(t, const SimVariant(390, dark: false), sub: _sub(companyKey: 'c0000000000b2'));
    expect(_icon, findsNothing);
    await close(t);
  });
}
