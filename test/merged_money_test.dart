import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/cards_api.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/renew_requests_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/models/merged_company.dart';
import 'package:rad_mysvcs/screens/cards/cards_screen.dart';
import 'package:rad_mysvcs/screens/renew/renew_requests_screen.dart';
import 'package:rad_mysvcs/services/merged_bell.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/merged_text.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/widgets/merged_section.dart';

import 'visual_perm/visual_perm_harness.dart';

/// المال من «كل الشركات» (٢٦ ديسمبر ٢٠٢٦ — المالك: «تمام سويهن كلهن»): عمليّتان كانتا «من صفحتها وحدها» صارتا من هنا لشركةٍ معروضة
/// غير المفتوحة — كلٌّ **بمفتاح شركتها** وبإعلان خادمها، ولا شيء يذهب للمفتوحة باسم غيرها:
///   • الكارتات: «شراء كارتات» من رصيد الشركة المعروضة ونقل كارتاتها لمديرٍ فرعيّ فيها — حين يعلنه ملخّصها/خياراتها/مداها
///     (routed_writes ⇐ مفتاح خادمها cards_routed) ومعرّفها (route_admin) يعود حرفاً في جسم الكتابة؛ وإلّا للعرض بسببه كما كان.
///     شركة الساس وحدها (ايرث لنك لا شراء ولا نقل). معرّف الطلب يبقى للملتبس (انتهت جلسة الشركة أو لم يردّ خادمها) فلا يُشترى مرّتين.
///   • «تفعيل الآن» / «تسديد الآن» لطلب شركةٍ معروضة — حين يعلنه إعداد طلباتها الموجَّه (exec ⇐ renew_routed ثمّ rx_routed): الفحص
///     والتنفيذ بمفتاحها، والتأكيد يسمّيها، وما لا يُعرف أثره «لم يتأكّد» لا «فشل»؛ وإلّا الأزرار كما كانت (قبول / رفض / «تمّ»).
///   • المفتوحة داخل الوضع كما كانت حرفاً: بلا مفتاح ولا معرّف.
const _kOpen = 'c0000000000a1';
const _kB = 'c0000000000b2';
const _kEl = 'c0000000000e1';
const _kKit = 'c0000000000c1';
const _cardsOff = 'شراء كارتات هذه الشركة ونقلها من صفحتها الآن — افتحها وحدها من «شركاتي» (لم يُنفَّذ شيء)';
const _rxOff = 'تنفيذ طلبات هذه الشركة من صفحتها الآن — افتحها وحدها من «شركاتي» (لم يُنفَّذ شيء)';
const _renew = '/api/v2/portal/renew-requests';

String _iso(Duration ago) => DateTime.now().toUtc().subtract(ago).toIso8601String();

final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

Map<String, dynamic> _req(int id, String status,
        {required String name, String code = 'jt', bool debt = false, String pay = 'zaincash', int? dueDays}) =>
    {
      'id': id,
      'status': status,
      'kind': debt ? 'debt' : 'renew',
      'months': debt ? null : 1,
      'package': debt ? null : {'id': '7', 'name': 'B-Economy', 'same': true},
      'unit_price': debt ? null : 35000,
      'amount': debt ? 25000 : 35000,
      'pay_method': pay,
      'created_at': _iso(const Duration(minutes: 12)),
      'decided_at': status == 'pending' ? null : _iso(const Duration(minutes: 1)),
      'done_at': status == 'done' ? _iso(Duration.zero) : null,
      'reject_reason': null,
      'company_code': code,
      'subscriber': {'idx': '$id', 'username': 'user$id', 'name': name},
      'current_package': debt ? null : 'B-Economy',
      'note': null,
      'via': 'app',
      'image': {'available': true, 'expires_at': DateTime.now().toUtc().add(const Duration(hours: 20)).toIso8601String()},
      'decided_by': status == 'pending' ? null : 'owner',
      'done_source': status == 'done' ? 'executed' : null,
      if (debt) 'debt_before': 40000,
      if (pay == 'credit') 'debt_before': 0,
      if (dueDays != null) 'due_days': dueDays,
    };

/// الفحص كما يكتبه الخادم (server/renewExec.js decideRenew / decideDebt).
Map<String, dynamic> _chk({bool debt = false, bool credit = false}) => credit
    ? {
        'kind': 'renew', 'ok': true, 'force': false, 'blocked': null, 'method': 'credit',
        'months': 1, 'remaining': 1, 'done': 0, 'price': 35000, 'need': 35000, 'balance': 1750000,
        'cards': {'enabled': false, 'available': null},
        'pay': {'type': 'non-cash', 'via': 'cash', 'credit_fee': 0},
        'lines': [
          {'level': 'ok', 'text': 'يُسجَّل ديناً عليه (بالآجل)'},
        ],
        'expect': {'method': 'credit', 'remaining': 1, 'price': 35000, 'force': false, 'pay_type': 'non-cash', 'via': 'cash', 'fee': 0},
      }
    : debt
    ? {
        'kind': 'debt', 'ok': true, 'force': false, 'blocked': null, 'method': 'pay',
        'pay': {'type': 'cash', 'via': 'zaincash'},
        'lines': [
          {'level': 'ok', 'text': 'دينه الآن 40,000 — يُسدَّد منه 25,000'},
        ],
        'amount': 25000, 'pay_all': false, 'debt_now': 40000,
        'expect': {'method': 'pay', 'amount': 25000, 'pay_all': false, 'via': 'zaincash'},
      }
    : {
        'kind': 'renew', 'ok': true, 'force': false, 'blocked': null, 'method': 'credit',
        'months': 1, 'remaining': 1, 'done': 0, 'price': 35000, 'need': 30000, 'balance': 1750000,
        'cards': {'enabled': false, 'available': null},
        'pay': {'type': 'cash', 'via': 'zaincash', 'credit_fee': 0},
        'lines': [
          {'level': 'ok', 'text': 'الرصيد يكفي'},
        ],
        'expect': {'method': 'credit', 'remaining': 1, 'price': 35000, 'force': false, 'pay_type': 'cash', 'via': 'zaincash', 'fee': 0},
      };

/// شركةٌ في الخادم الوهميّ: كارتاتها وطلبات تفعيلها، وما يعلنه خادمها.
class _Co {
  _Co(this.adminId, {this.earthlink = false});
  final String adminId;
  final bool earthlink;

  // ── الكارتات ──
  /// ما تعلنه قراءاتها الموجَّهة (routed_writes ⇐ cards_routed): true/false، أو null = بلا الحقلين (خادمٌ أقدم).
  bool? cardsRouted = true;

  /// المعرّف الذي تعلنه (route_admin) — يُبدَّل في اختبارٍ ليثبت أنّ الخادم يرفض ما لا يطابق.
  String? announceAdmin;
  bool transferEnabled = true;
  bool purchaseEnabled = true;
  int balance = 250000;

  /// ردود الشراء/النقل القادمة بالترتيب (حالة، جسم) — بعدها قبول.
  List<(int, Map<String, dynamic>)> buyReplies = [];
  List<(int, Map<String, dynamic>)> moveReplies = [];
  final rows = <Map<String, dynamic>>[];

  // ── طلبات التفعيل ──
  bool? renewRouted = true;

  /// «تفعيل الآن» بإعدادها: true ⇒ `exec: true`، وإلّا بلا الحقل (كما يكتب الخادم).
  bool exec = false;
  List<Map<String, dynamic>> requests = [];

  /// ردّ الفحص (حالة، جسم) — null ⇒ فحصٌ سليم للطلب.
  (int, Map<String, dynamic>)? precheck;
  List<(int, Map<String, dynamic>)> execReplies = [];
}

/// خادمٌ لأربع شركات: المفتوحة (سوبرنت، بلا مفتاح) والجزيرة (ساس) وايرث لنك وشركةٌ مُضافة — كلٌّ بمفتاحها. يحفظ كلّ طلبٍ بمفتاحه،
/// وكلّ كتابةٍ بجسمها — فما يُكتب بمفتاحٍ غير مفتاحه يُكشف. ويرفض ما ترفضه طبقة توجيه الخادم الحقيقيّة: معرّفٌ في الجسم لا يطابق
/// شركة الطلب (COMPANY_SCOPE_MISMATCH)، ومسارٌ لا يُوجَّه لمزوّدها (COMPANY_ROUTE_NOT_ALLOWED).
class _Srv implements HttpClientAdapter {
  final open = _Co('supernet:12');
  final b = _Co('jt:6836');
  final el = _Co('earthlink:77', earthlink: true);
  final kit = _Co('nabd:5');

  final asked = <String>[];

  /// كلّ كتابة: (الطريقة والمسار، المفتاح أو null للمفتوحة، الجسم).
  final writes = <(String, String?, Map<String, dynamic>)>[];

  /// مرجع النافذة الذي حملته كلّ كتابة (`POST /path`).
  final refs = <String, String?>{};
  int _next = 500;

  _Co? _of(String? key) => switch (key) {
        null || _kOpen => open,
        _kB => b,
        _kEl => el,
        _kKit => kit,
        _ => null,
      };

  List<String> keyed(String pathPart) => [
        for (final a in asked)
          if (a.split(' ')[1].contains(pathPart)) a.split(' ').last,
      ];

  List<(String, String?, Map<String, dynamic>)> writesTo(String part) => [
        for (final w in writes)
          if (w.$1.contains(part)) w,
      ];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    final path = o.uri.path;
    final m = o.method.toUpperCase();
    asked.add('$m $path ${key ?? '-'}');
    final body = o.data is Map ? Map<String, dynamic>.from(o.data as Map) : <String, dynamic>{};
    if (m != 'GET') {
      writes.add(('$m $path', key, body));
      refs['$m $path'] = o.headers['x-company-ref'] as String?;
    }
    final h = key == null ? const <String, List<String>>{} : {'x-company-key': [key]};
    final co = _of(key);
    ResponseBody j(int status, Object b) => _json(status, b, headers: h);
    ResponseBody notAllowed() => j(409, {'success': false, 'code': 'COMPANY_ROUTE_NOT_ALLOWED', 'message': 'هذه العمليّة من صفحة الشركة نفسها'});
    if (co == null) return notAllowed();
    final routed = key != null;
    final sas = !co.earthlink && !identical(co, kit);

    // ── نافذة المشترك (تسكّ مرجعها للطلب الموجَّه) و«موعد التسديد» ──
    final subM = RegExp(r'^/api/v2/subscribers/(\d+)$').firstMatch(path);
    if (subM != null && m == 'GET') {
      return _json(200, {'success': true, 'data': {'idx': subM.group(1), 'username': 'user${subM.group(1)}'}},
          headers: {...h, if (routed) 'x-company-ref': ['r_${'b' * 22}']});
    }
    if (path == '/api/v2/debt-cutoff/due/sub') {
      return j(200, {
        'success': true,
        'supported': true,
        'data': {
          'sub': o.uri.queryParameters['idx'], 'exempt': false, 'mode': 'disable', 'days': 7, 'presets': [3, 7, 14], 'max_days': 90,
          'remind_times': 3, 'remind_gap_days': 3, 'due_hour': 12, 'today': '2026-12-14', 'item': null, 'can_set': true, 'can_disable': true,
          if (routed) 'routed_writes': true,
        },
      });
    }
    if (path == '/api/v2/debt-cutoff/due' && m == 'POST') {
      final at = DateTime.parse('${body['due_date']}T09:00:00Z').millisecondsSinceEpoch;
      return j(200, {
        'success': true,
        'marked': true,
        'item': {
          'id': 9, 'idx': body['idx'], 'username': body['username'], 'name': body['name'], 'run_at': at, 'warn': true, 'status': 'pending',
          'debt': 35000, 'done_at': null, 'message': null, 'created_by': 'owner', 'mode': body['mode'], 'source': 'due', 'due_at': at, 'reminds': 0,
        },
      });
    }

    // ── الكارتات ──
    Map<String, dynamic> announce() =>
        routed && co.cardsRouted != null ? {'routed_writes': co.cardsRouted, 'route_admin': co.announceAdmin ?? co.adminId} : const {};
    if (path == '/api/v2/cards/summary') {
      return j(200, {
        'success': true,
        'enabled': true,
        'totals': {'remaining': 25, 'used': 5, 'qty': 30, 'series': 1},
        'profiles': [
          {'profile_id': 7, 'profile_name': 'Economy', 'value': 5000, 'remaining': 25, 'qty': 30, 'used': 5, 'series': 1},
        ],
        'series': [
          {
            'series': '2026-2', 'type': 0, 'profile_id': 7, 'profile_name': 'Economy', 'value': 5000, 'qty': 30, 'used': 5, 'remaining': 25,
            'expiration': '2027-09-01', 'expired': false, 'suspended': false, 'created_at': '2026-10-01 23:31:35',
          },
        ],
        'transfer_enabled': co.transferEnabled,
        if (co.earthlink) 'source': 'earthlink',
        ...announce(),
      });
    }
    if (path == '/api/v2/cards/series/2026-2') return j(200, {'success': true, 'cards': <Object>[], 'total': 0, 'page': 1, 'count': 50});
    // ما لا يوجّهه الخادم لغير الساس (companyRoutingAllow: providers SAS)
    final sasOnly = path == '/api/v2/cards/transfer-targets' || path.endsWith('/range') || path.endsWith('/transfer') || path.startsWith('/api/v2/cards/purchase');
    if (routed && sasOnly && !sas) return notAllowed();
    if (path == '/api/v2/cards/transfer-targets') {
      return j(200, {
        'success': true,
        'targets': [
          {'id': '3273', 'username': 'sub1@jt'},
          {'id': '3300', 'username': 'sub2@jt'},
        ],
        ...announce(),
      });
    }
    if (path == '/api/v2/cards/series/2026-2/range') return j(200, {'success': true, 'start': 106, 'end': 130, 'length': 25, ...announce()});
    if (path == '/api/v2/cards/purchase/options') {
      if (!co.purchaseEnabled) return j(200, {'success': true, 'enabled': false});
      return j(200, {
        'success': true,
        'enabled': true,
        'title': 'شراء كروت',
        'values': [
          {'value': 5000, 'label': 'IQD 5,000 Economy', 'name': 'Economy'},
          {'value': 20000, 'label': 'IQD 20,000 Economy +', 'name': 'Economy +'},
        ],
        'balance': co.balance,
        'currency': 'IQD',
        'max_qty': 20,
        'max_total': 1000000,
        ...announce(),
      });
    }
    if (path == '/api/v2/cards/purchase/history') return j(200, {'success': true, 'rows': co.rows.reversed.toList(), 'unconfirmed': <Object>[]});
    final buy = path == '/api/v2/cards/purchase' && m == 'POST';
    final move = path == '/api/v2/cards/series/2026-2/transfer' && m == 'POST';
    if (buy || move) {
      // طبقة التوجيه: معرّف الجسم يطابق شركة الطلب وإلّا يُرفض قبل أيّ معالج
      if (routed && '${body['route_admin'] ?? ''}'.trim() != co.adminId) {
        return j(409, {'success': false, 'code': 'COMPANY_SCOPE_MISMATCH', 'message': 'هذه النافذة لشركةٍ أخرى — أغلقها وافتحها من جديد (لم يُنفَّذ شيء)'});
      }
      if (routed && co.cardsRouted != true) return j(409, {'success': false, 'code': 'CARDS_ROUTED_OFF', 'message': _cardsOff});
      final queue = buy ? co.buyReplies : co.moveReplies;
      if (queue.isNotEmpty) {
        final r = queue.removeAt(0);
        return j(r.$1, r.$2);
      }
      if (move) return j(200, {'success': true, 'moved': 3, 'message': 'نُقل 3 كارتات إلى sub1@jt'});
      final id = _next++;
      final value = body['card_value'] as int;
      final qty = body['quantity'] as int;
      co.balance -= value * qty;
      co.rows.add({'id': id, 'value': value, 'qty': qty, 'total': value * qty, 'status': 'finished', 'created_at': '2026-12-26 21:00:00'});
      return j(200, {
        'success': true, 'status': 'applied', 'card_value': value, 'quantity': qty, 'total': value * qty, 'purchase_id': id,
        'message': 'طُلب شراء $qty كارتات — تجهز خلال لحظات',
      });
    }

    // ── طلبات التفعيل ──
    if (path == '/api/v2/portal/renew-settings') {
      return j(200, {
        'success': true, 'available': true, 'can_use': true, 'can_edit': true, 'enabled': true, 'zaincash': '07801234567', 'master': null, 'note': null,
        if (co.exec) 'exec': true,
      });
    }
    if (path == _renew && m == 'GET') {
      final shown = [for (final r in co.requests) if (r['status'] == 'pending' || r['status'] == 'accepted') r];
      return j(200, {
        'success': true,
        'items': shown,
        'counts': {
          'pending': shown.where((r) => r['status'] == 'pending').length,
          'accepted': shown.where((r) => r['status'] == 'accepted').length,
        },
        if (routed && co.renewRouted != null) 'routed_writes': co.renewRouted,
      });
    }
    final one = RegExp(r'^/api/v2/portal/renew-requests/(\d+)/(image|accept|reject|done|precheck|execute)$').firstMatch(path);
    if (one != null) {
      final id = int.parse(one.group(1)!);
      final act = one.group(2)!;
      final i = co.requests.indexWhere((r) => r['id'] == id);
      // التنفيذ وفحصه لا يُوجَّهان لشركةٍ مُضافة (companyRoutingAllow: providers SAS_EL)
      if (routed && identical(co, kit) && (act == 'precheck' || act == 'execute')) return notAllowed();
      // كلّ طلبٍ لشركته وحدها
      if (i < 0) return j(404, {'success': false, 'code': 'REQUEST_NOT_FOUND', 'message': 'لم يُعثر على هذا الطلب'});
      if (act == 'image') {
        return ResponseBody.fromBytes(_png, 200, headers: {
          Headers.contentTypeHeader: ['image/png'],
          ...h,
        });
      }
      final debt = co.requests[i]['kind'] == 'debt';
      if (act == 'precheck') {
        final p = co.precheck;
        if (p != null) return j(p.$1, p.$2);
        return j(200, {'success': true, 'check': _chk(debt: debt, credit: co.requests[i]['pay_method'] == 'credit'), 'request': co.requests[i]});
      }
      if (act == 'execute') {
        if (co.execReplies.isNotEmpty) {
          final r = co.execReplies.removeAt(0);
          return j(r.$1, r.$2);
        }
        co.requests[i] = {...co.requests[i], 'status': 'done', 'done_source': 'executed', 'done_at': _iso(Duration.zero)};
        return j(200, {
          'success': true,
          'message': debt ? 'سُدّد وأُبلغ المشترك' : 'فُعّل وأُبلغ المشترك',
          'result': {'status': 'applied', 'done': 1, 'months': 1, 'message': debt ? 'سُدّد وأُبلغ المشترك' : 'فُعّل وأُبلغ المشترك'},
          'request': co.requests[i],
        });
      }
      if (routed && co.renewRouted != true) return j(409, {'success': false, 'code': 'RENEW_ROUTED_OFF', 'message': 'من صفحتها'});
      final to = switch (act) { 'accept' => 'accepted', 'reject' => 'rejected', _ => 'done' };
      co.requests[i] = {...co.requests[i], 'status': to, 'decided_by': 'owner'};
      return j(200, {'success': true, 'request': co.requests[i]});
    }
    return j(200, {'success': true, 'data': <Object>[], 'items': <Object>[]});
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _companies() => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0},
        {'key': _kB, 'code': 'jt', 'username': 'u9', 'name': 'الجزيرة', 'status': 'ok', 'admin_id': 'jt:6836', 'ns': 'j', 'currency': 'IQD', 'color_index': 1},
        {'key': _kEl, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'u1', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'currency': 'IQD', 'color_index': 3},
        {'key': _kKit, 'code': 'nabd', 'provider': 'kit', 'username': 'u2', 'name': 'شركة نبض', 'status': 'ok', 'admin_id': 'nabd:5', 'ns': 'k', 'currency': 'IQD', 'color_index': 2},
      ],
    };

void main() {
  setUpAll(visualSetUpAll);
  late _Srv srv;
  final origToken = AccountApi.tokenSource;
  final origOnWrite = CompanyRoute.onWrite;
  final dropped = <String>[];

  Future<void> up(WidgetTester t, {String? focus = _kB}) async {
    await visualSetUp(s1bSasOwner);
    srv = _Srv();
    srv.open.requests = [_req(5, 'pending', name: 'مشترك سوبرنت', code: 'supernet')];
    srv.b.requests = [_req(41, 'pending', name: 'مشترك الجزيرة'), _req(42, 'pending', name: 'مدين الجزيرة', debt: true)];
    srv.el.requests = [_req(61, 'pending', name: 'مشترك ايرث', code: 'earthlink')];
    srv.kit.requests = [_req(71, 'pending', name: 'مشترك نبض', code: 'nabd')];
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    CardsState.reset();
    RenewRequestsApi.clearImages();
    RenewRequestsState.reset();
    MergedBell.reset();
    MergedMode.reset();
    MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
    expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    MergedMode.focus.value = focus;
    dropped.clear();
    CompanyRoute.onWrite = dropped.add;
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 45));
    AccountApi.tokenSource = origToken;
    CompanyRoute.onWrite = origOnWrite;
    CardsState.reset();
    RenewRequestsApi.clearImages();
    RenewRequestsState.reset();
    MergedBell.reset();
    MergedMode.reset();
    await visualTearDown();
  }

  Future<void> settleReal(WidgetTester t, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpHome(WidgetTester t, WidgetBuilder home, {double w = 390, double s = 1.0}) async {
    await pumpVisual(
      t,
      VisualDevice('', Size(w, 2200), 1),
      home: home,
      wrap: (child) => Builder(
        builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(s)), child: child),
      ),
    );
    await settleReal(t);
  }

  /// قسم «الكارتات» كما تفتحه «قوائم أخرى» (lib/screens/app_modules.dart).
  Widget cardsPage() => MergedSection(
      prefixes: const ['/api/v2/cards'],
      serves: (c) => c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink,
      servesNote: 'merged.serves_sas_el'.trm(),
      lockTitle: 'cards.title'.tr(),
      child: const CardsScreen());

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

  /// لا نصٌّ مقصوصٌ داخل [scope].
  void noClipIn(Finder scope, String where) {
    for (final e in find.descendant(of: scope, matching: find.byType(RichText)).evaluate()) {
      final ro = e.renderObject;
      if (ro is RenderParagraph && ro.didExceedMaxLines) fail('«${ro.text.toPlainText()}» مقصوص $where');
    }
  }

  Future<void> tapKey(WidgetTester t, String key, [int rounds = 6]) async {
    final f = find.byKey(ValueKey(key));
    expect(f, findsOneWidget, reason: 'المفتاح $key — ${srv.asked}');
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settleReal(t, rounds);
  }

  Future<void> tapText(WidgetTester t, String text, [int rounds = 6]) async {
    final f = find.text(text).hitTestable();
    expect(f, findsOneWidget, reason: 'زرّ «$text»');
    await t.tap(f);
    await settleReal(t, rounds);
  }

  /// طلبات الكارتات التي ذهبت للمفتوحة (بلا مفتاح).
  Iterable<String> cardsToOpen() => srv.asked.where((a) => a.contains('/api/v2/cards') && a.endsWith(' -'));

  String routedLine(String name) => 'merged.section_routed'.trm(args: [name]);
  String lockedLine(String name) => 'merged.section_locked'.trm(args: [name]);

  test('النماذج: إعلان الكارتات الموجَّه مفتوحٌ بـtrue صريحة ومعها معرّف الشركة وحدهما؛ ورموز «لا يُعرف أثر الكتابة» ثلاثةٌ لا غير', () {
    expect(CardsRouted.fromJson({'routed_writes': true, 'route_admin': 'jt:6836'}).open, isTrue);
    expect(CardsRouted.fromJson({'routed_writes': true, 'route_admin': 'jt:6836'}).admin, 'jt:6836');
    for (final j in <Map<String, dynamic>>[
      {'routed_writes': true},
      {'routed_writes': true, 'route_admin': ''},
      {'routed_writes': true, 'route_admin': '  '},
      {'routed_writes': false, 'route_admin': 'jt:6836'},
      {'routed_writes': 'true', 'route_admin': 'jt:6836'},
      {'routed_writes': 1, 'route_admin': 'jt:6836'},
      {'route_admin': 'jt:6836'},
      {},
    ]) {
      expect(CardsRouted.fromJson(j).open, isFalse, reason: '$j');
    }
    expect(CardsRouted.none.open, isFalse);
    // ما تعلنه كلّ قراءةٍ يُحمل بنموذجها — وبلا الحقلين (الوضع العاديّ، خادمٌ أقدم) لا إعلان
    const ann = {'routed_writes': true, 'route_admin': 'jt:6836'};
    expect(CardsSummary.fromJson({'success': true, 'enabled': true, ...ann}).routed.open, isTrue);
    expect(CardsSummary.fromJson({'success': true, 'enabled': true}).routed.open, isFalse);
    expect(CardSeriesRange.fromJson({'start': 106, 'end': 130, 'length': 25, ...ann}).routed.admin, 'jt:6836');
    expect(CardSeriesRange.fromJson({'start': null, 'end': null, 'length': 0, ...ann}).routed.open, isTrue, reason: 'مدى فارغ يحمل إعلانه');
    expect(CardSeriesRange.fromJson({'start': 106, 'end': 130, 'length': 25}).routed.open, isFalse);
    const opts = {
      'enabled': true,
      'values': [
        {'value': 5000, 'label': 'x'},
      ],
      'max_qty': 5,
    };
    expect(CardPurchaseOptions.fromJson({...opts, ...ann}).routed.open, isTrue);
    expect(CardPurchaseOptions.fromJson(opts).routed.open, isFalse);

    for (final c in [CompanyRouteCodes.sessionExpired, CompanyRouteCodes.upstream, CompanyRouteCodes.echo]) {
      expect(CompanyRouteCodes.writeOutcomeUnknown(c), isTrue, reason: c);
    }
    for (final c in <Object?>[
      CompanyRouteCodes.notAllowed, CompanyRouteCodes.writesPaused, CompanyRouteCodes.refRequired, CompanyRouteCodes.refExpired,
      CompanyRouteCodes.ambiguous, CompanyRouteCodes.disabled, CompanyRouteCodes.needsLogin, CompanyRouteCodes.unavailable,
      CompanyRouteCodes.busy, CompanyRouteCodes.rate, 'CARDS_ROUTED_OFF', 'RX_ROUTED_OFF', 'COMPANY_SCOPE_MISMATCH', '', null, 409,
    ]) {
      expect(CompanyRouteCodes.writeOutcomeUnknown(c), isFalse, reason: '$c — رفضٌ قبل أيّ تنفيذ ليس «لم يتأكّد»');
    }
  });

  group('الكارتات', () {
    for (final (w, s) in [(320.0, 1.2), (390.0, 1.0)]) {
      testWidgets('١ @$w ×$s «شراء كارتات» لشركةٍ غير المفتوحة يعلنها خادمها: النافذة باسمها، والشراء بمفتاحها ومعرّفها — ولا شيء للمفتوحة', (t) async {
        await up(t);
        final openBadge = CardsState.badge.value;
        await pumpHome(t, (_) => cardsPage(), w: w, s: s);
        expect(find.text(routedLine('الجزيرة')), findsOneWidget, reason: 'السطر يقول أنّها تُدار من هنا');
        expect(find.text(lockedLine('الجزيرة')), findsNothing);
        expect(srv.keyed('/api/v2/cards/summary').toSet(), {_kB});
        expect(srv.keyed('/api/v2/cards/purchase/options'), [_kB], reason: 'خياراتها بمفتاحها صراحةً');
        await tapKey(t, 'cards-purchase-open');
        final sheet = find.byType(DesignSheet);
        expect(find.descendant(of: sheet, matching: find.text('من رصيد «الجزيرة»')), findsOneWidget, reason: 'النافذة تسمّي الشركة التي يُخصم من رصيدها');
        expect(find.textContaining('250,000'), findsWidgets, reason: 'رصيد الجزيرة لا رصيد المفتوحة');
        await tapKey(t, 'purchase-value-5000', 2);
        await t.enterText(find.byKey(const ValueKey('purchase-qty')), '2');
        await settleReal(t, 2);
        noClipIn(sheet, 'نافذة الشراء @$w ×$s');
        await snap(t, 'cards_buy_${w.toInt()}');
        await tapText(t, 'شراء', 2);
        expect(srv.writes, isEmpty, reason: 'الضغطة الأولى تأكيدٌ لا شراء');
        await tapText(t, 'تأكيد الشراء — IQD 10,000', 10);
        final ws = srv.writesTo('/api/v2/cards/purchase');
        expect(ws.map((x) => x.$2).toList(), [_kB], reason: 'شراءٌ واحد بمفتاحها');
        expect(ws.single.$3['route_admin'], 'jt:6836');
        expect([ws.single.$3['card_value'], ws.single.$3['quantity']], [5000, 2]);
        expect(ws.single.$3['request_id'], matches(RegExp(r'^[0-9a-f]{32}$')));
        expect(srv.b.balance, 240000);
        expect(srv.open.balance, 250000, reason: 'رصيد المفتوحة لم يُمسّ');
        expect(srv.keyed('/api/v2/cards/purchase/history').toSet(), {_kB}, reason: 'سجلّ شرائها بمفتاحها');
        expect(cardsToOpen(), isEmpty, reason: 'لا شيء للمفتوحة: ${srv.asked}');
        expect(CardsState.badge.value, openBadge, reason: 'شارة كارتات المفتوحة كما كانت');
        expect(dropped, [_kB], reason: 'كتابةٌ موجَّهة ⇒ قائمة شركتها (ورصيدها بلوحتها) تُقرأ من جديد');
        expect(t.takeException(), isNull);
        await down(t);
      });
    }

    testWidgets('٢ ما لا يُعرف أثره (لم يردّ خادم الشركة أثناء الشراء) يُعاد بالمعرّف نفسه — لا شراء مرّتين؛ والحكم النهائيّ يجدّده', (t) async {
      await up(t);
      srv.b.buyReplies = [
        (409, {'success': false, 'code': 'COMPANY_UPSTREAM_UNAVAILABLE', 'message': 'تعذّر التأكّد من تنفيذ العمليّة — راجع قبل أن تعيد'}),
        (409, {'success': false, 'code': 'INSUFFICIENT_BALANCE', 'message': 'الرصيد لا يكفي'}),
      ];
      await pumpHome(t, (_) => cardsPage());
      await tapKey(t, 'cards-purchase-open');
      await tapKey(t, 'purchase-value-5000', 2);
      await t.enterText(find.byKey(const ValueKey('purchase-qty')), '1');
      await settleReal(t, 2);
      Future<void> press() async {
        await tapText(t, 'شراء', 2);
        await tapText(t, 'تأكيد الشراء — IQD 5,000', 10);
        await t.pump(const Duration(seconds: 6));
        await settleReal(t, 2);
      }

      await press(); // لم يتأكّد ⇒ المعرّف يبقى
      await press(); // رفضٌ نهائيّ بالمعرّف نفسه ⇒ يتجدّد
      await press(); // قبولٌ بمعرّفٍ جديد
      final ids = [for (final x in srv.writesTo('/api/v2/cards/purchase')) x.$3['request_id']];
      expect(ids.length, 3);
      expect(ids[0], ids[1], reason: 'الملتبس يُعاد بالمعرّف نفسه');
      expect(ids[2], isNot(ids[1]), reason: 'بعد الحكم النهائيّ نيّةٌ جديدة');
      expect(srv.writesTo('/api/v2/cards/purchase').every((x) => x.$2 == _kB && x.$3['route_admin'] == 'jt:6836'), isTrue);
      expect(cardsToOpen(), isEmpty);
      expect(t.takeException(), isNull);
      await down(t);
    });

    for (final (w, s) in [(320.0, 1.2), (390.0, 1.0)]) {
      testWidgets('٣ @$w ×$s نقل كارتات شركةٍ غير المفتوحة لمديرٍ فرعيٍّ فيها: المدى والمستلمون والنقل بمفتاحها، ومعرّفها من قراءة المدى', (t) async {
        await up(t);
        await pumpHome(t, (_) => cardsPage(), w: w, s: s);
        await t.ensureVisible(find.text('2026-2').first);
        await t.tap(find.text('2026-2').first);
        await settleReal(t);
        await tapKey(t, 'series-transfer');
        final sheet = find.byType(DesignSheet);
        expect(find.descendant(of: sheet, matching: find.textContaining('من «الجزيرة»')), findsOneWidget, reason: 'النافذة تسمّي الشركة التي تخرج منها الكارتات');
        noClipIn(sheet, 'نافذة النقل @$w ×$s');
        expect(srv.keyed('/api/v2/cards/transfer-targets'), [_kB]);
        expect(srv.keyed('/api/v2/cards/series/2026-2/range'), [_kB]);
        await t.tap(find.byType(DropdownButtonFormField<String>));
        await settleReal(t, 4);
        await t.tap(find.textContaining('sub1@jt').last);
        await settleReal(t, 4);
        await t.enterText(find.byKey(const ValueKey('transfer-count')), '3');
        await settleReal(t, 2);
        await snap(t, 'cards_move_${w.toInt()}');
        await tapText(t, 'نقل', 2);
        expect(srv.writes, isEmpty, reason: 'لا نقل بلا تأكيد');
        await tapText(t, 'تأكيد نقل 3 كارتات', 10);
        final ws = srv.writesTo('/transfer');
        expect(ws.map((x) => (x.$1, x.$2)).toList(), [('POST /api/v2/cards/series/2026-2/transfer', _kB)]);
        expect(ws.single.$3, containsPair('route_admin', 'jt:6836'));
        expect([ws.single.$3['mode'], ws.single.$3['to'], ws.single.$3['count']], ['count', '3273', 3]);
        expect(cardsToOpen(), isEmpty, reason: 'لا شيء للمفتوحة: ${srv.asked}');
        await settleReal(t, 10);
        expect(t.takeException(), isNull);
        await down(t);
      });
    }

    testWidgets('٣ب نقلٌ لا يُعرف أثره (انتهت جلسة الشركة أثناءه) يُعاد بالمعرّف نفسه — لا نقل مرّتين؛ والحكم النهائيّ يجدّده', (t) async {
      await up(t);
      srv.b.moveReplies = [
        (409, {'success': false, 'code': 'COMPANY_SESSION_EXPIRED', 'message': 'تعذّر التأكّد من تنفيذ العمليّة — راجع قبل أن تعيد'}),
        (409, {'success': false, 'code': 'TRANSFER_REFUSED', 'message': 'رفض الساس النقل'}),
      ];
      await pumpHome(t, (_) => cardsPage());
      await t.ensureVisible(find.text('2026-2').first);
      await t.tap(find.text('2026-2').first);
      await settleReal(t);
      await tapKey(t, 'series-transfer');
      await t.tap(find.byType(DropdownButtonFormField<String>));
      await settleReal(t, 4);
      await t.tap(find.textContaining('sub1@jt').last);
      await settleReal(t, 4);
      await t.enterText(find.byKey(const ValueKey('transfer-count')), '3');
      await settleReal(t, 2);
      Future<void> press() async {
        await tapText(t, 'نقل', 2);
        await tapText(t, 'تأكيد نقل 3 كارتات', 10);
        await t.pump(const Duration(seconds: 6));
        await settleReal(t, 2);
      }

      await press(); // لم يتأكّد ⇒ المعرّف يبقى
      await press(); // رفضٌ نهائيّ بالمعرّف نفسه ⇒ يتجدّد
      await press(); // قبولٌ بمعرّفٍ جديد
      final ids = [for (final x in srv.writesTo('/transfer')) x.$3['request_id']];
      expect(ids.length, 3);
      expect(ids[0], ids[1], reason: 'الملتبس يُعاد بالمعرّف نفسه');
      expect(ids[2], isNot(ids[1]), reason: 'بعد الحكم النهائيّ نيّةٌ جديدة');
      expect(srv.writesTo('/transfer').every((x) => x.$2 == _kB && x.$3['route_admin'] == 'jt:6836'), isTrue);
      expect(cardsToOpen(), isEmpty);
      await settleReal(t, 10);
      expect(t.takeException(), isNull);
      await down(t);
    });

    for (final (label, flag) in [('المفتاح مطفأ', false), ('خادمٌ أقدم بلا الحقلين', null)]) {
      testWidgets('٤ ($label) شركةٌ لم يعلن خادمها الكتابة: للعرض بسببها كما كانت — لا «شراء كارتات» ولا «نقل»، ولا طلب كتابة', (t) async {
        await up(t);
        srv.b.cardsRouted = flag;
        await pumpHome(t, (_) => cardsPage(), w: 320, s: 1.2);
        expect(find.text(lockedLine('الجزيرة')), findsOneWidget, reason: 'السطر يقول السبب');
        expect(find.text(routedLine('الجزيرة')), findsNothing);
        expect(find.byKey(const ValueKey('cards-purchase-open')), findsNothing);
        await t.ensureVisible(find.text('2026-2').first);
        await t.tap(find.text('2026-2').first);
        await settleReal(t);
        expect(find.byKey(const ValueKey('series-transfer')), findsNothing, reason: 'لا زرّ نقل');
        expect(srv.writes, isEmpty);
        expect(cardsToOpen(), isEmpty);
        expect(t.takeException(), isNull);
        await down(t);
      });
    }

    testWidgets('٥ ايرث لنك غير المفتوحة: للعرض — لا تُسأل خيارات الشراء أصلاً (الخادم لا يوجّهها لغير الساس)', (t) async {
      await up(t, focus: _kEl);
      await pumpHome(t, (_) => cardsPage());
      expect(find.text(lockedLine('ايرث لنك')), findsOneWidget);
      expect(find.byKey(const ValueKey('cards-purchase-open')), findsNothing);
      expect(srv.keyed('/api/v2/cards/summary').toSet(), {_kEl});
      expect(srv.keyed('/api/v2/cards/purchase'), isEmpty, reason: 'لا طلب شراءٍ ولا خياراته لايرث لنك: ${srv.asked}');
      expect(srv.writes, isEmpty);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('٦ المفتاح أُطفئ بعد فتح القسم: نافذة النقل تقول سببها بلا زرّ؛ والشراء يردّه الخادم برسالته — لا شيء نُفّذ', (t) async {
      await up(t);
      await pumpHome(t, (_) => cardsPage());
      srv.b.cardsRouted = false;
      // النقل: قراءة المدى لا تعلن ⇒ السبب مكان الحقول
      await t.ensureVisible(find.text('2026-2').first);
      await t.tap(find.text('2026-2').first);
      await settleReal(t);
      await tapKey(t, 'series-transfer');
      expect(find.text('نقل كارتات هذه الشركة من صفحتها الآن — افتحها وحدها من «شركاتي»'), findsOneWidget);
      expect(find.byKey(const ValueKey('transfer-count')), findsNothing);
      expect(find.text('نقل').hitTestable(), findsNothing);
      Navigator.of(t.element(find.byType(DesignSheet).last)).pop();
      await settleReal(t, 6);
      // الشراء: النافذة فُتحت بخياراتٍ أعلنت ⇒ الخادم يرفض برسالته
      await tapKey(t, 'cards-purchase-open');
      await tapKey(t, 'purchase-value-5000', 2);
      await t.enterText(find.byKey(const ValueKey('purchase-qty')), '1');
      await settleReal(t, 2);
      await tapText(t, 'شراء', 2);
      await tapText(t, 'تأكيد الشراء — IQD 5,000', 10);
      expect(find.text(_cardsOff), findsWidgets, reason: 'نصّ الخادم كما هو');
      expect(srv.writesTo('/api/v2/cards/purchase').single.$2, _kB);
      expect(srv.b.balance, 250000, reason: 'لا شيء خُصم');
      expect(srv.writesTo('/transfer'), isEmpty);
      await t.pump(const Duration(seconds: 6));
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('٧ معرّفٌ لا يطابق شركة الطلب: الخادم يرفض النقل والشراء قبل أيّ تنفيذ (نافذةٌ قُرئت لشركةٍ لا تكتب على أخرى)', (t) async {
      await up(t);
      // قراءاتها تعلن معرّف شركةٍ أخرى (كأنّها قُرئت لغيرها) ⇒ يعود في الجسم فيرفضه خادمها
      srv.b.announceAdmin = 'supernet:12';
      await pumpHome(t, (_) => cardsPage());
      await tapKey(t, 'cards-purchase-open');
      await tapKey(t, 'purchase-value-5000', 2);
      await t.enterText(find.byKey(const ValueKey('purchase-qty')), '1');
      await settleReal(t, 2);
      await tapText(t, 'شراء', 2);
      await tapText(t, 'تأكيد الشراء — IQD 5,000', 10);
      final w = srv.writesTo('/api/v2/cards/purchase').single;
      expect((w.$2, w.$3['route_admin']), (_kB, 'supernet:12'));
      expect(find.textContaining('لم يُنفَّذ شيء'), findsWidgets);
      expect(srv.b.balance, 250000);
      expect(srv.open.balance, 250000);
      await t.pump(const Duration(seconds: 6));
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('٨ المفتوحة داخل «كل الشركات» كما كانت حرفاً: شراؤها ونقلها بلا مفتاح ولا معرّف — ولا سطر قفل', (t) async {
      await up(t, focus: _kOpen);
      await pumpHome(t, (_) => cardsPage());
      expect(find.text(lockedLine('سوبرنت')), findsNothing);
      await tapKey(t, 'cards-purchase-open');
      expect(find.text('cards.purchase_subtitle'.tr()), findsOneWidget, reason: 'عنوانها كما كان');
      await tapKey(t, 'purchase-value-5000', 2);
      await t.enterText(find.byKey(const ValueKey('purchase-qty')), '1');
      await settleReal(t, 2);
      await tapText(t, 'شراء', 2);
      await tapText(t, 'تأكيد الشراء — IQD 5,000', 10);
      final w = srv.writesTo('/api/v2/cards/purchase').single;
      expect(w.$2, isNull, reason: 'بلا مفتاح');
      expect(w.$3.containsKey('route_admin'), isFalse, reason: 'بلا معرّف');
      expect(srv.open.balance, 245000);
      expect(srv.b.balance, 250000, reason: 'رصيد الجزيرة لم يُمسّ');
      expect(srv.asked.where((a) => a.contains('/api/v2/cards') && !a.endsWith(' -')), isEmpty, reason: 'لا طلب كارتاتٍ بمفتاح: ${srv.asked}');
      expect(dropped, isEmpty);
      await t.pump(const Duration(seconds: 6));
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('٩ تبدّل الشريط: كارتات كلّ شركةٍ لها وحدها — ما أعلنته واحدةٌ لا يفتح زرّاً تحت اسم غيرها', (t) async {
      await up(t);
      srv.el.cardsRouted = false;
      await pumpHome(t, (_) => cardsPage());
      expect(find.byKey(const ValueKey('cards-purchase-open')), findsOneWidget);
      MergedMode.focus.value = _kEl;
      await settleReal(t, 10);
      expect(find.byKey(const ValueKey('cards-purchase-open')), findsNothing, reason: 'زرّ الجزيرة لا يبقى تحت ايرث لنك');
      expect(find.text(lockedLine('ايرث لنك')), findsOneWidget);
      MergedMode.focus.value = _kB;
      await settleReal(t, 10);
      expect(find.byKey(const ValueKey('cards-purchase-open')), findsOneWidget);
      expect(find.text(routedLine('الجزيرة')), findsOneWidget);
      expect(srv.writes, isEmpty);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('١٠ موظّفٌ بصفحاته: كارتات صفحةٍ ليست صفحته الحاليّة للعرض ولو أعلن خادمها — لا شراء ولا نقل', (t) async {
      await up(t, focus: null);
      final origEmp = MergedMode.fetchEmployeeRaw;
      addTearDown(() {
        MergedMode.fetchEmployeeRaw = origEmp;
        PermissionsService.debugReset();
      });
      PermissionsService.debugSet(isEmployee: true, permissions: {'cards.view': true, 'subscribers.view': true});
      MergedMode.reset();
      MergedMode.fetchEmployeeRaw = () async => {
            'success': true,
            'routing': true,
            'writes': true,
            'companies': [
              {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0,
                'employee_id': 11, 'current': true, 'primary': true, 'writes': true, 'permissions': {'cards.view': true}},
              {'key': _kB, 'code': 'jt', 'username': 'u9', 'name': 'الجزيرة', 'status': 'ok', 'admin_id': 'jt:6836', 'ns': 'j', 'currency': 'IQD', 'color_index': 1,
                'employee_id': 13, 'current': false, 'primary': false, 'writes': false, 'permissions': {'cards.view': true}},
            ],
          };
      expect(await t.runAsync(() => MergedMode.enter()), isTrue);
      expect(MergedMode.employeeSession, isTrue);
      MergedMode.focus.value = _kB;
      dropped.clear();
      await pumpHome(t, (_) => cardsPage());
      expect(srv.keyed('/api/v2/cards/summary').toSet(), {_kB});
      expect(find.byKey(const ValueKey('cards-purchase-open')), findsNothing);
      expect(srv.keyed('/api/v2/cards/purchase'), isEmpty, reason: 'لا تُسأل خيارات الشراء لصفحةٍ لا يُكتب عليها من هنا: ${srv.asked}');
      await t.ensureVisible(find.text('2026-2').first);
      await t.tap(find.text('2026-2').first);
      await settleReal(t);
      expect(find.byKey(const ValueKey('series-transfer')), findsNothing);
      expect(srv.writes, isEmpty);
      expect(t.takeException(), isNull);
      await down(t);
    });
  });

  group('«تفعيل الآن» / «تسديد الآن»', () {
    Future<void> openRequest(WidgetTester t, String name) async {
      final tile = find.textContaining(name);
      expect(tile, findsWidgets, reason: 'الطلب ظاهر: ${srv.asked}');
      await t.ensureVisible(tile.first);
      await t.tap(tile.first);
      await settleReal(t, 10);
    }

    for (final (w, s) in [(320.0, 1.2), (390.0, 1.0)]) {
      testWidgets('١١ @$w ×$s طلب شركةٍ غير المفتوحة يعلن خادمها التنفيذ: الفحص و«تفعيل الآن» بمفتاحها، والتأكيد يسمّيها ⇒ «تمّ التنفيذ»', (t) async {
        await up(t);
        srv.b.exec = true;
        await pumpHome(t, (_) => RenewRequestsScreen.mergedPage(), w: w, s: s);
        await openRequest(t, 'مشترك الجزيرة');
        expect(srv.keyed('$_renew/41/precheck'), [_kB], reason: 'الفحص بمفتاحها');
        expect(find.byKey(const ValueKey('renew-exec-check')), findsOneWidget);
        expect(find.byKey(const ValueKey('renew-accept')), findsNothing, reason: '«تفعيل الآن» مكان «قبول»');
        noClipIn(find.byType(DesignSheet), 'نافذة الطلب @$w ×$s');
        await snap(t, 'renew_exec_${w.toInt()}');
        await tapKey(t, 'renew-exec');
        final confirm = find.byKey(const ValueKey('renew-exec-confirm'));
        expect(confirm, findsOneWidget);
        expect(find.descendant(of: confirm, matching: find.text('الشركة')), findsOneWidget);
        expect(find.descendant(of: confirm, matching: find.text('الجزيرة')), findsOneWidget, reason: 'تأكيد المال يسمّي شركة الطلب');
        noClipIn(confirm, 'التأكيد @$w ×$s');
        await snap(t, 'renew_exec_confirm_${w.toInt()}');
        expect(srv.writes, isEmpty, reason: 'لا شيء قبل «نعم»');
        await tapKey(t, 'renew-exec-yes', 12);
        final ws = srv.writesTo('/execute');
        expect(ws.map((x) => (x.$1, x.$2)).toList(), [('POST $_renew/41/execute', _kB)]);
        expect(ws.single.$3['expect'], {'method': 'credit', 'remaining': 1, 'price': 35000, 'force': false, 'pay_type': 'cash', 'via': 'zaincash', 'fee': 0});
        expect(find.byKey(const ValueKey('renew-exec-done')), findsOneWidget);
        expect(srv.b.requests.first['status'], 'done');
        expect(srv.open.requests.single['status'], 'pending', reason: 'طلب المفتوحة لم يُمسّ');
        expect(srv.asked.where((a) => a.contains('/api/v2/portal/renew-') && a.endsWith(' -') && !a.startsWith('GET')), isEmpty,
            reason: 'لا كتابة طلباتٍ للمفتوحة: ${srv.asked}');
        expect(dropped, [_kB], reason: 'فُعّل مشتركها ⇒ قائمة شركتها تُقرأ من جديد');
        await settleReal(t, 10);
        expect(t.takeException(), isNull);
        await down(t);
      });
    }

    testWidgets('١٢ «تسديد الآن» لطلب دين شركةٍ غير المفتوحة: الفحص والتسديد بمفتاحها والتأكيد يسمّيها', (t) async {
      await up(t);
      srv.b.exec = true;
      await pumpHome(t, (_) => RenewRequestsScreen.mergedPage());
      await openRequest(t, 'مدين الجزيرة');
      expect(srv.keyed('$_renew/42/precheck'), [_kB]);
      await tapKey(t, 'renew-exec');
      final confirm = find.byKey(const ValueKey('renew-exec-confirm'));
      expect(find.descendant(of: confirm, matching: find.text('الجزيرة')), findsOneWidget);
      await tapKey(t, 'renew-exec-yes', 12);
      final ws = srv.writesTo('/execute');
      expect(ws.map((x) => (x.$1, x.$2)).toList(), [('POST $_renew/42/execute', _kB)]);
      expect(ws.single.$3['expect'], {'method': 'pay', 'amount': 25000, 'pay_all': false, 'via': 'zaincash'});
      expect(find.byKey(const ValueKey('renew-exec-done')), findsOneWidget);
      await settleReal(t, 10);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('١٢ب طلبٌ بالآجل لشركةٍ غير المفتوحة: «موعد التسديد» يُقرأ بمفتاحها، ويُضبط بعد «تمّ» وحده بمفتاحها ومرجع نافذة مشتركها', (t) async {
      await up(t);
      srv.b.exec = true;
      srv.b.requests = [_req(43, 'pending', name: 'آجل الجزيرة', pay: 'credit', dueDays: 3)];
      await pumpHome(t, (_) => RenewRequestsScreen.mergedPage());
      await openRequest(t, 'آجل الجزيرة');
      expect(srv.keyed('/api/v2/debt-cutoff/due/sub'), [_kB], reason: 'موعدها يُقرأ لشركة الطلب: ${srv.asked}');
      expect(find.byKey(const ValueKey('renew-exec-due-chosen')), findsOneWidget, reason: 'اختيار المشترك مختارٌ سلفاً');
      await tapKey(t, 'renew-exec');
      final confirm = find.byKey(const ValueKey('renew-exec-confirm'));
      expect(find.descendant(of: confirm, matching: find.text('الجزيرة')), findsOneWidget);
      expect(find.descendant(of: confirm, matching: find.textContaining('2026/12/17')), findsOneWidget, reason: 'سطر موعد التسديد بالتأكيد');
      expect(srv.writes, isEmpty, reason: 'لا شيء قبل «نعم»');
      await tapKey(t, 'renew-exec-yes', 14);
      expect(srv.writes.map((x) => (x.$1, x.$2)).toList(), [
        ('POST $_renew/43/execute', _kB),
        ('POST /api/v2/debt-cutoff/due', _kB),
      ], reason: 'التنفيذ ثمّ الموعد — كلاهما بمفتاحها');
      final due = srv.writesTo('/api/v2/debt-cutoff/due').single.$3;
      expect([due['idx'], due['username'], due['due_date'], due['mode']], ['43', 'user43', '2026-12-17', 'disable']);
      expect(srv.refs['POST /api/v2/debt-cutoff/due'], 'r_${'b' * 22}', reason: 'الضبط بمرجع نافذة مشترك شركتها');
      expect(srv.keyed('/api/v2/subscribers/43'), [_kB], reason: 'نافذة المشترك (تسكّ المرجع) بمفتاحها');
      // موعد التسديد لا يُقرأ ولا يُضبط للمفتوحة (علامات قائمتها تُحدَّث لها صراحةً بعد أيّ ضبط كما كانت — debt-cutoff/manual بلا مفتاح)
      expect(srv.asked.where((a) => a.contains('/api/v2/debt-cutoff/due') && a.endsWith(' -')), isEmpty, reason: 'لا موعد للمفتوحة: ${srv.asked}');
      expect(srv.writes.where((w) => w.$2 == null), isEmpty, reason: 'لا كتابة للمفتوحة: ${srv.writes}');
      await settleReal(t, 10);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('١٣ خادمها لا يعلن التنفيذ (المفتاح مطفأ): الأزرار كما كانت — «قبول» بمفتاحها، ولا فحص ولا تنفيذ', (t) async {
      await up(t);
      await pumpHome(t, (_) => RenewRequestsScreen.mergedPage());
      await openRequest(t, 'مشترك الجزيرة');
      expect(find.byKey(const ValueKey('renew-exec')), findsNothing);
      expect(find.byKey(const ValueKey('renew-exec-check')), findsNothing);
      expect(srv.keyed('/precheck'), isEmpty, reason: 'لا فحص بلا إعلان: ${srv.asked}');
      await tapKey(t, 'renew-accept', 10);
      expect(srv.writes.map((x) => (x.$1, x.$2)).toList(), [('POST $_renew/41/accept', _kB)]);
      expect(srv.writesTo('/execute'), isEmpty);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('١٤ الشركة المُضافة: لا «تفعيل الآن» من هنا (خادمها لا يعلنه ولا يوجّهه) — الأزرار كما كانت، ولا فحص', (t) async {
      await up(t, focus: _kKit);
      await pumpHome(t, (_) => RenewRequestsScreen.mergedPage());
      await openRequest(t, 'مشترك نبض');
      expect(find.byKey(const ValueKey('renew-exec')), findsNothing);
      expect(find.byKey(const ValueKey('renew-accept')), findsOneWidget);
      expect(srv.keyed('/precheck'), isEmpty);
      expect(srv.writes, isEmpty);
      expect(t.takeException(), isNull);
      await down(t);
    });

    for (final code in ['RX_ROUTED_OFF', 'RENEW_ROUTED_OFF', 'COMPANY_ROUTE_NOT_ALLOWED', 'EXEC_MERGED_EMPLOYEE']) {
      testWidgets('١٥ ($code) أعلن ثمّ ردّ الفحص «ليس من هنا الآن»: تعود الأزرار كما كانت بلا خطأٍ ظاهر — ولا تنفيذ', (t) async {
        await up(t);
        srv.b.exec = true;
        srv.b.precheck = (409, {'success': false, 'code': code, 'message': code == 'RX_ROUTED_OFF' ? _rxOff : 'من صفحتها'});
        await pumpHome(t, (_) => RenewRequestsScreen.mergedPage());
        await openRequest(t, 'مشترك الجزيرة');
        expect(srv.keyed('$_renew/41/precheck'), [_kB]);
        expect(find.byKey(const ValueKey('renew-exec')), findsNothing);
        expect(find.byKey(const ValueKey('renew-accept')), findsOneWidget, reason: 'الأزرار كما كانت');
        // بلا خطأٍ ظاهر: لا لوحة فحصٍ ولا «أعد الفحص» ولا نصّ الرفض — «ليس من هنا الآن» ليس عطلاً يُعرض
        expect(find.byKey(const ValueKey('renew-exec-check')), findsNothing);
        expect(find.byKey(const ValueKey('renew-exec-recheck')), findsNothing, reason: 'لا «أعد الفحص» لما لا يُنفَّذ من هنا');
        expect(find.text(_rxOff), findsNothing);
        expect(find.text('من صفحتها'), findsNothing);
        expect(srv.writes, isEmpty);
        expect(t.takeException(), isNull);
        await down(t);
      });
    }

    for (final code in ['COMPANY_SESSION_EXPIRED', 'COMPANY_UPSTREAM_UNAVAILABLE']) {
      testWidgets('١٦ ($code) التنفيذ الموجَّه لا يُعرف أثره ⇒ «لم يتأكّد» لا «فشل» — ولا إعادة تلقائيّة', (t) async {
        await up(t);
        srv.b.exec = true;
        srv.b.execReplies = [
          (409, {'success': false, 'code': code, 'message': 'تعذّر التأكّد من تنفيذ العمليّة — راجع صفحة المشترك قبل أن تعيد'}),
        ];
        await pumpHome(t, (_) => RenewRequestsScreen.mergedPage());
        await openRequest(t, 'مشترك الجزيرة');
        await tapKey(t, 'renew-exec');
        await tapKey(t, 'renew-exec-yes', 12);
        expect(srv.writesTo('/execute').length, 1, reason: 'مرّةٌ واحدة — لا إعادة تلقائيّة');
        expect(find.byKey(const ValueKey('renew-exec-unknown')), findsOneWidget, reason: 'لوحة «لم يتأكّد»');
        expect(find.text('لم يتأكّد التفعيل'), findsOneWidget, reason: 'غير المحسوم يُقال كما هو');
        expect(find.byKey(const ValueKey('renew-exec-done')), findsNothing, reason: 'ليس «تمّ»');
        expect(find.byKey(const ValueKey('renew-exec-open-subscriber')), findsOneWidget, reason: '«صفحة المشترك» أوّلاً');
        expect(find.byKey(const ValueKey('renew-exec')), findsNothing, reason: 'لا زرّ تنفيذٍ ثانٍ فوق نتيجةٍ لم تُحسم');
        await settleReal(t, 10);
        expect(t.takeException(), isNull);
        await down(t);
      });
    }

    testWidgets('١٧ ايرث لنك غير المفتوحة يعلن خادمها التنفيذ: «تفعيل الآن» بمفتاحها هي', (t) async {
      await up(t, focus: _kEl);
      srv.el.exec = true;
      await pumpHome(t, (_) => RenewRequestsScreen.mergedPage());
      await openRequest(t, 'مشترك ايرث');
      expect(srv.keyed('$_renew/61/precheck'), [_kEl]);
      await tapKey(t, 'renew-exec');
      expect(find.descendant(of: find.byKey(const ValueKey('renew-exec-confirm')), matching: find.text('ايرث لنك')), findsOneWidget);
      await tapKey(t, 'renew-exec-yes', 12);
      expect(srv.writesTo('/execute').map((x) => (x.$1, x.$2)).toList(), [('POST $_renew/61/execute', _kEl)]);
      await settleReal(t, 10);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('١٨ قراراتها للعرض (renew_routed مطفأ) ⇒ لا تنفيذ ولو أعلنه الإعداد — النافذة للعرض بسببها', (t) async {
      await up(t);
      srv.b.exec = true;
      srv.b.renewRouted = false;
      await pumpHome(t, (_) => RenewRequestsScreen.mergedPage());
      await openRequest(t, 'مشترك الجزيرة');
      expect(find.byKey(const ValueKey('renew-exec')), findsNothing);
      expect(find.byKey(const ValueKey('renew-accept')), findsNothing);
      expect(srv.keyed('/precheck'), isEmpty, reason: 'لا فحص لنافذةٍ للعرض: ${srv.asked}');
      expect(srv.writes, isEmpty);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('١٩ المفتوحة داخل «كل الشركات» كما كانت حرفاً: فحصها وتنفيذها بلا مفتاح، وتأكيدها بلا سطر «الشركة»', (t) async {
      await up(t, focus: _kOpen);
      srv.open.exec = true;
      await t.runAsync(() => RenewRequestsState.ensureFresh(force: true));
      await pumpHome(t, (_) => RenewRequestsScreen.mergedPage());
      await openRequest(t, 'مشترك سوبرنت');
      expect(srv.keyed('$_renew/5/precheck'), ['-']);
      await tapKey(t, 'renew-exec');
      final confirm = find.byKey(const ValueKey('renew-exec-confirm'));
      expect(find.descendant(of: confirm, matching: find.text('الشركة')), findsNothing);
      await tapKey(t, 'renew-exec-yes', 12);
      expect(srv.writesTo('/execute').map((x) => (x.$1, x.$2)).toList(), [('POST $_renew/5/execute', null)]);
      expect(dropped, isEmpty);
      await settleReal(t, 10);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('٢٠ جرس «كل الشركات»: إعلان التنفيذ يُقرأ لكلّ شركةٍ بمفتاحها — ولا يُعلن للمُضافة ولا لمن لم يعلن خادمها', (t) async {
      await up(t, focus: null);
      srv.b.exec = true;
      srv.kit.exec = false;
      await t.runAsync(() => MergedBell.ensureFresh(force: true));
      final parts = {for (final p in MergedBell.renew) p.company.key: p};
      expect(parts[_kB]?.exec, isTrue, reason: 'الجزيرة أعلنت');
      expect(parts[_kEl]?.exec, isFalse, reason: 'ايرث لنك لم تعلن');
      expect(parts[_kKit]?.exec, isFalse, reason: 'المُضافة لا تعلن');
      expect(srv.keyed('/api/v2/portal/renew-settings').toSet().containsAll({_kB, _kEl, _kKit}), isTrue, reason: 'إعداد كلٍّ بمفتاحها');
      await down(t);
    });
  });

  test('الفحص الثابت: كلّ نداءٍ لطلبات التفعيل في نافذة الطلب يمرّ بشركتها (الغلاف المراجَع) — لا نداء عارٍ يتبع الشريط', () {
    final src = File('lib/screens/renew/renew_widgets.dart').readAsStringSync();
    // غلاف شركة النافذة كما رُوجع: المفتوحة صراحةً، أو مفتاح الطلب، أو كما كان خارج الوضع
    expect(
        src.contains('return widget.openCompany ? CompanyRoute.runOpen(f) : key != null ? CompanyRoute.pin(key, f) : f();'), isTrue,
        reason: 'تعريف _route تغيّر — راجعه');
    final calls = RegExp(r'RenewRequestsApi\.(precheck|execute|act)\(').allMatches(src).toList();
    expect(calls.map((m) => m.group(1)).toSet(), {'precheck', 'execute', 'act'});
    for (final m in calls) {
      final before = src.substring(m.start - 40 < 0 ? 0 : m.start - 40, m.start);
      final ok = before.contains('_route(() => ') || before.contains('act() => ');
      expect(ok, isTrue, reason: 'نداء ${m.group(0)} بلا غلاف شركة النافذة: «…$before»');
    }
    // و«قبول/رفض/تمّ» المعرَّفة محلّيّاً تُنفَّذ بالغلاف نفسه
    expect(src.contains('widget.openCompany ? CompanyRoute.runOpen(act) : key != null ? CompanyRoute.pin(key, act) : act()'), isTrue);
  });
}
