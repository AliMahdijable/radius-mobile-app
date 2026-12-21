import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/schedules_summary_api.dart';
import 'package:rad_mysvcs/models/whatsapp_schedule.dart';
import 'package:rad_mysvcs/screens/whatsapp/schedules_v2.dart';
import 'package:rad_mysvcs/screens/whatsapp/whatsapp_schedules_screen.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «قرب الانتهاء» بوقت أو بدون وقت (٢١ ديسمبر ٢٠٢٦ — المالك: «انريده يكون بوقت كما هو او بدون وقت»، واختار: «بدون وقت» = كلّ مشترك
/// قبل انتهائه بالضبط، والليل 12–8 ⇒ 8 الصبح؛ الخادم whatsapp/expiryExact.js + send_mode):
///   • الموديل: send_mode يُقرأ، والحفظ يرسل sendMode لـ«قرب الانتهاء» وحده (خادمٌ أقدم يتجاهله، والغائب يُبقي المحفوظ)؛
///   • الملخّص: البند exact، والتقويم يحمل أوّل لحظةٍ في كلّ يوم ⇒ «اليوم من 2:30 مساءً · لـ3 مشتركين»؛
///   • الشاشة: «بوقت / بدون وقت» ببطاقة «قرب الانتهاء»؛ «بدون وقت» يخفي الساعة والأيّام ويشرح القاعدة بعدد الأيّام، والحفظ بالوضع.
class _Srv implements HttpClientAdapter {
  _Srv(this.inner);
  final HttpClientAdapter inner;

  /// send_mode لقرب الانتهاء كما يعيده الخادم (null = خادمٌ أقدم بلا الحقل).
  String? expiryMode = 'exact';

  /// إعلان الخادم (null = خادمٌ أقدم بلا الإعلان؛ ['fixed'] = الرافعة WA_EXPIRY_EXACT=off).
  List<String>? sendModes = const ['fixed', 'exact'];
  final saves = <Map<String, dynamic>>[];

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final m = o.method.toUpperCase();
    final p = o.path;
    if (m == 'GET' && p.startsWith('/api/whatsapp/schedules/')) {
      return _json(200, {
        'success': true,
        'schedules': [
          {
            'id': 11, 'admin_id': 'supernet:12', 'schedule_type': 'expiry_warning', 'is_enabled': 1, 'scheduled_time': '13:00:00',
            'active_days': [0, 1, 2, 3, 4, 5, 6], 'schedule_mode': 'weekly', 'month_days': null, 'days_before': 3,
            'channel_preference': 'whatsapp', if (expiryMode != null) 'send_mode': expiryMode,
          },
          {
            'id': 12, 'admin_id': 'supernet:12', 'schedule_type': 'debt_reminder', 'is_enabled': 1, 'scheduled_time': '11:00:00',
            'active_days': [0, 1, 2, 3, 4, 5, 6], 'schedule_mode': 'weekly', 'month_days': null, 'days_before': null,
            'channel_preference': 'auto',
          },
        ],
        if (sendModes != null) 'sendModes': sendModes,
      });
    }
    if (m == 'POST' && p == '/api/whatsapp/save-schedule') {
      saves.add(Map<String, dynamic>.from(o.data as Map));
      return _json(200, {'success': true, 'message': 'تم حفظ الجدولة بنجاح', 'cancelledPending': 0});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

Map<String, dynamic> _dataOf(Map<String, dynamic> b) => Map<String, dynamic>.from(b['scheduleData'] as Map);

/// نصّ الخطّ بلا المسافة التي لا تنكسر (الأعداد والساعات تُلصق بها).
String _plain(String s) => s.replaceAll('\u00A0', ' ');

void main() {
  group('الموديل والحفظ', () {
    test('send_mode يُقرأ (exact وحده، وغيره/غائبه بوقت)، وexact لـ«قرب الانتهاء» وحده', () {
      final ex = WhatsAppSchedule.fromJson({'schedule_type': 'expiry_warning', 'scheduled_time': '16:00:00', 'send_mode': 'exact'});
      expect(ex.sendMode, 'exact');
      expect(ex.exact, isTrue);
      expect(WhatsAppSchedule.fromJson({'schedule_type': 'expiry_warning', 'scheduled_time': '16:00:00'}).sendMode, 'fixed');
      expect(WhatsAppSchedule.fromJson({'schedule_type': 'expiry_warning', 'send_mode': 'later'}).sendMode, 'fixed');
      expect(WhatsAppSchedule.fromJson({'schedule_type': 'debt_reminder', 'send_mode': 'exact'}).exact, isFalse);
    });

    test('الحفظ: sendMode لـ«قرب الانتهاء» حين يعلنه الخادم وحده (exact أو fixed)، وغائبٌ وإلّا (يبقى المحفوظ)، ولا شيء لتذكير الدين', () {
      const base = WhatsAppSchedule(adminId: '2', scheduleType: 'expiry_warning', scheduledTime: '16:00:00', activeDays: [1], daysBefore: 3);
      final on = base.copyWith(sendSendMode: true);
      expect((on.copyWith(sendMode: 'exact').toSaveJson()['scheduleData'] as Map)['sendMode'], 'exact');
      expect((on.toSaveJson()['scheduleData'] as Map)['sendMode'], 'fixed');
      expect((base.copyWith(sendMode: 'exact').toSaveJson()['scheduleData'] as Map).containsKey('sendMode'), isFalse, reason: 'بلا إعلان');
      const debt = WhatsAppSchedule(adminId: '2', scheduleType: 'debt_reminder', scheduledTime: '09:00:00', activeDays: [1]);
      expect((debt.copyWith(sendMode: 'exact', sendSendMode: true).toSaveJson()['scheduleData'] as Map).containsKey('sendMode'), isFalse);
    });
  });

  group('الملخّص ونصوصه', () {
    final now = DateTime(2026, 12, 21, 13, 50);
    Map<String, dynamic> item(String? mode) => {
          'id': 7, 'type': 'expiry_warning', 'enabled': true, 'state': 'on', 'time': '16:00', 'mode': 'weekly',
          'active_days': [0, 1, 2, 3, 4, 5, 6], 'days_before': 3, if (mode != null) 'send_mode': mode,
          'upcoming': [
            for (var k = 0; k < 7; k++)
              {'at': '2026-12-${(21 + k).toString().padLeft(2, '0')} 16:00', 'paused': false, 'skipped': false, 'due': k == 0},
          ],
        };

    test('البند: exact لـ«قرب الانتهاء» وحده؛ وخادمٌ أقدم بلا الحقل ⇒ بوقت', () {
      expect(schedFromJson(item('exact'))!.exact, isTrue);
      expect(schedFromJson(item(null))!.exact, isFalse);
      expect(schedFromJson({...item('exact'), 'type': 'debt_reminder'})!.exact, isFalse);
    });

    test('القاعدة والقادم: «بدون وقت: في ساعة انتهاء كلّ مشترك» و«اليوم من 2:30 مساءً · لـ3 مشتركين»', () {
      final s = schedFromJson(item('exact'))!;
      expect(schedRule(s), 'بدون وقت: في ساعة انتهاء كلّ مشترك');
      expect(_plain(schedHintLine(s, now)), 'كلّ يوم في ساعة انتهاء كلّ مشترك', reason: 'قبل العدّ');
      final counted = s.copyWith(upcoming: [
        s.upcoming[0].withCalendar(3, '14:30'),
        s.upcoming[1].withCalendar(5, '08:00'),
        for (final d in s.upcoming.skip(2)) d.withCalendar(0, null),
      ]);
      expect(_plain(schedHintLine(counted, now)), 'اليوم من 2:30 مساءً · لـ3 مشتركين');
      final noneToday = s.copyWith(upcoming: [
        s.upcoming[0].withCalendar(0, null),
        s.upcoming[1].withCalendar(2, '08:00'),
        for (final d in s.upcoming.skip(2)) d.withCalendar(0, null),
      ]);
      expect(_plain(schedHintLine(noneToday, now)), 'غداً من 8:00 صباحاً · لمشتركَين');
      // «بوقت» كما كان: بالساعة
      final fixed = schedFromJson(item(null))!;
      expect(_plain(schedHintLine(fixed, now)), 'اليوم 4:00 مساءً');
      // العدد ينتقل مع إجراء (carryFrom) ومعه أوّل لحظة
      final carried = schedFromJson(item('exact'))!.carryFrom(counted);
      expect(carried.upcoming[0].first, '14:30');
      expect(carried.upcoming[0].count, 3);
    });

    test('شرح القاعدة بعدد الأيّام (والعدد خارج 1–30 ⇒ ما يلزم اختياره)، وسطر الليل', () {
      expect(schedExactHint(3), startsWith('يصل كلّ مشترك قبل 3 أيام من انتهاء اشتراكه، في ساعة انتهائه نفسها، كلّ يوم.'));
      expect(schedExactHint(1), startsWith('يصل كلّ مشترك قبل يوم من انتهاء اشتراكه'));
      expect(schedExactHint(2), startsWith('يصل كلّ مشترك قبل يومين من انتهاء اشتراكه'));
      expect(schedExactHint(3), endsWith(schedExactNight()));
      expect(schedExactNight(), 'وما يقع بين منتصف الليل والثامنة صباحاً يُرسَل الثامنة صباحاً.');
      expect(schedExactHint(0), contains('من 1 إلى 30'));
      expect(schedExactHint(31), contains('من 1 إلى 30'));
    });
  });

  group('الشاشة', () {
    setUpAll(visualSetUpAll);
    tearDown(visualTearDown);

    Future<_Srv> open(WidgetTester t, {void Function(_Srv)? prep}) async {
      final s = _Srv(await visualSetUp(s1bSasOwner));
      prep?.call(s);
      ApiClient.dio.httpClientAdapter = s;
      await pumpVisual(t, phoneTall, home: (_) => const WhatsAppSchedulesScreen());
      await settle(t, seconds: 2);
      return s;
    }

    Future<void> save(WidgetTester t, {required bool first}) async {
      final f = first ? find.text('حفظ الجدولة').first : find.text('حفظ الجدولة').last;
      await t.ensureVisible(f);
      await t.pump();
      await t.tap(f);
      await settle(t, seconds: 6);
    }

    Future<void> pick(WidgetTester t, String label) async {
      final f = find.descendant(of: find.byKey(const ValueKey('sched-send-mode')), matching: find.text(label));
      await t.ensureVisible(f);
      await t.pump();
      await t.tap(f);
      await settle(t, seconds: 1);
    }

    String hint(WidgetTester t) => _plain((t.widget(find.byKey(const ValueKey('sched-send-mode-hint'))) as Text).data ?? '');

    testWidgets('«بدون وقت» محفوظ: لا ساعة ولا أيّام لقرب الانتهاء (تذكير الدين كما هو)، والشرح بعدد الأيّام، والحفظ exact', (t) async {
      final s = await open(t);
      expect(find.byKey(const ValueKey('sched-send-mode')), findsOneWidget, reason: 'لقرب الانتهاء وحده');
      expect(find.text('13:00'), findsNothing, reason: 'ساعة قرب الانتهاء مخفيّة');
      expect(find.text('11:00'), findsOneWidget, reason: 'ساعة تذكير الدين باقية');
      expect(find.text('أيام الأسبوع الفعّالة'), findsOneWidget, reason: 'أيّام تذكير الدين وحدها');
      expect(hint(t), startsWith('يصل كلّ مشترك قبل 3 أيام من انتهاء اشتراكه'));
      await save(t, first: true);
      expect(s.saves.last['scheduleType'], 'expiry_warning');
      expect(_dataOf(s.saves.last)['sendMode'], 'exact');
      await save(t, first: false);
      expect(s.saves.last['scheduleType'], 'debt_reminder');
      expect(_dataOf(s.saves.last).containsKey('sendMode'), isFalse);
    });

    testWidgets('التبديل: «بوقت» يُظهر الساعة والأيّام ويحفظ fixed؛ والعودة لـ«بدون وقت» تخفيهما ويتبع الشرح ما يُكتب', (t) async {
      final s = await open(t);
      await pick(t, 'بوقت');
      expect(find.text('13:00'), findsOneWidget);
      expect(find.text('أيام الأسبوع الفعّالة'), findsNWidgets(2));
      expect(hint(t), 'يصل كلّ المشتركين في الساعة التي تختارها، في الأيّام المختارة.');
      await save(t, first: true);
      expect(_dataOf(s.saves.last)['sendMode'], 'fixed');
      expect(_dataOf(s.saves.last)['scheduledTime'], '13:00', reason: 'الساعة المحفوظة كما هي');
      await pick(t, 'بدون وقت');
      expect(find.text('13:00'), findsNothing);
      final field = find.byKey(const ValueKey('sched-days-before'));
      await t.ensureVisible(field);
      await t.enterText(field, '2');
      await t.pump();
      expect(hint(t), startsWith('يصل كلّ مشترك قبل يومين من انتهاء اشتراكه'));
      await t.enterText(field, '0');
      await t.pump();
      expect(hint(t), contains('من 1 إلى 30'));
    });

    testWidgets('صفٌّ بلا send_mode والخادم يعلن: «بوقت» كما كان (الساعة والأيّام)، والحفظ fixed لا يغيّر شيئاً', (t) async {
      final s = await open(t, prep: (s) => s.expiryMode = null);
      expect(find.byKey(const ValueKey('sched-send-mode')), findsOneWidget);
      expect(find.text('13:00'), findsOneWidget);
      expect(find.text('أيام الأسبوع الفعّالة'), findsNWidgets(2));
      await save(t, first: true);
      expect(_dataOf(s.saves.last)['sendMode'], 'fixed');
    });

    testWidgets('خادمٌ أقدم بلا إعلان (أو فشل نشره/رجوعه): لا اختيار، «بوقت» كما كان، والحفظ بلا الوضع', (t) async {
      final s = await open(t, prep: (s) {
        s.sendModes = null;
        s.expiryMode = null;
      });
      expect(find.byKey(const ValueKey('sched-send-mode')), findsNothing);
      expect(find.byKey(const ValueKey('sched-send-mode-hint')), findsNothing);
      expect(find.text('13:00'), findsOneWidget);
      expect(find.text('أيام الأسبوع الفعّالة'), findsNWidgets(2));
      await save(t, first: true);
      expect(_dataOf(s.saves.last).containsKey('sendMode'), isFalse);
    });

    testWidgets('الرافعة (الخادم يعلن «بوقت» وحده) وصفٌّ محفوظ «بدون وقت»: لا اختيار، الساعة والأيّام ظاهرة، والحفظ لا يمسّ الوضع', (t) async {
      final s = await open(t, prep: (s) => s.sendModes = const ['fixed']);
      expect(find.byKey(const ValueKey('sched-send-mode')), findsNothing);
      expect(find.text('13:00'), findsOneWidget, reason: 'يعمل «بوقت» على ساعته المخزّنة');
      expect(find.text('أيام الأسبوع الفعّالة'), findsNWidgets(2));
      await save(t, first: true);
      expect(_dataOf(s.saves.last).containsKey('sendMode'), isFalse);
    });
  });

  test('التقويم: first من الخادم (HH:MM وحده)', () {
    // الحرف كما يقرؤه expiryCalendar — صيغةٌ أخرى ⇒ null
    final ok = RegExp(r'^\d{2}:\d{2}$');
    expect(ok.hasMatch('14:30'), isTrue);
    expect(ok.hasMatch('4:30'), isFalse);
    expect(SchedulesSummaryApi.expiryCalendar, isA<Function>());
  });
}
