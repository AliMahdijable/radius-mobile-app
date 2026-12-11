import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/field_team_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/widgets/permission_locked.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/field_team/field_check_send.dart';
import 'package:rad_mysvcs/screens/field_team/field_row_gate.dart';
import 'package:rad_mysvcs/screens/field_team/field_task_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «أرسل للصيانة» ومهمّة المشترك من «كل الشركات» (١١ ديسمبر — المالك: «مثلا إرسال تكت للصيانة… ما يحتاج يتنقل ويفتح شركة منفردة…
/// وانتبه أنه ما تخربط خوارزميات التطبيق»؛ الخادم 5f70c8cd):
///   • حال القسم لكلّ شركةٍ بملخّصها الموجَّه ومفتاحها — لا تختلط شركتان ولا المفتوحة، وما لم يُقرأ لا يُعرض.
///   • «أرسل للصيانة» لصفّ شركةٍ: مرجع نافذة المشترك في شركته أوّلاً ثمّ المهمّة بمفتاحها ومرجعه — عند فريقها هي، ولا شيء يذهب
///     للشركة المفتوحة ولا لشركةٍ أخرى؛ ومقفلٌ بسببه حين لا يقبل الخادم كتابتها الموجَّهة.
///   • المهمّة من صفّه: قراءتها وإجراءاتها الأربعة بمفتاح شركتها؛ وبيانات الدخول للفنّي تبقى من صفحة الشركة.
const _v = SimVariant(390, dark: false);
const _kA = 'c0000000000aa'; // المفتوحة (admin_id 2)
const _kB = 'c0000000000bb';
const _kC = 'c0000000000cc'; // الخادم لا يوجّه لها القسم
const _kD = 'c0000000000dd'; // تعذّرت قراءتها
const _summaryPath = '/api/v2/field/summary';
const _fromCheck = '/api/v2/field/tasks/from-check';
const _offMsg = 'صيانة هذه الشركة من صفحتها الآن — افتحها وحدها من «شركاتي» (لم يُحفظ شيء)';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Map<String, dynamic> _sum({bool routed = true, bool manage = true, bool reopen = true, bool available = true}) => {
      'success': true,
      'available': available,
      'can_manage': manage,
      'can_reopen': reopen,
      'can_admin': manage,
      'routed_writes': routed,
      'counts': {'new': 1, 'active': 1, 'failed': 0, 'paused': 0, 'done_today': 2},
    };

Map<String, dynamic> _staff(int id, String name) => {
      'id': id,
      'kind': 'own',
      'full_name': name,
      'phone': '07701234567',
      'address': null,
      'role': 'tech',
      'role_label': 'فنّي صيانة',
      'is_active': true,
      'username': 'tech$id',
      'employee_id': null,
      'last_login_at': null,
      'last_seen_at': null,
      'active_tasks': 1,
      'created_at': '2026-11-23T05:00:00Z',
    };

Map<String, dynamic> _type(int id, String name) => {
      'id': id,
      'name': name,
      'ticket_categories': ['internet', 'device'],
      'check_kinds': ['cable', 'signal'],
      'assign_mode': 'manual',
      'default_staff_id': null,
      'sort_order': 0,
      'is_active': true,
    };

Map<String, dynamic> _task(int id, String status, {String? staff, int? staffId, String idx = '4411', bool creds = false}) => {
      'id': id,
      'title': 'الإشارة ضعيفة عند المشترك',
      'details': 'الإشارة -80 dBm',
      'status': status,
      'status_label': kFieldStatusLabels[status],
      'type_id': 1,
      'type_name': 'صيانة الشبكة',
      'source': 'check',
      'ticket_id': null,
      'ticket_category': null,
      'subscriber': {'name': 'علي كريم', 'username': 'ali.k@sn', 'phone': '07801112233', 'phone2': null, 'idx': idx},
      'address': null,
      'location': null,
      'assigned_staff_id': staffId,
      'assigned_staff_name': staff,
      'fail_reason': null,
      'hold_until': null,
      'hold_reason': null,
      'credentials_sent': creds,
      'created_by': 'owner',
      'created_at': _ago(const Duration(hours: 2)),
      'assigned_at': staff == null ? null : _ago(const Duration(hours: 1)),
      'done_at': null,
      'updated_at': _ago(const Duration(minutes: 30)),
      'actions': switch (status) {
        'done' || 'cancelled' => ['reopen'],
        'failed' || 'paused' => ['assign', 'cancel', 'reopen'],
        _ => ['assign', 'cancel'],
      },
    };

Map<String, Object?> _row() => {
      'idx': '4411',
      'username': 'ali.k@sn',
      'firstname': 'علي',
      'lastname': 'كريم',
      'phone': '07801112233',
      'profile_name': 'Economy',
      'profile_id': 7,
      'expiration': '2026-12-30 10:00:00',
      'remaining_days': 20,
      'online_status': 1,
      'enabled': 1,
      'notes': '0',
    };

Subscriber _sub(String? key) => Subscriber.fromJson(Map<String, dynamic>.from(_row())).withCompany(key);

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

String _refOf(String key, String idx) => 'r_${key.substring(1)}x${idx.padLeft(9, '0')}';

/// خادمٌ للطلبات الموجَّهة (بـx-company-key): يصدي المفتاح، يسكّ مرجع النافذة على GET المشترك، ويحفظ لكلّ شركةٍ ملخّصها وفريقها
/// وأنواعها ومهامّها — و«أرسل للصيانة» بلا المرجع الصحيح يُرفض كما يرفضه الخادم قبل المعالج، وكتابة القسم والمفتاح مطفأٌ لشركتها
/// تُرفض بنصّه. وما بلا مفتاح يمضي للخادم الوهميّ العاديّ (المفتوحة).
class _Routed implements HttpClientAdapter {
  _Routed(this.inner);
  final HttpClientAdapter inner;
  final requests = <RequestOptions>[];

  /// ملخّص القسم لكلّ شركة: جسمٌ، أو رقم حالةٍ لتعذّرٍ موجَّه؛ وغيابها ⇒ الخادم لا يوجّه القسم لها.
  final Map<String, Object> summary = {};
  final Map<String, List<Map<String, dynamic>>> staff = {};
  final Map<String, List<Map<String, dynamic>>> types = {};
  final Map<String, Map<String, Map<String, dynamic>>> open = {};
  final Map<String, Map<int, Map<String, dynamic>>> tasks = {};
  int nextId = 200;
  bool mint = true;

  List<RequestOptions> of(String method, String pathEnd, [String? key]) => [
        for (final o in requests)
          if (o.method == method && o.uri.path.endsWith(pathEnd) && (key == null || o.headers['x-company-key'] == key)) o,
      ];

  /// كتابات القسم (غير GET تحت /api/v2/field/) كما وصلت.
  List<RequestOptions> get fieldWrites => [
        for (final o in requests)
          if (o.method != 'GET' && o.uri.path.startsWith('/api/v2/field/')) o,
      ];

  bool _writesOn(String key) {
    final s = summary[key];
    return s is Map && s['routed_writes'] == true && s['can_manage'] == true;
  }

  static const _off = {'success': false, 'code': 'FIELD_ROUTED_OFF', 'message': _offMsg};
  static const _notAllowed = {'success': false, 'code': 'COMPANY_ROUTE_NOT_ALLOWED', 'message': 'هذا الإجراء غير متاح من «كل الشركات»'};

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final key = o.headers['x-company-key'] as String?;
    if (key == null) return inner.fetch(o, requestStream, cancelFuture);
    requests.add(o);
    final h = <String, List<String>>{'x-company-key': [key]};
    final path = o.uri.path;
    final m = o.method;
    if (m == 'GET' && path == _summaryPath) {
      final s = summary[key];
      if (s == null) return _json(409, _notAllowed, headers: h);
      if (s is int) return _json(s, {'success': false, 'code': 'COMPANY_UPSTREAM_UNAVAILABLE', 'message': 'تعذّر جلب بيانات الشركة الآن'}, headers: h);
      return _json(200, s, headers: h);
    }
    if (m == 'GET' && path == '/api/v2/field/staff') return _json(200, {'success': true, 'items': staff[key] ?? const []}, headers: h);
    if (m == 'GET' && path == '/api/v2/field/types') {
      return _json(200, {'success': true, 'items': types[key] ?? const [], 'ticket_categories': const []}, headers: h);
    }
    if (m == 'GET' && path == '/api/v2/field/open-tasks') return _json(200, {'success': true, 'items': open[key] ?? const {}}, headers: h);
    final detail = RegExp(r'^/api/v2/subscribers/(\d+)$').firstMatch(path);
    if (m == 'GET' && detail != null) {
      if (!mint) return _json(404, {'success': false, 'code': 'SUBSCRIBER_NOT_FOUND', 'message': 'المشترك غير موجود'}, headers: h);
      return _json(200, {'success': true, 'data': {'idx': detail.group(1), 'username': 'ali.k@sn'}},
          headers: {...h, 'x-company-ref': [_refOf(key, detail.group(1)!)]});
    }
    if (m == 'POST' && path == _fromCheck) {
      final b = Map<String, dynamic>.from(o.data as Map);
      final sub = b['subscriber'] is Map ? Map<String, dynamic>.from(b['subscriber'] as Map) : const <String, dynamic>{};
      final idx = '${sub['idx'] ?? ''}'.trim();
      final ref = o.headers['x-company-ref'];
      const refMsg = 'تغيّرت بيانات النافذة أو انتهت — أغلقها وافتحها من جديد. لم يُنفَّذ شيء';
      if (!RegExp(r'^\d{1,12}$').hasMatch(idx)) return _json(409, {'success': false, 'code': 'COMPANY_REF_MISMATCH', 'message': refMsg}, headers: h);
      if (ref == null) return _json(409, {'success': false, 'code': 'COMPANY_REF_REQUIRED', 'message': refMsg}, headers: h);
      if (ref != _refOf(key, idx)) return _json(409, {'success': false, 'code': 'COMPANY_REF_MISMATCH', 'message': refMsg}, headers: h);
      if (!_writesOn(key)) return _json(409, _off, headers: h);
      final cur = open[key]?['i:$idx'];
      if (cur != null) return _json(200, {'success': true, 'existed': true, 'task': tasks[key]![cur['id']]}, headers: h);
      final id = nextId++;
      final sid = b['staff_id'] is int ? b['staff_id'] as int : null;
      final who = sid == null ? null : (staff[key] ?? const []).firstWhere((s) => s['id'] == sid)['full_name'] as String;
      final t = _task(id, sid == null ? 'new' : 'assigned', staff: who, staffId: sid, idx: idx);
      (tasks[key] ??= {})[id] = t;
      (open[key] ??= {})['i:$idx'] = {
        'id': id,
        'status': t['status'],
        'status_label': t['status_label'],
        'urgent': b['urgent'] == true,
        'source': 'check',
        'type_name': t['type_name'],
        'assigned_staff_name': who,
      };
      return _json(201, {'success': true, 'existed': false, 'task': t}, headers: h);
    }
    final one = RegExp(r'^/api/v2/field/tasks/(\d+)(?:/([a-z]+))?$').firstMatch(path);
    if (one != null) {
      final t = tasks[key]?[int.parse(one.group(1)!)];
      final act = one.group(2);
      if (m == 'GET' && act == null) {
        if (t == null) return _json(404, {'success': false, 'code': 'TASK_NOT_FOUND', 'message': 'لم يُعثر على هذه المهمّة'}, headers: h);
        return _json(200, {
          'success': true,
          'task': t,
          'events': [
            {'id': 1, 'side': 'manager', 'who': 'owner', 'kind': 'created', 'created_at': t['created_at']},
          ],
        }, headers: h);
      }
      if (m == 'POST' && const {'assign', 'note', 'cancel', 'reopen'}.contains(act)) {
        if (!_writesOn(key)) return _json(409, _off, headers: h);
        if (t == null) return _json(404, {'success': false, 'code': 'TASK_NOT_FOUND', 'message': 'لم يُعثر على هذه المهمّة'}, headers: h);
        final b = o.data is Map ? Map<String, dynamic>.from(o.data as Map) : const <String, dynamic>{};
        if (act == 'assign') {
          final sid = b['staff_id'] as int;
          t
            ..['status'] = 'assigned'
            ..['status_label'] = kFieldStatusLabels['assigned']
            ..['assigned_staff_id'] = sid
            ..['assigned_staff_name'] = (staff[key] ?? const []).firstWhere((s) => s['id'] == sid)['full_name'];
        } else if (act == 'cancel') {
          t
            ..['status'] = 'cancelled'
            ..['status_label'] = kFieldStatusLabels['cancelled']
            ..['actions'] = ['reopen'];
        } else if (act == 'reopen') {
          t
            ..['status'] = 'new'
            ..['status_label'] = kFieldStatusLabels['new']
            ..['actions'] = ['assign', 'cancel'];
        }
        return _json(200, {'success': true, 'task': t}, headers: h);
      }
      // ما لا يوجّهه الخادم (بيانات الدخول، التعديل…)
      return _json(409, _notAllowed, headers: h);
    }
    if (path.startsWith('/api/v2/field/')) return _json(409, _notAllowed, headers: h);
    return _json(200, {'success': true}, headers: h);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late SimServer server;
  late _Routed srv;
  final origToken = AccountApi.tokenSource;
  final origOnWrite = CompanyRoute.onWrite;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'myservices'});
    srv = _Routed(server);
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct-1';
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    SubscribersApi.clearAllCaches();
    FieldTeamState.reset();
    MergedMode.reset();
    CompanyRoute.debugReset();
    CompanyRefs.reset();
  });

  tearDown(() {
    AccountApi.tokenSource = origToken;
    CompanyRoute.onWrite = origOnWrite;
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    FieldTeamState.reset();
    MergedMode.reset();
    CompanyRoute.debugReset();
    CompanyRefs.reset();
  });

  Map<String, dynamic> companies() => {
        'routing': true,
        'writes': true,
        'companies': [
          {'key': _kA, 'code': 'supernet', 'username': 'admin@a', 'name': 'شركة ألف', 'status': 'ok', 'admin_id': '2', 'ns': 'nA'},
          {'key': _kB, 'code': 'jt', 'username': 'admin@b', 'name': 'شركة باء', 'status': 'ok', 'admin_id': 'jt:7', 'ns': 'nB'},
          {'key': _kC, 'code': 'earthlink', 'username': 'admin@c', 'name': 'شركة جيم', 'status': 'ok', 'admin_id': 'earthlink:9', 'ns': 'nC'},
          {'key': _kD, 'code': 'x', 'username': 'admin@d', 'name': 'شركة دال', 'status': 'ok', 'admin_id': 'x:4', 'ns': 'nD'},
        ],
      };

  /// يدخل «كل الشركات» (ألف المفتوحة، وباء وجيم ودال) — خارج اختبار واجهة.
  Future<void> enter() async {
    MergedMode.fetchRaw = () async => companies();
    await MergedMode.load(fresh: true);
    MergedMode.active.value = true;
  }

  /// كـ[enter] داخل اختبار واجهة (الساعة الوهميّة).
  Future<void> enterW(WidgetTester t) async {
    MergedMode.fetchRaw = () async => companies();
    await t.runAsync(() => MergedMode.load(fresh: true));
    MergedMode.active.value = true;
  }

  void seedB({bool routed = true, bool manage = true, bool reopen = true}) {
    srv.summary[_kB] = _sum(routed: routed, manage: manage, reopen: reopen);
    srv.staff[_kB] = [_staff(71, 'حسن فنّي باء')];
    srv.types[_kB] = [_type(1, 'صيانة باء')];
  }

  const sub4411 = FieldSubscriber(name: 'علي كريم', username: 'ali.k@sn', phone: '07801112233', idx: '4411');
  const weak = FieldCheckProblem('signal', value: -80, text: '-80 dBm');

  // ─────────────────────────── القواعد البحتة ───────────────────────────

  test('مرجع النافذة من جسم «أرسل للصيانة» (subscriber.idx أرقامٌ وحدها)، وما لا يُسقط قائمة الشركة', () {
    ({String idx, CompanyRefKind kind})? need(Object? data, [String method = 'POST', String path = _fromCheck]) =>
        CompanyRefs.requireOf(method, path, data);
    expect(need({'subscriber': {'idx': '4411', 'username': 'u'}}), (idx: '4411', kind: CompanyRefKind.subject));
    expect(need({'subscriber': {'idx': ' 4411 '}}), (idx: '4411', kind: CompanyRefKind.subject), reason: 'مقصوصاً كما يقصّه الخادم');
    expect(need({'subscriber': {'idx': 4411}}), (idx: '4411', kind: CompanyRefKind.subject));
    for (final bad in <Object?>[
      null,
      <String, Object?>{},
      {'subscriber': '4411'},
      {'subscriber': ['4411']},
      {'subscriber': {'username': 'u'}},
      {'subscriber': {'idx': ''}},
      {'subscriber': {'idx': 'jt:4411'}},
      {'subscriber': {'idx': '-4411'}},
      {'subscriber': {'idx': '1234567890123'}},
      {'idx': '4411'},
    ]) {
      expect(need(bad), isNull, reason: '$bad');
    }
    expect(need({'subscriber': {'idx': '4411'}}, 'GET'), isNull);
    expect(need({'subscriber': {'idx': '4411'}}, 'POST', '/api/v2/field/tasks/from-check/bulk'), isNull, reason: 'الدفعة لا تُوجَّه');
    expect(need({'subscriber': {'idx': '4411'}}, 'POST', '/api/v2/field/tasks'), isNull);

    // الإرسال وإجراءات المهمّة لا تُسقط قائمة مشتركي الشركة (لا إعادة جلبٍ بعد كلّ مهمّة)
    for (final p in [_fromCheck, '/api/v2/field/tasks/12/assign', '/api/v2/field/tasks/12/note', '/api/v2/field/tasks/12/cancel', '/api/v2/field/tasks/12/reopen']) {
      expect(CompanyRoute.keeps(p), isTrue, reason: p);
    }
    // («حوّلها مهمّة» — POST /api/v2/field/tasks بتذكرتها — صار منها بالدفعة ب: test/merged_tickets_test.dart)
    for (final p in ['/api/v2/field/tasks/12', '/api/v2/field/tasks/12/credentials', '/api/v2/field/tasks/x/note',
      '/api/v2/field/tasks/from-check/bulk', '/api/v2/subscribers/4411/pay-debt', '/api/v2/field/staff']) {
      expect(CompanyRoute.keeps(p), isFalse, reason: p);
    }
    expect(CompanyRoute.keeps('/api/whatsapp/send-message'), isTrue, reason: 'القائمة القديمة كما هي');
  });

  // ─────────────────────────── حال القسم لكلّ شركة ───────────────────────────

  test('ملخّص كلّ شركةٍ بطلبها الموجَّه ومفتاحها: لا تختلط شركتان ولا المفتوحة، بتوكن الحساب وحده، وما لم يُقرأ لا يُعرض', () async {
    srv.summary[_kA] = _sum();
    srv.summary[_kB] = _sum(routed: false, reopen: false);
    srv.summary[_kD] = 409;
    server.reply('GET', _summaryPath, 200, {'success': true, 'available': true, 'can_manage': true, 'counts': {'new': 3}});
    await enter();

    final a = await FieldTeamCompanies.ensure(_kA);
    final b = await FieldTeamCompanies.ensure(_kB);
    final c = await FieldTeamCompanies.ensure(_kC);
    final d = await FieldTeamCompanies.ensure(_kD);
    expect([a!.available, a.canManage, a.canReopen, a.routedWrites], [true, true, true, true]);
    expect([b!.available, b.canManage, b.canReopen, b.routedWrites], [true, true, false, false]);
    expect([c!.available, c.canManage], [false, false], reason: 'الخادم لا يوجّه القسم لها ⇒ غير متاحٍ لصفوفها');
    expect(d, isNull, reason: 'تعذّرت ⇒ لا يُعرف');

    final asked = srv.of('GET', _summaryPath);
    expect(asked.map((o) => o.headers['x-company-key']), [_kA, _kB, _kC, _kD]);
    for (final o in asked) {
      expect(o.headers['x-account-token'], 'acct-1');
      expect(o.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')), reason: 'لا توكن شركةٍ على طلبٍ موجَّه');
    }
    expect(server.calls('GET', _summaryPath), isEmpty, reason: 'لا طلب للمفتوحة');

    // بوّابة الصفّ: كلّ صفٍّ بحال شركته
    final ga = FieldRowGate.of(_kA);
    expect([ga.visible, ga.canManage, ga.canSend, ga.blocked, ga.sendBlocked], [true, true, true, null, null]);
    final gb = FieldRowGate.of(_kB);
    expect([gb.visible, gb.canManage, gb.canReopen, gb.canSend, gb.routedOff], [true, true, false, false, true]);
    expect(gb.sendBlocked, 'افتح الشركة وحدها لإرسال مشتركها للصيانة');
    expect(gb.blocked, 'إجراءات صيانة هذه الشركة من صفحتها الآن — افتح الشركة وحدها');
    expect(FieldRowGate.of(_kC).visible, isFalse);
    expect(FieldRowGate.of(_kD).visible, isFalse, reason: 'لم تُقرأ ⇒ لا شيء');
    expect(FieldRowGate.of(null).visible, isFalse, reason: 'المفتوحة لم تُقرأ بعد — لا تأخذ ملخّص شركةٍ بمفتاحها');

    // ضمن المدّة لا طلب؛ و[force] يقرأ الآن؛ والمتعذّرة لا تُعاد فوراً
    await FieldTeamCompanies.ensure(_kA);
    expect(srv.of('GET', _summaryPath, _kA), hasLength(1));
    await FieldTeamCompanies.ensure(_kA, force: true);
    expect(srv.of('GET', _summaryPath, _kA), hasLength(2));
    await FieldTeamCompanies.ensure(_kD);
    expect(srv.of('GET', _summaryPath, _kD), hasLength(1));
    // مفتاحٌ غير صالح ⇒ لا طلب (وإلّا ذهب للمفتوحة باسم شركةٍ أخرى)
    final n = srv.requests.length;
    expect(await FieldTeamCompanies.ensure('not-a-key'), isNull);
    expect(await FieldTeamApi.summary(company: 'not-a-key'), isNull);
    expect(srv.requests.length, n);
    expect(server.calls('GET', _summaryPath), isEmpty);

    // المفتوحة بطلبها هي (بلا مفتاح) — ولا تمسّ ملخّصات الشركات، وحقل الكتابة الموجَّهة غائبٌ عنها
    await FieldTeamState.ensureFresh(force: true);
    expect(server.calls('GET', _summaryPath), hasLength(1));
    expect([FieldTeamState.visible, FieldTeamState.canManage, FieldTeamState.gate.value!.routedWrites], [true, true, null]);
    final g0 = FieldRowGate.of(null);
    expect([g0.visible, g0.canSend, g0.blocked], [true, true, null], reason: 'صفٌّ بلا مفتاح كما كان حرفاً');
    expect(FieldRowGate.of(_kB).canSend, isFalse);

    // تبديل الجلسة يمسح الكلّ
    FieldTeamState.reset();
    expect(FieldTeamCompanies.peek(_kA), isNull);
    expect(FieldRowGate.of(_kA).visible, isFalse);
  });

  test('شارة «بالصيانة» لكلّ شركةٍ من قائمتها هي، والمفتوحة بقائمتها — والإبطال لشركته وحدها', () async {
    srv.open[_kA] = {'i:4411': {'id': 11, 'status': 'new', 'status_label': 'بانتظار الإسناد'}};
    srv.open[_kB] = {'i:4411': {'id': 22, 'status': 'on_way', 'status_label': 'في الطريق', 'assigned_staff_name': 'حسن'}, 'u:omar': {'id': 23, 'status': 'new'}};
    server.reply('GET', '/api/v2/field/open-tasks', 200, {'success': true, 'items': {'i:4411': {'id': 33, 'status': 'working', 'status_label': 'قيد العمل'}}});
    await enter();
    final a = await FieldOpenTasks.loadFor(_kA);
    final b = await FieldOpenTasks.loadFor(_kB);
    final o = await FieldOpenTasks.loadFor(null);
    // الـidx نفسه في ثلاث شركات: لكلٍّ مهمّته
    expect([FieldOpenTasks.of(a, idx: '4411')!.id, FieldOpenTasks.of(b, idx: '4411')!.id, FieldOpenTasks.of(o, idx: '4411')!.id], [11, 22, 33]);
    expect(FieldOpenTasks.of(a, username: 'omar'), isNull);
    expect(FieldOpenTasks.of(b, username: 'OMAR')!.id, 23);
    expect([FieldOpenTasks.peekFor(_kA)!.length, FieldOpenTasks.peekFor(_kB)!.length, FieldOpenTasks.peekFor(null)!.length, FieldOpenTasks.peekFor(_kC)], [1, 2, 1, null]);
    expect(srv.of('GET', '/api/v2/field/open-tasks').map((r) => r.headers['x-company-key']), [_kA, _kB]);
    expect(server.calls('GET', '/api/v2/field/open-tasks'), hasLength(1));
    // ضمن الدقيقة لا طلب؛ والإبطال لشركته وحدها
    await FieldOpenTasks.loadFor(_kA);
    await FieldOpenTasks.loadFor(_kB);
    expect(srv.of('GET', '/api/v2/field/open-tasks'), hasLength(2));
    FieldOpenTasks.invalidate(_kB);
    await FieldOpenTasks.loadFor(_kA);
    await FieldOpenTasks.loadFor(_kB);
    await FieldOpenTasks.loadFor(null);
    expect([srv.of('GET', '/api/v2/field/open-tasks', _kA).length, srv.of('GET', '/api/v2/field/open-tasks', _kB).length], [1, 2]);
    expect(server.calls('GET', '/api/v2/field/open-tasks'), hasLength(1), reason: 'إبطال شركةٍ لا يمسّ المفتوحة');
    FieldOpenTasks.invalidate();
    await FieldOpenTasks.loadFor(null);
    expect(server.calls('GET', '/api/v2/field/open-tasks'), hasLength(2));
    expect(srv.of('GET', '/api/v2/field/open-tasks'), hasLength(3), reason: 'إبطال المفتوحة لا يمسّ الشركات');
    expect(await FieldOpenTasks.loadFor('not-a-key'), isNull);
  });

  // ─────────────────────────── الإرسال والإجراءات ───────────────────────────

  test('«أرسل للصيانة» لشركة الصفّ: مرجع نافذته فيها ثمّ المهمّة بمفتاحها ومرجعه — ولا شيء للمفتوحة؛ بلا مرجعٍ أو رقمٍ أو مفتاحٍ لا مهمّة', () async {
    seedB();
    srv.summary[_kA] = _sum();
    await enter();
    final fired = <String>[];
    CompanyRoute.onWrite = fired.add;

    await MergedOps.ensureSubjectAt(_kB, '4411');
    final r = await FieldTeamApi.fromCheck(subscriber: sub4411, problems: const [weak], urgent: true, note: ' اتصل قبلها ', staffId: 71, company: _kB);
    expect([r.error, r.existed, r.task!.id, r.task!.status, r.task!.assignedStaffName], [null, false, 200, 'assigned', 'حسن فنّي باء']);
    final get = srv.of('GET', '/api/v2/subscribers/4411');
    final post = srv.of('POST', _fromCheck);
    expect([get.length, post.length], [1, 1]);
    expect(srv.requests.indexOf(get.single) < srv.requests.indexOf(post.single), isTrue, reason: 'المرجع أوّلاً');
    expect([get.single.headers['x-company-key'], post.single.headers['x-company-key'], post.single.headers['x-company-ref']], [_kB, _kB, _refOf(_kB, '4411')]);
    expect(post.single.headers['x-account-token'], 'acct-1');
    expect(post.single.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
    expect(post.single.data, {
      'subscriber': {'name': 'علي كريم', 'username': 'ali.k@sn', 'phone': '07801112233', 'idx': '4411'},
      'problems': [
        {'kind': 'signal', 'value': -80, 'text': '-80 dBm'},
      ],
      'staff_id': 71,
      'urgent': true,
      'note': 'اتصل قبلها',
    });
    expect(server.calls('POST', _fromCheck), isEmpty, reason: 'لا شيء للشركة المفتوحة');
    expect(server.calls('GET', '/api/v2/subscribers/4411'), isEmpty);
    expect(srv.tasks[_kB]!.keys, [200]);
    expect(srv.tasks[_kA], isNull);

    // الثانية للمشترك نفسه: مهمّته المفتوحة (المرجع نفسه — لا قراءة ثانية)
    await MergedOps.ensureSubjectAt(_kB, '4411');
    final again = await FieldTeamApi.fromCheck(subscriber: sub4411, problems: const [weak], company: _kB);
    expect([again.existed, again.task!.id], [true, 200]);
    expect(srv.of('GET', '/api/v2/subscribers/4411'), hasLength(1));

    // مرجع نافذته في «باء» لا يفتح مهمّةً في «ألف» (الـidx نفسه): ألف تطلب مرجعها هي
    final cross = await FieldTeamApi.fromCheck(subscriber: sub4411, problems: const [weak], company: _kA);
    expect([cross.task, cross.code], [null, 'COMPANY_REF_REQUIRED']);
    expect(cross.error, contains('لم يُنفَّذ شيء'));
    expect(srv.of('POST', _fromCheck, _kA).single.headers['x-company-ref'], isNull);
    expect(srv.tasks[_kA], isNull);

    // المشترك لم يعد في شركته (لا مرجع يُسكّ) ⇒ الخادم يرفض برسالته
    srv.mint = false;
    await MergedOps.ensureSubjectAt(_kB, '5000');
    final gone = await FieldTeamApi.fromCheck(subscriber: const FieldSubscriber(username: 'x', idx: '5000'), company: _kB);
    expect([gone.task, gone.code], [null, 'COMPANY_REF_REQUIRED']);
    srv.mint = true;

    // بلا رقمٍ للمشترك أو بمفتاحٍ ليس مفتاح شركة ⇒ لا يُرسل شيء لأيّ خادم
    final n = srv.requests.length;
    final noIdx = await FieldTeamApi.fromCheck(subscriber: const FieldSubscriber(username: 'u.only'), problems: const [weak], company: _kB);
    expect(noIdx.task, isNull);
    expect(noIdx.error, contains('بلا رقمٍ عند شركته'));
    final badKey = await FieldTeamApi.fromCheck(subscriber: sub4411, problems: const [weak], company: 'bad-key');
    expect([badKey.task, badKey.error != null], [null, true]);
    expect(srv.requests.length, n);
    expect(server.calls('POST', _fromCheck), isEmpty);

    // مفتاح الخادم مطفأٌ لشركةٍ ⇒ رفضه بنصّه ولا مهمّة
    srv.summary[_kB] = _sum(routed: false);
    await MergedOps.ensureSubjectAt(_kB, '4412');
    final off = await FieldTeamApi.fromCheck(subscriber: const FieldSubscriber(username: 'y', idx: '4412'), problems: const [weak], company: _kB);
    expect([off.task, off.code, off.error], [null, 'FIELD_ROUTED_OFF', _offMsg]);
    expect(srv.tasks[_kB]!.keys, [200]);

    expect(fired, isEmpty, reason: 'الإرسال للصيانة لا يُسقط قائمة مشتركي الشركة');
  });

  test('المهمّة من صفّه: قراءتها وإسنادها وملاحظتها وإلغاؤها وإعادة فتحها بمفتاح شركتها — ومهمّة شركةٍ أخرى برقمها 404', () async {
    seedB();
    srv.summary[_kA] = _sum();
    srv.tasks[_kB] = {200: _task(200, 'new')};
    await enter();
    final fired = <String>[];
    CompanyRoute.onWrite = fired.add;

    final g = await FieldTeamApi.task(200, company: _kB);
    expect([g.error, g.task!.id, g.task!.status, g.events.length], [null, 200, 'new', 1]);
    expect((await FieldTeamApi.task(200, company: _kA)).task, isNull, reason: 'ليست مهمّة «ألف»');
    expect((await FieldTeamApi.staff(company: _kB)).items!.single.fullName, 'حسن فنّي باء');
    expect((await FieldTeamApi.types(company: _kB)).items!.single.name, 'صيانة باء');
    expect((await FieldTeamApi.staff(company: _kA)).items, isEmpty);

    expect((await FieldTeamApi.assign(200, 71, company: _kB)).ok, isTrue);
    expect((await FieldTeamApi.note(200, ' اتصل به أوّلاً ', company: _kB)).ok, isTrue);
    expect((await FieldTeamApi.cancel(200, reason: 'خطأ', company: _kB)).ok, isTrue);
    expect((await FieldTeamApi.reopen(200, staffId: 71, company: _kB)).ok, isTrue);
    final w = srv.fieldWrites;
    expect(w.map((o) => '${o.uri.path} ${jsonEncode(o.data)}'), [
      '/api/v2/field/tasks/200/assign {"staff_id":71}',
      '/api/v2/field/tasks/200/note {"note":"اتصل به أوّلاً"}',
      '/api/v2/field/tasks/200/cancel {"reason":"خطأ"}',
      '/api/v2/field/tasks/200/reopen {"staff_id":71}',
    ]);
    for (final o in w) {
      expect([o.headers['x-company-key'], o.headers['x-company-ref']], [_kB, null], reason: '${o.uri.path}: بمفتاحها وبلا مرجع (المعرّف مهمّة)');
    }
    // مهمّة «باء» برقمها عبر «ألف» ⇒ 404 (الخادم يقيّدها بصفحتها)
    final foreign = await FieldTeamApi.note(200, 'x', company: _kA);
    expect([foreign.ok, foreign.error], [false, 'لم يُعثر على هذه المهمّة']);
    // المفتاح مطفأ ⇒ رفض الخادم بنصّه
    srv.summary[_kB] = _sum(routed: false);
    final off = await FieldTeamApi.assign(200, 71, company: _kB);
    expect([off.ok, off.error], [false, _offMsg]);
    // مفتاحٌ غير صالح ⇒ لا يُرسل
    final n = srv.requests.length;
    expect((await FieldTeamApi.note(200, 'x', company: 'bad')).ok, isFalse);
    expect((await FieldTeamApi.task(200, company: 'bad')).task, isNull);
    expect((await FieldTeamApi.eventImage(200, 1, company: 'bad')).bytes, isNull);
    expect(srv.requests.length, n);

    for (final p in ['/api/v2/field/tasks/200', '/api/v2/field/tasks/200/assign', '/api/v2/field/tasks/200/note', '/api/v2/field/staff', '/api/v2/field/types']) {
      expect(server.calls('GET', p) + server.calls('POST', p), isEmpty, reason: 'لا شيء للمفتوحة: $p');
    }
    expect(fired, isEmpty, reason: 'إجراءات المهمّة لا تُسقط قائمة مشتركي الشركة');
    // ضابط: كتابةٌ أخرى موجَّهة تُسقطها (الحارس لم يُعطَّل)
    await CompanyRoute.run(_kB, () => ApiClient.dio.post<dynamic>('/api/v2/subscribers/4411/toggle-enabled', data: const {}));
    expect(fired, [_kB]);
  });

  // ─────────────────────────── الواجهة ───────────────────────────

  Finder row() => find.byKey(const ValueKey('sub-send-maintenance'));

  Future<void> openDetail(WidgetTester t, String? key) async {
    await pumpSim(t, _v, home: (_) => SubscriberDetailScreen(sub: _sub(key)), settle: false);
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 400));
    }
  }

  Future<void> openMoreAt(WidgetTester t, Finder target) async {
    await t.tap(find.text('المزيد'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final sheet = find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;
    await t.scrollUntilVisible(target, 160, scrollable: sheet);
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 4));
  }

  void noClipped(WidgetTester t, Finder scope, String where) {
    for (final e in find.descendant(of: scope, matching: find.byType(RichText)).evaluate()) {
      final ro = e.renderObject;
      if (ro is RenderParagraph && ro.didExceedMaxLines) fail('«${ro.text.toPlainText()}» مقصوص $where');
    }
  }

  testWidgets('صفحة مشترك «باء» في «كل الشركات»: شارته من مهامّ شركته، و«أرسل للصيانة» يفتح نافذتها باسمها وبأنواعها وفريقها ويرسل لها', (t) async {
    seedB();
    srv.tasks[_kB] = {102: _task(102, 'on_way', staff: 'حسن فنّي باء', staffId: 71)};
    srv.open[_kB] = {'i:4411': {'id': 102, 'status': 'on_way', 'status_label': 'في الطريق', 'source': 'check', 'assigned_staff_name': 'حسن فنّي باء'}};
    // المفتوحة: القسم مطفأٌ لها — صفّ «باء» لا يتبعها
    FieldTeamState.debugSet(const FieldSummary(available: false, canManage: false));
    await enterW(t);
    await openDetail(t, _kB);

    expect(find.byKey(const ValueKey('sub-field-open')), findsOneWidget, reason: 'شارة مهمّته في شركته');
    expect(find.text('بالصيانة #102 · في الطريق'), findsOneWidget);
    expect(srv.of('GET', _summaryPath, _kB), hasLength(1));
    expect(srv.of('GET', '/api/v2/field/open-tasks', _kB), hasLength(1));

    await openMoreAt(t, row());
    expect(find.descendant(of: row(), matching: find.text('أرسل للصيانة')), findsOneWidget);
    expect(find.descendant(of: row(), matching: find.text('بالصيانة #102')), findsOneWidget);
    expect(find.descendant(of: row(), matching: find.byType(PermLockIcon)), findsNothing);
    expect(find.text('افتح الشركة وحدها لإرسال مشتركها للصيانة'), findsNothing);
    noClipped(t, row(), 'صفّ الصيانة');
    await t.tap(row());
    await t.pump();
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    final sheet = find.byType(FieldCheckSendSheet);
    expect(sheet, findsOneWidget);
    expect(t.widget<FieldCheckSendSheet>(sheet).companyKey, _kB, reason: 'الشيت أخذ شركة الصفّ عند فتحه');
    expect(find.textContaining('«شركة باء»'), findsWidgets, reason: 'اسم الشركة برأس النافذة');
    noClipped(t, sheet, 'نافذة الإرسال');
    expect(find.text('عنده مهمّة مفتوحة #102'), findsOneWidget);
    expect([srv.of('GET', '/api/v2/field/types', _kB).length, srv.of('GET', '/api/v2/field/staff', _kB).length], [1, 1]);
    expect(srv.fieldWrites, isEmpty, reason: 'لا إرسال قبل ضغطته');

    await t.tap(find.byKey(const ValueKey('field-check-send-submit')));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    final post = srv.of('POST', _fromCheck);
    expect(post, hasLength(1));
    expect([post.single.headers['x-company-key'], post.single.headers['x-company-ref']], [_kB, _refOf(_kB, '4411')]);
    expect((post.single.data as Map)['subscriber'], {'name': 'علي كريم', 'username': 'ali.k@sn', 'phone': '07801112233', 'idx': '4411'});
    expect(find.byType(FieldCheckSendSheet), findsNothing, reason: 'أُغلقت بعد الإرسال');
    expect(srv.of('GET', '/api/v2/field/open-tasks', _kB).length, greaterThan(1), reason: 'تُعاد قراءة شارة شركته بعد الإرسال');

    // لا شيء من القسم ذهب للمفتوحة ولا لشركةٍ أخرى
    for (final o in srv.requests.where((o) => o.uri.path.startsWith('/api/v2/field/'))) {
      expect(o.headers['x-company-key'], _kB, reason: o.uri.path);
    }
    expect(server.requests.where((o) => o.uri.path.startsWith('/api/v2/field/')), isEmpty, reason: 'لا طلب قسمٍ للمفتوحة');
    await close(t);
  });

  testWidgets('النافذة مباشرةً (من «الفحص العامّ» — بلا صفحة المشترك): تسكّ مرجع نافذته في شركته بنفسها ثمّ ترسل؛ والدفعة بمفتاح شركةٍ لا تُفتح', (t) async {
    seedB();
    await enterW(t);
    const item = (subscriber: sub4411, problems: <FieldCheckProblem>[weak]);
    const other = (subscriber: FieldSubscriber(username: 'omar', idx: '4412'), problems: <FieldCheckProblem>[weak]);
    final results = <bool>[];
    var items = <FieldCheckItem>[item];
    await pumpSim(t, _v,
        home: (_) => simLauncher((ctx) => unawaited(showFieldCheckSendSheet(ctx, items, companyKey: _kB).then(results.add))),
        settle: false);
    await t.pump(const Duration(milliseconds: 300));
    expect(srv.of('GET', '/api/v2/subscribers/4411'), isEmpty, reason: 'لا مرجع قبل النافذة — لم تُفتح صفحة المشترك');
    await t.tap(find.text(simOpenLabel));
    for (var i = 0; i < 15; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(FieldCheckSendSheet), findsOneWidget);
    expect(find.textContaining('«شركة باء»'), findsWidgets);
    await t.tap(find.byKey(const ValueKey('field-check-send-submit')));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    final get = srv.of('GET', '/api/v2/subscribers/4411', _kB);
    final post = srv.of('POST', _fromCheck);
    expect([get.length, post.length], [1, 1], reason: 'النافذة سكّت المرجع بنفسها ثمّ أرسلت');
    expect(srv.requests.indexOf(get.single) < srv.requests.indexOf(post.single), isTrue);
    expect([post.single.headers['x-company-key'], post.single.headers['x-company-ref']], [_kB, _refOf(_kB, '4411')]);
    expect(srv.tasks[_kB]!.keys, [200]);
    expect(results, [true]);
    expect(find.byType(FieldCheckSendSheet), findsNothing);
    expect(server.calls('POST', _fromCheck), isEmpty);

    // الدفعة بمفتاح شركة: لا تُفتح ولا يُرسل شيء (الخادم لا يوجّه الدفعة)
    items = [item, other];
    final n = srv.requests.length;
    await t.tap(find.text(simOpenLabel));
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(FieldCheckSendSheet), findsNothing);
    expect(results, [true, false]);
    expect(srv.requests.length, n);
    await close(t);
  });

  testWidgets('المفتاح مطفأٌ لشركة الصفّ ⇒ الصفّ بمكانه بسببه ولا نافذة · موظّفٌ بلا الصلاحيّة فيها ⇒ مقفل · شركةٌ لا قسم لها ⇒ لا مجموعة', (t) async {
    seedB(routed: false);
    FieldTeamState.debugSet(const FieldSummary(available: true, canManage: true));
    await enterW(t);
    await openDetail(t, _kB);
    await openMoreAt(t, row());
    expect(find.descendant(of: row(), matching: find.text('أرسل للصيانة')), findsOneWidget);
    expect(find.descendant(of: row(), matching: find.byType(PermLockIcon)), findsOneWidget, reason: 'مقفلٌ بمكانه');
    await t.tap(row(), warnIfMissed: false);
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('افتح الشركة وحدها لإرسال مشتركها للصيانة'), findsOneWidget, reason: 'السبب يُقال عند النقر');
    await t.pump(const Duration(seconds: 2));
    expect(find.byType(FieldCheckSendSheet), findsNothing);
    expect(srv.fieldWrites, isEmpty);
    await close(t);

    // يرى القسم في «باء» ولا يديره (موظّفٌ بلا «الصيانة والمبيعات» فيها): مقفلٌ بمكانه بلا نافذة
    FieldTeamCompanies.reset();
    seedB(manage: false);
    await openDetail(t, _kB);
    expect(find.byKey(const ValueKey('sub-field-open')), findsNothing);
    await openMoreAt(t, row());
    expect(find.descendant(of: row(), matching: find.byType(PermLockIcon)), findsOneWidget);
    await t.tap(row(), warnIfMissed: false);
    await t.pump(const Duration(seconds: 2));
    expect(find.byType(FieldCheckSendSheet), findsNothing);
    await close(t);

    // «جيم»: الخادم لا يوجّه القسم لها ⇒ لا مجموعة — ولو كان القسم مفعّلاً للمفتوحة
    await openDetail(t, _kC);
    await t.tap(find.text('المزيد'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final sheet = find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;
    for (var i = 0; i < 12; i++) {
      expect(row(), findsNothing);
      await t.drag(sheet, const Offset(0, -300));
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('الصيانة'), findsNothing);
    expect(srv.fieldWrites, isEmpty);
    await close(t);
  });

  testWidgets('شاشة المهمّة من صفّ «باء»: باسم شركتها، والملاحظة والإسناد بمفتاحها، وبيانات الدخول مقفلةٌ بسببها بلا طلب', (t) async {
    seedB();
    srv.tasks[_kB] = {300: _task(300, 'new')..['credentials_open'] = true};
    FieldTeamState.debugSet(const FieldSummary(available: false, canManage: false));
    await enterW(t);
    await pumpSim(t, _v, home: (_) => const FieldTaskScreen(taskId: 300, companyKey: _kB), settle: false);
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(find.byKey(const ValueKey('field-task-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('field-task-company')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('field-task-company')), matching: find.text('شركة باء')), findsOneWidget);
    expect(find.byKey(const ValueKey('field-task-blocked')), findsNothing);
    expect([srv.of('GET', '/api/v2/field/tasks/300', _kB).length, srv.of('GET', '/api/v2/field/staff', _kB).length], [1, 1]);

    final list = find.byType(Scrollable).first;
    // بيانات الدخول للفنّي: مقفلةٌ من «كل الشركات» بسببها، ولا طلب
    final creds = find.byKey(const ValueKey('field-creds-send-locked'));
    await t.scrollUntilVisible(creds, 200, scrollable: list);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('field-creds-send')), findsNothing, reason: 'لا زرّ إرسالٍ مفتوح لبيانات الدخول من «كل الشركات»');
    await t.tap(creds);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('بيانات الدخول للفنّي تُرسل من صفحة الشركة — افتح الشركة وحدها'), findsOneWidget);
    await t.pump(const Duration(seconds: 6)); // الرسالة العائمة تختفي

    // ملاحظةٌ للفنّي ⇒ بمفتاح «باء»
    await t.scrollUntilVisible(find.byKey(const ValueKey('field-note-send')), 200, scrollable: list);
    await t.enterText(find.descendant(of: find.byKey(const ValueKey('field-note')), matching: find.byType(EditableText)), 'اتصل به قبل الوصول');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('field-note-send')));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    final note = srv.of('POST', '/api/v2/field/tasks/300/note');
    expect(note, hasLength(1));
    expect([note.single.headers['x-company-key'], (note.single.data as Map)['note']], [_kB, 'اتصل به قبل الوصول']);
    expect(srv.requests.where((o) => o.uri.path.contains('credentials') || o.uri.path.endsWith('/password')), isEmpty);
    expect(server.requests.where((o) => o.uri.path.startsWith('/api/v2/field/')), isEmpty, reason: 'لا طلب قسمٍ للمفتوحة');
    for (final o in srv.requests.where((o) => o.uri.path.startsWith('/api/v2/field/'))) {
      expect(o.headers['x-company-key'], _kB, reason: o.uri.path);
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 25));
  });

  testWidgets('شاشة المهمّة والمفتاح مطفأٌ لشركتها: سطر السبب أعلاها، والإجراءات مقفلةٌ به بلا طلب', (t) async {
    seedB(routed: false);
    srv.tasks[_kB] = {301: _task(301, 'new')};
    await enterW(t);
    await pumpSim(t, _v, home: (_) => const FieldTaskScreen(taskId: 301, companyKey: _kB), settle: false);
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(find.byKey(const ValueKey('field-task-blocked')), findsOneWidget);
    expect(find.text('إجراءات صيانة هذه الشركة من صفحتها الآن — افتح الشركة وحدها'), findsOneWidget);
    noClipped(t, find.byKey(const ValueKey('field-task-blocked')), 'سطر القفل');
    final list = find.byType(Scrollable).first;
    await t.scrollUntilVisible(find.byKey(const ValueKey('field-note-send')), 200, scrollable: list);
    await t.enterText(find.descendant(of: find.byKey(const ValueKey('field-note')), matching: find.byType(EditableText)), 'ملاحظة');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('field-note-send')));
    await t.pump(const Duration(milliseconds: 600));
    expect(srv.fieldWrites, isEmpty, reason: 'مقفلٌ قبل الإرسال');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 25));
  });
}
