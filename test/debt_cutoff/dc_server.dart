import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// خادمٌ وهميّ يقدّم ردود العقد الحقيقيّة: القائمة بمرشّحها وصفحاتها من سطور [listKey]، والمعاينة كالخادم (الإعدادات نفسها ⇒
/// عدّادات القائمة؛ «كلّ الديون» ⇒ ردّها المسجَّل)، والأفعال تُسجَّل وتُردّ بشكل الخادم.
class DcFakeServer implements HttpClientAdapter {
  /// [shiftDays]: تُزاح كلّ أوقات العقد (للّقطات: «يوم 10» = اليوم) — الاختبارات بلا إزاحة (تواريخها مكتوبة).
  DcFakeServer(Map<String, dynamic> contract, {int shiftDays = 0})
      : c = shiftDays == 0 ? contract : _shift(contract, Duration(days: shiftDays)) as Map<String, dynamic>,
        me = (contract['me'] as Map).cast<String, dynamic>();

  static final _iso = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$');
  static Object? _shift(Object? v, Duration by) {
    if (v is String && _iso.hasMatch(v)) return DateTime.parse(v).add(by).toUtc().toIso8601String();
    if (v is List) return [for (final x in v) _shift(x, by)];
    if (v is Map) return {for (final e in v.entries) e.key as String: _shift(e.value, by)};
    return v;
  }

  final Map<String, dynamic> c;
  Map<String, dynamic> me;
  String listKey = 'list_day10';
  bool failList = false;
  final lists = <Map<String, dynamic>>[];
  final previews = <Map<String, dynamic>>[];
  final saves = <Map<String, dynamic>>[];
  final acts = <(String, Map<String, dynamic>)>[];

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
        body = b['scope'] == 'all'
            ? c['preview_all']
            : {'success': true, 'data': {'settings': {...(_base['settings'] as Map), ...b}, 'counts': (c['list_day10'] as Map)['data']['counts']}};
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
      case '/api/v2/debt-cutoff/exempt':
        acts.add(('exempt', b));
        body = {'success': true, 'data': {'sub': b['sub'], 'exempt': b['on'] != false}};
      default:
        status = 404;
        body = {'success': false, 'message': 'غير موجود'};
    }
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}
