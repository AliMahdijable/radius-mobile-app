import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/debt_cutoff_api.dart';
import 'package:rad_mysvcs/api/debt_cutoff_manual_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/screens/debt_cutoff/dc_schedule_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «مواعيد الإيقاف» قسمٌ موجَّه في «كل الشركات» (١٧ ديسمبر — المالك: «اكو هواي ميزات ما مفتوحة بالشركتين… حتى تعممها»؛ الخادم
/// dc_routed + companyRoutingAllow dc-upcoming/dc-me/dc-postpone…):
///   • مواعيد الشركة المختارة وصلاحيّاتها بمفتاحها — لا قراءة للمفتوحة، ولا تُمسّ حالة المفتوحة العامّة (الجرس والقوائم).
///   • كتابتها الموجَّهة غير مُعلَنة ⇒ قرارات السطر مقفلةٌ بمكانها بسببها، والسجلّ وفتح المشترك باقيان؛ ولا تحديد جماعيّ.
///   • مُعلَنة ⇒ التأجيل والإيقاف و«لا يُوقَف» لمشتركٍ واحد بنافذته (idx واليوزر ومفتاحه، ومرجعها في شركته)، و«إيقاف بتاريخ» برقمه.
///   • حالة المفتوحة العامّة («إيقاف المدينين» وعلامات القائمة) تُقرأ للمفتوحة صراحةً ولو كان القسم موجَّهاً تحتها.
///   • ايرث لنك بمفتاحها كذلك (فايبر اكس والوطني لا يدخلان شريط الشركات بالتطبيق).
const _v = SimVariant(390, dark: false);
const _kA = 'c0000000000aa'; // المفتوحة (ساس)
const _kB = 'c0000000000bb'; // ساسٌ أخرى
const _kE = 'c0000000000ee'; // ايرث لنك
const _kF = 'c0000000000ff'; // فايبر اكس
const _lockText = 'من صفحتها الآن';

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) => ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

String _refOf(String key, String idx) => 'r_${key.substring(1)}x${idx.padLeft(9, '0')}';

String _iso(Duration d) => DateTime.now().toUtc().add(d).toIso8601String();

/// خادم الطلبات الموجَّهة: يصدي المفتاح، يسكّ مرجع النافذة على GET المشترك، ويرفض كتابات المشترك بلا مرجعها الصحيح (bodySubject
/// idxUser)؛ و[routedWrites] ما يعلنه لقراءات القسم (null = لا يعلنه).
class _Routed implements HttpClientAdapter {
  _Routed(this.inner);
  final HttpClientAdapter inner;
  final requests = <RequestOptions>[];
  bool? routedWrites = false;

  List<RequestOptions> of(String method, String path, [String? key]) => [
        for (final o in requests)
          if (o.method == method && o.uri.path == path && (key == null || o.headers['x-company-key'] == key)) o,
      ];

  Map<String, dynamic> get _flag => {if (routedWrites != null) 'routed_writes': routedWrites};

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final key = o.headers['x-company-key'] as String?;
    if (key == null) return inner.fetch(o, requestStream, cancelFuture);
    requests.add(o);
    final h = <String, List<String>>{
      'x-company-key': [key],
    };
    final path = o.uri.path;
    final detail = RegExp(r'^/api/v2/subscribers/(\d+)$').firstMatch(path);
    if (o.method == 'GET' && detail != null) {
      return _json(200, {
        'success': true,
        'data': {'idx': detail.group(1), 'username': 'ali.k'}
      }, headers: {
        ...h,
        'x-company-ref': [_refOf(key, detail.group(1)!)]
      });
    }
    if (o.method == 'GET' && path == '/api/v2/subscribers') {
      return _json(
          200,
          {
            'success': true,
            'data': [
              {'idx': '1520', 'username': 'ali.k', 'firstname': 'علي', 'lastname': 'كريم', 'profile_name': 'Economy', 'profile_id': 7, 'notes': '-25000'},
            ],
          },
          headers: h);
    }
    if (o.method == 'GET' && path == '/api/v2/debt-cutoff/me') {
      return _json(
          200,
          {
            'success': true,
            'data': {
              'feature_enabled': true,
              'can_manage': true,
              'can_toggle': true,
              'can_view': true,
              'can_postpone': true,
              'can_cancel': true,
              ..._flag,
            },
          },
          headers: h);
    }
    if (o.method == 'GET' && path == '/api/v2/debt-cutoff/upcoming') {
      return _json(
          200,
          {
            'success': true,
            'data': {
              'enabled': true,
              'mode': 'ask',
              'reasons': [
                {'code': 'promise', 'label': 'وعد بالتسديد'},
                {'code': 'manager', 'label': 'بطلب المدير'},
                {'code': 'other', 'label': 'أخرى'},
              ],
              'limits': {'max_days': 3, 'per_30d': 2},
              'window_days': 30,
              'items': [
                {
                  'kind': 'grace',
                  'status': 'due',
                  'bucket': 'today',
                  'sub': 'i:1520',
                  'idx': '1520',
                  'username': 'ali.k',
                  'name': 'علي كريم',
                  'at': _iso(Duration.zero),
                  'due_total': 25000,
                  'balance': -25000,
                  'mode': 'ask',
                  'postpones_30d': 0,
                },
                {
                  'kind': 'manual',
                  'status': 'pending',
                  'bucket': 'today',
                  'sub': 'i:1521',
                  'idx': '1521',
                  'username': 'm.one',
                  'id': 11,
                  'at': _iso(const Duration(hours: 2)),
                  'due_total': 20000,
                  'mode': 'disable',
                  'warn': true,
                  'postpones_30d': 0,
                },
              ],
              ..._flag,
            },
          },
          headers: h);
    }
    if (o.method == 'POST' && RegExp(r'^/api/v2/debt-cutoff/(postpone|disable|enable|exempt)$').hasMatch(path)) {
      final b = Map<String, dynamic>.from(o.data as Map);
      if (o.headers['x-company-ref'] != _refOf(key, '${b['idx']}')) {
        return _json(409, {'success': false, 'code': 'COMPANY_REF_REQUIRED', 'message': 'لم يُنفَّذ شيء'}, headers: h);
      }
      return switch (path.split('/').last) {
        'postpone' => _json(
            200,
            {
              'success': true,
              'data': {'postponed': 1, 'until': DateTime.now().add(const Duration(days: 2)).millisecondsSinceEpoch}
            },
            headers: h),
        'disable' => _json(
            200,
            {
              'success': true,
              'data': {'disabled': 1, 'results': []}
            },
            headers: h),
        'enable' => _json(
            200,
            {
              'success': true,
              'data': {'enabled': 1, 'results': []}
            },
            headers: h),
        _ => _json(
            200,
            {
              'success': true,
              'data': {'exempt': true}
            },
            headers: h),
      };
    }
    if (o.method == 'DELETE' && path == '/api/v2/debt-cutoff/manual/11') return _json(200, {'success': true}, headers: h);
    if (o.method == 'POST' && path == '/api/v2/debt-cutoff/manual/11/postpone') {
      return _json(
          200,
          {
            'success': true,
            'item': {'run_at': DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch}
          },
          headers: h);
    }
    if (o.method == 'GET' && path == '/api/v2/debt-cutoff/postpones') {
      return _json(
          200,
          {
            'success': true,
            'data': {'items': [], 'postpones_30d': 0, 'window_days': 30}
          },
          headers: h);
    }
    return _json(200, {'success': true}, headers: h);
  }

  @override
  void close({bool force = false}) {}
}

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
    DebtCutoffState.reset();
    DcManualMarks.reset();
  });
  tearDown(() {
    AccountApi.tokenSource = origToken;
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    MergedMode.reset();
    CompanyRoute.debugReset();
    DebtCutoffState.reset();
    DcManualMarks.reset();
  });

  Future<void> enterMerged(WidgetTester t) async {
    MergedMode.fetchRaw = () async => {
          'routing': true,
          'writes': true,
          'companies': [
            {'key': _kA, 'code': 'supernet', 'username': 'admin@a', 'name': 'شركة ألف', 'status': 'ok', 'admin_id': '2', 'ns': 'nA'},
            {'key': _kB, 'code': 'jt', 'username': 'admin@b', 'name': 'شركة باء', 'status': 'ok', 'admin_id': 'jt:7', 'ns': 'nB'},
            {
              'key': _kE,
              'code': 'earthlink',
              'provider': 'earthlink',
              'username': 'el@e',
              'name': 'ايرث هاء',
              'status': 'ok',
              'admin_id': 'earthlink:5',
              'ns': 'nE'
            },
            {'key': _kF, 'code': 'fiberx', 'provider': 'fiberx', 'username': 'fx@f', 'name': 'فايبر فاء', 'status': 'ok', 'admin_id': 'fiberx:9', 'ns': 'nF'},
          ],
        };
    await t.runAsync(() => MergedMode.load(fresh: true));
    MergedMode.active.value = true;
  }

  Future<void> openSection(WidgetTester t, String key) async {
    MergedMode.focus.value = key;
    await pumpSim(t, _v, home: (_) => DcScheduleScreen.mergedPage(), settle: false);
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  Future<void> openRow(WidgetTester t, String rowKey) async {
    await t.tap(find.byKey(ValueKey(rowKey)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
  }

  Future<void> pumpMore(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
  }

  List<String?> keysOf(List<RequestOptions> l) => [for (final o in l) o.headers['x-company-key'] as String?];

  ListTile tile(WidgetTester t, String id) => t.widget<ListTile>(find.byKey(ValueKey('dcs-act-$id')));

  testWidgets('قسمٌ موجَّه: مواعيد الشركة المختارة وصلاحيّاتها بمفتاحها — لا قراءة للمفتوحة ولا تُمسّ حالتها العامّة، ولا تحديد جماعيّ', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openSection(t, _kB);
    expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/upcoming')), [_kB]);
    expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/me')), [_kB]);
    expect(server.calls('GET', '/api/v2/debt-cutoff/upcoming'), isEmpty, reason: 'لا قراءة للمفتوحة');
    expect(server.calls('GET', '/api/v2/debt-cutoff/me'), isEmpty);
    expect(DebtCutoffState.last, isNull, reason: 'صلاحيّات شركةٍ أخرى لا تُكتب في حالة المفتوحة');
    expect(DebtCutoffState.gate.value, isNull);
    expect(find.byKey(const ValueKey('dcs-row-grace-i:1520')), findsOneWidget);
    expect(find.byKey(const ValueKey('dcs-select')), findsNothing, reason: 'التحديد الجماعيّ للمفتوحة وحدها');
    await close(t);
  });

  testWidgets('حالة المفتوحة العامّة تُقرأ للمفتوحة ولو كان القسم موجَّهاً تحتها', (t) async {
    await enterMerged(t);
    await openSection(t, _kB);
    srv.requests.clear();
    await t.runAsync(() async {
      await DebtCutoffState.refresh();
      await DcManualMarks.load(force: true);
    });
    expect(srv.of('GET', '/api/v2/debt-cutoff/me'), isEmpty, reason: 'لا تُوجَّه لشركة القسم');
    expect(srv.of('GET', '/api/v2/debt-cutoff/manual'), isEmpty);
    expect(server.calls('GET', '/api/v2/debt-cutoff/me'), hasLength(1));
    expect(server.calls('GET', '/api/v2/debt-cutoff/manual'), hasLength(1));
    await close(t);
  });

  testWidgets('الكتابة الموجَّهة غير مُعلَنة ⇒ قرارات السطر مقفلةٌ بسببها، والسجلّ وفتح المشترك باقيان', (t) async {
    await enterMerged(t);
    for (final flag in <bool?>[false, null]) {
      srv.routedWrites = flag;
      await openSection(t, _kB);
      await openRow(t, 'dcs-row-grace-i:1520');
      for (final id in ['postpone', 'exempt', 'disable']) {
        expect(tile(t, id).onTap, isNull, reason: '$id ($flag)');
      }
      expect(find.descendant(of: find.byKey(const ValueKey('dcs-act-postpone')), matching: find.textContaining(_lockText)), findsOneWidget);
      expect(tile(t, 'history').onTap, isNotNull);
      expect(tile(t, 'open').onTap, isNotNull);
      await close(t);
    }
    expect([
      for (final o in srv.requests)
        if (o.method != 'GET') '${o.method} ${o.uri.path}'
    ], isEmpty);
  });

  testWidgets('مُعلَنة: التأجيل لمشتركٍ واحد بنافذته — idx واليوزر ومفتاحه ومرجعها في شركته — لا شيء للمفتوحة', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openSection(t, _kB);
    await openRow(t, 'dcs-row-grace-i:1520');
    await t.tap(find.byKey(const ValueKey('dcs-act-postpone')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('dc-decision-sheet')), findsOneWidget);
    expect(find.textContaining('«شركة باء»'), findsWidgets, reason: 'الورقة تسمّي شركة القسم');
    await t.tap(find.byKey(const ValueKey('dc-decision-day-2')));
    await t.tap(find.byKey(const ValueKey('dc-decision-reason-promise')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const ValueKey('dc-decision-save')));
    await pumpMore(t);
    expect(srv.of('GET', '/api/v2/subscribers/1520', _kB), hasLength(1), reason: 'نافذة المشترك تُسكّ أوّلاً');
    final post = srv.of('POST', '/api/v2/debt-cutoff/postpone').single;
    expect(post.headers['x-company-key'], _kB);
    expect(post.headers['x-company-ref'], _refOf(_kB, '1520'));
    expect(post.data, {
      'subs': ['i:1520'],
      'idx': '1520',
      'username': 'ali.k',
      'days': 2,
      'reason': 'promise'
    });
    expect(server.calls('POST', '/api/v2/debt-cutoff/postpone'), isEmpty);
    expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/upcoming')), [_kB, _kB], reason: 'يُعاد قراءته من شركته');
    await close(t);
  });

  testWidgets('مُعلَنة: الإيقاف و«لا يُوقَف» بنافذته في شركته، و«إيقاف بتاريخ» يُلغى ويُؤجَّل برقمه هناك', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openSection(t, _kB);

    await openRow(t, 'dcs-row-grace-i:1520');
    await t.tap(find.byKey(const ValueKey('dcs-act-disable')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('«شركة باء»'), findsWidgets);
    await t.tap(find.text('إيقاف').last);
    await pumpMore(t);
    final dis = srv.of('POST', '/api/v2/debt-cutoff/disable').single;
    expect([dis.headers['x-company-key'], dis.headers['x-company-ref']], [_kB, _refOf(_kB, '1520')]);
    expect(dis.data, {
      'subs': ['i:1520'],
      'idx': '1520',
      'username': 'ali.k'
    });
    await t.pump(const Duration(seconds: 5));

    await openRow(t, 'dcs-row-grace-i:1520');
    await t.tap(find.byKey(const ValueKey('dcs-act-exempt')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('dc-exempt-sheet')), findsOneWidget);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('dc-exempt-save')), matching: find.text('حفظ')));
    await pumpMore(t);
    final ex = srv.of('POST', '/api/v2/debt-cutoff/exempt').single;
    expect([ex.headers['x-company-key'], ex.headers['x-company-ref']], [_kB, _refOf(_kB, '1520')]);
    expect((ex.data as Map)['idx'], '1520');
    expect((ex.data as Map)['username'], 'ali.k');
    expect((ex.data as Map).containsKey('sub'), isFalse, reason: 'الموجَّه بـidx واليوزر لا بمفتاح الدفتر');
    await t.pump(const Duration(seconds: 5));

    await openRow(t, 'dcs-row-manual-11');
    await t.tap(find.byKey(const ValueKey('dcs-act-cancel')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.byKey(const ValueKey('dc-decision-reason-manager')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const ValueKey('dc-decision-save')));
    await pumpMore(t);
    expect(keysOf(srv.of('DELETE', '/api/v2/debt-cutoff/manual/11')), [_kB]);
    await t.pump(const Duration(seconds: 5));

    await openRow(t, 'dcs-row-manual-11');
    await t.tap(find.byKey(const ValueKey('dcs-act-postpone')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.byKey(const ValueKey('dc-decision-day-1')));
    await t.tap(find.byKey(const ValueKey('dc-decision-reason-promise')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const ValueKey('dc-decision-save')));
    await pumpMore(t);
    expect(keysOf(srv.of('POST', '/api/v2/debt-cutoff/manual/11/postpone')), [_kB]);

    for (final p in ['/api/v2/debt-cutoff/disable', '/api/v2/debt-cutoff/exempt', '/api/v2/debt-cutoff/manual/11/postpone']) {
      expect(server.calls('POST', p), isEmpty, reason: 'لا شيء للمفتوحة: $p');
    }
    expect(server.calls('DELETE', '/api/v2/debt-cutoff/manual/11'), isEmpty);
    await close(t);
  });

  testWidgets('«افتح المشترك» من القسم: صفّه من قائمة شركته — لا بحث المفتوحة', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openSection(t, _kB);
    await openRow(t, 'dcs-row-grace-i:1520');
    await t.tap(find.byKey(const ValueKey('dcs-act-open')));
    await pumpMore(t);
    expect(keysOf(srv.of('GET', '/api/v2/subscribers')), contains(_kB));
    expect(server.calls('GET', '/api/v2/subscribers'), isEmpty, reason: 'لا بحث في قائمة المفتوحة');
    expect(find.textContaining('تعذّر إيجاد المشترك'), findsNothing);
    await close(t);
  });

  testWidgets('ايرث لنك: القسم بمفتاحها (فايبر اكس تدخل الشريط منذ ١٧ ديسمبر حين يعدّها الخادم — tests/merged_fiberx_test)', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openSection(t, _kE);
    expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/upcoming')), [_kE]);
    expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/me')), [_kE]);
    expect(server.calls('GET', '/api/v2/debt-cutoff/upcoming'), isEmpty);
    expect(MergedMode.usable.map((c) => c.key), contains(_kF));
    await close(t);
  });
}
