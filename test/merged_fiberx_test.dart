import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/merged_company.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_limits.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// فايبر اكس في «كل الشركات» — المرحلة الأولى: القراءة (١٧ ديسمبر — المالك: «اي هم يطلعون»؛ الخادم 1217fxr خلف fx_routed).
///   • الخادم يعدّ شركة فايبر اكس حين يُفتح مفتاحها (وإلّا لا يرسلها أصلاً) ⇒ تدخل الدمج (appCapable)؛ الوطنيّ القديم لا.
///   • كلّ كتابةٍ على مشتركها وأقسامها مقفلةٌ بسببها ([MergedMode.writeLockFor]) — للمالك والموظّف؛ غيرها كما كان.
///   • صفحة مشتركها: ما لا يخدمه فايبر اكس مخفيّ كجلستها؛ المال المعروض (تسديد/دين/تفعيل) مقفلٌ بمكانه بسببه ولا يُرسل شيء؛
///     والملاحظة الخاصّة (برقمه uuid — لا تُوجَّه بعد) لا تُطلب.
///   • قائمة شركتها تُقرأ بمفتاحها وصفوفها بمفتاحها (uuid كما هو).
/// المرحلة الثانية (١٨ ديسمبر — المالك: «فايبر اكس اكملها»؛ الخادم 1218fxm خلف fxw_routed): `fx_money` بردّ «شركاتي» ⇒ مالُ مشتركها
/// (التجديد، التسديد، إضافة الدين) مفتوحٌ للمالك بمرجع نافذته كبقيّة الشركات؛ وكلّ ما سواه مقفلٌ كما كان، والموظّف دائماً.

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) => ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

const _v = SimVariant(390, dark: false);
const _kA = 'c0000000000aa'; // المفتوحة (ساس)
const _kB = 'c0000000000bb'; // ساسٌ أخرى
const _kF = 'c0000000000ff'; // فايبر اكس
const _kT = 'c0000000000f1'; // الوطنيّ القديم (ftth)
const _fxIdx = '3f2a9c1e-5b7d-4e8f-9a0b-1c2d3e4f5a6b';
const _fxText = 'عمليّات فايبر اكس من صفحتها الآن';

/// الخادم كما سيكون بعد 1217fxr: لشركة فايبر اكس قراءات القائمة وحدها هنا، وكلّ ما سواها 409 COMPANY_ROUTE_NOT_ALLOWED (لا :idx
/// بالـuuid، ولا كتابة). غيرها يردّ بنجاحٍ عامّ.
class _Routed implements HttpClientAdapter {
  _Routed(this.inner);
  final HttpClientAdapter inner;
  /// المرحلة الثانية: نافذة مشتركها تسكّ مرجعاً، والتسديد بالمرجع ينجح (وبلاه 409 كالخادم).
  bool fxMoney = false;
  static final mintedRef = 'r_${'F' * 22}';
  final requests = <RequestOptions>[];

  List<RequestOptions> of(String method, String path, [String? key]) => [
        for (final o in requests)
          if (o.method == method && o.uri.path == path && (key == null || o.headers['x-company-key'] == key)) o,
      ];

  List<String> get writes => [
        for (final o in requests)
          if (o.method != 'GET' && !CompanyRoute.isRead(o.method, o.uri.path)) '${o.method} ${o.uri.path} ${o.headers['x-company-key']}'
      ];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final key = o.headers['x-company-key'] as String?;
    if (key == null) return inner.fetch(o, requestStream, cancelFuture);
    requests.add(o);
    final h = <String, List<String>>{
      'x-company-key': [key],
    };
    final path = o.uri.path;
    if (key == _kF) {
      if (fxMoney && o.method == 'GET' && path == '/api/v2/subscribers/$_fxIdx') {
        return _json(200, {
          'success': true,
          'data': {'idx': _fxIdx, 'username': 'fx.ali', 'firstname': 'علي', 'lastname': 'فايبر', 'notes': '-15000'},
        }, headers: {...h, 'x-company-ref': [mintedRef]});
      }
      if (fxMoney && o.method == 'POST' && path == '/api/v2/subscribers/$_fxIdx/pay-debt') {
        if (o.headers['x-company-ref'] != mintedRef) {
          return _json(409, {'success': false, 'code': 'COMPANY_REF_REQUIRED', 'message': 'تغيّرت بيانات النافذة'}, headers: h);
        }
        return _json(200, {
          'success': true,
          'data': {'idx': _fxIdx, 'username': 'fx.ali', 'amount_paid': 5000, 'previous_balance': -15000, 'new_balance': -10000,
            'remaining_debt': 10000, 'credit': 0},
        }, headers: h);
      }
      if (o.method == 'GET' && path == '/api/v2/subscribers') {
        return _json(200, {
          'success': true,
          'data': [
            {
              'idx': _fxIdx,
              'username': 'fx.ali',
              'firstname': 'علي',
              'lastname': 'فايبر',
              'profile_name': 'FX 50',
              'expiration': '2026-12-25 14:30:00',
              'remaining_days': 8,
              'enabled': 1,
              'notes': '-15000',
            },
          ],
        }, headers: h);
      }
      return _json(409, {'success': false, 'code': 'COMPANY_ROUTE_NOT_ALLOWED', 'message': 'هذه الصفحة لا تعمل بعد من «كل الشركات»'},
          headers: h);
    }
    return _json(200, {'success': true, 'data': <String, Object>{}}, headers: h);
  }

  @override
  void close({bool force = false}) {}
}

Subscriber _fxSub() => Subscriber.fromJson({
      'idx': _fxIdx,
      'username': 'fx.ali',
      'firstname': 'علي',
      'lastname': 'فايبر',
      'phone': '07801112233',
      'profile_name': 'FX 50',
      'expiration': '2026-12-25 14:30:00',
      'remaining_days': 8,
      'online_status': 1,
      'enabled': 1,
      'notes': '-15000',
    }).withCompany(_kF);

Subscriber _sasSub(String? key) => Subscriber.fromJson({
      'idx': '1520',
      'username': 'ali.k',
      'firstname': 'علي',
      'lastname': 'كريم',
      'profile_name': 'Economy',
      'expiration': '2026-12-25 14:30:00',
      'remaining_days': 12,
      'enabled': 1,
      'notes': '-15000',
    }).withCompany(key);

Map<String, Object?> _companies({bool withFx = true, Object? fxMoney}) => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kA, 'code': 'supernet', 'username': 'admin@a', 'name': 'شركة ألف', 'status': 'ok', 'admin_id': '2', 'ns': 'nA'},
        {'key': _kB, 'code': 'jt', 'username': 'admin@b', 'name': 'شركة باء', 'status': 'ok', 'admin_id': 'jt:7', 'ns': 'nB'},
        if (withFx)
          {
            'key': _kF, 'code': 'fiberx', 'provider': 'fiberx', 'username': 'fx@f', 'name': 'فايبر فاء', 'status': 'ok', 'admin_id': 'fiberx:9',
            'ns': 'nF', if (fxMoney != null) 'fx_money': fxMoney,
          },
        {'key': _kT, 'code': 'ftth-iq', 'provider': 'ftth', 'username': 'ft@t', 'name': 'الوطني القديم', 'status': 'ok', 'admin_id': 'ftth-iq:4', 'ns': 'nT'},
      ],
    };

void main() {
  late SimServer server;
  late _Routed srv;
  final origToken = AccountApi.tokenSource;
  setUpAll(simSetUpAll);
  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'myservices'});
    srv = _Routed(server);
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct-1';
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    SubscribersApi.clearAllCaches();
    MergedMode.reset();
    CompanyRoute.debugReset();
  });
  tearDown(() {
    AccountApi.tokenSource = origToken;
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    MergedMode.reset();
    CompanyRoute.debugReset();
  });

  Future<void> enterMerged(WidgetTester t, {bool withFx = true, Object? fxMoney}) async {
    MergedMode.fetchRaw = () async => _companies(withFx: withFx, fxMoney: fxMoney);
    srv.fxMoney = fxMoney == true;
    await t.runAsync(() => MergedMode.load(fresh: true));
    MergedMode.active.value = true;
  }

  Future<void> pumpMore(WidgetTester t, [int n = 4]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  group('الشركة والقفل والإخفاء', () {
    testWidgets('فايبر اكس تدخل الدمج حين يعدّها الخادم؛ الوطنيّ القديم لا — وبلاها (مفتاحٌ مطفأ) لا أثر', (t) async {
      await enterMerged(t);
      final fx = MergedMode.companyOf(_kF)!;
      expect([fx.provider, fx.appCapable, fx.usable], [MergedProvider.fiberx, true, true]);
      final ft = MergedMode.companyOf(_kT)!;
      expect([ft.appCapable, ft.usable], [false, false], reason: 'الوطنيّ القديم من الموقع');
      expect(MergedMode.usable.map((c) => c.key), [_kA, _kB, _kF]);
      await t.runAsync(() async {
        MergedMode.reset();
        MergedMode.fetchRaw = () async => _companies(withFx: false);
        await MergedMode.load(fresh: true);
      });
      expect(MergedMode.usable.map((c) => c.key), [_kA, _kB], reason: 'لا يعدّها الخادم ⇒ لا تظهر');
    });

    testWidgets('قفل الكتابة: شركة فايبر اكس بسببها للمالك وللموظّف؛ الساس للمالك بلا قفل كما كان؛ بلا مفتاح لا قفل', (t) async {
      await enterMerged(t);
      expect(MergedMode.writeLockFor(_kF), MergedMode.fiberxReadOnlyText);
      expect(MergedMode.fiberxReadOnlyText, startsWith(_fxText));
      expect(MergedOps.writeLock(_fxSub()), MergedMode.fiberxReadOnlyText);
      expect(MergedOps.writeLockAt(_kF), MergedMode.fiberxReadOnlyText);
      expect(MergedMode.writeLockFor(_kB), isNull, reason: 'المالك: الخادم يحكم كما كان');
      expect(MergedMode.writeLockFor(null), isNull);
      expect(MergedOps.writeLock(_sasSub(null)), isNull);
      PermissionsService.debugSet(isEmployee: true);
      expect(MergedMode.writeLockFor(_kF), MergedMode.fiberxReadOnlyText, reason: 'والموظّف كذلك');
    });

    testWidgets('الإخفاء بمزوّد الصفّ: فايبر اكس ما لا يخدمه + الملاحظة الخاصّة؛ المال المعروض لا يُخفى؛ غيره لا إخفاء', (t) async {
      await enterMerged(t);
      final fx = _fxSub();
      expect(isFiberxRow(fx), isTrue);
      for (final k in [
        'subscribers.extend', 'subscribers.edit', 'subscribers.toggle', 'subscribers.disconnect', 'subscribers.add_credit',
        'subscribers.delete', 'subscribers.edit_location', 'reports.sessions', 'subscribers.private_note',
      ]) {
        expect(rowProviderHidesAction(fx, k), isTrue, reason: k);
      }
      for (final k in ['subscribers.pay_debt', 'subscribers.add_debt', 'subscribers.activate', 'subscribers.discount', 'activity-log']) {
        expect(rowProviderHidesAction(fx, k), isFalse, reason: k);
      }
      for (final s in [_sasSub(_kB), _sasSub(_kA), _sasSub(null)]) {
        expect(isFiberxRow(s), isFalse);
        expect(rowProviderHidesAction(s, 'subscribers.extend'), isFalse);
        expect(rowProviderHidesAction(s, 'subscribers.private_note'), isFalse);
      }
    });
  });

  group('المرحلة الثانية: التسديد والدين والتفعيل (fx_money)', () {
    testWidgets('fx_money يُقرأ منطقيّاً وحده: true/false كما هو، وغيابه أو غير المنطقيّ ⇒ null', (t) async {
      for (final (v, want) in <(Object?, bool?)>[(true, true), (false, false), (null, null), ('yes', null), (1, null)]) {
        final l = MergedCompany.listFrom([
          {'key': _kF, 'code': 'fiberx', 'provider': 'fiberx', 'username': 'fx@f', 'name': 'ف', 'status': 'ok', if (v != null) 'fx_money': v},
          {'key': _kB, 'code': 'jt', 'username': 'b', 'name': 'ب', 'status': 'ok'},
        ]);
        expect(l.first.fxMoney, want, reason: '$v');
        expect(l.last.fxMoney, isNull, reason: 'غير فايبر اكس بلا حقل');
      }
    });

    testWidgets('القفل: مالُ مشترك فايبر اكس مفتوحٌ للمالك حين fx_money وحده؛ بقيّة كتاباته مقفلة؛ والموظّف دائماً؛ وغيرها كما كان', (t) async {
      await enterMerged(t, fxMoney: true);
      expect(MergedMode.companyOf(_kF)!.fxMoney, isTrue);
      expect(MergedMode.writeLockFor(_kF, money: true), isNull);
      expect(MergedOps.moneyLock(_fxSub()), isNull);
      expect(MergedOps.moneyLockAt(_kF), isNull);
      expect(MergedMode.writeLockFor(_kF), MergedMode.fiberxReadOnlyText, reason: 'بقيّة الكتابات مقفلة');
      expect(MergedOps.writeLock(_fxSub()), MergedMode.fiberxReadOnlyText);
      expect(MergedOps.moneyLock(_sasSub(_kB)), isNull, reason: 'الساس للمالك كما كان');
      expect(MergedOps.moneyLock(_sasSub(null)), isNull);
      PermissionsService.debugSet(isEmployee: true);
      expect(MergedOps.moneyLock(_fxSub()), MergedMode.fiberxReadOnlyText, reason: 'الموظّف لا يوجَّه لفايبر اكس');
      PermissionsService.debugSet(isEmployee: false);
      for (final fm in <Object?>[false, null, 'yes']) {
        await t.runAsync(() async {
          MergedMode.reset();
          MergedMode.fetchRaw = () async => _companies(fxMoney: fm);
          await MergedMode.load(fresh: true);
        });
        expect(MergedOps.moneyLock(_fxSub()), MergedMode.fiberxReadOnlyText, reason: 'fx_money=$fm ⇒ مقفل');
      }
    });

    testWidgets('التسديد موجَّهٌ لشركتها: نافذة المشترك (uuid) تسكّ المرجع أوّلاً ثمّ الكتابة بمرجعها ومفتاحها', (t) async {
      await enterMerged(t, fxMoney: true);
      final r = await t.runAsync(() => MergedOps.write(_fxSub(), () => SubscribersApi.payDebt(idx: _fxIdx, amount: 5000)));
      expect(r!.ok, isTrue, reason: '${r.message}');
      final get = srv.of('GET', '/api/v2/subscribers/$_fxIdx', _kF);
      final pay = srv.of('POST', '/api/v2/subscribers/$_fxIdx/pay-debt', _kF);
      expect([get.length, pay.length], [1, 1]);
      expect(pay.single.headers['x-company-ref'], _Routed.mintedRef);
      expect(server.calls('POST', '/api/v2/subscribers/$_fxIdx/pay-debt'), isEmpty, reason: 'لا شيء للمفتوحة');
      expect(CompanyRefs.mintOf('GET', '/api/v2/subscribers/$_fxIdx/activation-data')?.kind, CompanyRefKind.activate);
      expect(CompanyRefs.requireOf('POST', '/api/v2/subscribers/$_fxIdx/activate')?.kind, CompanyRefKind.activate);
      expect(CompanyRefs.requireOf('POST', '/api/v2/subscribers/$_fxIdx/add-debt')?.idx, _fxIdx);
    });

    testWidgets('صفحة مشترك فايبر اكس وfx_money: «تسديد» يفتح نافذته بلا سبب القفل، و«تجديد الاشتراك» حيّ؛ بلا fx_money مقفلان كما كانا', (t) async {
      await enterMerged(t, fxMoney: true);
      await pumpSim(t, _v, home: (_) => SubscriberDetailScreen(sub: _fxSub()), settle: false);
      await pumpMore(t);
      expect(find.text('تمديد'), findsNothing, reason: 'فايبر اكس لا يخدم التمديد');
      expect(find.text('تعديل'), findsNothing);
      final pay = find.text('تسديد');
      expect(pay, findsWidgets);
      await t.tap(pay.first);
      await pumpMore(t, 3);
      expect(find.textContaining(_fxText), findsNothing, reason: 'لا قفل');
      expect(find.text('تسديد دين'), findsWidgets, reason: 'نافذة التسديد');
      expect(srv.writes, isEmpty, reason: 'لا كتابة قبل التأكيد');
      expect(t.takeException(), isNull);
      await close(t);
    });
  });

  group('القائمة وصفحة المشترك', () {
    testWidgets('قائمة شركة فايبر اكس بمفتاحها، وصفّها بمفتاحها ومعرّفه uuid كما هو ودينه', (t) async {
      await enterMerged(t);
      final l = await t.runAsync(() => MergedSubscribers.fetchCompany(MergedMode.companyOf(_kF)!, fresh: true));
      // صفٌّ يحسم «كبير؟» ثمّ القائمة — كلاهما بمفتاحها
      expect(srv.of('GET', '/api/v2/subscribers', _kF), isNotEmpty);
      expect(srv.of('GET', '/api/v2/subscribers').every((o) => o.headers['x-company-key'] == _kF), isTrue);
      expect(server.calls('GET', '/api/v2/subscribers'), isEmpty, reason: 'لا شيء للمفتوحة');
      final rows = l!.rows!;
      expect(rows, hasLength(1));
      expect([rows.single.idx, rows.single.companyKey, rows.single.username], [_fxIdx, _kF, 'fx.ali']);
      expect(rows.single.hasDebt, isTrue);
    });

    testWidgets('صفحة مشترك فايبر اكس: لا تمديد/تعديل/تعطيل، «تسديد» مقفلٌ بمكانه بسببها ولا يُرسل شيء، والملاحظة لا تُطلب', (t) async {
      await enterMerged(t);
      await pumpSim(t, _v, home: (_) => SubscriberDetailScreen(sub: _fxSub()), settle: false);
      await pumpMore(t);
      expect(find.textContaining('علي فايبر'), findsWidgets);
      expect(find.text('تمديد'), findsNothing, reason: 'فايبر اكس لا يخدم التمديد');
      expect(find.text('تعديل'), findsNothing);
      expect(srv.requests.where((o) => o.uri.path.endsWith('/private-note')), isEmpty, reason: 'الملاحظة برقمه لا تُطلب');
      final pay = find.text('تسديد');
      expect(pay, findsWidgets, reason: 'المال المعروض بمكانه');
      await t.tap(pay.first);
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(find.textContaining(_fxText), findsWidgets, reason: 'السبب بمكانه');
      expect(srv.writes, isEmpty, reason: 'لا كتابة');
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('صفّ ساس شركةٍ أخرى كما كان: «تمديد» ظاهرٌ والملاحظة تُطلب بمفتاحه', (t) async {
      await enterMerged(t);
      await pumpSim(t, _v, home: (_) => SubscriberDetailScreen(sub: _sasSub(_kB)), settle: false);
      await pumpMore(t);
      expect(find.text('تمديد'), findsWidgets);
      expect(srv.requests.where((o) => o.uri.path == '/api/v2/subscribers/1520/private-note' && o.headers['x-company-key'] == _kB), isNotEmpty);
      await close(t);
    });
  });
}
