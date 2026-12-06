import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/managers_api.dart';
import 'package:rad_mysvcs/core/platform/app_platform.dart';
import 'package:rad_mysvcs/screens/accounts/accounts_screen.dart';
import 'package:rad_mysvcs/screens/accounts/typed_login_sheet.dart';
import 'package:rad_mysvcs/screens/main_shell.dart';
import 'package:rad_mysvcs/screens/top_actions.dart';
import 'package:rad_mysvcs/services/auth_storage.dart';
import 'package:rad_mysvcs/services/company_creds_store.dart';
import 'package:rad_mysvcs/services/desktop_push_service.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/services/saved_profiles_store.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «الصفحات» لايرث لنك (٦ ديسمبر — المالك: «ايرث لنك يقدر يتنقل بين المدراء اللي جوا، بشرط انه المدير اللي جوا يعني يكون فاتحه
/// بالتطبيق او عنده الرمز مالته… admin@en2 عنده مدراء جوا بس ما يطلع له سهم تنقل»):
///   • السهم لصاحب حساب ايرث لنك بقدراته الحقيقيّة (managers.* كلّها false)، لا لموظّفه؛ والساس كما كان.
///   • الحساب التابع الذي فتح صاحبه التطبيق ⇒ دخولٌ بيوزر دخوله من الخادم (admin@<اسمه>) وكلمته المخزّنة بلا سؤال.
///   • لم يفتحه ⇒ ورقة «الدخول بحساب …» باليوزر المقترح، وكلمة السرّ تُكتب مرّةً.
///   • الكلمة المخزّنة رُفضت ⇒ الورقة نفسها بسببها، ثمّ دخولٌ بالمكتوبة.
/// الصور حين يُعطى VISUAL_OUT.
const _phone = VisualDevice('phone', Size(390, 844), 2);
const _narrow = VisualDevice('narrow', Size(320, 640), 2);
const _phoneDark = VisualDevice('phone_dark', Size(390, 844), 2, dark: true);
const _desk = VisualDevice('desk', Size(1440, 900), 1.5);

/// قدرات ايرث لنك المعياريّة كما يردّها الخادم (earthlinkAdapter.mapPermissions): لا مدراء ساس هناك.
/// رابط شركة الجلسة كما يُخزَّن عند دخول ايرث لنك — ويُرسَل نفسه مع دخول الحساب التابع.
const _elUrl = 'rapi.earthlink.iq';

const _elCaps = {
  'managers.view': false,
  'managers.add': false,
  'managers.edit': false,
  'managers.delete': false,
  'managers.deposit': false,
  'managers.withdraw': false,
  'managers.add_points': false,
};

class _Srv implements HttpClientAdapter {
  _Srv(this.fallback, {required this.loginOk});
  final HttpClientAdapter fallback;

  /// كلمات السرّ التي يقبلها «ايرث لنك» لكلّ يوزر.
  final Map<String, String> loginOk;
  final asked = <String>[];
  final logins = <Map<String, dynamic>>[];

  /// هويّة الجلسة الحاليّة كما يقولها `/api/auth/me` — تتبع آخر دخولٍ ناجح.
  String meId = 'earthlink:5';

  /// `/api/auth/me` معطّل (شبكة): المزوّد يجب أن يبقى ايرث لنك بلا انتظاره.
  bool meFails = false;

  /// ردّ /password لكلّ رقم.
  final pw = <int, (int, Map<String, Object?>)>{
    1025: (200, {'success': true, 'data': {'adminId': 'earthlink:1025', 'username': 'admin@najaf40', 'password': 'pw-1025', 'name': 'najaf40'}}),
    2048: (
      404,
      {
        'success': false,
        'code': 'NO_STORED_PASSWORD',
        'message': 'لم يفتح صاحب هذا الحساب التطبيق بعد — اكتب كلمة سرّه مرّةً واحدة، أو اطلب منه يفتح التطبيق',
        'data': {'adminId': 'earthlink:2048', 'username': 'admin@kufa7', 'name': 'kufa7'},
      }
    ),
  };

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final p = o.path;
    asked.add('${o.method} $p');
    if (o.method == 'GET' && p == '/api/v2/managers/full') {
      return _json(200, {
        'success': true,
        'data': [
          {'id': 1025, 'username': 'najaf40'},
          {'id': 2048, 'username': 'kufa7'},
        ],
        'total': 2,
        'sas_debt': false,
      });
    }
    final m = RegExp(r'^/api/v2/managers/(\d+)/password$').firstMatch(p);
    if (o.method == 'GET' && m != null) {
      final r = pw[int.parse(m.group(1)!)];
      if (r == null) return _json(404, {'success': false, 'code': 'NOT_YOURS', 'message': 'هذا الحساب ليس من حساباتك التابعة في ايرث لنك'});
      return _json(r.$1, r.$2);
    }
    if (o.method == 'GET' && p == '/api/auth/me') {
      if (meFails) return _json(503, {'success': false, 'message': 'x'});
      return _json(200, {
        'success': true,
        'provider': 'earthlink',
        'user': {'id': meId, 'isEmployee': false, 'isSuperAdmin': false, 'canonicalPermissions': _elCaps},
      });
    }
    if (o.method == 'POST' && p == '/api/auth/login') {
      final b = Map<String, dynamic>.from(o.data as Map);
      logins.add(b);
      final u = b['username']?.toString() ?? '';
      if (loginOk[u] != null && loginOk[u] == b['password']) {
        final idx = const {'admin@najaf40': 1025, 'admin@kufa7': 2048, 'ali@kufa7': 2048}[u] ?? 5;
        meId = 'earthlink:$idx';
        return _json(200, {
          'success': true,
          'token': 'tok-$idx',
          'expiresAt': DateTime.now().add(const Duration(days: 1)).toIso8601String(),
          'user': {
            'id': 'earthlink:$idx',
            'username': u,
            'role': 'admin',
            'authMethod': 'EARTHLINK',
            'permissions': const [],
            'canonicalPermissions': _elCaps,
            'isSuperAdmin': false,
          },
        });
      }
      return _json(401, {'success': false, 'message': 'اسم المستخدم أو كلمة المرور غير صحيحة', 'sas4_code': null});
    }
    return fallback.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

/// زرّ «دخول» في الورقة (لا أزرار القائمة خلفها).
final _go = find.descendant(of: find.byType(TypedLoginSheet), matching: find.text('دخول'));

Future<void> _shot(WidgetTester t, String name, VisualDevice d) async {
  final out = Platform.environment['VISUAL_OUT'];
  if (out == null || out.isEmpty) return;
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: d.dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('$out/el_pages_${name}_${d.tag}.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
}

Future<void> _settleReal(WidgetTester t, {int rounds = 10}) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(visualSetUpAll);

  /// مالك ايرث لنك بقدراته الحقيقيّة (لا managers.edit).
  Future<_Srv> upEl({Map<String, String> loginOk = const {}}) async {
    final vs = await visualSetUp(s1Owner);
    PermissionsService.debugSet(isEmployee: false, managerRestricted: true, managerCaps: _elCaps);
    // جلسة صاحب الحساب كما يتركها دخوله: رابط الشركة وكلمة سرّه على الجهاز (للرجوع إليه)
    await const FlutterSecureStorage().write(key: 'auth.sas_url', value: _elUrl);
    await CompanyCredsStore.upsert(sasUrl: _elUrl, username: 'admin@najaf948', password: 'owner-pw');
    final srv = _Srv(vs, loginOk: {'admin@najaf948': 'owner-pw', ...loginOk});
    ApiClient.dio.httpClientAdapter = srv;
    return srv;
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 4));
    await visualTearDown();
  }

  Future<void> openPages(WidgetTester t, VisualDevice d) async {
    await pumpVisual(t, d, home: (_) => const AccountsScreen());
    await _settleReal(t);
  }

  Future<void> tapRowAndConfirm(WidgetTester t, String name) async {
    await t.tap(find.text(name).first);
    await _settleReal(t, rounds: 4);
    await t.tap(find.widgetWithText(FilledButton, 'تبديل'));
    await _settleReal(t);
  }

  group('السهم («الصفحات»)', () {
    tearDown(visualTearDown);

    test('صاحب ايرث لنك بقدراته الحقيقيّة ⇒ له السهم؛ موظّفه لا؛ الساس كما كان', () async {
      await visualSetUp(s1Owner);
      PermissionsService.debugSet(isEmployee: false, managerRestricted: true, managerCaps: _elCaps);
      expect(PermissionsService.has('managers.edit'), isFalse, reason: 'كما يصل من الخادم');
      expect([AccountsScreen.allowed, HeaderSwitch.pages, HeaderSwitch.available], [true, true, true]);

      await visualSetUp(s2ElEmpSubs);
      expect([AccountsScreen.allowed, HeaderSwitch.pages], [false, false], reason: 'موظّف ايرث لنك');
      PermissionsService.debugSet(isEmployee: true, permissions: {'managers.edit': true, 'el_managers.view': true});
      expect(HeaderSwitch.pages, isTrue, reason: 'مفتاح الساس للموظّف كما كان (الخادم يرفضه لايرث لنك)');

      await visualSetUp(s1bSasOwner);
      expect(HeaderSwitch.pages, isTrue, reason: 'مالك الساس');
      PermissionsService.debugSet(isEmployee: false, managerRestricted: true, managerCaps: const {'managers.edit': false});
      expect(HeaderSwitch.pages, isFalse, reason: 'مدير ساس فرعيّ بلا managers.edit — كما كان');
    });
  });

  /// مسار الدخول الناجح على نسخة الحاسبة: بعد الدخول يبدأ قارئ إشعاراتها (لا Firebase بالاختبار — FCM الهاتف يرمي هنا).
  Future<void> deskOn() async {
    AppPlatform.debugIsDesktop = true;
    DesktopPushService.debugShow = (_, __, ___) async {};
  }

  Future<void> deskOff() async {
    await DesktopPushService.stop(unregister: false);
    DesktopPushService.debugShow = null;
    AppPlatform.debugIsDesktop = null;
  }

  testWidgets('الحاسبة: فتح التطبيق ⇒ دخولٌ بيوزر دخوله وكلمته المخزّنة بلا سؤال، ثمّ «العودة للحساب الأصلي»', (t) async {
    final srv = await upEl(loginOk: {'admin@najaf40': 'pw-1025'});
    await deskOn();
    try {
      await openPages(t, _desk);
      expect(srv.asked, contains('GET /api/v2/managers/full'));
      expect(find.text('najaf40'), findsWidgets);
      expect(find.text('kufa7'), findsWidgets);
      await _shot(t, '1_list', _desk);
      await tapRowAndConfirm(t, 'najaf40');
      expect(find.byType(TypedLoginSheet), findsNothing, reason: 'لا سؤال لمن فتح التطبيق');
      expect(srv.logins, hasLength(1));
      expect(srv.logins.single['username'], 'admin@najaf40', reason: 'يوزر الدخول لا اسم الحساب');
      expect(srv.logins.single['password'], 'pw-1025');
      expect(srv.logins.single['sasUrl'], _elUrl, reason: 'شركة الجلسة نفسها (ايرث لنك)');
      await _settleReal(t, rounds: 20);
      expect(await AuthStorage.readAdminUsername(), 'admin@najaf40');
      expect(await AuthStorage.readAdminId(), 'earthlink:1025');
      expect(find.byType(MainShell), findsOneWidget);
      expect(ProviderService.isEarthlink, isTrue, reason: 'الحساب التابع ايرث لنك — لا شاشات الساس');
      expect(srv.asked, contains('GET /api/auth/me'), reason: 'يُؤكَّد المزوّد من الخادم كالدخول العاديّ');
      final orig = await SavedProfilesStore.originalFor(_elUrl);
      expect(orig?.username, 'admin@najaf948', reason: 'الرجوع للأصل محفوظ');
      expect(t.takeException(), isNull);
      // ⇐ الرجوع: «الصفحات» من داخل الحساب التابع تعرض «العودة للحساب الأصلي»، ودخولٌ بكلمة صاحب الحساب
      await t.pumpWidget(const SizedBox()); // تطبيقٌ جديد — الملّاح القديم يحمل الواجهة المفتوحة
      await t.pump(const Duration(seconds: 1));
      await pumpVisual(t, _desk, home: (_) => const AccountsScreen());
      await _settleReal(t);
      await _shot(t, '5_inside_affiliate', _desk);
      await t.tap(find.text('العودة للحساب الأصلي'));
      await _settleReal(t, rounds: 20);
      expect(srv.logins.last['username'], 'admin@najaf948');
      expect(srv.logins.last['password'], 'owner-pw');
      expect(await AuthStorage.readAdminUsername(), 'admin@najaf948');
      expect(ProviderService.isEarthlink, isTrue);
      expect(t.takeException(), isNull);
    } finally {
      await deskOff();
      await down(t);
    }
  });

  testWidgets('الحاسبة: لم يفتح التطبيق ⇒ النافذة، والمكتوبة تُدخل فالواجهة باسمه', (t) async {
    final srv = await upEl(loginOk: {'admin@kufa7': 'typed-pw'});
    srv.meFails = true;
    await deskOn();
    try {
      await openPages(t, _desk);
      await tapRowAndConfirm(t, 'kufa7');
      expect(find.byType(TypedLoginSheet), findsOneWidget);
      await _shot(t, '2_typed_empty', _desk);
      await t.enterText(find.byKey(const ValueKey('typed-login-pw')), 'typed-pw');
      await t.pump();
      await t.tap(_go);
      await _settleReal(t, rounds: 20);
      expect([srv.logins.single['username'], srv.logins.single['password']], ['admin@kufa7', 'typed-pw']);
      expect(await AuthStorage.readAdminUsername(), 'admin@kufa7');
      expect(find.byType(MainShell), findsOneWidget);
      expect(ProviderService.isEarthlink, isTrue, reason: 'بلا انتظار /api/auth/me (معطّلٌ هنا)');
      expect(t.takeException(), isNull);
    } finally {
      await deskOff();
      await down(t);
    }
  });

  testWidgets('الحاسبة: الكلمة المخزّنة رُفضت (غيّرها صاحبها) ⇒ النافذة بسببها، ثمّ دخولٌ بالمكتوبة', (t) async {
    final srv = await upEl(loginOk: {'admin@najaf40': 'new-pw'});
    await deskOn();
    try {
      await openPages(t, _desk);
      await tapRowAndConfirm(t, 'najaf40');
      expect(srv.logins.map((b) => b['password']).toList(), ['pw-1025']);
      expect(find.byType(TypedLoginSheet), findsOneWidget);
      expect(find.textContaining('لم تعد صحيحة'), findsOneWidget);
      await _shot(t, '4_stale', _desk);
      await t.enterText(find.byKey(const ValueKey('typed-login-pw')), 'new-pw');
      await t.pump();
      await t.tap(_go);
      await _settleReal(t, rounds: 20);
      expect(srv.logins.map((b) => '${b['username']}/${b['password']}').toList(), ['admin@najaf40/pw-1025', 'admin@najaf40/new-pw']);
      expect(await AuthStorage.readAdminUsername(), 'admin@najaf40');
      expect(t.takeException(), isNull);
    } finally {
      await deskOff();
      await down(t);
    }
  });

  for (final d in const [_phone, _narrow, _phoneDark]) {
    testWidgets('الهاتف @${d.tag}: لم يفتح التطبيق ⇒ ورقة «الدخول بحساب …» باليوزر المقترح، والمكتوبة تُرسل، ورفضها رسالةٌ بلا حلقة', (t) async {
      final srv = await upEl(); // الدخول يُرفض هنا (FCM الهاتف لا يعمل بالاختبار) — المطلوب الطلب نفسه
      try {
        await openPages(t, d);
        await tapRowAndConfirm(t, 'kufa7');
        expect(find.byType(TypedLoginSheet), findsOneWidget);
        expect(srv.logins, isEmpty, reason: 'لا دخول قبل الكتابة');
        final user = t.widget<TextField>(find.byKey(const ValueKey('typed-login-user')));
        expect(user.controller!.text, 'admin@kufa7');
        expect(find.textContaining('لم يفتح صاحب هذا الحساب التطبيق بعد'), findsOneWidget);
        expect(find.textContaining('kufa7'), findsWidgets);
        await _shot(t, '2_typed_empty', d);
        await t.tap(_go); // معطّل بلا كلمة
        await _settleReal(t, rounds: 3);
        expect(srv.logins, isEmpty);
        await t.enterText(find.byKey(const ValueKey('typed-login-pw')), 'typed-pw');
        await t.pump();
        await t.tap(find.byKey(const ValueKey('typed-login-eye')));
        await t.pump();
        await _shot(t, '3_typed_filled', d);
        expect(t.takeException(), isNull, reason: 'لا فيضان بالورقة');
        await t.tap(_go);
        await _settleReal(t, rounds: 12);
        expect(srv.logins, hasLength(1));
        expect([srv.logins.single['username'], srv.logins.single['password'], srv.logins.single['sasUrl']], ['admin@kufa7', 'typed-pw', _elUrl]);
        expect(find.byType(TypedLoginSheet), findsNothing, reason: 'لا ورقة ثانية للمكتوبة المرفوضة');
        expect(find.textContaining('اسم المستخدم أو كلمة المرور غير صحيحة'), findsOneWidget);
        expect(await AuthStorage.readAdminUsername(), 'admin@najaf948', reason: 'بقي بحسابه');
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });
  }

  testWidgets('الهاتف: الإغلاق بلا كتابة ⇒ لا دخول ولا تبديل', (t) async {
    final srv = await upEl();
    try {
      await openPages(t, _phone);
      await tapRowAndConfirm(t, 'kufa7');
      expect(find.byType(TypedLoginSheet), findsOneWidget);
      await t.tapAt(const Offset(195, 40)); // خارج الورقة
      await _settleReal(t);
      expect(find.byType(TypedLoginSheet), findsNothing);
      expect(srv.logins, isEmpty);
      expect(find.byType(AccountsScreen), findsOneWidget);
      expect(await AuthStorage.readAdminUsername(), 'admin@najaf948');
      expect(t.takeException(), isNull);
    } finally {
      await down(t);
    }
  });

  testWidgets('الهاتف: اليوزر المقترح قابلٌ للتعديل — المعدَّل (بلا فراغات) هو المُرسَل', (t) async {
    final srv = await upEl();
    try {
      await openPages(t, _phone);
      await tapRowAndConfirm(t, 'kufa7');
      await t.enterText(find.byKey(const ValueKey('typed-login-user')), ' ali@kufa7 ');
      await t.enterText(find.byKey(const ValueKey('typed-login-pw')), 'x1');
      await t.pump();
      await t.tap(_go);
      await _settleReal(t, rounds: 12);
      expect([srv.logins.single['username'], srv.logins.single['password']], ['ali@kufa7', 'x1']);
      expect(t.takeException(), isNull);
    } finally {
      await down(t);
    }
  });

  testWidgets('الهاتف: حسابٌ ليس تابعاً (الخادم ٤٠٤ NOT_YOURS) ⇒ رسالته، بلا ورقة ولا دخول', (t) async {
    final srv = await upEl();
    srv.pw.remove(1025);
    try {
      await openPages(t, _phone);
      await tapRowAndConfirm(t, 'najaf40');
      expect(find.byType(TypedLoginSheet), findsNothing);
      expect(srv.logins, isEmpty);
      expect(find.textContaining('ليس من حساباتك التابعة'), findsOneWidget);
      expect(t.takeException(), isNull);
    } finally {
      await down(t);
    }
  });

  testWidgets('موظّف ايرث لنك ⇒ «الصفحات» مقفلةٌ بلا طلب كلمة سرّ', (t) async {
    final vs = await visualSetUp(s2ElEmpSubs);
    final srv = _Srv(vs, loginOk: const {});
    ApiClient.dio.httpClientAdapter = srv;
    try {
      await openPages(t, _phone);
      expect(srv.asked.where((a) => a.contains('/password') || a.contains('/api/auth/login')), isEmpty);
      expect(find.text('najaf40'), findsNothing);
      expect(t.takeException(), isNull);
    } finally {
      await down(t);
    }
  });

  test('fetchPassword: ردّ الساس كما كان (بلا يوزر ولا رمز)، وايرث لنك باليوزر والرمز', () async {
    final vs = await visualSetUp(s1bSasOwner);
    final srv = _Srv(vs, loginOk: const {})
      ..pw[7] = (200, {'success': true, 'data': {'adminId': '7', 'password': 'p7'}})
      ..pw[8] = (404, {'success': false, 'message': 'لم يسجّل هذا المدير دخول في النظام بعد — اطلب منه يفتح التطبيق مرّة واحدة'});
    ApiClient.dio.httpClientAdapter = srv;
    try {
      final a = await ManagersApi.fetchPassword(7);
      expect([a.password, a.username, a.code, a.message], ['p7', null, null, null]);
      final b = await ManagersApi.fetchPassword(8);
      expect([b.password, b.username, b.code], [null, null, null]);
      expect(b.message, contains('لم يسجّل'));
      final c = await ManagersApi.fetchPassword(1025);
      expect([c.password, c.username, c.code], ['pw-1025', 'admin@najaf40', null]);
      final d = await ManagersApi.fetchPassword(2048);
      expect([d.password, d.username, d.code], [null, 'admin@kufa7', 'NO_STORED_PASSWORD']);
      final e = await ManagersApi.fetchPassword(999);
      expect([e.password, e.username, e.code], [null, null, 'NOT_YOURS']);
    } finally {
      await visualTearDown();
    }
  });
}
