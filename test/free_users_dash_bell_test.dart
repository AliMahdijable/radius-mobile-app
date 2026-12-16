import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/dashboard_api.dart';
import 'package:rad_mysvcs/api/free_users_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/dashboard/dashboard_screen.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/subscribers_card.dart';
import 'package:rad_mysvcs/screens/notifications/inbox_screen.dart';
import 'package:rad_mysvcs/services/dashboard_load_order.dart';
import 'package:rad_mysvcs/services/alerts_service.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «الفري بكل النظام» (١٦ ديسمبر — المالك: «اي سوّي عدّادات الرئيسية والجرس بتاريخ الفري»): عدّادات الرئيسيّة (الحلقة و«التجديدات
/// القادمة»)، والجرس، وقائمتا صندوق الإشعارات — يوزر الفري بانتهائه كما يُعرض («مدفوع حتى») لا بتاريخ الشركة البعيد؛ وبلا قسم الفري
/// كما كانت حرفاً.

String _two(int n) => n.toString().padLeft(2, '0');
String _sas(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}:00';

/// صفّ ساس: [exp] تاريخ الشركة، متّصلٌ أو لا.
Map<String, Object?> _row(String idx, String user, DateTime exp, {bool online = false, bool enabled = true}) => {
      'idx': idx,
      'username': user,
      'firstname': user,
      'lastname': '',
      'profile_name': 'FTTH 35',
      'expiration': _sas(exp),
      'online_status': online ? 1 : 0,
      'enabled': enabled ? 1 : 0,
    };

/// قائمة الفري: idx ⇒ «مدفوع حتى» (null = بانتظار البيع). [until]: حدود التقويم (مفتاح free_users_until) — غيابها ⇒ لا تاريخ فري.
FreeList _free(Map<String, DateTime?> paid, {bool until = true, bool enabled = true}) => FreeList.fromJson({
      'success': true,
      'enabled': enabled,
      'family': 'sas4',
      'items': [
        for (final e in paid.entries)
          {
            'id': 100 + int.parse(e.key),
            'idx': e.key,
            'username': 'free${e.key}@najaf',
            'sub_name': 'حامل ${e.key}',
            'price': 15000,
            'state': e.value == null ? 'pending' : (e.value!.isBefore(DateTime.now()) ? 'expired' : 'active'),
            'paid_until': e.value == null ? null : _sas(e.value!),
            'minutes_left': e.value?.difference(DateTime.now()).inMinutes,
            'sas_enabled': 1,
            'fail_count': 0,
            if (until) ...{'until_min': '2027-01-01', 'until_max': '2027-12-01'},
          },
      ],
      'summary': {'active': 1, 'expired': 0, 'pending': 0, 'ending_soon': 0},
    })!;

List<Subscriber> _subs(List<Map<String, Object?>> rows) => rows.map(Subscriber.fromJson).toList();

ResponseBody _json(Object body) => ResponseBody.fromString(jsonEncode(body), 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });

class _Server implements HttpClientAdapter {
  _Server(this.inner, {required this.rows});
  final HttpClientAdapter inner;
  final List<Map<String, Object?>> rows;
  bool big = false;
  List<Map<String, Object?>> bigExpired = const [];
  List<Map<String, Object?>> bigNear = const [];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final path = o.uri.path;
    if (path == '/api/v2/subscribers') {
      final q = o.queryParameters;
      if (q['page'] != null && q['tab'] == null) {
        return _json({'success': true, 'paged': big, 'total': big ? 9000 : rows.length, 'data': const []});
      }
      if (q['tab'] != null) {
        final r = q['tab'] == 'expired_today' ? bigExpired : bigNear;
        return _json({'success': true, 'paged': true, 'total': r.length, 'last_page': 1, 'data': r});
      }
      return _json({'success': true, 'data': rows});
    }
    if (path == '/api/v2/online-users') return _json({'success': true, 'data': const []});
    return inner.fetch(o, rs, cf);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _step(WidgetTester t, Duration total) async {
  for (var ms = 0; ms < total.inMilliseconds; ms += 100) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  tearDown(() {
    FreeUsersState.reset();
    AlertsService.reset();
    AlertsService.clock = DateTime.now;
  });

  group('عدّادات الرئيسيّة (DashboardApi.countsOf)', () {
    final now = DateTime.now();
    // تاريخ الشركة البعيد ليوزرات الفري (2099) — وما يبيعه الوكيل «مدفوع حتى»
    final far = DateTime(2099, 1, 1, 10);
    List<Subscriber> sample() => _subs([
          _row('1', 'free.expired.on', far, online: true), // مدفوع حتى: قبل يومين ⇒ منتهٍ «بدون نت»
          _row('2', 'free.near', far), // مدفوع حتى: بعد يومين ⇒ قارب الانتهاء، غير متّصل
          _row('3', 'free.pending', far), // بانتظار البيع ⇒ لا انتهاء
          _row('4', 'plain.active.on', now.add(const Duration(days: 20)), online: true),
          _row('5', 'plain.expired', now.subtract(const Duration(days: 3))),
        ]);
    Map<String, DateTime?> paid() => {
          '1': now.subtract(const Duration(days: 2)),
          '2': DateTime(now.year, now.month, now.day + 2, 12), // بعد يومين بالتقويم ظهراً — بلا حافّة منتصف الليل
          '3': null,
        };

    test('بلا قسم الفري: بتاريخ الشركة كما كانت', () {
      final r = DashboardApi.countsOf(sample());
      expect([r.active, r.expired, r.online, r.offline, r.nearExpiry, r.onlineNoPlan, r.totalSubs], [4, 1, 2, 2, 0, 0, 5]);
      expect(r.expiringByDay!.reduce((a, b) => a + b), 0, reason: 'الكلّ بعد ١٤ يوماً أو منتهٍ');
    });

    test('بقسم الفري: يوزر الفري بـ«مدفوع حتى» — المنتهي والقارب و«بدون نت» و«التجديدات القادمة»؛ بانتظار البيع غير منتهٍ', () {
      FreeUsersState.seen(_free(paid()));
      final r = DashboardApi.countsOf(sample());
      // فعّال: free.near + free.pending + plain.active.on = 3؛ منتهٍ: free.expired.on + plain.expired = 2
      expect(r.active, 3);
      expect(r.expired, 2);
      expect(r.online, 1, reason: 'free.expired.on متّصلٌ منتهٍ ⇒ «بدون نت» لا «متصل»');
      expect(r.onlineNoPlan, 1);
      expect(r.offline, 2, reason: 'free.near + free.pending');
      expect(r.nearExpiry, 1, reason: 'free.near وحده');
      expect(r.expiringByDay![2], 1, reason: 'ينتهي بعد يومين بالتقويم');
      expect(r.expiringByDay!.reduce((a, b) => a + b), 1);
      expect(r.totalSubs, 5);
      expect(r.source, hasLength(5), reason: 'تُعدّ منها ثانيةً حين تصل تواريخ الفري');
    });

    test('بلا حدود التقويم (free_users_until مطفأ) أو القسم مطفأ ⇒ بتاريخ الشركة', () {
      FreeUsersState.seen(_free(paid(), until: false));
      expect(DashboardApi.countsOf(sample()).expired, 1);
      FreeUsersState.seen(_free(paid(), enabled: false));
      expect(DashboardApi.countsOf(sample()).expired, 1);
    });

    test('«كل الشركات» (صفٌّ بشركته) ⇒ بتاريخ الشركة', () {
      FreeUsersState.seen(_free(paid()));
      final rows = sample().map((s) => s.withCompany('c0123456789ab')).toList();
      expect(DashboardApi.countsOf(rows).expired, 1);
    });

    test('المهمَل يُستثنى بصفّه الأصليّ — يوزرٌ بانتظار البيع بلا باقة لا يصير «مهمَلاً»', () {
      FreeUsersState.seen(_free({'3': null}));
      final rows = _subs([
        {..._row('3', 'free.pending', far), 'profile_name': ''},
      ]);
      expect(DashboardApi.countsOf(rows).totalSubs, 1);
      expect(DashboardApi.countsOf(rows).active, 1);
    });
  });

  group('الجرس (AlertsService)', () {
    // ساعة ثابتة: منتصف النهار — «انتهوا اليوم» و«أقلّ من ٢٤ ساعة» بلا حافّة منتصف الليل
    final noon = DateTime(2026, 12, 16, 12);
    final far = DateTime(2099, 1, 1, 10);

    test('يوزر الفري بـ«مدفوع حتى»: انتهى صباحاً ⇒ «انتهوا اليوم»، وبعد ٥ ساعات ⇒ «أقلّ من ٢٤ ساعة»؛ وتاريخ شركته لا يُعدّ', () {
      AlertsService.clock = () => noon;
      final list = _subs([
        _row('1', 'free.today', far),
        _row('2', 'free.soon', far),
        _row('6', 'plain.soon', noon.add(const Duration(hours: 3))),
        // تاريخ الشركة «اليوم» ليوزرٍ فريٍّ مدفوعٍ لبعد شهر ⇒ لا يُعدّ
        _row('7', 'free.company.today', noon.subtract(const Duration(hours: 2))),
      ]);
      AlertsService.updateFrom(list);
      expect([AlertsService.expiredTodayCount.value, AlertsService.nearExpiryCount.value], [1, 1], reason: 'قبل قائمة الفري: بتاريخ الشركة');

      FreeUsersState.seen(_free({
        '1': DateTime(2026, 12, 16, 8),
        '2': DateTime(2026, 12, 16, 17),
        '7': DateTime(2027, 1, 16, 12),
      }));
      AlertsService.recount();
      expect(AlertsService.expiredTodayCount.value, 1, reason: 'free.today وحده');
      expect(AlertsService.nearExpiryCount.value, 2, reason: 'free.soon + plain.soon');
      expect(AlertsService.count.value, 3);
      expect(AlertsService.fresh.value, 3);

      // بيعٌ/تعديلٌ يغيّر القائمة ⇒ recount بلا طلب
      FreeUsersState.seen(_free({'1': DateTime(2027, 2, 1, 8), '2': DateTime(2026, 12, 16, 17), '7': DateTime(2027, 1, 16, 12)}));
      AlertsService.recount();
      expect([AlertsService.expiredTodayCount.value, AlertsService.nearExpiryCount.value], [0, 2]);

      // بلا قسم الفري ⇒ كما كان
      FreeUsersState.reset();
      AlertsService.recount();
      expect([AlertsService.expiredTodayCount.value, AlertsService.nearExpiryCount.value], [1, 1]);
    });

    test('«تعليم الكلّ كمقروء»: يوزر الفري يدخل «أقلّ من ٢٤ ساعة» بـ«مدفوع حتى» − ٢٤ س', () {
      AlertsService.clock = () => noon;
      FreeUsersState.seen(_free({'2': DateTime(2026, 12, 16, 17)}));
      AlertsService.setSeenCutoff(DateTime(2026, 12, 15, 18)); // قبل دخوله (17:00 أمس)
      AlertsService.updateFrom(_subs([_row('2', 'free.soon', far)]));
      expect([AlertsService.count.value, AlertsService.fresh.value], [1, 0], reason: 'دخل 17:00 أمس — قبل القراءة 18:00');
      AlertsService.setSeenCutoff(DateTime(2026, 12, 15, 16));
      expect(AlertsService.fresh.value, 1);
    });

    test('recount بلا قائمةٍ معروفة (حسابٌ كبير بأعداد الخادم) لا يغيّر شيئاً', () {
      AlertsService.setCounts(near: 4, expiredToday: 2);
      FreeUsersState.seen(_free({'2': DateTime(2026, 12, 16, 17)}));
      AlertsService.recount();
      expect([AlertsService.nearExpiryCount.value, AlertsService.expiredTodayCount.value], [4, 2]);
    });
  });

  group('صندوق الإشعارات', () {
    setUpAll(visualSetUpAll);
    const phone = VisualDevice('', Size(390, 900), 1);

    Future<void> down(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
      SubscribersApi.clearAllCaches();
      AlertsService.reset();
      FreeUsersState.reset();
      await visualTearDown();
    }

    testWidgets('القائمتان بتاريخ الفري (و«باقي…» منه)، ووصول قائمة الفري بعد الفتح يعيدهما بلا طلب', (t) async {
      final inner = await visualSetUp(s1bSasOwner);
      final now = DateTime.now();
      final far = DateTime(2099, 1, 1, 10);
      final srv = _Server(inner, rows: [
        _row('1', 'free.soon', far),
        _row('2', 'free.company.soon', now.add(const Duration(hours: 4))), // مدفوعٌ لبعد شهر
        _row('6', 'plain.soon', now.add(const Duration(hours: 6))),
      ]);
      ApiClient.dio.httpClientAdapter = srv;
      SubscribersApi.clearAllCaches();
      BigSubscribersApi.reset();

      await pumpVisual(t, phone, home: (_) => const InboxScreen());
      await _step(t, const Duration(seconds: 5));
      // قبل قائمة الفري: بتاريخ الشركة
      expect(find.text('free.company.soon'), findsWidgets);
      expect(find.text('free.soon'), findsNothing);

      final soon = now.add(const Duration(hours: 2, minutes: 10));
      FreeUsersState.seen(_free({'1': soon, '2': now.add(const Duration(days: 30))}));
      await _step(t, const Duration(milliseconds: 600));
      expect(find.text('free.soon'), findsWidgets, reason: 'مدفوعٌ حتى بعد ساعتين');
      expect(find.text('free.company.soon'), findsNothing, reason: 'تاريخ شركته لا يُعدّ — مدفوعٌ لبعد شهر');
      expect(find.text('plain.soon'), findsWidgets);
      expect(AlertsService.nearExpiryCount.value, 2);
      // «متبقي 2 ساعة…» من «مدفوع حتى» (بعد ساعتين وعشر دقائق) لا من 2099
      expect(find.textContaining('متبقي 2 ساعة'), findsOneWidget);
      expect(t.takeException(), isNull);
      await down(t);
    });

    testWidgets('الحساب الكبير: صفوف الخادم كما هي، و«باقي…» ليوزر الفري من «مدفوع حتى»', (t) async {
      final inner = await visualSetUp(s1bSasOwner);
      final now = DateTime.now();
      final far = DateTime(2099, 1, 1, 10);
      final srv = _Server(inner, rows: const [])
        ..big = true
        ..bigNear = [_row('1', 'free.soon', far)];
      ApiClient.dio.httpClientAdapter = srv;
      SubscribersApi.clearAllCaches();
      BigSubscribersApi.reset();
      FreeUsersState.seen(_free({'1': now.add(const Duration(hours: 3, minutes: 30))}));

      await pumpVisual(t, phone, home: (_) => const InboxScreen());
      await _step(t, const Duration(seconds: 5));
      expect(find.text('free.soon'), findsWidgets);
      expect(AlertsService.nearExpiryCount.value, 1, reason: 'عدد الخادم (بتاريخ الفري هناك)');
      // «متبقي 3 ساعة و…» من «مدفوع حتى» لا «متبقي 26… يوم» من تاريخ الشركة
      expect(find.textContaining('متبقي 3 ساعة'), findsOneWidget);
      expect(t.takeException(), isNull);
      await down(t);
    });
  });

  group('الرئيسيّة الحقيقيّة', () {
    setUpAll(visualSetUpAll);

    testWidgets('وصول قائمة الفري بعد العدّ ⇒ الحلقة والجرس من القائمة نفسها بلا طلب؛ وزوالها يعيدهما', (t) async {
      final server = await visualSetUp(s1bSasOwner);
      final log = <String>[];
      ApiClient.dio.httpClientAdapter = _Logged(server, log);
      SubscribersApi.clearAllCaches();
      BigSubscribersApi.reset();
      DashboardLoadOrder.debugReset();
      await pumpVisual(t, phone, home: (_) => const DashboardScreen());
      await settle(t, seconds: 6);
      final card = find.byType(SubscribersCard);
      expect(card, findsOneWidget);
      final before = t.widget<SubscribersCard>(card).stats!;
      // العيّنة: idx 1 (ali1) فعّالٌ متّصل لعشرين يوماً بتاريخ الشركة
      final listCalls = log.where((l) => l == 'GET /api/v2/subscribers').length;

      FreeUsersState.seen(_free({'1': DateTime.now().subtract(const Duration(days: 2))}));
      await t.pump(const Duration(milliseconds: 300));
      final after = t.widget<SubscribersCard>(card).stats!;
      expect(after.expired, before.expired + 1, reason: 'مدفوعٌ حتى قبل يومين');
      expect(after.active, before.active - 1);
      expect(after.online, before.online - 1);
      expect(after.onlineNoPlan, before.onlineNoPlan + 1, reason: 'متّصلٌ ومنتهٍ بتاريخ الفري ⇒ «بدون نت»');
      expect(after.total, before.total);
      expect(log.where((l) => l == 'GET /api/v2/subscribers').length, listCalls, reason: 'بلا طلب قائمةٍ ثانٍ');

      // مدفوعٌ حتى بعد ٥ ساعات ⇒ «أقلّ من ٢٤ ساعة» بالجرس
      final near0 = AlertsService.nearExpiryCount.value;
      FreeUsersState.seen(_free({'1': DateTime.now().add(const Duration(hours: 5))}));
      await t.pump(const Duration(milliseconds: 300));
      expect(AlertsService.nearExpiryCount.value, near0 + 1);
      expect(t.widget<SubscribersCard>(card).stats!.nearExpiry, before.nearExpiry + 1);

      FreeUsersState.reset();
      await t.pump(const Duration(milliseconds: 300));
      final back = t.widget<SubscribersCard>(card).stats!;
      expect([back.expired, back.active, back.online, back.onlineNoPlan, back.nearExpiry],
          [before.expired, before.active, before.online, before.onlineNoPlan, before.nearExpiry]);
      expect(AlertsService.nearExpiryCount.value, near0);
      expect(t.takeException(), isNull);

      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 8));
      SubscribersApi.clearAllCaches();
      DashboardLoadOrder.debugReset();
      await visualTearDown();
    });
  });
}

class _Logged implements HttpClientAdapter {
  _Logged(this.inner, this.log);
  final HttpClientAdapter inner;
  final List<String> log;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) {
    log.add('${o.method} ${o.path}');
    return inner.fetch(o, rs, cf);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}
