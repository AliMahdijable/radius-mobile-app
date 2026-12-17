import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/field_team_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/screens/field_team/field_row_gate.dart';
import 'package:rad_mysvcs/screens/field_team/field_team_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «الصيانة والمبيعات» قسماً كاملاً في «كل الشركات» (١٧ ديسمبر — المالك: «اكمل بعد تعميم الميزات الاخرى بوضع الشركتين»؛ الخادم
/// 4ab5ad38): شركة الشريط بمكانها — ملخّصها ومهامّها وفريقها وأنواعها وإعداداتها وحركاتها، وإنشاء المهمّة (بلا مشترك) وإدارة الفريق
/// والأنواع والإعدادات — كلّ نداءٍ بمفتاحها صراحةً، ولا شيء للمفتوحة؛ والكتابة مقفلةٌ بسببها حين لا يقبلها الخادم موجَّهةً (أو موظّفٌ
/// على صفحةٍ ليست صفحته)؛ ومشاركة الفريق للمفتوحة وحدها. و«الكل» ⇒ المفتوحة كما كانت حرفاً.
const _v = SimVariant(390, dark: false);
const _kA = 'c0000000000aa'; // المفتوحة (admin_id 2)
const _kB = 'c0000000000bb'; // ساسٌ أخرى
const _kE = 'c0000000000ee'; // ايرث لنك
const _kK = 'c0000000000cc'; // شركةٌ مضافة (kit)
const _lockText = 'إجراءات صيانة هذه الشركة من صفحتها الآن — افتح الشركة وحدها';

/// مفاتيح جسم «مهمّة جديدة» التي يقبلها الخادم موجَّهةً (companyRoutingAllow field-task-create bodyOnly).
const _createKeys = {'ticket_id', 'type_id', 'staff_id', 'title', 'details', 'address', 'lat', 'lng'};

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Map<String, dynamic> _sum({bool? routed = true, int staffCount = 1, bool admin = true}) => {
      'success': true,
      'available': true,
      'can_manage': true,
      'can_reopen': true,
      'can_admin': admin,
      'staff_count': staffCount,
      if (routed != null) 'routed_writes': routed,
      'counts': {'new': 1, 'active': 0, 'failed': 0, 'paused': 0, 'done_today': 0},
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
      'active_tasks': 0,
      'created_at': '2026-11-23T05:00:00Z',
    };

Map<String, dynamic> _type(int id, String name) => {
      'id': id,
      'name': name,
      'ticket_categories': ['internet'],
      'check_kinds': const <String>[],
      'assign_mode': 'manual',
      'default_staff_id': null,
      'sort_order': 0,
      'is_active': true,
    };

Map<String, dynamic> _task(int id, String title) => {
      'id': id,
      'title': title,
      'details': null,
      'status': 'new',
      'status_label': kFieldStatusLabels['new'],
      'type_id': null,
      'type_name': null,
      'source': 'manual',
      'ticket_id': null,
      'ticket_category': null,
      'subscriber': null,
      'address': null,
      'location': null,
      'assigned_staff_id': null,
      'assigned_staff_name': null,
      'fail_reason': null,
      'hold_until': null,
      'hold_reason': null,
      'credentials_sent': false,
      'created_by': 'owner',
      'created_at': _ago(const Duration(hours: 2)),
      'assigned_at': null,
      'done_at': null,
      'updated_at': _ago(const Duration(minutes: 30)),
      'actions': ['assign', 'cancel'],
    };

ResponseBody _json(int status, Object body, {String? key}) => ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      if (key != null) 'x-company-key': [key],
    });

/// خادم القسم لكلّ شركة (المفتوحة بلا مفتاح = '') — ملخّصها وفريقها وأنواعها ومهامّها وإعداداتها، وكتاباتها تُحفظ لها. شركةٌ
/// بمفتاحٍ لم يُعدّ لها شيء ⇒ رفض الخادم قبل المعالج. ما ليس من القسم يمضي للخادم الوهميّ العاديّ.
class _Field implements HttpClientAdapter {
  _Field(this.inner);
  final HttpClientAdapter inner;
  final requests = <RequestOptions>[];
  final Map<String, Map<String, dynamic>> summary = {};
  final Map<String, List<Map<String, dynamic>>> staff = {};
  final Map<String, List<Map<String, dynamic>>> types = {};
  final Map<String, List<Map<String, dynamic>>> tasks = {};
  int nextId = 500;

  static String keyOf(RequestOptions o) => (o.headers['x-company-key'] as String?) ?? '';

  List<RequestOptions> of(String method, String path, [String? key]) => [
        for (final o in requests)
          if (o.method == method && o.uri.path == path && (key == null || keyOf(o) == key)) o,
      ];

  List<RequestOptions> get writes => [
        for (final o in requests)
          if (o.method != 'GET') o,
      ];

  /// مفاتيح كلّ طلب قسمٍ وصل ('' = المفتوحة).
  Set<String> get fieldKeys => {for (final o in requests) keyOf(o)};

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = o.uri.path;
    if (!path.startsWith('/api/v2/field/') && path != '/api/v2/employees') return inner.fetch(o, requestStream, cancelFuture);
    requests.add(o);
    final k = keyOf(o);
    final echo = k.isEmpty ? null : k;
    final s = summary[k];
    if (s == null) {
      return _json(409, {'success': false, 'code': 'COMPANY_ROUTE_NOT_ALLOWED', 'message': 'هذا الإجراء غير متاح من «كل الشركات»'}, key: echo);
    }
    final m = o.method;
    final body = o.data is Map ? Map<String, dynamic>.from(o.data as Map) : const <String, dynamic>{};
    switch ((m, path)) {
      case ('GET', '/api/v2/field/summary'):
        return _json(200, s, key: echo);
      case ('GET', '/api/v2/field/staff'):
        return _json(200, {'success': true, 'items': staff[k] ?? const []}, key: echo);
      case ('GET', '/api/v2/field/types'):
        return _json(200, {'success': true, 'items': types[k] ?? const [], 'ticket_categories': const []}, key: echo);
      case ('GET', '/api/v2/field/tasks'):
        final all = tasks[k] ?? const <Map<String, dynamic>>[];
        final off = int.tryParse('${o.queryParameters['offset'] ?? 0}') ?? 0;
        final lim = int.tryParse('${o.queryParameters['limit'] ?? 30}') ?? 30;
        final page = all.skip(off).take(lim).toList();
        return _json(200, {'success': true, 'items': page, 'has_more': off + page.length < all.length, 'next_offset': off + page.length},
            key: echo);
      case ('GET', '/api/v2/field/activity'):
        return _json(200, {'success': true, 'items': const []}, key: echo);
      case ('GET', '/api/v2/field/check-settings'):
        return _json(200, {'success': true, 'settings': const <String, dynamic>{}, 'can_edit': true}, key: echo);
      case ('GET', '/api/v2/field/team-share'):
        return _json(200, {'success': true, 'shared_with': null, 'used_by': const [], 'candidates': const []}, key: echo);
      case ('GET', '/api/v2/employees'):
        return _json(200, {
          'success': true,
          'data': [
            {'id': 4, 'username': 'emp4', 'full_name': 'موظّف أربعة', 'is_active': true},
          ],
        }, key: echo);
      case ('POST', '/api/v2/field/tasks'):
        final t = _task(nextId++, '${body['title'] ?? ''}');
        (tasks[k] ??= []).insert(0, t);
        return _json(201, {'success': true, 'task': t}, key: echo);
      case ('POST', '/api/v2/field/staff'):
        final st = _staff(nextId++, '${body['full_name'] ?? 'موظّف'}');
        (staff[k] ??= []).add(st);
        return _json(201, {'success': true, 'staff': st}, key: echo);
      case ('POST', '/api/v2/field/types'):
        (types[k] ??= []).add(_type(nextId++, '${body['name']}'));
        return _json(201, {'success': true}, key: echo);
      case ('PUT', '/api/v2/field/check-settings'):
        return _json(200, {'success': true, 'settings': body, 'can_edit': true}, key: echo);
    }
    final act = RegExp(r'^/api/v2/field/staff/(\d+)/activity$').firstMatch(path);
    if (m == 'GET' && act != null) {
      final off = int.tryParse('${o.queryParameters['offset'] ?? 0}') ?? 0;
      return _json(200, {
        'success': true,
        'items': [
          {'id': 900 + off, 'move': 'done', 'task_id': 301, 'task_title': 'مهمّة باء', 'created_at': _ago(const Duration(hours: 1))},
        ],
        'has_more': off == 0,
        'next_offset': off + 1,
      }, key: echo);
    }
    return _json(200, {'success': true}, key: echo);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late SimServer server;
  late _Field srv;
  final origToken = AccountApi.tokenSource;
  final origFetch = MergedMode.fetchRaw;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'myservices'});
    srv = _Field(server);
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct-1';
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    SubscribersApi.clearAllCaches();
    FieldTeamState.reset();
    FieldTeamCompanies.reset();
    MergedMode.reset();
    CompanyRoute.debugReset();
    CompanyRefs.reset();
    // المفتوحة (بلا مفتاح) وشركة «باء» لكلٍّ قسمها وفريقها وأنواعها ومهامّها
    srv.summary[''] = _sum(routed: null);
    srv.staff[''] = [_staff(11, 'فنّي المفتوحة')];
    srv.types[''] = [_type(1, 'نوع المفتوحة')];
    srv.tasks[''] = [_task(101, 'مهمّة المفتوحة')];
    srv.summary[_kB] = _sum();
    srv.staff[_kB] = [_staff(71, 'حسن فنّي باء')];
    srv.types[_kB] = [_type(2, 'صيانة باء')];
    srv.tasks[_kB] = [_task(301, 'مهمّة باء')];
  });

  tearDown(() {
    AccountApi.tokenSource = origToken;
    MergedMode.fetchRaw = origFetch;
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    FieldTeamState.reset();
    FieldTeamCompanies.reset();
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
          {'key': _kK, 'code': 'nabd', 'provider': 'kit', 'username': 'nb@k', 'name': 'نبض كاف', 'status': 'ok', 'admin_id': 'nabd:3', 'ns': 'nK'},
        ],
      };

  Future<void> enterW(WidgetTester t) async {
    MergedMode.fetchRaw = () async => companies();
    await t.runAsync(() => MergedMode.load(fresh: true));
    MergedMode.active.value = true;
  }

  Future<void> pumpMore(WidgetTester t, [int n = 6]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> openSection(WidgetTester t, String? focus) async {
    MergedMode.focus.value = focus;
    await pumpSim(t, _v, home: (_) => FieldTeamScreen.mergedPage(), settle: false);
    await pumpMore(t);
  }

  /// حتى تختفي كلّ رسالةٍ عائمة (الخروج حركةٌ تحتاج إطارات) — فلا يُقرأ سببٌ سابقٌ مكان اللاحق.
  Future<void> clearSnack(WidgetTester t) async {
    for (var i = 0; i < 20 && find.byType(SnackBar).evaluate().isNotEmpty; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(find.byType(SnackBar), findsNothing);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  Future<void> tapIn(WidgetTester t, String key, String text) async {
    await t.tap(find.descendant(of: find.byKey(ValueKey(key)), matching: find.text(text)).first);
    await pumpMore(t, 4);
  }

  /// يمرّر قائمة التبويب [tab] حتى يظهر [key] (القائمة كسولة: ما تحت الشاشة لا يُبنى).
  Future<void> reveal(WidgetTester t, String tab, String key, [double delta = 250]) async {
    final list = find.descendant(of: find.byKey(ValueKey(tab)), matching: find.byType(Scrollable)).first;
    await t.scrollUntilVisible(find.byKey(ValueKey(key)), delta, scrollable: list);
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> type(WidgetTester t, String key, String text) async {
    await t.enterText(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(EditableText)), text);
    await t.pump();
  }

  group('النداءات بشركةٍ صريحة', () {
    test('كلّ نداءات القسم بشركة [company] بمفتاحها وحده — وبلاها للمفتوحة بلا مفتاح كما كانت', () async {
      Future<void> all(String? co) async {
        await FieldTeamApi.createOwn(fullName: 'سعد', username: 'saad1', password: 'pw123456', role: 'tech', company: co);
        await FieldTeamApi.linkEmployee(employeeId: 4, role: 'tech', company: co);
        await FieldTeamApi.updateStaff(71, {'is_active': false}, company: co);
        await FieldTeamApi.deleteStaff(71, company: co);
        await FieldTeamApi.saveType(name: 'تركيب', ticketCategories: const [], assignMode: 'manual', isActive: true, company: co);
        await FieldTeamApi.saveType(id: 2, name: 'تركيب', ticketCategories: const [], assignMode: 'manual', isActive: true, company: co);
        await FieldTeamApi.deleteType(2, company: co);
        await FieldTeamApi.tasks(filter: FieldTaskFilter.active, company: co);
        await FieldTeamApi.createTask(title: 'تركيب جديد', company: co);
        await FieldTeamApi.staffActivity(71, FieldPeriod.week, company: co);
        await FieldTeamApi.teamActivity(FieldPeriod.today, company: co);
        await FieldTeamApi.employees(company: co);
        await FieldTeamApi.checkSettings(company: co);
        await FieldTeamApi.saveCheckSettings(const FieldCheckSettings(), company: co);
      }

      const expected = [
        'POST /api/v2/field/staff',
        'POST /api/v2/field/staff',
        'PUT /api/v2/field/staff/71',
        'DELETE /api/v2/field/staff/71',
        'POST /api/v2/field/types',
        'PUT /api/v2/field/types/2',
        'DELETE /api/v2/field/types/2',
        'GET /api/v2/field/tasks',
        'POST /api/v2/field/tasks',
        'GET /api/v2/field/staff/71/activity',
        'GET /api/v2/field/activity',
        'GET /api/v2/employees',
        'GET /api/v2/field/check-settings',
        'PUT /api/v2/field/check-settings',
      ];
      await all(_kB);
      expect([for (final o in srv.requests) '${o.method} ${o.uri.path}'], expected);
      for (final o in srv.requests) {
        expect([o.headers['x-company-key'], o.headers['Authorization'] ?? o.headers['authorization']], [_kB, isNull],
            reason: '${o.method} ${o.uri.path} — بمفتاح شركته وتوكن الحساب وحده');
      }
      srv.requests.clear();
      await all(null);
      expect([for (final o in srv.requests) '${o.method} ${o.uri.path}'], expected);
      expect(srv.fieldKeys, {''}, reason: 'بلا شركةٍ صريحة ⇒ المفتوحة بلا مفتاح كما كانت');
    });

    test('مفتاحٌ غير صالح ⇒ لا طلب ولا كتابة، وسببٌ يقوله', () async {
      const bad = 'jt:7';
      final errs = <String?>[
        (await FieldTeamApi.createOwn(fullName: 'سعد', username: 'saad1', password: 'pw123456', role: 'tech', company: bad)).error,
        (await FieldTeamApi.linkEmployee(employeeId: 4, role: 'tech', company: bad)).error,
        (await FieldTeamApi.updateStaff(71, {'is_active': false}, company: bad)).error,
        (await FieldTeamApi.deleteStaff(71, company: bad)).error,
        (await FieldTeamApi.saveType(name: 'x', ticketCategories: const [], assignMode: 'manual', isActive: true, company: bad)).error,
        (await FieldTeamApi.deleteType(2, company: bad)).error,
        (await FieldTeamApi.tasks(filter: FieldTaskFilter.active, company: bad)).error,
        (await FieldTeamApi.createTask(title: 'x', company: bad)).error,
        (await FieldTeamApi.staffActivity(71, FieldPeriod.week, company: bad)).error,
        (await FieldTeamApi.teamActivity(FieldPeriod.today, company: bad)).error,
        (await FieldTeamApi.employees(company: bad)).error,
        (await FieldTeamApi.checkSettings(company: bad)).error,
        (await FieldTeamApi.saveCheckSettings(const FieldCheckSettings(), company: bad)).error,
      ];
      for (final (i, e) in errs.indexed) {
        expect(e, 'تعذّر تحديد شركة المشترك — أغلق الصفحة وافتحها من جديد', reason: '#$i');
      }
      expect(srv.requests, isEmpty);
      expect(server.requests, isEmpty);
    });

    test('«مهمّة جديدة» لشركةٍ موجَّهة: بلا كائن المشترك (يُرفض هنا بلا طلب)، وجسمها مفاتيح ما يقبله الخادم وحدها', () async {
      const sub = FieldSubscriber(name: 'علي كريم', username: 'ali.k@sn', phone: '07801112233', idx: '4411');
      final refused = await FieldTeamApi.createTask(title: 'الخطّ مقطوع', subscriber: sub, company: _kB);
      expect([refused.task, refused.error], [isNull, kFieldRoutedSubscriberText]);
      expect(srv.requests, isEmpty, reason: 'لا كائن مشتركٍ موجَّهاً');

      final ok = await FieldTeamApi.createTask(
        title: ' تركيب جديد ',
        typeId: 2,
        staffId: 71,
        address: 'الحيّ، الشارع',
        details: 'قرب المدرسة',
        location: (lat: 33.3, lng: 44.4),
        company: _kB,
      );
      expect(ok.error, isNull);
      final post = srv.of('POST', '/api/v2/field/tasks', _kB).single;
      final body = Map<String, dynamic>.from(post.data as Map);
      expect(_createKeys.containsAll(body.keys), isTrue, reason: '${body.keys}');
      expect(body, {'title': 'تركيب جديد', 'type_id': 2, 'staff_id': 71, 'address': 'الحيّ، الشارع', 'details': 'قرب المدرسة', 'lat': 33.3, 'lng': 44.4});

      // المفتوحة كما كانت: المشترك معه
      final open = await FieldTeamApi.createTask(title: 'الخطّ مقطوع', subscriber: sub);
      expect(open.error, isNull);
      final openBody = Map<String, dynamic>.from(srv.of('POST', '/api/v2/field/tasks', '').single.data as Map);
      expect(openBody['subscriber'], containsPair('idx', '4411'));
    });
  });

  group('القسم في «قوائم أخرى» لشركة الشريط', () {
    testWidgets('«باء» والكتابة مُعلَنة: كلّ قراءةٍ بمفتاحها ولا شيء للمفتوحة، و«مهمّة جديدة» باسمها بلا مشتركٍ وتُنشأ لها', (t) async {
      await enterW(t);
      await openSection(t, _kB);
      expect(find.byKey(const ValueKey('field-tabs')), findsOneWidget);
      expect(find.byKey(const ValueKey('field-task-301')), findsOneWidget);
      expect(find.byKey(const ValueKey('field-task-101')), findsNothing, reason: 'لا مهامّ المفتوحة تحت اسم «باء»');
      expect(srv.fieldKeys, {_kB}, reason: 'لا طلب قسمٍ للمفتوحة');
      for (final p in ['/api/v2/field/summary', '/api/v2/field/tasks', '/api/v2/field/staff', '/api/v2/field/types']) {
        expect(srv.of('GET', p, _kB), isNotEmpty, reason: p);
      }
      expect(FieldTeamState.gate.value, isNull, reason: 'ملخّص شركةٍ أخرى لا يُكتب في حال المفتوحة العامّة');
      expect(FieldTeamCompanies.peek(_kB)?.routedWrites, isTrue, reason: 'يبقى لصفوفها ونافذة مهمّتها');

      await t.tap(find.byKey(const ValueKey('field-new-task')));
      await pumpMore(t, 4);
      expect(find.text('مهمّة جديدة · «شركة باء»'), findsOneWidget);
      expect(find.byKey(const ValueKey('field-new-routed-sub')), findsOneWidget);
      expect(find.byKey(const ValueKey('field-new-sub-mode')), findsNothing, reason: 'البحث في مشتركي المفتوحة لا يُعرض لها');
      await type(t, 'field-new-title', 'تركيب عند الجيران');
      await tapIn(t, 'field-new-submit', 'إنشاء');
      final post = srv.of('POST', '/api/v2/field/tasks');
      expect(post, hasLength(1));
      expect(_Field.keyOf(post.single), _kB);
      expect((post.single.data as Map).containsKey('subscriber'), isFalse);
      expect((post.single.data as Map)['title'], 'تركيب عند الجيران');
      expect(server.requests.where((o) => o.uri.path.startsWith('/api/v2/subscribers/search')), isEmpty);
      expect(srv.fieldKeys, {_kB});

      // المهمّة من بطاقتها ⇒ شاشتها بمفتاح «باء»
      await t.pump(const Duration(seconds: 5));
      await reveal(t, 'field-tab-tasks', 'field-task-301');
      await t.tap(find.byKey(const ValueKey('field-task-301')));
      await pumpMore(t);
      expect(srv.of('GET', '/api/v2/field/tasks/301', _kB), isNotEmpty);
      expect(srv.fieldKeys, {_kB});
      await close(t);
    });

    testWidgets('«عرض المزيد» من مهامّ «باء» بمفتاحها', (t) async {
      srv.tasks[_kB] = [for (var i = 0; i < 35; i++) _task(400 + i, 'مهمّة باء $i')];
      await enterW(t);
      await openSection(t, _kB);
      await reveal(t, 'field-tab-tasks', 'field-tasks-more', 400);
      await t.tap(find.byKey(const ValueKey('field-tasks-more')));
      await pumpMore(t);
      final pages = srv.of('GET', '/api/v2/field/tasks', _kB).map((o) => '${o.queryParameters['offset']}').toList();
      expect(pages, containsAll(['0', '30']));
      expect(srv.fieldKeys, {_kB});
      await close(t);
    });

    testWidgets('ايرث لنك وشركةٌ مضافة يخدمهما القسم بمفتاح كلٍّ منهما', (t) async {
      for (final k in [_kE, _kK]) {
        srv.summary[k] = _sum();
        srv.tasks[k] = [_task(k == _kE ? 601 : 701, 'مهمّة $k')];
      }
      await enterW(t);
      for (final k in [_kE, _kK]) {
        srv.requests.clear();
        await openSection(t, k);
        expect(find.byKey(ValueKey('field-task-${k == _kE ? 601 : 701}')), findsOneWidget, reason: k);
        expect(srv.fieldKeys, {k}, reason: k);
        await close(t);
      }
    });

    testWidgets('«باء» والكتابة غير مُعلَنة (false وغيابها): الأزرار بمكانها مقفلةٌ بسببها — لا ورقة ولا كتابة', (t) async {
      await enterW(t);
      for (final flag in <bool?>[false, null]) {
        srv.summary[_kB] = _sum(routed: flag);
        FieldTeamCompanies.reset();
        await openSection(t, _kB);
        expect(find.byKey(const ValueKey('field-new-task')), findsNothing, reason: '$flag');
        await t.tap(find.byKey(const ValueKey('field-new-task-locked')));
        await t.pump(const Duration(milliseconds: 400));
        expect(find.text(_lockText), findsOneWidget, reason: '$flag');
        expect(find.byKey(const ValueKey('field-new-title')), findsNothing, reason: 'لا ورقة — $flag');
        await clearSnack(t);

        await t.tap(find.text('الفريق (1)'));
        await pumpMore(t);
        expect(find.byKey(const ValueKey('field-staff-add')), findsNothing);
        await reveal(t, 'field-tab-staff', 'field-staff-add-locked');
        expect(find.text(_lockText), findsNothing);
        await t.tap(find.byKey(const ValueKey('field-staff-add-locked')));
        await t.pump(const Duration(milliseconds: 400));
        expect(find.text(_lockText), findsOneWidget, reason: 'سبب شركة القسم لا «للمدير وحده»');
        await clearSnack(t);
        await reveal(t, 'field-tab-staff', 'field-staff-switch-71');
        await t.tap(find.byKey(const ValueKey('field-staff-switch-71')));
        await t.pump(const Duration(milliseconds: 400));
        await clearSnack(t);

        await t.tap(find.text('الأنواع'));
        await pumpMore(t);
        expect(find.byKey(const ValueKey('field-type-add')), findsNothing);
        await reveal(t, 'field-tab-types', 'field-type-add-locked');
        await t.tap(find.byKey(const ValueKey('field-type-add-locked')));
        await t.pump(const Duration(milliseconds: 400));
        expect(find.text(_lockText), findsOneWidget, reason: 'سبب شركة القسم لا «للمدير وحده»');
        await clearSnack(t);
        await reveal(t, 'field-tab-types', 'field-check-settings-edit', -250);
        expect(find.byKey(const ValueKey('field-type-locked-2'), skipOffstage: false), findsOneWidget);
        expect(find.descendant(of: find.byKey(const ValueKey('field-check-settings-edit')), matching: find.byIcon(LucideIcons.lock300)),
            findsOneWidget, reason: 'زرّ الإعدادات بقفله');
        await t.tap(find.byKey(const ValueKey('field-check-settings-edit')));
        await t.pump(const Duration(milliseconds: 400));
        expect(find.text(_lockText), findsOneWidget);
        expect(find.byKey(const ValueKey('field-check-settings-save')), findsNothing, reason: 'لا ورقة إعدادات');
        await close(t);
      }
      expect(srv.writes, isEmpty, reason: 'مقفلٌ قبل الإرسال');
      expect(srv.fieldKeys, {_kB});
    });

    testWidgets('«الفريق» لـ«باء»: بلا مشاركة الفريق (للمفتوحة وحدها)، والحركات والإضافة بمفتاحها', (t) async {
      await enterW(t);
      await openSection(t, _kB);
      await t.tap(find.text('الفريق (1)'));
      await pumpMore(t);
      expect(srv.requests.where((o) => o.uri.path == '/api/v2/field/team-share'), isEmpty, reason: 'لا قراءة مشاركةٍ لشركةٍ غير المفتوحة');
      expect(srv.of('GET', '/api/v2/field/activity', _kB), isNotEmpty);
      await reveal(t, 'field-tab-staff', 'field-staff-71');
      expect(find.byKey(const ValueKey('field-staff-11'), skipOffstage: false), findsNothing);
      final up = find.descendant(of: find.byKey(const ValueKey('field-tab-staff')), matching: find.byType(Scrollable)).first;
      await t.scrollUntilVisible(find.byKey(const ValueKey('field-staff-add')), -250, scrollable: up);

      await t.tap(find.byKey(const ValueKey('field-staff-add')));
      await pumpMore(t, 4);
      await type(t, 'field-staff-name', 'سعد الجديد');
      await type(t, 'field-staff-username', 'saad.b');
      await type(t, 'field-staff-password', 'pw123456');
      await tapIn(t, 'field-staff-save', 'إضافة');
      final post = srv.of('POST', '/api/v2/field/staff');
      expect(post, hasLength(1));
      expect([_Field.keyOf(post.single), (post.single.data as Map)['full_name']], [_kB, 'سعد الجديد']);
      await t.pump(const Duration(seconds: 5));
      // ورقة الحساب الجديد تعرض بياناته ⇒ «تمّ»
      if (find.text('تمّ').evaluate().isNotEmpty) {
        await t.tap(find.text('تمّ').last);
        await pumpMore(t, 4);
      }

      // موظّفٌ موجود: قائمة موظّفي «باء» وربطه بمفتاحها
      await reveal(t, 'field-tab-staff', 'field-staff-add', -250);
      await t.tap(find.byKey(const ValueKey('field-staff-add')));
      await pumpMore(t, 4);
      await tapIn(t, 'field-staff-mode', 'موظّف موجود');
      expect(srv.of('GET', '/api/v2/employees', _kB), isNotEmpty);
      await t.tap(find.byKey(const ValueKey('field-staff-employee')));
      await pumpMore(t, 4);
      await t.tap(find.textContaining('موظّف أربعة').last); // الاسم بعازلَي الاتّجاه
      await pumpMore(t, 4);
      await tapIn(t, 'field-staff-save', 'إضافة');
      final link = srv.of('POST', '/api/v2/field/staff').last;
      expect([_Field.keyOf(link), (link.data as Map)['employee_id']], [_kB, 4]);
      await t.pump(const Duration(seconds: 5));

      // حركاته ⇒ ورقته بمفتاحها، و«عرض المزيد» كذلك
      await reveal(t, 'field-tab-staff', 'field-staff-moves-71');
      await t.tap(find.byKey(const ValueKey('field-staff-moves-71')));
      await pumpMore(t, 4);
      await t.tap(find.byKey(const ValueKey('field-activity-more')));
      await pumpMore(t, 4);
      expect(srv.of('GET', '/api/v2/field/staff/71/activity', _kB).map((o) => '${o.queryParameters['offset']}'), containsAll(['0', '1']));
      await t.tapAt(const Offset(20, 40)); // يغلق الورقة
      await pumpMore(t, 4);

      // تعديله ⇒ PUT بمفتاحها
      await reveal(t, 'field-tab-staff', 'field-staff-edit-71');
      await t.tap(find.byKey(const ValueKey('field-staff-edit-71')));
      await pumpMore(t, 4);
      await type(t, 'field-staff-name', 'حسن المعدَّل');
      await tapIn(t, 'field-staff-save', 'حفظ');
      final edit = srv.of('PUT', '/api/v2/field/staff/71');
      expect([edit.length, _Field.keyOf(edit.single), (edit.single.data as Map)['full_name']], [1, _kB, 'حسن المعدَّل']);
      await t.pump(const Duration(seconds: 5));

      // كلمة مروره ⇒ PUT بمفتاحها
      await reveal(t, 'field-tab-staff', 'field-staff-pw-71');
      await t.tap(find.byKey(const ValueKey('field-staff-pw-71')));
      await pumpMore(t, 4);
      await type(t, 'field-password-new', 'newpass99');
      await tapIn(t, 'field-password-save', 'حفظ');
      final pw = srv.of('PUT', '/api/v2/field/staff/71').where((o) => (o.data as Map).containsKey('password')).toList();
      expect([pw.length, _Field.keyOf(pw.single)], [1, _kB]);
      await t.pump(const Duration(seconds: 5));
      if (find.text('تمّ').evaluate().isNotEmpty) {
        await t.tap(find.text('تمّ').last);
        await pumpMore(t, 4);
      }

      // إيقافه ⇒ PUT is_active بمفتاحها
      await reveal(t, 'field-tab-staff', 'field-staff-switch-71');
      await t.tap(find.byKey(const ValueKey('field-staff-switch-71')));
      await pumpMore(t, 4);
      final off = srv.of('PUT', '/api/v2/field/staff/71').where((o) => (o.data as Map).containsKey('is_active')).toList();
      expect([off.length, _Field.keyOf(off.single)], [1, _kB]);
      await t.pump(const Duration(seconds: 5));

      // حذفه ⇒ DELETE بمفتاحها
      await reveal(t, 'field-tab-staff', 'field-staff-del-71');
      await t.tap(find.byKey(const ValueKey('field-staff-del-71')));
      await pumpMore(t, 4);
      await t.tap(find.text('حذف').last);
      await pumpMore(t, 4);
      final del = srv.of('DELETE', '/api/v2/field/staff/71');
      expect([del.length, _Field.keyOf(del.single)], [1, _kB]);
      expect(srv.fieldKeys, {_kB});
      await close(t);
    });

    testWidgets('«الأنواع» لـ«باء»: نوعٌ جديد وإعدادات الفحص بمفتاحها', (t) async {
      await enterW(t);
      await openSection(t, _kB);
      await t.tap(find.text('الأنواع'));
      await pumpMore(t);
      expect(srv.of('GET', '/api/v2/field/check-settings', _kB), isNotEmpty);
      expect(find.byKey(const ValueKey('field-type-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('field-type-1')), findsNothing);

      await t.tap(find.byKey(const ValueKey('field-type-add')));
      await pumpMore(t, 4);
      await type(t, 'field-type-name', 'تركيب باء');
      await tapIn(t, 'field-type-save', 'حفظ');
      final post = srv.of('POST', '/api/v2/field/types');
      expect([post.length, _Field.keyOf(post.single), (post.single.data as Map)['name']], [1, _kB, 'تركيب باء']);
      await t.pump(const Duration(seconds: 5)); // رسالة «حُفظ» العائمة تختفي

      final list = find.byType(Scrollable).first;
      await t.scrollUntilVisible(find.byKey(const ValueKey('field-check-settings-edit')), -200, scrollable: list);
      await t.tap(find.byKey(const ValueKey('field-check-settings-edit')));
      await pumpMore(t, 4);
      await tapIn(t, 'field-check-settings-save', 'حفظ');
      final put = srv.of('PUT', '/api/v2/field/check-settings');
      expect([put.length, _Field.keyOf(put.single)], [1, _kB]);
      await t.pump(const Duration(seconds: 5));

      await reveal(t, 'field-tab-types', 'field-type-del-2');
      await t.tap(find.byKey(const ValueKey('field-type-del-2')));
      await pumpMore(t, 4);
      await t.tap(find.text('حذف').last);
      await pumpMore(t, 4);
      final del = srv.of('DELETE', '/api/v2/field/types/2');
      expect([del.length, _Field.keyOf(del.single)], [1, _kB]);
      expect(srv.fieldKeys, {_kB});
      await close(t);
    });

    testWidgets('«الكل»: المفتوحة كما كانت حرفاً — بلا مفتاح، وحالها العامّة تُحفظ، ومشاركة الفريق تُقرأ لها', (t) async {
      await enterW(t);
      await openSection(t, null);
      expect(find.byKey(const ValueKey('field-task-101')), findsOneWidget);
      expect(find.byKey(const ValueKey('field-task-301')), findsNothing);
      expect(FieldTeamState.gate.value?.available, isTrue);
      await t.tap(find.text('الفريق (1)'));
      await pumpMore(t);
      expect(srv.of('GET', '/api/v2/field/team-share', ''), isNotEmpty);
      expect(srv.fieldKeys, {''}, reason: 'لا مفتاح شركة');
      await close(t);
    });

    testWidgets('موظّفٌ بصفحاته: صفحةٌ ليست صفحته الحاليّة مقفلةٌ بسببها ولو أعلن الخادم قبول كتابتها', (t) async {
      final origEmp = MergedMode.fetchEmployeeRaw;
      addTearDown(() => MergedMode.fetchEmployeeRaw = origEmp);
      PermissionsService.debugSet(isEmployee: true, permissions: {'field.view': true});
      MergedMode.reset();
      MergedMode.fetchEmployeeRaw = () async => {
            'success': true,
            'routing': true,
            'writes': true,
            'companies': [
              {'key': _kA, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a',
                'currency': 'IQD', 'color_index': 0, 'employee_id': 11, 'current': true, 'primary': true, 'writes': true,
                'permissions': {'field.view': true}},
              {'key': _kB, 'code': 'jt', 'username': 'u1', 'name': 'شركة باء', 'status': 'ok', 'admin_id': 'jt:7', 'ns': 'b',
                'currency': 'IQD', 'color_index': 1, 'employee_id': 13, 'current': false, 'primary': false, 'writes': false,
                'permissions': {'field.view': true}},
              {'key': _kE, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'u2', 'name': 'ايرث هاء', 'status': 'ok',
                'admin_id': 'earthlink:5', 'ns': 'e', 'currency': 'IQD', 'color_index': 2, 'employee_id': 14, 'current': false,
                'primary': false, 'writes': true, 'permissions': {'field.view': false}},
            ],
          };
      expect(await t.runAsync(() => MergedMode.enter()), isTrue);
      expect(MergedMode.writeLockFor(_kB), MergedMode.writeLockedText);
      await openSection(t, _kB);
      expect(find.byKey(const ValueKey('field-task-301')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('field-new-task-locked')));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text(MergedMode.writeLockedText), findsOneWidget);
      expect(find.byKey(const ValueKey('field-new-title')), findsNothing);
      await close(t);
      expect(srv.writes, isEmpty);

      // صفحةٌ لا يملك فيها «الصيانة والمبيعات» ⇒ لا طلب لها ولا شاشة القسم
      srv.summary[_kE] = _sum();
      srv.requests.clear();
      await openSection(t, _kE);
      expect(find.byKey(const ValueKey('field-tabs')), findsNothing);
      expect(srv.requests, isEmpty);
      await close(t);
    });
  });

  test('سبب القفل الموحَّد للقسم هو سبب إجراءات المهمّة نفسه', () {
    expect(FieldRowGate.openCompanyOnlyText(), _lockText);
  });
}
