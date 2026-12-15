import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

/// خادمٌ وهميّ لـ«الرسائل المجدولة» (١٣ ديسمبر ٢٠٢٦) — ردود **الخادم الحقيقيّ** لصفحة المالك ٢:
///   • الملخّص: test/fixtures/schedules_summary_contract.json — مخرج server/scheduleControls.summary الحيّ (13 ديسمبر 00:13، قراءةٌ وحدها).
///   • «قرب الانتهاء» القادم: أعداد ساسه الحقيقيّة لمواعيد 13–19 ديسمبر (0،0،2،4،8،3،3 — بقاعدة المجدول).
///   • «تذكير الدين»: معاينته (53 يصلهم من 56 مديناً، 3 بلا رقم، المجموع 2,895,000).
///   • القالبان نصّا الصفحة حرفاً (بلا الرموز التعبيريّة: خطّ الاختبار بلا رموز).
/// الإجراءات (schedule-control والتبديل) تُسجَّل وتُطبَّق على الحالة كالخادم.
class SchedServer implements HttpClientAdapter {
  SchedServer(this.inner, {DateTime? now}) : now = now ?? DateTime(2026, 12, 13, 0, 20) {
    final j = jsonDecode(File('test/fixtures/schedules_summary_contract.json').readAsStringSync()) as Map<String, dynamic>;
    for (final raw in j['items'] as List) {
      final m = Map<String, dynamic>.from(raw as Map);
      items[m['type'] as String] = m;
    }
  }

  final HttpClientAdapter inner;
  final DateTime now;
  final items = <String, Map<String, dynamic>>{};

  /// خادمٌ أقدم بلا المسار.
  bool summaryMissing = false;

  /// الساس لا يُجلب الآن (expiry-calendar ⇒ 503).
  bool calendarDown = false;

  final controls = <Map<String, dynamic>>[];

  /// «الجدولة الموقوفة» (١٥ ديسمبر): بند held لكلّ نوع كما يكتبه server/scheduleControls (count · reason · since · until · resume_at).
  final held = <String, Map<String, dynamic>>{};

  /// نتيجة resume_rows (افتراضاً: كلّها عادت).
  Map<String, dynamic>? resumeRows;

  Map<String, dynamic> _withHeld(String type) => {...items[type]!, if (held[type] != null) 'held': held[type]};
  final toggles = <Map<String, dynamic>>[];
  final log = <String>[];

  static const expiryCounts = [0, 0, 2, 4, 8, 3, 3];

  static const debtTpl = 'تذكير بوجود ديون\n\nعزيزي {firstname}،\n\nنود تذكيرك بوجود مبلغ مستحق على حسابك، والتفاصيل كالتالي:\n\n'
      'الباقة: {package_name}\nالسعر: {package_price}\nتاريخ الانتهاء: {expiry_date}\nالمبلغ المستحق: {debt_amount}\n'
      'الأيام المتبقية: {days_remaining} يوم\n\nيرجى تسديد المبلغ لتفادي إيقاف الخدمة\nمع تحياتنا';
  static const expTpl = 'تنبيه قرب انتهاء الاشتراك\n\nعزيزي {firstname}،\n\nنود إعلامك بقرب انتهاء اشتراكك، وهذه التفاصيل:\n\n'
      'الباقة: {package_name}\nالسعر: {package_price}\nتاريخ الانتهاء: {expiry_date}\nالأيام المتبقية: {days_remaining} يوم\n'
      'الديون: {debt_amount}\n\nيرجى التجديد لتفادي انقطاع الخدمة\nمع تحياتنا';

  static ResponseBody _json(int status, Object body) =>
      ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

  static String _pad(int n) => n.toString().padLeft(2, '0');
  static String _wall(DateTime d) => '${d.year}-${_pad(d.month)}-${_pad(d.day)} ${_pad(d.hour)}:${_pad(d.minute)}';

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final m = o.method.toUpperCase();
    final p = o.path;
    if (p.startsWith('/api/whatsapp/schedules-summary/')) {
      log.add('$m ${p.endsWith('/expiry-calendar') ? 'calendar' : 'summary'}');
      if (summaryMissing) return _json(404, {'success': false, 'message': 'Not found'});
      if (p.endsWith('/expiry-calendar')) {
        if (calendarDown) return _json(503, {'success': false, 'code': 'LIST_UNAVAILABLE', 'message': 'تعذّر جلب المشتركين الآن'});
        final up = (items['expiry_warning']!['upcoming'] as List).cast<Map>();
        return _json(200, {
          'success': true,
          'days_before': 3,
          'runs': [
            for (var i = 0; i < up.length; i++) {'at': up[i]['at'], 'count': i < expiryCounts.length ? expiryCounts[i] : 0, 'no_phone': 0},
          ],
        });
      }
      return _json(200, {'success': true, 'now': _wall(now), 'controls': true, 'items': [_withHeld('expiry_warning'), _withHeld('debt_reminder')]});
    }
    if (m == 'POST' && p == '/api/whatsapp/schedule-control') {
      final b = Map<String, dynamic>.from(o.data as Map);
      controls.add(b);
      final type = b['scheduleType'] as String;
      if (b['action'] == 'resume_rows' || b['action'] == 'cancel_rows') {
        final h = held[type];
        if (h == null) return _json(409, {'success': false, 'code': 'NO_HELD_ROWS', 'message': 'لا رسائل موقوفة لهذه الجدولة'});
        if (b['action'] == 'resume_rows' && b['when'] == 'next' && h['resume_at'] == null) {
          return _json(409, {'success': false, 'code': 'NO_NEXT_RUN', 'message': 'لا موعد قادم لهذه الجدولة — شغّلها أو اختر «أرسلها الآن»'});
        }
        held.remove(type);
        final n = h['count'] as int;
        final rows = b['action'] == 'cancel_rows'
            ? {'cancelled': n}
            : (resumeRows ?? {'released': n, 'expired': 0, 'duplicate': 0, 'at': b['when'] == 'next' ? h['resume_at'] : _wall(now)});
        return _json(200, {'success': true, 'item': _withHeld(type), 'rows': rows});
      }
      final it = Map<String, dynamic>.from(items[type]!);
      final up = [for (final u in it['upcoming'] as List) Map<String, dynamic>.from(u as Map)];
      switch (b['action']) {
        case 'skip':
          final date = (b['date'] as String?) ?? (up.first['at'] as String).substring(0, 10);
          it['skip_date'] = date;
          for (final u in up) {
            u['skipped'] = (u['at'] as String).startsWith(date);
          }
          it['state'] = 'skip';
        case 'unskip':
          it['skip_date'] = null;
          for (final u in up) {
            u['skipped'] = false;
          }
          it['state'] = 'on';
        case 'pause':
          final forever = b['forever'] == true;
          final until = forever ? '2099-12-31 23:59' : _wall(now.add(Duration(days: b['days'] as int)));
          it['paused_until'] = until;
          it['paused_forever'] = forever;
          for (final u in up) {
            u['paused'] = (u['at'] as String).compareTo(until) < 0;
          }
          it['state'] = 'paused';
        case 'resume':
          it['paused_until'] = null;
          it['paused_forever'] = false;
          for (final u in up) {
            u['paused'] = false;
          }
          it['state'] = 'on';
      }
      it['upcoming'] = up;
      items[type] = it;
      return _json(200, {'success': true, 'item': _withHeld(type)});
    }
    if (m == 'PATCH' && p == '/api/whatsapp/schedule-toggle') {
      final b = Map<String, dynamic>.from(o.data as Map);
      toggles.add(b);
      final it = Map<String, dynamic>.from(items[b['scheduleType']]!);
      it['enabled'] = b['isEnabled'] == true;
      it['state'] = b['isEnabled'] == true ? 'on' : 'off';
      items[b['scheduleType'] as String] = it;
      return _json(200, {'success': true});
    }
    if (m == 'GET' && p.startsWith('/api/whatsapp/schedule-debt-preview/')) {
      return _json(200, {
        'success': true, 'dryRun': true, 'scheduled': true, 'mode': 'debtors', 'count': 53, 'audience': 56, 'missing': 3,
        'deduped': 0, 'excludedHighRisk': 0, 'rows': [], 'truncated': false, 'audienceKey': 'a' * 32, 'total': 56, 'debt_sum': 2895000,
      });
    }
    if (m == 'GET' && p.startsWith('/api/whatsapp/schedules/')) {
      return _json(200, {
        'success': true,
        'schedules': [
          {
            'id': 1, 'admin_id': 'supernet:12', 'schedule_type': 'expiry_warning', 'is_enabled': 1, 'scheduled_time': '16:00:00',
            'active_days': [0, 1, 2, 3, 4, 5, 6], 'schedule_mode': 'weekly', 'month_days': null, 'days_before': 3,
            'channel_preference': 'auto', 'debt_filter': null,
          },
          {
            'id': 360, 'admin_id': 'supernet:12', 'schedule_type': 'debt_reminder', 'is_enabled': 1, 'scheduled_time': '09:00:00',
            'active_days': [5], 'schedule_mode': 'monthly', 'month_days': [15], 'days_before': null,
            'channel_preference': 'auto', 'debt_filter': null,
          },
        ],
      });
    }
    if (m == 'GET' && p.startsWith('/api/whatsapp/templates/')) {
      return _json(200, {
        'success': true,
        'templates': [
          {'template_type': 'expiry_warning', 'is_active': 1, 'message_content': expTpl, 'default_channel': 'auto'},
          {'template_type': 'debt_reminder', 'is_active': 1, 'message_content': debtTpl, 'default_channel': 'auto'},
        ],
      });
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}
