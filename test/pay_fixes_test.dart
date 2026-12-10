import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/employees_api.dart';
import 'package:rad_mysvcs/api/pay_fixes_api.dart';
import 'package:rad_mysvcs/api/payment_voids_api.dart';
import 'package:rad_mysvcs/api/reports_api.dart';
import 'package:rad_mysvcs/api/settlements_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/reports/v2/activity_log_v2_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/activity_log_view.dart';
import 'package:rad_mysvcs/screens/reports/widgets/action_labels.dart';
import 'package:rad_mysvcs/screens/reports/widgets/report_log_tile.dart';
import 'package:rad_mysvcs/screens/settlements/settle_widgets.dart';
import 'package:rad_mysvcs/screens/settlements/settlements_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/movements_sheet.dart';
import 'package:rad_mysvcs/widgets/payment_void_bits.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «تصحيح الدفع» بالتطبيق (١٠ ديسمبر ٢٠٢٦ — المالك: «يفعلون عن خطأ نقدي وبعدين يريد يلغيها المدير ويرجع يضيف عليها دين»؛
/// الخادم d48c09a6، والموقع 23c404ef).
///   • النموذج: الحال وزرّ السطر (يفتح · مقفل «لا صلاحيّة» · لا شيء)، والمصحَّح بلا زرّ، وما لم يكتمل يُفتح ليُحسم.
///   • النداءات للشركة المفتوحة صراحةً، وما يُرسل: رقم التفعيل والاتّجاه وما عُرض (النقد والمشترك) — والمدفوع للجزئيّ وحده.
///   • سجل حركات المشترك: الزرّ على التفعيل النقديّ وحده (لا غير النقديّ ولا المزامَن من الساس ولا التمديد)، ثمّ «كلّه دين» أو «جزئي»،
///     وسطر التصحيح باسمه، والتفعيل بشارته بلا زرّ.
///   • نتيجةٌ لم يؤكّدها الساس تُحسم من النافذة نفسها.
///   • الموظّف بلا صلاحيّة: الزرّ بمكانه مقفلاً؛ والميزة مطفأة ⇒ لا زرّ ولا شارة.
///   • تسوية الحساب وسجلّ الحركات (الشكل الموحّد): الزرّ على التفعيل النقديّ، وحركة التصحيح باسمها وبسالبها.
class _PfServer implements HttpClientAdapter {
  _PfServer(this.inner);
  final HttpClientAdapter inner;

  bool enabled = true;
  bool canFix = true;
  bool ownOnly = false;
  bool statusFails = false;

  /// قيود التصحيح بأرقام سطور التفعيل.
  final fixes = <int, Map<String, dynamic>>{};

  /// الردّ القادم للتصحيح/الحسم: (status, body) — null ⇒ نجاح.
  (int, Map<String, dynamic>)? nextRun;
  (int, Map<String, dynamic>)? nextResolve;

  final statusCalls = <List<int>>[];
  final previews = <int>[];
  final posts = <(String, Map<String, dynamic>)>[];
  final seen = <RequestOptions>[];
  int statementGets = 0;
  int currentGets = 0;
  int activityGets = 0;
  int expected = 950000;

  /// التفعيلات كما يقرؤها الخادم من سطورها.
  final acts = <int, Map<String, dynamic>>{
    880100: {
      'subscriber': 'ali.kareem', 'idx': '132076', 'kind': 'cash', 'price': 40000, 'cash': 40000,
      'recorder': {'employee_id': 3, 'username': 'hussein'}, 'at': '2026-12-09T10:00:00Z',
    },
    880050: {
      'subscriber': 'ali.kareem', 'idx': '132076', 'kind': 'partial', 'price': 40000, 'cash': 25000,
      'recorder': {'employee_id': null, 'username': null}, 'at': '2026-12-01T09:00:00Z',
    },
    770700: {
      'subscriber': 'omar.fiber', 'idx': '140001', 'kind': 'cash', 'price': 31000, 'cash': 31000,
      'recorder': {'employee_id': null, 'username': null}, 'at': '2026-12-09T07:00:00Z',
    },
  };

  List<Map<String, dynamic>> statement = [
    {
      'id': 880100, 'created_at': '2026-12-09T10:00:00Z', 'action_type': 'SUBSCRIBER_ACTIVATE',
      'description': 'تفعيل مشترك نقدي — FTTH 50', 'amount': 40000, 'balance_after': 0, 'admin_name': 'hussein',
    },
    {
      'id': 880090, 'created_at': '2026-12-05T10:00:00Z', 'action_type': 'SUBSCRIBER_ACTIVATE',
      'description': 'تفعيل مشترك غير نقدي — FTTH 50', 'amount': 40000, 'balance_after': -40000, 'admin_name': 'mahdi',
    },
    {
      'id': 880080, 'created_at': '2026-12-04T10:00:00Z', 'action_type': 'SUBSCRIBER_ACTIVATE',
      'description': 'تفعيل (من الساس)', 'amount': 0, 'from_sas': true, 'admin_name': 'sas',
    },
    {
      'id': 880070, 'created_at': '2026-12-03T10:00:00Z', 'action_type': 'SUBSCRIBER_EXTEND',
      'description': 'تمديد يوم', 'amount': 0, 'admin_name': 'mahdi',
    },
    {
      'id': 880050, 'created_at': '2026-12-01T09:00:00Z', 'action_type': 'SUBSCRIBER_ACTIVATE',
      'description': 'تفعيل مشترك نقدي جزئي — المدفوع 25,000 د.ع', 'amount': 25000, 'balance_after': -15000, 'admin_name': 'mahdi',
    },
  ];

  List<Map<String, dynamic>> moves = [
    {
      'source': 'activity', 'id': 770800, 'kind': 'debt_payment', 'direction': 'in', 'amount': 35000,
      'created_at': '2026-12-09T13:40:00Z', 'subscriber': 'sara.net', 'employee_id': null, 'payment_activity_id': 770800,
    },
    {
      'source': 'activity', 'id': 770700, 'kind': 'cash_activation', 'direction': 'in', 'amount': 31000,
      'created_at': '2026-12-09T07:00:00Z', 'subscriber': 'omar.fiber', 'package_name': 'Fiber 50', 'employee_id': null,
    },
    {
      'source': 'expense', 'id': 55, 'kind': 'expense', 'direction': 'out', 'amount': 50000,
      'created_at': '2026-12-08T05:00:00Z', 'description': 'وقود المولّدة', 'employee_id': null,
    },
  ];

  /// «سجلّ الحركات» (الشكل الموحّد) — /api/activities.
  List<Map<String, dynamic>> activities = [
    _act(880100, 'SUBSCRIBER_ACTIVATE', 'تفعيل مشترك نقدي — FTTH 50', '2026-12-10 10:00:00', money: 40000, user: 'ali.kareem'),
    _act(880090, 'SUBSCRIBER_ACTIVATE', 'تفعيل مشترك غير نقدي — FTTH 50', '2026-12-10 09:00:00', money: 40000, user: 'ali.kareem'),
    _act(880060, 'DEBT_PAY', 'تسديد دين', '2026-12-10 08:00:00', money: 20000, user: 'sara.net', balance: -5000),
  ];

  static Map<String, dynamic> _act(int id, String type, String desc, String at,
          {num? money, String? user, num? balance, Map<String, dynamic> extra = const {}}) =>
      {
        'id': id,
        'action_type': type,
        'action_description': desc,
        'admin_username': 'admin@sup',
        'user_username': user,
        'user_firstname': 'علي',
        'user_lastname': 'كريم',
        'created_at': at,
        'from_sas': 0,
        if (money != null) 'money_amount': '$money.00',
        if (balance != null) 'balance_after': '$balance.00',
        'action_data': '{}',
        ...extra,
      };

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  Map<String, dynamic> _item(int activationId, {required String to, required num amount, String status = 'done'}) {
    final a = acts[activationId]!;
    final cash = a['cash'] as num;
    return {
      'fix_id': 20 + fixes.length,
      'activation_id': activationId,
      'status': status,
      'from': a['kind'],
      'to': to,
      'cash_before': cash,
      'cash_after': cash - amount,
      'amount': amount,
      'by': 'mahdi',
      'by_employee_id': null,
      'reason': null,
      'at': '2026-12-10T12:00:00Z',
    };
  }

  /// ما يفعله الخادم بعد تصحيحٍ تمّ: القيد، وسطرٌ مقابل بوقته في الكشف والصندوق والسجلّ.
  void applyFix(int id, {String to = 'debt', num paid = 0}) {
    final a = acts[id]!;
    final cash = a['cash'] as num;
    final amount = to == 'partial' ? cash - paid : cash;
    fixes[id] = _item(id, to: to, amount: amount);
    expected -= amount.toInt();
    final sub = a['subscriber'] as String;
    final rid = 990000 + fixes.length;
    final desc = 'تصحيح دفع تفعيل ${amount.toInt()} د.ع للمشترك $sub (نقدي ⇒ ${to == 'partial' ? 'جزئي' : 'دين'}) — صحّحه المدير mahdi';
    statement = [
      {
        'id': rid, 'created_at': '2026-12-10T12:00:00Z', 'action_type': 'BALANCE_DEDUCT', 'description': desc, 'amount': -amount,
        'balance_after': -amount, 'admin_name': 'hussein', 'pay_fix': true, 'pay_fix_of': id, 'pay_fix_to': to,
      },
      ...statement,
    ];
    moves = [
      {
        'source': 'activity', 'id': rid, 'kind': 'debt_payment_void', 'direction': 'out', 'amount': amount,
        'created_at': '2026-12-10T12:00:00Z', 'subscriber': sub, 'employee_id': null, 'pay_fix': true, 'description': desc,
      },
      ...moves,
    ];
    activities = [
      _act(rid, 'BALANCE_DEDUCT', desc, '2026-12-10 12:00:00', money: -amount, user: sub,
          extra: {'pay_fix': true, 'pay_void': true, 'pay_fix_of': id, 'voided_by': 'mahdi', 'voided_by_employee_id': null}),
      ...activities,
    ];
  }

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final get = o.method.toUpperCase() == 'GET';
    final p = o.path;

    if (p.startsWith('/api/v2/pay-fixes')) seen.add(o);

    if (get && p == '/api/v2/pay-fixes/status') {
      final ids = (o.queryParameters['ids'] ?? '').toString().split(',').map(int.tryParse).whereType<int>().toList();
      statusCalls.add(ids);
      if (statusFails) return _json(500, {'success': false, 'message': 'خطأ'});
      return _json(200, {
        'success': true,
        'enabled': enabled,
        'can_fix': enabled && canFix,
        'own_only': ownOnly,
        'items': [
          for (final id in ids)
            if (fixes[id] != null) fixes[id],
        ],
      });
    }
    final pm = RegExp(r'^/api/v2/pay-fixes/preview/(\d+)$').firstMatch(p);
    if (get && pm != null) {
      final id = int.parse(pm.group(1)!);
      previews.add(id);
      final a = acts[id];
      if (a == null) return _json(404, {'success': false, 'code': 'ACTIVATION_NOT_FOUND', 'message': 'التفعيل غير موجود في هذه الصفحة'});
      final f = fixes[id];
      final done = f != null && f['status'] == 'done';
      final denied = !canFix;
      return _json(200, {
        'success': true,
        'data': {
          'activation': {'id': id, ...a},
          'can_fix': !done && !denied,
          if (done) 'blocked': {'code': 'ALREADY_FIXED', 'message': 'هذا التفعيل صُحّح سابقاً'},
          if (!done && denied) 'blocked': {'code': 'PERMISSION_DENIED', 'message': 'ليس لديك صلاحيّة تصحيح الدفع'},
          'fix': f,
          'settlement_number': id == 880050 ? 4 : null,
        },
      });
    }
    if (!get && p == '/api/v2/pay-fixes') {
      final body = Map<String, dynamic>.from((o.data as Map?) ?? const {});
      posts.add((p, body));
      final r = nextRun;
      nextRun = null;
      final id = body['activation_id'] as int;
      if (r != null) {
        if (r.$2['code'] == 'OUTCOME_UNKNOWN') {
          final cash = acts[id]!['cash'] as num;
          fixes[id] = {..._item(id, to: body['to'] as String, amount: cash - ((body['paid'] as num?) ?? 0), status: 'unknown'), 'fix_id': r.$2['fix_id']};
        }
        return _json(r.$1, r.$2);
      }
      applyFix(id, to: body['to'] as String, paid: (body['paid'] as num?) ?? 0);
      return _json(200, {'success': true, 'data': fixes[id]});
    }
    final rm = RegExp(r'^/api/v2/pay-fixes/(\d+)/resolve$').firstMatch(p);
    if (!get && rm != null) {
      final body = Map<String, dynamic>.from((o.data as Map?) ?? const {});
      posts.add((p, body));
      final r = nextResolve;
      nextResolve = null;
      if (r != null) return _json(r.$1, r.$2);
      final fixId = int.parse(rm.group(1)!);
      final entry = fixes.entries.firstWhere((e) => e.value['fix_id'] == fixId);
      if (body['applied'] == true) {
        final to = entry.value['to'] as String;
        final cash = acts[entry.key]!['cash'] as num;
        fixes.remove(entry.key);
        applyFix(entry.key, to: to, paid: cash - (entry.value['amount'] as num));
        return _json(200, {'success': true, 'data': fixes[entry.key]});
      }
      fixes.remove(entry.key);
      return _json(200, {'success': true, 'data': {'fix_id': fixId, 'activation_id': entry.key, 'status': 'released'}});
    }

    // ── كشف المشترك ──
    if (get && p == '/api/reports/account-statement') {
      statementGets += 1;
      return _json(200, {'success': true, 'data': {'subscriber': {'username': 'ali.kareem'}, 'transactions': statement}});
    }

    // ── تسوية الحساب ──
    if (get && p == '/api/v2/settlements/current') {
      currentGets += 1;
      return _json(200, {
        'success': true,
        'data': {
          'started': true,
          'head': {'id': 3, 'kind': 'settlement', 'number': 3, 'status': 'active', 'cut_at': '2026-12-01T12:51:00Z'},
          'period': {'start_at': '2026-12-01T12:51:00Z'},
          'cut': {'head_id': 3, 'activity_id': 999999, 'expense_id': 99},
          'totals': {
            'opening_balance': 0,
            'cash_activations': {'sum': 310000, 'count': 10},
            'debt_payments': {'sum': expected - 310000 + 390000, 'count': 24},
            'cash_in': expected + 390000,
            'expenses': {'sum': 390000, 'count': 8},
            'new_debts': {'sum': 60000, 'count': 1},
            'expected_amount': expected,
          },
          'collectors': const [],
          'can_settle': true,
          'can_void': true,
        },
      });
    }
    if (get && p == '/api/v2/settlements/movements') {
      return _json(200, {'success': true, 'data': {'items': moves, 'has_more': false}});
    }
    if (get && p == '/api/v2/settlements') {
      return _json(200, {'success': true, 'data': {'items': const [], 'total': 0}});
    }

    // ── «سجلّ الحركات» ──
    if (get && p == '/api/activities') {
      activityGets += 1;
      final limit = int.tryParse('${o.queryParameters['limit']}') ?? 100;
      final page = int.tryParse('${o.queryParameters['page'] ?? 1}') ?? 1;
      return _json(200, {
        'success': true,
        'data': activities.skip((page - 1) * limit).take(limit).toList(),
        'pagination': {'total': activities.length, 'page': page, 'limit': limit},
      });
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

/// أضيق هاتفٍ ندعمه — لا فيض ولا كرت يكبر.
const _narrow = VisualDevice('_320', Size(320, 1100), 2);
const _narrowDark = VisualDevice('_320_dark', Size(320, 1100), 2, dark: true);

final _sub = Subscriber(idx: '132076', username: 'ali.kareem', firstname: 'علي', lastname: 'كريم');

/// نصٌّ بلا محارف العزل (bidi) — الأسماء والتواريخ معزولةٌ داخل الجمل.
Finder _plain(String text) =>
    find.byWidgetPredicate((w) => w is Text && (w.data ?? '').replaceAll(RegExp('[\u2066-\u2069]'), '') == text);

Finder _fixButtons() => find.byWidgetPredicate((w) => w is PaymentVoidRowButton && w.icon == LucideIcons.pencilLine300);

void main() {
  setUpAll(visualSetUpAll);

  group('النموذج', () {
    test('الحال: enabled منطقيّةٌ شرط، والقيود بأرقام سطور التفعيل، وما بلا رقمٍ يُسقط', () {
      expect(PayFixStatus.fromJson({'success': false, 'code': 'PERMISSION_DENIED'}), isNull, reason: 'رفضٌ ليس حالاً');
      expect(PayFixStatus.fromJson({'enabled': 'true'}), isNull);
      final off = PayFixStatus.fromJson({'enabled': false, 'can_fix': true})!;
      expect((off.enabled, off.canFix), (false, false), reason: 'مطفأة ⇒ لا شيء يحقّ');
      final st = PayFixStatus.fromJson({
        'success': true,
        'enabled': true,
        'can_fix': true,
        'own_only': true,
        'items': [
          {'fix_id': 4, 'activation_id': 880100, 'status': 'done', 'from': 'cash', 'to': 'partial', 'cash_before': 40000, 'cash_after': '15000', 'amount': '25000'},
          {'fix_id': 5, 'activation_id': 880050, 'status': 'unknown', 'to': 'debt', 'amount': 25000},
          {'activation_id': 1},
          'x',
        ],
      })!;
      expect(st.items.keys.toSet(), {880100, 880050});
      final done = st.of(880100)!;
      expect((done.isDone, done.toPartial, done.amount, done.cashAfter, done.from), (true, true, 25000, 15000, 'cash'));
      expect(st.ownOnly, isTrue);
      expect(st.actionFor(880100), PaymentVoidAction.none, reason: 'المصحَّح بلا زرّ — شارته تكفي');
      expect(st.actionFor(880050), PaymentVoidAction.open, reason: 'بانتظار حسم ⇒ يُفتح ليُحسم');
      expect(st.actionFor(880090), PaymentVoidAction.open);
      expect(st.actionFor(null), PaymentVoidAction.none);
      expect(st.actionFor(0), PaymentVoidAction.none);
      final noPerm = PayFixStatus.fromJson({'enabled': true, 'can_fix': false, 'items': st.items.values.map((v) => {
            'fix_id': v.fixId, 'activation_id': v.activationId, 'status': v.status, 'to': v.to, 'amount': v.amount,
          }).toList()})!;
      expect(noPerm.actionFor(880090), PaymentVoidAction.locked, reason: 'بلا صلاحيّة ⇒ مقفلٌ بمكانه');
      expect(noPerm.actionFor(880050), PaymentVoidAction.none, reason: 'قيدٌ لا يحسمه ⇒ شارته وحدها');
      expect(PayFixStatus.off.actionFor(880090), PaymentVoidAction.none);
    });

    test('المعاينة: النقد ومن سجّله ورقم التسوية — وبلا نقدٍ مقروء لا تصحيح، والمنع برسالة الخادم', () {
      final p = PayFixPreview.fromJson({
        'activation': {
          'id': 880100, 'subscriber': 'ali.kareem', 'at': '2026-12-09T10:00:00Z', 'kind': 'cash', 'price': '40000', 'cash': 40000,
          'recorder': {'employee_id': 3, 'username': 'hussein'},
        },
        'can_fix': true,
        'fix': null,
        'settlement_number': 4,
      })!;
      expect((p.activationId, p.cash, p.price, p.recorderEmployeeId, p.recorderUsername, p.settlementNumber, p.canFix, p.isPartial),
          (880100, 40000, 40000, 3, 'hussein', 4, true, false));
      expect(p.at!.toUtc(), DateTime.utc(2026, 12, 9, 10));
      final blocked = PayFixPreview.fromJson({
        'activation': {'id': 880090, 'subscriber': 'ali.kareem', 'kind': null, 'cash': null},
        'can_fix': false,
        'blocked': {'code': 'NOT_CASH', 'message': 'هذا التفعيل ليس نقديّاً'},
      })!;
      expect((blocked.canFix, blocked.blockedCode, blocked.blockedMessage), (false, 'NOT_CASH', 'هذا التفعيل ليس نقديّاً'));
      final noCash = PayFixPreview.fromJson({'activation': {'id': 1, 'cash': null}, 'can_fix': true})!;
      expect(noCash.canFix, isFalse, reason: 'مبلغٌ مجهول لا يُرسل');
      expect(PayFixPreview.fromJson({'activation': {}}), isNull);
      expect(PayFixItem.fromJson({'fix_id': 1}), isNull);
    });

    test('السطور: التفعيل النقديّ وحده يحمل الزرّ — لا غير النقديّ ولا المزامَن من الساس ولا التمديد ولا كشف دفتر ايرث لنك', () {
      expect(PayFixesApi.isCashActivation(actionType: 'SUBSCRIBER_ACTIVATE', description: 'تفعيل مشترك نقدي'), isTrue);
      expect(PayFixesApi.isCashActivation(actionType: 'subscriber_activate', description: 'تفعيل نقدي جزئي'), isTrue);
      expect(PayFixesApi.isCashActivation(actionType: 'SUBSCRIBER_ACTIVATE', description: 'تفعيل مشترك غير نقدي'), isFalse);
      expect(PayFixesApi.isCashActivation(actionType: 'SUBSCRIBER_ACTIVATE', description: 'تفعيل', fromSas: true), isFalse);
      expect(PayFixesApi.isCashActivation(actionType: 'SUBSCRIBER_EXTEND', description: 'تمديد نقدي'), isFalse);
      final srv = _PfServer(VisualServer(s1bSasOwner));
      expect([for (final t in srv.statement) PayFixesApi.activationIdOf(t)], [880100, null, null, null, 880050]);
      // كشف دفتر ايرث لنك: أنواعه «إضافة دين/تسديد» وحدها، وسطر التصحيح فيه «إضافة دين» معلَّمٌ pay_fix
      final elFix = {'id': 51, 'action_type': 'BALANCE_ADD', 'description': 'تصحيح دفع تفعيل: صار ديناً 40,000 د.ع', 'amount': 40000, 'pay_fix': true};
      expect(PayFixesApi.activationIdOf(elFix), isNull);
      expect(PayFixesApi.isFixRow(elFix), isTrue);
      expect(PayFixesApi.isFixRow({'pay_fix': 1}), isTrue);
      expect(PayFixesApi.isFixRow({'pay_void': true}), isFalse);
    });

    test('المدفوع فعلاً: أرقامٌ عربيّة وفارسيّة وفواصل مقبولة — وغيرها null', () {
      expect(PayFixesApi.parsePaid('15,000'), 15000);
      expect(PayFixesApi.parsePaid('١٥٬٠٠٠'), 15000);
      expect(PayFixesApi.parsePaid('۲۵ ۰۰۰'), 25000);
      expect(PayFixesApi.parsePaid(''), isNull);
      expect(PayFixesApi.parsePaid('15k'), isNull);
      expect(PayFixesApi.parsePaid('-5'), isNull);
    });

    test('سطر التصحيح بالسجلّ: «تصحيح الدفع» بقلمه وسالبه — والتفعيل والتسديد كما كانا', () {
      final fix = ActivityRow.fromJson(_PfServer._act(990001, 'BALANCE_DEDUCT', 'تصحيح دفع تفعيل 40,000 د.ع للمشترك ali.kareem (نقدي ⇒ دين)',
          '2026-12-10 12:00:00', money: -40000, user: 'ali.kareem', extra: {'pay_fix': true, 'pay_void': true, 'voided_by_employee_id': null}))!;
      expect(fix.payFix, isTrue);
      expect(arabicActionLabel(fix.actionType, fix.actionDescription ?? ''), 'تصحيح الدفع');
      final row = ActivityLogView.row(fix);
      expect((row.icon, row.negative, row.amount), (LucideIcons.pencilLine300, true, 40000));
      // خادمٌ لا يعلّم pay_fix: الوصف وحده يكفي
      final bare = ActivityRow.fromJson(_PfServer._act(990002, 'BALANCE_DEDUCT', 'تصحيح دفع تفعيل 5,000 د.ع', '2026-12-10 12:00:00', money: -5000))!;
      expect(ActivityLogView.isFixRow(bare), isTrue);
      final pay = ActivityRow.fromJson(_PfServer._act(1, 'DEBT_PAY', 'تسديد دين', '2026-12-10 08:00:00', money: 20000))!;
      expect((ActivityLogView.isFixRow(pay), ActivityLogView.row(pay).negative, arabicActionLabel('BALANCE_DEDUCT', 'تسديد دين')),
          (false, false, 'تسديد دين'));
      // مجموع اليوم: التصحيح نقدٌ خرج
      final act = ActivityRow.fromJson(_PfServer._act(2, 'SUBSCRIBER_ACTIVATE', 'تفعيل مشترك نقدي', '2026-12-10 10:00:00', money: 40000))!;
      expect(ActivityLogView.days([fix, act]).single.sum, 0);
    });

    test('الصندوق: حركة التصحيح باسمها في القائمة والملفّ، والتفعيل النقديّ وحده يحمل رقمه', () {
      final fix = BoxMovement.fromJson({
        'source': 'activity', 'id': 990001, 'kind': 'debt_payment_void', 'direction': 'out', 'amount': 40000, 'subscriber': 'ali.kareem',
        'pay_fix': true,
      })!;
      expect((fix.payFix, settleMoveKindLabel(fix), settleFixActIdOf(fix)), (true, 'تصحيح الدفع', null));
      final act = BoxMovement.fromJson({'source': 'activity', 'id': 770700, 'kind': 'cash_activation', 'direction': 'in', 'amount': 31000})!;
      expect((act.payFix, settleFixActIdOf(act)), (false, 770700));
      final voided = BoxMovement.fromJson({'source': 'activity', 'id': 9, 'kind': 'debt_payment_void', 'direction': 'out', 'amount': 1})!;
      expect(settleMoveKindLabel(voided), isNot('تصحيح الدفع'));
      final exp = BoxMovement.fromJson({'source': 'expense', 'id': 770700, 'kind': 'expense', 'direction': 'out', 'amount': 1})!;
      expect(settleFixActIdOf(exp), isNull);
    });

    test('صلاحيّة موظّف ايرث لنك: في قائمتها، خارج الأدوار الجاهزة، ولها سطر شرح — والكتالوج يُخفيها حتى تُفتح', () {
      const k = 'subscribers.fix_payment';
      expect(ElEmployeePerms.fixPaymentKey, k);
      expect(PayFixesApi.permission, k);
      expect(ElEmployeePerms.earthlinkKeys, contains(k));
      expect(ElEmployeePerms.kitKeys, isNot(contains(k)), reason: 'الشركات المُضافة لا تُصحَّح');
      expect(ElEmployeePerms.fiberxKeys, isNot(contains(k)));
      for (final p in ElEmployeePerms.presets) {
        expect(p.keys, isNot(contains(k)), reason: 'يُمنح وحده — ${p.label}');
      }
      expect(ElEmployeePerms.hints[k], contains('سجّله هو فقط'));
      expect(ElEmployeePerms.offered(const ['subscribers.view']), isNot(contains(k)));
      expect(ElEmployeePerms.offered(const ['subscribers.view', k]), contains(k));
    });
  });

  group('سطر السجلّ (الشاشات السابقة)', () {
    testWidgets('«تصحيح الدفع» باسمه بسالبه — في الساس (تسديدٌ سالب) وفي كشف دفتر ايرث لنك («إضافة دين» بوسمٍ داخليّ يُحذف)', (t) async {
      await visualSetUp(s1bSasOwner);
      addTearDown(visualTearDown);
      await pumpVisual(t, phone,
          home: (_) => const Scaffold(
                body: Column(children: [
                  ReportLogTile(
                      actionType: 'BALANCE_DEDUCT',
                      description: 'تصحيح دفع تفعيل 40,000 د.ع للمشترك ali.kareem (نقدي ⇒ دين) — صحّحه المدير mahdi',
                      amount: -40000,
                      createdAt: '2026-12-10T12:00:00Z'),
                  ReportLogTile(
                      actionType: 'BALANCE_ADD',
                      description: 'تصحيح دفع تفعيل: صار ديناً 25,000 د.ع — حركة #880100 [pf:880100]',
                      amount: 25000,
                      createdAt: '2026-12-10T12:00:00Z'),
                  ReportLogTile(
                      actionType: 'BALANCE_DEDUCT',
                      description: 'إلغاء تسديد دين 60,000 د.ع للمشترك ali.kareem',
                      amount: -60000,
                      createdAt: '2026-11-11T12:30:00Z'),
                ]),
              ));
      await settle(t, seconds: 1);
      expect(find.text('تصحيح الدفع'), findsNWidgets(2));
      expect(find.text('إلغاء تسديد'), findsOneWidget, reason: 'الإلغاء كما كان');
      expect(find.text('IQD -40,000'), findsOneWidget);
      expect(find.text('IQD -25,000'), findsOneWidget, reason: 'ايرث لنك: بمبلغه الموجب سالباً أحمر');
      expect(find.textContaining('[pf:'), findsNothing, reason: 'بلا الوسم الداخليّ');
      expect(PaymentVoidsApi.cleanNote('تصحيح دفع تفعيل: صار ديناً 25,000 د.ع — حركة #880100 [pf:880100]'),
          'تصحيح دفع تفعيل: صار ديناً 25,000 د.ع — حركة #880100');
      expect(find.byIcon(LucideIcons.pencilLine300), findsNWidgets(2));
    });
  });

  group('النداءات', () {
    testWidgets('كلّها للشركة المفتوحة صراحةً — والتصحيح يرسل رقم التفعيل والاتّجاه وما عُرض، والمدفوع للجزئيّ وحده', (t) async {
      final server = _PfServer(await visualSetUp(s1bSasOwner));
      ApiClient.dio.httpClientAdapter = server;
      addTearDown(visualTearDown);

      final st = await t.runAsync(() => PayFixesApi.status([880050, 0, -4, 880050, 880100]));
      expect(server.statusCalls.single, [880100, 880050], reason: 'بلا تكرار ولا غير الموجب، والأحدث أوّلاً');
      expect((st!.enabled, st.canFix), (true, true));
      expect((await t.runAsync(() => PayFixesApi.status(const [])))!.enabled, isFalse);
      expect(server.statusCalls.length, 1, reason: 'بلا أرقام لا نداء');

      final pv = await t.runAsync(() => PayFixesApi.preview(880100));
      expect((pv!.data!.cash, pv.data!.recorderUsername), (40000, 'hussein'));
      final missing = await t.runAsync(() => PayFixesApi.preview(5));
      expect((missing!.data, missing.code, missing.message), (null, 'ACTIVATION_NOT_FOUND', 'التفعيل غير موجود في هذه الصفحة'));

      var r = await t.runAsync(() => PayFixesApi.run(
          activationId: 880100, to: PayFixTo.debt, paid: 5000, expectCash: 40000.0, expectSubscriber: 'ali.kareem', reason: '  '));
      expect((r!.ok, r.duplicate, r.code, r.fixId), (true, false, null, 20));
      expect(server.posts.last.$2, {'activation_id': 880100, 'to': 'debt', 'expect_cash': 40000, 'expect_subscriber': 'ali.kareem'},
          reason: '«كلّه دين»: بلا paid ولو مُرّر، والسبب الفارغ لا يُرسل، والنقد الصحيح عدداً صحيحاً');
      r = await t.runAsync(() => PayFixesApi.run(
          activationId: 880050, to: PayFixTo.partial, paid: 10000, expectCash: 25000, expectSubscriber: 'ali.kareem', reason: ' خطأ الموظّف '));
      expect(r!.ok, isTrue);
      expect(server.posts.last.$2, {
        'activation_id': 880050, 'to': 'partial', 'paid': 10000, 'expect_cash': 25000, 'expect_subscriber': 'ali.kareem', 'reason': 'خطأ الموظّف',
      });

      // ردود 4xx تصل ردّاً عاديّاً: رمزها ورسالتها ورقم القيد
      server.nextRun = (409, {'success': false, 'code': 'OUTCOME_UNKNOWN', 'message': 'لم يتأكّد إضافة الدين', 'fix_id': 7, 'activation_id': 770700});
      r = await t.runAsync(() => PayFixesApi.run(activationId: 770700, to: PayFixTo.debt, expectCash: 31000, expectSubscriber: 'omar.fiber'));
      expect((r!.ok, r.code, r.fixId, r.message), (false, 'OUTCOME_UNKNOWN', 7, 'لم يتأكّد إضافة الدين'));
      server.nextRun = (403, {'success': false, 'code': 'NOT_YOUR_ACTIVATION', 'message': 'هذا التفعيل سجّله غيرك'});
      r = await t.runAsync(() => PayFixesApi.run(activationId: 770700, to: PayFixTo.debt, expectCash: 31000, expectSubscriber: 'omar.fiber'));
      expect((r!.ok, r.code, r.message), (false, 'NOT_YOUR_ACTIVATION', 'هذا التفعيل سجّله غيرك'));
      // 5xx: لا نعرف هل نُفّذ — رمز NETWORK ليُقرأ الحال قبل أيّ إعادة
      server.nextRun = (502, {'success': false});
      r = await t.runAsync(() => PayFixesApi.run(activationId: 770700, to: PayFixTo.debt, expectCash: 31000, expectSubscriber: 'omar.fiber'));
      expect((r!.ok, r.code), (false, 'NETWORK'));

      server.nextResolve = (200, {'success': true, 'data': {'fix_id': 7, 'activation_id': 770700, 'status': 'done', 'corrected': true}});
      r = await t.runAsync(() => PayFixesApi.resolve(7, applied: false));
      expect((r!.ok, r.corrected), (true, true));
      expect(server.posts.last.$1, '/api/v2/pay-fixes/7/resolve');
      expect(server.posts.last.$2, {'applied': false});

      expect(server.seen.length, greaterThanOrEqualTo(9));
      for (final o in server.seen) {
        expect(o.extra['companyOpen'], isTrue, reason: '${o.method} ${o.path}: للمفتوحة صراحةً');
        expect(o.extra.containsKey('companyKey'), isFalse);
        expect(o.headers.containsKey('x-company-key'), isFalse);
      }
    });

    testWidgets('الحال: ما زاد على سقف الخادم بطلبٍ ثانٍ، وتعذّره ⇒ مطفأة (لا زرّ ولا شارة)', (t) async {
      final server = _PfServer(await visualSetUp(s1bSasOwner));
      ApiClient.dio.httpClientAdapter = server;
      addTearDown(visualTearDown);
      final st = await t.runAsync(() => PayFixesApi.status([for (var i = 1; i <= 650; i++) i]));
      expect(server.statusCalls.map((c) => c.length), [300, 300, 50]);
      expect(server.statusCalls.first.first, 650, reason: 'الأحدث أوّلاً');
      expect(st!.canFix, isTrue);
      server.statusFails = true;
      final off = await t.runAsync(() => PayFixesApi.status([1, 2]));
      expect((off!.enabled, off.actionFor(1)), (false, PaymentVoidAction.none));
    });
  });

  group('سجل حركات المشترك', () {
    tearDown(visualTearDown);

    Future<_PfServer> open(WidgetTester t, Scenario s, {VisualDevice d = phone, void Function(_PfServer)? prep}) async {
      final server = _PfServer(await visualSetUp(s));
      prep?.call(server);
      ApiClient.dio.httpClientAdapter = server;
      await pumpVisual(t, d,
          home: (_) => Builder(
              builder: (c) => Scaffold(
                  body: Center(child: TextButton(onPressed: () => showMovementsSheet(c, _sub), child: const Text('افتح'))))));
      await settle(t, seconds: 1);
      await t.tap(find.text('افتح'));
      await settle(t, seconds: 2);
      return server;
    }

    testWidgets('الزرّ على التفعيل النقديّ وحده — ثمّ «كلّه دين»: يُرسل ما عُرض، وسطر التصحيح باسمه، والتفعيل بشارته بلا زرّ', (t) async {
      final server = await open(t, s1bSasOwner);
      expect(server.statusCalls.single.toSet(), {880100, 880050}, reason: 'النقديّ والجزئيّ — لا غير النقديّ ولا الساس ولا التمديد');
      expect(_fixButtons(), findsNWidgets(2));
      await shoot(t, s1bSasOwner, 'pay_fix_movements', phone, server.inner as VisualServer);

      await t.tap(_fixButtons().first);
      await settle(t, seconds: 1);
      expect(server.previews, [880100]);
      expect(find.text('تصحيح الدفع'), findsOneWidget, reason: 'عنوان النافذة');
      expect(find.descendant(of: find.byType(SheetRowsGroup), matching: find.text('hussein')), findsOneWidget, reason: 'من سجّله');
      expect(find.text('شنو الدفع الصحيح لهذا التفعيل؟'), findsOneWidget);
      await shoot(t, s1bSasOwner, 'pay_fix_sheet', phone, server.inner as VisualServer);

      // بلا اختيار: التأكيد لا يرسل شيئاً
      await t.tap(find.text('تأكيد التصحيح'));
      await settle(t, seconds: 1);
      expect(server.posts, isEmpty);

      await t.tap(find.byKey(const ValueKey('payfix-to-debt')));
      await t.pump();
      expect(find.text('يصير IQD 40,000 ديناً على المشترك.'), findsOneWidget);
      // اسم من سجّله معزولٌ (bidi) داخل الجملة
      expect(_plain('ينقص IQD 40,000 من الصندوق — من حساب hussein.'), findsOneWidget);
      await shoot(t, s1bSasOwner, 'pay_fix_sheet_debt', phone, server.inner as VisualServer);
      await t.tap(find.text('تأكيد التصحيح'));
      await settle(t, seconds: 2);
      expect(server.posts.single.$2, {'activation_id': 880100, 'to': 'debt', 'expect_cash': 40000, 'expect_subscriber': 'ali.kareem'});
      expect(find.textContaining('صُحّح الدفع — صار IQD 40,000 ديناً'), findsOneWidget);
      expect(find.text('تأكيد التصحيح'), findsNothing, reason: 'النافذة أُغلقت');

      // الكشف من جديد: سطر التصحيح باسمه ودينه بعده، والتفعيل بشارته بلا زرّ
      expect(server.statementGets, 2);
      expect(find.text('تصحيح الدفع'), findsOneWidget, reason: 'سطر التصحيح — لا «إلغاء تسديد»');
      expect(find.text('إلغاء تسديد'), findsNothing);
      expect(find.text('صُحّح: دين'), findsOneWidget);
      expect(find.text('الدين بعدها: IQD 40,000'), findsWidgets);
      expect(_fixButtons(), findsOneWidget, reason: 'المصحَّح بلا زرّ — والجزئيّ باقٍ');
      await settle(t, seconds: 4);
      await shoot(t, s1bSasOwner, 'pay_fix_movements_after', phone, server.inner as VisualServer);

      // الفلتر: سطر التصحيح مع «إضافة دين» لا مع «تسديد»
      await t.tap(find.text('تسديد'));
      await t.pump();
      expect(find.text('تصحيح الدفع'), findsNothing);
      await t.tap(find.text('إضافة دين'));
      await t.pump();
      expect(find.text('تصحيح الدفع'), findsOneWidget);
    });

    testWidgets('«جزئي»: المدفوع أقلّ من النقد وحده — والاختصار ١٠ ⇒ ١٠٬٠٠٠ قبل الخروج من الحقل، والتسوية المحفوظة تُذكر', (t) async {
      final server = await open(t, s1bSasOwner);
      await t.tap(_fixButtons().last);
      await settle(t, seconds: 1);
      expect(server.previews, [880050]);
      expect(find.text('المسجَّل نقداً (جزئي)'), findsOneWidget);
      expect(find.text('المدير'), findsOneWidget, reason: 'سجّله المدير');
      expect(find.textContaining('ضمن تسوية #4'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('payfix-to-partial')));
      await t.pump();
      await t.enterText(find.byKey(const ValueKey('payfix-paid')).first, '30000');
      await t.pump();
      expect(find.text('المدفوع فعلاً يجب أن يكون أكبر من صفر وأقلّ من IQD 25,000'), findsOneWidget);
      await t.tap(find.text('تأكيد التصحيح'));
      await settle(t, seconds: 1);
      expect(server.posts, isEmpty, reason: 'مدفوعٌ لا يقلّ عن النقد لا يُرسل');

      await t.enterText(find.byKey(const ValueKey('payfix-paid')).first, '10');
      await t.pump();
      expect(find.text('يصير IQD 15,000 ديناً على المشترك.'), findsOneWidget, reason: '١٠ ⇒ ١٠٬٠٠٠ كما سيحفظها الحقل');
      await shoot(t, s1bSasOwner, 'pay_fix_sheet_partial', phone, server.inner as VisualServer);
      await t.tap(find.text('تأكيد التصحيح'));
      await settle(t, seconds: 2);
      expect(server.posts.single.$2,
          {'activation_id': 880050, 'to': 'partial', 'paid': 10000, 'expect_cash': 25000, 'expect_subscriber': 'ali.kareem'});
      expect(find.text('صُحّح: جزئي'), findsOneWidget);
      await settle(t, seconds: 4); // الإشعار يزول
    });

    testWidgets('لم يؤكّد الساس إضافة الدين: لا «فشل» ولا «نجح» — المدير يحسم من النافذة («انضاف» · «ما انضاف»)', (t) async {
      final server = await open(t, s1bSasOwner);
      server.nextRun = (409, {'success': false, 'code': 'OUTCOME_UNKNOWN', 'message': 'لم يتأكّد إضافة الدين', 'fix_id': 31, 'activation_id': 880100});
      await t.tap(_fixButtons().first);
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('payfix-to-debt')));
      await t.pump();
      await t.tap(find.text('تأكيد التصحيح'));
      await settle(t, seconds: 1);
      expect(find.textContaining('الساس لم يؤكّد إضافة الدين'), findsOneWidget);
      expect(find.textContaining('إذا زاد IQD 40,000'), findsOneWidget);
      expect(find.text('انضاف الدين — سجّل التصحيح'), findsOneWidget);
      await shoot(t, s1bSasOwner, 'pay_fix_sheet_resolve', phone, server.inner as VisualServer);
      await t.tap(find.text('انضاف الدين — سجّل التصحيح'));
      await settle(t, seconds: 2);
      expect(server.posts.last.$1, '/api/v2/pay-fixes/31/resolve');
      expect(server.posts.last.$2, {'applied': true});
      expect(find.text('سُجّل التصحيح — نقص المبلغ من الصندوق'), findsOneWidget);
      expect(find.text('صُحّح: دين'), findsOneWidget);
      await settle(t, seconds: 4);
    });

    testWidgets('«بانتظار حسم» من جلسةٍ سابقة: الشارة على السطر، وزرّه يفتح الحسم — و«ما انضاف» يُسقط القيد', (t) async {
      final server = await open(t, s1bSasOwner, prep: (s) {
        s.fixes[880100] = {...s._item(880100, to: 'debt', amount: 40000, status: 'unknown'), 'fix_id': 44};
      });
      expect(find.text('بانتظار حسم'), findsOneWidget);
      await t.tap(_fixButtons().first);
      await settle(t, seconds: 1);
      expect(find.text('ما انضاف — التفعيل كما كان'), findsOneWidget);
      await t.tap(find.text('ما انضاف — التفعيل كما كان'));
      await settle(t, seconds: 2);
      expect(server.posts.single.$1, '/api/v2/pay-fixes/44/resolve');
      expect(server.posts.single.$2, {'applied': false});
      expect(find.text('أُسقط التصحيح — التفعيل كما كان'), findsOneWidget);
      expect(find.text('بانتظار حسم'), findsNothing);
      expect(_fixButtons(), findsNWidgets(2));
      await settle(t, seconds: 4);
    });

    testWidgets('أضيق هاتف وداكن: الشارة والزرّ في سطر النوع، والنافذة بالجزئيّ — بلا فيض', (t) async {
      final server = await open(t, s1bSasOwner, d: _narrowDark, prep: (s) => s.applyFix(880100));
      expect(find.text('صُحّح: دين'), findsOneWidget);
      await shoot(t, s1bSasOwner, 'pay_fix_movements_after', _narrowDark, server.inner as VisualServer);
      await t.tap(_fixButtons().first);
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('payfix-to-partial')));
      await t.pump();
      await t.enterText(find.byKey(const ValueKey('payfix-paid')).first, '10000');
      await t.pump();
      await shoot(t, s1bSasOwner, 'pay_fix_sheet_partial', _narrowDark, server.inner as VisualServer);
    });

    testWidgets('الموظّف بلا صلاحيّة: القفل بمكانه — النقر رسالةٌ لا نافذة', (t) async {
      final server = await open(t, s1bSasOwner, prep: (s) {
        s.canFix = false;
        s.ownOnly = true;
      });
      expect(find.byWidgetPredicate((w) => w is PaymentVoidRowButton && w.action == PaymentVoidAction.locked), findsNWidgets(2));
      expect(_fixButtons(), findsNWidgets(2), reason: 'الزرّ بمكانه — مقفلاً');
      await t.tap(_fixButtons().first);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('ليس لديك صلاحيّة لهذا الإجراء'), findsOneWidget);
      expect(server.previews, isEmpty);
      await settle(t, seconds: 3);
    });

    testWidgets('الميزة مطفأةٌ للصفحة ⇒ الكشف كما كان: لا زرّ ولا شارة', (t) async {
      final server = await open(t, s1bSasOwner, prep: (s) => s.enabled = false);
      expect(server.statusCalls.length, 1);
      expect(_fixButtons(), findsNothing);
      expect(find.byType(PayFixBadge), findsNothing);
    });
  });

  group('تسوية الحساب', () {
    tearDown(visualTearDown);

    Future<_PfServer> open(WidgetTester t, {VisualDevice d = phone, void Function(_PfServer)? prep}) async {
      final server = _PfServer(await visualSetUp(s1bSasOwner));
      prep?.call(server);
      ApiClient.dio.httpClientAdapter = server;
      await pumpVisual(t, d, home: (_) => const SettlementsScreen());
      await settle(t, seconds: 2);
      return server;
    }

    testWidgets('زرّ «تصحيح الدفع» على التفعيل النقديّ — بعده الصندوق ينقص، وحركة التصحيح باسمها «من حصّة» من سجّله', (t) async {
      final server = await open(t);
      expect(server.statusCalls.single, [770700], reason: 'التفعيل النقديّ وحده');
      expect(_fixButtons(), findsOneWidget);
      await t.ensureVisible(_fixButtons().first);
      await t.pump();
      await shoot(t, s1bSasOwner, 'pay_fix_settlements', phone, server.inner as VisualServer);
      await t.tap(_fixButtons().first);
      await settle(t, seconds: 1);
      expect(server.previews, [770700]);
      await t.tap(find.byKey(const ValueKey('payfix-to-debt')));
      await t.pump();
      await t.tap(find.text('تأكيد التصحيح'));
      await settle(t, seconds: 2);
      expect(server.posts.single.$2, {'activation_id': 770700, 'to': 'debt', 'expect_cash': 31000, 'expect_subscriber': 'omar.fiber'});
      expect(server.currentGets, 2, reason: 'الصندوق من جديد');
      expect(find.text('صُحّح: دين'), findsOneWidget);
      expect(_fixButtons(), findsNothing);
      expect(find.textContaining('تصحيح الدفع'), findsWidgets, reason: 'حركة التصحيح باسمها');
      expect(find.textContaining('من حصّة'), findsOneWidget);
      await settle(t, seconds: 4);
      await shoot(t, s1bSasOwner, 'pay_fix_settlements_after', phone, server.inner as VisualServer);
    });

    testWidgets('أضيق هاتف: الشارة على التفعيل وحركة التصحيح — بلا فيض', (t) async {
      final server = await open(t, d: _narrow, prep: (s) => s.applyFix(770700));
      expect(find.text('صُحّح: دين'), findsOneWidget);
      await shoot(t, s1bSasOwner, 'pay_fix_settlements_after', _narrow, server.inner as VisualServer);
    });

    testWidgets('الميزة مطفأة ⇒ لا زرّ ولا شارة — والقائمة كما كانت', (t) async {
      await open(t, prep: (s) => s.enabled = false);
      expect(_fixButtons(), findsNothing);
      expect(find.byType(PayFixBadge), findsNothing);
      expect(find.text('omar.fiber'), findsOneWidget);
    });
  });

  group('سجلّ الحركات', () {
    tearDown(() async {
      ActivityLogV2Screen.clock = DateTime.now;
      await visualTearDown();
    });

    Future<_PfServer> open(WidgetTester t, {VisualDevice d = phoneTall, void Function(_PfServer)? prep}) async {
      final server = _PfServer(await visualSetUp(s1bSasOwner));
      prep?.call(server);
      ApiClient.dio.httpClientAdapter = server;
      ActivityLogV2Screen.clock = () => DateTime(2026, 12, 10, 18);
      await pumpVisual(t, d, home: (_) => const ActivityLogV2Screen());
      for (var i = 0; i < 14; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 100));
      }
      return server;
    }

    testWidgets('الزرّ تحت التفعيل النقديّ وحده — ثمّ سطر التصحيح باسمه وبسالبه، والتفعيل بشارته', (t) async {
      final server = await open(t);
      expect(server.statusCalls.single, [880100], reason: 'النقديّ وحده — لا غير النقديّ ولا التسديد');
      expect(find.byKey(const ValueKey('payfix-inline')), findsOneWidget);
      await shoot(t, s1bSasOwner, 'pay_fix_activity_log', phoneTall, server.inner as VisualServer);
      await t.tap(find.byKey(const ValueKey('payfix-inline')));
      await settle(t, seconds: 1);
      expect(server.previews, [880100]);
      await t.tap(find.byKey(const ValueKey('payfix-to-debt')));
      await t.pump();
      await t.tap(find.text('تأكيد التصحيح'));
      for (var i = 0; i < 14; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(server.posts.single.$2, {'activation_id': 880100, 'to': 'debt', 'expect_cash': 40000, 'expect_subscriber': 'ali.kareem'});
      expect(server.activityGets, greaterThanOrEqualTo(2), reason: 'الحركات من جديد');
      expect(find.byKey(const ValueKey('payfix-inline')), findsNothing, reason: 'المصحَّح بلا زرّ');
      expect(find.text('صُحّح: دين'), findsOneWidget);
      expect(find.byIcon(LucideIcons.pencilLine300), findsWidgets, reason: 'سطر التصحيح بقلمه');
      expect(find.text('−40,000'), findsOneWidget, reason: 'نقدٌ خرج — بسالبه');
      await settle(t, seconds: 4);
      await shoot(t, s1bSasOwner, 'pay_fix_activity_log_after', phoneTall, server.inner as VisualServer);
    });

    testWidgets('بلا صلاحيّة: «تصحيح الدفع» مقفلٌ بمكانه — والميزة مطفأة ⇒ لا شيء', (t) async {
      final server = await open(t, prep: (s) => s.canFix = false);
      expect(find.byKey(const ValueKey('payfix-inline')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('payfix-inline')), matching: find.byIcon(LucideIcons.lock300)), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('payfix-inline')));
      await t.pump(const Duration(milliseconds: 300));
      expect(server.previews, isEmpty);
      await settle(t, seconds: 3);
    });

    testWidgets('الميزة مطفأة ⇒ السطر كما كان', (t) async {
      await open(t, prep: (s) => s.enabled = false);
      expect(find.byKey(const ValueKey('payfix-inline')), findsNothing);
      expect(find.byType(PayFixBadge), findsNothing);
    });
  });
}
