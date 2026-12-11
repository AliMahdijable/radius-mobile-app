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
import 'package:rad_mysvcs/api/tickets_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/screens/field_team/field_task_screen.dart';
import 'package:rad_mysvcs/screens/tickets/ticket_thread_screen.dart';
import 'package:rad_mysvcs/screens/tickets/tickets_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «التذاكر» من «كل الشركات» (١١ ديسمبر — الدفعة ب؛ المالك: «بلش بيهن كلهن بالتسلسل، وكل ما تبلش بشغلة تأكد ودقق»؛ الخادم dfd8480b):
///   • شركةٌ معروضة غير المفتوحة: للعرض بسببها ما لم يُعلن الخادم قبول كتابة تذاكرها الموجَّهة (routed_writes) — لا ردّ ولا حالة
///     ولا «حوّلها مهمّة» ولا طلب كتابة.
///   • حين يعلنها: الردّ وتغيير الحالة والإغلاق وإعادة الفتح تذهب **بمفتاح شركتها وحدها** (لا شيء للمفتوحة)، واسم شركتها ظاهرٌ
///     في المحادثة، وصفحة المشترك تبقى للمفتوحة وحدها، ولا تُسقَط قائمة مشتركيها بكلّ ردّ.
///   • «حوّلها مهمّة»: حال القسم من ملخّص شركتها، والأنواع والفريق والإنشاء بمفتاحها والجسم {ticket_id، type_id؟، staff_id؟} وحده؛
///     مقفلٌ بسببه حين لا يقبله الخادم لها؛ والمهمّة تُفتح بمفتاحها.
const _kOpen = 'c0000000000a1';
const _kEl = 'c0000000000e1';
const _base = '/api/v2/portal/tickets';
const _ticketsOff = 'الردّ على تذاكر هذه الشركة من صفحتها الآن — افتحها وحدها من «شركاتي» (لم يُحفظ شيء)';
const _fieldOff = 'صيانة هذه الشركة من صفحتها الآن — افتحها وحدها من «شركاتي» (لم يُحفظ شيء)';

String _iso(Duration ago) => DateTime.now().toUtc().subtract(ago).toIso8601String();

List<String> _actions(String status) => switch (status) {
      'open' || 'answered' => ['in_progress', 'resolved', 'closed'],
      'in_progress' => ['resolved', 'closed'],
      'resolved' => ['in_progress', 'closed'],
      _ => <String>[],
    };

Map<String, dynamic> _ticket(int id, String status, {required String name, required String user}) => {
      'id': id,
      'status': status,
      'category': 'internet',
      'subject': null,
      'subscriber': {'idx': '$id', 'username': user, 'name': name},
      'provider': 'earthlink',
      'unread': false,
      'seen_by_subscriber': true,
      'message_count': 1,
      'last_author': 'subscriber',
      'last_preview': 'النت مقطوع',
      'last_activity_at': _iso(const Duration(minutes: 7)),
      'created_at': _iso(const Duration(minutes: 30)),
      'updated_at': _iso(const Duration(minutes: 7)),
      'closed_at': null,
      'status_by': null,
      'status_at': null,
      'via': 'app',
      'can_reply': !['closed', 'cancelled'].contains(status),
      'can_reopen': ['resolved', 'closed'].contains(status),
      'actions': _actions(status),
    };

Map<String, dynamic> _fieldTask(int id, {String? staff, int? staffId}) => {
      'id': id,
      'title': 'النت مقطوع',
      'details': null,
      'status': staff == null ? 'new' : 'assigned',
      'status_label': kFieldStatusLabels[staff == null ? 'new' : 'assigned'],
      'type_id': 3,
      'type_name': 'صيانة ايرث',
      'source': 'ticket',
      'ticket_id': 9,
      'ticket_category': 'internet',
      'subscriber': {'name': 'مشترك ايرث', 'username': 'el.user', 'phone': '07801112233', 'phone2': null, 'idx': '9'},
      'address': null,
      'location': null,
      'assigned_staff_id': staffId,
      'assigned_staff_name': staff,
      'fail_reason': null,
      'hold_until': null,
      'hold_reason': null,
      'credentials_sent': false,
      'created_by': 'owner',
      'created_at': _iso(const Duration(minutes: 1)),
      'assigned_at': staff == null ? null : _iso(const Duration(minutes: 1)),
      'done_at': null,
      'updated_at': _iso(const Duration(minutes: 1)),
      'actions': ['assign', 'cancel'],
    };

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

/// خادمٌ لشركتين: المفتوحة (بلا مفتاح) تذكرتها #5 «مشترك سوبرنت»، وايرث لنك (بمفتاحها) تذكرتها #9 «مشترك ايرث» — فما يظهر تحت
/// اسمٍ غير اسمه خلطٌ يُكشف. يحفظ كلّ طلبٍ بمفتاحه، ويرفض الكتابة الموجَّهة والمفتاح مطفأٌ بنصّ الخادم.
class _Srv implements HttpClientAdapter {
  final asked = <String>[];

  /// كلّ كتابة: (الطريقة، المسار، المفتاح أو null للمفتوحة، الجسم).
  final writes = <(String, String, String?, Object?)>[];

  /// ما يعلنه ملخّص تذاكر ايرث لنك: true/false، أو null = بلا الحقل (خادمٌ أقدم).
  bool? ticketWrites = true;

  /// ما يعلنه ملخّص قسم الصيانة لايرث لنك: true/false، أو null = الخادم لا يوجّه القسم لها.
  bool? fieldWrites = true;

  /// ملخّص قسم الصيانة لايرث لنك: القسم مفعّلٌ لصفحتها، ويديره هذا المستخدم فيها.
  bool fieldAvailable = true;
  bool fieldCanManage = true;

  /// الردّ يُرفض والمفتاح مطفأ (أُطفئ بعد فتح المحادثة).
  bool refuseReply = false;
  Map<String, dynamic>? elTask;
  Map<String, dynamic> t9 = _ticket(9, 'open', name: 'مشترك ايرث', user: 'el.user');
  final msgs = <Map<String, dynamic>>[
    {'id': 1, 'side': 'subscriber', 'author': null, 'kind': 'text', 'event': null, 'body': 'النت مقطوع من الصبح', 'created_at': _iso(const Duration(minutes: 29))},
  ];
  int _mid = 10;

  List<(String, String, String?, Object?)> writesTo(String pathEnd) => [
        for (final w in writes)
          if (w.$2.endsWith(pathEnd)) w,
      ];

  void _setStatus(String s) {
    t9 = {...t9, 'status': s, 'can_reply': !['closed', 'cancelled'].contains(s), 'can_reopen': ['resolved', 'closed'].contains(s), 'actions': _actions(s)};
  }

  Map<String, dynamic> _event(String event) => {
        'id': _mid++,
        'side': 'manager',
        'author': 'owner',
        'kind': 'event',
        'event': event,
        'body': null,
        'created_at': _iso(Duration.zero),
      };

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    final path = o.uri.path;
    final m = o.method;
    asked.add('$m $path ${key ?? '-'}');
    if (m != 'GET') writes.add((m, path, key, o.data));
    final h = key == null ? const <String, List<String>>{} : {'x-company-key': [key]};
    final el = key == _kEl;
    Map<String, dynamic> body() => o.data is Map ? Map<String, dynamic>.from(o.data as Map) : <String, dynamic>{};

    // ── التذاكر ──
    if (path == '$_base/summary') {
      return _json(200, {
        'success': true,
        'available': true,
        'can_view': true,
        'can_reply': true,
        'counts': {'open': 1, 'answered': 0, 'closed': 0, 'unread': 0, 'total': 1},
        if (el && ticketWrites != null) 'routed_writes': ticketWrites,
      }, headers: h);
    }
    if (path == _base) {
      return _json(200, {
        'success': true,
        'filter': 'open',
        'items': [el ? t9 : _ticket(5, 'open', name: 'مشترك سوبرنت', user: 'sn.user')],
        'counts': {'open': 1, 'answered': 0, 'closed': 0, 'unread': 0, 'total': 1},
        'has_more': false,
        'next_offset': null,
      }, headers: h);
    }
    final one = RegExp(r'^/api/v2/portal/tickets/(\d+)(?:/(reply|status|reopen))?$').firstMatch(path);
    if (one != null) {
      // التذكرة #9 لايرث لنك وحدها: بلا مفتاحها (المفتوحة) لا وجود لها
      if (one.group(1) != '9' || !el) return _json(404, {'success': false, 'code': 'TICKET_NOT_FOUND', 'message': 'لم يُعثر على هذه التذكرة'}, headers: h);
      final act = one.group(2);
      if (act == null) return _json(200, {'success': true, 'ticket': t9, 'messages': msgs}, headers: h);
      if (ticketWrites != true || (act == 'reply' && refuseReply)) {
        return _json(409, {'success': false, 'code': 'TICKETS_ROUTED_OFF', 'message': _ticketsOff}, headers: h);
      }
      if (act == 'reply') {
        final msg = {'id': _mid++, 'side': 'manager', 'author': 'owner', 'kind': 'text', 'event': null, 'body': body()['body'], 'created_at': _iso(Duration.zero)};
        msgs.add(msg);
        _setStatus('answered');
        return _json(200, {'success': true, 'ticket': t9, 'message': msg}, headers: h);
      }
      final to = act == 'reopen' ? 'open' : '${body()['status']}';
      _setStatus(to);
      final ev = _event(act == 'reopen' ? 'reopened' : to);
      msgs.add(ev);
      return _json(200, {'success': true, 'ticket': t9, 'message': ev}, headers: h);
    }

    // ── قسم الصيانة ──
    if (path == '/api/v2/field/summary') {
      if (el && fieldWrites == null) {
        return _json(409, {'success': false, 'code': 'COMPANY_ROUTE_NOT_ALLOWED', 'message': 'هذه الصفحة لا تعمل بعد من «كل الشركات»'}, headers: h);
      }
      return _json(200, {
        'success': true,
        'available': !el || fieldAvailable,
        'can_manage': !el || fieldCanManage,
        'can_reopen': true,
        'can_admin': true,
        if (el) 'routed_writes': fieldWrites,
        'counts': {'new': 0, 'active': 0, 'failed': 0, 'paused': 0, 'done_today': 0},
        'staff_count': 1,
      }, headers: h);
    }
    if (path == '/api/v2/field/ticket-tasks') {
      final t = elTask;
      return _json(200, {
        'success': true,
        'items': el && t != null
            ? {
                '9': {'id': t['id'], 'status': t['status'], 'status_label': t['status_label'], 'assigned_staff_name': t['assigned_staff_name'], 'type_name': t['type_name']},
              }
            : <String, Object>{},
      }, headers: h);
    }
    if (path == '/api/v2/field/types') {
      return _json(200, {
        'success': true,
        'items': [
          {
            'id': el ? 3 : 1,
            'name': el ? 'صيانة ايرث' : 'صيانة سوبرنت',
            'ticket_categories': ['internet'],
            'check_kinds': <String>[],
            'assign_mode': 'auto',
            'default_staff_id': el ? 7 : 2,
            'sort_order': 0,
            'is_active': true,
          },
        ],
        'ticket_categories': [
          {'key': 'internet', 'label': 'انقطاع أو بطء'},
        ],
      }, headers: h);
    }
    if (path == '/api/v2/field/staff') {
      return _json(200, {
        'success': true,
        'items': [
          {
            'id': el ? 7 : 2,
            'kind': 'own',
            'full_name': el ? 'فنّي ايرث' : 'فنّي سوبرنت',
            'phone': null,
            'address': null,
            'role': 'tech',
            'role_label': 'فنّي صيانة',
            'is_active': true,
            'username': 'tech',
            'employee_id': null,
            'last_login_at': null,
            'last_seen_at': null,
            'active_tasks': 0,
          },
        ],
      }, headers: h);
    }
    if (path == '/api/v2/field/tasks' && m == 'POST') {
      if (!el) return _json(400, {'success': false, 'code': 'TITLE_REQUIRED', 'message': 'اكتب عنوان المهمّة'}, headers: h);
      if (fieldWrites != true) return _json(409, {'success': false, 'code': 'FIELD_ROUTED_OFF', 'message': _fieldOff}, headers: h);
      final b = body();
      final sid = b['staff_id'] is int ? b['staff_id'] as int : null;
      elTask = _fieldTask(300, staff: sid == null ? null : 'فنّي ايرث', staffId: sid);
      return _json(201, {'success': true, 'task': elTask!}, headers: h);
    }
    if (path == '/api/v2/field/tasks/300' && m == 'GET') {
      if (!el || elTask == null) return _json(404, {'success': false, 'code': 'TASK_NOT_FOUND', 'message': 'لم يُعثر على هذه المهمّة'}, headers: h);
      return _json(200, {'success': true, 'task': elTask!, 'events': <Object>[]}, headers: h);
    }
    return _json(200, {'success': true, 'data': <Object>[], 'items': <Object>[]}, headers: h);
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
      ],
    };

void main() {
  setUpAll(visualSetUpAll);
  late _Srv srv;
  final origToken = AccountApi.tokenSource;
  final origOnWrite = CompanyRoute.onWrite;
  final origPoll = TicketThreadScreen.pollEvery;

  Future<void> up(WidgetTester t) async {
    await visualSetUp(s1bSasOwner);
    srv = _Srv();
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    TicketThreadScreen.pollEvery = null;
    FieldTeamState.reset();
    MergedMode.reset();
    MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
    expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    MergedMode.focus.value = _kEl;
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    AccountApi.tokenSource = origToken;
    CompanyRoute.onWrite = origOnWrite;
    TicketThreadScreen.pollEvery = origPoll;
    FieldTeamState.reset();
    MergedMode.reset();
    await visualTearDown();
  }

  Future<void> settleReal(WidgetTester t, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> openSection(WidgetTester t, {double w = 390, double s = 1.0}) async {
    await pumpVisual(
      t,
      VisualDevice('', Size(w, 1400), 1),
      home: (_) => TicketsScreen.mergedPage(),
      wrap: (child) => Builder(
        builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(s)), child: child),
      ),
    );
    await settleReal(t);
  }

  Future<void> openThread(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('ticket-tile-9')));
    await settleReal(t);
  }

  /// لا نصٌّ مقصوصٌ داخل [scope].
  void noClipIn(Finder scope, String where) {
    for (final e in find.descendant(of: scope, matching: find.byType(RichText)).evaluate()) {
      final ro = e.renderObject;
      if (ro is RenderParagraph && ro.didExceedMaxLines) fail('«${ro.text.toPlainText()}» مقصوص $where');
    }
  }

  List<String> keyed(String pathPart) => [
        for (final a in srv.asked)
          if (a.contains(pathPart)) a.split(' ').last,
      ];

  for (final (label, flag) in [('المفتاح مطفأ', false), ('خادمٌ أقدم بلا الحقل', null)]) {
    testWidgets('١ ($label) شركةٌ غير المفتوحة للعرض بسببها: لا ردّ ولا حالة ولا «حوّلها مهمّة» ولا أيّ طلب كتابة', (t) async {
      await up(t);
      srv.ticketWrites = flag;
      await openSection(t);
      expect(find.text('مشترك ايرث'), findsOneWidget);
      expect(find.text('مشترك سوبرنت'), findsNothing, reason: 'قائمة الشركة المختارة لا المفتوحة');
      expect(find.textContaining('«ايرث لنك» للعرض هنا'), findsOneWidget, reason: 'سطر القسم يقولها بسببها');
      expect(find.text('للعرض هنا — الردّ وتغيير الحالة من صفحة الشركة نفسها'), findsOneWidget);
      await openThread(t);
      expect(find.byKey(const ValueKey('ticket-composer')), findsNothing);
      expect(find.byKey(const ValueKey('ticket-send')), findsNothing);
      for (final a in ['in_progress', 'resolved', 'closed', 'reopen']) {
        expect(find.byKey(ValueKey('ticket-action-$a')), findsNothing, reason: a);
      }
      expect(find.byKey(const ValueKey('ticket-open-subscriber')), findsNothing);
      expect(find.byKey(const ValueKey('ticket-field-convert')), findsNothing);
      expect(find.byKey(const ValueKey('ticket-field-convert-locked')), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('ticket-footer-note')), matching: find.textContaining('للعرض هنا')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('ticket-company')), matching: find.textContaining('ايرث لنك')), findsOneWidget);
      expect(srv.writes, isEmpty, reason: 'لا كتابة: ${srv.writes}');
      expect(keyed('$_base/9').toSet(), {_kEl}, reason: 'المحادثة بمفتاح شركتها');
      expect(t.takeException(), isNull);
      await down(t);
    });
  }

  for (final (w, s) in [(320.0, 1.2), (390.0, 1.0)]) {
    testWidgets('٢ @$w ×$s الخادم يقبلها: الردّ والحالة والإغلاق وإعادة الفتح بمفتاح شركتها وحدها، واسمها ظاهر، ولا تُسقَط قائمتها', (t) async {
      await up(t);
      final dropped = <String>[];
      CompanyRoute.onWrite = dropped.add;
      srv.t9 = {...srv.t9, 'unread': true};
      await openSection(t, w: w, s: s);
      expect(find.textContaining('للعرض هنا'), findsNothing, reason: 'لا قفل والخادم يقبل كتابتها');
      expect(find.textContaining('«ايرث لنك» تُدار من هنا'), findsOneWidget);
      await openThread(t);
      final tag = find.byKey(const ValueKey('ticket-company'));
      expect(find.descendant(of: tag, matching: find.textContaining('ايرث لنك')), findsOneWidget);
      noClipIn(tag, 'اسم الشركة @$w ×$s');
      expect(find.byKey(const ValueKey('ticket-open-subscriber')), findsNothing, reason: 'صفحة المشترك للمفتوحة وحدها');
      expect(find.byKey(const ValueKey('ticket-footer-note')), findsNothing);

      // الردّ
      await t.enterText(find.byKey(const ValueKey('ticket-composer')), 'تمّ الفحص — جرّب الآن');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('ticket-send')));
      await settleReal(t);
      var ws = srv.writesTo('/9/reply');
      expect(ws.length, 1);
      expect((ws.single.$1, ws.single.$3), ('POST', _kEl));
      expect(ws.single.$4, equals({'body': 'تمّ الفحص — جرّب الآن'}));
      expect(find.text('تمّ الفحص — جرّب الآن'), findsOneWidget, reason: 'الردّ ظاهرٌ في المحادثة');

      // قيد المعالجة
      await t.ensureVisible(find.byKey(const ValueKey('ticket-action-in_progress')));
      await t.tap(find.byKey(const ValueKey('ticket-action-in_progress')));
      await settleReal(t);
      ws = srv.writesTo('/9/status');
      expect((ws.length, ws.last.$3), (1, _kEl));
      expect(ws.last.$4, equals({'status': 'in_progress'}));

      // الإغلاق بتأكيد ثمّ إعادة الفتح
      await t.ensureVisible(find.byKey(const ValueKey('ticket-action-closed')));
      await t.tap(find.byKey(const ValueKey('ticket-action-closed')));
      await settleReal(t, 4);
      expect(srv.writesTo('/9/status').length, 1, reason: 'لا إغلاق قبل التأكيد');
      await t.tap(find.descendant(of: find.byType(DesignSheet), matching: find.text('أغلق')));
      await settleReal(t);
      ws = srv.writesTo('/9/status');
      expect((ws.length, ws.last.$3), (2, _kEl));
      expect(ws.last.$4, equals({'status': 'closed'}));
      expect(find.byKey(const ValueKey('ticket-composer')), findsNothing, reason: 'مغلقة');
      await t.ensureVisible(find.byKey(const ValueKey('ticket-action-reopen')));
      await t.tap(find.byKey(const ValueKey('ticket-action-reopen')));
      await settleReal(t);
      ws = srv.writesTo('/9/reopen');
      expect((ws.length, ws.single.$1, ws.single.$3), (1, 'POST', _kEl));
      expect(find.byKey(const ValueKey('ticket-composer')), findsOneWidget, reason: 'مفتوحةٌ من جديد');

      // كلّ كتابات التذكرة بمفتاح شركتها — لا شيء للمفتوحة، ولا تُسقَط قائمة مشتركيها
      expect(srv.writes.where((x) => x.$2.startsWith(_base)).map((x) => x.$3).toSet(), {_kEl});
      expect(srv.writes.where((x) => x.$3 == null), isEmpty, reason: 'لا كتابة للمفتوحة: ${srv.writes}');
      expect(dropped, isEmpty, reason: 'الردّ والحالة لا يُسقطان قائمة الشركة');
      // وقراءة محادثةٍ غير مقروءة لشركةٍ أخرى لا تسأل عن تذاكر المفتوحة (شارة «قوائم أخرى» للمفتوحة وحدها)
      expect(srv.asked.where((a) => a.contains(_base) && a.endsWith(' -')), isEmpty, reason: 'لا طلب تذاكر للمفتوحة: ${srv.asked}');
      expect(t.takeException(), isNull);
      await down(t);
    });
  }

  testWidgets('٣ المفتاح أُطفئ بعد فتح المحادثة: رفض الخادم برسالته، والنصّ باقٍ ولا رسالة تُضاف', (t) async {
    await up(t);
    await openSection(t);
    await openThread(t);
    srv.refuseReply = true;
    await t.enterText(find.byKey(const ValueKey('ticket-composer')), 'ردٌّ لن يُحفظ');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('ticket-send')));
    await settleReal(t);
    expect(find.text(_ticketsOff), findsOneWidget);
    expect(srv.writesTo('/9/reply').single.$3, _kEl);
    expect(srv.msgs.length, 1, reason: 'لم يُحفظ شيء');
    expect(t.widget<TextField>(find.byKey(const ValueKey('ticket-composer'))).controller!.text, 'ردٌّ لن يُحفظ', reason: 'النصّ باقٍ ليُعاد');
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٤ «حوّلها مهمّة» لشركة القائمة: حال القسم وأنواعها وفريقها بمفتاحها، والجسم {ticket_id، type_id، staff_id} وحده، ثمّ «مهمّة #N» تُفتح بمفتاحها', (t) async {
    await up(t);
    await openSection(t, w: 320, s: 1.2);
    await openThread(t);
    final convert = find.byKey(const ValueKey('ticket-field-convert'));
    expect(convert, findsOneWidget);
    expect(keyed('/api/v2/field/summary'), contains(_kEl));
    expect(keyed('/api/v2/field/ticket-tasks').toSet(), {_kEl}, reason: 'مهامّ تذاكرها عند فريقها هي');
    await t.ensureVisible(convert);
    await t.tap(convert);
    await settleReal(t);
    final sheet = find.byType(DesignSheet);
    expect(find.descendant(of: sheet, matching: find.textContaining('عند فريق «ايرث لنك»')), findsOneWidget, reason: 'اسم الشركة برأس الورقة');
    // (الاسمان معزولان باتّجاههما — FSI…PDI — فالمطابقة بالاحتواء)
    expect(find.descendant(of: sheet, matching: find.textContaining('صيانة ايرث')), findsOneWidget, reason: 'نوع شركتها المربوط بنوع التذكرة');
    expect(find.descendant(of: sheet, matching: find.textContaining('فنّي ايرث')), findsOneWidget, reason: 'شخص النوع التلقائيّ من فريقها');
    expect(find.textContaining('سوبرنت'), findsNothing, reason: 'لا نوع ولا فنّيّ من المفتوحة');
    noClipIn(sheet, 'ورقة التحويل @320 ×1.2');
    expect(keyed('/api/v2/field/types').last, _kEl);
    expect(keyed('/api/v2/field/staff').last, _kEl);
    expect(srv.writes, isEmpty);
    await t.tap(find.byKey(const ValueKey('ticket-convert-submit')));
    await settleReal(t);
    final ws = srv.writesTo('/api/v2/field/tasks');
    expect(ws.length, 1);
    expect((ws.single.$1, ws.single.$3), ('POST', _kEl));
    expect(ws.single.$4, equals({'ticket_id': 9, 'type_id': 3, 'staff_id': 7}), reason: 'الجسم هذه المفاتيح الثلاثة لا غير');
    expect(find.textContaining('أُنشئت المهمّة #300 وأُسندت'), findsOneWidget);
    final badge = find.byKey(const ValueKey('ticket-field-task'));
    expect(badge, findsOneWidget);
    expect(find.descendant(of: badge, matching: find.text('مهمّة #300')), findsOneWidget);
    expect(find.byKey(const ValueKey('ticket-field-convert')), findsNothing);
    await settleReal(t, 40); // رسالة النجاح تختفي
    await t.ensureVisible(find.byKey(const ValueKey('ticket-field-open')));
    await t.tap(find.byKey(const ValueKey('ticket-field-open')));
    await settleReal(t);
    expect(find.byType(FieldTaskScreen), findsOneWidget);
    expect(t.widget<FieldTaskScreen>(find.byType(FieldTaskScreen)).companyKey, _kEl);
    expect(keyed('/api/v2/field/tasks/300').toSet(), {_kEl}, reason: 'المهمّة تُقرأ بمفتاح شركتها');
    expect(srv.writes.where((x) => x.$3 == null), isEmpty, reason: 'لا كتابة للمفتوحة');
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٥ «حوّلها مهمّة» مقفلٌ بسببه حين لا يقبل الخادم صيانتها الموجَّهة، وغائبٌ حين لا يوجّه القسم لها — وشارة القائمة بمفتاحها', (t) async {
    await up(t);
    srv.fieldWrites = false;
    srv.elTask = null;
    await openSection(t);
    await openThread(t);
    expect(find.byKey(const ValueKey('ticket-field-convert')), findsNothing);
    final locked = find.byKey(const ValueKey('ticket-field-convert-locked'));
    expect(locked, findsOneWidget);
    await t.ensureVisible(locked);
    await t.tap(locked);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('إجراءات صيانة هذه الشركة من صفحتها الآن — افتح الشركة وحدها'), findsOneWidget);
    expect(find.byType(DesignSheet), findsNothing);
    expect(srv.writes, isEmpty);
    // والردّ يبقى مفتوحاً (مفتاحان مستقلّان)
    expect(find.byKey(const ValueKey('ticket-composer')), findsOneWidget);
    await down(t);

    // الخادم لا يوجّه القسم لها ⇒ لا سطر أصلاً
    await up(t);
    srv.fieldWrites = null;
    await openSection(t);
    await openThread(t);
    expect(find.byKey(const ValueKey('ticket-field-convert')), findsNothing);
    expect(find.byKey(const ValueKey('ticket-field-convert-locked')), findsNothing);
    expect(find.byKey(const ValueKey('ticket-field-task')), findsNothing);
    expect(srv.asked.where((a) => a.contains('/api/v2/field/ticket-tasks')), isEmpty, reason: 'لا سؤال عن مهامّ قسمٍ غير متاح');
    await down(t);

    // القسم غير مفعّلٍ لصفحتها ⇒ لا سطر ولا سؤال عن مهامّ تذاكرها (لا من القائمة ولا من المحادثة)
    await up(t);
    srv.fieldAvailable = false;
    await openSection(t);
    await openThread(t);
    expect(find.byKey(const ValueKey('ticket-field-convert')), findsNothing);
    expect(find.byKey(const ValueKey('ticket-field-convert-locked')), findsNothing);
    expect(find.byKey(const ValueKey('ticket-field-locked')), findsNothing);
    expect(keyed('/api/v2/field/summary'), contains(_kEl));
    expect(srv.asked.where((a) => a.contains('/api/v2/field/ticket-tasks')), isEmpty, reason: 'قسمٌ غير مفعّلٍ لها: ${srv.asked}');
    await down(t);

    // لا يديره فيها ⇒ مقفلٌ بمكانه بلا أيّ سؤالٍ عن المهامّ
    await up(t);
    srv.fieldCanManage = false;
    await openSection(t);
    await openThread(t);
    expect(find.byKey(const ValueKey('ticket-field-locked')), findsOneWidget);
    expect(find.byKey(const ValueKey('ticket-field-convert')), findsNothing);
    expect(srv.asked.where((a) => a.contains('/api/v2/field/ticket-tasks')), isEmpty, reason: 'لا يديره فيها: ${srv.asked}');
    expect(srv.writes, isEmpty);
    await down(t);

    // لتذكرتها مهمّةٌ أصلاً ⇒ شارتها في القائمة وفي المحادثة، بمفتاح شركتها
    await up(t);
    srv.elTask = _fieldTask(300, staff: 'فنّي ايرث', staffId: 7);
    await openSection(t);
    expect(find.byKey(const ValueKey('ticket-task-9')), findsOneWidget, reason: 'شارة «مهمّة» على تذكرة القائمة');
    expect(keyed('/api/v2/field/ticket-tasks').toSet(), {_kEl});
    await openThread(t);
    expect(find.descendant(of: find.byKey(const ValueKey('ticket-field-task')), matching: find.text('مهمّة #300')), findsOneWidget);
    expect(srv.writes, isEmpty);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٧ موظّفٌ بصفحاته («كل الصفحات»): صفحةٌ ليست صفحته الحاليّة للعرض بسببها ولو أعلن الخادم قبول كتابتها — لا ردّ ولا تحويل', (t) async {
    await up(t);
    final origEmp = MergedMode.fetchEmployeeRaw;
    addTearDown(() {
      MergedMode.fetchEmployeeRaw = origEmp;
      PermissionsService.debugReset();
    });
    PermissionsService.debugSet(isEmployee: true, permissions: {'tickets.view': true, 'tickets.reply': true, 'field.view': true});
    MergedMode.reset();
    // صفحات الموظّف من منفذها هو (لا شركات الحساب) — صفحته الحاليّة «سوبرنت»، وايرث لنك صفحةٌ أخرى له بلا `writes`
    MergedMode.fetchEmployeeRaw = () async => {
          'success': true,
          'routing': true,
          'writes': true,
          'companies': [
            {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0,
              'employee_id': 11, 'current': true, 'primary': true, 'writes': true},
            {'key': _kEl, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'u1', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'currency': 'IQD',
              'color_index': 3, 'employee_id': 13, 'current': false, 'primary': false, 'writes': false},
          ],
        };
    expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    expect(MergedMode.employeeSession, isTrue);
    expect(MergedMode.writeLockFor(_kEl), MergedMode.writeLockedText, reason: 'صفحةٌ ليست صفحته الحاليّة');
    expect(MergedMode.writeLockFor(_kOpen), isNull, reason: 'صفحته الحاليّة تُكتب');
    MergedMode.focus.value = _kEl;
    await openSection(t);
    expect(find.text('مشترك ايرث'), findsOneWidget);
    expect(find.text('للعرض هنا — الردّ وتغيير الحالة من صفحة الشركة نفسها'), findsOneWidget);
    await openThread(t);
    expect(find.byKey(const ValueKey('ticket-composer')), findsNothing);
    expect(find.byKey(const ValueKey('ticket-action-closed')), findsNothing);
    expect(find.byKey(const ValueKey('ticket-field-convert')), findsNothing);
    expect(find.byKey(const ValueKey('ticket-field-convert-locked')), findsNothing);
    expect(srv.writes, isEmpty);
    expect(keyed('$_base/9').toSet(), {_kEl}, reason: 'المحادثة بمفتاح صفحتها');
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٨ المحادثة تُفتح وملخّص قسم شركتها لم يُقرأ بعد: السطر يطلبه بمفتاحها ويظهر حين يصل (لا يعتمد على القائمة)', (t) async {
    await up(t);
    expect(FieldTeamCompanies.peek(_kEl), isNull, reason: 'لم يُقرأ بعد');
    await pumpVisual(t, const VisualDevice('', Size(390, 1400), 1), home: (_) => const TicketThreadScreen(ticketId: 9, companyKey: _kEl));
    await settleReal(t);
    expect(find.byKey(const ValueKey('ticket-field-convert')), findsOneWidget, reason: 'ظهر بعد وصول ملخّص شركتها: ${srv.asked}');
    expect(keyed('/api/v2/field/summary').toSet(), {_kEl});
    expect(keyed('/api/v2/field/ticket-tasks').toSet(), {_kEl});
    expect(keyed('$_base/9').toSet(), {_kEl});
    expect(srv.asked.where((a) => a.endsWith(' -') && (a.contains(_base) || a.contains('/api/v2/field/'))), isEmpty, reason: 'لا شيء للمفتوحة: ${srv.asked}');
    expect(srv.writes, isEmpty);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٦ النموذج والمسارات: الملخّص يقرأ routed_writes، والكتابات الخمس لا تُسقط القائمة، وما سواها يُسقطها', (t) async {
    expect(TicketsAccess.fromJson({'available': true, 'can_view': true, 'routed_writes': true}).routedWrites, true);
    expect(TicketsAccess.fromJson({'available': true, 'can_view': true, 'routed_writes': false}).routedWrites, false);
    expect(TicketsAccess.fromJson({'available': true, 'can_view': true}).routedWrites, isNull);
    expect(TicketsAccess.fromJson({'available': true, 'routed_writes': 'true'}).routedWrites, isNull, reason: 'نصٌّ ليس إعلاناً');
    for (final p in ['$_base/9/reply', '$_base/9/status', '$_base/1234567890123456/reopen', '/api/v2/field/tasks', '/api/v2/field/tasks/12/note']) {
      expect(CompanyRoute.keeps(p), isTrue, reason: p);
    }
    for (final p in ['$_base/9/cancel', '$_base/9', '$_base/x/reply', '$_base/9/reply/x', _base, '/api/portal/tickets/9/reply', '/api/v2/field/tasks/12',
      '/api/v2/field/staff', '/api/v2/subscribers/9/pay-debt', '/x$_base/9/reply', '/x/api/v2/field/tasks/12/note']) {
      expect(CompanyRoute.keeps(p), isFalse, reason: p);
    }
    // مفتاحٌ ليس مفتاح شركة ⇒ لا يُرسل شيء (وإلّا ذهب النداء للمفتوحة باسم شركةٍ أخرى)
    await up(t);
    final r = await t.runAsync(() => FieldTeamApi.createFromTicket(ticketId: 9, company: 'not-a-key'));
    expect((r!.task, r.linked, r.error != null), (null, false, true));
    expect(await t.runAsync(() => FieldTeamApi.ticketTasks([9], company: 'not-a-key')), isNull);
    expect(srv.asked.where((a) => a.contains('/api/v2/field/')), isEmpty);
    await down(t);
  });
}
