import 'dart:convert';
import 'dart:io';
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
import 'package:rad_mysvcs/screens/reports/debt_cutoff_manual_screen.dart' show DcManualScreen;
import 'package:rad_mysvcs/screens/reports/debt_cutoff_screen.dart';
import 'package:rad_mysvcs/screens/reports/reports_hub_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/widgets/merged_section.dart';

import 'debt_cutoff/dc_server.dart';
import 'sim_el/sim_harness.dart';

/// «إيقاف المدينين» (الشاشة الرئيسيّة وما تفتحه) قسمٌ موجَّه في «كل الشركات» (١٧ ديسمبر — المالك: «اكو هواي ميزات ما مفتوحة
/// بالشركتين… حتى تعممها»؛ الخادم dc_routed + companyRoutingAllow dc-*). ردود الشركة المختارة من عقد الخادم الحقيقيّ (DcFakeServer):
///   • القراءات كلّها بمفتاحها (الصلاحيّات، القائمة، «لا يُوقَف»، القواعد، «مواعيد الإيقاف») — لا شيء للمفتوحة، ولا حالة المفتوحة
///     العامّة ولا علامات قائمتها.
///   • كتابتها الموجَّهة غير مُعلَنة ⇒ كلّ زرّ كتابةٍ مقفلٌ بمكانه بسببها (لا «ليس لديك صلاحيّة»).
///   • مُعلَنة ⇒ الإيقاف والتأجيل و«لا يُوقَف» (وإرجاعه) والتشغيل لمشتركٍ واحد بنافذته (idx واليوزر ومفتاحه، ومرجعها)؛ و«إيقاف الكلّ»
///     والتحديد والإضافة بالبحث للمفتوحة وحدها؛ والإعدادات (باقاتها ومدراؤها ومعاينتها وحفظها) والقواعد (ساس وحدها) و«مواعيد
///     الإيقاف» (الإلغاء برقمه) لها صراحةً.
///   • كرت «التقارير» في «كل الشركات» يفتح القسم.
const _v = SimVariant(390, dark: false);
const _kA = 'c0000000000aa'; // المفتوحة (ساس)
const _kB = 'c0000000000bb'; // ساسٌ أخرى
const _kE = 'c0000000000ee'; // ايرث لنك
const _lockText = 'من صفحتها الآن';
const _oneText = 'لمشتركٍ واحد';

String _refOf(String key, String idx) => 'r_${key.substring(1)}x${idx.padLeft(9, '0')}';

Map<String, dynamic> _load(String f) => jsonDecode(File('test/debt_cutoff/$f').readAsStringSync()) as Map<String, dynamic>;

ResponseBody _json(int status, Object body, Map<String, List<String>> headers) => ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers
    });

/// الشركة المختارة: عقد الخادم ([co]) خلف التوجيه — يصدي المفتاح، يسكّ مرجع النافذة على GET المشترك، ويرفض كتابات المشترك بلا
/// مرجعها الصحيح (bodySubject idxUser)، ويعلن [routedWrites] بقراءتي الصلاحيّات والقائمة (null = لا يعلنه).
class _Routed implements HttpClientAdapter {
  _Routed(this.open, this.co, this.manual);
  final HttpClientAdapter open;
  final DcFakeServer co;
  final Map<String, dynamic> manual;
  final requests = <RequestOptions>[];
  bool? routedWrites = false;

  static const _subjectWrites = {
    '/api/v2/debt-cutoff/exempt',
    '/api/v2/debt-cutoff/postpone',
    '/api/v2/debt-cutoff/disable',
    '/api/v2/debt-cutoff/enable',
    '/api/v2/debt-cutoff/manual',
    '/api/v2/debt-cutoff/due',
  };

  List<RequestOptions> of(String method, String path, [String? key]) => [
        for (final o in requests)
          if (o.method == method && o.uri.path == path && (key == null || o.headers['x-company-key'] == key)) o,
      ];

  List<String> get writes => [
        for (final o in requests)
          if (o.method != 'GET' && !CompanyRoute.isRead(o.method, o.uri.path)) '${o.method} ${o.uri.path}'
      ];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final key = o.headers['x-company-key'] as String?;
    if (key == null) return open.fetch(o, requestStream, cancelFuture);
    requests.add(o);
    final h = <String, List<String>>{
      'x-company-key': [key],
    };
    final path = o.uri.path;
    final detail = RegExp(r'^/api/v2/subscribers/(\d+)$').firstMatch(path);
    if (o.method == 'GET' && detail != null) {
      return _json(200, {
        'success': true,
        'data': {'idx': detail.group(1)}
      }, {
        ...h,
        'x-company-ref': [_refOf(key, detail.group(1)!)]
      });
    }
    if (o.method == 'POST' && _subjectWrites.contains(path)) {
      final b = Map<String, dynamic>.from(o.data as Map);
      if (b['idx'] == null || o.headers['x-company-ref'] != _refOf(key, '${b['idx']}')) {
        return _json(409, {'success': false, 'code': 'COMPANY_REF_REQUIRED', 'message': 'لم يُنفَّذ شيء'}, h);
      }
    }
    if (o.method == 'GET' && path == '/api/v2/debt-cutoff/manual') return _json(200, (manual['list_pending'] as Map)['body'] as Object, h);
    if (o.method == 'DELETE' && RegExp(r'^/api/v2/debt-cutoff/manual/\d+$').hasMatch(path)) {
      return _json(200, (manual['cancel'] as Map)['body'] as Object, h);
    }
    final r = await co.fetch(o, requestStream, cancelFuture);
    final raw = utf8.decode(await r.stream.expand((x) => x).toList());
    Object? body = raw.isEmpty ? null : jsonDecode(raw);
    if (o.method == 'GET' && (path == '/api/v2/debt-cutoff/me' || path == '/api/v2/debt-cutoff/list') && body is Map && body['data'] is Map) {
      body = {
        ...body,
        'data': {...(body['data'] as Map), if (routedWrites != null) 'routed_writes': routedWrites},
      };
    }
    return _json(r.statusCode, body ?? const {}, h);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  final base = _load('server_contract_debt_cutoff.json');
  final adv = _load('server_contract_debt_cutoff_adv.json');
  final rules = _load('server_contract_debt_cutoff_rules.json');
  final manual = _load('server_contract_debt_cutoff_manual.json');

  late SimServer server;
  late _Routed srv;
  final origToken = AccountApi.tokenSource;
  setUpAll(simSetUpAll);
  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'myservices'});
    srv = _Routed(server, DcFakeServer({...base, 'exempt_list': adv['exempt_list']}, rules: rules), manual);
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
          ],
        };
    await t.runAsync(() => MergedMode.load(fresh: true));
    MergedMode.active.value = true;
  }

  Future<void> pumpMore(WidgetTester t, [int n = 4]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
  }

  Future<void> openSection(WidgetTester t, String key) async {
    MergedMode.focus.value = key;
    await pumpSim(t, _v, home: (_) => DebtCutoffScreen.mergedPage(), settle: false);
    await pumpMore(t, 6);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  Finder page() => find.descendant(of: find.byKey(const ValueKey('dc-page')), matching: find.byType(Scrollable)).first;

  // بمنتصف الصفحة (طرفها الأعلى تحت شريط الشركات)
  Future<void> toMiddle(WidgetTester t, Finder f) async {
    await t.scrollUntilVisible(f, 250, scrollable: page());
    await t.runAsync(() => Scrollable.ensureVisible(t.element(f), alignment: 0.5));
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> tapIn(WidgetTester t, Finder f) async {
    await toMiddle(t, f);
    await t.tap(f);
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
  }

  List<String?> keysOf(List<RequestOptions> l) => [for (final o in l) o.headers['x-company-key'] as String?];

  testWidgets('القراءات كلّها بمفتاح الشركة المختارة — لا شيء للمفتوحة، ولا حالتها العامّة ولا علامات قائمتها', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openSection(t, _kB);
    for (final p in [
      '/api/v2/debt-cutoff/me',
      '/api/v2/debt-cutoff/list',
      '/api/v2/debt-cutoff/exempt',
      '/api/v2/debt-cutoff/rules',
      '/api/v2/debt-cutoff/manual',
    ]) {
      expect(keysOf(srv.of('GET', p)), isNotEmpty, reason: p);
      expect(keysOf(srv.of('GET', p)).toSet(), {_kB}, reason: p);
      expect(server.calls('GET', p), isEmpty, reason: 'لا قراءة للمفتوحة: $p');
    }
    expect(DebtCutoffState.last, isNull, reason: 'صلاحيّات شركةٍ أخرى لا تُكتب في حالة المفتوحة');
    expect(DcManualMarks.current.value, isEmpty, reason: 'مواعيد شركةٍ أخرى ليست علامات قائمة المفتوحة');
    await toMiddle(t, find.byKey(const ValueKey('dc-item-u1')));
    expect(find.byKey(const ValueKey('dc-item-u1')), findsOneWidget);
    expect(find.byKey(const ValueKey('dc-select')), findsNothing, reason: 'التحديد الجماعيّ للمفتوحة وحدها');
    await close(t);
  });

  testWidgets('الكتابة الموجَّهة غير مُعلَنة ⇒ كلّ زرّ كتابةٍ مقفلٌ بمكانه بسببها — لا «ليس لديك صلاحيّة» ولا طلب', (t) async {
    await enterMerged(t);
    for (final flag in <bool?>[false, null]) {
      srv.routedWrites = flag;
      await openSection(t, _kB);
      await tapIn(t, find.byKey(const ValueKey('dc-disable-u1')));
      expect(find.text('إيقاف المشترك'), findsNothing, reason: 'لا تأكيد ($flag)');
      expect(find.textContaining(_lockText), findsWidgets, reason: 'السبب ($flag)');
      await t.pump(const Duration(seconds: 5));
      await tapIn(t, find.byKey(const ValueKey('dc-exempt-u1')));
      expect(find.byKey(const ValueKey('dc-exempt-sheet')), findsNothing);
      expect(find.textContaining(_lockText), findsWidgets);
      await t.pump(const Duration(seconds: 5));
      await t.tap(find.byKey(const ValueKey('dc-settings-open')));
      await pumpMore(t, 2);
      expect(find.byKey(const ValueKey('dc-save')), findsNothing, reason: 'الإعدادات لا تُفتح للحفظ');
      expect(find.textContaining(_lockText), findsWidgets);
      await close(t);
    }
    expect(srv.writes, isEmpty);
  });

  testWidgets('مُعلَنة: الإيقاف والتأجيل و«لا يُوقَف» لمشتركٍ واحد بنافذته — idx واليوزر ومفتاحه ومرجعها في شركته', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openSection(t, _kB);

    await tapIn(t, find.byKey(const ValueKey('dc-disable-u1')));
    expect(find.textContaining('«شركة باء»'), findsWidgets, reason: 'التأكيد يسمّي الشركة');
    await t.tap(find.text('إيقاف').last);
    await pumpMore(t);
    final dis = srv.of('POST', '/api/v2/debt-cutoff/disable').single;
    expect([dis.headers['x-company-key'], dis.headers['x-company-ref']], [_kB, _refOf(_kB, '1')]);
    expect(dis.data, {
      'subs': ['u1'],
      'idx': '1',
      'username': 'u1'
    });
    await t.pump(const Duration(seconds: 5));

    await tapIn(t, find.byKey(const ValueKey('dc-postpone-u4')));
    expect(find.byKey(const ValueKey('dc-decision-sheet')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('dc-decision-day-2')));
    await t.tap(find.byKey(const ValueKey('dc-decision-reason-promise')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const ValueKey('dc-decision-save')));
    await pumpMore(t);
    final pp = srv.of('POST', '/api/v2/debt-cutoff/postpone').single;
    expect([pp.headers['x-company-key'], pp.headers['x-company-ref']], [_kB, _refOf(_kB, '4')]);
    expect(pp.data, {
      'subs': ['u4'],
      'idx': '4',
      'username': 'u4',
      'days': 2,
      'reason': 'promise'
    });
    await t.pump(const Duration(seconds: 5));

    await tapIn(t, find.byKey(const ValueKey('dc-exempt-u7')));
    expect(find.byKey(const ValueKey('dc-exempt-sheet')), findsOneWidget);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('dc-exempt-save')), matching: find.text('حفظ')));
    await pumpMore(t);
    final ex = srv.of('POST', '/api/v2/debt-cutoff/exempt').single;
    expect([ex.headers['x-company-key'], ex.headers['x-company-ref']], [_kB, _refOf(_kB, '7')]);
    expect((ex.data as Map)['idx'], '7');
    expect((ex.data as Map)['username'], 'u7');
    expect((ex.data as Map).containsKey('sub'), isFalse, reason: 'الموجَّه بـidx واليوزر لا بمفتاح الدفتر');

    for (final p in ['/api/v2/debt-cutoff/disable', '/api/v2/debt-cutoff/postpone', '/api/v2/debt-cutoff/exempt']) {
      expect(server.calls('POST', p), isEmpty, reason: 'لا شيء للمفتوحة: $p');
    }
    await close(t);
  });

  testWidgets('مُعلَنة: إرجاع المستثنى من بطاقة «لا يُوقَف» بـidx واليوزر بنافذته', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openSection(t, _kB);
    await tapIn(t, find.byKey(const ValueKey('dc-exempt-toggle')));
    await tapIn(t, find.byKey(const ValueKey('dc-exempt-remove-a4')));
    await pumpMore(t);
    final ex = srv.of('POST', '/api/v2/debt-cutoff/exempt').single;
    expect([ex.headers['x-company-key'], ex.headers['x-company-ref']], [_kB, _refOf(_kB, '4')]);
    expect(ex.data, {'idx': '4', 'username': 'a4', 'on': false});
    await close(t);
  });

  testWidgets('الجماعيّ للمفتوحة وحدها: «إيقاف الكلّ» والإضافة بالبحث مقفلان بسببهما — لا قراءة ولا كتابة', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openSection(t, _kB);
    final lists = srv.of('GET', '/api/v2/debt-cutoff/list').length;
    await tapIn(t, find.byKey(const ValueKey('dc-disable-all')));
    expect(find.textContaining(_oneText), findsWidgets);
    expect(find.text('إيقاف الكلّ'), findsNothing, reason: 'لا تأكيد');
    expect(srv.of('GET', '/api/v2/debt-cutoff/list').length, lists, reason: 'لا جلب للمستحقّين');
    await t.pump(const Duration(seconds: 5));
    await tapIn(t, find.byKey(const ValueKey('dc-exempt-toggle')));
    await tapIn(t, find.byKey(const ValueKey('dc-exempt-add')));
    expect(find.textContaining(_oneText), findsWidgets);
    expect(srv.of('GET', '/api/v2/subscribers'), isEmpty);
    expect(server.calls('GET', '/api/v2/subscribers'), isEmpty, reason: 'لا بحث في مشتركي المفتوحة');
    expect(srv.writes, isEmpty);
    await close(t);
  });

  testWidgets('الإعدادات: باقات الشركة ومدراؤها، ومعاينتها وحفظها لها — لا شيء للمفتوحة', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openSection(t, _kB);
    await t.tap(find.byKey(const ValueKey('dc-settings-open')));
    await pumpMore(t, 6);
    expect(find.byKey(const ValueKey('dc-save')), findsOneWidget);
    expect(find.textContaining('«شركة باء»'), findsWidgets, reason: 'الورقة تسمّي الشركة');
    expect(keysOf(srv.of('GET', '/api/v2/packages')), [_kB]);
    expect(keysOf(srv.of('GET', '/api/v2/managers')), [_kB]);
    expect(server.calls('GET', '/api/v2/packages'), isEmpty);
    expect(server.calls('GET', '/api/v2/managers'), isEmpty);
    expect(keysOf(srv.of('POST', '/api/v2/debt-cutoff/preview')).toSet(), {_kB});
    await t.tap(find.descendant(of: find.byKey(const ValueKey('dc-save')), matching: find.text('حفظ')));
    await pumpMore(t);
    expect(keysOf(srv.of('PUT', '/api/v2/debt-cutoff/settings')), [_kB]);
    expect(server.calls('PUT', '/api/v2/debt-cutoff/settings'), isEmpty);
    expect(server.calls('POST', '/api/v2/debt-cutoff/preview'), isEmpty);
    await close(t);
  });

  testWidgets('القواعد لشركة ساس بمفتاحها (القراءة والإيقاف المؤقّت)؛ وايرث لنك بلا بطاقة ولا قراءة', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openSection(t, _kB);
    await tapIn(t, find.byKey(const ValueKey('dc-rules-open')));
    await pumpMore(t);
    expect(find.byKey(const ValueKey('dcr-page')), findsOneWidget);
    expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/rules')).toSet(), {_kB});
    await t.tap(find.byKey(const ValueKey('dcr-switch-1')));
    await pumpMore(t);
    expect(keysOf(srv.of('PUT', '/api/v2/debt-cutoff/rules/1')), [_kB]);
    expect(server.calls('PUT', '/api/v2/debt-cutoff/rules/1'), isEmpty);
    await close(t);

    srv.requests.clear();
    await openSection(t, _kE);
    expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/list')).toSet(), {_kE});
    expect(srv.of('GET', '/api/v2/debt-cutoff/rules'), isEmpty, reason: 'قواعد الإيقاف المجدول للساس وحدها');
    expect(find.byKey(const ValueKey('dc-rules-open')), findsNothing);
    await close(t);
  });

  testWidgets('«مواعيد الإيقاف»: إلغاء موعدٍ برقمه في شركتها، وعلامات قائمة المفتوحة لا تُمسّ', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openSection(t, _kB);
    await tapIn(t, find.byKey(const ValueKey('dcm-edit-1')));
    expect(find.byKey(const ValueKey('dcm-sheet')), findsOneWidget);
    expect(find.textContaining('«شركة باء»'), findsWidgets);
    await t.tap(find.byKey(const ValueKey('dcm-cancel')));
    await pumpMore(t);
    expect(keysOf(srv.of('DELETE', '/api/v2/debt-cutoff/manual/1')), [_kB]);
    expect(server.calls('DELETE', '/api/v2/debt-cutoff/manual/1'), isEmpty);
    expect(server.calls('GET', '/api/v2/debt-cutoff/manual'), isEmpty, reason: 'لا إعادة لعلامات المفتوحة لأجلها');
    expect(DcManualMarks.current.value, isEmpty);
    await close(t);
  });

  testWidgets('شاشة «مواعيد الإيقاف» الكاملة لشركة القسم: قائمتها وإلغاء موعدٍ بمفتاحها، وعلامات المفتوحة لا تُمسّ', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await pumpSim(t, _v, home: (_) => const DcManualScreen(routeKey: _kB), settle: false);
    await pumpMore(t);
    expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/manual')), [_kB]);
    expect(server.calls('GET', '/api/v2/debt-cutoff/manual'), isEmpty);
    expect(DcManualMarks.current.value, isEmpty, reason: 'مواعيد شركةٍ أخرى ليست علامات قائمة المفتوحة');
    await t.tap(find.byKey(const ValueKey('dcm-edit-1')));
    await pumpMore(t, 2);
    expect(find.textContaining('«شركة باء»'), findsWidgets);
    await t.tap(find.byKey(const ValueKey('dcm-cancel')));
    await pumpMore(t);
    expect(keysOf(srv.of('DELETE', '/api/v2/debt-cutoff/manual/1')), [_kB]);
    expect(server.calls('DELETE', '/api/v2/debt-cutoff/manual/1'), isEmpty);
    expect(DcManualMarks.current.value, isEmpty);
    await close(t);
  });

  testWidgets('كرت «التقارير» في «كل الشركات» يفتح القسم لشركة الشريط', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    MergedMode.focus.value = _kB;
    await pumpSim(t, _v, home: (_) => const ReportsHubScreen(), settle: false);
    await pumpMore(t, 6);
    final card = find.byKey(const ValueKey('report-debt-cutoff'));
    await t.scrollUntilVisible(card, 250, scrollable: find.byType(Scrollable).first);
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(card);
    await pumpMore(t, 6);
    expect(find.byType(MergedSection), findsWidgets);
    expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/list')).toSet(), {_kB});
    await close(t);
  });
}
