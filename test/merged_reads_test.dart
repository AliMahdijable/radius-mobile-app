import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/app_status_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/kit_fiber_card.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/widgets/app_status.dart';

import 'visual_perm/visual_perm_harness.dart';

/// قراءتان لصفّ شركةٍ في «كل الشركات» (١١ ديسمبر — الدفعة هـ؛ المالك: «بلش بيهن كلهن بالتسلسل، وكل ما تبلش بشغلة تأكد ودقق»):
///   • «حالة تطبيق المشترك»: رمز صفحة المشترك من لقطة **شركته** بطلبٍ موجَّه بمفتاحها — لا من لقطة المفتوحة (الرقم نفسه فيها مشتركٌ
///     آخر)؛ شركةٌ لا يوجّه الخادم قراءتها (الوطنيّ القديم، فايبر اكس) لا تُسأل؛ تعذّرٌ ⇒ لا رمز ولا إلحاح؛ والجلسة الجديدة لا ترث.
///   • «الليف والموقع»: صفّ شركة **ساسٍ** بمفتاحها ⇒ قراءةٌ موجَّهة لساسه؛ ساسٌ بلا حقول FTTH (PROVIDER_UNSUPPORTED) لا يُسأل ثانيةً؛
///     غير الساس بلا كرت كما كان؛ ونافذة «تعديل الجهاز» (المشروع الوطنيّ) للصفّ بلا مفتاح وحده.
const _kOpen = 'c0000000000a1';
const _kEl = 'c0000000000e1';
const _kSas = 'c0000000000b1';
const _kSas2 = 'c0000000000b2';
const _kFtth = 'c0000000000f1';
const _kFx = 'c0000000000f2';
const _kKit = 'c0000000000d1';
const _app = '/api/v2/portal/app-status';

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

Map<String, dynamic> _snap(String state, {String idx = '900'}) => {
      'success': true,
      'enabled': true,
      'fresh_days': 60,
      'summary': {'on': state == 'on' ? 1 : 0, 'off': state == 'off' ? 1 : 0, 'old': state == 'old' ? 1 : 0, 'total': 1, 'android': 1, 'iphone': 0},
      'subscribers': [
        {'co': 'x', 'idx': idx, 's': state, 'seen': DateTime.now().millisecondsSinceEpoch - 3600000, 'android': 1, 'iphone': 0, 'label': 'u'},
      ],
    };

/// خادمٌ يحفظ كلّ طلبٍ بمفتاحه: لقطة «حالة التطبيق» لكلّ شركة (الرقم 900 «تعمل» في ايرث لنك و«متوقّفة» في المفتوحة)، و«الليف
/// والموقع» لساس نبتل وحده (ساس «الثانية» بلا حقول FTTH).
class _Srv implements HttpClientAdapter {
  final asked = <String>[];

  /// ردّ لقطة شركةٍ بمفتاحها: (الحال، الجسم) — غيابه ⇒ 409 «لا تعمل من كل الشركات» (خادمٌ أقدم).
  final Map<String?, (int, Object)> app = {
    null: (200, _snap('off')),
    _kEl: (200, _snap('on')),
    _kOpen: (200, _snap('off')),
    _kSas: (200, {'success': true, 'enabled': false}),
  };

  /// لقطة شركةٍ تنتظر هذا قبل أن تردّ.
  Completer<void>? appGate;

  /// ردّ «الليف والموقع» لكلّ مفتاح.
  final Map<String?, (int, Object)> fiber = {
    _kSas: (200, {
      'success': true,
      'data': {
        'rxDbm': -21.4, 'ontStatus': 'Up', 'ontDown': false, 'serial': 'ZTEGC0FFEE01', 'fdt': 'FDT-7', 'fat': 'FAT-3', 'fatPort': 2,
        'location': {'lat': 30.5, 'lng': 47.8, 'text': 'البصرة — الجزائر', 'nearestPoint': null, 'zone': null},
      },
    }),
    _kSas2: (409, {'success': false, 'code': 'PROVIDER_UNSUPPORTED', 'message': 'قراءة الليف والموقع غير متاحة لهذه الشركة'}),
    // المُضافة (١٧ ديسمبر): الوطنيّ يقرأ الضوء بمحوّله
    _kKit: (200, {
      'success': true,
      'data': {
        'rxDbm': -19.2, 'ontStatus': 'Up', 'ontDown': false, 'serial': 'HWTC0BEEF002', 'fdt': 'FDT-1', 'fat': 'FAT-9', 'fatPort': 5,
        'location': {'lat': 33.3, 'lng': 44.4, 'text': 'بغداد — الكرادة', 'nearestPoint': null, 'zone': null},
      },
    }),
  };

  int count(String part, [String? key]) => asked.where((a) => a.contains(part) && (key == null || a.endsWith(' $key'))).length;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    final path = o.uri.path;
    asked.add('${o.method} $path ${key ?? '-'}');
    final h = key == null ? const <String, List<String>>{} : {'x-company-key': [key]};
    if (path == _app) {
      final g = appGate;
      if (g != null) await g.future;
      final r = app[key];
      if (r == null) return _json(409, {'success': false, 'code': 'COMPANY_ROUTE_NOT_ALLOWED', 'message': 'هذه الصفحة لا تعمل بعد من «كل الشركات»'}, headers: h);
      return _json(r.$1, r.$2, headers: h);
    }
    if (RegExp(r'^/api/v2/subscribers/\d+/fiber$').hasMatch(path)) {
      final r = fiber[key];
      if (r == null) return _json(409, {'success': false, 'code': 'SAS_UNAVAILABLE', 'message': 'تعذّرت قراءة الليف والموقع — حاول بعد قليل'}, headers: h);
      return _json(r.$1, r.$2, headers: h);
    }
    final subM = RegExp(r'^/api/v2/subscribers/(\d+)$').firstMatch(path);
    if (subM != null) return _json(200, {'success': true, 'data': {'idx': subM.group(1), 'username': 'u'}}, headers: h);
    return _json(200, {'success': true, 'data': <String, Object>{}, 'items': <Object>[]}, headers: h);
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _companies() => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0},
        {'key': _kEl, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'u1', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'currency': 'IQD', 'color_index': 3},
        {'key': _kSas, 'code': 'nbtel', 'username': 'u2', 'name': 'نبتل', 'status': 'ok', 'admin_id': 'nbtel:7096', 'ns': 'n', 'currency': 'IQD', 'color_index': 1},
        {'key': _kSas2, 'code': 'speednet', 'username': 'u3', 'name': 'الثانية', 'status': 'ok', 'admin_id': 'speednet:5', 'ns': 's', 'currency': 'IQD', 'color_index': 2},
        {'key': _kFtth, 'code': 'ftth', 'provider': 'ftth', 'username': 'u4', 'name': 'الوطني القديم', 'status': 'ok', 'admin_id': 'ftth:1', 'ns': 'f', 'currency': 'IQD', 'color_index': 4},
        {'key': _kFx, 'code': 'fiberx', 'provider': 'fiberx', 'username': 'u5', 'name': 'فايبر اكس', 'status': 'ok', 'admin_id': 'fiberx:1', 'ns': 'x', 'currency': 'IQD', 'color_index': 5},
        {'key': _kKit, 'code': 'watani', 'provider': 'kit', 'username': 'u6', 'name': 'الوطني', 'status': 'ok', 'admin_id': 'watani:9', 'ns': 'w', 'currency': 'IQD', 'color_index': 6},
      ],
    };

Subscriber _sub({String? key, String idx = '900', String phone = '07700000004'}) {
  final s = Subscriber.fromJson({
    'idx': idx,
    'username': 'user900',
    'firstname': 'مشترك تسعمئة',
    'phone': phone,
    'profile_name': 'Fiber 50',
    'expiration': '2026-12-20 18:00:00',
    'remaining_days': 9,
    'notes': '0',
  });
  return key == null ? s : s.withCompany(key);
}

void main() {
  setUpAll(visualSetUpAll);
  late _Srv srv;
  final origToken = AccountApi.tokenSource;

  Future<void> up(WidgetTester t, {bool merged = true}) async {
    await visualSetUp(s1bSasOwner);
    srv = _Srv();
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    AppStatusStore.reset();
    KitFiberCard.debugReset();
    KitFiberCard.beta = () async => null;
    MergedMode.reset();
    if (merged) {
      MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
      expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    }
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    AccountApi.tokenSource = origToken;
    AppStatusStore.reset();
    KitFiberCard.debugReset();
    MergedMode.reset();
    await visualTearDown();
  }

  Future<void> settleReal(WidgetTester t, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> host(WidgetTester t, Widget Function() child) async {
    await pumpVisual(t, const VisualDevice('', Size(390, 900), 1),
        home: (_) => Scaffold(body: SingleChildScrollView(child: Builder(builder: (_) => child()))));
    await settleReal(t);
  }

  /// لقطةٌ للنظر (حين يُطلب: MERGED_SHOTS=<مجلّد>) — لا أثر لها على الاختبار.
  Future<void> snap(WidgetTester t, String name) async {
    final out = Platform.environment['MERGED_SHOTS'];
    if (out == null || out.isEmpty) return;
    final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
    final png = await t.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    File('$out/$name.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(png!, flush: true);
  }

  String? tipOf(WidgetTester t) {
    final f = find.byKey(const ValueKey('sub-app-status'));
    return f.evaluate().isEmpty ? null : t.widget<Tooltip>(f).message;
  }

  // ───────────────────────── «حالة تطبيق المشترك» ─────────────────────────
  group('حالة تطبيق المشترك', () {
    testWidgets('١ صفّ شركةٍ بمفتاحها: الرمز من لقطة شركته بطلبٍ موجَّه بمفتاحها — والرقم نفسه في المفتوحة بحاله هو', (t) async {
      await up(t);
      await host(t, () => const Column(children: [
            AppStatusIcon(key: ValueKey('keyed'), idx: '900', companyKey: _kEl),
          ]));
      expect(srv.count(_app, _kEl), 1, reason: '${srv.asked}');
      expect(srv.count(_app, '-'), 0, reason: 'لا لقطة للمفتوحة لصفّ شركةٍ أخرى');
      expect(tipOf(t), contains('الإشعارات تعمل'), reason: 'حاله في ايرث لنك');
      expect(find.byKey(const ValueKey('sub-app-dot')), findsOneWidget);
      expect(AppStatusStore.current.value.enabled, isFalse, reason: 'لقطة المفتوحة لم تُكتب');
      // الصفّ بلا مفتاح (الصفحة المفتوحة): لقطتها هي، بلا مفتاح
      await host(t, () => const AppStatusIcon(idx: '900'));
      expect(srv.count(_app, '-'), 1);
      expect(tipOf(t), contains('متوقّفة'), reason: 'الرقم نفسه في المفتوحة مشتركٌ آخر بحاله');
      expect(AppStatusStore.ofCompany(_kEl)!.stateOf('900'), AppState.on, reason: 'ولقطة ايرث لنك كما هي');
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('٢ لقطة الشركة تُجلب مرّةً لكلّ رموزها (دقيقة)، وقبل وصولها لا رمز ولا فراغ', (t) async {
      await up(t);
      srv.appGate = Completer<void>();
      await host(t, () => const Column(children: [
            AppStatusIcon(idx: '900', companyKey: _kEl),
            AppStatusIcon(idx: '901', companyKey: _kEl),
          ]));
      expect(find.byKey(const ValueKey('sub-app-status')), findsNothing, reason: 'اللقطة لم تصل');
      expect(srv.count(_app, _kEl), 1, reason: 'طلبٌ واحد جارٍ لرمزين');
      srv.appGate!.complete();
      await settleReal(t);
      srv.appGate = null; // أُنشئت في المنطقة الزائفة — لا تُنتظر من runAsync
      expect(find.byKey(const ValueKey('sub-app-status')), findsNWidgets(2));
      expect(find.byKey(const ValueKey('sub-app-dot')), findsOneWidget, reason: '901 بلا تطبيق ⇒ هاتفٌ بلا نقطة');
      await t.runAsync(() => AppStatusStore.loadCompany(_kEl));
      expect(srv.count(_app, _kEl), 1, reason: 'عمرها أقلّ من دقيقة');
      await t.runAsync(() => AppStatusStore.loadCompany(_kEl, force: true));
      expect(srv.count(_app, _kEl), 2);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('٣ شركةٌ لا يوجّه الخادم قراءتها (الوطنيّ القديم، فايبر اكس) ومفتاحٌ مجهول: لا طلب ولا رمز', (t) async {
      await up(t);
      await host(t, () => const Column(children: [
            AppStatusIcon(idx: '900', companyKey: _kFtth),
            AppStatusIcon(idx: '900', companyKey: _kFx),
            AppStatusIcon(idx: '900', companyKey: 'c00000000dead'),
            AppStatusIcon(idx: '900', companyKey: 'ايرث لنك'),
          ]));
      expect(srv.count(_app), 0, reason: '${srv.asked}');
      expect(find.byKey(const ValueKey('sub-app-status')), findsNothing);
      expect(AppStatusStore.servedCompany(_kEl), isTrue);
      expect(AppStatusStore.servedCompany(_kKit), isTrue, reason: 'الشركات المُضافة تُوجَّه');
      expect(AppStatusStore.servedCompany(_kFtth), isFalse);
      expect(AppStatusStore.servedCompany(_kFx), isFalse);
      expect(AppStatusStore.servedCompany(null), isFalse);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('٤ الخادم يرفض (خادمٌ أقدم) أو المفتاح مطفأٌ لصفحتها: لا رمز — ولا يُعاد الطلب قبل دقيقة', (t) async {
      await up(t);
      srv.app.remove(_kEl); // 409 COMPANY_ROUTE_NOT_ALLOWED
      await host(t, () => const Column(children: [
            AppStatusIcon(idx: '900', companyKey: _kEl),
            AppStatusIcon(idx: '900', companyKey: _kSas), // enabled:false
          ]));
      expect(find.byKey(const ValueKey('sub-app-status')), findsNothing);
      expect((srv.count(_app, _kEl), srv.count(_app, _kSas)), (1, 1));
      await t.runAsync(() => AppStatusStore.loadCompany(_kEl));
      await t.runAsync(() => AppStatusStore.loadCompany(_kSas));
      expect((srv.count(_app, _kEl), srv.count(_app, _kSas)), (1, 1), reason: 'لا إلحاح على خادمٍ يرفض');
      // وتعذّرٌ بعد لقطةٍ سليمة يُبقيها
      srv.app[_kEl] = (200, _snap('on'));
      await t.runAsync(() => AppStatusStore.loadCompany(_kEl, force: true));
      expect(AppStatusStore.ofCompany(_kEl)!.stateOf('900'), AppState.on);
      srv.app[_kEl] = (500, {'success': false});
      await t.runAsync(() => AppStatusStore.loadCompany(_kEl, force: true));
      expect(AppStatusStore.ofCompany(_kEl)!.stateOf('900'), AppState.on, reason: 'تعذّرٌ يُبقي ما قبله');
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('٥ جلسةٌ جديدة لا ترث: اللقطات تُمحى، وردٌّ وصل بعد التبديل لا يُكتب', (t) async {
      await up(t);
      await t.runAsync(() => AppStatusStore.loadCompany(_kEl));
      await t.runAsync(() => AppStatusStore.load());
      expect(AppStatusStore.ofCompany(_kEl), isNotNull);
      expect(AppStatusStore.current.value.enabled, isTrue);
      AppStatusStore.reset();
      expect(AppStatusStore.ofCompany(_kEl), isNull);
      expect(AppStatusStore.current.value.enabled, isFalse);
      // طلبان جاريان ثمّ تبديل الجلسة ⇒ ردّاهما لا يُكتبان (كلّه في المنطقة الحقيقيّة: البوّابة تُنشأ وتُنتظر فيها)
      await t.runAsync(() async {
        final gate = Completer<void>();
        srv.appGate = gate;
        final a = AppStatusStore.loadCompany(_kEl);
        final b = AppStatusStore.load();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect((srv.count(_app, _kEl), srv.count(_app, '-')), (2, 2), reason: 'الطلبان خرجا وينتظران: ${srv.asked}');
        AppStatusStore.reset();
        gate.complete();
        await Future.wait([a, b]);
        srv.appGate = null;
      });
      expect(AppStatusStore.ofCompany(_kEl), isNull, reason: 'ردّ الجلسة السابقة');
      expect(AppStatusStore.current.value.enabled, isFalse);
      await down(t);
    });

    testWidgets('٦ صفحة مشترك شركةٍ بمفتاحها تمرّر مفتاحها للرمز (بسطر الهاتف، وبالتذييل لمن لا هاتف له)', (t) async {
      await up(t);
      // أضيق شاشة وبخطٍّ مكبَّر: الرمز بسطر الهاتف لا يُفيض الصفّ
      await pumpVisual(
        t,
        const VisualDevice('', Size(320, 1800), 1),
        home: (_) => SubscriberDetailScreen(sub: _sub(key: _kEl)),
        wrap: (child) => Builder(
          builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: const TextScaler.linear(1.2)), child: child),
        ),
      );
      await settleReal(t, 12);
      expect(t.takeException(), isNull, reason: 'لا فيض بصفّ الهاتف @320 ×1.2');
      await snap(t, 'detail_keyed_320');
      final icons = t.widgetList<AppStatusIcon>(find.byType(AppStatusIcon)).toList();
      expect(icons, isNotEmpty, reason: 'الرمز يُبنى لصفّ الشركة');
      expect(icons.map((i) => (i.idx, i.companyKey)).toSet(), {('900', _kEl)});
      expect(srv.count(_app, _kEl), 1);
      expect(srv.count(_app, '-'), 0, reason: '${srv.asked.where((a) => a.contains(_app)).toList()}');
      expect(tipOf(t), contains('الإشعارات تعمل'));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
      // بلا هاتف ⇒ بالتذييل
      await pumpVisual(t, const VisualDevice('', Size(390, 1600), 1), home: (_) => SubscriberDetailScreen(sub: _sub(key: _kEl, phone: '')));
      await settleReal(t, 12);
      final foot = t.widgetList<AppStatusIcon>(find.byType(AppStatusIcon)).toList();
      expect(foot.map((i) => (i.idx, i.companyKey)).toSet(), {('900', _kEl)});
      await down(t);
      expect(t.takeException(), isNull);
    });
  });

  test('٦ب تصفير الجلسة (خروج/تبديل شركة) يشمل لقطات «حالة التطبيق» وما حُفظ لكرت «الليف والموقع»', () {
    final src = File('lib/services/session_manager.dart').readAsStringSync();
    final a = src.indexOf('static Future<void> clearAllSessionData(');
    final b = src.indexOf('static Future<void> migrateClassicSessionOnce');
    expect(a >= 0 && b > a, isTrue);
    final body = src.substring(a, b);
    expect(body, contains("_guardSync('AppStatusStore.reset', () => AppStatusStore.reset());"));
    expect(body, contains("_guardSync('KitFiberCard.resetSession', () => KitFiberCard.resetSession());"));
  });

  // ───────────────────────── «الليف والموقع» ─────────────────────────
  group('الليف والموقع', () {
    testWidgets('٧ shownFor: صفّ شركة ساسٍ أو مُضافةٍ بمفتاحها يُعرض (الخادم يحكم) — لا ايرث لنك ولا فايبر اكس ولا الوطنيّ القديم ولا مفتاحٌ مجهول', (t) async {
      await up(t);
      // صلاحيّة ساس المفتوحة لا تحكم صفّ شركةٍ أخرى
      PermissionsService.debugSet(isEmployee: false, managerRestricted: true, managerCaps: const {'subscribers.fiber_info': false});
      addTearDown(PermissionsService.debugReset);
      expect(KitFiberCard.shownFor(_sub(key: _kSas)), isTrue);
      expect(KitFiberCard.shownFor(_sub(key: _kOpen)), isTrue, reason: 'صفّ المفتوحة بمفتاحها (ساس) — الخادم يحكم');
      expect(KitFiberCard.shownFor(_sub(key: _kKit)), isTrue, reason: 'المُضافة (١٧ ديسمبر) — الخادم يحكم');
      for (final k in [_kEl, _kFtth, _kFx, 'c00000000dead']) {
        expect(KitFiberCard.shownFor(_sub(key: k)), isFalse, reason: k);
      }
      expect(KitFiberCard.shownFor(_sub(key: _kSas, idx: '')), isFalse, reason: 'بلا رقم');
      expect(KitFiberCard.shownFor(_sub()), isFalse, reason: 'بلا مفتاح: صلاحيّة ساس المفتوحة كما كانت');
      await down(t);
    });

    testWidgets('٨ القراءة موجَّهةٌ لساس الصفّ بمفتاحه، والكرت بضوئه ومساره — ولا شيء للمفتوحة ولا سؤال «تعديل الجهاز»', (t) async {
      await up(t);
      // المفتوحة شركةٌ مُضافة للمشروع الوطنيّ: نافذة «تعديل الجهاز» لها وحدها — لا لصفّ ساسٍ آخر
      ProviderService.debugSet('watani', label: 'المشروع الوطني');
      addTearDown(() => ProviderService.debugSet(null));
      var betaAsked = 0;
      KitFiberCard.beta = () async {
        betaAsked++;
        return null;
      };
      await host(t, () => KitFiberCard(sub: _sub(key: _kSas)));
      expect(srv.asked.where((a) => a.contains('/fiber')).toList(), ['GET /api/v2/subscribers/900/fiber $_kSas']);
      expect(find.text('الليف والموقع'), findsOneWidget);
      expect(find.textContaining('-21.4 dBm'), findsOneWidget, reason: 'الضوء بقيمته');
      await t.tap(find.text('الليف والموقع'));
      await settleReal(t, 4);
      expect(find.textContaining('FDT-7 ← FAT-3 (منفذ 2)'), findsOneWidget, reason: 'المسار من ساس الصفّ');
      expect(betaAsked, 0, reason: 'حال المفتوحة لا يُسقَط على صفّ شركةٍ أخرى');
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('٨ب صفّ الصفحة المفتوحة بمفتاحها: صلاحيّة ساس مديرها تحكم كالوضع العاديّ — بلاها لا كرت ولا طلب، وبها يُقرأ بمفتاحها', (t) async {
      await up(t);
      addTearDown(PermissionsService.debugReset);
      srv.fiber[_kOpen] = srv.fiber[_kSas]!;
      // مديرٌ مقيَّد وساسه لا يمنح جهاز المشترك
      PermissionsService.debugSet(isEmployee: false, managerRestricted: true, managerCaps: const {'subscribers.fiber_info': false});
      await host(t, () => KitFiberCard(sub: _sub(key: _kOpen)));
      expect(srv.count('/fiber'), 0, reason: 'لا طلب لصفّ المفتوحة بلا صلاحيّة ساسه: ${srv.asked}');
      expect(find.text('الليف والموقع'), findsNothing);
      // وصفّ شركةٍ أخرى لا تحكمه صلاحيّة المفتوحة — الخادم يحكم
      await host(t, () => KitFiberCard(key: const ValueKey('other'), sub: _sub(key: _kSas)));
      expect(srv.count('/fiber', _kSas), 1);
      expect(find.text('الليف والموقع'), findsOneWidget);
      // وبالصلاحيّة: صفّ المفتوحة يُقرأ بمفتاحها
      PermissionsService.debugSet(isEmployee: false, managerRestricted: true, managerCaps: const {'subscribers.fiber_info': true});
      await host(t, () => KitFiberCard(key: const ValueKey('open'), sub: _sub(key: _kOpen)));
      expect(srv.count('/fiber', _kOpen), 1, reason: '${srv.asked}');
      expect(find.text('الليف والموقع'), findsOneWidget);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('٩ ساسٌ بلا حقول FTTH (PROVIDER_UNSUPPORTED): لا كرت ولا يُسأل ثانيةً بهذه الجلسة — وغيرها كما هي، وتعذّرٌ عابر يُسأل من جديد', (t) async {
      await up(t);
      await host(t, () => KitFiberCard(sub: _sub(key: _kSas2)));
      expect(srv.count('/fiber', _kSas2), 1);
      expect(find.text('الليف والموقع'), findsNothing, reason: 'لا كرت');
      expect(KitFiberCard.shownFor(_sub(key: _kSas2)), isFalse, reason: 'حُفظت: ساسها بلا حقول FTTH');
      expect(KitFiberCard.shownFor(_sub(key: _kSas2, idx: '901')), isFalse, reason: 'لكلّ صفوف شركتها');
      expect(KitFiberCard.shownFor(_sub(key: _kSas)), isTrue, reason: 'شركةٌ أخرى لا تتأثّر');
      // تعذّرٌ عابر (SAS_UNAVAILABLE) لا يُحفظ
      srv.fiber.remove(_kSas);
      await host(t, () => KitFiberCard(key: const ValueKey('a'), sub: _sub(key: _kSas)));
      expect(srv.count('/fiber', _kSas), 1);
      expect(KitFiberCard.shownFor(_sub(key: _kSas)), isTrue, reason: 'يُسأل من جديد في الفتح التالي');
      // جلسةٌ جديدة لا ترث ما حُفظ
      KitFiberCard.resetSession();
      expect(KitFiberCard.shownFor(_sub(key: _kSas2)), isTrue);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('٩ب صفّ المُضافة بمفتاحها: القراءة موجَّهةٌ لشركته والكرت بضوئه ومساره؛ ومُضافةٌ لا تقرأ الضوء ⇒ لا كرت ولا يُسأل ثانيةً', (t) async {
      await up(t);
      // المفتوحة ساس: «تعديل الجهاز» للوطنيّ المفتوح وحده — لا لصفّ وطنيٍّ من صفحةٍ أخرى
      var betaAsked = 0;
      KitFiberCard.beta = () async {
        betaAsked++;
        return null;
      };
      await host(t, () => KitFiberCard(sub: _sub(key: _kKit)));
      expect(srv.asked.where((a) => a.contains('/fiber')).toList(), ['GET /api/v2/subscribers/900/fiber $_kKit']);
      expect(find.text('الليف والموقع'), findsOneWidget);
      expect(find.textContaining('-19.2 dBm'), findsOneWidget, reason: 'الضوء بقيمته من شركة الصفّ');
      await t.tap(find.text('الليف والموقع'));
      await settleReal(t, 4);
      expect(find.textContaining('FDT-1 ← FAT-9 (منفذ 5)'), findsOneWidget, reason: 'المسار من شركة الصفّ');
      expect(betaAsked, 0, reason: 'نافذة الجهاز للمفتوحة وحدها');
      // مُضافةٌ لا تقرأ الضوء (PROVIDER_UNSUPPORTED من محوّلها) ⇒ لا كرت، وتُحفظ لصفوفها بالجلسة
      srv.fiber[_kKit] = (409, {'success': false, 'code': 'PROVIDER_UNSUPPORTED', 'message': 'قراءة الضوء والموقع غير متاحة لدى الشركة'});
      KitFiberCard.resetSession();
      await host(t, () => KitFiberCard(key: const ValueKey('nofiber'), sub: _sub(key: _kKit, idx: '901')));
      expect(srv.count('/fiber', _kKit), 2);
      expect(find.text('الليف والموقع'), findsNothing, reason: 'لا كرت');
      expect(KitFiberCard.shownFor(_sub(key: _kKit)), isFalse, reason: 'حُفظت لشركتها');
      expect(KitFiberCard.shownFor(_sub(key: _kSas)), isTrue, reason: 'شركةٌ أخرى لا تتأثّر');
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('١٠ مفتاحٌ ليس مفتاح شركة لا يُرسل به شيء؛ والصفّ بلا مفتاح بقراءته العاديّة كما كان', (t) async {
      await up(t);
      expect(await t.runAsync(() => KitFiberCard.fetchKeyed('ايرث لنك', '900')), isNull);
      expect(srv.asked, isEmpty, reason: 'لا طلب بمفتاحٍ غير صالح: ${srv.asked}');
      srv.fiber[null] = srv.fiber[_kSas]!;
      await host(t, () => KitFiberCard(sub: _sub()));
      expect(srv.asked.where((a) => a.contains('/fiber')).toList(), ['GET /api/v2/subscribers/900/fiber -']);
      expect(find.textContaining('-21.4 dBm'), findsOneWidget);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('١١ موظّفٌ بصفحاته: الكرت لصفحة ساسٍ له فيها «عرض المشتركين» وحدها', (t) async {
      await up(t);
      final origEmp = MergedMode.fetchEmployeeRaw;
      addTearDown(() {
        MergedMode.fetchEmployeeRaw = origEmp;
        PermissionsService.debugReset();
      });
      PermissionsService.debugSet(isEmployee: true, permissions: {'subscribers.view': true});
      MergedMode.reset();
      MergedMode.fetchEmployeeRaw = () async => {
            'success': true,
            'routing': true,
            'writes': true,
            'companies': [
              {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0,
                'employee_id': 11, 'current': true, 'primary': true, 'writes': true, 'permissions': {'subscribers.view': true}},
              {'key': _kSas, 'code': 'nbtel', 'username': 'u2', 'name': 'نبتل', 'status': 'ok', 'admin_id': 'nbtel:7096', 'ns': 'n', 'currency': 'IQD', 'color_index': 1,
                'employee_id': 12, 'current': false, 'primary': false, 'writes': false, 'permissions': {'subscribers.view': true}},
              {'key': _kSas2, 'code': 'speednet', 'username': 'u3', 'name': 'الثانية', 'status': 'ok', 'admin_id': 'speednet:5', 'ns': 's', 'currency': 'IQD', 'color_index': 2,
                'employee_id': 13, 'current': false, 'primary': false, 'writes': false, 'permissions': {'subscribers.view': false}},
            ],
          };
      expect(await t.runAsync(() => MergedMode.enter()), isTrue);
      expect(MergedMode.employeeSession, isTrue);
      expect(KitFiberCard.shownFor(_sub(key: _kSas)), isTrue);
      expect(KitFiberCard.shownFor(_sub(key: _kSas2)), isFalse, reason: 'بلا عرض المشتركين في صفحتها');
      // وصفّ صفحته الحاليّة بمفتاحها: يكفيه عرض المشتركين كالوضع العاديّ (صلاحيّة ساس المدير للمدير وحده)
      srv.fiber[_kOpen] = srv.fiber[_kSas]!;
      await host(t, () => KitFiberCard(sub: _sub(key: _kOpen)));
      expect(srv.count('/fiber', _kOpen), 1, reason: '${srv.asked}');
      expect(find.text('الليف والموقع'), findsOneWidget);
      expect(t.takeException(), isNull);
      await down(t);
    });
  });
}
