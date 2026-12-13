import 'dart:convert';
import 'dart:io';

import 'package:rad_mysvcs/screens/whatsapp/template_defaults.dart';

import 'support/devices_demo_data.dart';

/// بيانات «الأقسام» لنماذج تصميم V4 (١ ديسمبر ليلاً — المالك: «اكمل جميع تصميم التطبيق لاخر شي … سويهن كل قسم وحد وصورة»).
///
/// ردودٌ بشكل الخادم كي يُرى تصميم كلّ قسمٍ على بياناته لا على «غير مفعّل لحسابك» أو قائمةٍ فارغة: من **عقود الخادم المحفوظة**
/// (تقارير الأرصدة، إيقاف المدينين، التسوية — ردود الخادم الحقيقيّة) ومن بيانات اختبارات الأقسام نفسها (المبيعات والكارتات
/// والوصولات والتذاكر من list_sort_phase4_test، الفري، الديون المحذوفة، طلبات الرصيد…). عرضٌ وحده: لا كتابة.
///
/// [designV4Fixture] يعيد (الحالة، الجسم) أو null ⇒ الخادم الوهميّ العامّ.
(int, Object)? designV4Fixture(String method, String path, Map<String, dynamic> q) {
  final get = method.toUpperCase() == 'GET';
  if (!get) return null;
  // التقرير الماليّ الجديد (FinanceReportV2 يطلب emp_moves=1؛ الرئيسيّة بلاه فتبقى كما هي)
  if (path == '/api/reports/finance' && '${q['emp_moves']}' == '1') return (200, _financeV2());
  // «المتّصلون الآن» بتقرير الجلسات (count=2000) — قائمة المشتركين والرئيسيّة بلاه كما هي
  if (path == '/api/v2/online-users' && q['count'] != null) return (200, {'success': true, 'data': _sessions});
  if (path == '/api/activities') return (200, _activities(q));
  final nat = _national(path, q);
  if (nat != null) return (200, nat);
  // صفحة الوطنيّ: قائمة المشتركين بشكلها (الزون والحالة) — للخريطة وما يقرأ المشتركين
  if (designV4National && path == '/api/v2/subscribers') return (200, _natSubscribers());
  final fx = _fiberx(path);
  if (fx != null) return (200, fx);
  // «شبكة الألياف»: قراءات الضوء المحفوظة على الخادم (الأولت نفسه وهميٌّ بالذاكرة — fiber_fixture)
  if (path == '/api/v2/admin/devices/fiber/rx') return (200, {'success': true, 'rows': <Object>[]});
  if (designV4AgentAlerts && path == '/api/v2/agent-alerts/status') return (200, _agentAlertsStatus());
  if (designV4AgentAlerts && path == '/api/v2/agent-alerts/log') return (200, _agentAlertsLog());
  if (designV4Setup && path == '/api/v2/setup-guide') return (200, _setupGuide());
  // «الأجهزة» ببيانات (المالك ٢ ديسمبر: «اكملهن»): أجهزة ومناطق شبكةٍ تجريبيّة بشكل ردّ الخادم (devices_demo_data) — ١٤ جهازاً
  if (method.toUpperCase() == 'GET' && path == '/api/v2/admin/devices') return (200, {'success': true, 'data': DevicesDemoData.devices()});
  if (method.toUpperCase() == 'GET' && path == '/api/v2/admin/devices/regions') return (200, {'success': true, 'data': DevicesDemoData.regions});
  // صفحة الجهاز (لوحته الحيّة): اعتماداتٌ تجريبيّة — الجلسة نفسها وهميّة (MikrotikApi.debugFetch) فلا اتّصال بجهاز
  if (method.toUpperCase() == 'GET' && RegExp(r'^/api/v2/admin/devices/\d+/credentials$').hasMatch(path)) {
    return (200, {'success': true, 'credentials': {'user': 'demo', 'pass': 'demo'}});
  }
  switch (path) {
    // ── المبيعات ──
    case '/api/v2/sales/items':
      return (200, {'success': true, 'enabled': true, 'data': _items, 'totals': {'count': 4, 'stock_value': 700000, 'out_of_stock': 1}});
    case '/api/v2/sales/debt-status':
      return (200, {'success': true, 'data': const <Object>[]});
    case '/api/v2/sales':
      return (200, {
        'success': true, 'enabled': true, 'data': _sales,
        'totals': {'count': 6, 'revenue': 475000, 'cost': 367000, 'profit': 108000, 'cash': 475000, 'debt': 0}, 'unresolved': 0,
      });
    case '/api/v2/portal/store':
      return (404, {'success': false});
    // ── الكارتات ──
    case '/api/v2/cards/summary':
      return (200, {
        'success': true, 'enabled': true, 'totals': {'remaining': 25, 'used': 18, 'qty': 43, 'series': _series.length},
        'profiles': _profiles, 'series': _series,
      });
    case '/api/v2/cards/purchase/options':
      return (200, {'success': true, 'enabled': false, 'hidden': true});
    // ── أرشيف الوصولات ──
    case '/api/printed-receipts/archive':
      return (200, {'success': true, 'available': true, 'data': _receipts.take(40).toList(), 'next': 'c40'});
    // ── التذاكر وطلبات التجديد (بوّابة المشترك) ──
    case '/api/v2/portal/tickets/summary':
      return (200, {'success': true, 'available': true, 'can_view': true, 'can_reply': true, 'counts': _ticketCounts});
    case '/api/v2/portal/tickets':
      return (200, {'success': true, 'items': _tickets.take(30).toList(), 'counts': _ticketCounts, 'has_more': true, 'next_offset': 30});
    case '/api/v2/portal/renew-settings':
      return (200, {'success': true, 'available': true, 'can_use': true, 'can_edit': true, 'enabled': true, 'zaincash': '0780', 'master': null, 'note': null});
    case '/api/v2/portal/renew-requests':
      return (200, {'success': true, 'items': _renews, 'counts': {'pending': 3, 'accepted': 2}});
    // ── تقارير الأرصدة (عقد الخادم) ──
    case '/api/v2/balance-reports/me':
      return (200, _contract('balance_reports/server_contract.json')['me_manager'] as Object);
    case '/api/v2/balance-reports':
      return (200, _contract('balance_reports/server_contract.json')['overview'] as Object);
    // ── إيقاف المدينين (عقد الخادم) ──
    case '/api/v2/debt-cutoff/me':
      return (200, _contract('debt_cutoff/server_contract_debt_cutoff.json')['me'] as Object);
    case '/api/v2/debt-cutoff/list':
      return (200, _contract('debt_cutoff/server_contract_debt_cutoff.json')['list_day10'] as Object);
    // ── تسوية الحساب (عقد الخادم) ──
    case '/api/v2/settlements/current':
      return (200, {'success': true, 'data': _settleCurrent()});
    case '/api/v2/settlements':
      final list = _contract('settlements/server_contract_settle_search.json')['list'] as Map<String, dynamic>;
      return (200, {'success': true, 'data': {...(list['data'] as Map<String, dynamic>), 'can_settle': true, 'can_void': true}});
    case '/api/v2/settlements/movements':
      final mv = _contract('settlements/server_contract_settle_search.json')['movements'] as Map<String, dynamic>;
      final all = (mv['${q['settlement'] ?? 'current'}'] as List?) ?? const <Object>[];
      return (200, {'success': true, 'data': {'items': all, 'has_more': false, 'limit': 500, 'offset': 0}});
    // ── ديون المشتركين المحذوفين ──
    case '/api/v2/deleted-debts':
      final total = _deleted.fold<num>(0, (s, r) => s + (r['debt'] as num));
      return (200, {'success': true, 'enabled': true, 'data': _deleted, 'totals': {'count': _deleted.length, 'debt': total}});
    // ── اليوزرات الفري ──
    case '/api/v2/free-users':
      return (200, _freeList);
    // ── طلبات الرصيد الواردة ──
    case '/api/v2/balance-requests/incoming':
      return (200, {
        'success': true, 'data': _balanceRequests, 'total': 2,
        'counts': {'pending': 1, 'processing': 1, 'done': 0, 'rejected': 0, 'cancelled': 0, 'expired': 0}, 'status': 'pending',
      });
    case '/api/v2/balance-requests/incoming/count':
      return (200, {'success': true, 'data': {'pending': 1, 'processing': 1}});
    // ── ديون المدراء ──
    case '/api/admin/manager-debts/access':
      return (200, {'success': true, 'hasSubAdmins': true, 'subAdmins': const <Object>[]});
    case '/api/admin/manager-debts':
      return (200, {'success': true, 'debts': _managerDebts});
    // ── تسعير الباقات (قائمة أسعار الصفحة) ──
    case '/api/v2/price-list/12':
      return (200, {'success': true, 'data': _priceList});
    // ── سجلّ الرسائل ──
    case '/api/whatsapp/message-logs/supernet:12':
      return (200, {'success': true, 'messages': _messageLogs, 'total': _messageLogs.length,
        'stats': {'total': 1248, 'sent': 1187, 'failed': 23, 'pending': 31, 'processing': 2, 'cancelled': 5}});
    // ── شحن رصيد الصفحة (من topup_flow_test) ──
    case '/api/v2/self-deposit/options':
      return (200, {
        'success': true, 'enabled': true, 'currency': 'IQD', 'company': {'code': 'supernet', 'name': 'سوبرنت'}, 'manager': {'username': 'mahdi'},
        'balance': 2450000, 'supported': true, 'reason': null,
        'methods': [
          {'id': 3, 'name': 'ZainCash', 'type': 'zaincash', 'flow': 'redirect', 'in_app': true, 'min_amount': 1000, 'max_amount': 5000000},
          {'id': 5, 'name': 'SAS Voucher', 'type': 'voucher', 'flow': 'pin', 'in_app': true},
        ],
      });
    case '/api/v2/self-deposit/history':
      return (200, {'success': true, 'ready': true, 'items': const <Object>[]});
    // ── بوّابة المشترك (من portal_sections_test) ──
    case '/api/v2/portal/settings':
      return (200, {'success': true, 'enabled': true, 'agent_code': '402917', 'sections': {'connection': true, 'usage': true, 'device': false}});
    // ── المستثنون من الرسائل (من message_exclusions_test) ──
    case '/api/v2/message-exclusions/all':
      return (200, {
        'success': true, 'enabled': true, 'can_manage': true, 'groups': _mxGroups, 'count': 3, 'max': 5000,
        'exclusions': {
          'mustafa.office@najaf': _mx('مكتب مصطفى', '9001', ['all'], 'كلّ الرسائل', note: 'مكتب الشركة'),
          'ali1@najaf': _mx('علي حسن الموسوي', '9002', ['reminders', 'broadcast'], 'التذكيرات، التبليغات', note: 'طلب عدم الإزعاج'),
          'zainab.k@najaf': _mx('زينب كاظم', '9003', ['broadcast'], 'التبليغات'),
        },
      });
    // ── الصيانة والمبيعات (من field_team_test) ──
    case '/api/v2/field/summary':
      return (200, {'success': true, 'available': true, 'can_manage': true, 'counts': {'new': 2, 'active': 3, 'failed': 1, 'done_today': 4}, 'staff_count': 3});
    case '/api/v2/field/tasks':
      final f = '${q['filter'] ?? 'all'}';
      const by = {
        'new': ['new'], 'active': ['assigned', 'on_way', 'working'], 'failed': ['failed'], 'paused': ['paused'], 'done': ['done'],
        'cancelled': ['cancelled'], 'closed': ['done', 'failed', 'cancelled'],
      };
      final items = f == 'all' ? _fieldTasks : _fieldTasks.where((t) => (by[f] ?? const <String>[]).contains(t['status'])).toList();
      return (200, {'success': true, 'filter': f, 'items': items, 'has_more': false, 'next_offset': items.length});
    case '/api/v2/field/staff':
      return (200, {'success': true, 'items': _fieldStaff});
    case '/api/v2/field/types':
      return (200, {'success': true, 'items': _fieldTypes, 'ticket_categories': const <Object>[]});
    // ── قوالب الواتساب: نصوص التطبيق الافتراضيّة (TemplateDefaults) مفعّلةً ──
    case '/api/whatsapp/templates/supernet:12':
      return (200, {
        'success': true,
        'templates': [
          for (final t in const ['welcome_message', 'activation_notice', 'renewal', 'payment_confirmation', 'debt_reminder', 'expiry_warning',
            'service_end', 'subscriber_info', 'manager_agent'])
            {'template_type': t, 'is_active': 1, 'message_content': _noEmoji(TemplateDefaults.forType(t) ?? '')},
        ],
      });
    // ── تصميم الوصل (من receipt_designer_test، بلا شعار) ──
    case '/api/v2/receipt-settings':
      return (200, {'success': true, 'data': {
        'shop_name': 'مكتب سوبرنت — النجف', 'shop_address': 'النجف، حي الأمير', 'shop_phone': '0780 111 2222', 'footer_text': 'شكراً لثقتكم',
        'show_qr': 1, 'paper_size': 'pos', 'logo_data': null, 'auto_print': 0, 'updated_at': '2026-11-01T07:05:00.000Z',
      }});
  }
  return null;
}

// ═══════════════ سجلّ الرسائل ═══════════════

Map<String, Object?> _msg(int id, String type, String status, String channel, String name, String user, String preview, String at, {String? error}) => {
      'id': id, 'message_type': type, 'status': status, 'channel': channel, 'source': type == 'broadcast' ? 'broadcast' : 'auto',
      'recipient_name': name, 'recipient_username': user, 'recipient_phone': '96477010000${id % 10}${id % 7}',
      'message_preview': preview, 'created_at': at, if (error != null) 'error_message': error,
    };
final _messageLogs = [
  _msg(41, 'activation', 'sent', 'whatsapp', 'علي حسن الموسوي', 'ali1@najaf', 'تم تفعيل اشتراكك — Plus حتى 2026/12/31', '2026-12-01 09:06:00'),
  _msg(40, 'payment', 'sent', 'whatsapp', 'حيدر سالم', 'haider.s@najaf', 'تم تسديد دفعة من دينك', '2026-12-01 08:41:00'),
  _msg(39, 'expiry_warning', 'sent', 'telegram', 'زينب كاظم', 'zainab.k@najaf', 'اشتراكك ينتهي بعد يومين', '2026-12-01 08:00:00'),
  _msg(38, 'debt_reminder', 'failed', 'whatsapp', 'منتظر عادل', 'muntadhar@najaf', 'تذكير بالدين المتبقّي عليك', '2026-11-30 20:00:00',
      error: 'الرقم غير موجود على واتساب'),
  _msg(37, 'broadcast', 'pending', 'whatsapp', 'مكتب مصطفى', 'mustafa.office@najaf', 'صيانة الشبكة غداً من 2 إلى 4 فجراً', '2026-11-30 19:30:00'),
  _msg(36, 'service_end', 'sent', 'whatsapp', 'حسين عبد الأمير', 'hussein77@najaf', 'انتهى اشتراكك — جدّده لتعود الخدمة', '2026-11-30 12:00:00'),
  _msg(35, 'activation', 'sent', 'telegram', 'عبّاس رضا', 'abbas.r@najaf', 'تم تفعيل اشتراكك — Economy حتى 2026/12/30', '2026-11-30 10:15:00'),
  _msg(34, 'debt_reminder', 'sent', 'whatsapp', 'مريم جاسم', 'maryam90@najaf', 'تذكير بالدين المتبقّي عليك', '2026-11-29 20:00:00'),
];

// ═══════════════ التقرير الماليّ (من finance_report_v2_test) ═══════════════

String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
final _today = DateTime(2026, 12, 1);

Map<String, Object?> _financeV2() {
  Map<String, Object?> log(int id, String type, String desc, num amount, String first, String last, String at, {String? emp}) => {
        'id': id, 'action_type': type, 'action_description': desc, 'amount': amount, 'admin_username': 'mahdi',
        if (emp != null) 'acting_employee_full_name': emp,
        'user_username': 'u$id', 'user_firstname': first, 'user_lastname': last, 'created_at': at,
      };
  return {
    'success': true,
    'data': {
      'kpis': {
        'activate_cash_sum': 1260000, 'debt_pay_sum': 385000, 'payments_sum': 0, 'balance_deduct_sum': 0, 'activate_non_cash_sum': 210000,
        'balance_add_sum': 70000, 'expenses_sum': 345000, 'expenses_count': 3, 'activations_count': 42, 'extend_count': 11,
      },
      'perAdmin': [
        {'admin_id': '12', 'admin_username': 'mahdi', 'revenue_total': 1645000, 'debt_total': 0, 'expenses_total': 345000, 'net_balance': 0,
          'activations_count': 42, 'extend_count': 11, 'total_count': 53},
      ],
      'timeseries': [
        for (var k = 29; k >= 0; k--)
          {'date': _ymd(_today.subtract(Duration(days: k))), 'payments_sum': 40000 + ((k * 37) % 9) * 15000, 'payments_count': 2 + k % 4},
      ],
      'stacked': [
        {'action_type': 'SUBSCRIBER_ACTIVATE', 'count': 42, 'amount_sum': 1470000},
      ],
      'recentLogs': [
        log(1, 'SUBSCRIBER_ACTIVATE', 'تفعيل نقدي — FTTH 50 ميغا', 35000, 'علي', 'الموسوي', '2026-12-01 09:05:00'),
        log(2, 'BALANCE_DEDUCT', 'تسديد دين', 20000, 'زينب', 'كاظم', '2026-12-01 08:40:00', emp: 'علي كاظم'),
        log(3, 'SUBSCRIBER_ACTIVATE', 'تفعيل غير نقدي — Gaming 100', 45000, 'حيدر', 'سالم', '2026-11-30 21:12:00'),
        log(4, 'SUBSCRIBER_EXTEND', 'تمديد شهر — D-Active 75', 25000, 'مريم', 'جاسم', '2026-11-30 18:30:00', emp: 'زينب حسن'),
        log(5, 'SUBSCRIBER_ACTIVATE', 'تفعيل نقدي — FTTH 50 ميغا', 35000, 'كرار', 'هادي', '2026-11-30 17:15:00'),
        log(6, 'BALANCE_ADD', 'إضافة دين', 35000, 'عبّاس', 'رضا', '2026-11-30 16:02:00'),
      ],
    },
  };
}

// ═══════════════ الحركات (/api/activities — من activations_report_v2_test) ═══════════════

Map<String, Object?> _act(int id, String type, String desc, String at, {num? money, bool sas = false, Map<String, Object?>? data,
        String first = 'مشترك', String last = '', String? emp}) =>
    {
      'id': id, 'action_type': type, 'action_description': desc, 'admin_username': 'mahdi',
      if (emp != null) 'acting_employee_full_name': emp,
      'user_username': 'u$id', 'user_firstname': first, 'user_lastname': last, 'created_at': at, 'from_sas': sas ? 1 : 0,
      if (money != null) 'money_amount': '$money.00', 'action_data': jsonEncode(data ?? const {}),
    };

final List<Map<String, Object?>> _allActivities = [
  for (var k = 0; k < 7; k++) ...() {
    final d = _today.subtract(Duration(days: k));
    String at(int h) => '${_ymd(d)} ${h.toString().padLeft(2, '0')}:10:00';
    final base = (d.month * 100 + d.day) * 100;
    const n = _names;
    return [
      for (var i = 0; i < 3; i++)
        _act(base + i, 'SUBSCRIBER_ACTIVATE', 'تفعيل نقدي — FTTH 50 ميغا', at(15 - i), money: 35000, first: n[(base + i) % n.length],
            data: {'package_name': 'FTTH 50', 'payment_type': 'نقدي', 'user_price': 35000}),
      _act(base + 10, 'SUBSCRIBER_ACTIVATE', 'تفعيل نقدي جزئي — Gaming 100', at(11), money: 20000, first: n[(base + 3) % n.length],
          data: {'package_name': 'Gaming 100', 'payment_type': 'نقدي جزئي', 'user_price': 35000, 'partial_cash_amount': 20000}),
      _act(base + 11, 'SUBSCRIBER_ACTIVATE', 'تفعيل غير نقدي — Gaming 100', at(10), money: 45000, first: n[(base + 4) % n.length],
          data: {'package_name': 'Gaming 100', 'payment_type': 'غير نقدي', 'user_price': 45000}, emp: 'زينب حسن'),
      _act(base + 13, 'SUBSCRIBER_EXTEND', 'تمديد', at(8), money: 0, first: n[(base + 5) % n.length]),
    ];
  }(),
];

Map<String, Object?> _activities(Map<String, dynamic> q) {
  final lo = '${q['date_from'] ?? ''}', hi = '${q['date_to'] ?? '9999'}';
  final type = q['activity_type']?.toString();
  final all = [
    for (final r in _allActivities)
      if ('${r['created_at']}'.compareTo(lo) >= 0 && '${r['created_at']}'.compareTo(hi) <= 0 && (type == null || r['action_type'] == type)) r,
  ];
  final limit = int.tryParse('${q['limit']}') ?? 100;
  final page = int.tryParse('${q['page'] ?? 1}') ?? 1;
  return {'success': true, 'data': all.skip((page - 1) * limit).take(limit).toList(), 'pagination': {'total': all.length, 'page': page, 'limit': limit}};
}

// ═══════════════ الجلسات (من sessions_v2_test) ═══════════════

const _sessionUsers = ['mustafa.office@najaf', 'haider.s@najaf', 'ali1@najaf', 'zainab.k@najaf', 'hussein77@najaf', 'abbas.r@najaf'];
final _sessions = [
  for (var i = 0; i < _sessionUsers.length; i++)
    {
      'username': _sessionUsers[i], 'user_manager': i.isEven ? 'mahdi' : 'ahmed.najaf', 'ip_address': '10.20.0.${11 + i}',
      'mac': 'AA:BB:CC:00:00:${(16 + i).toRadixString(16).padLeft(2, '0')}', 'bytes_in': 1024 * 1024 * 1024 * (i + 2) ~/ 3,
      'bytes_out': 1024 * 1024 * 120 * (i + 1), 'started_at': '2026-12-01 0${1 + i}:15:00',
    },
];

// ═══════════════ ديون المدراء (من manager_debts_v2_test) ═══════════════

final _managerDebts = [
  {'id': 8, 'amount': 125000, 'paid_amount': 0, 'remaining_amount': 125000, 'debtor_admin_id': 32, 'debtor_admin_username': 'hasan.kufa',
    'debt_date': '2026-11-20', 'status': 'open', 'note': 'شحن آجل'},
  {'id': 7, 'amount': 50000, 'paid_amount': 50000, 'remaining_amount': 0, 'debtor_admin_id': 31, 'debtor_admin_username': 'ahmed.najaf',
    'debt_date': '2026-11-02', 'status': 'paid'},
];

// ═══════════════ قائمة الأسعار (من packages_self_pricing_test) ═══════════════

Map<String, Object?> _price(int id, String name, int userPrice, int cost) =>
    {'id': id, 'profile_id': id, 'name': name, 'profile_name': name, 'user_price': userPrice, 'price': userPrice, 'cost': cost};
final _priceList = [
  _price(7, 'Economy', 25000, 18000),
  _price(8, 'Standard', 35000, 24000),
  _price(9, 'Plus', 45000, 31000),
  _price(10, 'Business', 60000, 42000),
  _price(11, 'Gaming 100', 75000, 52000),
];

final _contracts = <String, Map<String, dynamic>>{};
Map<String, dynamic> _contract(String rel) =>
    _contracts[rel] ??= jsonDecode(File('test/$rel').readAsStringSync()) as Map<String, dynamic>;

// ═══════════════ المبيعات (من list_sort_phase4_test) ═══════════════

Map<String, dynamic> _sale(int id, int total, int profit, {String? name, String? username, String status = 'done'}) => {
      'id': id, 'payment': 'cash', 'status': status, 'total': total, 'cost': total - profit, 'profit': profit,
      'customer': {'kind': username == null ? 'walkin' : 'subscriber', 'idx': username == null ? null : '$id', 'username': username, 'name': name, 'phone': null},
      'note': null, 'by': null, 'employee_id': null, 'created_at': '2026-11-${(10 + id).toString().padLeft(2, '0')}T07:00:00Z',
      'voided_at': status == 'void' ? '2026-11-15T08:00:00Z' : null, 'void_reason': status == 'void' ? 'خطأ' : null,
      'lines': [
        {'item_id': 1, 'name': 'راوتر', 'unit': 'piece', 'qty': 1, 'unit_price': total, 'unit_cost': total - profit, 'total': total, 'cost': total - profit, 'profit': profit},
      ],
    };
final _sales = [
  _sale(6, 30000, 15000, name: 'زبون سعيد'),
  _sale(5, 120000, 20000, name: 'بشير', username: 'u5'),
  _sale(4, 5000, -1000, name: 'حيدر', status: 'void'),
  _sale(3, 75000, 10000, username: 'u3'),
  _sale(2, 200000, 50000),
  _sale(1, 45000, 9000, name: 'آمنة', username: 'u1'),
];

Map<String, dynamic> _item(int id, String name, int price, num qty, int value) => {
      'id': id, 'name': name, 'code': 'C$id', 'unit': 'piece', 'unit_label': 'قطعة', 'sale_price': price, 'cost_avg': 1000, 'qty': qty,
      'stock_value': value, 'margin': 0, 'active': true, 'note': null, 'updated_at': null,
    };
final _items = [
  _item(1, 'راوتر', 45000, 3, 90000),
  _item(2, 'كيبل', 1000, 0, 0),
  _item(3, 'ONU هواوي', 60000, 12, 600000),
  _item(4, 'أداپتر', 0, 5, 10000),
];

// ═══════════════ الكارتات ═══════════════

final _profiles = [
  {'profile_id': 1, 'profile_name': 'FIBER 35', 'value': 35000, 'remaining': 5, 'qty': 10, 'used': 5, 'series': 4},
  {'profile_id': 2, 'profile_name': 'FIBER 50', 'value': 50000, 'remaining': 20, 'qty': 21, 'used': 1, 'series': 4},
  {'profile_id': 3, 'profile_name': 'FIBER 25', 'value': 25000, 'remaining': 0, 'qty': 12, 'used': 12, 'series': 4},
];
const _seriesOrder = [10, 2, 1, 12, 3, 11, 4, 9, 5, 8, 6, 7];
final _series = [
  for (final i in _seriesOrder)
    {
      'series': 'S-$i', 'type': 0, 'profile_id': (i % 3) + 1, 'profile_name': _profiles[i % 3]['profile_name'], 'value': _profiles[i % 3]['value'],
      'qty': 20, 'used': 20 - ((i * 7) % 13), 'remaining': (i * 7) % 13,
      'expiration': i % 4 == 0 ? null : '2027-0${1 + (i % 9)}-15', 'expired': false, 'suspended': false, 'created_at': '2026-11-01 10:00:00',
    },
];

// ═══════════════ الوصولات والتذاكر ═══════════════

final _rcBase = DateTime.utc(2026, 11, 30, 9).millisecondsSinceEpoch;
const _names = ['بشير الكبيسي', 'إبراهيم علي', 'ثامر حسن', 'تقي جواد', 'جاسم محمد', 'آمنة كريم', 'حيدر سالم', 'خالد عبّاس', 'دعاء فاضل', 'ذكرى سعد'];
final _receipts = [
  for (var n = 1; n <= 40; n++)
    {
      'key': 'a:$n', 'activity_id': n, 'receipt_id': n % 3 == 0 ? n : null, 'receipt_no': n % 3 == 0 ? 1000 + n : null, 'type': 'activate',
      'at': _rcBase - n * 3600000, 'printed_at': n % 3 == 0 ? _rcBase - n * 3600000 : null, 'late': false, 'username': 'u$n', 'idx': '$n',
      'name': n % 4 == 0 ? _names[n % _names.length] : null, 'phone': null, 'amount': n % 5 == 0 ? null : 1000 * (((n * 37) % 97) + 1),
      'pay': 'cash', 'partial_amount': null, 'new_balance': null, 'package': 'FIBER 35', 'by': {'employee_id': null, 'username': 'mgr'},
      'reprints': 0, 'voided': false, 'printable': n % 5 != 0,
    },
];

const _ticketCounts = {'open': 12, 'answered': 3, 'closed': 30, 'unread': 4, 'total': 45};
final _tickets = [
  for (var k = 0; k < 30; k++)
    {
      'id': 45 - k, 'status': k % 5 == 3 ? 'answered' : 'open', 'category': const ['internet', 'speed', 'billing', 'device'][k % 4], 'subject': null,
      'subscriber': {'idx': '${45 - k}', 'username': 't${45 - k}', 'name': _names[(45 - k) % _names.length]},
      'unread': k % 7 == 0, 'seen_by_subscriber': true, 'message_count': 1 + k % 3,
      'last_author': k % 5 == 3 ? 'agent' : 'subscriber',
      'last_preview': const ['النت مقطوع من الصبح', 'السرعة بطيئة بالليل', 'أريد أعرف سعر التجديد', 'الراوتر يطفي ويشتغل'][k % 4],
      'last_activity_at': DateTime.utc(2026, 11, 30 - k ~/ 2, 10 - k % 3).toIso8601String(),
      'created_at': DateTime.utc(2026, 11, 29 - k ~/ 2, 9).toIso8601String(), 'status_by': null, 'via': 'app', 'moved': false,
      'can_reply': true, 'can_reopen': false, 'actions': const <String>[], 'image_count': k % 6 == 0 ? 1 : 0,
    },
];

Map<String, dynamic> _renew(int id, String status, int? amount, String? name, String created) => {
      'id': id, 'kind': 'renew', 'status': status, 'months': 1, 'package': {'id': '7', 'name': 'FIBER 35', 'same': true}, 'unit_price': 35000,
      'amount': amount, 'pay_method': 'zaincash', 'created_at': created, 'decided_at': status == 'accepted' ? created : null, 'done_at': null,
      'reject_reason': null, 'company_code': null, 'subscriber': {'idx': '$id', 'username': 'u$id', 'name': name}, 'current_package': 'FIBER 35',
      'note': null, 'via': 'app', 'image': {'available': false, 'expires_at': null}, 'decided_by': null, 'done_source': null,
    };
final _renews = [
  _renew(1, 'pending', 35000, 'بشير', '2026-11-30T06:00:00Z'),
  _renew(2, 'accepted', 50000, 'إبراهيم', '2026-11-29T06:00:00Z'),
  _renew(3, 'pending', null, null, '2026-11-29T05:00:00Z'),
  _renew(4, 'accepted', 25000, 'آمنة', '2026-11-28T06:00:00Z'),
  _renew(5, 'pending', 60000, 'ثامر', '2026-11-28T05:00:00Z'),
];

// ═══════════════ التسوية (كردّ الخادم: عقد settle_search) ═══════════════

const _zero = {'sum': 0, 'count': 0};
Map<String, dynamic> _settleRecord(Map<String, dynamic> r) => {
      ...r,
      'opening_balance': 0, 'cash_activations': {'sum': 70000, 'count': 2}, 'debt_payments': {'sum': 20000, 'count': 1}, 'sales_cash': _zero,
      'cash_in': 90000, 'expenses': {'sum': 15000, 'count': 1}, 'goods_purchases': _zero, 'employee_moves': _zero, 'transfer_withdrawals': _zero,
      'manager_moves': _zero, 'new_debts': _zero, 'expected_amount': 75000, 'received_amount': r['kind'] == 'opening' ? 0 : 75000, 'carried_amount': 0,
      'note': null, 'admin_username': 'mahdi', 'acting_employee_id': null, 'acting_employee_username': null,
      'voided_at': null, 'voided_by': null, 'void_reason': null, 'created_at': r['cut_at'], 'collectors': const <Object>[],
    };
Map<String, dynamic> _settleCurrent() {
  final list = _contract('settlements/server_contract_settle_search.json')['list'] as Map<String, dynamic>;
  final row0 = ((list['data'] as Map)['items'] as List).first as Map<String, dynamic>;
  return {
    'started': true,
    'head': _settleRecord(row0),
    'period': {'start_at': row0['cut_at'], 'until_at': '2026-12-01T09:00:00.000Z'},
    'cut': {'head_id': row0['id'], 'activity_id': 999, 'expense_id': 99, 'sale_id': 0, 'sale_cash_id': 0},
    'totals': {
      'opening_balance': 0, 'cash_activations': {'sum': 1260000, 'count': 36}, 'debt_payments': {'sum': 385000, 'count': 14},
      'sales_cash': {'sum': 45000, 'count': 1}, 'cash_in': 1690000, 'expenses': {'sum': 345000, 'count': 3}, 'goods_purchases': _zero,
      'employee_moves': _zero, 'transfer_withdrawals': _zero, 'manager_moves': {'sum': 100000, 'count': 1}, 'new_debts': {'sum': 70000, 'count': 2},
      'expected_amount': 1245000,
    },
    'collectors': const <Object>[],
    'can_settle': true,
    'can_void': true,
  };
}

// ═══════════════ ديون المحذوفين ═══════════════

final _deleted = [
  {'key': 'a41', 'origin': 'auto', 'name': 'حسين علي', 'username': 'hussein.a', 'phone': '9647701234567', 'manager_username': 'mahdi',
    'debt': 35000, 'at': '2026-11-22T09:00:00Z', 'note': null},
  {'key': 'a42', 'origin': 'auto', 'name': 'زهراء كاظم', 'username': 'zahraa.k', 'phone': '9647809876543', 'manager_username': 'mahdi',
    'debt': 50000, 'at': '2026-11-18T12:30:00Z', 'note': null},
  {'key': 'm7', 'origin': 'manual', 'name': 'عبّاس جبّار', 'username': 'abbas.j', 'phone': null, 'manager_username': 'ahmed.najaf',
    'debt': 20000, 'at': '2026-11-10T08:00:00Z', 'note': 'نقل لمنطقة ثانية'},
];

// ═══════════════ اليوزرات الفري (من free_users_test) ═══════════════

Map<String, dynamic> _free(int id, {String name = 'محمد علي', String user = 'review@poox', String idx = '259672', int price = 35000,
        String state = 'active', int? debt}) =>
    {
      'id': id, 'idx': idx, 'username': user, 'sub_name': name, 'sub_phone': '07702392032', 'price': price, 'state': state,
      'paid_until': state == 'pending' ? null : '2026-12-26 12:33', 'minutes_left': state == 'pending' ? null : (state == 'expired' ? -120 : 43000),
      'sas_enabled': state == 'active' ? 1 : 0, 'last_error': null, 'fail_count': 0, 'holder_from': '2026-11-26 12:30',
      if (debt != null) 'debt': debt, if (debt != null) 'debt_source': 'ledger',
    };
final _freeItems = [
  _free(1, debt: 0),
  _free(2, name: 'علاء رمح', user: 'free77@najaf', idx: '86091', price: 25000, state: 'expired', debt: 25000),
  _free(3, name: 'أبو بشير', user: 'free78@najaf', idx: '86092', price: 30000),
];
final _freeList = {
  'success': true, 'enabled': true, 'family': 'sas4', 'test': false, 'items': _freeItems,
  'summary': {'active': 2, 'expired': 1, 'pending': 0, 'ending_soon': 0, 'last30': {'sales': 3, 'total': 90000, 'paid': 65000, 'debt': 25000}},
};

// ═══════════════ طلبات الرصيد (من balance_requests_test) ═══════════════

final _balanceRequests = [
  {
    'id': 15, 'status': 'pending', 'created_at': '2026-12-01T06:40:00.000Z', 'amount': 500000, 'pay_method': 'zaincash',
    'method_label': 'حوالة زين كاش', 'has_image': true, 'image_live': true, 'note': 'رقم العمليّة 55219874',
    'sub': {'page': '31', 'sas_id': '31', 'username': 'ahmed.najaf', 'name': 'أحمد الكوفي'},
    'ai': {'status': 'done', 'verdict': 'match', 'level': 'ok', 'amount': 500000, 'lines': [{'level': 'ok', 'text': 'المبلغ بالصورة مطابق: 500,000 د.ع'}]},
  },
  {
    'id': 16, 'status': 'processing', 'unverified': true, 'created_at': '2026-12-01T05:00:00.000Z', 'amount': 200000, 'pay_method': 'loan',
    'method_label': 'آجل — دين عليه', 'sub': {'page': '32', 'sas_id': '32', 'username': 'hasan.kufa', 'name': 'حسن جبّار'},
    'attempt': {'amount': 200000, 'is_loan': true},
  },
];

// ═══════════════ المستثنون ═══════════════

const _mxGroups = [
  {'key': 'all', 'label': 'كلّ الرسائل', 'hint': 'لا تصله أيّ رسالة من النظام — ولا اليدويّة'},
  {'key': 'ops', 'label': 'التفعيل والتسديد', 'hint': 'إشعار التفعيل والتمديد وتأكيد التسديد والترحيب'},
  {'key': 'reminders', 'label': 'التذكيرات', 'hint': 'قرب الانتهاء، انتهاء الاشتراك، وتذكير الدين'},
  {'key': 'broadcast', 'label': 'التبليغات', 'hint': 'التبليغ العامّ بكلّ أنواعه'},
  {'key': 'conn', 'label': 'تنبيهات الاتصال', 'hint': 'تنبيه المشترك عن اتّصاله (الإشارة، الكيبل…)'},
];
Map<String, Object?> _mx(String name, String idx, List<String> groups, String label, {String? note}) => {
      'idx': idx, 'name': name, 'phone': '07701234567', 'groups': groups, 'label': label, 'note': note, 'by': 'mahdi', 'at': '2026-11-14T18:20:00.000Z',
    };

// ═══════════════ الصيانة والمبيعات (من field_team_test) ═══════════════

String _ago(Duration d) => DateTime.utc(2026, 12, 1, 9).subtract(d).toIso8601String();
const _fieldStatus = {
  'new': 'بانتظار الإسناد', 'assigned': 'مُسندة', 'on_way': 'في الطريق', 'working': 'قيد العمل', 'done': 'منجزة', 'failed': 'تعذّرت',
  'cancelled': 'ملغاة', 'paused': 'معلّقة',
};
Map<String, Object?> _fieldTask(int id, String status, String title, String sub, String user, {String? staff, int? staffId, String? fail, int hours = 2}) => {
      'id': id, 'title': title, 'details': null, 'status': status, 'status_label': _fieldStatus[status], 'type_id': 1, 'type_name': 'صيانة الشبكة',
      'source': 'manual', 'ticket_id': null, 'ticket_category': null,
      'subscriber': {'name': sub, 'username': user, 'phone': '07801112233', 'phone2': null, 'idx': '${4400 + id}'},
      'address': 'النجف — حيّ الأمير، قرب جامع الرحمن', 'location': {'lat': 32.0, 'lng': 44.33},
      'assigned_staff_id': staffId, 'assigned_staff_name': staff, 'fail_reason': fail, 'hold_until': null, 'hold_reason': null,
      'credentials_sent': false, 'created_by': 'mahdi', 'created_at': _ago(Duration(hours: hours)),
      'assigned_at': staff == null ? null : _ago(Duration(hours: hours - 1)), 'done_at': null, 'updated_at': _ago(const Duration(minutes: 30)),
      'actions': switch (status) {
        'done' || 'cancelled' => ['reopen'],
        'failed' || 'paused' => ['assign', 'cancel', 'reopen'],
        _ => ['assign', 'cancel'],
      },
    };
final _fieldTasks = [
  _fieldTask(105, 'new', 'النت مقطوع — بدّل الكونكتر وافحص الإشارة', 'علي حسن الموسوي', 'ali1@najaf', hours: 1),
  _fieldTask(104, 'new', 'تركيب جديد — راوتر وكيبل 30 متر', 'كرار هادي', 'karrar.h@najaf', hours: 3),
  _fieldTask(103, 'on_way', 'الإشارة ضعيفة (-27 dBm)', 'زينب كاظم', 'zainab.k@najaf', staff: 'أحمد علي', staffId: 7),
  _fieldTask(102, 'working', 'نقل الراوتر للطابق الثاني', 'حيدر سالم', 'haider.s@najaf', staff: 'أحمد علي', staffId: 7, hours: 4),
  _fieldTask(101, 'failed', 'تبديل ONU', 'مكتب مصطفى', 'mustafa.office@najaf', staff: 'حسين كاظم', staffId: 8, fail: 'المشترك غير موجود', hours: 6),
];
final _fieldStaff = [
  {'id': 7, 'kind': 'own', 'full_name': 'أحمد علي', 'phone': '07701234567', 'address': 'حيّ الجامعة', 'role': 'tech', 'role_label': 'فنّي صيانة',
    'is_active': true, 'username': 'ahmed.tech', 'employee_id': null, 'last_login_at': _ago(const Duration(hours: 3)),
    'last_seen_at': _ago(const Duration(minutes: 2)), 'active_tasks': 2, 'created_at': '2026-11-23T05:00:00Z'},
  {'id': 8, 'kind': 'employee', 'full_name': 'حسين كاظم', 'phone': null, 'address': null, 'role': 'both', 'role_label': 'صيانة ومبيعات',
    'is_active': true, 'username': 'hussein', 'employee_id': 31, 'last_login_at': _ago(const Duration(days: 1)), 'last_seen_at': _ago(const Duration(hours: 5)),
    'active_tasks': 0, 'created_at': '2026-11-23T05:10:00Z'},
];
final _fieldTypes = [
  {'id': 1, 'name': 'صيانة الشبكة', 'ticket_categories': ['internet', 'device'], 'assign_mode': 'auto', 'default_staff_id': 7, 'sort_order': 0, 'is_active': true},
  {'id': 2, 'name': 'تركيب جديد', 'ticket_categories': <String>[], 'assign_mode': 'manual', 'default_staff_id': null, 'sort_order': 1, 'is_active': true},
];

/// بيئة الاختبار بلا خطّ إيموجي (الهاتف يرسمه) ⇒ مربّعاتٌ في الصور لا تمثّل التطبيق — تُحذف من نصوص التصوير وحدها.
String _noEmoji(String s) => s
    .replaceAll(RegExp(r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}\u{200D}\u{23E9}-\u{23FF}]', unicode: true), '')
    .replaceAll(RegExp(r'[ \t]+\n'), '\n')
    .replaceAll(RegExp(r'\n[ \t]+'), '\n');

// ═══════════════ المشروع الوطنيّ (من list_sort_portal_test و national_more_test و national_map_test) ═══════════════

/// تُفعَّل في نماذج الوطنيّ وحدها (صفحةٌ وطنيّة): المشتركون بشكل الوطنيّ.
bool designV4National = false;

Map<String, Object?> _natSub(String idx, String name, {String zone = 'FBG2251-2', String status = 'Active', bool suspended = false, int days = 10, bool online = false}) => {
      'idx': idx, 'username': 'FBG2251F2P$idx', 'firstname': name, 'remaining_days': days, 'is_online': online ? 1 : 0,
      'parent_username': zone, 'profile_name': 'BASIC',
      'watani': {'zone': zone, 'zoneId': zone, 'status': status, 'suspended': suspended},
    };

Map<String, Object?> _natSubscribers() => {
      'success': true,
      'data': [
        _natSub('1', 'علي حسن', online: true, days: 18),
        _natSub('2', 'زينب كاظم', status: 'Expired', days: -3),
        _natSub('3', 'حيدر جبّار', suspended: true, days: 4),
        _natSub('4', 'سارة محمود', days: 25, online: true),
        _natSub('5', 'مريم عبد الله', zone: 'FBG2260-5', days: 9, online: true),
        _natSub('6', 'مصطفى كريم', zone: 'FBG2260-5', status: 'Expired', days: -12),
      ],
    };

const _natNames = ['بشير الكبيسي', 'إبراهيم علي', 'ثامر حسن', 'تقي جواد', 'زهراء كاظم', 'مريم عبد الله'];
String _natIso(int d, [int h = 9]) => '2026-11-${d.toString().padLeft(2, '0')} ${h.toString().padLeft(2, '0')}:00:00';
const _natCaps = {'wallet': true, 'revenue': true, 'sessions': true, 'team': true, 'reports': true, 'notifications': true, 'announcements': true};

Map<String, Object?> _natPage(List<Map<String, Object?>> rows, int total, int size, Map<String, dynamic> q, [Map<String, Object?> extra = const {}]) => {
      'success': true, 'data': rows, 'total': total, 'page': int.tryParse('${q['page'] ?? 1}') ?? 1, 'size': size,
      'page_count': (total / size).ceil(), 'filters': <String, Object?>{}, 'fetched_at': '2026-12-01T09:00:00Z', 'stale': false, ...extra,
    };

final _natTeam = <Map<String, Object?>>[
  {'id': 'm1', 'name': 'زيد كريم', 'username': 'zaid', 'role': {'code': 'ContractorAgent', 'label': 'وكيل'}, 'is_main': false,
    'wallet_limit': {'limited': true, 'amount': 50000}, 'last_login_at': _natIso(29)},
  {'id': 'm2', 'name': 'إبراهيم علي', 'username': null, 'username_masked': '•••4567', 'role': {'code': 'Admin', 'label': 'مدير'}, 'is_main': false,
    'wallet_limit': {'limited': false, 'amount': null}, 'last_login_at': null},
  {'id': 'm3', 'name': 'agent10', 'username': 'agent10', 'role': null, 'is_main': true, 'wallet_limit': null, 'last_login_at': _natIso(30)},
  {'id': 'm4', 'name': 'آمنة حسن', 'username': 'amna', 'role': {'code': 'Technician', 'label': 'فنّي'}, 'is_main': false,
    'wallet_limit': {'limited': true, 'amount': 10000}, 'last_login_at': _natIso(28)},
];

/// تذكرةٌ بتفاصيلها وتعليقاتها (national_ticket_push_test بالشكل نفسه).
Map<String, Object?> _natTicket(String id) => {
      'success': true,
      'data': {
        'id': id, 'display_id': 'cc-26110', 'title': 'انقطاع الخدمة — ضوء أحمر', 'status': 'In Progress',
        'details': 'الزبون بلا خدمة منذ الصباح، والضوء الأحمر على الجهاز. جرّب إعادة التشغيل بلا فائدة.',
        'customer': {'id': '0', 'name': 'بشير الكبيسي'}, 'zone': {'id': 'FBG885-3', 'name': 'FBG885-3'}, 'created_at': _natIso(30, 9),
        'comments': [
          {'id': 'c1', 'text': 'تمّ استلام البلاغ وتحويله للفنّي', 'by': 'مركز الاتصال', 'by_type': 'Agent', 'at': _natIso(30, 10)},
          {'id': 'c2', 'text': 'الفنّي في الطريق — الكيبل مقطوع عند العمود', 'by': 'الدعم', 'by_type': 'Agent', 'at': _natIso(30, 12)},
        ],
        'can': {'comment': true, 'schedule': true},
      },
    };

/// مهمّةٌ بتفاصيلها (national_task_sheet_test).
Map<String, Object?> _natTask(String id) => {
      'success': true,
      'data': {
        'id': id, 'title': 'Maintenance', 'type': 'maintenance', 'status': 'in progress', 'description': 'ضعف إشارة عند المشترك',
        'created_at': _natIso(29, 10), 'modified_at': _natIso(30, 9), 'closed_at': null,
        'customer': {'id': '1721001', 'name': 'مريم عبد الله'}, 'zone': {'id': 'FBG885-3', 'name': 'FBG885-3'},
        'address': 'بغداد، الكرادة، محلّة 905', 'line_of_business': 'FTTH', 'request_id': null, 'ticket': {'id': 't1', 'name': 'cc-26104567'},
        'comments': [
          {'id': 'c1', 'text': 'الفنّي في الطريق', 'by': 'مركز الاتصال', 'by_type': 'Agent', 'at': _natIso(30, 9)},
        ],
        'comments_total': 1, 'comments_locked': false, 'can': {'comment': true},
      },
      'fetched_at': '2026-12-01T09:00:00Z', 'stale': false,
    };

Map<String, Object?>? _national(String p, Map<String, dynamic> q) {
  final ticket = RegExp(r'^/api/v2/ftth/tickets/([^/]+)$').firstMatch(p);
  if (ticket != null) return _natTicket(ticket[1]!);
  final task = RegExp(r'^/api/v2/ftth/tasks/([^/]+)$').firstMatch(p);
  if (task != null) return _natTask(task[1]!);
  // الاشتراك 555: ربطه بالشبكة وجهازه وشحن محفظته (national_device_install_test / national_wallet_topup_test)
  if (p == '/api/v2/ftth/subscriptions/555/network') {
    return {
      'success': true,
      'data': {
        'zone_id': 'FBG2251-2', 'fdt': {'id': 'd1', 'name': 'FBG2251-2'}, 'fat': {'id': 'f8', 'name': 'FAT8'}, 'locked': false,
        'fdts': [{'id': 'd1', 'name': 'FBG2251-2'}],
        'fats': [{'id': 'f7', 'name': 'FAT7'}, {'id': 'f8', 'name': 'FAT8'}],
      },
    };
  }
  if (p == '/api/v2/ftth/subscriptions/555/device') {
    return {
      'success': true,
      'data': {
        'username': 'f0885-555', 'serial': 'ZTEGC0FFEE01', 'vendor': {'id': 'v-zte', 'name': 'zte'}, 'mac': '11:22:33:44:55:66',
        'locked_mac': null, 'locked': false,
        'vendors': [{'id': 'v-hw', 'name': 'huawei'}, {'id': 'v-zte', 'name': 'zte'}],
        'password_rule': {'pattern': r'^[a-zA-Z!@#$%^&*()_+{}\[\]:;<>,.?~\-=_|\d]{3,30}$', 'description': 'من ٣ إلى ٣٠ خانة، بلا حروفٍ عربيّة'},
        'password': 'Ab12345678',
      },
    };
  }
  if (p == '/api/v2/ftth/subscriptions/555/wallet/topup') {
    return {
      'success': true,
      'data': {
        'transfer': {'ok': true, 'reason': null}, 'card': {'ok': true, 'reason': null}, 'partner_balance': 1250000, 'customer_balance': 5000,
        'target': {'name': 'مريم عبد الله', 'phone': '•••4567'}, 'limits': {'min': 1000, 'max': 1000000, 'step': 250}, 'recent': null,
      },
    };
  }
  if (p == '/api/v2/ftth/onboarding/meta') {
    return {
      'success': true,
      'data': {
        'zones': [{'id': 'z-1', 'name': 'FBG885-3'}, {'id': 'z-2', 'name': 'FBG2260-5'}],
        'plans': [
          {'name': 'FIBER 35', 'title': 'فايبر 35', 'speed': '35 Mbps', 'price': 35000},
          {'name': 'FIBER 75', 'title': 'فايبر 75', 'speed': '75 Mbps', 'price': 50000},
        ],
        'install_options': [{'id': 'o-1', 'name': 'تركيب مجّانيّ', 'price': 0}, {'id': 'o-2', 'name': 'تركيب سريع', 'price': 25000}],
        'contract_text': 'بنود العقد', 'rules': {'card_years': 10, 'card_warn_days': 30},
      },
    };
  }
  switch (p) {
    case '/api/v2/ftth/lookups':
      final zones = [{'id': 'FBG885-3', 'name': 'FBG885-3'}, {'id': 'FBG2260-5', 'name': 'FBG2260-5'}];
      return {
        'success': true, 'beta': true, 'can_write': false, 'zones': zones,
        'data': {'zones': zones, 'beta': true, 'caps': _natCaps, 'portal_locks': {'revenue': null, 'sessions': null}},
      };
    case '/api/v2/ftth/counts':
      return {'success': true, 'beta': true, 'requests_action_required': 1};
    case '/api/v2/ftth/tickets':
      return _natPage([
        for (var i = 0; i < 5; i++)
          {'id': 't$i', 'display_id': 'cc-2611$i', 'source': 'agent', 'title': const ['انقطاع الخدمة', 'بطء الإنترنت', 'تبديل جهاز', 'نقل خدمة', 'كيبل مقطوع'][i],
            'summary': const ['لا إنترنت منذ الصباح', 'السرعة أقلّ من الباقة', 'الراوتر لا يشتغل', 'انتقل لبيت جديد', 'الكيبل مقطوع عند العمود'][i],
            'status': const ['New', 'In Progress', 'Contractor Feedback', 'Closed', 'Resolved'][i], 'customer': {'id': '$i', 'name': _natNames[i]}, 'zone': {'id': 'FBG885-3', 'name': 'FBG885-3'},
            'created_at': _natIso(30 - i, 9 + i)},
      ], 40, 12, q);
    case '/api/v2/ftth/requests':
      return _natPage([
        for (var i = 0; i < 4; i++)
          {'id': 'r$i', 'title': 'طلب', 'type': 'CustomerOnboardingRequest', 'type_label': 'Customer Onboarding Request',
            'status': const ['New', 'InProgress', 'Done', 'Done'][i], 'created_at': _natIso(30 - i), 'customer': {'id': '$i', 'name': _natNames[i]},
            'username': 'FBG885F15P$i', 'zone': 'FBG885-3'},
      ], 60, 25, q, {'summary': const <Object>[]});
    case '/api/v2/ftth/tasks':
      return _natPage([
        for (var i = 0; i < 4; i++)
          {'id': 'k$i', 'title': const ['Connect Customer', 'Maintenance', 'Sign Contract', 'Connect Customer'][i],
            'status': const ['Not Started', 'In Progress', 'Completed', 'Open'][i], 'due_at': _natIso(30 - i),
            'created_at': _natIso(20 + i), 'customer': {'id': '$i', 'name': _natNames[i]}, 'zone': 'FBG885-3'},
      ], 60, 25, q, {'summary': {'open': 3, 'completed': 1, 'due_today': 1, 'due_week': 2, 'due_next7': 2, 'total': 4}});
    case '/api/v2/ftth/sessions':
      return _natPage([
        for (var i = 0; i < 5; i++)
          {'username': 'FBG885F15P$i', 'customer': {'id': '$i', 'name': _natNames[i]}, 'zone': {'id': 'FBG885-3', 'name': 'FBG885-3'},
            'subscription': {'id': '1329$i', 'name': 'BASIC', 'expired': false}, 'started_at': _natIso(30, 7 + i), 'ip': '10.20.30.${10 + i}',
            'mac': 'AA:BB:CC:DD:EE:0$i', 'session_time': 3600 * (i + 2), 'download_bytes': (i + 1) * 1024 * 1024 * 1024, 'upload_bytes': (i + 1) * 120 * 1024 * 1024},
      ], 80, 25, q, {'status': 'online', 'filtered_in_page': false});
    case '/api/v2/ftth/wallet':
    case '/api/v2/ftth/transfers':
      // محفظتي: التجديد خصمٌ (سالب ⇒ «−» أحمر)، والشحن إضافة؛ «المنفّذ» أنت أو عضو «فريقي»
      return _natPage([
        for (var i = 0; i < 5; i++)
          {'id': 'w$i', 'at': _natIso(30 - i, 10 + i), 'type': i == 2 ? 'WALLET_TOPUP' : 'PLAN_RENEW', 'amount': i == 2 ? 500000 : -35000,
            'currency': 'IQD', 'method': 'Wallet', 'paid_by': 'Partner', 'wallet_type': 'Main', 'by': i == 1 ? 'team' : 'me',
            if (i == 1) 'by_name': 'زيد كريم',
            if (i != 2) ...{'username': 'FBG885F15P$i', 'customer': {'id': '$i', 'name': _natNames[i]},
              'subscription': {'id': '1329$i', 'name': 'BASIC', 'ends': '2026-12-${30 - i} 09:00:00'}}},
      ], 150, 50, q, {'sum': 640000, 'balance': {'balance': 1000000, 'commission': 45000, 'currency': 'IQD', 'limit': null}, 'caps': {'transfers': true}});
    case '/api/v2/ftth/transactions':
      return _natPage([
        for (var i = 0; i < 5; i++)
          {'id': 'w$i', 'at': _natIso(30 - i, 10 + i), 'type': i == 2 ? 'WALLET_TOPUP' : 'PLAN_RENEW', 'amount': i == 2 ? 500000 : 35000, 'currency': 'IQD',
            'method': 'Wallet', 'paid_by': 'Partner', 'username': 'FBG885F15P$i', 'customer': {'id': '$i', 'name': _natNames[i]}},
      ], 150, 50, q, {'sum': 640000, 'balance': {'balance': 1000000, 'commission': 45000, 'currency': 'IQD', 'limit': null}, 'caps': {'transfers': true}});
    case '/api/v2/ftth/team':
      return _natPage(_natTeam, _natTeam.length, 25, q, {'beta': true});
    case '/api/v2/ftth/reports/zones':
      return {
        'success': true, 'beta': true,
        'data': [
          {'zone_id': 'FBG885-3', 'zone': 'FBG885-3', 'total': 120, 'active': 70, 'expired': 50, 'suspended': 3},
          {'zone_id': 'FBG2260-5', 'zone': 'FBG2260-5', 'total': 90, 'active': 85, 'expired': 5, 'suspended': 0},
          {'zone_id': 'AKR1', 'zone': 'AKR1', 'total': 30, 'active': 10, 'expired': 20, 'suspended': 1},
        ],
        'totals': {'total': 240, 'active': 165, 'expired': 75, 'suspended': 4},
      };
    case '/api/v2/ftth/reports/sessions':
      return {
        'success': true, 'beta': true,
        'data': [
          {'zone_id': 'FBG885-3', 'online': 40, 'offline': 80, 'total': 120},
          {'zone_id': 'FBG2260-5', 'online': 60, 'offline': 30, 'total': 90},
          {'zone_id': 'AKR1', 'online': 5, 'offline': 25, 'total': 30},
        ],
        'totals': {'total': 240, 'online': 105, 'offline': 135},
      };
    case '/api/v2/ftth/notifications':
      if (q['tab'] == 'announcements') {
        return {
          'success': true, 'tab': 'announcements', 'total': 1, 'page': 1, 'size': 20, 'page_count': 1,
          'data': [{'id': 'a1', 'title': 'صيانة مجدولة', 'body': 'صيانة ليلة الجمعة من 2 إلى 4 فجراً', 'at': _natIso(29, 10), 'pinned': true, 'link': null}],
        };
      }
      return {
        'success': true, 'tab': 'notifications', 'total': 3, 'page': 1, 'size': 20, 'page_count': 1,
        'data': [
          {'id': 'n1', 'title': 'تمّ تفعيل اشتراك', 'body': 'اشتراك FBG885F15P1 فُعّل', 'at': _natIso(30, 8), 'read': false, 'type': 'ServiceActivation', 'link': null},
          {'id': 'n2', 'title': 'تذكرة جديدة', 'body': 'cc-26112', 'at': _natIso(29, 18), 'read': true, 'type': '', 'link': null},
          {'id': 'n3', 'title': 'تحويل إلى محفظتك', 'body': 'وصل تحويل من الشركة', 'at': _natIso(28, 12), 'read': true, 'type': '', 'link': null},
        ],
      };
    case '/api/v2/ftth/fat-map':
      return {
        'success': true,
        'data': {
          'items': {
            '1': {'fat': {'id': 'f7', 'name': 'FAT7'}, 'fdt': {'id': 'd1', 'name': 'FBG2251-2'}, 'port': 3},
            '2': {'fat': {'id': 'f7', 'name': 'FAT7'}, 'fdt': {'id': 'd1', 'name': 'FBG2251-2'}, 'port': 1},
            '5': {'fat': {'id': 'f2', 'name': 'FAT2'}, 'fdt': {'id': 'd2', 'name': 'FBG2260-5'}, 'port': 8},
          },
          'known': 3, 'total': 3, 'warming': false,
        },
      };
    case '/api/v2/ftth/geo':
      return {
        'success': true,
        'data': {
          'zones': [{'ref': 'FBG2251', 'name': 'FBG2251', 'point': {'lat': 33.22, 'lng': 44.53}, 'polygon': null}],
          'fats': [{'ref': 'FAT7-FBG2251', 'name': 'FAT7-FBG2251', 'point': {'lat': 33.229, 'lng': 44.532}, 'polygon': null}],
        },
      };
  }
  return null;
}

// ═══════════════ فايبر اكس (من activate_fiberx_sheet_test و fiberx_entertainment_test و fiberx_topup_api) ═══════════════

/// تُفعَّل في نماذج فايبر اكس وحدها: ورقة التجديد بعقد فايبر اكس (باقاتٌ بكلفتها، السعر بعد الخصم).
bool designV4FiberX = false;

const fiberxActivation = {
  'success': true,
  'data': {
    'provider': 'fiberx', 'idx': '3', 'username': 'hussein77', 'profile_name': 'لايت', 'profile_id': 13,
    'user_price': 40000, 'base_price': 40000, 'price_after_discount': 35000, 'discount_amount': 5000, 'price_source': 'sell_price',
    'custom_price': null, 'overridden_discount': 0, 'needs_repricing': false, 'current_balance': 0, 'manager_balance': 500000,
    'packages': [
      {'id': 13, 'name': 'لايت', 'price': 40000, 'cost': 35000, 'days': 30},
      {'id': 20, 'name': 'برو', 'price': 50000, 'cost': 45000, 'days': 30},
      {'id': 27, 'name': 'ألترا', 'price': 65000, 'cost': 58000, 'days': 30},
    ],
    'package_change_allowed': true,
  },
};

Map<String, Object?>? _fiberx(String p) {
  switch (p) {
    case '/api/v2/fiberx/topup/options':
      return {
        'success': true, 'enabled': true,
        'data': {
          'methods': [
            {'id': 1, 'provider': 'zaincash', 'name': 'زين كاش', 'walletName': 'ZainCash', 'minAmount': 5000, 'maxAmount': 5000000},
            {'id': 2, 'provider': 'qicard', 'name': 'كي كارد', 'walletName': 'Qi Card', 'minAmount': 10000, 'maxAmount': 3000000},
          ],
          'wallet': {'balance': 1250000, 'spendable': 1180000},
        },
      };
    case '/api/v2/fiberx/entertainment':
      return {
        'success': true,
        'summary': {'total': 14, 'active': 9, 'expired': 4, 'near_expiry': 1},
        'data': [
          {'username': 'ent.ali', 'name': 'علي حسن', 'phone': '07700000001', 'package': 'TOD', 'status': 'active', 'status_label': 'فعّال',
            'expiry': '2026-12-29 00:00:00', 'remaining_days': 28, 'months': 1},
          {'username': 'ent.zainab', 'name': 'زينب كاظم', 'phone': '07700000002', 'package': 'Ultimate', 'status': 'active', 'status_label': 'فعّال',
            'expiry': '2027-02-01 00:00:00', 'remaining_days': 62, 'months': 3},
          {'username': 'ent.hasan', 'name': 'حسن جبّار', 'phone': '07700000003', 'package': 'TOD', 'status': 'near_expiry', 'status_label': 'على وشك',
            'expiry': '2026-12-03 00:00:00', 'remaining_days': 2, 'months': 1},
          {'username': 'ent.maryam', 'name': 'مريم عبد الله', 'phone': '07700000004', 'package': 'Shahid VIP', 'status': 'expired', 'status_label': 'منتهٍ',
            'expiry': '2026-11-10 00:00:00', 'remaining_days': -21, 'months': 1},
          {'username': 'ent.mustafa', 'name': 'مصطفى كريم', 'phone': '07700000005', 'package': 'Ultimate', 'status': 'expired', 'status_label': 'منتهٍ',
            'expiry': '2026-09-01 00:00:00', 'remaining_days': -91, 'months': 6},
        ],
      };
  }
  return null;
}


// ═══════════════ «تنبيهات الوكيل» و«جهّز حسابك» (من agent_alerts_test و setup_guide_shots_test) ═══════════════

/// تُفعَّل في نموذج «تنبيهات الوكيل» وحده.
bool designV4AgentAlerts = false;

/// تُفعَّل في نماذج «جهّز حسابك» و«شرح الأقسام» وحدها.
bool designV4Setup = false;

int _agoMs(Duration d) => DateTime.now().subtract(d).millisecondsSinceEpoch;

Map<String, Object?> _agentAlertsStatus() => {
      'success': true,
      'data': {
        'available': true, 'dry_run': false, 'enabled': true, 'notify_up': true, 'can_use': true, 'can_edit': true, 'remote': null,
        'devices': 14, 'monitored': 14, 'network_down': false,
        'down': [
          {'id': 3, 'name': 'سكتر برج الزهراء ٢', 'type': 'sector', 'place': 'برج «الحيدريّة»', 'since_ms': _agoMs(const Duration(minutes: 12))},
          {'id': 13, 'name': 'أولت الكورنيش', 'type': 'other', 'since_ms': _agoMs(const Duration(minutes: 25))},
        ],
        'quiet': [
          {'id': 6, 'name': 'سويتش غرفة البرج', 'until_ms': DateTime.now().add(const Duration(minutes: 40)).millisecondsSinceEpoch},
        ],
        'last_app_ms': _agoMs(const Duration(minutes: 2)), 'last_vpn_ms': null,
      },
    };

Map<String, Object?> _agentAlertsLog() => {
      'success': true,
      'data': {
        'available': true,
        'items': [
          {'id': 9, 'kind': 'tower_down', 'title': '🔴 طفى برج «الحيدريّة»', 'detail': 'كلّ أجهزته (3) لا تستجيب منذ 3 د', 'push': 'sent',
            'at_ms': _agoMs(const Duration(minutes: 9))},
          {'id': 8, 'kind': 'up', 'title': '🟢 رجع «لنك الكورنيش 60G»', 'detail': 'بعد 12 د انقطاع', 'push': 'sent', 'at_ms': _agoMs(const Duration(hours: 1))},
          {'id': 7, 'kind': 'blip', 'title': 'انقطع «سكتر الحيدريّة ١» ورجع', 'detail': 'انقطع 3 د ثمّ رجع قبل الإشعار', 'push': 'none',
            'at_ms': _agoMs(const Duration(hours: 2))},
        ],
      },
    };

Map<String, Object?> _setupGuide() => {
      'success': true,
      'data': {
        'enabled': true,
        'hidden': false,
        'steps': [
          {'id': 'channel', 'done': true, 'skipped': false, 'detail': 'تلغرام مربوط'},
          {'id': 'autoMessages', 'done': false, 'skipped': false, 'detail': null},
          {'id': 'prices', 'done': false, 'skipped': true, 'detail': null},
          {'id': 'agentCode', 'done': true, 'skipped': false, 'detail': 'مفعّل · 38 مشترك دخلوا التطبيق'},
          {'id': 'devices', 'done': true, 'skipped': false, 'detail': '12 جهاز · 3 أبراج'},
          {'id': 'employees', 'done': false, 'skipped': false, 'detail': null},
          {'id': 'expenses', 'done': false, 'skipped': false, 'detail': null},
        ],
      },
    };
