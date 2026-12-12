// «عرض كلمة مرور المشترك (Copy مباشر)» للموظّف — على كلّ أنواع الصفحات (١٢ ديسمبر — المالك: «شوف بصلاحيه الموظف بصفحات ايرث لنك
// وبقيه الصفحات عرض كلمه المرور ونسخه مباشرا مجاي تشتغل للموظف … صلحها»).
// كانت بطاقة المشترك تسأل الموظّف عن `subscribers.show_password` (قدرة الشركة لصاحب الصفحة — لا وجود له في صلاحيّات أيّ موظّف)، فلا
// تُجلب له كلمة المرور ولا تظهر ولو مُنح «عرض كلمة مرور المشترك» (`subscribers.view_credentials` — المفتاح الذي يفرضه الخادم).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_config_api.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_limits.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

const _idx = '7';
const _pwPath = '/api/v2/subscribers/$_idx/password';
const _pw = 'Xk9pass';

/// موظّفٌ يرى المشتركين — و[creds] = مُنح «عرض كلمة مرور المشترك».
Map<String, bool> _emp({bool creds = false}) => {
      'subscribers.view': true,
      'subscribers.edit': true,
      if (creds) 'subscribers.view_credentials': true,
    };

Subscriber _sub() => Subscriber.fromJson({
      'idx': _idx,
      'username': 'user7',
      'firstname': 'اثير',
      'lastname': 'الركابي',
      'phone': '9647765670141',
      'profile_name': 'Standard',
      'profile_id': 7,
      'expiration': '2026-12-20 14:30:00',
      'online_status': 0,
      'enabled': 1,
      'notes': '0',
      'parent_username': 'admin@popq',
      'package_price': 35000,
    });

final _hero = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_SubscriberHero');
final _heroPw = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_HeroPassword');

void main() {
  late SimServer server;
  setUpAll(simSetUpAll);
  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'myservices'});
    SubscribersApi.clearAllCaches();
    DeviceConfigApi.clearAllCaches();
    await DeviceProbeApi.clearAllCaches();
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
  });
  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  group('القاعدة — من تُعرض له كلمة المرور', () {
    test('صاحب الصفحة والمدير الفرعيّ: بقدرة شركتهما كما كان', () {
      PermissionsService.debugSet(isEmployee: false);
      expect(subscriberPasswordAllowed(null), isTrue);
      PermissionsService.debugSet(isEmployee: false, managerRestricted: true, managerCaps: const {'subscribers.show_password': false});
      expect(subscriberPasswordAllowed(null), isFalse, reason: 'ساسٌ يحجبها عن مديره');
      PermissionsService.debugSet(isEmployee: false, managerRestricted: true, managerCaps: const {'subscribers.show_password': true});
      expect(subscriberPasswordAllowed(null), isTrue);
      // صلاحيّة موظّفٍ بخريطة مديرٍ لا تفتحها له
      PermissionsService.debugSet(
          isEmployee: false, managerRestricted: true, managerCaps: const {'subscribers.show_password': false, 'subscribers.view_credentials': true});
      expect(subscriberPasswordAllowed(null), isFalse);
    });

    test('الموظّف: بصلاحيّته «عرض كلمة مرور المشترك» على الساس وايرث لنك والشركة المُضافة — وبلاها لا', () {
      for (final provider in <String?>[null, 'earthlink', 'nabd', 'watani', 'accessgate']) {
        ProviderService.debugSet(provider);
        PermissionsService.debugSet(isEmployee: true, permissions: _emp(creds: true));
        expect(subscriberPasswordAllowed(null), isTrue, reason: 'مُنحها — ${provider ?? 'ساس'}');
        PermissionsService.debugSet(isEmployee: true, permissions: _emp());
        expect(subscriberPasswordAllowed(null), isFalse, reason: 'لم تُمنح — ${provider ?? 'ساس'}');
        PermissionsService.debugSet(isEmployee: true, permissions: {..._emp(), 'subscribers.view_credentials': false});
        expect(subscriberPasswordAllowed(null), isFalse, reason: 'مطفأة صراحةً — ${provider ?? 'ساس'}');
      }
    });

    test('الموظّف: مزوّدٌ لا يخدم كلمة المرور (فايبر اكس، الوطنيّ القديم) ⇒ لا تُسأل ولو مُنحت', () {
      for (final provider in ['fiberx', 'ftth']) {
        ProviderService.debugSet(provider);
        PermissionsService.debugSet(isEmployee: true, permissions: _emp(creds: true));
        expect(subscriberPasswordAllowed(null), isFalse, reason: provider);
      }
    });
  });

  group('بطاقة المشترك', () {
    Future<void> openDetail(WidgetTester t, {double width = 390}) async {
      await pumpSim(t, SimVariant(width, dark: false), home: (_) => SubscriberDetailScreen(sub: _sub()), settle: false);
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(seconds: 1));
      }
    }

    Future<void> closeDetail(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    }

    for (final provider in <String?>[null, 'earthlink', 'watani']) {
      testWidgets('موظّفٌ مُنح «عرض كلمة مرور المشترك» — ${provider ?? 'ساس'}: تُجلب وتظهر بخانتها وتُكشف بالعين', (t) async {
        ProviderService.debugSet(provider);
        PermissionsService.debugSet(isEmployee: true, permissions: _emp(creds: true));
        server.reply('GET', _pwPath, 200, {'success': true, 'data': {'password': _pw}});
        await openDetail(t);
        expect(server.calls('GET', _pwPath), isNotEmpty, reason: 'تُجلب للموظّف');
        expect(_heroPw, findsOneWidget, reason: 'خانة كلمة المرور بالبطاقة');
        expect(find.descendant(of: _hero, matching: find.byType(CircularProgressIndicator)), findsNothing);
        expect(find.byKey(const ValueKey('hero-password-error')), findsNothing);
        expect(find.text(_pw), findsNothing, reason: 'مخفيّةٌ بنقاطٍ حتى تُكشف');
        expect(find.descendant(of: _heroPw, matching: find.byIcon(Icons.content_copy_rounded)), findsOneWidget, reason: 'زرّ النسخ المباشر');
        await t.tap(find.descendant(of: _heroPw, matching: find.byIcon(Icons.visibility_rounded)));
        await t.pump(const Duration(milliseconds: 400));
        expect(find.descendant(of: _hero, matching: find.text(_pw)), findsOneWidget, reason: 'تُكشف بالعين');
        expect(t.takeException(), isNull);
        await closeDetail(t);
      });

      testWidgets('موظّفٌ بلا الصلاحيّة — ${provider ?? 'ساس'}: لا تُطلب ولا خانة لها', (t) async {
        ProviderService.debugSet(provider);
        PermissionsService.debugSet(isEmployee: true, permissions: _emp());
        server.reply('GET', _pwPath, 200, {'success': true, 'data': {'password': _pw}});
        await openDetail(t);
        expect(server.calls('GET', _pwPath), isEmpty, reason: 'لا تُجلب أصلاً');
        expect(_heroPw, findsNothing);
        expect(find.descendant(of: _hero, matching: find.byType(CircularProgressIndicator)), findsNothing);
        await closeDetail(t);
      });
    }

    testWidgets('الخادم يردّ بلا كلمة (ساسٌ يحجبها عن مديره، أو الردّ الآمن الفارغ) ⇒ الخانة تختفي — لا مؤشّرٌ يدور ولا خطأ', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: _emp(creds: true));
      for (final body in <Map<String, Object?>>[
        {'success': true, 'data': {'password': ''}},
        {'success': true, 'data': null, 'items': <Object>[], 'value': null, 'total': 0},
      ]) {
        server.reply('GET', _pwPath, 200, body);
        await openDetail(t);
        expect(server.calls('GET', _pwPath), isNotEmpty);
        expect(_heroPw, findsNothing);
        expect(find.descendant(of: _hero, matching: find.byType(CircularProgressIndicator)), findsNothing, reason: 'كان يدور بلا نهاية');
        expect(find.byKey(const ValueKey('hero-password-error')), findsNothing);
        expect(find.byKey(const ValueKey('hero-password-retry')), findsNothing);
        expect(find.descendant(of: _hero, matching: find.text('user7')), findsOneWidget, reason: 'اليوزر باقٍ');
        await closeDetail(t);
      }
    });

    testWidgets('شركةٌ مُضافة لا تعرض كلمة المرور (409 PROVIDER_UNSUPPORTED) ⇒ الخانة تختفي بلا خطأ', (t) async {
      ProviderService.debugSet('nabd');
      PermissionsService.debugSet(isEmployee: true, permissions: _emp(creds: true));
      server.reply('GET', _pwPath, 409, {'success': false, 'code': 'PROVIDER_UNSUPPORTED', 'message': 'كلمة مرور المشترك لا تُعرض في نبض — اكتب كلمةً جديدة لتغييرها'});
      await openDetail(t);
      expect(server.calls('GET', _pwPath), isNotEmpty);
      expect(_heroPw, findsNothing);
      expect(find.byKey(const ValueKey('hero-password-error')), findsNothing);
      expect(find.byKey(const ValueKey('hero-password-retry')), findsNothing);
      expect(find.descendant(of: _hero, matching: find.byType(CircularProgressIndicator)), findsNothing);
      await closeDetail(t);
    });

    testWidgets('عطلٌ حقيقيّ للموظّف (رفضٌ بلا رمز) ⇒ «تعذّر جلب كلمة المرور» و«إعادة» كما لصاحب الصفحة', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: _emp(creds: true));
      server.reply('GET', _pwPath, 403, {'success': false, 'message': 'Forbidden'});
      await openDetail(t);
      expect(find.descendant(of: find.byKey(const ValueKey('hero-password-error')), matching: find.text('تعذّر جلب كلمة المرور')), findsOneWidget);
      expect(find.byKey(const ValueKey('hero-password-retry')), findsOneWidget);
      await closeDetail(t);
    });

    testWidgets('صاحب الصفحة: تُجلب وتظهر كما كانت؛ ومديرٌ حجبها ساسه لا تُطلب له', (t) async {
      server.reply('GET', _pwPath, 200, {'success': true, 'data': {'password': _pw}});
      await openDetail(t);
      expect(server.calls('GET', _pwPath), isNotEmpty);
      expect(_heroPw, findsOneWidget);
      await closeDetail(t);

      SubscribersApi.clearAllCaches();
      final before = server.calls('GET', _pwPath).length;
      PermissionsService.debugSet(isEmployee: false, managerRestricted: true, managerCaps: const {'subscribers.show_password': false});
      await openDetail(t);
      expect(server.calls('GET', _pwPath).length, before, reason: 'لا تُطلب');
      expect(_heroPw, findsNothing);
      await closeDetail(t);
    });
  });
}
