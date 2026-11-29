import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_config_api.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/api/managers_api.dart';
import 'package:rad_mysvcs/api/sas_reply.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/edit_subscriber_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/extend_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «الرسائل الواضحة» حين لا يجيب ساس الشركة — بالتطبيق (المالك ٢٩ نوفمبر: «اي سوي الرسائل الواضحة بالتطبيق هم»).
/// الخادم (`93537cf`) يردّ 503 `{code: SAS_UNREACHABLE | SAS_BUSY, message}` على كلمة السرّ وخيارات التمديد والمدراء؛ كان التطبيق
/// يرمي الرسالة: شيت التمديد «تعذّر» عامّة، وبطاقة المشترك مؤشّرٌ يدور بلا نهاية مكان كلمة السرّ، وشيت التعديل حقلٌ فارغ بلا سبب،
/// والمدراء «لا يوجد مدراء». الآن نصّ الخادم كما هو، وما سوى الرمزين (رفض الساس الصريح، الصلاحيّة) كما كان حرفاً.
const _idx = '7';
const _pwPath = '/api/v2/subscribers/$_idx/password';
const _optsPath = '/api/v2/subscribers/$_idx/extension-options';
const _adPath = '/api/v2/subscribers/$_idx/activation-data';
const _downMsg = 'ساس الشركة لا يستجيب الآن — أعد المحاولة بعد قليل';
const _busyMsg = 'الساس مشغولٌ الآن — أعد المحاولة بعد قليل';
const _down = {'success': false, 'code': 'SAS_UNREACHABLE', 'message': _downMsg};
const _busy = {'success': false, 'code': 'SAS_BUSY', 'message': _busyMsg};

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

Map<String, dynamic> _opts() => {
      'success': true,
      'data': {
        'idx': _idx,
        'current_profile_id': 7,
        'current_profile_name': 'Standard',
        'manager_balance': 100000,
        'reward_points_balance': 0,
        'packages': [
          {'id': 9, 'name': 'Gold', 'price': 45000, 'reward_points_required': 0, 'duration': 'شهر'},
        ],
      },
    };

DioException _dioErr(int? status, Object? body, {DioExceptionType type = DioExceptionType.badResponse}) {
  final req = RequestOptions(path: '/x');
  return DioException(
    requestOptions: req,
    type: type,
    response: status == null ? null : Response(requestOptions: req, statusCode: status, data: body),
  );
}

final _hero = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_SubscriberHero');

void main() {
  group('sasNoReplyMessage', () {
    test('503 برمزَي «لم يُجب» ⇒ نصّ الخادم كما هو', () {
      expect(sasNoReplyMessage(_dioErr(503, _down)), _downMsg);
      expect(sasNoReplyMessage(_dioErr(503, _busy)), _busyMsg);
      expect(sasNoReplyMessage(_down), _downMsg, reason: 'جسم ردٍّ success:false أيضاً');
    });
    test('رسالةٌ فارغة ⇒ نصّ الخادم لرمزها — لا رمزٌ لاتينيّ للمدير', () {
      expect(sasNoReplyMessage({'code': 'SAS_UNREACHABLE', 'message': '  '}), _downMsg);
      expect(sasNoReplyMessage({'code': 'SAS_BUSY'}), _busyMsg);
    });
    test('غير الرمزين ⇒ null: السلوك السابق حرفاً', () {
      expect(sasNoReplyMessage(_dioErr(403, {'success': false, 'message': 'Forbidden'})), isNull);
      expect(sasNoReplyMessage({'code': 'SAS_FORBIDDEN', 'message': 'الساس رفض الطلب'}), isNull,
          reason: 'رفضٌ صريح لا «لم يُجب» — كلّ مسارٍ يعالجه كما كان');
      expect(sasNoReplyMessage({'code': 'SAS_SESSION_EXPIRED', 'message': 'x'}), isNull);
      expect(sasNoReplyMessage({'message': 'فشل'}), isNull);
      expect(sasNoReplyMessage(_dioErr(null, null, type: DioExceptionType.connectionTimeout)), isNull);
      expect(sasNoReplyMessage('SAS_UNREACHABLE'), isNull);
      expect(sasNoReplyMessage(null), isNull);
    });
  });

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

  group('الواجهات البرمجيّة', () {
    testWidgets('كلمة السرّ: 503 ⇒ رسالة الخادم بعد إعادةٍ واحدة؛ 403 بلا رمز ⇒ بلا رسالة؛ 200 ⇒ ok والغلاف القديم كما هو', (t) async {
      server.reply('GET', _pwPath, 503, _down);
      final a = (await t.runAsync(() => SubscribersApi.fetchPasswordDetailed(_idx)))!;
      expect((a.ok, a.password, a.message), (false, null, _downMsg));
      expect(server.calls('GET', _pwPath).length, 2, reason: 'ApiClient يعيد GET المرفوض بـ503 مرّةً قبل الرسالة');

      server.reply('GET', _pwPath, 403, {'success': false, 'message': 'Forbidden'});
      final b = (await t.runAsync(() => SubscribersApi.fetchPasswordDetailed(_idx)))!;
      expect((b.ok, b.message), (false, null));

      server.reply('GET', _pwPath, 200, {'success': true, 'data': {'password': 'Xk9#pass'}});
      final c = (await t.runAsync(() => SubscribersApi.fetchPasswordDetailed(_idx)))!;
      expect((c.ok, c.password, c.message), (true, 'Xk9#pass', null));
      expect(await t.runAsync(() => SubscribersApi.fetchPassword(_idx)), 'Xk9#pass');
    });

    testWidgets('خيارات التمديد: 503 مشغول ⇒ رسالته؛ 200 ⇒ البيانات والغلاف القديم كما هو', (t) async {
      server.reply('GET', _optsPath, 503, _busy);
      final a = (await t.runAsync(() => SubscribersApi.fetchExtensionOptionsDetailed(_idx)))!;
      expect((a.data, a.message), (null, _busyMsg));
      server.reply('GET', _optsPath, 200, _opts());
      final b = (await t.runAsync(() => SubscribersApi.fetchExtensionOptionsDetailed(_idx)))!;
      expect(b.message, isNull);
      expect(b.data?['manager_balance'], 100000);
      expect((await t.runAsync(() => SubscribersApi.fetchExtensionOptions(_idx)))?['current_profile_id'], 7);
    });

    testWidgets('المدراء الكاملة: 503 ⇒ error بنصّ الخادم؛ 403 ⇒ قائمةٌ فارغة بلا خطأ (المدير الفرعيّ كما كان)', (t) async {
      const full = '/api/v2/managers/full';
      server.reply('GET', full, 503, _down);
      final a = (await t.runAsync(() => ManagersApi.listFull()))!;
      expect((a.rows.length, a.total, a.error), (0, 0, _downMsg));
      server.reply('GET', full, 403, {'success': false, 'message': 'Forbidden'});
      final b = (await t.runAsync(() => ManagersApi.listFull()))!;
      expect((b.rows.length, b.error), (0, null));
      server.reply('GET', full, 200, {
        'success': true,
        'data': [
          {'id': 31, 'username': 'ahmed_najaf', 'firstname': 'أحمد', 'lastname': 'كاظم', 'balance': 1000, 'enabled': 1},
        ],
        'total': 1,
      });
      final c = (await t.runAsync(() => ManagersApi.listFull()))!;
      expect((c.rows.length, c.total, c.error), (1, 1, null));
    });
  });

  group('الشاشات (٣٢٠ بخطّ ١٫٢ — لا فيض)', () {
    void scale(WidgetTester t) {
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    }

    testWidgets('شيت التمديد: 503 ⇒ نصّ الخادم و«إعادة المحاولة» لا «تعذّر» العامّة؛ والإعادة تعرض الباقات', (t) async {
      scale(t);
      server.reply('GET', _optsPath, 503, _down);
      await pumpSim(t, const SimVariant(320, dark: false), home: (_) => simLauncher((c) => showExtendSheet(c, _sub())));
      await simOpen(t);
      expect(find.text(_downMsg), findsOneWidget);
      expect(find.text('sheets.extend_load_failed'.tr()), findsNothing);
      expect(t.takeException(), isNull);

      server.reply('GET', _optsPath, 200, _opts());
      await t.tap(find.text('common.retry'.tr()));
      await t.pumpAndSettle();
      expect(find.text(_downMsg), findsNothing);
      expect(find.textContaining('Gold'), findsWidgets);
      expect(t.takeException(), isNull);
    });

    testWidgets('شيت التمديد: فشلٌ بلا رمز ساس ⇒ «تعذّر» العامّة كما كانت', (t) async {
      server.reply('GET', _optsPath, 403, {'success': false, 'message': 'Forbidden'});
      await pumpSim(t, const SimVariant(390, dark: false), home: (_) => simLauncher((c) => showExtendSheet(c, _sub())));
      await simOpen(t);
      expect(find.text('sheets.extend_load_failed'.tr()), findsOneWidget);
      expect(find.text('Forbidden'), findsNothing);
    });

    Future<void> openDetail(WidgetTester t, double width) async {
      await pumpSim(t, SimVariant(width, dark: false), home: (_) => SubscriberDetailScreen(sub: _sub()), settle: false);
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(seconds: 1));
      }
    }

    Future<void> closeDetail(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    }

    for (final w in [320.0, 480.0]) {
      testWidgets('بطاقة المشترك @${w.toInt()}: 503 لكلمة السرّ ⇒ «إعادة» ونصّ الخادم لا مؤشّرٌ يدور؛ والإعادة تُظهرها', (t) async {
        scale(t);
        server.reply('GET', _pwPath, 503, _down);
        await openDetail(t, w);
        final err = find.byKey(const ValueKey('hero-password-error'));
        expect(err, findsOneWidget);
        expect(find.descendant(of: err, matching: find.text('لم تُقرأ كلمة المرور: $_downMsg')), findsOneWidget);
        expect(find.byKey(const ValueKey('hero-password-retry')), findsOneWidget);
        expect(find.descendant(of: _hero, matching: find.byType(CircularProgressIndicator)), findsNothing,
            reason: 'كان يدور بلا نهاية');
        // النصّ داخل البطاقة أفقيّاً، لا يُقصّ.
        final r = t.getRect(err);
        final hero = t.getRect(_hero);
        expect(r.left >= hero.left - 0.5 && r.right <= hero.right + 0.5, isTrue, reason: '$r خارج $hero');
        expect(t.takeException(), isNull);

        server.reply('GET', _pwPath, 200, {'success': true, 'data': {'password': 'Xk9pass'}});
        await t.tap(find.byKey(const ValueKey('hero-password-retry')));
        for (var i = 0; i < 3; i++) {
          await t.pump(const Duration(seconds: 1));
        }
        expect(err, findsNothing);
        expect(find.byKey(const ValueKey('hero-password-retry')), findsNothing);
        expect(server.calls('GET', _pwPath).length, 3, reason: 'جلبٌ + إعادة ApiClient + «إعادة» المدير');
        expect(t.takeException(), isNull);
        await closeDetail(t);
      });
    }

    testWidgets('بطاقة المشترك: فشلٌ بلا رمز ساس ⇒ «تعذّر جلب كلمة المرور» و«إعادة» — لا مؤشّرٌ بلا نهاية أيضاً', (t) async {
      server.reply('GET', _pwPath, 403, {'success': false, 'message': 'Forbidden'});
      await openDetail(t, 390);
      final err = find.byKey(const ValueKey('hero-password-error'));
      expect(find.descendant(of: err, matching: find.text('تعذّر جلب كلمة المرور')), findsOneWidget);
      expect(find.text('Forbidden'), findsNothing, reason: 'نصّ رفضٍ لاتينيّ لا يُعرض');
      expect(find.descendant(of: _hero, matching: find.byType(CircularProgressIndicator)), findsNothing);
      await closeDetail(t);
    });

    testWidgets('بطاقة المشترك: نجاحٌ ⇒ لا خطأ ولا «إعادة» (كما كان)', (t) async {
      server.reply('GET', _pwPath, 200, {'success': true, 'data': {'password': 'Xk9pass'}});
      await openDetail(t, 390);
      expect(find.byKey(const ValueKey('hero-password-error')), findsNothing);
      expect(find.byKey(const ValueKey('hero-password-retry')), findsNothing);
      await closeDetail(t);
    });

    void editRoutes() {
      server.reply('GET', _adPath, 200, {
        'success': true,
        'data': {
          'idx': _idx,
          'username': 'user7',
          'profile_id': 7,
          'profile_name': 'Standard',
          'parent_id': 12,
          'expiration': '2026-12-20 14:30:00',
        },
      });
      server.reply('GET', '/api/v2/packages', 200, {
        'success': true,
        'data': const [
          {'id': 7, 'name': 'Standard', 'price': 35000},
        ],
      });
      server.reply('GET', '/api/v2/managers', 200, {
        'success': true,
        'data': const [
          {'id': 12, 'username': 'admin@popq', 'firstname': '', 'lastname': ''},
        ],
      });
    }

    testWidgets('شيت التعديل: 503 لكلمة السرّ ⇒ نصّ الخادم تحت الحقل و«اتركها فارغةً»؛ والكتابة تُخفيه', (t) async {
      scale(t);
      editRoutes();
      server.reply('GET', _pwPath, 503, _down);
      await pumpSim(t, const SimVariant(320, dark: false),
          home: (_) => simLauncher((c) => showEditSubscriberSheet(c, _sub())));
      await simOpen(t);
      final note = find.byKey(const ValueKey('edit-password-note'));
      expect(note, findsOneWidget);
      expect(t.widget<Text>(note).data, 'لم تُقرأ كلمة المرور: $_downMsg\nاتركها فارغةً لتبقى كما هي');
      expect(t.takeException(), isNull);

      final field = find.widgetWithText(TextField, '••••••••');
      await t.ensureVisible(field);
      await t.enterText(field, 'new-pass-1');
      await t.pumpAndSettle();
      expect(note, findsNothing, reason: 'كتب كلمةً جديدة ⇒ الملاحظة لا تخصّه');
    });

    testWidgets('شيت التعديل: نجاحٌ أو فشلٌ بلا رمز ساس ⇒ لا ملاحظة (كما كان)', (t) async {
      editRoutes();
      server.reply('GET', _pwPath, 403, {'success': false, 'message': 'Forbidden'});
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => simLauncher((c) => showEditSubscriberSheet(c, _sub())));
      await simOpen(t);
      expect(find.byKey(const ValueKey('edit-password-note')), findsNothing);
    });
  });
}
