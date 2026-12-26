import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/bell_api.dart';
import 'package:rad_mysvcs/api/renew_requests_api.dart';
import 'package:rad_mysvcs/api/tickets_api.dart';
import 'package:rad_mysvcs/models/app_notification.dart';
import 'package:rad_mysvcs/screens/notifications/inbox_screen.dart';
import 'package:rad_mysvcs/screens/renew/renew_widgets.dart';
import 'package:rad_mysvcs/screens/tickets/ticket_thread_screen.dart';
import 'package:rad_mysvcs/screens/tickets/ticket_widgets.dart';
import 'package:rad_mysvcs/screens/top_actions.dart';
import 'package:rad_mysvcs/services/alerts_service.dart';
import 'package:rad_mysvcs/services/bell_sync.dart';
import 'package:rad_mysvcs/services/inbox_service.dart';
import 'package:rad_mysvcs/services/merged_bell.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/widgets/company_tag.dart';
import 'package:rad_mysvcs/widgets/merged_company_strip.dart';

import 'visual_perm/visual_perm_harness.dart';

/// 🔔 الجرس في «كل الشركات» بالتطبيق (٢٦ ديسمبر ٢٠٢٦ — المالك: «كلها ب ٢٢٢»، بعد أن نزل بالموقع):
///   • طلبات التجديد والتذاكر التي تنتظر في **كلّ** شركاتك — لا المفتوحة وحدها — كلّ صفٍّ بشارة شركته، والعدد مجموعها بلا تكرار.
///   • كلّ شركةٍ غير المفتوحة تُقرأ **بمفتاحها**؛ والمفتوحة بحالها كما كانت (بلا مفتاح)؛ وخارج الوضع لا طلب ولا رقم.
///   • النقر يفتح الطلب أو التذكرة **داخل شركته**: صورته وقراره وردّه بمفتاحها، وللعرض بسببها حين لا يقبلها خادمها (أو فايبر اكس).
///   • إشعار الطلب/التذكرة غير المقروء بالصندوق لا يُعدّ مع طلبه ثانيةً؛ وشركةٌ تعذّرت قراءتها تُسمّى ويبقى ما عُرف عنها.
///   • صفحةٌ واحدة برابطين لا تُعرض ولا تُعدّ مرّتين.
///   • «تعليم الكلّ كمقروء» و«مسح الكلّ»: حالة كلّ شركةٍ تُقرأ بمفتاحها وتُطبَّق على إشعاراتها وحدها، والضغطة تُرسل لكلّ شركة
///     (لا فايبر اكس)، وما تعذّر يُعاد.
const _kOpen = 'c0000000000a1';
const _kEl = 'c0000000000e1';
const _kKit = 'c0000000000b1';
const _kFx = 'c0000000000f1';
const _kDup = 'c0000000000d1';
const _renew = '/api/v2/portal/renew-requests';
const _tickets = '/api/v2/portal/tickets';

String _iso(Duration ago) => DateTime.now().toUtc().subtract(ago).toIso8601String();

final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

Map<String, dynamic> _req(int id, String status, {required String name, String code = 'earthlink'}) => {
      'id': id,
      'status': status,
      'months': 1,
      'package': {'id': '12', 'name': 'Fiber 50', 'same': true},
      'unit_price': 35000,
      'amount': 35000,
      'pay_method': 'zaincash',
      'created_at': _iso(const Duration(minutes: 12)),
      'decided_at': status == 'pending' ? null : _iso(const Duration(minutes: 1)),
      'done_at': null,
      'reject_reason': null,
      'company_code': code,
      'subscriber': {'idx': '$id', 'username': 'user$id', 'name': name},
      'current_package': 'Fiber 50',
      'note': null,
      'via': 'app',
      'image': {'available': true, 'expires_at': DateTime.now().toUtc().add(const Duration(hours: 20)).toIso8601String()},
      'decided_by': status == 'accepted' ? 'owner' : null,
      'done_source': null,
    };

Map<String, dynamic> _ticket(int id, String status, {required String name, bool unread = false, int minutesAgo = 7}) => {
      'id': id,
      'status': status,
      'category': 'internet',
      'subject': null,
      'subscriber': {'idx': '$id', 'username': 'user$id', 'name': name},
      'provider': 'sas4',
      'unread': unread,
      'seen_by_subscriber': true,
      'message_count': 1,
      'last_author': 'subscriber',
      'last_preview': 'النت مقطوع',
      'last_activity_at': _iso(Duration(minutes: minutesAgo)),
      'created_at': _iso(const Duration(hours: 1)),
      'updated_at': _iso(Duration(minutes: minutesAgo)),
      'closed_at': null,
      'status_by': null,
      'status_at': null,
      'via': 'app',
      'moved': false,
      'image_count': 0,
      'can_reply': !['closed', 'cancelled'].contains(status),
      'can_reopen': ['resolved', 'closed'].contains(status),
      'actions': status == 'open' ? ['in_progress', 'resolved', 'closed'] : <String>[],
    };

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

/// شركةٌ في الخادم الوهميّ: طلباتها وتذاكرها وحالة جرسها.
class _Co {
  _Co(this.adminId);
  final String adminId;

  /// «طلبات التفعيل» مفتوحةٌ له فيها.
  bool renewOn = true;

  /// ما تعلنه قائمتها الموجَّهة: true/false، أو null = بلا الحقل (خادمٌ أقدم).
  bool? renewRouted = true;

  /// «تفعيل الآن» بإعدادها الموجَّه (٢٦ ديسمبر — exec ⇐ renew_routed ثمّ rx_routed): true ⇒ `exec: true`، وإلّا بلا الحقل.
  bool exec = false;
  List<Map<String, dynamic>> requests = [];
  bool ticketsOn = true;
  bool? ticketsRouted = true;
  List<Map<String, dynamic>> tickets = [];

  /// قراءة قسميها تتعذّر (500).
  bool fail = false;

  /// حالة الجرس بساعة الخادم (مللي ثانية).
  int read = 0, cleared = 0;
  bool bellDown = false;
}

/// خادمٌ لأربع شركات (+ رابطٍ ثانٍ للمفتوحة): المفتوحة بلا مفتاح (ومفتاحها حين تُوجَّه قوائم المشتركين)، وكلّ شركةٍ بمفتاحها. يحفظ
/// كلّ طلبٍ بمفتاحه — فما يُقرأ بمفتاحٍ غير مفتاحه يُكشف.
class _Srv implements HttpClientAdapter {
  final open = _Co('supernet:12');
  final el = _Co('earthlink:77');
  final kit = _Co('nabd:5');
  final fx = _Co('fiberx:3');

  final asked = <String>[];
  final writes = <(String, String, String?, Object?)>[];

  /// نداءات الجرس: (الطريقة، المسار، المفتاح، adminId المُرسَل).
  final bell = <(String, String, String?, String?)>[];

  _Co? _of(String? key) => switch (key) {
        null || _kOpen || _kDup => open,
        _kEl => el,
        _kKit => kit,
        _kFx => fx,
        _ => null,
      };

  int get now => DateTime.now().millisecondsSinceEpoch;

  List<String> keyed(String pathPart) => [
        for (final a in asked)
          if (a.split(' ')[1].contains(pathPart)) a.split(' ').last,
      ];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    final path = o.uri.path;
    final m = o.method;
    asked.add('$m $path ${key ?? '-'}');
    if (m != 'GET') writes.add((m, path, key, o.data));
    final h = key == null ? const <String, List<String>>{} : {'x-company-key': [key]};
    final co = _of(key);
    if (co == null) return _json(409, {'success': false, 'code': 'COMPANY_ROUTE_NOT_ALLOWED', 'message': 'غير معروفة'}, headers: h);

    // ── طلبات التجديد ──
    if (path == '/api/v2/portal/renew-settings') {
      if (co.fail) return _json(500, {'success': false, 'message': 'تعذّر'}, headers: h);
      return _json(200, {
        'success': true, 'available': co.renewOn, 'can_use': co.renewOn, 'can_edit': true,
        'enabled': true, 'zaincash': '07801234567', 'master': null, 'note': null,
        if (co.exec) 'exec': true,
      }, headers: h);
    }
    if (path == _renew && m == 'GET') {
      if (co.fail) return _json(500, {'success': false, 'message': 'تعذّر'}, headers: h);
      final shown = [for (final r in co.requests) if (r['status'] == 'pending' || r['status'] == 'accepted') r];
      return _json(200, {
        'success': true,
        'items': shown,
        'counts': {
          'pending': shown.where((r) => r['status'] == 'pending').length,
          'accepted': shown.where((r) => r['status'] == 'accepted').length,
        },
        if (key != null && co.renewRouted != null) 'routed_writes': co.renewRouted,
      }, headers: h);
    }
    final one = RegExp(r'^/api/v2/portal/renew-requests/(\d+)/(image|accept|reject|done|precheck|execute)$').firstMatch(path);
    if (one != null) {
      final id = int.parse(one.group(1)!);
      final act = one.group(2)!;
      final i = co.requests.indexWhere((r) => r['id'] == id);
      // كلّ طلبٍ لشركته وحدها
      if (i < 0) return _json(404, {'success': false, 'code': 'REQUEST_NOT_FOUND', 'message': 'لم يُعثر على هذا الطلب'}, headers: h);
      if (act == 'image') {
        return ResponseBody.fromBytes(_png, 200, headers: {
          Headers.contentTypeHeader: ['image/png'],
          ...h,
        });
      }
      if (key != null && co.renewRouted != true) {
        return _json(409, {'success': false, 'code': 'RENEW_ROUTED_OFF', 'message': 'من صفحتها'}, headers: h);
      }
      // «تفعيل الآن»: الفحص ثمّ التنفيذ — لشركةٍ أعلن إعدادها وحدها
      if (act == 'precheck' || act == 'execute') {
        if (!co.exec) return _json(409, {'success': false, 'code': 'RX_ROUTED_OFF', 'message': 'من صفحتها'}, headers: h);
        const expectBody = {'method': 'credit', 'remaining': 1, 'price': 35000, 'force': false, 'pay_type': 'cash', 'via': 'zaincash', 'fee': 0};
        if (act == 'precheck') {
          return _json(200, {
            'success': true,
            'check': {
              'kind': 'renew', 'ok': true, 'force': false, 'blocked': null, 'method': 'credit',
              'months': 1, 'remaining': 1, 'done': 0, 'price': 35000, 'need': 30000, 'balance': 1750000,
              'cards': {'enabled': false, 'available': null},
              'pay': {'type': 'cash', 'via': 'zaincash', 'credit_fee': 0},
              'lines': [
                {'level': 'ok', 'text': 'الرصيد يكفي'},
              ],
              'expect': expectBody,
            },
            'request': co.requests[i],
          }, headers: h);
        }
        co.requests[i] = {...co.requests[i], 'status': 'done', 'done_source': 'executed', 'done_at': _iso(Duration.zero)};
        return _json(200, {
          'success': true,
          'message': 'فُعّل وأُبلغ المشترك',
          'result': {'status': 'applied', 'done': 1, 'months': 1, 'message': 'فُعّل وأُبلغ المشترك'},
          'request': co.requests[i],
        }, headers: h);
      }
      final to = switch (act) { 'accept' => 'accepted', 'reject' => 'rejected', _ => 'done' };
      co.requests[i] = {...co.requests[i], 'status': to, 'decided_by': 'owner'};
      return _json(200, {'success': true, 'request': co.requests[i]}, headers: h);
    }

    // ── التذاكر ──
    bool waiting(Map<String, dynamic> t) => t['status'] == 'open' || t['status'] == 'in_progress';
    Map<String, int> counts() => {
          'open': co.tickets.where(waiting).length,
          'answered': co.tickets.where((t) => t['status'] == 'answered').length,
          'closed': co.tickets.where((t) => t['status'] == 'closed' || t['status'] == 'cancelled').length,
          'unread': co.tickets.where((t) => t['unread'] == true).length,
          'total': co.tickets.length,
        };
    if (path == '$_tickets/summary') {
      if (co.fail) return _json(500, {'success': false, 'message': 'تعذّر'}, headers: h);
      return _json(200, {
        'success': true,
        'available': co.ticketsOn,
        'can_view': co.ticketsOn,
        'can_reply': true,
        'counts': counts(),
        if (key != null && co.ticketsRouted != null) 'routed_writes': co.ticketsRouted,
      }, headers: h);
    }
    if (path == _tickets) {
      if (co.fail) return _json(500, {'success': false, 'message': 'تعذّر'}, headers: h);
      final f = o.uri.queryParameters['filter'];
      final items = [
        for (final t in co.tickets)
          if (f == 'open' ? waiting(t) : f == 'closed' ? (t['status'] == 'closed' || t['status'] == 'cancelled') : true) t,
      ];
      return _json(200, {'success': true, 'filter': f, 'items': items, 'counts': counts(), 'has_more': false, 'next_offset': null}, headers: h);
    }
    final tk = RegExp(r'^/api/v2/portal/tickets/(\d+)$').firstMatch(path);
    if (tk != null) {
      final id = int.parse(tk.group(1)!);
      final i = co.tickets.indexWhere((t) => t['id'] == id);
      if (i < 0) return _json(404, {'success': false, 'code': 'TICKET_NOT_FOUND', 'message': 'لم يُعثر على هذه التذكرة'}, headers: h);
      co.tickets[i] = {...co.tickets[i], 'unread': false};
      return _json(200, {
        'success': true,
        'ticket': co.tickets[i],
        'messages': [
          {'id': 1, 'side': 'subscriber', 'author': null, 'kind': 'text', 'event': null, 'body': 'النت مقطوع من الصبح', 'created_at': _iso(const Duration(minutes: 29))},
        ],
      }, headers: h);
    }

    // ── حالة الجرس ──
    if (path == '/api/v2/bell' || path == '/api/v2/bell/read' || path == '/api/v2/bell/clear') {
      final sent = m == 'GET' ? o.uri.queryParameters['adminId'] : (o.data is Map ? (o.data as Map)['adminId']?.toString() : null);
      bell.add((m, path, key, sent));
      if (co.bellDown) return _json(500, {'success': false, 'message': 'تعذّر'}, headers: h);
      // هدفٌ ليس من هويّات الشركة الموجَّه لها ⇒ يرفضه الخادم الحقيقيّ
      if (sent != null && sent != co.adminId) {
        return _json(403, {'success': false, 'code': 'ADMIN_SCOPE_MISMATCH', 'message': 'حساب آخر'}, headers: h);
      }
      if (m == 'POST') {
        co.read = now;
        if (path.endsWith('/clear')) co.cleared = now;
      }
      return _json(200, {'success': true, 'read_at': co.read, 'cleared_at': co.cleared, 'now': now}, headers: h);
    }
    return _json(200, {'success': true, 'data': <Object>[], 'items': <Object>[]}, headers: h);
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _companies({bool dup = false}) => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0},
        {'key': _kEl, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'u1', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'currency': 'IQD', 'color_index': 3},
        {'key': _kKit, 'code': 'nabd', 'provider': 'kit', 'username': 'u2', 'name': 'شركة نبض', 'status': 'ok', 'admin_id': 'nabd:5', 'ns': 'k', 'currency': 'IQD', 'color_index': 2},
        {'key': _kFx, 'code': 'fiberx', 'provider': 'fiberx', 'username': 'u3', 'name': 'فايبر اكس', 'status': 'ok', 'admin_id': 'fiberx:3', 'ns': 'f', 'currency': 'IQD', 'color_index': 4},
        // رابطٌ ثانٍ للصفحة المفتوحة نفسها بمعرّفٍ آخر (رابطان لصفحةٍ واحدة) — خادمه يردّ طلباتها هي
        if (dup) {'key': _kDup, 'code': 'supernet-b', 'username': 'u0b', 'name': 'سوبرنت (رابط ثانٍ)', 'status': 'ok', 'admin_id': 'supernet-b:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 1},
      ],
    };

AppNotification _push(String id, String type, int target, {required String company}) => AppNotification.fromFcmPayload(
      messageId: id,
      title: type == 'renew_request' ? 'طلب تجديد اشتراك' : 'تذكرة جديدة من مشترك',
      body: 'مشترك: تفاصيل',
      data: {'type': type, type == 'renew_request' ? 'request_id' : 'ticket_id': '$target', 'company_admin_id': company},
    );

AppNotification _note(String id, DateTime at, {String? company}) => AppNotification(
      id: id,
      kind: NotificationKind.other,
      title: 'إشعار $id',
      body: 'نصّ',
      receivedAt: at,
      data: {if (company != null) 'company_admin_id': company},
    );

void main() {
  setUpAll(visualSetUpAll);
  late _Srv srv;
  final origToken = AccountApi.tokenSource;
  final origPoll = TicketThreadScreen.pollEvery;

  Future<void> up(WidgetTester t, {bool merged = true, bool dup = false}) async {
    await visualSetUp(s1bSasOwner);
    srv = _Srv();
    // المفتوحة: طلبٌ بانتظارها وتذكرةٌ مقروءة
    srv.open.requests = [_req(5, 'pending', name: 'مشترك سوبرنت', code: 'supernet')];
    srv.open.tickets = [_ticket(15, 'open', name: 'تذكرة سوبرنت', minutesAgo: 30)];
    // ايرث لنك: طلبٌ بانتظاره وآخر مقبول، وتذكرةٌ غير مقروءة
    srv.el.requests = [_req(41, 'pending', name: 'مشترك ايرث'), _req(40, 'accepted', name: 'مقبول ايرث')];
    srv.el.tickets = [_ticket(9, 'open', name: 'تذكرة ايرث', unread: true, minutesAgo: 5)];
    // الشركة المُضافة: طلبٌ بانتظارها، بلا تذاكر
    srv.kit.requests = [_req(60, 'pending', name: 'مشترك نبض', code: 'nabd')];
    // فايبر اكس: طلبٌ مقبول، وتذكرةٌ قيد المعالجة — تُقرأ ولا تُكتب
    srv.fx.requests = [_req(70, 'accepted', name: 'مشترك فايبر', code: 'fiberx')];
    srv.fx.tickets = [_ticket(12, 'in_progress', name: 'تذكرة فايبر', minutesAgo: 10)];
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    TicketThreadScreen.pollEvery = null;
    BellApi.debugTransport = null;
    BellSync.reset();
    BellSync.debugAdminId = null;
    AlertsService.reset();
    RenewRequestsApi.clearImages();
    RenewRequestsState.reset();
    RenewRequestsState.debugResetInbox();
    TicketsState.reset();
    TicketsState.debugResetInbox();
    MergedMode.reset();
    MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies(dup: dup));
    await t.runAsync(() => InboxService.clear());
    if (merged) expect(await t.runAsync(() => MergedMode.enter()), isTrue);
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    await t.runAsync(() => InboxService.clear());
    AccountApi.tokenSource = origToken;
    TicketThreadScreen.pollEvery = origPoll;
    BellSync.reset();
    AlertsService.reset();
    RenewRequestsApi.clearImages();
    RenewRequestsState.reset();
    TicketsState.reset();
    MergedMode.reset();
    await visualTearDown();
  }

  Future<void> settleReal(WidgetTester t, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpHome(WidgetTester t, WidgetBuilder home, {double w = 390, double s = 1.0, double h = 1700}) async {
    await pumpVisual(
      t,
      VisualDevice('', Size(w, h), 1),
      home: home,
      wrap: (child) => Builder(
        builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(s)), child: child),
      ),
    );
    await settleReal(t);
  }

  Widget sections(BuildContext _) => Scaffold(
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(16), children: const [RenewInboxSection(), TicketInboxSection()]),
        ),
      );

  void noClipIn(Finder scope, String where) {
    for (final e in find.descendant(of: scope, matching: find.byType(RichText)).evaluate()) {
      final ro = e.renderObject;
      if (ro is RenderParagraph && ro.didExceedMaxLines) fail('«${ro.text.toPlainText()}» مقصوص $where');
    }
  }

  String? tagOf(WidgetTester t, String key) {
    final f = find.byKey(ValueKey(key));
    if (f.evaluate().isEmpty) return null;
    final texts = find.descendant(of: f, matching: find.byType(Text));
    return texts.evaluate().isEmpty ? '' : t.widget<Text>(texts.first).data;
  }

  group('الخدمة', () {
    testWidgets('١ تقرأ كلّ شركةٍ غير المفتوحة بمفتاحها — لا المفتوحة — والأعداد مجموعها؛ وخارج الوضع لا طلب ولا رقم', (t) async {
      await up(t);
      await t.runAsync(() => MergedBell.ensureFresh(force: true));
      for (final p in ['/renew-settings', _renew, '$_tickets/summary']) {
        expect(srv.keyed(p).toSet(), {_kEl, _kKit, _kFx}, reason: '$p بمفتاح كلّ شركةٍ غير المفتوحة: ${srv.asked}');
      }
      expect(MergedBell.renew.map((p) => p.company.key), [_kEl, _kKit, _kFx], reason: 'بترتيب الشركات في الحساب');
      expect(MergedBell.renewPending, 2, reason: 'ايرث لنك ١ + نبض ١ (المقبول لا ينتظر)');
      expect(MergedBell.tickets.map((p) => p.company.key), [_kEl, _kKit, _kFx]);
      expect(MergedBell.ticketsBadge, 2, reason: 'ايرث لنك ١ + فايبر اكس ١');
      expect(MergedBell.failedNames, isEmpty);
      // بلا تذاكر تنتظر ⇒ لا قائمة تُسأل لها
      expect(srv.asked.where((a) => a == 'GET $_tickets $_kKit'), isEmpty, reason: 'نبض بلا تذاكر: الملخّص يكفي');

      // بمهلتها: سؤالٌ ثانٍ بلا إجبار لا يطلب شيئاً
      final n = srv.asked.length;
      await t.runAsync(() => MergedBell.ensureFresh());
      expect(srv.asked.length, n, reason: 'داخل المهلة');

      // خارج الوضع: لا رقم، ولا طلب
      await t.runAsync(() => MergedMode.exit());
      expect(MergedBell.renew, isEmpty);
      expect(MergedBell.tickets, isEmpty);
      expect((MergedBell.renewPending, MergedBell.ticketsBadge, MergedBell.inboxDuplicates), (0, 0, 0));
      await t.runAsync(() => MergedBell.ensureFresh(force: true));
      expect(srv.asked.length, n, reason: 'خارج الوضع لا يُسأل أحد: ${srv.asked.skip(n)}');
      await down(t);
    });

    testWidgets('٢ القسم ليس له في شركة ⇒ تخرج؛ وتعذّرت قراءتها ⇒ تُسمّى ويبقى ما عُرف عنها', (t) async {
      await up(t);
      srv.kit.renewOn = false;
      srv.fx.ticketsOn = false;
      await t.runAsync(() => MergedBell.ensureFresh(force: true));
      expect(MergedBell.renew.map((p) => p.company.key), [_kEl, _kFx], reason: 'نبض بلا «طلبات التفعيل»');
      expect(MergedBell.tickets.map((p) => p.company.key), [_kEl, _kKit], reason: 'فايبر اكس بلا التذاكر');
      expect(srv.asked.where((a) => a == 'GET $_renew $_kKit'), isEmpty, reason: 'لا قائمة لقسمٍ ليس له');
      expect(MergedBell.failedNames, isEmpty);

      // ايرث لنك تتعذّر الآن: ما عُرف عنها باقٍ، واسمها يُقال
      srv.el.fail = true;
      await t.runAsync(() => MergedBell.ensureFresh(force: true));
      expect(MergedBell.failedNames, ['ايرث لنك']);
      expect(MergedBell.renew.firstWhere((p) => p.company.key == _kEl).items.map((r) => r.id), [41, 40], reason: 'لا صفر مزعوم');
      expect(MergedBell.renewPending, 1);
      expect(MergedBell.tickets.any((p) => p.company.key == _kEl), isTrue);

      // عادت
      srv.el.fail = false;
      srv.el.requests = [_req(42, 'pending', name: 'جديد ايرث'), ...srv.el.requests];
      await t.runAsync(() => MergedBell.ensureFresh(force: true));
      expect(MergedBell.failedNames, isEmpty);
      expect(MergedBell.renewPending, 2);
      await down(t);
    });

    testWidgets('٣ شركةٌ تعذّرت من أوّل قراءة: لا رقم لها واسمها يُقال (لا صفر صامت)', (t) async {
      await up(t);
      srv.el.fail = true;
      await t.runAsync(() => MergedBell.ensureFresh(force: true));
      expect(MergedBell.failedNames, ['ايرث لنك']);
      expect(MergedBell.renew.map((p) => p.company.key), [_kKit, _kFx]);
      expect(MergedBell.renewPending, 1);
      await down(t);
    });

    testWidgets('٤ صفحةٌ واحدة برابطين: لا تُعرض ولا تُعدّ مرّتين', (t) async {
      await up(t, dup: true);
      // حال المفتوحة معروف (طلبها #5 وتذكرتها #15)
      await t.runAsync(() => RenewRequestsState.ensureFresh(force: true));
      await t.runAsync(() => TicketsState.ensureFresh(force: true));
      expect(RenewRequestsState.pending, 1);
      await t.runAsync(() => MergedBell.ensureFresh(force: true));
      expect(srv.keyed(_renew).contains(_kDup), isTrue, reason: 'الرابط الثاني سُئل (معرّفه غير معرّف المفتوحة)');
      expect(MergedBell.renew.map((p) => p.company.key), [_kEl, _kKit, _kFx], reason: 'طلبه #5 ظهر للمفتوحة ⇒ الصفحة نفسها');
      expect(MergedBell.renewPending, 2, reason: 'لا يُعدّ طلب المفتوحة ثانيةً');
      expect(MergedBell.tickets.map((p) => p.company.key), [_kEl, _kKit, _kFx]);
      expect(MergedBell.ticketsBadge, 2);
      await down(t);
    });

    testWidgets('٥ إشعار الطلب/التذكرة غير المقروء لشركته لا يُعدّ معه ثانيةً؛ ولشركةٍ لا يعدّها الجرس يُعدّ كأيّ إشعار', (t) async {
      await up(t);
      await t.runAsync(() => MergedBell.ensureFresh(force: true));
      expect(MergedBell.inboxDuplicates, 0);
      await t.runAsync(() => InboxService.add(_push('r41', 'renew_request', 41, company: 'earthlink:77')));
      expect(MergedBell.inboxDuplicates, 1, reason: 'طلب ايرث لنك بانتظاره معدودٌ أصلاً');
      await t.runAsync(() => InboxService.add(_push('t9', 'portal_ticket', 9, company: 'earthlink:77')));
      expect(MergedBell.inboxDuplicates, 2, reason: 'تذكرته كذلك');
      // طلبٌ جديد لم تُقرأ قائمة شركته بعد: يُعدّ إشعاره حتى تُقرأ
      await t.runAsync(() => InboxService.add(_push('r99', 'renew_request', 99, company: 'earthlink:77')));
      expect(MergedBell.inboxDuplicates, 2, reason: 'وصل بعد آخر قراءةٍ وليس في القائمة');
      // شركةٌ ليست بين شركات الوضع، وإشعارٌ بلا وسم (للمفتوحة): لا يُطرحان هنا
      await t.runAsync(() => InboxService.add(_push('r500', 'renew_request', 500, company: 'jt:999')));
      await t.runAsync(() => InboxService.add(AppNotification.fromFcmPayload(
          messageId: 'r5', title: 'طلب', body: 'x', data: const {'type': 'renew_request', 'request_id': '5'})));
      expect(MergedBell.inboxDuplicates, 2);
      // المقروء لا يُطرح
      await t.runAsync(() => InboxService.markRead('r41'));
      expect(MergedBell.inboxDuplicates, 1);
      await down(t);
    });

    testWidgets('٦ إشعارٌ جديد لشركةٍ غير المفتوحة يقرأ جرسها فوراً؛ وإشعار المفتوحة (بلا وسم) لا يحرّكه', (t) async {
      await up(t);
      await t.runAsync(() => MergedBell.ensureFresh(force: true));
      final n = srv.asked.length;
      await t.runAsync(() => InboxService.add(AppNotification.fromFcmPayload(
          messageId: 'r5', title: 'طلب', body: 'x', data: const {'type': 'renew_request', 'request_id': '5'})));
      await t.runAsync(() async {
        MergedBell.onInboxChanged();
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      expect(srv.asked.length, n, reason: 'إشعار المفتوحة لحالها هي');
      srv.el.requests = [_req(43, 'pending', name: 'أحدث ايرث'), ...srv.el.requests];
      await t.runAsync(() => InboxService.add(_push('r43', 'renew_request', 43, company: 'earthlink:77')));
      await t.runAsync(() async {
        MergedBell.onInboxChanged();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      expect(srv.asked.length, greaterThan(n), reason: 'قُرئت من جديد');
      expect(MergedBell.renewPending, 3);
      expect(MergedBell.inboxDuplicates, 1, reason: 'وصار إشعاره معدوداً مع طلبه');
      await down(t);
    });
  });

  group('متى يُقرأ', () {
    testWidgets('٢٢ فتح الوضع يقرأ الشركات الأخرى والجرس معروض وحده — بلا جرسٍ على الشاشة لا طلب في الخلفيّة', (t) async {
      await up(t, merged: false);
      await pumpHome(t, sections);
      expect(srv.asked.where((a) => !a.endsWith(' -')), isEmpty, reason: 'خارج الوضع: ${srv.asked}');
      expect(find.byKey(const ValueKey('renew-tile-41')), findsNothing);

      // الجرس معروضٌ والوضع يُفتح: طلبات بقيّة الشركات تُقرأ فوراً وتظهر
      expect(await t.runAsync(() => MergedMode.enter()), isTrue);
      await settleReal(t);
      expect(srv.keyed('/renew-settings').toSet(), {'-', _kEl, _kKit, _kFx}, reason: '${srv.asked}');
      expect(find.byKey(const ValueKey('renew-tile-41')), findsOneWidget);

      // لا جرس على الشاشة: فتح الوضع ثانيةً لا يقرأ أحداً (شاشةٌ أخرى لا يصلها طلبٌ لم تطلبه)
      await t.pumpWidget(const SizedBox());
      await t.runAsync(() => MergedMode.exit());
      await t.pump(const Duration(milliseconds: 200));
      srv.asked.clear();
      expect(await t.runAsync(() => MergedMode.enter()), isTrue);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      await t.pump(const Duration(milliseconds: 100));
      expect(srv.asked.where((a) => !a.endsWith(' -')), isEmpty, reason: 'لا مستمع ⇒ لا طلب: ${srv.asked}');
      // وأوّل جرسٍ يُعرض يقرأ
      await pumpHome(t, sections);
      expect(srv.keyed('/renew-settings').toSet().containsAll({_kEl, _kKit, _kFx}), isTrue, reason: '${srv.asked}');
      expect(find.byKey(const ValueKey('renew-tile-41')), findsOneWidget);
      await down(t);
    });
  });

  group('الموظّف والمفتوحة المجهولة', () {
    testWidgets('١٩ موظّفٌ بـ«كل الصفحات»: قسمٌ لا يملكه بصفحةٍ لا يُسأل لها؛ وصفحةٌ ليست صفحته الحاليّة للعرض ولا تُرسل لها الضغطة', (t) async {
      await up(t, merged: false);
      final origEmp = MergedMode.fetchEmployeeRaw;
      addTearDown(() {
        MergedMode.fetchEmployeeRaw = origEmp;
        PermissionsService.debugReset();
      });
      PermissionsService.debugSet(isEmployee: true, permissions: {'renew_requests.use': true, 'tickets.view': true, 'subscribers.view': true});
      MergedMode.reset();
      MergedMode.fetchEmployeeRaw = () async => {
            'success': true,
            'routing': true,
            'writes': true,
            'companies': [
              {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0,
                'employee_id': 11, 'current': true, 'primary': true, 'writes': true, 'permissions': {'renew_requests.use': true, 'tickets.view': true}},
              {'key': _kEl, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'u1', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'currency': 'IQD',
                'color_index': 3, 'employee_id': 13, 'current': false, 'primary': false, 'writes': false, 'permissions': {'renew_requests.use': true, 'tickets.view': false}},
              {'key': _kKit, 'code': 'nabd', 'provider': 'kit', 'username': 'u2', 'name': 'شركة نبض', 'status': 'ok', 'admin_id': 'nabd:5', 'ns': 'k', 'currency': 'IQD',
                'color_index': 2, 'employee_id': 14, 'current': false, 'primary': false, 'writes': false, 'permissions': {'renew_requests.use': false, 'tickets.view': true}},
            ],
          };
      expect(await t.runAsync(() => MergedMode.enter()), isTrue);
      expect(MergedMode.employeeSession, isTrue);
      await t.runAsync(() => MergedBell.ensureFresh(force: true));
      expect(srv.keyed('/renew-settings').toSet(), {_kEl}, reason: 'نبض: لا «طلبات التفعيل» له فيها ⇒ لا تُسأل: ${srv.asked}');
      expect(srv.keyed('$_tickets/summary').toSet(), {_kKit}, reason: 'ايرث لنك: لا «التذاكر» له فيها ⇒ لا تُسأل');
      expect(MergedBell.renew.single.company.key, _kEl);
      expect(MergedBell.renew.single.canAct, isTrue, reason: 'الخادم يعلن قبول قراراتها');
      expect(MergedBell.renew.single.viewOnly, isTrue, reason: 'وهي ليست صفحته الحاليّة ⇒ للعرض');
      expect(MergedBell.tickets.single.company.key, _kKit);
      expect(MergedBell.tickets.single.viewOnly, isTrue);

      // الضغطة: للمفتوحة وحدها — صفحاته الأخرى تُقرأ حالتها ولا يُكتب لها (الخادم يرفض)
      expect(await t.runAsync(() => BellSync.markAllRead()), isTrue);
      await t.runAsync(() => BellSync.debugOthers!);
      expect([for (final c in srv.bell) if (c.$1 == 'POST') c.$3], [null], reason: '${srv.bell}');
      expect(BellSync.pendingOthers, isEmpty, reason: 'لا ضغطة تُعلَّق لصفحةٍ كتابتها مرفوضة');
      expect({for (final c in srv.bell) if (c.$1 == 'GET') c.$3}, {_kEl, _kKit}, reason: 'حالتها تُقرأ');
      await down(t);
    });

    testWidgets('٢١ ضغطةٌ معلّقة لصفحةٍ صارت كتابتها مرفوضة: لا تُرسل — تُقرأ حالتها وحدها', (t) async {
      await up(t, merged: false);
      final origEmp = MergedMode.fetchEmployeeRaw;
      addTearDown(() {
        MergedMode.fetchEmployeeRaw = origEmp;
        PermissionsService.debugReset();
      });
      PermissionsService.debugSet(isEmployee: true, permissions: {'renew_requests.use': true, 'tickets.view': true, 'subscribers.view': true});
      MergedMode.reset();
      var elWrites = true;
      MergedMode.fetchEmployeeRaw = () async => {
            'success': true,
            'routing': true,
            'writes': true,
            'companies': [
              {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0,
                'employee_id': 11, 'current': true, 'primary': true, 'writes': true},
              {'key': _kEl, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'u1', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'currency': 'IQD',
                'color_index': 3, 'employee_id': 13, 'current': false, 'primary': false, 'writes': elWrites},
            ],
          };
      expect(await t.runAsync(() => MergedMode.enter()), isTrue);
      expect(MergedMode.writeLockFor(_kEl), isNull, reason: 'الخادم يقبل كتابتها الآن');
      // الضغطة لم تصل ايرث لنك (جرسها متعذّر) ⇒ معلّقة
      srv.el.bellDown = true;
      await t.runAsync(() => BellSync.markAllRead());
      await t.runAsync(() => BellSync.debugOthers!);
      expect(BellSync.pendingOthers, {'earthlink:77': 'read'});
      // الخادم أوقف كتابتها من «كل الصفحات»، وعاد جرسها: المعلّقة لا تُرسل — حالتها تُقرأ وحدها
      elWrites = false;
      await t.runAsync(() => MergedMode.load(fresh: true));
      expect(MergedMode.writeLockFor(_kEl), isNotNull);
      srv.el.bellDown = false;
      srv.bell.clear();
      await t.runAsync(() => BellSync.sync(force: true));
      expect([for (final c in srv.bell) if (c.$3 == _kEl) c.$1], ['GET'], reason: 'تُقرأ ولا يُكتب لها: ${srv.bell}');
      expect(srv.el.read, 0, reason: 'لم تُكتب قراءةٌ على خادمها');
      await down(t);
    });

    testWidgets('٢٠ المفتوحة غير معروفة: لا يُسأل أحد — وإلّا عُدّت طلباتها مرّتين', (t) async {
      await up(t);
      FlutterSecureStorage.setMockInitialValues({'auth.token': 'visual-token'});
      expect(await MergedMode.openAdminId() ?? '', isEmpty);
      await t.runAsync(() => MergedBell.ensureFresh(force: true));
      expect(srv.asked.where((a) => !a.endsWith(' -')), isEmpty, reason: '${srv.asked}');
      expect(MergedBell.renew, isEmpty);
      await t.runAsync(() => BellSync.sync(force: true));
      expect(srv.bell.where((c) => c.$3 != null), isEmpty, reason: 'ولا حالة جرسٍ بمفتاح: ${srv.bell}');
      await down(t);
    });
  });

  group('القسمان في الجرس', () {
    for (final (w, s) in [(320.0, 1.2), (390.0, 1.0)]) {
      testWidgets('٧ @$w ×$s طلبات وتذاكر كلّ الشركات بشارة شركتها، «بانتظارك» وغير المقروءة أوّلاً، والعدد مجموعها', (t) async {
        await up(t);
        await pumpHome(t, sections, w: w, s: s);
        expect(t.takeException(), isNull);

        // ── طلبات التجديد: المفتوحة #5 + ايرث لنك #41 و#40 + نبض #60 + فايبر اكس #70 ──
        final box = find.byKey(const ValueKey('renew-inbox'));
        expect(box, findsOneWidget);
        expect(t.widget<Text>(find.descendant(of: find.byKey(const ValueKey('renew-inbox-count')), matching: find.byType(Text))).data, '3',
            reason: 'المفتوحة ١ + ايرث لنك ١ + نبض ١');
        final order = [60, 41, 5, 70, 40];
        final ys = [for (final id in order) t.getTopLeft(find.byKey(ValueKey('renew-tile-$id'))).dy];
        for (var i = 1; i < ys.length; i++) {
          expect(ys[i], greaterThan(ys[i - 1]), reason: '«بانتظارك» أوّلاً ثمّ الأحدث: $order ⇒ $ys');
        }
        expect(tagOf(t, 'renew-tile-co-41'), 'ايرث لنك');
        expect(tagOf(t, 'renew-tile-co-40'), 'ايرث لنك');
        expect(tagOf(t, 'renew-tile-co-60'), 'شركة نبض');
        expect(tagOf(t, 'renew-tile-co-70'), 'فايبر اكس');
        expect(tagOf(t, 'renew-tile-co-5'), 'سوبرنت', reason: 'صفّ المفتوحة بشارتها كذلك');
        expect(t.widget<RowCompanyTag>(find.byKey(const ValueKey('renew-tile-co-41'))).companyKey, _kEl);
        expect(t.widget<RowCompanyTag>(find.byKey(const ValueKey('renew-tile-co-5'))).companyKey, isNull);
        noClipIn(box, 'طلبات التجديد @$w ×$s');

        // ── التذاكر: ايرث لنك #9 (غير مقروءة) ثمّ فايبر اكس #12 ثمّ المفتوحة #15 ──
        final tb = find.byKey(const ValueKey('tickets-inbox'));
        expect(tb, findsOneWidget);
        expect(t.widget<Text>(find.descendant(of: find.byKey(const ValueKey('tickets-inbox-count')), matching: find.byType(Text))).data, '3');
        final ty = [for (final id in [9, 12, 15]) t.getTopLeft(find.byKey(ValueKey('ticket-tile-$id'))).dy];
        expect(ty[0] < ty[1] && ty[1] < ty[2], isTrue, reason: 'غير المقروءة أوّلاً ثمّ الأحدث نشاطاً: $ty');
        expect(tagOf(t, 'ticket-tile-co-9'), 'ايرث لنك');
        expect(tagOf(t, 'ticket-tile-co-12'), 'فايبر اكس');
        expect(tagOf(t, 'ticket-tile-co-15'), 'سوبرنت');
        expect(find.byKey(const ValueKey('tickets-inbox-more')), findsNothing);
        noClipIn(tb, 'التذاكر @$w ×$s');

        // المفتوحة بلا مفتاح، وكلّ شركةٍ بمفتاحها — ولا شيء بمفتاح المفتوحة
        expect(srv.keyed(_renew).toSet(), {'-', _kEl, _kKit, _kFx}, reason: '${srv.asked}');
        expect(srv.keyed('$_tickets/summary').toSet(), {'-', _kEl, _kKit, _kFx});
        await down(t);
      });
    }

    testWidgets('٨ خارج الوضع، أو لا شركة أخرى تملك القسم: كما كان — صفوف المفتوحة بلا شارة، ولا طلب موجَّه', (t) async {
      await up(t, merged: false);
      await t.runAsync(() => MergedMode.load(fresh: true));
      expect(MergedMode.usable.length, 4, reason: 'شركات الحساب معروفة والوضع مطفأ');
      await pumpHome(t, sections);
      expect(find.byKey(const ValueKey('renew-tile-5')), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-tile-41')), findsNothing);
      expect(find.byType(RowCompanyTag), findsNothing);
      expect(find.byType(CompanyTag), findsNothing);
      expect(find.byKey(const ValueKey('ticket-tile-15')), findsOneWidget);
      expect(find.byKey(const ValueKey('ticket-tile-9')), findsNothing);
      expect(srv.asked.where((a) => !a.endsWith(' -')), isEmpty, reason: 'لا طلب بمفتاح: ${srv.asked}');
      await t.pumpWidget(const SizedBox());

      // في الوضع ولا شركة أخرى تملك أيّ قسم ⇒ صفوف المفتوحة بلا شارة
      await t.runAsync(() => MergedMode.enter());
      for (final c in [srv.el, srv.kit, srv.fx]) {
        c.renewOn = false;
        c.ticketsOn = false;
      }
      await pumpHome(t, sections);
      expect(find.byKey(const ValueKey('renew-tile-5')), findsOneWidget);
      expect(find.byType(RowCompanyTag), findsNothing);
      expect(t.widget<Text>(find.descendant(of: find.byKey(const ValueKey('renew-inbox-count')), matching: find.byType(Text))).data, '1');
      await down(t);
    });

    testWidgets('٩ نقر طلب شركةٍ أخرى: صورته وقراره بمفتاحها وحدها واسمها فوق الأزرار، ثمّ يُقرأ جرسها فينقص العدد', (t) async {
      await up(t);
      await pumpHome(t, sections);
      await t.tap(find.byKey(const ValueKey('renew-tile-41')));
      await settleReal(t);
      expect(srv.keyed('$_renew/41/image'), [_kEl], reason: 'الصورة بمفتاح شركة الطلب: ${srv.asked}');
      final tag = find.byKey(const ValueKey('renew-company'));
      expect(tag, findsOneWidget);
      expect(t.widget<RowCompanyTag>(tag).companyKey, _kEl);
      expect(find.textContaining('للعرض هنا — القبول والرفض'), findsNothing);
      await t.ensureVisible(find.byKey(const ValueKey('renew-accept')));
      await t.tap(find.byKey(const ValueKey('renew-accept')));
      await settleReal(t);
      expect(srv.writes.length, 1, reason: '${srv.writes}');
      expect((srv.writes.single.$2, srv.writes.single.$3), ('$_renew/41/accept', _kEl));
      expect(srv.el.requests.first['status'], 'accepted');
      expect(srv.open.requests.single['status'], 'pending', reason: 'لا شيء للمفتوحة');
      expect(MergedBell.renewPending, 1, reason: 'قُرئ جرس الشركات بعد القرار: نبض وحدها تنتظر');
      expect(srv.keyed('/precheck'), isEmpty, reason: 'خادمها لم يعلن «تفعيل الآن» ⇒ لا فحص ولا زرّه: ${srv.asked}');
      await down(t);
    });

    testWidgets('٩ب خادم شركتها يعلن «تفعيل الآن» (٢٦ ديسمبر): الفحص والتنفيذ من الجرس بمفتاحها، والتأكيد يسمّيها، ثمّ ينقص العدد', (t) async {
      await up(t);
      srv.el.exec = true;
      await pumpHome(t, sections);
      expect(MergedBell.renew.firstWhere((p) => p.company.key == _kEl).exec, isTrue, reason: 'إعلانها قُرئ بمفتاحها');
      expect(MergedBell.renew.firstWhere((p) => p.company.key == _kKit).exec, isFalse, reason: 'ما لم تعلنه شركةٌ لا يُنسب لها');
      final before = MergedBell.renewPending;
      await t.tap(find.byKey(const ValueKey('renew-tile-41')));
      await settleReal(t, 10);
      expect(srv.keyed('$_renew/41/precheck'), [_kEl], reason: 'الفحص بمفتاح شركة الطلب: ${srv.asked}');
      expect(find.byKey(const ValueKey('renew-accept')), findsNothing, reason: '«تفعيل الآن» مكان «قبول»');
      await t.ensureVisible(find.byKey(const ValueKey('renew-exec')));
      await t.tap(find.byKey(const ValueKey('renew-exec')));
      await settleReal(t, 4);
      final confirm = find.byKey(const ValueKey('renew-exec-confirm'));
      expect(find.descendant(of: confirm, matching: find.text('ايرث لنك')), findsOneWidget, reason: 'تأكيد المال يسمّي شركة الطلب');
      expect(srv.writes, isEmpty, reason: 'لا شيء قبل «نعم»');
      await t.tap(find.byKey(const ValueKey('renew-exec-yes')));
      await settleReal(t, 12);
      expect(srv.writes.length, 1, reason: '${srv.writes}');
      expect((srv.writes.single.$2, srv.writes.single.$3), ('$_renew/41/execute', _kEl));
      expect(find.byKey(const ValueKey('renew-exec-done')), findsOneWidget);
      expect(srv.el.requests.first['status'], 'done');
      expect(srv.open.requests.single['status'], 'pending', reason: 'لا شيء للمفتوحة');
      expect(MergedBell.renewPending, before - 1, reason: 'قُرئ جرس الشركات بعد التنفيذ');
      await settleReal(t, 10);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('٩ج أعلنت التنفيذ وقراراتها للعرض (renew_routed مطفأ، أو فايبر اكس): لا «تفعيل الآن» ولا فحص — للعرض بسببها', (t) async {
      await up(t);
      srv.el.exec = true;
      srv.el.renewRouted = false;
      srv.fx.exec = true;
      await pumpHome(t, sections);
      for (final id in [41, 70]) {
        await t.ensureVisible(find.byKey(ValueKey('renew-tile-$id')));
        await t.tap(find.byKey(ValueKey('renew-tile-$id')));
        await settleReal(t, 8);
        expect(find.byKey(const ValueKey('renew-exec')), findsNothing, reason: '$id');
        expect(find.byKey(const ValueKey('renew-accept')), findsNothing, reason: '$id');
        Navigator.of(t.element(find.textContaining('للعرض هنا — القبول والرفض'))).pop();
        await settleReal(t, 4);
      }
      expect(srv.keyed('/precheck'), isEmpty, reason: 'لا فحص لنافذةٍ للعرض: ${srv.asked}');
      expect(srv.writes, isEmpty, reason: '${srv.writes}');
      await down(t);
    });

    testWidgets('١٠ الخادم لا يقبل قراراتها (أو خادمٌ أقدم)، وفايبر اكس دائماً: للعرض بسببها — لا زرّ ولا كتابة', (t) async {
      await up(t);
      srv.el.renewRouted = false;
      srv.kit.renewRouted = null;
      await pumpHome(t, sections);
      for (final (id, name) in [(41, 'ايرث لنك'), (60, 'شركة نبض'), (70, 'فايبر اكس')]) {
        await t.ensureVisible(find.byKey(ValueKey('renew-tile-$id')));
        await t.tap(find.byKey(ValueKey('renew-tile-$id')));
        await settleReal(t);
        expect(find.textContaining('«$name» للعرض هنا — القبول والرفض'), findsOneWidget, reason: '$id');
        expect(find.byKey(const ValueKey('renew-accept')), findsNothing, reason: '$id');
        expect(find.byKey(const ValueKey('renew-reject')), findsNothing, reason: '$id');
        expect(find.byKey(const ValueKey('renew-done')), findsNothing, reason: '$id');
        Navigator.of(t.element(find.textContaining('«$name» للعرض هنا'))).pop();
        await settleReal(t, 4);
      }
      expect(srv.writes, isEmpty, reason: '${srv.writes}');
      await down(t);
    });

    testWidgets('١١ نقر تذكرة شركةٍ أخرى: محادثتها بمفتاحها واسمها ظاهر؛ وللعرض حين لا يقبل خادمها الردّ', (t) async {
      await up(t);
      // نبض: تذكرةٌ تنتظر وخادمها لم يعلن قبول الردّ الموجَّه (خادمٌ أقدم بلا الحقل)
      srv.kit.tickets = [_ticket(21, 'open', name: 'تذكرة نبض', minutesAgo: 8)];
      srv.kit.ticketsRouted = null;
      await pumpHome(t, sections);
      await t.tap(find.byKey(const ValueKey('ticket-tile-9')));
      await settleReal(t);
      expect(srv.keyed('$_tickets/9'), [_kEl], reason: 'المحادثة بمفتاح شركتها: ${srv.asked}');
      expect(find.descendant(of: find.byKey(const ValueKey('ticket-company')), matching: find.text('ايرث لنك')), findsOneWidget);
      expect(find.byKey(const ValueKey('ticket-composer')), findsOneWidget, reason: 'الخادم يقبل الردّ الموجَّه');
      final n = srv.asked.length;
      Navigator.of(t.element(find.byKey(const ValueKey('ticket-company')))).pop();
      await settleReal(t);
      expect(srv.asked.skip(n).any((a) => a == 'GET $_tickets/summary $_kEl'), isTrue, reason: 'جرس الشركات يُقرأ بعد الرجوع');
      expect(MergedBell.ticketsBadge, 3, reason: 'قُرئت ولا تزال «بانتظارك»: ايرث لنك ١ + نبض ١ + فايبر اكس ١');

      // نبض: لا ردّ والخادم لم يعلن قبوله — للعرض بسببها (ولا قفل صفحةٍ عليها)
      expect(MergedMode.writeLockFor(_kKit), isNull);
      await t.tap(find.byKey(const ValueKey('ticket-tile-21')));
      await settleReal(t);
      expect(srv.keyed('$_tickets/21'), [_kKit]);
      expect(find.byKey(const ValueKey('ticket-composer')), findsNothing, reason: 'الخادم لم يعلن قبول الردّ الموجَّه');
      expect(find.byKey(const ValueKey('ticket-footer-note')), findsOneWidget);
      Navigator.of(t.element(find.byKey(const ValueKey('ticket-company')))).pop();
      await settleReal(t);

      // فايبر اكس: للعرض دائماً
      await t.tap(find.byKey(const ValueKey('ticket-tile-12')));
      await settleReal(t);
      expect(srv.keyed('$_tickets/12'), [_kFx]);
      expect(find.byKey(const ValueKey('ticket-composer')), findsNothing);
      expect(find.byKey(const ValueKey('ticket-footer-note')), findsOneWidget);
      Navigator.of(t.element(find.byKey(const ValueKey('ticket-company')))).pop();
      await settleReal(t);
      expect(srv.writes, isEmpty);
      await down(t);
    });

    testWidgets('١٢ أكثر من الحدّ: أحدث خمس تذاكر من المجموع و«و N غيرها…»', (t) async {
      await up(t);
      srv.el.tickets = [for (var i = 0; i < 4; i++) _ticket(100 + i, 'open', name: 'ايرث $i', unread: true, minutesAgo: 2 + i)];
      srv.kit.tickets = [for (var i = 0; i < 3; i++) _ticket(200 + i, 'open', name: 'نبض $i', minutesAgo: 20 + i)];
      await pumpHome(t, sections);
      // ٤ ايرث + ٣ نبض + ١ فايبر + ١ المفتوحة = ٩ تنتظر، يُعرض ٥
      expect(find.byWidgetPredicate((w) => w is TicketTile), findsNWidgets(TicketsState.bellMax));
      for (var i = 0; i < 4; i++) {
        expect(find.byKey(ValueKey('ticket-tile-${100 + i}')), findsOneWidget, reason: 'غير المقروءة أوّلاً');
      }
      expect(find.descendant(of: find.byKey(const ValueKey('tickets-inbox-more')), matching: find.textContaining('4')), findsOneWidget);
      expect(t.widget<Text>(find.descendant(of: find.byKey(const ValueKey('tickets-inbox-count')), matching: find.byType(Text))).data, '9');
      await down(t);
    });

    testWidgets('١٣ «الكلّ»: القسم يجمع أكثر من شركة ⇒ صفحته بشريطها (تُختار الشركة هناك)؛ وإلّا مثبَّتةٌ للمفتوحة كما كانت', (t) async {
      await up(t);
      await pumpHome(t, sections);
      await t.tap(find.byKey(const ValueKey('renew-inbox-all')));
      await settleReal(t);
      expect(find.byType(MergedCompanyStrip), findsOneWidget, reason: 'شريط الشركات ظاهر');
      expect(find.textContaining('كما في الإشعارات'), findsNothing);
      expect(MergedMode.focus.value, isNull, reason: 'الشريط لا يتبدّل من الجرس');
      await t.pumpWidget(const SizedBox());

      for (final c in [srv.el, srv.kit, srv.fx]) {
        c.renewOn = false;
      }
      await t.runAsync(() => MergedBell.ensureFresh(force: true));
      await pumpHome(t, sections);
      await t.tap(find.byKey(const ValueKey('renew-inbox-all')));
      await settleReal(t);
      expect(find.textContaining('كما في الإشعارات'), findsOneWidget, reason: 'مثبَّتةٌ للمفتوحة');
      expect(find.byType(MergedCompanyStrip), findsNothing);
      await down(t);
    });
  });

  group('رقم الجرس والصندوق', () {
    Finder badge(String n) => find.descendant(of: find.byKey(const ValueKey('top-actions-notifications')), matching: find.text(n));
    Widget header(BuildContext _) => Scaffold(appBar: AppBar(actions: const [TopActions()]));

    testWidgets('١٤ الرقم = ما ينتظر في كلّ الشركات مرّةً واحدة؛ والإشعار غير المقروء لا يضاعفه؛ وخارج الوضع المفتوحة وحدها', (t) async {
      await up(t);
      await pumpHome(t, header, h: 800);
      // المفتوحة: طلب ١ + تذكرة ١ · بقيّة الشركات: طلبان + تذكرتان
      expect(badge('6'), findsOneWidget, reason: '${srv.asked}');
      await t.runAsync(() => InboxService.add(_push('r41', 'renew_request', 41, company: 'earthlink:77')));
      await t.runAsync(() => InboxService.add(_push('t9', 'portal_ticket', 9, company: 'earthlink:77')));
      await settleReal(t, 3);
      expect(badge('6'), findsOneWidget, reason: 'إشعار الطلب والتذكرة لا يُعدّان مع طلبه وتذكرته');
      await t.runAsync(() => InboxService.add(_push('r500', 'renew_request', 500, company: 'jt:999')));
      await settleReal(t, 3);
      expect(badge('7'), findsOneWidget, reason: 'إشعار شركةٍ لا يعدّها الجرس يُعدّ كأيّ إشعار');

      await t.runAsync(() => MergedMode.exit());
      await settleReal(t, 3);
      // المفتوحة ٢ + ثلاثة إشعاراتٍ غير مقروءة لشركاتٍ أخرى (تُعدّ كأيّ إشعار خارج الوضع — كما كان)
      expect(badge('5'), findsOneWidget);
      await down(t);
    });

    testWidgets('١٥ الصندوق: القسمان من كلّ الشركات، والشركة المتعذّرة تُسمّى بسطرها بلا قصّ', (t) async {
      for (final (w, s) in [(320.0, 1.2), (390.0, 1.0)]) {
        await up(t);
        srv.kit.fail = true;
        await pumpHome(t, (_) => const InboxScreen(), w: w, s: s);
        await settleReal(t, 6);
        expect(t.takeException(), isNull);
        expect(find.byKey(const ValueKey('renew-tile-41')), findsOneWidget);
        expect(find.byKey(const ValueKey('ticket-tile-9')), findsOneWidget);
        final note = find.byKey(const ValueKey('merged-bell-failed'));
        expect(note, findsOneWidget);
        expect(find.descendant(of: note, matching: find.textContaining('«شركة نبض»')), findsOneWidget);
        noClipIn(note, 'سطر التعذّر @$w ×$s');
        expect(find.byKey(const ValueKey('renew-tile-60')), findsNothing, reason: 'لم تُقرأ');
        await down(t);
      }
    });
  });

  group('«تعليم الكلّ كمقروء» و«مسح الكلّ» لكلّ الشركات', () {
    List<(String, String?, String?)> calls(_Srv s, String method, String path) => [
          for (final c in s.bell)
            if (c.$1 == method && c.$2 == path) (c.$2, c.$3, c.$4),
        ];

    testWidgets('١٦ المزامنة: حالة كلّ شركةٍ بمفتاحها (بلا معرّف — كالموقع)، وتُطبَّق على إشعاراتها الموسومة بها وحدها (لا فايبر اكس)', (t) async {
      await up(t);
      final now = DateTime.now();
      await t.runAsync(() async {
        await InboxService.add(_note('open-old', now.subtract(const Duration(minutes: 9)), company: 'supernet:12'));
        await InboxService.add(_note('plain-old', now.subtract(const Duration(minutes: 9))));
        await InboxService.add(_note('el-old', now.subtract(const Duration(minutes: 9)), company: 'earthlink:77'));
        await InboxService.add(_note('el-new', now.add(const Duration(minutes: 9)), company: 'earthlink:77'));
        await InboxService.add(_note('kit-old', now.subtract(const Duration(minutes: 9)), company: 'nabd:5'));
        await InboxService.add(_note('fx-old', now.subtract(const Duration(minutes: 9)), company: 'fiberx:3'));
      });
      // ايرث لنك مُسح كلّها من موقعها الآن، ونبض قُرئت؛ المفتوحة وفايبر اكس بلا حالة
      srv.el.read = srv.el.cleared = srv.now;
      srv.kit.read = srv.now;
      await t.runAsync(() => BellSync.sync(force: true));
      expect(calls(srv, 'GET', '/api/v2/bell').toSet(), {
        ('/api/v2/bell', null, 'supernet:12'),
        ('/api/v2/bell', _kEl, null),
        ('/api/v2/bell', _kKit, null),
      }, reason: 'المفتوحة بمعرّفها كما كانت، وكلّ شركةٍ بمفتاحها بلا معرّف (كالموقع)، ولا فايبر اكس: ${srv.bell}');
      final ids = InboxService.all.map((n) => n.id).toSet();
      expect(ids, {'open-old', 'plain-old', 'el-new', 'kit-old', 'fx-old'}, reason: 'مسح ايرث لنك يحذف إشعاراتها السابقة وحدها');
      bool read(String id) => InboxService.all.firstWhere((n) => n.id == id).isRead;
      expect(read('kit-old'), isTrue, reason: 'قراءة نبض تعلّم إشعاراتها');
      expect(read('el-new'), isFalse, reason: 'وصل بعد المسح');
      expect(read('open-old'), isFalse, reason: 'حالة شركةٍ أخرى لا تمسّ إشعارات المفتوحة');
      expect(read('plain-old'), isFalse, reason: 'ولا ما بلا وسم (للمفتوحة)');
      expect(read('fx-old'), isFalse);
      await down(t);
    });

    testWidgets('١٧ الضغطة تُرسل لكلّ شركةٍ بمفتاحها؛ وما تعذّر يبقى معلّقاً ويُعاد؛ والمسح لا يُستبدل بقراءة', (t) async {
      await up(t);
      srv.el.bellDown = true;
      expect(await t.runAsync(() => BellSync.markAllRead()), isTrue);
      await t.runAsync(() => BellSync.debugOthers!);
      expect(calls(srv, 'POST', '/api/v2/bell/read').toSet(), {
        ('/api/v2/bell/read', null, 'supernet:12'),
        ('/api/v2/bell/read', _kEl, null),
        ('/api/v2/bell/read', _kKit, null),
      }, reason: '${srv.bell}');
      expect(BellSync.pendingOthers, {'earthlink:77': 'read'}, reason: 'ايرث لنك تعذّرت ⇒ معلّقة');
      expect(srv.kit.read, greaterThan(0));
      expect(srv.fx.read, 0, reason: 'فايبر اكس لا يُوجَّه لها الجرس');

      // مسحٌ والأولى لم تصل: المعلّق يصير مسحاً، ولا ينزل لقراءةٍ بعده
      expect(await t.runAsync(() => BellSync.clearAll()), isTrue);
      await t.runAsync(() => BellSync.debugOthers!);
      expect(BellSync.pendingOthers, {'earthlink:77': 'clear'});
      await t.runAsync(() => BellSync.markAllRead());
      await t.runAsync(() => BellSync.debugOthers!);
      expect(BellSync.pendingOthers, {'earthlink:77': 'clear'}, reason: 'المسح يشمل القراءة');

      // عادت: المزامنة التالية ترسل المعلّق أوّلاً
      srv.el.bellDown = false;
      srv.bell.clear();
      await t.runAsync(() => BellSync.sync(force: true));
      expect(calls(srv, 'POST', '/api/v2/bell/clear'), [('/api/v2/bell/clear', _kEl, null)]);
      expect(BellSync.pendingOthers, isEmpty);
      expect(srv.el.cleared, greaterThan(0));
      await down(t);
    });

    testWidgets('١٨ خارج الوضع: المفتوحة وحدها كما كان — لا طلب بمفتاح', (t) async {
      await up(t, merged: false);
      // شركات الحساب معروفةٌ (سُئلت) والوضع مطفأ — لا يكفي أن تكون القائمة فارغة
      await t.runAsync(() => MergedMode.load(fresh: true));
      expect(MergedMode.usable.length, 4);
      expect(MergedMode.active.value, isFalse);
      await t.runAsync(() => BellSync.sync(force: true));
      expect(await t.runAsync(() => BellSync.markAllRead()), isTrue);
      await t.runAsync(() => BellSync.debugOthers!);
      expect(srv.bell.map((c) => c.$3).toSet(), {null}, reason: '${srv.bell}');
      expect(BellSync.pendingOthers, isEmpty);
      await down(t);
    });
  });
}
