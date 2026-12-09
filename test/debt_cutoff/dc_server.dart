import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// خادمٌ وهميّ يقدّم ردود العقد الحقيقيّة: القائمة بمرشّحها وصفحاتها من سطور [listKey]، والمعاينة كالخادم (الإعدادات نفسها ⇒
/// عدّادات القائمة؛ «كلّ الديون» ⇒ ردّها المسجَّل)، والأفعال تُسجَّل وتُردّ بشكل الخادم.
class DcFakeServer implements HttpClientAdapter {
  /// [shiftDays]: تُزاح كلّ أوقات العقد (للّقطات: «يوم 10» = اليوم) — الاختبارات بلا إزاحة (تواريخها مكتوبة).
  ///
  /// [rules]: عقد «الإيقاف المجدول» (`server_contract_debt_cutoff_rules.json`) — بدونه تردّ مسارات القواعد 404 كخادمٍ قديم.
  DcFakeServer(Map<String, dynamic> contract, {int shiftDays = 0, Map<String, dynamic>? rules})
      : c = shiftDays == 0 ? contract : _shift(contract, Duration(days: shiftDays)) as Map<String, dynamic>,
        rc = rules == null || shiftDays == 0 ? rules : _shift(rules, Duration(days: shiftDays)) as Map<String, dynamic>,
        me = (contract['me'] as Map).cast<String, dynamic>();

  static final _iso = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$');
  static Object? _shift(Object? v, Duration by) {
    if (v is String && _iso.hasMatch(v)) return DateTime.parse(v).add(by).toUtc().toIso8601String();
    if (v is List) return [for (final x in v) _shift(x, by)];
    if (v is Map) return {for (final e in v.entries) e.key as String: _shift(e.value, by)};
    return v;
  }

  final Map<String, dynamic> c;
  final Map<String, dynamic>? rc;
  Map<String, dynamic> me;

  /// القواعد: الردّ المسجَّل للقائمة والمعاينة، وتعذّر القائمة، وما وصل (create · update N · delete N).
  String rulesKey = 'rules_full';
  String rulePreviewKey = 'preview_act';
  bool failRules = false;
  final rulePreviews = <Map<String, dynamic>>[];
  final ruleActs = <(String, Map<String, dynamic>)>[];
  static final _ruleId = RegExp(r'^/api/v2/debt-cutoff/rules/(\d+)$');

  Map<String, dynamic> _ruleOf(int id) {
    final all = ((rc![rulesKey] as Map)['data'] as Map)['rules'] as List;
    final hit = all.cast<Map>().where((r) => r['id'] == id);
    return Map<String, dynamic>.from(hit.isEmpty ? (rc!['rule_created'] as Map)['data'] as Map : hit.first);
  }
  String listKey = 'list_day10';
  bool failList = false;
  final lists = <Map<String, dynamic>>[];
  final previews = <Map<String, dynamic>>[];
  final saves = <Map<String, dynamic>>[];
  final acts = <(String, Map<String, dynamic>)>[];

  /// كم مرّةً قُرئت قائمة «لا يطفى».
  int exemptGets = 0;

  /// من {targets}: كم واحداً يردّه الخادم «لم يُعرف مفتاحه» (skipped).
  int skipTargets = 0;

  /// المعاينة تردّ عدّادات هذا الردّ (الإعدادات نفسها ⇒ عدّادات القائمة) — «list_ceiling» لعدّ «ملتزم» و«ضمن سقفه».
  String previewCountsKey = 'list_day10';

  /// «أضف مشتركاً بالبحث» (٩ ديسمبر): بحث الشركة `/api/v2/subscribers` بشكل ردّه (صفوف الساس: idx/username/firstname/lastname) — ما
  /// وصل من استعلامات، وتعذّره.
  final searches = <Map<String, dynamic>>[];
  bool failSearch = false;

  /// «نطاق العرض» (حسابٌ يخفي مدراء لا يُرقَّم): الصفحة مرفوضة 409 PAGED_SCOPE كالخادم (وسؤال الحجم page=1&size=1 يُجاب «لا يرقّم»)،
  /// والقائمة الكاملة (بلا page) تأتي كلّها — [fullLists] كم مرّةً جُلبت.
  bool pagedScope = false;
  int fullLists = 0;

  /// القائمة الكاملة تتعذّر (ساس الشركة لا يستجيب) — بنصّ الخادم.
  bool failFullList = false;

  /// شركةٌ بلا ترقيم: تتجاهل page/q وتردّ قائمتها كاملة (بلا paged).
  bool unpaged = false;
  List<Map<String, dynamic>> subscribers = [
    {'idx': '71', 'username': 'ali.new', 'firstname': 'علي', 'lastname': 'جديد'},
    {'idx': '72', 'username': 'ali.two', 'firstname': '', 'lastname': ''},
    {'idx': '73', 'username': 'zainab', 'firstname': 'زينب', 'lastname': 'كاظم'},
  ];

  Map<String, dynamic> get _base => (c[listKey] as Map)['data'] as Map<String, dynamic>;

  Map<String, dynamic> _list(Map<String, dynamic> qp) {
    final status = '${qp['status'] ?? 'all'}';
    final off = int.tryParse('${qp['offset'] ?? 0}') ?? 0;
    final lim = int.tryParse('${qp['limit'] ?? 50}') ?? 50;
    final all = [
      for (final it in _base['items'] as List)
        if (status == 'all' || (it as Map)['status'] == status) it,
    ];
    final page = all.skip(off).take(lim).toList();
    return {
      'success': true,
      'data': {..._base, 'items': page, 'total': all.length, 'offset': off, 'has_more': all.length > off + lim},
    };
  }

  Map<String, dynamic> _bodyOf(RequestOptions o) {
    final d = o.data;
    if (d is Map) return Map<String, dynamic>.from(d);
    if (d is String && d.isNotEmpty) return Map<String, dynamic>.from(jsonDecode(d) as Map);
    return {};
  }

  Map<String, dynamic> _results(List subs, String key) => {
        'success': true,
        'data': {
          'results': [for (final s in subs) {'sub': s, 'ok': true}],
          key: subs.length,
        },
      };

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    Object? body;
    var status = 200;
    final b = _bodyOf(o);
    switch (o.path) {
      case '/api/v2/debt-cutoff/me':
        body = me;
      case '/api/v2/debt-cutoff/list':
        lists.add(Map<String, dynamic>.from(o.queryParameters));
        if (failList) {
          status = 409;
          body = {'success': false, 'code': 'DEBT_CUTOFF_ERROR', 'message': 'تعذّر تنفيذ الطلب — أعد المحاولة'};
        } else {
          body = _list(o.queryParameters);
        }
      case '/api/v2/debt-cutoff/preview':
        previews.add(b);
        // «كلّ الديون» ⇒ ردّها المسجَّل — إلّا إن طُلبت عدّادات ردٍّ بعينه ([previewCountsKey])
        body = b['scope'] == 'all' && previewCountsKey == 'list_day10'
            ? c['preview_all']
            : {'success': true, 'data': {'settings': {...(_base['settings'] as Map), ...b}, 'counts': (c[previewCountsKey] as Map)['data']['counts']}};
      case '/api/v2/debt-cutoff/settings':
        if (o.method == 'PUT') {
          saves.add(b);
          body = {'success': true, 'data': {...(_base['settings'] as Map), ...b, 'enabled': b['enabled'] != false}};
        } else {
          body = {'success': true, 'data': _base['settings']};
        }
      case '/api/v2/debt-cutoff/disable':
        acts.add(('disable', b));
        body = _results(b['subs'] as List, 'disabled');
      case '/api/v2/debt-cutoff/enable':
        acts.add(('enable', b));
        final until = DateTime.now().add(const Duration(days: 7)).toUtc().toIso8601String();
        body = {
          'success': true,
          'data': {
            'results': [for (final s in b['subs'] as List) {'sub': s, 'ok': true, 'until': until}],
            'enabled': (b['subs'] as List).length,
          },
        };
      case '/api/v2/debt-cutoff/postpone':
        acts.add(('postpone', b));
        body = {'success': true, 'data': {'postponed': (b['subs'] as List).length, 'until': DateTime.now().toUtc().toIso8601String()}};
      // «لا يطفى» (٩ ديسمبر): GET = قائمة المستثنين (عقد الإعدادات المتقدّمة، وبلاه فارغة)؛ POST كالخادم — حتى متى من days/until،
      // ومجموعة ({subs}) ⇒ عددهم
      case '/api/v2/debt-cutoff/exempt':
        if (o.method == 'GET') {
          exemptGets += 1;
          body = c['exempt_list'] ?? {'success': true, 'data': {'items': [], 'total': 0}};
        } else {
          acts.add(('exempt', b));
          final on = b['on'] != false;
          final days = b['days'];
          final until = !on
              ? null
              : b['until'] != null
                  ? DateTime.parse('${b['until']}T21:00:00Z').toIso8601String()
                  : days is int
                      ? DateTime.now().add(Duration(days: days)).toUtc().toIso8601String()
                      : null;
          // «أضف مشتركين بالبحث» دفعةً واحدة (٩ ديسمبر): {targets:[{idx, username}]} ⇒ كالخادم {count, subs, skipped}
          body = b['targets'] is List
              ? {
                  'success': true,
                  'data': {
                    'count': (b['targets'] as List).length - skipTargets,
                    'exempt': on,
                    'until': until,
                    'subs': [for (final x in b['targets'] as List) '${(x as Map)['idx']}'],
                    'max_debt': on ? b['max_debt'] : null,
                    'skipped': skipTargets,
                  },
                }
              : b['subs'] is List
              ? {'success': true, 'data': {'count': (b['subs'] as List).length, 'exempt': on, 'until': until, 'subs': b['subs']}}
              : {'success': true, 'data': {'sub': b['sub'] ?? b['username'], 'exempt': on, 'until': until, 'max_debt': on ? b['max_debt'] : null}};
        }
      case '/api/v2/subscribers':
        searches.add(Map<String, dynamic>.from(o.queryParameters));
        if (failSearch) {
          status = 409;
          body = {'success': false, 'message': 'تعذّر جلب المشتركين — أعد المحاولة'};
        } else if (o.queryParameters['page'] == null || unpaged) {
          fullLists += 1;
          if (failFullList) {
            status = 503;
            body = {'success': false, 'message': 'ساس الشركة لا يستجيب الآن — أعد المحاولة بعد قليل'};
          } else {
            body = {'success': true, 'data': subscribers};
          }
        } else if (pagedScope) {
          if ('${o.queryParameters['size']}' == '1') {
            body = {'success': true, 'paged': false, 'view_scope': true, 'data': []};
          } else {
            status = 409;
            body = {'success': false, 'code': 'PAGED_SCOPE', 'message': 'نطاق العرض مفعّلٌ لهذا الحساب — تُعرض القائمة الكاملة'};
          }
        } else {
          final q = '${o.queryParameters['q'] ?? ''}'.toLowerCase();
          body = {
            'success': true,
            'paged': true,
            'data': [
              for (final x in subscribers)
                if ('${x['username']} ${x['firstname']} ${x['lastname']}'.toLowerCase().contains(q)) x,
            ],
          };
        }
      // «استثناء بالباقة/بالمدير» (٩ ديسمبر): قائمتا الاختيار
      case '/api/v2/packages':
        body = {'success': true, 'data': [{'id': 9, 'name': 'VIP'}, {'id': 3, 'name': 'Basic'}]};
      case '/api/v2/managers':
        body = {'success': true, 'data': [{'id': 11, 'username': 'm1'}, {'id': 12, 'username': 'm2'}]};
      case '/api/v2/debt-cutoff/exempt/sub':
        body = c['exempt_sub'] ?? {'success': false, 'message': 'غير موجود'};
        if (c['exempt_sub'] == null) status = 404;
      case '/api/v2/debt-cutoff/rules' when rc != null:
        if (o.method == 'POST') {
          ruleActs.add(('create', b));
          body = rc!['rule_created'];
        } else if (failRules) {
          status = 409;
          body = {'success': false, 'code': 'DEBT_CUTOFF_ERROR', 'message': 'تعذّر تنفيذ الطلب — أعد المحاولة'};
        } else {
          body = rc![rulesKey];
        }
      case '/api/v2/debt-cutoff/rules/preview' when rc != null:
        rulePreviews.add(b);
        final h = (b['schedule'] as Map?)?['hour'];
        if (h is int && (h < 10 || h > 19)) {
          status = 422;
          body = rc!['preview_422'];
        } else {
          body = rc![rulePreviewKey];
        }
      default:
        final m = rc == null ? null : _ruleId.firstMatch(o.path);
        if (m != null && (o.method == 'PUT' || o.method == 'DELETE')) {
          final id = int.parse(m[1]!);
          if (o.method == 'DELETE') {
            ruleActs.add(('delete $id', b));
            body = {'success': true, 'data': {'deleted': true, 'id': id, 'dropped': 1}};
          } else {
            ruleActs.add(('update $id', b));
            body = {'success': true, 'data': {..._ruleOf(id), ...b, 'id': id}};
          }
        } else {
          status = 404;
          body = {'success': false, 'message': 'غير موجود'};
        }
    }
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}
