import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/field_team_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/screens/app_modules.dart';
import 'package:rad_mysvcs/screens/field_team/field_task_screen.dart';
import 'package:rad_mysvcs/screens/field_team/field_team_screen.dart';
import 'package:rad_mysvcs/screens/field_team/field_team_widgets.dart';
import 'package:rad_mysvcs/screens/field_team/field_ticket_task.dart';
import 'package:rad_mysvcs/core/util/bidi.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/field_team/field_check_send.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_check_screen.dart';
import 'package:rad_mysvcs/services/connection_alerts.dart';
import 'package:rad_mysvcs/services/subscribers_check.dart';
import 'package:rad_mysvcs/services/vpn_now.dart';
import 'package:rad_mysvcs/services/fcm_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «الصيانة والمبيعات» بتطبيق المدير (٢٣ نوفمبر — الخادم server/fieldTeam، الموقع 7ccfb8e مرجع الشكل والنصوص):
///   • النموذج والنداءات: الملخّص وأكواده، القائمة ومعاملاتها، أجسام الإنشاء والإسناد والإلغاء والملاحظة والفريق والأنواع، ورسالة
///     الخادم العربيّة كما هي عند الرفض، والصورة المحذوفة.
///   • البند في «قوائم أخرى»: غائبٌ ما لم يُفتح، مقفلٌ بمكانه للموظّف، ورقم «بانتظار الإسناد» للمدير، ولا قسم لـFTTH القديم.
///   • الشاشات على ٣٢٠–٤٨٠ × ١٫٠/١٫٢ بلا قصٍّ ولا فيض، ومسارات المدير: مهمّةٌ جديدة لمشتركٍ من مشتركيه، والإسناد والإلغاء بسبب
///     والملاحظة، والحساب الميدانيّ وبيانات دخوله، والنوع التلقائيّ الذي لا يُحفظ بلا شخصه، ونوع التذكرة المأخوذ مقفلاً باسم صاحبه.

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Map<String, dynamic> _staff7() => {
      'id': 7,
      'kind': 'own',
      'full_name': 'أحمد علي',
      'phone': '07701234567',
      'address': 'حيّ الجامعة',
      'role': 'tech',
      'role_label': 'فنّي صيانة',
      'is_active': true,
      'username': 'ahmed.tech',
      'employee_id': null,
      'last_login_at': _ago(const Duration(hours: 3)),
      'last_seen_at': _ago(const Duration(minutes: 2)),
      'active_tasks': 2,
      'created_at': '2026-11-23T05:00:00Z',
    };

Map<String, dynamic> _staff8() => {
      'id': 8,
      'kind': 'employee',
      'full_name': 'حسين كاظم',
      'phone': null,
      'address': null,
      'role': 'both',
      'role_label': 'صيانة ومبيعات',
      'is_active': false,
      'username': 'hussein',
      'employee_id': 31,
      'last_login_at': null,
      'last_seen_at': null,
      'active_tasks': 0,
      'created_at': '2026-11-23T05:10:00Z',
    };

Map<String, dynamic> _task(int id, String status,
        {String? staff,
        int? staffId,
        bool ticket = false,
        String? fail,
        String? phone2,
        String? holdUntil,
        String? hold,
        bool creds = false}) =>
    {
      'id': id,
      'title': 'النت مقطوع عند المشترك — بدّل الكونكتر وافحص الإشارة',
      'details': 'المشترك يقول إنّ الراوتر يضيء أحمر منذ الصباح',
      'status': status,
      'status_label': kFieldStatusLabels[status],
      'type_id': 1,
      'type_name': 'صيانة الشبكة',
      'source': ticket ? 'ticket' : 'manual',
      'ticket_id': ticket ? 55 : null,
      'ticket_category': ticket ? 'internet' : null,
      'subscriber': {'name': 'علي كريم', 'username': 'ali.k@sn', 'phone': '07801112233', 'phone2': phone2, 'idx': '4411'},
      'address': 'حيّ الجامعة — قرب جامع الرحمن، الشارع الثالث',
      'location': {'lat': 30.5085, 'lng': 47.7804},
      'assigned_staff_id': staffId,
      'assigned_staff_name': staff,
      'fail_reason': fail,
      'hold_until': holdUntil,
      'hold_reason': hold,
      'credentials_sent': creds,
      'created_by': 'mahdi',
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

/// صفحتان أخريان للمدير نفسه («فريق واحد لكلّ صفحاتك»): اسمٌ قصير، واسمٌ طويل بيوزرٍ بلا فراغات (يلتفّ ولا يُقصّ).
Map<String, dynamic> _teamB() => {'page': 'earthlink:1025', 'label': 'ايرث لنك — omar.main@erth', 'staff_count': 3};
Map<String, dynamic> _teamC() =>
    {'page': 'nbtel-s2:7942', 'label': 'النبراس للإنترنت والاتّصالات — omar@erth@nbtel-s2-7942', 'staff_count': 12};
const _teamBusy = 'لهذه الصفحة مهامّ جارية عند فريقها الحاليّ — أنهِها أو أعدها «بانتظار الإسناد» أوّلاً';

class _FieldServer implements HttpClientAdapter {
  _FieldServer(this.inner);
  final HttpClientAdapter inner;

  Map<String, dynamic> summary = {
    'success': true,
    'available': true,
    'can_manage': true,
    'counts': {'new': 1, 'active': 1, 'failed': 1, 'done_today': 4},
    'staff_count': 2,
  };
  List<Map<String, dynamic>> staff = [_staff7(), _staff8()];
  List<Map<String, dynamic>> types = [
    {
      'id': 1,
      'name': 'صيانة الشبكة',
      'ticket_categories': ['internet', 'device'],
      'assign_mode': 'auto',
      'default_staff_id': 7,
      'sort_order': 0,
      'is_active': true
    },
    {
      'id': 2,
      'name': 'تركيب جديد',
      'ticket_categories': <String>[],
      'assign_mode': 'manual',
      'default_staff_id': null,
      'sort_order': 1,
      'is_active': true
    },
  ];
  final categories = [
    {'key': 'internet', 'label': 'انقطاع أو بطء'},
    {'key': 'account', 'label': 'الاشتراك والدفع'},
    {'key': 'device', 'label': 'الراوتر والجهاز'},
    {'key': 'other', 'label': 'أخرى'},
  ];
  List<Map<String, dynamic>> tasks = [
    _task(101, 'new', ticket: true),
    _task(102, 'on_way', staff: 'أحمد علي', staffId: 7),
    _task(103, 'failed', staff: 'أحمد علي', staffId: 7, fail: 'المشترك غير موجود في البيت'),
    // ٢٦ نوفمبر: مؤجّلةٌ برقمٍ ثانٍ
    _task(104, 'paused',
        staff: 'أحمد علي',
        staffId: 7,
        phone2: '07709998877',
        holdUntil: DateTime.now().toUtc().add(const Duration(hours: 20)).toIso8601String(),
        hold: 'طلب المشترك التأجيل لباجر'),
  ];

  /// كلّ كتابة: (الطريقة، المسار، الجسم).
  final writes = <(String, String, Map<String, dynamic>)>[];

  /// كلّ قراءة للقائمة: معاملاتها.
  final listQueries = <Map<String, dynamic>>[];

  /// «حوّلها مهمّة»: مهامّ التذاكر (رقم التذكرة ⇒ مهمّتها)، ومعرّفات كلّ سؤال.
  Map<String, Object> ticketTasks = {};
  final ticketTaskQueries = <String>[];

  /// ردّ الكتابة القادمة: (status, body) — null ⇒ نجاح.
  (int, Object)? nextWrite;

  /// قراءات كلمة مرور المشترك (بيانات الدخول للفنّي — ٢٦ نوفمبر)، وأسئلة الحركات.
  final passwordReads = <String>[];
  final activityQueries = <String>[];

  /// «مهامّ الفحص» (٩ ديسمبر): المهامّ المفتوحة بمفتاح المشترك، و«أرسل للصيانة» يجد مفتوحةً؟ وإعدادات التلقائيّ.
  Map<String, Object> openTasks = {};
  bool fromCheckExisted = false;
  int openTaskReads = 0;
  Map<String, dynamic> checkSettings = {
    'success': true,
    'settings': {
      'auto_on': false,
      'kinds': ['cable', 'signal', 'fiber_rx'],
      'signal_dbm': -72,
      'hour_from': 9,
      'hour_to': 21,
      'max_open': 8,
      'cancel_on_ok': true,
      'reopen_days': 7,
      'custom': false,
    },
    'alerts': {'enabled': true, 'mode': 'manual'},
    'can_edit': true,
  };

  /// «فريق واحد لكلّ صفحاتك» (١١ ديسمبر): null = خادمٌ أقدم بلا المسار (404). PUT/DELETE يبدّلان الملخّص والفريق والإعدادات معه.
  Map<String, dynamic>? teamShare;

  /// الصفحات التي يصحّ استخدام فريقها بعد «إيقاف المشاركة».
  List<Map<String, dynamic>> teamAfterStop = [_teamB()];
  int teamShareReads = 0;

  /// ترويسة توكن الحساب (x-account-token) كما وصلت مع كلّ نداءٍ لمسار المشاركة (null = بلا ترويسة)، ومع بقيّة مسارات القسم.
  final List<String?> shareTokens = [];
  final List<String?> otherTokens = [];

  /// يضع الخادم في حال «تستخدم فريق [c]»: الملخّص باسمه وعدده، والقائمة قائمته، والإعدادات مقفلة.
  void useTeam(Map<String, dynamic> c, {bool canEdit = true}) {
    final ref = {'page': c['page'], 'label': c['label']};
    final rest = [
      for (final x in ((teamShare?['candidates'] as List?) ?? const []).cast<Map<String, dynamic>>())
        if (x['page'] != c['page']) x
    ];
    teamShare = {'success': true, 'team': c, 'lends_to': <Object>[], 'candidates': rest, 'can_edit': canEdit};
    summary = {...summary, 'staff_count': c['staff_count'], 'team': ref};
    staff = [
      {..._staff7(), 'id': 21, 'kind': 'employee', 'full_name': 'عمر ايرث', 'username': 'omar@erth', 'employee_id': 601},
      {..._staff8(), 'id': 22, 'full_name': 'حسين الميدانيّ', 'username': 'hussein.f'},
      {..._staff8(), 'id': 23, 'kind': 'own', 'full_name': 'مصطفى', 'username': 'mustafa.s', 'employee_id': null},
    ];
    checkSettings = {...checkSettings, 'can_edit': false, 'team': ref};
  }

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType]
      });

  Map<String, dynamic>? _taskById(int id) {
    for (final t in tasks) {
      if (t['id'] == id) return t;
    }
    return null;
  }

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final m = o.method.toUpperCase();
    final p = o.path;
    if (p == '/api/v2/employees' && m == 'GET') {
      return _json(200, {
        'success': true,
        'data': [
          {'id': 31, 'username': 'hussein', 'full_name': 'حسين كاظم', 'is_active': true},
          {'id': 32, 'username': 'zaid', 'full_name': 'زيد حسن', 'is_active': true},
          {'id': 33, 'username': 'old', 'full_name': 'موظّف معطّل', 'is_active': false},
        ],
      });
    }
    if (p == '/api/subscribers/search' && m == 'GET') {
      final q = '${o.queryParameters['search'] ?? ''}';
      return _json(200, {
        'success': true,
        'data': [
          if ('علي كريم ali.k@sn'.contains(q))
            {'idx': '4411', 'username': 'ali.k@sn', 'firstname': 'علي', 'lastname': 'كريم', 'phone': null},
          if ('علياء'.contains(q))
            {
              'idx': '4412',
              'username': 'alyaa@sn',
              'firstname': 'علياء',
              'lastname': '',
              'phone': '07709998877',
              'latitude': 30.51,
              'longitude': 47.78
            },
        ],
      });
    }
    if (RegExp(r'^/api/v2/subscribers/\d+/password$').hasMatch(p)) {
      passwordReads.add(p);
      return _json(200, {
        'success': true,
        'data': {'password': 'Xk9#pass 2026'}
      });
    }
    if (!p.startsWith('/api/v2/field')) return inner.fetch(o, requestStream, cancelFuture);
    (p == '/api/v2/field/team-share' ? shareTokens : otherTokens).add(o.headers['x-account-token']?.toString());
    if (m != 'GET') {
      writes.add((m, p, Map<String, dynamic>.from((o.data as Map?) ?? const {})));
      final r = nextWrite;
      nextWrite = null;
      if (r != null) return _json(r.$1, r.$2);
    }
    if (p == '/api/v2/field/summary') return _json(200, summary);
    if (p == '/api/v2/field/team-share') {
      final ts = teamShare;
      if (ts == null) return _json(404, {'success': false, 'message': 'غير موجود'});
      if (m == 'GET') {
        teamShareReads++;
      } else if (m == 'PUT') {
        final page = writes.last.$3['team_page'];
        Map<String, dynamic>? c;
        for (final x in (ts['candidates'] as List).cast<Map<String, dynamic>>()) {
          if (x['page'] == page) c = x;
        }
        if (c == null) {
          return _json(403, {'success': false, 'code': 'TEAM_SHARE_NOT_YOURS', 'message': 'تلك الصفحة ليست من صفحات حسابك — أضِفها إلى «شركاتي» أوّلاً'});
        }
        useTeam(c);
      } else {
        teamShare = {'success': true, 'team': null, 'lends_to': <Object>[], 'candidates': teamAfterStop, 'can_edit': true};
        summary = {...summary, 'staff_count': 2}..remove('team');
        staff = [_staff7(), _staff8()];
        checkSettings = {...checkSettings, 'can_edit': true}..remove('team');
      }
      return _json(200, teamShare!);
    }
    if (p == '/api/v2/field/activity') {
      activityQueries.add('team:${o.queryParameters['period']}');
      return _json(200, {
        'success': true,
        'period': o.queryParameters['period'],
        'items': [
          {
            'staff_id': 7,
            'full_name': 'أحمد علي',
            'is_active': true,
            'deleted': false,
            'total': 14,
            'counts': {'assigned': 4, 'on_way': 3, 'working': 3, 'done': 2, 'failed': 1, 'paused': 1, 'note': 0, 'unassigned': 0},
          },
          {'staff_id': 8, 'full_name': 'حسين كاظم', 'is_active': false, 'deleted': false, 'total': 0, 'counts': <String, int>{}},
          {
            'staff_id': 5,
            'full_name': 'كرار المحذوف',
            'is_active': false,
            'deleted': true,
            'total': 2,
            'counts': {'assigned': 1, 'unassigned': 1},
          },
        ],
      });
    }
    final act = RegExp(r'^/api/v2/field/staff/(\d+)/activity$').firstMatch(p);
    if (act != null) {
      activityQueries.add('staff${act.group(1)}:${o.queryParameters['period']}:${o.queryParameters['offset']}');
      final first = '${o.queryParameters['offset']}' == '0';
      return _json(200, {
        'success': true,
        'staff': _staff7(),
        'period': o.queryParameters['period'],
        if (first) 'total': 14,
        if (first) 'counts': {'assigned': 4, 'on_way': 3, 'working': 3, 'done': 2, 'failed': 1, 'paused': 1, 'note': 0, 'unassigned': 0},
        if (first)
          'by_type': [
            {
              'type_id': 1,
              'type_name': 'صيانة الشبكة',
              'total': 10,
              'counts': {'assigned': 3, 'on_way': 2, 'working': 2, 'done': 2, 'paused': 1}
            },
            {
              'type_id': null,
              'type_name': 'بلا نوع',
              'total': 4,
              'counts': {'assigned': 1, 'on_way': 1, 'working': 1, 'failed': 1}
            },
          ],
        'items': [
          if (first) ...[
            {
              'id': 91,
              'task_id': 104,
              'task_title': 'صيانة ضعيف — الإشارة تنقطع عند المشترك',
              'subscriber_name': 'علي كريم',
              'type_name': 'صيانة الشبكة',
              'move': 'paused',
              'move_label': 'أجّل',
              'by': null,
              'note': 'طلب المشترك التأجيل لباجر',
              'hold_until': DateTime.now().toUtc().add(const Duration(hours: 20)).toIso8601String(),
              'created_at': _ago(const Duration(minutes: 50)),
            },
            {
              'id': 89,
              'task_id': 102,
              'task_title': 'تركيب راوتر',
              'move': 'assigned',
              'move_label': 'استلم مهمّة',
              'by': 'mahdi',
              'created_at': _ago(const Duration(hours: 3)),
            },
          ] else
            {
              'id': 80,
              'task_id': 101,
              'task_title': 'زيارة قديمة',
              'move': 'done',
              'move_label': 'أنجز',
              'created_at': _ago(const Duration(days: 2)),
            },
        ],
        'has_more': first,
        'next_offset': first ? 2 : 3,
      });
    }
    if (p == '/api/v2/field/ticket-tasks') {
      ticketTaskQueries.add('${o.queryParameters['ids']}');
      return _json(200, {'success': true, 'items': ticketTasks});
    }
    if (p == '/api/v2/field/staff') {
      if (m == 'GET') return _json(200, {'success': true, 'items': staff});
      final b = writes.last.$3;
      return _json(201, {
        'success': true,
        'staff': {
          ..._staff7(),
          'id': 9,
          'full_name': b['full_name'] ?? 'زيد حسن',
          'username': b['username'] ?? 'zaid',
          'kind': b['employee_id'] == null ? 'own' : 'employee',
        },
      });
    }
    final staffMatch = RegExp(r'^/api/v2/field/staff/(\d+)$').firstMatch(p);
    if (staffMatch != null) {
      final b = writes.last.$3;
      return _json(200, {'success': true, 'staff': _staff7(), 'released_tasks': b['is_active'] == false ? 1 : 0});
    }
    if (p == '/api/v2/field/types' && m == 'GET') {
      return _json(200, {'success': true, 'items': types, 'ticket_categories': categories});
    }
    if (p.startsWith('/api/v2/field/types')) return _json(200, {'success': true, 'type': types.first});
    if (p == '/api/v2/field/tasks/from-check') {
      final b = writes.last.$3;
      final probs = (b['problems'] as List?) ?? const [];
      final t = {
        ..._task(fromCheckExisted ? 102 : 105, fromCheckExisted ? 'on_way' : 'assigned', staff: 'أحمد علي', staffId: 7),
        'source': 'check',
        'urgent': b['urgent'] == true,
        'check_kinds': [for (final x in probs) (x as Map)['kind']],
      };
      return _json(fromCheckExisted ? 200 : 201, {'success': true, 'existed': fromCheckExisted, 'task': t});
    }
    if (p == '/api/v2/field/tasks/from-check/bulk') {
      final items = (writes.last.$3['items'] as List?) ?? const [];
      return _json(200, {
        'success': true,
        'created': items.length - 1,
        'existed': 1,
        'failed': 0,
        'items': [
          for (final (i, it) in items.indexed)
            {'ref': ((it as Map)['subscriber'] as Map)['username'], 'ok': true, 'existed': i == 0, 'task_id': 200 + i, 'status': 'new'},
        ],
      });
    }
    if (p == '/api/v2/field/open-tasks') {
      openTaskReads++;
      return _json(200, {'success': true, 'items': openTasks});
    }
    if (p == '/api/v2/field/check-settings') {
      if (m == 'PUT') {
        checkSettings = {
          ...checkSettings,
          'settings': {...writes.last.$3, 'custom': true},
        };
      }
      return _json(200, checkSettings);
    }
    if (p == '/api/v2/field/tasks' && m == 'GET') {
      listQueries.add(Map<String, dynamic>.from(o.queryParameters));
      final f = '${o.queryParameters['filter']}';
      const by = {
        'new': ['new'],
        'active': ['assigned', 'on_way', 'working'],
        'failed': ['failed'],
        'paused': ['paused'],
        'done': ['done'],
        'cancelled': ['cancelled'],
        'closed': ['done', 'failed', 'cancelled'],
      };
      final items = f == 'all' ? tasks : tasks.where((t) => (by[f] ?? const []).contains(t['status'])).toList();
      return _json(200, {'success': true, 'filter': f, 'items': items, 'has_more': false, 'next_offset': items.length});
    }
    if (p == '/api/v2/field/tasks') return _json(201, {'success': true, 'task': _task(104, 'new')});
    final img = RegExp(r'^/api/v2/field/tasks/(\d+)/events/(\d+)/image$').firstMatch(p);
    if (img != null) return _json(410, {'success': false, 'code': 'IMAGE_EXPIRED', 'message': 'حُذفت هذه الصورة'});
    final one = RegExp(r'^/api/v2/field/tasks/(\d+)(?:/([a-z]+))?$').firstMatch(p);
    if (one != null) {
      final t = _taskById(int.parse(one.group(1)!));
      if (t == null) return _json(404, {'success': false, 'code': 'TASK_NOT_FOUND', 'message': 'لم يُعثر على هذه المهمّة'});
      if (m == 'GET') {
        return _json(200, {
          'success': true,
          'task': t,
          'events': [
            {'id': 1, 'side': 'manager', 'who': 'mahdi', 'kind': 'created', 'created_at': t['created_at']},
            if (t['assigned_staff_name'] != null) ...[
              {'id': 2, 'side': 'manager', 'who': 'mahdi', 'kind': 'assigned', 'created_at': t['assigned_at']},
              {
                'id': 3,
                'side': 'staff',
                'who': 'أحمد علي',
                'kind': 'status',
                'status_to': 'on_way',
                'status_label': 'في الطريق',
                'location': {'lat': 30.51, 'lng': 47.78},
                'created_at': _ago(const Duration(minutes: 40)),
              },
              {
                'id': 4,
                'side': 'staff',
                'who': 'أحمد علي',
                'kind': 'note',
                'note': 'وصلت قرب البيت — أنتظر المشترك يفتح الباب',
                'has_image': true,
                'created_at': _ago(const Duration(minutes: 31)),
              },
            ],
          ],
        });
      }
      return _json(200, {'success': true, 'task': t});
    }
    return _json(404, {'success': false, 'message': 'غير موجود'});
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

Future<_FieldServer> _setUp() async {
  final server = _FieldServer(await visualSetUp(s1bSasOwner));
  ApiClient.dio.httpClientAdapter = server;
  return server;
}

/// شاشةٌ بعرضٍ وتكبير — والتكبير فوق الـNavigator كما في main.dart.
/// القائمة العموديّة للصفحة (حقول النصّ لها قابل تمريرٍ أيضاً).
Finder _page() => find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;

/// قابل تمرير الورقة المفتوحة (فوق الصفحة).
Finder _sheet() => find
    .descendant(
        of: find.byType(DesignSheet), matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down))
    .first;

Future<void> _pump(WidgetTester t, Widget home, {double w = 390, double s = 1.0, double h = 1400}) => pumpVisual(
      t,
      VisualDevice('', Size(w, h), 2),
      home: (_) => home,
      wrap: (child) => Builder(
        builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(s)), child: child),
      ),
    );

/// لا نصٌّ مقصوص بنقاطٍ أو بسطرٍ زائد في الشجرة.
void _noClippedText(WidgetTester t, String where) {
  for (final e in find.byType(RichText).evaluate()) {
    final ro = e.renderObject;
    if (ro is RenderParagraph && ro.didExceedMaxLines) {
      fail('«${ro.text.toPlainText()}» مقصوص $where');
    }
  }
}

/// لا نصٌّ مقصوصٌ داخل [scope] وحده (ما أضافته الميزة — لا الشاشة كلّها).
void _noClippedIn(WidgetTester t, Finder scope, String where) {
  for (final e in find.descendant(of: scope, matching: find.byType(RichText)).evaluate()) {
    final ro = e.renderObject;
    if (ro is RenderParagraph && ro.didExceedMaxLines) {
      fail('«${ro.text.toPlainText()}» مقصوص $where');
    }
  }
}

/// آخر كتابة: الطريقة والمسار، والجسم مقارنةً عميقة (السجلّ يقارن خريطته بالهويّة).
void _expectWrite(_FieldServer s, String method, String path, Map<String, Object?> body, {String? reason}) {
  final w = s.writes.last;
  expect((w.$1, w.$2), (method, path), reason: reason);
  expect(w.$3, equals(body), reason: reason);
}

const _sizes = [(320.0, 1.0), (320.0, 1.2), (360.0, 1.2), (390.0, 1.0), (390.0, 1.2), (430.0, 1.0), (480.0, 1.2)];

void main() {
  setUpAll(visualSetUpAll);

  group('النموذج والنداءات', () {
    tearDown(() {
      FieldTeamState.debugSet(null);
      return visualTearDown();
    });

    testWidgets('الملخّص: المدير بأعداده · الموظّف مقفل · مسارٌ غائب = غير متاح · عطلٌ = مجهول', (t) async {
      final server = await _setUp();
      var s = (await t.runAsync<FieldSummary?>(FieldTeamApi.summary))!;
      expect((s.available, s.canManage, s.waiting, s.active, s.failed, s.doneToday, s.staffCount), (true, true, 1, 1, 1, 4, 2));
      server.summary = {'success': true, 'available': true, 'can_manage': false};
      s = (await t.runAsync<FieldSummary?>(FieldTeamApi.summary))!;
      expect((s.available, s.canManage, s.waiting), (true, false, 0));
      server.summary = {'success': true, 'available': false, 'can_manage': false};
      expect((await t.runAsync<FieldSummary?>(FieldTeamApi.summary))!.available, isFalse);
      // مزوّدٌ ردّه الآمن بلا available (ايرث لنك قبل تمرير المسار) ⇒ غير متاح، لا عطل
      server.summary = {'success': true, 'data': null, 'items': [], 'value': null, 'total': 0};
      expect((await t.runAsync<FieldSummary?>(FieldTeamApi.summary))!.available, isFalse);
    });

    testWidgets('القائمة: الشريحة والإزاحة والحدّ والبحث، والمهمّة كاملةً', (t) async {
      final server = await _setUp();
      final r = (await t.runAsync(() => FieldTeamApi.tasks(filter: FieldTaskFilter.waiting, query: '  علي ', offset: 0)))!;
      expect(server.listQueries.last, {'filter': 'new', 'offset': 0, 'limit': 30, 'q': 'علي'});
      final task = r.page!.items.single;
      expect((task.id, task.status, task.statusLabel, task.fromTicket, task.ticketId), (101, 'new', 'بانتظار الإسناد', true, 55));
      expect((task.subscriber?.title, task.subscriber?.phone, task.location?.lat), ('علي كريم', '07801112233', 30.5085));
      expect(task.actions, {'assign', 'cancel'});
      await t.runAsync(() => FieldTeamApi.tasks(filter: FieldTaskFilter.done));
      expect(server.listQueries.last, {'filter': 'done', 'offset': 0, 'limit': 30}, reason: 'بلا بحثٍ ⇒ لا q');
      // ٢٦ نوفمبر: بالشخص وبالنوع
      await t.runAsync(() => FieldTeamApi.tasks(filter: FieldTaskFilter.all, staffId: 7, typeId: 1));
      expect(server.listQueries.last, {'filter': 'all', 'offset': 0, 'limit': 30, 'staff_id': 7, 'type_id': 1});
    });

    testWidgets('الكتابات: الإنشاء والإسناد والإلغاء والإعادة والملاحظة بأجسامها', (t) async {
      final server = await _setUp();
      final c = (await t.runAsync(() => FieldTeamApi.createTask(
            title: '  تركيب راوتر ',
            typeId: 2,
            staffId: 7,
            subscriber: const FieldSubscriber(name: 'علي كريم', username: 'ali.k@sn', phone: ''),
            address: ' حيّ الجامعة ',
            details: '',
          )))!;
      expect(c.error, isNull);
      _expectWrite(server, 'POST', '/api/v2/field/tasks', {
        'title': 'تركيب راوتر',
        'type_id': 2,
        'staff_id': 7,
        'subscriber': {'name': 'علي كريم', 'username': 'ali.k@sn'},
        'address': 'حيّ الجامعة',
      });
      await t.runAsync(() => FieldTeamApi.createTask(title: 'زيارة'));
      expect(server.writes.last.$3, {'title': 'زيارة'}, reason: 'بلا نوعٍ ولا شخصٍ ولا مشترك ⇒ لا مفاتيح فارغة');

      expect((await t.runAsync(() => FieldTeamApi.assign(101, 7)))!.ok, isTrue);
      _expectWrite(server, 'POST', '/api/v2/field/tasks/101/assign', {'staff_id': 7});
      await t.runAsync(() => FieldTeamApi.cancel(101, reason: '  أصلحه بنفسه '));
      _expectWrite(server, 'POST', '/api/v2/field/tasks/101/cancel', {'reason': 'أصلحه بنفسه'});
      await t.runAsync(() => FieldTeamApi.cancel(101));
      expect(server.writes.last.$3, isEmpty, reason: 'بلا سبب ⇒ جسمٌ فارغ');
      await t.runAsync(() => FieldTeamApi.reopen(103));
      _expectWrite(server, 'POST', '/api/v2/field/tasks/103/reopen', <String, dynamic>{});
      await t.runAsync(() => FieldTeamApi.note(102, ' المشترك ينتظرك بعد ٤ '));
      _expectWrite(server, 'POST', '/api/v2/field/tasks/102/note', {'note': 'المشترك ينتظرك بعد ٤'});

      // تغيّر الحال بين القراءة والكتابة ⇒ رسالة الخادم كما هي
      server.nextWrite = (409, {'success': false, 'code': 'TASK_STATE', 'message': 'حال المهمّة تغيّر — حدّث الصفحة'});
      final bad = (await t.runAsync(() => FieldTeamApi.assign(101, 7)))!;
      expect((bad.ok, bad.error), (false, 'حال المهمّة تغيّر — حدّث الصفحة'));
      // صفحة وسيطٍ بلا رسالة ⇒ بديلٌ عربيّ، لا نصّ HTML
      server.nextWrite = (502, '<html>Bad gateway</html>');
      final gw = (await t.runAsync(() => FieldTeamApi.note(101, 'x')))!;
      expect(gw.ok, isFalse);
      expect(gw.error, isNot(contains('<html>')));
    });

    testWidgets('الفريق: الحساب المستقلّ والموظّف الموجود والإيقاف وحدّ الموظّفين', (t) async {
      final server = await _setUp();
      final own = (await t.runAsync(() => FieldTeamApi.createOwn(
          fullName: 'زيد حسن', username: 'zaid.t', password: 'abc12345', role: 'sales', phone: '', address: 'الزبير')))!;
      expect(own.error, isNull);
      _expectWrite(server, 'POST', '/api/v2/field/staff', {
        'full_name': 'زيد حسن',
        'username': 'zaid.t',
        'password': 'abc12345',
        'role': 'sales',
        'address': 'الزبير',
      });
      await t.runAsync(() => FieldTeamApi.linkEmployee(employeeId: 31, role: 'both'));
      expect(server.writes.last.$3, {'employee_id': 31, 'role': 'both'});
      final off = (await t.runAsync(() => FieldTeamApi.updateStaff(7, {'is_active': false})))!;
      expect((off.ok, off.released), (true, 1));
      _expectWrite(server, 'PUT', '/api/v2/field/staff/7', {'is_active': false});
      server.nextWrite =
          (403, {'success': false, 'code': 'EMPLOYEE_LIMIT', 'message': 'بلغت حدّ الموظّفين في باقتك — الحساب الميدانيّ يُحسب منه'});
      final lim = (await t.runAsync(() => FieldTeamApi.createOwn(fullName: 'x', username: 'xyz', password: '123456', role: 'tech')))!;
      expect(lim.error, 'بلغت حدّ الموظّفين في باقتك — الحساب الميدانيّ يُحسب منه');
      final emps = (await t.runAsync(FieldTeamApi.employees))!;
      expect([for (final e in emps.items!) e.id], [31, 32], reason: 'المعطّل لا يُعرض');
    });

    testWidgets('الأنواع: اليدويّ بلا شخص، والتلقائيّ بشخصه، والتعديل بـPUT', (t) async {
      final server = await _setUp();
      await t.runAsync(() =>
          FieldTeamApi.saveType(name: 'تركيب', ticketCategories: const ['other'], assignMode: 'manual', defaultStaffId: 7, isActive: true));
      _expectWrite(server, 'POST', '/api/v2/field/types', {
        'name': 'تركيب',
        'ticket_categories': ['other'],
        'assign_mode': 'manual',
        'default_staff_id': null,
        'is_active': true,
      });
      await t.runAsync(() => FieldTeamApi.saveType(
          id: 1, name: 'صيانة', ticketCategories: const ['internet'], assignMode: 'auto', defaultStaffId: 7, isActive: false));
      _expectWrite(server, 'PUT', '/api/v2/field/types/1', {
        'name': 'صيانة',
        'ticket_categories': ['internet'],
        'assign_mode': 'auto',
        'default_staff_id': 7,
        'is_active': false,
      });
      final r = (await t.runAsync(FieldTeamApi.types))!;
      expect([for (final c in r.categories) c.key], ['internet', 'account', 'device', 'other']);
      expect((r.items!.first.isAuto, r.items!.first.defaultStaffId), (true, 7));
    });

    testWidgets('الصورة المحذوفة (410) تقول ذلك ولا تُعدّ عطلاً', (t) async {
      await _setUp();
      final r = (await t.runAsync(() => FieldTeamApi.eventImage(102, 4)))!;
      expect((r.bytes, r.expired), (null, true));
    });

    // ═══ ٢٦ نوفمبر: التعليق والتأجيل، والرقم الثاني، وبيانات الدخول، والحركات، وصلاحيّتا الموظّف ═══
    testWidgets('الملخّص: صلاحيّتا الموظّف (وخادمٌ أقدم بلاهما = المدير كلّه)، والمعلّقة بعددها', (t) async {
      final server = await _setUp();
      server.summary = {
        'success': true,
        'available': true,
        'can_manage': true,
        'can_reopen': false,
        'can_admin': false,
        'counts': {'new': 1, 'active': 2, 'failed': 0, 'paused': 3, 'done_today': 1},
      };
      final s = (await t.runAsync<FieldSummary?>(FieldTeamApi.summary))!;
      expect((s.canManage, s.canReopen, s.canAdmin, s.paused, s.countOf(FieldTaskFilter.paused)), (true, false, false, 3, 3));
      server.summary = {'success': true, 'available': true, 'can_manage': true, 'counts': <String, int>{}};
      final old = (await t.runAsync<FieldSummary?>(FieldTeamApi.summary))!;
      expect((old.canReopen, old.canAdmin), (true, true), reason: 'خادمٌ أقدم ⇒ المدير يدير كلّه');
    });

    testWidgets('النموذج: المعلّقة بموعدها وسببها، والرقم الثاني ورقم المشترك، وبيانات الدخول المرسلة', (t) async {
      await _setUp();
      final r = (await t.runAsync(() => FieldTeamApi.task(104)))!;
      final task = r.task!;
      expect((task.status, task.isPaused, task.statusLabel, task.holdReason), ('paused', true, 'معلّقة', 'طلب المشترك التأجيل لباجر'));
      expect(task.holdUntil, isNotNull);
      expect((task.subscriber?.phone2, task.subscriber?.idx, task.subscriber?.otherPhone), ('07709998877', '4411', '07709998877'));
      expect((task.credentialsSent, task.credentialsOpen), (false, true));
      expect(task.actions, {'assign', 'cancel', 'reopen'});
      final only2 = FieldTask.fromJson({
        'id': 9,
        'title': 'x',
        'status': 'done',
        'subscriber': {'phone2': '07700000000'},
      })!;
      expect((only2.subscriber?.mainPhone, only2.subscriber?.otherPhone, only2.credentialsOpen), ('07700000000', null, false));
    });

    testWidgets('الكتابات الجديدة: الاستئناف لغيره، وبيانات الدخول وسحبها، وكلمة المرور برقمه، والإنشاء بالموقع والثاني', (t) async {
      final server = await _setUp();
      await t.runAsync(() => FieldTeamApi.reopen(104, staffId: 7));
      _expectWrite(server, 'POST', '/api/v2/field/tasks/104/reopen', {'staff_id': 7});
      await t.runAsync(() => FieldTeamApi.sendCredentials(104, 'Xk9#pass 2026', username: ' ali.k@sn '));
      _expectWrite(server, 'POST', '/api/v2/field/tasks/104/credentials', {'password': 'Xk9#pass 2026', 'username': 'ali.k@sn'});
      await t.runAsync(() => FieldTeamApi.dropCredentials(104));
      expect((server.writes.last.$1, server.writes.last.$2), ('DELETE', '/api/v2/field/tasks/104/credentials'));
      expect(await t.runAsync(() => FieldTeamApi.subscriberPassword('4411')), 'Xk9#pass 2026');
      expect(await t.runAsync(() => FieldTeamApi.subscriberPassword('../x')), isNull, reason: 'رقمٌ أرقامٌ وحدها');
      expect(server.passwordReads, ['/api/v2/subscribers/4411/password']);
      await t.runAsync(() => FieldTeamApi.createTask(
            title: 'صيانة',
            subscriber: const FieldSubscriber(name: 'علي', username: 'ali.k@sn', phone: '0780', phone2: '0770', idx: '4411'),
            location: (lat: 30.5, lng: 47.7),
            password: 'p1',
          ));
      _expectWrite(server, 'POST', '/api/v2/field/tasks', {
        'title': 'صيانة',
        'subscriber': {'name': 'علي', 'username': 'ali.k@sn', 'phone': '0780', 'phone2': '0770', 'idx': '4411', 'password': 'p1'},
        'lat': 30.5,
        'lng': 47.7,
      });
    });

    testWidgets('الحركات: الفريق بعدّه لكلّ شخص، والشخص بنوع الحركة والمهمّة وصفحاته', (t) async {
      final server = await _setUp();
      final team = (await t.runAsync(() => FieldTeamApi.teamActivity(FieldPeriod.today)))!;
      expect([for (final r in team.items!) (r.fullName, r.total, r.deleted, r.counts['done'])],
          [('أحمد علي', 14, false, 2), ('حسين كاظم', 0, false, 0), ('كرار المحذوف', 2, true, 0)]);
      final a = (await t.runAsync(() => FieldTeamApi.staffActivity(7, FieldPeriod.week)))!.data!;
      expect((a.total, a.counts!['paused']), (14, 1));
      expect([for (final x in a.byType!) (x.name, x.total)], [('صيانة الشبكة', 10), ('بلا نوع', 4)]);
      expect([for (final m in a.items) (m.move, m.moveLabel, m.by)], [('paused', 'أجّل', null), ('assigned', 'استلم مهمّة', 'mahdi')]);
      expect(a.items.first.holdUntil, isNotNull);
      final b = (await t.runAsync(() => FieldTeamApi.staffActivity(7, FieldPeriod.week, offset: a.nextOffset)))!.data!;
      expect((b.counts, b.items.single.move), (null, 'done'), reason: 'العدّ مع الصفحة الأولى وحدها');
      expect(server.activityQueries, ['team:today', 'staff7:7d:0', 'staff7:7d:2']);
    });

    testWidgets('بحث «من مشتركيك»: الاسم واليوزر والهاتف', (t) async {
      await _setUp();
      final r = (await t.runAsync(() => FieldTeamApi.searchSubscribers('علي')))!;
      expect([
        for (final h in r.items!) (h.name, h.username, h.phone)
      ], [
        ('علي كريم', 'ali.k@sn', null),
        ('علياء', 'alyaa@sn', '07709998877'),
      ]);
    });
  });

  group('البند في «قوائم أخرى»', () {
    tearDown(() {
      FieldTeamState.debugSet(null);
      return visualTearDown();
    });

    AppModule? field() {
      for (final m in buildAppModules()) {
        if (m.id == 'field_team') return m;
      }
      return null;
    }

    testWidgets('غائبٌ ما لم يُفتح · المدير برقم الانتظار · الموظّف مقفلٌ بمكانه · FTTH القديم بلا قسم', (t) async {
      await _setUp();
      FieldTeamState.debugSet(null);
      expect(field(), isNull, reason: 'لم يُعرف بعد ⇒ لا يظهر');
      FieldTeamState.debugSet(const FieldSummary(available: false, canManage: false));
      expect(field(), isNull);

      FieldTeamState.debugSet(const FieldSummary(available: true, canManage: true, waiting: 3));
      var m = field()!;
      expect((m.isLocked, m.badge, m.title), (false, 3, 'الصيانة والمبيعات'));
      expect(m.subtitle, contains('3 بانتظار إسنادك'));

      FieldTeamState.debugSet(const FieldSummary(available: true, canManage: false));
      m = field()!;
      expect((m.isLocked, m.unavailable, m.badge), (true, 'تحتاج صلاحيّة «الصيانة والمبيعات» من مديرك', null));

      ProviderService.debugSet('ftth');
      expect(field(), isNull, reason: 'FTTH القديم بلا قسم (الموقع noFtth)');
    });
  });

  group('الشاشات', () {
    tearDown(() {
      FieldTeamState.debugSet(null);
      return visualTearDown();
    });

    for (final (w, s) in _sizes) {
      testWidgets('الأقسام الثلاثة @$w ×$s: بلا فيضٍ ولا قصّ', (t) async {
        await _setUp();
        await _pump(t, const FieldTeamScreen(), w: w, s: s);
        await settle(t, seconds: 2);
        expect(find.byKey(const ValueKey('field-tabs')), findsOneWidget);
        // «بانتظار الإسناد» فيها مهمّة ⇒ تبدأ القائمة بها
        expect(find.byKey(const ValueKey('field-task-101')), findsOneWidget);
        expect(find.byKey(const ValueKey('field-stat-new')), findsOneWidget);
        _noClippedText(t, 'المهامّ @$w ×$s');
        expect(t.takeException(), isNull);

        await t.tap(find.text('الكلّ'));
        await settle(t, seconds: 1);
        expect(find.byKey(const ValueKey('field-task-103')), findsOneWidget);
        expect(find.text('المشترك غير موجود في البيت'), findsOneWidget);
        _noClippedText(t, 'الكلّ @$w ×$s');

        await t.tap(find.text('الفريق (2)'));
        await settle(t, seconds: 2);
        expect(find.byKey(const ValueKey('field-team-link')), findsOneWidget);
        await t.scrollUntilVisible(find.byKey(const ValueKey('field-staff-8')), 300, scrollable: _page());
        expect(find.text('نشِطٌ الآن'), findsOneWidget);
        expect(find.text('موقوف'), findsOneWidget);
        _noClippedText(t, 'الفريق @$w ×$s');
        expect(t.takeException(), isNull);

        await t.tap(find.text('الأنواع'));
        await settle(t, seconds: 2);
        await t.scrollUntilVisible(find.byKey(const ValueKey('field-type-2')), 300, scrollable: _page());
        expect(find.text('يدويّ — تظهر في «بانتظار الإسناد»'), findsOneWidget);
        _noClippedText(t, 'الأنواع @$w ×$s');
        expect(t.takeException(), isNull);
        await settle(t, seconds: 4); // رسالة التأكيد تختفي بعد ٣ ثوانٍ
        await t.pumpWidget(const SizedBox());
      });
    }

    testWidgets('الموظّف: القسم مقفلٌ بسببه ولا يُطلب منه شيءٌ آخر', (t) async {
      final server = await _setUp();
      server.summary = {'success': true, 'available': true, 'can_manage': false};
      await _pump(t, const FieldTeamScreen());
      await settle(t, seconds: 2);
      expect(find.byKey(const ValueKey('field-locked')), findsOneWidget);
      expect(server.listQueries, isEmpty);
      await settle(t, seconds: 4); // رسالة التأكيد تختفي بعد ٣ ثوانٍ
      await t.pumpWidget(const SizedBox());
    });

    for (final (w, s) in [(320.0, 1.2), (430.0, 1.0)]) {
      testWidgets('المهمّة @$w ×$s: المراحل والفنّي والمشترك والسجلّ، ثمّ الإسناد والملاحظة والإلغاء بسبب', (t) async {
        final server = await _setUp();
        await _pump(t, const FieldTaskScreen(taskId: 102), w: w, s: s);
        await settle(t, seconds: 2);
        expect(find.byKey(const ValueKey('field-task-title')), findsOneWidget);
        expect(find.text('في الطريق'), findsWidgets);
        expect(find.byKey(const ValueKey('field-tech-call')), findsOneWidget);
        expect(find.byKey(const ValueKey('field-sub-wa')), findsOneWidget);
        _noClippedText(t, 'المهمّة @$w ×$s');
        expect(t.takeException(), isNull);

        await t.scrollUntilVisible(find.byKey(const ValueKey('field-task-log')), 300, scrollable: _page());
        await t.scrollUntilVisible(find.byKey(const ValueKey('field-event-4')), 300, scrollable: _page());
        await settle(t, seconds: 1);
        expect(find.text('الصورة لم تعد محفوظة'), findsOneWidget);
        expect(find.text('مكان الفنّي عندها'), findsOneWidget);

        // الإسناد: الزرّ معطّلٌ حتى يُختار شخص
        await t.scrollUntilVisible(find.byKey(const ValueKey('field-assign-pick')), -300, scrollable: _page());
        await t.tap(find.byKey(const ValueKey('field-assign-pick')));
        await settle(t, seconds: 1);
        expect(find.textContaining('حسين كاظم'), findsNothing, reason: 'الموقوف لا يُسند إليه');
        await t.tap(find.textContaining('أحمد علي').last);
        await settle(t, seconds: 1);
        await t.tap(find.byKey(const ValueKey('field-assign')));
        await settle(t, seconds: 1);
        _expectWrite(server, 'POST', '/api/v2/field/tasks/102/assign', {'staff_id': 7});

        await t.scrollUntilVisible(find.byKey(const ValueKey('field-note')), 300, scrollable: _page());
        await t.enterText(
            find.descendant(of: find.byKey(const ValueKey('field-note')), matching: find.byType(TextField)), 'المشترك ينتظرك');
        await settle(t, seconds: 1);
        await t.tap(find.byKey(const ValueKey('field-note-send')));
        await settle(t, seconds: 1);
        _expectWrite(server, 'POST', '/api/v2/field/tasks/102/note', {'note': 'المشترك ينتظرك'});

        await t.scrollUntilVisible(find.byKey(const ValueKey('field-cancel')), 300, scrollable: _page());
        await t.tap(find.byKey(const ValueKey('field-cancel')));
        await settle(t, seconds: 1);
        await t.enterText(
            find.descendant(of: find.byKey(const ValueKey('field-cancel-reason')), matching: find.byType(TextField)), 'أصلحه بنفسه');
        await t.tap(find.byKey(const ValueKey('field-cancel-confirm')));
        await settle(t, seconds: 1);
        _expectWrite(server, 'POST', '/api/v2/field/tasks/102/cancel', {'reason': 'أصلحه بنفسه'});
        expect(t.takeException(), isNull);
        await settle(t, seconds: 4); // رسالة التأكيد تختفي بعد ٣ ثوانٍ
        await t.pumpWidget(const SizedBox());
      });
    }

    testWidgets('مهمّةٌ جديدة: المشترك من مشتركيه (بلا هاتف ⇒ «هاتفه للتواصل») والإسناد', (t) async {
      final server = await _setUp();
      await _pump(t, const FieldTeamScreen(), w: 360, s: 1.2);
      await settle(t, seconds: 2);
      await t.tap(find.byKey(const ValueKey('field-new-task')));
      await settle(t, seconds: 2);
      expect(find.byKey(const ValueKey('field-new-submit')), findsOneWidget);
      await t.enterText(
          find.descendant(of: find.byKey(const ValueKey('field-new-title')), matching: find.byType(TextField)), 'تركيب راوتر');
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('field-new-staff')));
      await settle(t, seconds: 1);
      await t.tap(find.textContaining('أحمد علي').last);
      await settle(t, seconds: 1);
      await t.enterText(find.descendant(of: find.byKey(const ValueKey('field-new-search')), matching: find.byType(TextField)), 'علي');
      await settle(t, seconds: 2);
      await t.tap(find.byKey(const ValueKey('field-new-hit-ali.k@sn')));
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('field-new-picked')), findsOneWidget);
      await t.scrollUntilVisible(find.byKey(const ValueKey('field-new-picked-phone')), 200, scrollable: _sheet());
      await t.enterText(
          find.descendant(of: find.byKey(const ValueKey('field-new-picked-phone')), matching: find.byType(TextField)), '07801112233');
      _noClippedText(t, 'مهمّة جديدة');
      await t.tap(find.byKey(const ValueKey('field-new-submit')));
      await settle(t, seconds: 2);
      _expectWrite(server, 'POST', '/api/v2/field/tasks', {
        'title': 'تركيب راوتر',
        'staff_id': 7,
        'subscriber': {'name': 'علي كريم', 'username': 'ali.k@sn', 'phone': '07801112233', 'idx': '4411'},
      });
      expect(find.byKey(const ValueKey('field-new-submit')), findsNothing, reason: 'أُغلقت بعد الإنشاء');
      expect(t.takeException(), isNull);
      await settle(t, seconds: 4); // رسالة التأكيد تختفي بعد ٣ ثوانٍ
      await t.pumpWidget(const SizedBox());
    });

    // ═══ ٢٦ نوفمبر ═══
    for (final (w, s) in [(320.0, 1.2), (430.0, 1.0)]) {
      testWidgets('المعلّقة @$w ×$s: سببها وموعدها، والرقم الثاني، والاستئناف لمن يُختار، وبيانات الدخول برقمه', (t) async {
        final server = await _setUp();
        FieldTeamState.debugSet(const FieldSummary(available: true, canManage: true));
        await _pump(t, const FieldTaskScreen(taskId: 104), w: w, s: s);
        await settle(t, seconds: 2);
        expect(find.byKey(const ValueKey('field-task-paused')), findsOneWidget);
        expect(find.textContaining('أجّلها الفنّي إلى'), findsOneWidget);
        expect(find.textContaining('طلب المشترك التأجيل لباجر'), findsWidgets);
        _noClippedText(t, 'المعلّقة @$w ×$s');
        await t.scrollUntilVisible(find.byKey(const ValueKey('field-reopen-card')), 300, scrollable: _page());
        expect(find.text('استئناف المهمّة'), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('field-reopen-pick')));
        await settle(t, seconds: 1);
        expect(find.textContaining('حسين كاظم'), findsNothing, reason: 'الموقوف لا يُختار');
        await t.tap(find.textContaining('أحمد علي').last);
        await settle(t, seconds: 1);
        await t.tap(find.byKey(const ValueKey('field-reopen')));
        await settle(t, seconds: 1);
        _expectWrite(server, 'POST', '/api/v2/field/tasks/104/reopen', {'staff_id': 7});
        await t.scrollUntilVisible(find.byKey(const ValueKey('field-sub-phone2')), 300, scrollable: _page());
        expect(find.byKey(const ValueKey('field-sub-call2')), findsOneWidget);
        expect(find.byKey(const ValueKey('field-sub-wa2')), findsOneWidget);
        await t.scrollUntilVisible(find.byKey(const ValueKey('field-creds-send')), 300, scrollable: _page());
        _noClippedText(t, 'الرقم الثاني وبيانات الدخول @$w ×$s');
        await t.tap(find.byKey(const ValueKey('field-creds-send')));
        await settle(t, seconds: 2);
        expect(server.passwordReads, ['/api/v2/subscribers/4411/password']);
        _expectWrite(server, 'POST', '/api/v2/field/tasks/104/credentials', {'password': 'Xk9#pass 2026', 'username': 'ali.k@sn'});
        expect(t.takeException(), isNull);
        await settle(t, seconds: 4);
        await t.pumpWidget(const SizedBox());
      });
    }

    testWidgets('الموظّف بلا «إعادة الفتح»: تغيير الفنّي والاستئناف والإلغاء مقفلةٌ بمكانها ولا تُرسل شيئاً', (t) async {
      final server = await _setUp();
      FieldTeamState.debugSet(const FieldSummary(available: true, canManage: true, canReopen: false, canAdmin: false));
      await _pump(t, const FieldTaskScreen(taskId: 102), w: 360, s: 1.2);
      await settle(t, seconds: 2);
      expect(find.byKey(const ValueKey('field-assign-locked')), findsOneWidget);
      expect(find.byKey(const ValueKey('field-assign-pick')), findsNothing);
      await t.scrollUntilVisible(find.byKey(const ValueKey('field-cancel-locked')), 300, scrollable: _page());
      await t.tap(find.byKey(const ValueKey('field-cancel-locked')));
      await settle(t, seconds: 1);
      expect(find.text('إعادة الفتح وتغيير المُسندة والإلغاء تحتاج صلاحيّةً من مديرك'), findsOneWidget);
      _noClippedText(t, 'الموظّف مقفل');
      await t.pumpWidget(const SizedBox());
      await settle(t, seconds: 1);
      await _pump(t, const FieldTaskScreen(taskId: 104), w: 360, s: 1.2);
      await settle(t, seconds: 2);
      await t.scrollUntilVisible(find.byKey(const ValueKey('field-reopen-locked')), 300, scrollable: _page());
      expect(find.byKey(const ValueKey('field-reopen')), findsNothing);
      expect(server.writes, isEmpty, reason: 'لا كتابة من زرٍّ مقفل');
      expect(t.takeException(), isNull);
      await settle(t, seconds: 5);
      await t.pumpWidget(const SizedBox());
    });

    for (final (w, s) in [(320.0, 1.2), (480.0, 1.0)]) {
      testWidgets('الفريق للموظّف @$w ×$s: الإدارة مقفلة، وحركات الفريق والشخص بلا قصّ', (t) async {
        final server = await _setUp();
        server.summary = {...server.summary, 'can_reopen': true, 'can_admin': false};
        await _pump(t, const FieldTeamScreen(), w: w, s: s);
        await settle(t, seconds: 2);
        await t.tap(find.text('الفريق (2)'));
        await settle(t, seconds: 2);
        await t.scrollUntilVisible(find.byKey(const ValueKey('field-team-moves')), 300, scrollable: _page());
        expect(find.text('حركات الفريق'), findsOneWidget);
        expect(find.textContaining('14 حركة'), findsOneWidget);
        expect(find.text('(حُذف)'), findsOneWidget);
        _noClippedText(t, 'حركات الفريق @$w ×$s');
        await t.scrollUntilVisible(find.byKey(const ValueKey('field-staff-add-locked')), 300, scrollable: _page());
        expect(find.byKey(const ValueKey('field-staff-add')), findsNothing);
        await t.scrollUntilVisible(find.byKey(const ValueKey('field-staff-moves-7')), 300, scrollable: _page());
        expect(find.byKey(const ValueKey('field-staff-admin-locked-7')), findsOneWidget);
        expect(find.byKey(const ValueKey('field-staff-edit-7')), findsNothing);
        await t.tap(find.byKey(const ValueKey('field-staff-moves-7')));
        await settle(t, seconds: 2);
        expect(find.byKey(const ValueKey('field-activity-counts')), findsOneWidget);
        expect(find.text('بنوع المهمّة'), findsOneWidget);
        expect(find.textContaining('صيانة ضعيف'), findsOneWidget);
        _noClippedText(t, 'حركات الشخص @$w ×$s');
        await t.scrollUntilVisible(find.byKey(const ValueKey('field-activity-more')), 300, scrollable: _sheet());
        await t.tap(find.byKey(const ValueKey('field-activity-more')));
        await settle(t, seconds: 1);
        expect(find.textContaining('زيارة قديمة'), findsOneWidget);
        expect(server.activityQueries.where((q) => q.startsWith('staff7')).toList(), ['staff7:7d:0', 'staff7:7d:2']);
        expect(t.takeException(), isNull);
        await settle(t, seconds: 4);
        await t.pumpWidget(const SizedBox());
      });
    }

    testWidgets('مهمّةٌ جديدة: الموقع المحفوظ من صفّه، وكلمة مروره للفنّي بمفتاحها', (t) async {
      final server = await _setUp();
      await _pump(t, const FieldTeamScreen(), w: 320, s: 1.2);
      await settle(t, seconds: 2);
      await t.tap(find.byKey(const ValueKey('field-new-task')));
      await settle(t, seconds: 2);
      await t.enterText(find.descendant(of: find.byKey(const ValueKey('field-new-title')), matching: find.byType(TextField)), 'صيانة');
      await t.enterText(find.descendant(of: find.byKey(const ValueKey('field-new-search')), matching: find.byType(TextField)), 'علياء');
      await settle(t, seconds: 2);
      await t.tap(find.byKey(const ValueKey('field-new-hit-alyaa@sn')));
      await settle(t, seconds: 1);
      expect(find.text('موقعه المحفوظ يصل الفنّي'), findsOneWidget);
      await t.scrollUntilVisible(find.byKey(const ValueKey('field-new-creds')), 200, scrollable: _sheet());
      await t.tap(find.byKey(const ValueKey('field-new-creds')));
      await settle(t, seconds: 1);
      _noClippedText(t, 'مهمّة جديدة بموقعٍ وبيانات دخول @320 ×1.2');
      await t.tap(find.byKey(const ValueKey('field-new-submit')));
      await settle(t, seconds: 2);
      expect(server.passwordReads, ['/api/v2/subscribers/4412/password']);
      _expectWrite(server, 'POST', '/api/v2/field/tasks', {
        'title': 'صيانة',
        'subscriber': {'name': 'علياء', 'username': 'alyaa@sn', 'phone': '07709998877', 'idx': '4412', 'password': 'Xk9#pass 2026'},
        'lat': 30.51,
        'lng': 47.78,
      });
      expect(t.takeException(), isNull);
      await settle(t, seconds: 4);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('حسابٌ ميدانيّ جديد ⇒ بيانات دخوله للنسخ والواتساب', (t) async {
      final server = await _setUp();
      await _pump(t, const FieldTeamScreen(), w: 320, s: 1.2);
      await settle(t, seconds: 2);
      await t.tap(find.text('الفريق (2)'));
      await settle(t, seconds: 2);
      await t.tap(find.byKey(const ValueKey('field-staff-add')));
      await settle(t, seconds: 1);
      Finder field(String k) => find.descendant(of: find.byKey(ValueKey(k)), matching: find.byType(TextField));
      await t.enterText(field('field-staff-name'), 'زيد حسن');
      await t.enterText(field('field-staff-username'), 'Zaid.T');
      await settle(t, seconds: 1);
      expect(find.text('zaid.t'), findsOneWidget, reason: 'اسم الدخول بحروفٍ صغيرة كما يحفظه الخادم');
      await t.tap(find.byKey(const ValueKey('field-suggest-password')));
      await settle(t, seconds: 1);
      final pw = t.widget<TextField>(field('field-staff-password')).controller!.text;
      expect(pw, matches(RegExp(r'^[a-hjkmnp-z2-9]{8}$')));
      await t.tap(find.byKey(const ValueKey('field-staff-save')));
      await settle(t, seconds: 2);
      _expectWrite(server, 'POST', '/api/v2/field/staff', {'full_name': 'زيد حسن', 'username': 'zaid.t', 'password': pw, 'role': 'tech'});
      expect(find.byKey(const ValueKey('field-credentials')), findsOneWidget);
      expect(find.text(pw), findsOneWidget);
      _noClippedText(t, 'بيانات الدخول');
      expect(t.takeException(), isNull);
      await settle(t, seconds: 4); // رسالة التأكيد تختفي بعد ٣ ثوانٍ
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('إيقاف شخصٍ من بطاقته: الطلب ومهامّه التي رجعت بانتظار الإسناد', (t) async {
      final server = await _setUp();
      await _pump(t, const FieldTeamScreen(), w: 390);
      await settle(t, seconds: 2);
      await t.tap(find.text('الفريق (2)'));
      await settle(t, seconds: 2);
      await t.scrollUntilVisible(find.byKey(const ValueKey('field-staff-switch-7')), 300, scrollable: _page());
      await t.tap(find.byKey(const ValueKey('field-staff-switch-7')));
      await settle(t, seconds: 1);
      _expectWrite(server, 'PUT', '/api/v2/field/staff/7', {'is_active': false});
      expect(find.textContaining('رجعت 1 مهمّة بانتظار الإسناد'), findsOneWidget);
      await settle(t, seconds: 4); // رسالة التأكيد تختفي بعد ٣ ثوانٍ
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('نوعٌ جديد: المأخوذ مقفلٌ باسم صاحبه، والتلقائيّ لا يُحفظ بلا شخصه', (t) async {
      final server = await _setUp();
      await _pump(t, const FieldTeamScreen(), w: 320, s: 1.0);
      await settle(t, seconds: 2);
      await t.tap(find.text('الأنواع'));
      await settle(t, seconds: 2);
      await t.tap(find.byKey(const ValueKey('field-type-add')));
      await settle(t, seconds: 1);
      expect(find.text('انقطاع أو بطء · صيانة الشبكة'), findsOneWidget, reason: 'مأخوذٌ بنوعٍ آخر');
      await t.enterText(find.descendant(of: find.byKey(const ValueKey('field-type-name')), matching: find.byType(TextField)), 'الحسابات');
      await t.tap(find.byKey(const ValueKey('field-type-cat-internet')));
      await t.tap(find.byKey(const ValueKey('field-type-cat-account')));
      await t.tap(find.byKey(const ValueKey('field-type-auto')));
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('field-type-save')));
      await settle(t, seconds: 1);
      expect(server.writes, isEmpty, reason: 'تلقائيّ بلا شخص ⇒ الحفظ معطّل');
      await t.tap(find.byKey(const ValueKey('field-type-staff')));
      await settle(t, seconds: 1);
      await t.tap(find.textContaining('أحمد علي').last);
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('field-type-save')));
      await settle(t, seconds: 2);
      _expectWrite(server, 'POST', '/api/v2/field/types', {
        'name': 'الحسابات',
        'ticket_categories': ['account'],
        'assign_mode': 'auto',
        'default_staff_id': 7,
        'is_active': true,
        // «مهامّ الفحص» (٩ ديسمبر): الورقة ترسل مشاكل الفحص والتوزيع دائماً
        'check_kinds': <String>[],
        'assign_strategy': 'fixed',
      });
      expect(t.takeException(), isNull);
      await settle(t, seconds: 4); // رسالة التأكيد تختفي بعد ٣ ثوانٍ
      await t.pumpWidget(const SizedBox());
    });
  });

  // ١١ ديسمبر — المالك: «المدير من عنده شركتين فريق الصيانه يقيده بصفحه وحده» ⇒ صفحةٌ تستخدم فريق صفحةٍ أخرى للمدير نفسه.
  group('«فريق واحد لكلّ صفحاتك»', () {
    tearDown(() {
      FieldTeamState.debugSet(null);
      return visualTearDown();
    });

    Finder inSheet(String text) => find.descendant(of: find.byType(DesignSheet), matching: find.text(text));
    // عنوان التبويب وحده (رأس قائمة الفريق يحمل النصّ نفسه)
    Finder tab(String label) => find.descendant(of: find.byKey(const ValueKey('field-tabs')), matching: find.text(label));
    bool useEnabled(WidgetTester t) =>
        t.widget<FilledButton>(find.descendant(of: find.byKey(const ValueKey('field-share-use')), matching: find.byType(FilledButton))).onPressed !=
        null;
    Map<String, dynamic> offer(List<Map<String, dynamic>> c) =>
        {'success': true, 'team': null, 'lends_to': <Object>[], 'candidates': c, 'can_edit': true};
    const nameB = 'ايرث لنك — omar.main@erth';

    testWidgets('حساب الطلب (١٢ ديسمبر): نداءات المشاركة الثلاثة تحمل توكن الحساب حين يوجد — وبقيّة القسم لا؛ وبلا حسابٍ أو بتعذّره أو بجلسة موظّفٍ بلا ترويسة والنداء يمضي', (t) async {
      final prev = AccountApi.tokenSource;
      addTearDown(() => AccountApi.tokenSource = prev);
      final server = await _setUp();
      server.teamShare = offer([_teamB()]);
      AccountApi.tokenSource = ({bool force = false}) async => 'acct-token-1';
      expect(await t.runAsync<FieldTeamShare?>(FieldTeamApi.teamShare), isNotNull);
      expect((await t.runAsync(() => FieldTeamApi.setTeamShare('earthlink:1025')))!.error, isNull);
      expect((await t.runAsync(FieldTeamApi.stopTeamShare))!.error, isNull);
      expect(server.shareTokens, ['acct-token-1', 'acct-token-1', 'acct-token-1']);
      expect(await t.runAsync<FieldSummary?>(FieldTeamApi.summary), isNotNull);
      expect(server.otherTokens, [null], reason: 'بقيّة القسم كما كانت — توكن الحساب لمسار المشاركة وحده');
      // بلا حساب · فارغ · يرمي ⇒ بلا ترويسة، والنداء يمضي
      final sources = <Future<String?> Function({bool force})>[
        ({bool force = false}) async => null,
        ({bool force = false}) async => '',
        ({bool force = false}) async => throw StateError('firebase down'),
      ];
      for (final src in sources) {
        server.shareTokens.clear();
        AccountApi.tokenSource = src;
        expect(await t.runAsync<FieldTeamShare?>(FieldTeamApi.teamShare), isNotNull);
        expect(server.shareTokens, [null]);
      }
      // جلسة موظّف: لا حساب له ⇒ لا يُسأل عن توكنٍ ولا ترويسة، ولو كان على الجهاز حسابٌ داخل
      await t.pumpWidget(const SizedBox());
      await visualTearDown();
      var asked = 0;
      AccountApi.tokenSource = ({bool force = false}) async {
        asked++;
        return 'owner-acct';
      };
      final emp = _FieldServer(await visualSetUp(s2ElEmpSubs));
      ApiClient.dio.httpClientAdapter = emp;
      emp.teamShare = offer([]);
      expect(await t.runAsync<FieldTeamShare?>(FieldTeamApi.teamShare), isNotNull);
      expect(emp.shareTokens, [null]);
      expect(asked, 0);
    });

    testWidgets('النموذج والنداءات: الملخّص باسم الفريق، والإعداد، والاختيار والإيقاف بجسميهما، والرفض برسالته، وخادمٌ أقدم', (t) async {
      final server = await _setUp();
      // خادمٌ أقدم بلا المسار ⇒ null (لا بطاقة)، والملخّص بلا فريقٍ مشترك ⇒ الإدارة هنا كما كانت
      expect(await t.runAsync<FieldTeamShare?>(FieldTeamApi.teamShare), isNull);
      var s = (await t.runAsync<FieldSummary?>(FieldTeamApi.summary))!;
      expect((s.team, s.canAdmin, s.canAdminHere), (null, true, true));

      server.teamShare = offer([_teamB(), _teamC()]);
      final sh = (await t.runAsync<FieldTeamShare?>(FieldTeamApi.teamShare))!;
      expect((sh.team, sh.lendsTo.length, sh.canEdit, sh.isEmpty), (null, 0, true, false));
      expect([for (final c in sh.candidates) (c.page, c.label, c.staffCount)],
          [('earthlink:1025', nameB, 3), ('nbtel-s2:7942', _teamC()['label'], 12)]);

      // الرفض برسالة الخادم ولا تغيير
      server.nextWrite = (409, {'success': false, 'code': 'TEAM_SHARE_BUSY', 'message': _teamBusy});
      var r = (await t.runAsync(() => FieldTeamApi.setTeamShare('earthlink:1025')))!;
      expect((r.share, r.error), (null, _teamBusy));
      _expectWrite(server, 'PUT', '/api/v2/field/team-share', {'team_page': 'earthlink:1025'});

      r = (await t.runAsync(() => FieldTeamApi.setTeamShare('earthlink:1025')))!;
      expect((r.error, r.share!.team!.page, r.share!.team!.staffCount, r.share!.candidates.single.page), (null, 'earthlink:1025', 3, 'nbtel-s2:7942'));
      s = (await t.runAsync<FieldSummary?>(FieldTeamApi.summary))!;
      expect((s.team!.page, s.team!.label, s.staffCount, s.canAdmin, s.canAdminHere), ('earthlink:1025', nameB, 3, true, false),
          reason: 'المدير نفسه لا يدير الفريق في الصفحة المستعيرة');
      final cs = (await t.runAsync(FieldTeamApi.checkSettings))!;
      expect((cs.data!.canEdit, cs.data!.team!.page), (false, 'earthlink:1025'));

      r = (await t.runAsync(FieldTeamApi.stopTeamShare))!;
      expect((r.error, r.share!.team, r.share!.candidates.single.page), (null, null, 'earthlink:1025'));
      expect((server.writes.last.$1, server.writes.last.$2), ('DELETE', '/api/v2/field/team-share'));
      expect(server.writes.last.$3, isEmpty);
      s = (await t.runAsync<FieldSummary?>(FieldTeamApi.summary))!;
      expect((s.team, s.canAdminHere), (null, true));

      // «لا شيء يُعرض»: صفحةٌ واحدة، أو مرشّحاتٌ لغير المدير
      expect(const FieldTeamShare(canEdit: true).isEmpty, isTrue);
      expect(const FieldTeamShare(candidates: [FieldTeamRef(page: 'x')]).isEmpty, isTrue, reason: 'الاختيار للمدير وحده');
      expect(const FieldTeamShare(candidates: [FieldTeamRef(page: 'x')], canEdit: true).isEmpty, isFalse);
      expect(const FieldTeamShare(lendsTo: [FieldTeamRef(page: 'x')]).isEmpty, isFalse);
      expect(const FieldTeamShare(team: FieldTeamRef(page: 'x')).isEmpty, isFalse);
      // العدد بتمييزه، والاسم الغائب، وسبب القفل
      expect([for (final n in [0, 1, 2, 3, 10, 11, 99, 100, 101, 102, 103, 111]) fieldPeopleText(n)],
          ['لا أحد بعد', 'شخص واحد', 'شخصان', '3 أشخاص', '10 أشخاص', '11 شخصاً', '99 شخصاً', '100 شخص', '101 شخص', '102 شخص', '103 أشخاص', '111 شخصاً']);
      expect((fieldTeamName(const FieldTeamRef(page: 'x')), fieldTeamName(const FieldTeamRef(page: 'x', label: '  أ — b '))), ('صفحتك الأخرى', 'أ — b'));
      expect((fieldAdminReason(null), fieldAdminReason(const FieldTeamRef(page: 'x', label: 'أ'))), (kFieldNeedAdmin, 'تُدار من صفحة الفريق «أ»'));
    });

    for (final (w, s) in [(320.0, 1.2), (390.0, 1.0)]) {
      testWidgets('العرض @$w ×$s: صفحتان بلا اختيارٍ سلفاً، ثمّ الاختيار والتأكيد بشروطه ⇒ PUT، وبعده الإدارة مقفلةٌ بسببها', (t) async {
        final server = await _setUp();
        server.teamShare = offer([_teamB(), _teamC()]);
        await _pump(t, const FieldTeamScreen(), w: w, s: s);
        await settle(t, seconds: 2);
        await t.tap(tab('الفريق (2)'));
        await settle(t, seconds: 2);
        final card = find.byKey(const ValueKey('field-share-offer'));
        expect(card, findsOneWidget);
        expect(find.descendant(of: card, matching: find.text('فريقٌ واحد لكلّ صفحاتك')), findsOneWidget);
        expect(find.descendant(of: card, matching: find.text(nameB)), findsOneWidget);
        expect(find.descendant(of: card, matching: find.text('${_teamC()['label']}')), findsOneWidget);
        expect(find.descendant(of: card, matching: find.text('فريقها: 3 أشخاص')), findsOneWidget);
        expect(find.descendant(of: card, matching: find.text('فريقها: 12 شخصاً')), findsOneWidget);
        _noClippedIn(t, card, 'بطاقة العرض @$w ×$s');
        expect(t.takeException(), isNull);
        expect(useEnabled(t), isFalse, reason: 'صفحتان ⇒ لا اختيار سلفاً');

        await t.ensureVisible(find.byKey(const ValueKey('field-share-pick-earthlink:1025')));
        await t.tap(find.byKey(const ValueKey('field-share-pick-earthlink:1025')));
        await t.pump();
        expect(useEnabled(t), isTrue);
        expect(server.writes, isEmpty);
        await t.ensureVisible(find.byKey(const ValueKey('field-share-use')));
        await t.tap(find.byKey(const ValueKey('field-share-use')));
        await settle(t, seconds: 1);
        expect(inSheet('استخدام فريق صفحةٍ أخرى؟'), findsOneWidget);
        final msg = t.widget<Text>(find.descendant(of: find.byType(DesignSheet), matching: find.textContaining('تُؤخذ من صفحته'))).data!;
        expect(msg, startsWith('ستستخدم هذه الصفحة فريق «$nameB»: مهامّها الجديدة تُسند لأشخاصه'));
        expect(msg, contains('• فريق هذه الصفحة الحاليّ (شخصان) يبقى محفوظاً، ولا تُسند له مهامّها حتى توقف المشاركة.'));
        expect(msg, contains('• أنواع هذه الصفحة وإعداداتها الحاليّة تبقى محفوظةً وترجع عند إيقاف المشاركة.'));
        expect(msg, contains('• يُشترط ألّا تكون لهذه الصفحة مهامّ جارية عند فريقها الحاليّ.'));
        _noClippedIn(t, find.byType(DesignSheet), 'التأكيد @$w ×$s');
        expect(server.writes, isEmpty, reason: 'لا كتابة قبل التأكيد');

        await t.tap(inSheet('استخدم الفريق'));
        await settle(t, seconds: 2);
        expect(server.writes.length, 1);
        _expectWrite(server, 'PUT', '/api/v2/field/team-share', {'team_page': 'earthlink:1025'});
        expect(find.textContaining('هذه الصفحة تستخدم الآن فريق «$nameB»'), findsOneWidget);
        expect(tab('الفريق (3)'), findsOneWidget, reason: 'عدّاد التبويب بعدد الفريق المشترك');
        final using = find.byKey(const ValueKey('field-share-using'));
        // البطاقة أوّل القائمة (والقائمة تبني ما يُرى) ⇒ نرجع إلى أعلاها
        await t.scrollUntilVisible(using, -300, scrollable: _page());
        expect(using, findsOneWidget);
        expect(find.byKey(const ValueKey('field-share-offer')), findsNothing);
        expect(find.descendant(of: using, matching: find.textContaining('هذه الصفحة تستخدم فريق «$nameB»: مهامّها تُسند لأشخاصه')), findsOneWidget);
        _noClippedIn(t, using, 'بطاقة المشترك @$w ×$s');

        // أشخاص الفريق المشترك لا فريق الصفحة، والإدارة مقفلةٌ بسببها
        await t.scrollUntilVisible(find.byKey(const ValueKey('field-staff-add-locked')), 300, scrollable: _page());
        expect(find.byKey(const ValueKey('field-staff-add')), findsNothing);
        await settle(t, seconds: 4); // رسالة النجاح تختفي
        await t.tap(find.byKey(const ValueKey('field-staff-add-locked')));
        await t.pump(const Duration(milliseconds: 400));
        expect(find.text('تُدار من صفحة الفريق «$nameB»'), findsOneWidget);
        await t.scrollUntilVisible(find.byKey(const ValueKey('field-staff-21')), 300, scrollable: _page());
        expect(find.byKey(const ValueKey('field-staff-7')), findsNothing);
        expect(find.byKey(const ValueKey('field-staff-admin-locked-21')), findsOneWidget);
        expect(find.byKey(const ValueKey('field-staff-edit-21')), findsNothing);
        expect(server.writes.length, 1, reason: 'المقفل لا يرسل شيئاً');
        expect(t.takeException(), isNull);
        await settle(t, seconds: 5);
        await t.pumpWidget(const SizedBox());
      });
    }

    testWidgets('المستعيرة: الأنواع والإعدادات بسطرٍ ظاهر ومقفلةٌ بسببها، ثمّ «إيقاف المشاركة» بتأكيد ⇒ DELETE وترجع لفريقها', (t) async {
      final server = await _setUp();
      server.teamShare = offer([_teamB()]);
      server.useTeam(_teamB());
      await _pump(t, const FieldTeamScreen(), w: 320, s: 1.2);
      await settle(t, seconds: 2);
      await t.tap(find.text('الأنواع'));
      await settle(t, seconds: 2);
      final note = find.byKey(const ValueKey('field-types-shared-note'));
      expect(note, findsOneWidget);
      expect(find.descendant(of: note, matching: find.text('أنواع المهامّ وإعدادات الفحص من صفحة الفريق «$nameB» — تُعدَّل من هناك.')), findsOneWidget);
      _noClippedIn(t, note, 'سطر الأنواع');
      await t.scrollUntilVisible(find.byKey(const ValueKey('field-check-settings-edit')), 300, scrollable: _page());
      await t.tap(find.byKey(const ValueKey('field-check-settings-edit')));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('تُدار من صفحة الفريق «$nameB»'), findsOneWidget);
      expect(find.byType(DesignSheet), findsNothing, reason: 'الإعدادات لا تُفتح هنا');
      await settle(t, seconds: 5);
      await t.scrollUntilVisible(find.byKey(const ValueKey('field-type-add-locked')), 300, scrollable: _page());
      expect(find.byKey(const ValueKey('field-type-add')), findsNothing);
      await t.tap(find.byKey(const ValueKey('field-type-add-locked')));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('تُدار من صفحة الفريق «$nameB»'), findsOneWidget);
      await settle(t, seconds: 5);
      await t.scrollUntilVisible(find.byKey(const ValueKey('field-type-locked-1')), 300, scrollable: _page());
      expect(find.byKey(const ValueKey('field-type-edit-1')), findsNothing);
      await t.ensureVisible(find.byKey(const ValueKey('field-type-locked-1')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('field-type-locked-1')));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('تُدار من صفحة الفريق «$nameB»'), findsOneWidget, reason: 'قفل بطاقة النوع بسبب المشاركة');
      await settle(t, seconds: 5);
      expect(server.writes, isEmpty);

      await t.tap(tab('الفريق (3)'));
      await settle(t, seconds: 2);
      // بطاقة الشخص: «إدارة الحساب» مقفلةٌ بسبب المشاركة (لا «للمدير وحده» — هو المدير)
      await t.scrollUntilVisible(find.byKey(const ValueKey('field-staff-admin-locked-21')), 300, scrollable: _page());
      await t.ensureVisible(find.byKey(const ValueKey('field-staff-admin-locked-21')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('field-staff-admin-locked-21')));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('تُدار من صفحة الفريق «$nameB»'), findsOneWidget, reason: 'قفل بطاقة الشخص بسبب المشاركة');
      await settle(t, seconds: 5);
      final using = find.byKey(const ValueKey('field-share-using'));
      await t.scrollUntilVisible(using, -300, scrollable: _page());
      expect(using, findsOneWidget);

      // «إلغاء» في التأكيد لا يرسل شيئاً
      await t.tap(find.byKey(const ValueKey('field-share-stop')));
      await settle(t, seconds: 1);
      expect(inSheet('إيقاف المشاركة؟'), findsOneWidget);
      final msg = t.widget<Text>(find.descendant(of: find.byType(DesignSheet), matching: find.textContaining('ترجع هذه الصفحة إلى فريقها'))).data!;
      expect(msg, contains('ولا تُسند مهامّها بعد ذلك لأشخاص «$nameB».'));
      expect(msg, contains('أنهِها أو أعِدها «بانتظار الإسناد» أوّلاً.'));
      _noClippedIn(t, find.byType(DesignSheet), 'تأكيد الإيقاف');
      await t.tap(find.descendant(of: find.byType(DesignSheet), matching: find.byType(SheetSecondaryButton)));
      await settle(t, seconds: 1);
      expect(server.writes, isEmpty, reason: '«إلغاء» لا يرسل شيئاً');
      expect(using, findsOneWidget);

      // الخادم يرفض الإيقاف (مهامّ جارية عند ذلك الفريق): رسالته كما هي، والصفحة تبقى مستعيرة
      server.nextWrite = (409, {'success': false, 'code': 'TEAM_SHARE_BUSY', 'message': _teamBusy});
      await t.tap(find.byKey(const ValueKey('field-share-stop')));
      await settle(t, seconds: 1);
      await t.tap(inSheet('إيقاف المشاركة'));
      await settle(t, seconds: 2);
      expect(find.text(_teamBusy), findsOneWidget);
      expect(server.writes.length, 1);
      expect(using, findsOneWidget);
      expect(find.byKey(const ValueKey('field-share-offer')), findsNothing);
      expect(tab('الفريق (3)'), findsOneWidget);
      await settle(t, seconds: 5);

      await t.tap(find.byKey(const ValueKey('field-share-stop')));
      await settle(t, seconds: 1);
      await t.tap(inSheet('إيقاف المشاركة'));
      await settle(t, seconds: 2);
      expect(server.writes.length, 2);
      expect((server.writes.last.$1, server.writes.last.$2), ('DELETE', '/api/v2/field/team-share'));
      expect(find.textContaining('رجعت هذه الصفحة إلى فريقها'), findsOneWidget);
      expect(tab('الفريق (2)'), findsOneWidget);
      // ترجع بطاقة العرض، والصفحة الأخرى الوحيدة مختارةٌ سلفاً
      expect(find.byKey(const ValueKey('field-share-offer')), findsOneWidget);
      expect(useEnabled(t), isTrue);
      await t.scrollUntilVisible(find.byKey(const ValueKey('field-staff-add')), 300, scrollable: _page());
      expect(find.byKey(const ValueKey('field-staff-add-locked')), findsNothing);
      expect(t.takeException(), isNull);
      await settle(t, seconds: 5);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('الخادم يرفض (مهامّ جارية): رسالته كما هي ولا تغيير، والصفحة الوحيدة مختارةٌ سلفاً', (t) async {
      final server = await _setUp();
      server.teamShare = offer([_teamB()]);
      // صفحةٌ بلا فريقٍ لها (حال الصفحة الثانية غالباً) ⇒ التأكيد بلا سطر «فريق هذه الصفحة الحاليّ»
      server.summary = {...server.summary, 'staff_count': 0};
      server.staff = [];
      await _pump(t, const FieldTeamScreen());
      await settle(t, seconds: 2);
      await t.tap(tab('الفريق'));
      await settle(t, seconds: 2);
      expect(useEnabled(t), isTrue, reason: 'صفحةٌ أخرى واحدة ⇒ مختارةٌ سلفاً');
      server.nextWrite = (409, {'success': false, 'code': 'TEAM_SHARE_BUSY', 'message': _teamBusy});
      await t.tap(find.byKey(const ValueKey('field-share-use')));
      await settle(t, seconds: 1);
      final msg = t.widget<Text>(find.descendant(of: find.byType(DesignSheet), matching: find.textContaining('تُؤخذ من صفحته'))).data!;
      expect(msg, isNot(contains('فريق هذه الصفحة الحاليّ')));
      expect(msg, contains('• أنواع هذه الصفحة وإعداداتها الحاليّة تبقى محفوظةً'));
      await t.tap(inSheet('استخدم الفريق'));
      await settle(t, seconds: 2);
      expect(find.text(_teamBusy), findsOneWidget);
      expect(server.writes.length, 1);
      expect(find.byKey(const ValueKey('field-share-offer')), findsOneWidget);
      expect(find.byKey(const ValueKey('field-share-using')), findsNothing);
      expect(tab('الفريق'), findsOneWidget);
      // «إلغاء» في التأكيد لا يرسل شيئاً
      await settle(t, seconds: 5);
      await t.tap(find.byKey(const ValueKey('field-share-use')));
      await settle(t, seconds: 1);
      await t.tap(find.descendant(of: find.byType(DesignSheet), matching: find.byType(SheetSecondaryButton)));
      await settle(t, seconds: 1);
      expect(server.writes.length, 1);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('صاحبة الفريق ترى من يستخدمه · صفحةٌ واحدة أو خادمٌ أقدم ⇒ لا بطاقة · الموظّف: «إيقاف المشاركة» مقفلٌ بمكانه', (t) async {
      final server = await _setUp();
      server.teamShare = {
        'success': true,
        'team': null,
        'lends_to': [
          {'page': 'nbtel-s2:7942', 'label': _teamC()['label']},
          {'page': 'jt:6836', 'label': 'الجزيرة — jz.admin'},
        ],
        'candidates': <Object>[],
        'can_edit': true,
      };
      await _pump(t, const FieldTeamScreen(), w: 320, s: 1.2);
      await settle(t, seconds: 2);
      await t.tap(tab('الفريق (2)'));
      await settle(t, seconds: 2);
      final lending = find.byKey(const ValueKey('field-share-lending'));
      expect(lending, findsOneWidget);
      expect(find.descendant(of: lending, matching: find.text('${_teamC()['label']}')), findsOneWidget);
      expect(find.descendant(of: lending, matching: find.text('الجزيرة — jz.admin')), findsOneWidget);
      expect(find.descendant(of: lending, matching: find.byType(OutlinedButton)), findsNothing);
      expect(find.descendant(of: lending, matching: find.byType(FilledButton)), findsNothing);
      _noClippedIn(t, lending, 'بطاقة صاحبة الفريق');
      await t.scrollUntilVisible(find.byKey(const ValueKey('field-staff-add')), 300, scrollable: _page());
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await visualTearDown();

      // صفحةٌ واحدة (لا مرشّحات ولا مشاركة) ثمّ خادمٌ أقدم (404): لا بطاقة، والتبويب كما كان
      for (final ts in <Map<String, dynamic>?>[offer([]), null]) {
        final one = await _setUp();
        one.teamShare = ts;
        await _pump(t, const FieldTeamScreen());
        await settle(t, seconds: 2);
        await t.tap(tab('الفريق (2)'));
        await settle(t, seconds: 2);
        expect(find.byKey(const ValueKey('field-share-offer')), findsNothing);
        expect(find.byKey(const ValueKey('field-share-using')), findsNothing);
        expect(find.byKey(const ValueKey('field-share-lending')), findsNothing);
        expect(find.byKey(const ValueKey('field-team-link')), findsOneWidget);
        if (ts != null) expect(one.teamShareReads, 1);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await visualTearDown();
      }

      // الموظّف في صفحةٍ مستعيرة: يرى البطاقة، و«إيقاف المشاركة» مقفلٌ بسببه ولا يرسل شيئاً
      final emp = await _setUp();
      emp.teamShare = offer([]);
      emp.useTeam(_teamB(), canEdit: false);
      emp.summary = {...emp.summary, 'can_reopen': true, 'can_admin': false};
      await _pump(t, const FieldTeamScreen());
      await settle(t, seconds: 2);
      await t.tap(tab('الفريق (3)'));
      await settle(t, seconds: 2);
      expect(find.byKey(const ValueKey('field-share-using')), findsOneWidget);
      expect(find.byKey(const ValueKey('field-share-stop')), findsNothing);
      await t.tap(find.byKey(const ValueKey('field-share-stop-locked')));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text(kFieldNeedAdmin), findsOneWidget);
      expect(find.byType(DesignSheet), findsNothing);
      expect(emp.writes, isEmpty);
      expect(t.takeException(), isNull);
      await settle(t, seconds: 5);
      await t.pumpWidget(const SizedBox());
    });

    // لقطاتٌ للعين (VISUAL_OUT): العرض والتأكيد والمستعيرة وسطر الأنواع بـ320×1.2، وصاحبة الفريق بـ390 — بالوضعين
    const shotsOut = String.fromEnvironment('VISUAL_OUT');
    for (final dark in [false, true]) {
      final tag = dark ? '_dark' : '';
      testWidgets('لقطات المشاركة$tag', (t) async {
        var server = await _setUp();
        var inner = server.inner as VisualServer;
        Future<void> pumpAt(Widget home, double w, double s, {double h = 900}) => pumpVisual(
              t,
              VisualDevice('', Size(w, h), 2, dark: dark),
              home: (_) => home,
              wrap: (child) => Builder(
                builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(s)), child: child),
              ),
            );
        Future<void> snap(String name, double w, {double h = 900}) =>
            shoot(t, s1bSasOwner, 'field_$name$tag', VisualDevice('', Size(w, h), 2, dark: dark), inner);

        server.teamShare = offer([_teamB(), _teamC()]);
        await pumpAt(const FieldTeamScreen(), 320, 1.2, h: 1400);
        await settle(t, seconds: 2);
        await t.tap(tab('الفريق (2)'));
        await settle(t, seconds: 2);
        await snap('share_offer_320x12', 320, h: 1400);
        await t.tap(find.byKey(const ValueKey('field-share-pick-nbtel-s2:7942')));
        await t.pump();
        await t.tap(find.byKey(const ValueKey('field-share-use')));
        await settle(t, seconds: 1);
        await snap('share_confirm_320x12', 320, h: 1400);
        await t.tap(inSheet('استخدم الفريق'));
        await settle(t, seconds: 2);
        await snap('share_using_320x12', 320, h: 1400);
        await settle(t, seconds: 5);
        await t.tap(tab('الأنواع'));
        await settle(t, seconds: 2);
        await snap('share_types_320x12', 320, h: 1400);
        await t.pumpWidget(const SizedBox());
        await visualTearDown();

        server = await _setUp();
        inner = server.inner as VisualServer;
        server.teamShare = {
          'success': true,
          'team': null,
          'lends_to': [
            {'page': 'nbtel-s2:7942', 'label': _teamC()['label']},
            {'page': 'jt:6836', 'label': 'الجزيرة — jz.admin'},
          ],
          'candidates': <Object>[],
          'can_edit': true,
        };
        await pumpAt(const FieldTeamScreen(), 390, 1.0, h: 1200);
        await settle(t, seconds: 2);
        await t.tap(tab('الفريق (2)'));
        await settle(t, seconds: 2);
        await snap('share_lending_390', 390, h: 1200);
        await t.pumpWidget(const SizedBox());
      }, skip: shotsOut.isEmpty);
    }
  });

  group('«حوّلها مهمّة»', () {
    tearDown(() {
      FieldTeamState.debugSet(null);
      return visualTearDown();
    });

    testWidgets('النداءان: مهامّ التذاكر بأرقامها، والتحويل بجسمه و«لها مهمّةٌ أصلاً»', (t) async {
      final server = await _setUp();
      server.ticketTasks = {
        '55': {'id': 101, 'status': 'assigned', 'status_label': 'مُسندة', 'assigned_staff_name': 'أحمد علي', 'type_name': 'صيانة الشبكة'},
      };
      final m = (await t.runAsync(() => FieldTeamApi.ticketTasks([55, 56, 55, 0])))!;
      expect(server.ticketTaskQueries.last, '55,56', reason: 'بلا تكرارٍ ولا صفر');
      expect((m[55]?.id, m[55]?.statusLabel, m[55]?.assignedStaffName, m[56]), (101, 'مُسندة', 'أحمد علي', null));
      expect(await t.runAsync(() => FieldTeamApi.ticketTasks(const [])), isEmpty);
      expect(server.ticketTaskQueries.length, 1, reason: 'بلا تذاكر ⇒ بلا طلب');

      final r = (await t.runAsync(() => FieldTeamApi.createFromTicket(ticketId: 57, typeId: 1, staffId: 7)))!;
      expect((r.error, r.linked), (null, false));
      _expectWrite(server, 'POST', '/api/v2/field/tasks', {'ticket_id': 57, 'type_id': 1, 'staff_id': 7});
      server.nextWrite = (409, {'success': false, 'code': 'TICKET_LINKED', 'message': 'لهذه التذكرة مهمّةٌ أصلاً'});
      final again = (await t.runAsync(() => FieldTeamApi.createFromTicket(ticketId: 57)))!;
      expect((again.error, again.linked), ('لهذه التذكرة مهمّةٌ أصلاً', true));
      _expectWrite(server, 'POST', '/api/v2/field/tasks', {'ticket_id': 57});
    });

    Widget host(Widget row) => Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: row));

    testWidgets('المدير: «حوّلها مهمّة» بالنوع المربوط وشخصه التلقائيّ افتراضاً، ثمّ «مهمّة #N» و«فتح المهمّة»', (t) async {
      final server = await _setUp();
      FieldTeamState.debugSet(const FieldSummary(available: true, canManage: true));
      await _pump(t, host(const FieldTicketTaskRow(ticketId: 57, category: 'internet')), w: 320, s: 1.2, h: 1400);
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('ticket-field-convert')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('ticket-field-convert')));
      await settle(t, seconds: 2);
      // «انقطاع أو بطء» مربوطٌ بـ«صيانة الشبكة» (تلقائيّ لأحمد علي) ⇒ الاثنان افتراضاً
      expect(find.textContaining('صيانة الشبكة'), findsWidgets);
      expect(find.text('مربوطٌ بنوع التذكرة «انقطاع أو بطء»'), findsOneWidget);
      expect(find.text('إسناد النوع التلقائيّ'), findsOneWidget);
      _noClippedText(t, 'حوّلها مهمّة');
      server.ticketTasks = {
        '57': {'id': 104, 'status': 'assigned', 'status_label': 'مُسندة', 'assigned_staff_name': 'أحمد علي', 'type_name': 'صيانة الشبكة'},
      };
      await t.tap(find.byKey(const ValueKey('ticket-convert-submit')));
      await settle(t, seconds: 2);
      _expectWrite(server, 'POST', '/api/v2/field/tasks', {'ticket_id': 57, 'type_id': 1, 'staff_id': 7});
      expect(find.byKey(const ValueKey('ticket-field-task')), findsOneWidget);
      expect(find.text('مهمّة #104'), findsOneWidget);
      expect(find.byKey(const ValueKey('ticket-field-open')), findsOneWidget);
      _noClippedText(t, 'مهمّة التذكرة');
      expect(t.takeException(), isNull);
      await settle(t, seconds: 4); // رسالة التأكيد تختفي بعد ٣ ثوانٍ
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('نوع تذكرةٍ غير مربوط: بلا نوعٍ ولاحقاً، وتلميحٌ يدلّ على «الأنواع»', (t) async {
      final server = await _setUp();
      FieldTeamState.debugSet(const FieldSummary(available: true, canManage: true));
      await _pump(t, host(const FieldTicketTaskRow(ticketId: 58, category: 'account')), w: 390);
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('ticket-field-convert')));
      await settle(t, seconds: 2);
      expect(find.text('«الاشتراك والدفع» غير مربوطٍ بنوع — اربطه من «الأنواع» فتصير تذاكره مهامّاً تلقائيّاً'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('ticket-convert-submit')));
      await settle(t, seconds: 2);
      _expectWrite(server, 'POST', '/api/v2/field/tasks', {'ticket_id': 58});
      await settle(t, seconds: 4); // رسالة التأكيد تختفي بعد ٣ ثوانٍ
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('الموظّف: سطرٌ مقفلٌ بلا طلب · غير مفعّل: لا شيء', (t) async {
      final server = await _setUp();
      FieldTeamState.debugSet(const FieldSummary(available: true, canManage: false));
      await _pump(t, host(const FieldTicketTaskRow(ticketId: 55, category: 'internet')), w: 320, s: 1.2);
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('ticket-field-locked')), findsOneWidget);
      expect(server.ticketTaskQueries, isEmpty);
      _noClippedText(t, 'مقفل');
      await t.pumpWidget(const SizedBox());

      FieldTeamState.debugSet(const FieldSummary(available: false, canManage: false));
      await _pump(t, host(const FieldTicketTaskRow(ticketId: 55, category: 'internet')), w: 320);
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('ticket-field-locked')), findsNothing);
      expect(find.byKey(const ValueKey('ticket-field-convert')), findsNothing);
      expect(server.ticketTaskQueries, isEmpty);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('إشعار «أنجز الفريق مهمّة» يفتح المهمّة، وهو عاجل (صوتٌ ونافذة)', (t) async {
      await _setUp();
      expect(FcmService.urgentTypes, contains('field_task'));
      final nav = GlobalKey<NavigatorState>();
      await pumpVisual(t, const VisualDevice('', Size(390, 1200), 2), navigatorKey: nav, home: (_) => const Scaffold(body: SizedBox()));
      await settle(t, seconds: 1);
      bool? other;
      bool? bad;
      unawaited(openFieldTaskPush(nav.currentState!, const {'type': 'store_order'}).then((v) => other = v));
      unawaited(openFieldTaskPush(nav.currentState!, const {'type': 'field_task', 'task_id': 'x'}).then((v) => bad = v));
      await settle(t, seconds: 1);
      expect((other, bad), (false, false), reason: 'نوعٌ آخر أو رقمٌ غير صالح لا يُفتح');
      expect(find.byType(FieldTaskScreen), findsNothing);
      unawaited(openFieldTaskPush(nav.currentState!, const {'type': 'field_task', 'task_id': '102', 'event': 'done'}));
      await settle(t, seconds: 2);
      expect(find.byType(FieldTaskScreen), findsOneWidget);
      expect(find.text('مهمّة #102'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });

  // لقطات المراجعة (لا تعمل إلّا بـ--dart-define=VISUAL_OUT=<مجلّد>): المهامّ والفريق والأنواع والمهمّة والأوراق، فاتحاً وداكناً.
  group('اللقطات', () {
    const out = String.fromEnvironment('VISUAL_OUT');
    tearDown(() {
      FieldTeamState.debugSet(null);
      return visualTearDown();
    });

    for (final dark in [false, true]) {
      final tag = dark ? '_dark' : '';
      testWidgets('اللقطات$tag', (t) async {
        final server = await _setUp();
        final inner = server.inner as VisualServer;
        Future<void> pumpAt(Widget home, double w, double s, {double h = 900}) => pumpVisual(
              t,
              VisualDevice('', Size(w, h), 2, dark: dark),
              home: (_) => home,
              wrap: (child) => Builder(
                builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(s)), child: child),
              ),
            );
        Future<void> snap(String name, double w, {double h = 900}) =>
            shoot(t, s1bSasOwner, 'field_$name$tag', VisualDevice('', Size(w, h), 2, dark: dark), inner);

        await pumpAt(const FieldTeamScreen(), 390, 1.0, h: 1500);
        await settle(t, seconds: 2);
        await t.tap(find.text('الكلّ'));
        await settle(t, seconds: 1);
        await snap('tasks_390', 390, h: 1500);
        await t.tap(find.text('الفريق (2)'));
        await settle(t, seconds: 2);
        await snap('staff_390', 390, h: 1500);
        await t.tap(find.text('الأنواع'));
        await settle(t, seconds: 2);
        await snap('types_390', 390, h: 1500);
        await t.tap(find.byKey(const ValueKey('field-type-add')));
        await settle(t, seconds: 1);
        await snap('type_sheet_390', 390, h: 1500);
        await t.pumpWidget(const SizedBox());

        await pumpAt(const FieldTeamScreen(), 320, 1.2, h: 1500);
        await settle(t, seconds: 2);
        await snap('tasks_320x12', 320, h: 1500);
        await t.tap(find.byKey(const ValueKey('field-new-task')));
        await settle(t, seconds: 2);
        await snap('new_task_320x12', 320, h: 1500);
        await t.pumpWidget(const SizedBox());

        await pumpAt(const FieldTaskScreen(taskId: 102), 390, 1.0, h: 2100);
        await settle(t, seconds: 2);
        await snap('task_390', 390, h: 2100);
        await t.pumpWidget(const SizedBox());

        await pumpAt(const FieldTaskScreen(taskId: 103), 320, 1.2, h: 2100);
        await settle(t, seconds: 2);
        await snap('task_failed_320x12', 320, h: 2100);
        await t.pumpWidget(const SizedBox());
      }, skip: out.isEmpty);
    }
  });

  // ═══════════════ «مهامّ الفحص» (٩ ديسمبر) ═══════════════
  // المالك: «المدير يحدد موظف … بحيث ان النظام يسند هاي التذكرة تلقائيا اليه، او هو يسندها يدوي من يسوي فحص» ثمّ «ابدي».
  group('«مهامّ الفحص»', () {
    tearDown(() {
      FieldTeamState.debugSet(null);
      FieldOpenTasks.debugSet(null);
      return visualTearDown();
    });

    // «صيانة الشبكة» يربط الكيبل والإشارة (تلقائيّ لأحمد علي)، و«الفايبر» الضوء (للأقلّ شغلاً)، و«تركيب جديد» يدويّ بلا مشاكل
    List<Map<String, dynamic>> checkTypes() => [
          {
            'id': 1,
            'name': 'صيانة الشبكة',
            'ticket_categories': ['internet', 'device'],
            'check_kinds': ['cable', 'signal'],
            'assign_mode': 'auto',
            'assign_strategy': 'fixed',
            'default_staff_id': 7,
            'sort_order': 0,
            'is_active': true,
          },
          {
            'id': 3,
            'name': 'الفايبر',
            'ticket_categories': <String>[],
            'check_kinds': ['fiber_rx'],
            'assign_mode': 'auto',
            'assign_strategy': 'least',
            'default_staff_id': null,
            'sort_order': 1,
            'is_active': true,
          },
          {
            'id': 2,
            'name': 'تركيب جديد',
            'ticket_categories': <String>[],
            'assign_mode': 'manual',
            'default_staff_id': null,
            'sort_order': 2,
            'is_active': true,
          },
        ];

    const ali = FieldSubscriber(name: 'علي كريم', username: 'ali.k@sn', phone: '07801112233', idx: '4411');
    const aliJson = {'name': 'علي كريم', 'username': 'ali.k@sn', 'phone': '07801112233', 'idx': '4411'};
    const zahra = FieldSubscriber(name: 'زهراء', username: 'zahra@sn', idx: '4412');
    const zahraJson = {'name': 'زهراء', 'username': 'zahra@sn', 'idx': '4412'};
    final cableJson = {'kind': 'cable', 'value': 'unplugged', 'text': 'غير مربوط'};

    Widget opener(List<FieldCheckItem> items, {FieldOpenTask? open, int openCount = 0}) => Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: TextButton(
                key: const ValueKey('open-sheet'),
                onPressed: () => showFieldCheckSendSheet(ctx, items, open: open, openCount: openCount),
                child: const Text('افتح'),
              ),
            ),
          ),
        );

    bool urgentOn(WidgetTester t) => t
        .widget<Switch>(find.descendant(of: find.byKey(const ValueKey('field-check-send-urgent')), matching: find.byType(Switch)))
        .value;

    Future<void> tapKey(WidgetTester t, String key, {int seconds = 1}) async {
      await t.ensureVisible(find.byKey(ValueKey(key)));
      await t.tap(find.byKey(ValueKey(key)));
      await settle(t, seconds: seconds);
    }

    test('المشاكل كما تُرسل: القيمة الخامّ ونصٌّ عربيّ، الأسوأ أوّلاً بلا تكرار، و«عاجلة» بقاعدة الخادم', () {
      final ps = fieldCheckProblems(
        [ConnectionProblemKind.signal, ConnectionProblemKind.cable, ConnectionProblemKind.signal],
        const SubsReading(sig: -78, lan: 'unplugged'),
      );
      expect([for (final p in ps) p.toJson()], [
        cableJson,
        {'kind': 'signal', 'value': -78, 'text': iso('-78 dBm')},
      ]);
      expect(fieldCheckUrgent(ps), isTrue, reason: 'الكيبل المفصول');
      expect(fieldCheckProblemText(ps.first), 'كيبل LAN غير مربوط');
      final slow = fieldCheckProblems([ConnectionProblemKind.cable], const SubsReading(lan: '10'));
      expect(slow.single.toJson(), {'kind': 'cable', 'value': '10', 'text': 'يقرأ 10 ميغا'});
      expect(fieldCheckUrgent(slow), isFalse);
      // لم يُقرأ ⇒ المشكلة بلا قيمة (الخادم يكتب اسمها وحده)
      expect([for (final p in fieldCheckProblems([ConnectionProblemKind.ccq, ConnectionProblemKind.cable], null)) p.toJson()], [
        {'kind': 'cable'},
        {'kind': 'ccq'},
      ]);
      final fiber = fieldCheckProblems(
        [ConnectionProblemKind.fiberTemp, ConnectionProblemKind.fiberRx],
        const SubsReading(rx: -30.5, temp: 71.25),
      );
      expect([for (final p in fiber) p.toJson()], [
        {'kind': 'fiber_rx', 'value': -30.5, 'text': iso('-30.5 dBm')},
        {'kind': 'fiber_temp', 'value': 71.25, 'text': iso('71.25°C')},
      ]);
      expect(fieldCheckUrgent(fiber), isTrue, reason: 'ضوءٌ أضعف من ‎-30');
      expect(fieldCheckUrgent(fieldCheckProblems([ConnectionProblemKind.fiberRx], const SubsReading(rx: -29.9))), isFalse);
      expect(fieldCheckProblems([ConnectionProblemKind.fiberRx], const SubsReading(rx: -27)).single.text, iso('-27 dBm'));
      // المشترك: اسمٌ هو اليوزر ⇒ بلا اسم، ورقمه منظّف
      final s = fieldSubscriberOf(Subscriber.fromJson(
          {'idx': ' 4411 ', 'username': 'ali.k@sn', 'firstname': '', 'lastname': '', 'phone': '07801112233'}));
      expect((s.name, s.username, s.phone, s.idx), (null, 'ali.k@sn', '07801112233', '4411'));
    });

    testWidgets('النداءات: «أرسل للصيانة» بجسمه والمفتوحة و«لا نوع»، والدفعة، والمفتوحة بمفتاحيها، والإعدادات، والنوع للأقلّ شغلاً',
        (t) async {
      final server = await _setUp();
      server.types = checkTypes();
      final probs = fieldCheckProblems([ConnectionProblemKind.cable], const SubsReading(lan: 'unplugged'));
      var r = (await t.runAsync(() => FieldTeamApi.fromCheck(subscriber: ali, problems: probs, urgent: true, note: '  الراوتر بالطابق الثاني ')))!;
      _expectWrite(server, 'POST', '/api/v2/field/tasks/from-check', {
        'subscriber': aliJson,
        'problems': [cableJson],
        'urgent': true,
        'note': 'الراوتر بالطابق الثاني',
      });
      expect((r.task?.id, r.existed, r.task?.fromCheck, r.task?.urgent, r.error), (105, false, true, true, null));
      expect(r.task?.checkKinds, ['cable']);

      server.fromCheckExisted = true;
      r = (await t.runAsync(() => FieldTeamApi.fromCheck(subscriber: ali, typeId: 3, staffId: 7, note: '   ')))!;
      _expectWrite(server, 'POST', '/api/v2/field/tasks/from-check', {
        'subscriber': aliJson,
        'problems': <Object>[],
        'type_id': 3,
        'staff_id': 7,
      });
      expect((r.task?.id, r.existed), (102, true));

      const noType = 'لا نوع مهمّةٍ للصيانة — أضِف نوعاً من «الأنواع» واربطه بمشاكل الفحص';
      server.nextWrite = (409, {'success': false, 'code': 'NO_CHECK_TYPE', 'message': noType});
      r = (await t.runAsync(() => FieldTeamApi.fromCheck(subscriber: zahra)))!;
      expect((r.task, r.existed, r.code, r.error), (null, false, 'NO_CHECK_TYPE', noType));

      // الدفعة: لكلّ مشتركٍ مشاكله، والنوع والشخص مشتركان
      final b = (await t.runAsync(() => FieldTeamApi.fromCheckBulk(items: [
                (subscriber: ali, problems: probs),
                (subscriber: zahra, problems: const <FieldCheckProblem>[]),
              ], staffId: 7)))!;
      _expectWrite(server, 'POST', '/api/v2/field/tasks/from-check/bulk', {
        'items': [
          {'subscriber': aliJson, 'problems': [cableJson]},
          {'subscriber': zahraJson, 'problems': <Object>[]},
        ],
        'staff_id': 7,
      });
      expect((b.created, b.existed, b.failed, b.error, b.items.length), (1, 1, 0, null, 2));
      expect((b.items.first.existed, b.items.first.ref, b.items.last.taskId), (true, 'ali.k@sn', 201));
      server.nextWrite = (400, {'success': false, 'code': 'BULK_LIMIT', 'message': 'مئة مشترك على الأكثر في المرّة'});
      final bad = (await t.runAsync(() => FieldTeamApi.fromCheckBulk(items: [(subscriber: ali, problems: probs)])))!;
      expect((bad.created, bad.error), (0, 'مئة مشترك على الأكثر في المرّة'));

      // المفتوحة: برقمه ثمّ يوزره (بلا حساسيّة حروف)، بذاكرة دقيقة
      server.openTasks = {
        'i:4411': {
          'id': 102,
          'status': 'on_way',
          'status_label': 'في الطريق',
          'urgent': true,
          'source': 'check',
          'type_name': 'صيانة الشبكة',
          'assigned_staff_name': 'أحمد علي',
        },
        'u:zahra@sn': {'id': 106, 'status': 'new', 'status_label': 'بانتظار الإسناد', 'urgent': false, 'source': 'check'},
      };
      FieldOpenTasks.reset();
      final open = await t.runAsync(() => FieldOpenTasks.load());
      final a = FieldOpenTasks.of(open, idx: '4411', username: 'zahra@sn');
      expect((a?.id, a?.urgent, a?.staffName, a?.typeName, a?.statusLabel), (102, true, 'أحمد علي', 'صيانة الشبكة', 'في الطريق'));
      expect(FieldOpenTasks.of(open, idx: '9999', username: ' Zahra@SN ')?.id, 106);
      expect(FieldOpenTasks.of(open, username: 'nobody'), isNull);
      expect(FieldOpenTasks.of(null, idx: '4411'), isNull);
      await t.runAsync(() => FieldOpenTasks.load());
      expect(server.openTaskReads, 1, reason: 'ذاكرة دقيقة');
      FieldOpenTasks.invalidate();
      await t.runAsync(() => FieldOpenTasks.load());
      expect(server.openTaskReads, 2, reason: 'بعد الإرسال تُقرأ ثانيةً');

      // الإعدادات: «تنبيه المشترك» يدويّ ⇒ التلقائيّ لا يعمل؛ الحفظ بالحقول كلّها
      final cs = (await t.runAsync(FieldTeamApi.checkSettings))!.data!;
      expect((cs.settings.autoOn, cs.settings.signalDbm, cs.alertsReady, cs.canEdit), (false, -72, false, true));
      expect(cs.settings.kinds, ['cable', 'signal', 'fiber_rx']);
      await t.runAsync(() => FieldTeamApi.saveCheckSettings(cs.settings.copyWith(autoOn: true, hourFrom: 8, kinds: const ['cable'])));
      _expectWrite(server, 'PUT', '/api/v2/field/check-settings', {
        'auto_on': true,
        'kinds': ['cable'],
        'signal_dbm': -72,
        'hour_from': 8,
        'hour_to': 21,
        'max_open': 8,
        'cancel_on_ok': true,
        'reopen_days': 7,
      });
      expect(FieldCheckSettingsData.fromJson({'settings': <String, dynamic>{}}).alertsReady, isNull, reason: 'لا نعرف ⇒ لا تحذير');
      expect(FieldCheckSettingsData.fromJson({'settings': <String, dynamic>{}, 'alerts': {'enabled': true, 'mode': 'approve'}}).alertsReady,
          isTrue);

      // النوع: مشاكله وتوزيعه — و«الأقلّ شغلاً» لا يرسل شخصاً
      final ty = (await t.runAsync(FieldTeamApi.types))!.items!;
      expect((ty[0].isLeast, ty[1].isLeast, ty[2].isLeast), (false, true, false));
      expect([ty[0].checkKinds, ty[1].checkKinds, ty[2].checkKinds], [
        ['cable', 'signal'],
        ['fiber_rx'],
        <String>[],
      ]);
      await t.runAsync(() => FieldTeamApi.saveType(
          name: 'الفايبر',
          ticketCategories: const [],
          assignMode: 'auto',
          defaultStaffId: 7,
          isActive: true,
          checkKinds: const ['fiber_rx'],
          assignStrategy: 'least'));
      _expectWrite(server, 'POST', '/api/v2/field/types', {
        'name': 'الفايبر',
        'ticket_categories': <String>[],
        'assign_mode': 'auto',
        'default_staff_id': null,
        'is_active': true,
        'check_kinds': ['fiber_rx'],
        'assign_strategy': 'least',
      });
    });

    for (final (w, s) in const [(320.0, 1.2), (390.0, 1.0), (480.0, 1.2)]) {
      testWidgets('«أرسل للصيانة» @$w ×$s: المشاكل والنوع المربوط وشخصه و«عاجلة» للمفصول ⇒ الجسم ورسالة الرقم', (t) async {
        final server = await _setUp();
        server.types = checkTypes();
        final probs = fieldCheckProblems(
          [ConnectionProblemKind.cable, ConnectionProblemKind.signal],
          const SubsReading(sig: -78, lan: 'unplugged'),
        );
        await _pump(t, opener([(subscriber: ali, problems: probs)]), w: w, s: s, h: 1500);
        await settle(t, seconds: 1);
      await tapKey(t, 'open-sheet', seconds: 2);
        expect(find.text('كيبل LAN غير مربوط'), findsOneWidget);
        expect(find.text('الإشارة ${iso('-78 dBm')}'), findsOneWidget);
        expect(find.text(iso('حسب المشكلة: صيانة الشبكة')), findsOneWidget);
        expect(find.text('مربوطٌ بمشاكل الفحص من «الأنواع»'), findsOneWidget);
        expect(find.text(iso('حسب النوع: أحمد علي')), findsOneWidget);
        expect(urgentOn(t), isTrue, reason: 'الكيبل المفصول عاجلٌ افتراضاً');
        _noClippedText(t, '«أرسل للصيانة» @$w');
        await t.tap(find.byKey(const ValueKey('field-check-send-submit')));
        await settle(t, seconds: 2);
        _expectWrite(server, 'POST', '/api/v2/field/tasks/from-check', {
          'subscriber': aliJson,
          'problems': [
            cableJson,
            {'kind': 'signal', 'value': -78, 'text': iso('-78 dBm')},
          ],
          'urgent': true,
        });
        expect(find.text('أُرسل للصيانة — مهمّة #105 لـأحمد علي'), findsOneWidget);
        expect(find.byType(FieldCheckSendSheet), findsNothing, reason: 'أُغلقت');
        expect(t.takeException(), isNull);
        await settle(t, seconds: 4);
        await t.pumpWidget(const SizedBox());
      });
    }

    testWidgets('عنده مهمّة مفتوحة: سطرها، والنوع والشخص يختارهما والملاحظة ⇒ «أُضيفت القراءة لسجلّها»', (t) async {
      final server = await _setUp();
      server.types = checkTypes();
      server.fromCheckExisted = true;
      const open = FieldOpenTask(
        id: 102,
        status: 'on_way',
        statusLabel: 'في الطريق',
        urgent: true,
        source: 'check',
        typeName: 'صيانة الشبكة',
        staffName: 'أحمد علي',
      );
      final probs = fieldCheckProblems([ConnectionProblemKind.fiberRx], const SubsReading(rx: -27.5));
      await _pump(t, opener([(subscriber: ali, problems: probs)], open: open), w: 320, s: 1.2, h: 1700);
      await settle(t, seconds: 1);
      await tapKey(t, 'open-sheet', seconds: 2);
      expect(find.byKey(const ValueKey('field-check-send-open')), findsOneWidget);
      expect(find.text('عنده مهمّة مفتوحة #102'), findsOneWidget);
      expect(find.byKey(const ValueKey('field-check-send-open-task')), findsOneWidget);
      // الضوء ⇒ «الفايبر» للأقلّ شغلاً، وليس عاجلاً (‎-27.5)
      expect(find.text(iso('حسب المشكلة: الفايبر')), findsOneWidget);
      expect(find.text(iso('حسب النوع: الأقلّ شغلاً من الفنّيّين')), findsOneWidget);
      expect(urgentOn(t), isFalse);
      _noClippedText(t, 'المفتوحة');
      await tapKey(t, 'field-check-send-type');
      await t.tap(find.text(iso('تركيب جديد')).last);
      await settle(t, seconds: 1);
      expect(find.text(iso('تركيب جديد')), findsOneWidget);
      expect(find.text(iso('حسب النوع: بانتظار إسنادك (النوع يدويّ)')), findsOneWidget);
      await tapKey(t, 'field-check-send-staff');
      await t.tap(find.text(iso('أحمد علي')).last);
      await settle(t, seconds: 1);
      await t.ensureVisible(find.byKey(const ValueKey('field-check-send-note')));
      await t.enterText(
          find.descendant(of: find.byKey(const ValueKey('field-check-send-note')), matching: find.byType(TextField)), 'الضوء أحمر من أمس');
      await t.tap(find.byKey(const ValueKey('field-check-send-submit')));
      await settle(t, seconds: 2);
      _expectWrite(server, 'POST', '/api/v2/field/tasks/from-check', {
        'subscriber': aliJson,
        'problems': [
          {'kind': 'fiber_rx', 'value': -27.5, 'text': iso('-27.5 dBm')},
        ],
        'type_id': 2,
        'staff_id': 7,
        'urgent': false,
        'note': 'الضوء أحمر من أمس',
      });
      expect(find.text('عنده مهمّة مفتوحة #102 — أُضيفت القراءة لسجلّها'), findsOneWidget);
      expect(t.takeException(), isNull);
      await settle(t, seconds: 4);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('الدفعة: عددُ كلّ مشكلة ومن عنده مفتوحة، ثمّ الجسم ونتيجتها؛ وبلا أنواع لا إرسال', (t) async {
      final server = await _setUp();
      server.types = checkTypes();
      final items = <FieldCheckItem>[
        (
          subscriber: ali,
          problems: fieldCheckProblems(
            [ConnectionProblemKind.cable, ConnectionProblemKind.signal],
            const SubsReading(sig: -80, lan: 'unplugged'),
          ),
        ),
        (subscriber: zahra, problems: fieldCheckProblems([ConnectionProblemKind.signal], const SubsReading(sig: -81))),
      ];
      await _pump(t, opener(items, openCount: 1), w: 320, s: 1.2, h: 1500);
      await settle(t, seconds: 1);
      await tapKey(t, 'open-sheet', seconds: 2);
      expect(find.text('أرسل 2 مشتركاً للصيانة'), findsOneWidget);
      expect(find.text('كيبل LAN · 1'), findsOneWidget);
      expect(find.text('الإشارة · 2'), findsOneWidget);
      expect(find.text('1 منهم عندهم مهمّة مفتوحة — تُضاف القراءة لسجلّها ولا تُفتح ثانية'), findsOneWidget);
      expect(find.text(iso('حسب المشكلة: صيانة الشبكة')), findsOneWidget, reason: 'كلاهما لنوعٍ واحد');
      expect(find.byKey(const ValueKey('field-check-send-urgent')), findsNothing, reason: 'العاجل للواحد — الخادم يقرّره لكلٍّ بالدفعة');
      _noClippedText(t, 'الدفعة');
      await t.tap(find.byKey(const ValueKey('field-check-send-submit')));
      await settle(t, seconds: 2);
      _expectWrite(server, 'POST', '/api/v2/field/tasks/from-check/bulk', {
        'items': [
          {
            'subscriber': aliJson,
            'problems': [
              cableJson,
              {'kind': 'signal', 'value': -80, 'text': iso('-80 dBm')},
            ],
          },
          {
            'subscriber': zahraJson,
            'problems': [
              {'kind': 'signal', 'value': -81, 'text': iso('-81 dBm')},
            ],
          },
        ],
      });
      expect(find.text('أُرسل للصيانة: 1 · 1 عندهم مهمّة مفتوحة (أُضيفت القراءة)'), findsOneWidget);
      await settle(t, seconds: 6);
      await t.pumpWidget(const SizedBox());

      // بلا أنواع: تنبيهٌ يدلّ على «الأنواع» والإرسال معطّل
      server.types = [];
      final before = server.writes.length;
      await _pump(t, opener(items), w: 320, s: 1.2, h: 1500);
      await settle(t, seconds: 1);
      await tapKey(t, 'open-sheet', seconds: 2);
      expect(find.byKey(const ValueKey('field-check-send-no-type')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('field-check-send-submit')));
      await settle(t, seconds: 1);
      expect(server.writes.length, before);
      _noClippedText(t, 'بلا أنواع');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('النوع: مشاكل الفحص (المأخوذة مقفلةٌ باسم صاحبها) و«الأقلّ شغلاً» يُحفظ بلا شخص', (t) async {
      final server = await _setUp();
      server.types = checkTypes();
      await _pump(t, const FieldTeamScreen(), w: 320, s: 1.2, h: 1800);
      await settle(t, seconds: 2);
      await t.tap(find.text('الأنواع'));
      await settle(t, seconds: 2);
      expect(find.byKey(const ValueKey('field-type-kinds-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('field-type-least-3')), findsOneWidget);
      expect(find.text('الأقلّ شغلاً من الفنّيّين'), findsOneWidget);
      _noClippedText(t, 'الأنواع بمشاكلها');
      await tapKey(t, 'field-type-add');
      expect(find.text('كيبل LAN · صيانة الشبكة'), findsOneWidget, reason: 'مأخوذةٌ بنوعٍ آخر');
      expect(find.text('الإشارة الضوئيّة · الفايبر'), findsOneWidget);
      await t.enterText(find.descendant(of: find.byKey(const ValueKey('field-type-name')), matching: find.byType(TextField)), 'الحرارة');
      await tapKey(t, 'field-type-kind-fiber_temp');
      await tapKey(t, 'field-type-kind-ccq');
      await tapKey(t, 'field-type-kind-cable');
      await tapKey(t, 'field-type-auto');
      expect(find.byKey(const ValueKey('field-type-staff')), findsOneWidget, reason: 'شخصٌ ثابت افتراضاً');
      await t.tap(find.text('الأقلّ شغلاً'));
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('field-type-staff')), findsNothing);
      expect(find.byKey(const ValueKey('field-type-least-note')), findsOneWidget);
      _noClippedText(t, 'ورقة النوع');
      await t.tap(find.byKey(const ValueKey('field-type-save')));
      await settle(t, seconds: 2);
      _expectWrite(server, 'POST', '/api/v2/field/types', {
        'name': 'الحرارة',
        'ticket_categories': <String>[],
        'assign_mode': 'auto',
        'default_staff_id': null,
        'is_active': true,
        'check_kinds': ['ccq', 'fiber_temp'],
        'assign_strategy': 'least',
      });
      expect(t.takeException(), isNull);
      await settle(t, seconds: 4);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('«مهامّ الفحص التلقائيّة»: الحال، وتحذير «تنبيه المشترك» اليدويّ، والساعات المقلوبة تمنع الحفظ، ثمّ الجسم', (t) async {
      final server = await _setUp();
      server.types = checkTypes();
      await _pump(t, const FieldTeamScreen(), w: 320, s: 1.2, h: 1800);
      await settle(t, seconds: 2);
      await t.tap(find.text('الأنواع'));
      await settle(t, seconds: 2);
      expect(find.text('مطفأ — تُرسل المشاكل للصيانة يدويّاً من «الفحص العامّ» وصفحة المشترك'), findsOneWidget);
      expect(find.byKey(const ValueKey('field-check-settings-warn')), findsNothing, reason: 'مطفأ ⇒ لا تحذير');
      await tapKey(t, 'field-check-settings-edit');
      await t.tap(find.descendant(of: find.byKey(const ValueKey('field-check-auto')), matching: find.byType(Switch)));
      await settle(t, seconds: 1);
      expect(find.textContaining('«تنبيه المشترك» بوضع «يدويّ»'), findsOneWidget);
      await tapKey(t, 'field-check-kind-ccq');
      await tapKey(t, 'field-check-kind-fiber_rx');
      await t.ensureVisible(find.byKey(const ValueKey('field-check-hour-from-plus')));
      for (var i = 0; i < 12; i++) {
        await t.tap(find.byKey(const ValueKey('field-check-hour-from-plus')));
        await t.pump();
      }
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('field-check-hours-error')), findsOneWidget, reason: 'من ٢١ إلى ٢١');
      await t.tap(find.byKey(const ValueKey('field-check-settings-save')));
      await settle(t, seconds: 1);
      expect(server.writes, isEmpty);
      await tapKey(t, 'field-check-hour-from-minus');
      await tapKey(t, 'field-check-signal-minus');
      expect(find.byKey(const ValueKey('field-check-hours-error')), findsNothing);
      _noClippedText(t, 'إعدادات التلقائيّ');
      await t.tap(find.byKey(const ValueKey('field-check-settings-save')));
      await settle(t, seconds: 2);
      _expectWrite(server, 'PUT', '/api/v2/field/check-settings', {
        'auto_on': true,
        'kinds': ['cable', 'signal', 'ccq'],
        'signal_dbm': -73,
        'hour_from': 20,
        'hour_to': 21,
        'max_open': 8,
        'cancel_on_ok': true,
        'reopen_days': 7,
      });
      expect(find.textContaining('مفعّل · '), findsOneWidget);
      expect(find.byKey(const ValueKey('field-check-settings-warn')), findsOneWidget);
      expect(t.takeException(), isNull);
      await settle(t, seconds: 4);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('«الفحص العامّ»: «أرسل للصيانة» بصفّ المشكلة وشارة المفتوحة والدفعة بعددها — والموظّف بلا صلاحيّة مقفلٌ بلا طلب',
        (t) async {
      final server = await _setUp();
      server.types = checkTypes();
      server.openTasks = {
        'u:weak.u': {'id': 102, 'status': 'on_way', 'status_label': 'في الطريق', 'urgent': false, 'source': 'check'},
      };
      FieldTeamState.debugSet(const FieldSummary(available: true, canManage: true));
      FieldOpenTasks.reset();
      Subscriber sub(String u, String f) =>
          Subscriber.fromJson({'username': u, 'firstname': f, 'lastname': '', 'online_status': 1});
      final subs = [sub('cable.u', 'كيبل'), sub('weak.u', 'ضعيف'), sub('ok.u', 'سليم')];
      VpnNow.debugApply(
          VpnNowKind.subscribers,
          VpnNowResult(ok: true, message: 'تم', atMs: DateTime.now().millisecondsSinceEpoch, readings: {
            'cable.u': const VpnSubReading(src: 'cpe', sig: -58, ccq: 90, lan: 'unplugged'),
            'weak.u': const VpnSubReading(src: 'cpe', sig: -80, ccq: 88, lan: '100'),
            'ok.u': const VpnSubReading(src: 'cpe', sig: -50, ccq: 99, lan: '100'),
          }));
      await _pump(t, SubscribersCheckScreen(subscribers: () => subs, viaVpn: true), w: 320, s: 1.2, h: 1600);
      await settle(t, seconds: 2);
      expect(find.byKey(const ValueKey('subs-check-maint-cable.u')), findsOneWidget);
      expect(find.byKey(const ValueKey('subs-check-field-open-weak.u')), findsOneWidget);
      expect(find.text('بالصيانة #102 · في الطريق'), findsOneWidget);
      expect(find.byKey(const ValueKey('subs-check-maint-weak.u')), findsNothing, reason: 'له مهمّةٌ مفتوحة');
      expect(find.text('أرسل 2 للصيانة'), findsOneWidget);
      for (final k in ['subs-check-maint-cable.u', 'subs-check-field-open-weak.u', 'subs-check-maint-bulk']) {
        _noClippedIn(t, find.byKey(ValueKey(k)), 'الفحص العامّ: $k');
      }
      final reads = server.openTaskReads;
      await tapKey(t, 'subs-check-maint-cable.u', seconds: 2);
      expect(find.text('كيبل LAN غير مربوط'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('field-check-send-submit')));
      await settle(t, seconds: 2);
      _expectWrite(server, 'POST', '/api/v2/field/tasks/from-check', {
        'subscriber': {'name': 'كيبل', 'username': 'cable.u'},
        'problems': [cableJson],
        'urgent': true,
      });
      expect(server.openTaskReads, greaterThan(reads), reason: 'تُعاد قراءة المفتوحة بعد الإرسال');
      // الدفعة: الاثنان (ومن له مفتوحةٌ يُعدّ)
      await tapKey(t, 'subs-check-maint-bulk', seconds: 2);
      expect(find.text('أرسل 2 مشتركاً للصيانة'), findsOneWidget);
      expect(find.text('1 منهم عندهم مهمّة مفتوحة — تُضاف القراءة لسجلّها ولا تُفتح ثانية'), findsOneWidget);
      expect(t.takeException(), isNull);
      await settle(t, seconds: 4);
      await t.pumpWidget(const SizedBox());

      // الموظّف بلا «الصيانة والمبيعات»: الدفعة مقفلةٌ بمكانها، ولا أزرار صفّ، ولا طلب
      FieldTeamState.debugSet(const FieldSummary(available: true, canManage: false));
      FieldOpenTasks.reset();
      final reads2 = server.openTaskReads;
      final writes2 = server.writes.length;
      await _pump(t, SubscribersCheckScreen(subscribers: () => subs, viaVpn: true), w: 320, s: 1.2, h: 1600);
      await settle(t, seconds: 2);
      expect(find.byKey(const ValueKey('subs-check-maint-cable.u')), findsNothing);
      expect(find.byKey(const ValueKey('subs-check-field-open-weak.u')), findsNothing);
      expect(find.byKey(const ValueKey('subs-check-maint-bulk')), findsOneWidget);
      await tapKey(t, 'subs-check-maint-bulk');
      expect(find.byType(FieldCheckSendSheet), findsNothing);
      expect((server.openTaskReads, server.writes.length), (reads2, writes2));
      await settle(t, seconds: 4);
      await t.pumpWidget(const SizedBox());

      // القسم مطفأٌ للصفحة: لا شيء
      FieldTeamState.debugSet(const FieldSummary(available: false, canManage: false));
      await _pump(t, SubscribersCheckScreen(subscribers: () => subs, viaVpn: true), w: 320, s: 1.2, h: 1600);
      await settle(t, seconds: 2);
      expect(find.byKey(const ValueKey('subs-check-maint-bulk')), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  });
}
