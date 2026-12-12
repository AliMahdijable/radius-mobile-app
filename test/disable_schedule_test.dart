import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/disable_schedule_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/widgets/permission_locked.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/disable_schedule/disable_schedule_sheet.dart';
import 'package:rad_mysvcs/screens/disable_schedule/disable_schedules_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «التعطيل المجدول» (المالك ١٢ ديسمبر: «… يوقفون النت الخط بفتره الى فتره معينه وبشكل دوري او محدد بيوم» ثمّ «عممه كبل واختبره
/// وابدي بدقة» — الخادم server/disableSchedule.js):
///   • العقد: test/fixtures/disable_schedule_contract.json من الوحدة الحقيقيّة (~/release_work/dsched_1212/gen_contract.js) — نطق الساعة
///     لكلّ دقيقة، ونصّ الجدول ورسالة المشترك لمصفوفة جداول، وصفوف خدمةٍ حقيقيّة بساعةٍ ثابتة ⇒ نسخة التطبيق حرفاً بحرف.
///   • المسودّة: أسباب الرفض كالخادم، والأيّام السبعة = يوميّاً، والجسم بشكل parseInput.
///   • صفحة المشترك: الزرّ بحاله في «الاتصال» ⇒ الورقة ⇒ الحفظ بجسمه، «شغّله الآن»، «إيقاف الجدول» بتأكيد، رفض الخادم بنصّه،
///     الموظّف بلا «تعطيل الحساب» مقفلٌ بمكانه، والمطفأة/غير المدعومة ⇒ لا زرّ.
///   • الشاشة: الفعّالة (المعطّلون الآن أوّلاً) والسابقة و«معطّلون الآن».
///   • ٣٢٠ بخطّ ١٫٢: لا نصّ يتجاوز سطوره.
final Map<String, dynamic> _k = jsonDecode(File('test/fixtures/disable_schedule_contract.json').readAsStringSync()) as Map<String, dynamic>;

int _b(int y, int mo, int d, [int h = 0, int mi = 0]) => DateTime.utc(y, mo, d, h - 3, mi).millisecondsSinceEpoch;

Map<String, dynamic> _item(String srcIdx, {String idx = '4411', String username = 'ali.k@sn', String? name = 'علي كريم'}) {
  final src = (_k['items'] as List).cast<Map>().firstWhere((x) => x['idx'] == srcIdx);
  return {...Map<String, dynamic>.from(src), 'idx': idx, 'username': username, 'name': name};
}

DsSched _sched(Map m) => DsSched(
      kind: DsKindX.of(m['kind']),
      days: [for (final d in (m['days'] as List? ?? const [])) (d as num).toInt()],
      start: (m['start'] as num?)?.toInt(),
      end: (m['end'] as num?)?.toInt(),
      from: (m['from'] as num?)?.toInt(),
      to: (m['to'] as num?)?.toInt(),
      until: m['until'] as String?,
    );

Map<String, Object?> _row() => {
      'idx': '4411',
      'username': 'ali.k@sn',
      'firstname': 'علي',
      'lastname': 'كريم',
      'phone': '07801112233',
      'profile_name': 'Economy',
      'profile_id': 7,
      'expiration': '2026-12-25 14:30:00',
      'remaining_days': 12,
      'online_status': 1,
      'enabled': 1,
      'notes': '0',
    };

void main() {
  group('العقد مع الخادم', () {
    test('نطق الساعة لكلّ دقائق اليوم = clockAr الخادم', () {
      final clock = (_k['clock'] as List).cast<String>();
      expect(clock, hasLength(1440));
      for (var m = 0; m < 1440; m++) {
        expect(dsClockAr(m), clock[m], reason: 'الدقيقة $m');
      }
    });

    test('نصّ الجدول ورسالة المشترك = summaryText/noticeText الخادم لكلّ جداول المصفوفة', () {
      final texts = (_k['texts'] as List).cast<Map>();
      expect(texts.length, greaterThan(100));
      for (final x in texts) {
        final s = _sched(x['sched'] as Map);
        expect(dsSummaryText(s), x['summary'], reason: jsonEncode(x['sched']));
        expect(dsNoticeText(s), x['notice'], reason: jsonEncode(x['sched']));
      }
    });

    test('صفوف الخدمة الحقيقيّة: الحقول والحال، وسطر الزرّ، و«شغّله الآن» للمعطّل منّا وحده', () {
      final items = [for (final j in (_k['items'] as List).cast<Map>()) DsItem.fromJson(Map<String, dynamic>.from(j))];
      DsItem at(String i) => items.firstWhere((x) => x.idx == i);
      final cut = at('104');
      expect(cut.state, 'disabled');
      expect(cut.disabledNow, isTrue);
      expect(cut.canResume, isTrue);
      expect(cut.windowToMs, _b(2026, 12, 14, 23));
      expect(cut.stateText, 'معطّلٌ الآن — يعود اليوم 11:00 مساءً');
      expect(cut.display, 'سارة حسن');
      expect(dsMeta(cut), 'معطّل حتى 11:00م');
      expect(dsTone(cut.state), DsTone.cut);
      final daily = at('101');
      expect(daily.state, 'waiting');
      expect(daily.canResume, isFalse);
      expect(daily.nextFromMs, _b(2026, 12, 15));
      expect(dsMeta(daily), '15/12 12:00ص');
      final weekly = at('102');
      expect(weekly.kind, DsKind.weekly);
      expect(weekly.days, [4, 5]);
      expect([weekly.start, weekly.end, weekly.until], ['22:00', '06:00', '2026-12-31']);
      final once = at('103');
      expect(once.kind, DsKind.once);
      expect([once.fromMs, once.toMs], [_b(2026, 12, 15, 10), _b(2026, 12, 15, 12)]);
      final stopped = at('105');
      expect(stopped.isLive, isFalse);
      expect(stopped.stateText, 'موقوف');
      expect(dsMeta(stopped), isNull);
      // ترتيب الخادم: الفعّالة (المعطّل الآن أوّلاً) ثمّ الموقوفة
      expect(items.first.idx, '104');
      expect(items.last.idx, '105');
    });

    test('المسودّة من صفٍّ حقيقيّ تعيد نصّ الخادم نفسه (يوميّ، أيّام بـ«حتى»، مرّة)', () {
      final now = (_k['now_ms'] as num).toInt();
      for (final i in ['101', '102', '103', '104']) {
        final it = DsItem.fromJson(Map<String, dynamic>.from((_k['items'] as List).cast<Map>().firstWhere((x) => x['idx'] == i)));
        final c = DsDraft.of(it, now).check(now);
        expect(c.why, isNull, reason: i);
        expect(dsSummaryText(c.sched!), it.summary, reason: i);
      }
    });
  });

  group('المسودّة والتحقّق', () {
    final now = _b(2026, 12, 14, 20);
    DsDraft d0() => DsDraft.of(null, now);

    test('الافتراضيّ: يوميّاً ١٢ ليلاً ⇒ ٦ صباحاً، والمرّة من الساعة القادمة لساعتين', () {
      final d = d0();
      expect([d.kind, d.start, d.end, d.untilOn, d.notify], [DsKind.daily, 0, 360, false, false]);
      expect(d.fromMs, _b(2026, 12, 14, 21));
      expect(d.toMs, _b(2026, 12, 14, 23));
      expect(dsSummaryText(d.check(now).sched!), 'يوميّاً من 12:00 منتصف الليل حتى 6:00 صباحاً');
    });

    test('أسباب الرفض بنصّ الخادم', () {
      expect((d0()..start = 360..end = 360).check(now).why, 'ساعة البداية والنهاية متساويتان');
      expect((d0()..start = 360..end = 370).check(now).why, 'أقلّ مدّةٍ 15 دقيقة');
      expect((d0()..kind = DsKind.weekly).check(now).why, 'اختر يوماً واحداً على الأقلّ');
      expect((d0()..untilOn = true..until = '2026-12-13').check(now).why, 'تاريخ النهاية مضى');
      expect((d0()..untilOn = true..until = null).check(now).why, 'اختر تاريخ النهاية');
      expect((d0()..untilOn = true..until = '2026-12-14').check(now).why, isNull, reason: 'اليوم مقبول');
      final o = d0()..kind = DsKind.once;
      expect((o..toDay = o.fromDay..toMin = o.fromMin).check(now).why, 'النهاية يجب أن تكون بعد البداية');
      expect((d0()..kind = DsKind.once..toDay = DateTime(2027, 1, 20)).check(now).why, 'أطول مدّةٍ للمرّة الواحدة 31 يوماً');
      expect((d0()..kind = DsKind.once..fromDay = DateTime(2026, 12, 13)..toDay = DateTime(2026, 12, 14)..toMin = 60).check(now).why,
          'نهاية الإيقاف مضت — اختر وقتاً قادماً');
      final short = d0()..kind = DsKind.once;
      short.toDay = short.fromDay;
      short.toMin = short.fromMin + 10;
      expect(short.check(now).why, 'أقلّ مدّةٍ 15 دقيقة');
    });

    test('الأيّام السبعة = يوميّاً، والمكرّر يُطرح، وترتيب الأزرار السبت أوّلاً', () {
      final c = (d0()..kind = DsKind.weekly..days = [6, 0, 1, 2, 3, 4, 5, 5]).check(now);
      expect(c.sched!.kind, DsKind.daily);
      expect(c.sched!.days, isEmpty);
      expect((d0()..kind = DsKind.weekly..days = [5, 4, 4]).check(now).sched!.days, [4, 5]);
      expect(kDsWeekOrder.first, 6);
      expect(dsDayShort(6), 'سبت');
    });

    test('الجسم بشكل parseInput: يوميّ/أيّام بالساعات و«حتى»، والمرّة بالملّي', () {
      final w = (d0()..kind = DsKind.weekly..days = [5, 4]..start = 1320..end = 360..untilOn = true..until = '2026-12-31').check(now).sched!;
      expect(dsBodyOf(w, username: 'ali.k@sn', name: 'علي كريم', phone: '0780', notify: true).toJson(), {
        'username': 'ali.k@sn',
        'name': 'علي كريم',
        'phone': '0780',
        'notify': true,
        'kind': 'weekly',
        'start': '22:00',
        'end': '06:00',
        'days': [4, 5],
        'until': '2026-12-31',
      });
      final o = (d0()..kind = DsKind.once).check(now).sched!;
      expect(dsBodyOf(o, username: 'u').toJson(), {
        'username': 'u',
        'name': null,
        'phone': null,
        'notify': false,
        'kind': 'once',
        'from': _b(2026, 12, 14, 21),
        'to': _b(2026, 12, 14, 23),
      });
    });

    test('نصّ «شغّله الآن» و«إيقاف الجدول» لكلّ نتيجة', () {
      expect(dsResumeText('enabled'), (text: 'شُغّل الآن — ويعود الجدول من الفترة القادمة', ok: true));
      expect(dsResumeText('held').ok, isFalse);
      expect(dsResumeText('enable_failed').text, 'تعذّر تشغيله الآن — نعيد المحاولة تلقائيّاً');
      expect(dsResumeText('enable_refused'), (text: 'الشركة لا تقبل تشغيله الآن — نعيد المحاولة كلّ ربع ساعة، ويُشغَّل وحده حين تقبل', ok: false));
      expect(dsStopText('enable_refused'), (text: 'أُوقف الجدول — الشركة لا تقبل تشغيله الآن، ونعيد المحاولة كلّ ربع ساعة', ok: false));
      expect(dsStopText('enabled'), (text: 'أُوقف الجدول وشُغّل المشترك', ok: true));
      expect(dsStopText('stopped').text, 'أُوقف الجدول');
      expect(dsStopText('enable_failed').ok, isFalse);
    });
  });

  late SimServer server;
  setUpAll(simSetUpAll);
  setUp(() async {
    server = await simSetUp();
    SubscribersApi.clearAllCaches();
    DisableScheduleState.reset();
  });
  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  const v = SimVariant(320, dark: false);
  Finder tile() => find.byKey(const ValueKey('sub-disable-schedule'));

  Future<void> openDetail(WidgetTester t) async {
    final sub = Subscriber.fromJson(Map<String, dynamic>.from(_row()));
    await pumpSim(t, v, home: (_) => SubscriberDetailScreen(sub: sub), settle: false);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
  }

  Future<void> openMoreTo(WidgetTester t, Finder target) async {
    await t.tap(find.text('المزيد'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.scrollUntilVisible(target, 200, scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> openSheet(WidgetTester t) async {
    await openMoreTo(t, tile());
    await t.tap(tile());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('ds-sheet')), findsOneWidget);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  }

  Future<void> tapSave(WidgetTester t, String label) async {
    await t.tap(find.descendant(of: find.byKey(const ValueKey('ds-save')), matching: find.text(label)));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
  }

  void serve({bool on = true, bool supported = true, Map<String, dynamic>? item, Map<String, dynamic>? saved, Map<String, dynamic>? notice}) {
    server.reply('GET', '/api/v2/disable-schedules', 200, {
      'success': true,
      'data': {'available': on, 'supported': supported, 'reason': supported ? null : 'فايبر اكس لا تعطي إيقاف المشترك أصلاً', 'items': [if (item != null) item]},
    });
    server.on('PUT', '/api/v2/disable-schedules/4411', (o) => SimReply(200, {
          'success': true,
          'data': {'item': saved ?? _item('101'), 'notice': notice},
        }));
  }

  testWidgets('بلا جدول: الزرّ بلا سطر ⇒ يوميّاً ١٢–٦ بالمعاينة ⇒ «أيّام محدّدة» بلا يومٍ مقفل ⇒ الخميس والجمعة ⇒ PUT بجسمه', (t) async {
    serve();
    await openDetail(t);
    expect(server.calls('GET', '/api/v2/disable-schedules').single.queryParameters, {'idx': '4411'});
    await openMoreTo(t, tile());
    expect(find.descendant(of: tile(), matching: find.text('التعطيل المجدول')), findsOneWidget);
    await t.tap(tile());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('ds-current')), findsNothing);
    expect(find.byKey(const ValueKey('ds-stop')), findsNothing);
    expect(find.text('يُعطَّل يوميّاً من 12:00 منتصف الليل حتى 6:00 صباحاً'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('ds-kind-weekly')));
    await t.pump();
    expect(find.text('اختر يوماً واحداً على الأقلّ'), findsOneWidget);
    await tapSave(t, 'حفظ الجدول');
    expect(server.calls('PUT', '/api/v2/disable-schedules/4411'), isEmpty, reason: 'الحفظ مقفلٌ بلا أيّام');
    await t.tap(find.byKey(const ValueKey('ds-day-5')));
    await t.tap(find.byKey(const ValueKey('ds-day-4')));
    await t.pump();
    expect(find.text('يُعطَّل أيّام الخميس والجمعة من 12:00 منتصف الليل حتى 6:00 صباحاً'), findsOneWidget);
    await tapSave(t, 'حفظ الجدول');
    expect(server.bodies('PUT', '/api/v2/disable-schedules/4411'), [
      {
        'username': 'ali.k@sn',
        'name': 'علي كريم',
        'phone': '07801112233',
        'notify': false,
        'kind': 'weekly',
        'start': '00:00',
        'end': '06:00',
        'days': [4, 5],
        'until': null,
      },
    ]);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('ds-sheet')), findsNothing);
    await close(t);
  });

  testWidgets('رسالة المشترك: تُعرض بنصّ الخادم قبل الحفظ، والجسم notify، وتعذّرها يُقال', (t) async {
    serve(notice: {'sent': false});
    await openDetail(t);
    await openSheet(t);
    await t.tap(find.byKey(const ValueKey('ds-notify')));
    await t.pump();
    final want = dsNoticeText(const DsSched(kind: DsKind.daily, start: 0, end: 360));
    expect(want, 'بناءً على طلبك، سيتوقّف الإنترنت لديك يوميّاً من الساعة 12:00 منتصف الليل حتى 6:00 صباحاً، ويعود تلقائيّاً بعدها.');
    expect(find.text(want), findsOneWidget);
    await tapSave(t, 'حفظ الجدول');
    expect(server.bodies('PUT', '/api/v2/disable-schedules/4411').single['notify'], true);
    await t.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('لم تُرسَل الرسالة للمشترك'), findsOneWidget);
    await close(t);
  });

  testWidgets('معطّلٌ الآن بالجدول: الزرّ «معطّل حتى …» ⇒ الورقة بحاله ⇒ «شغّله الآن» ⇒ POST والزرّ «مُتخطّى هذه المرّة»', (t) async {
    final skipped = {..._item('104'), 'state': 'skipped', 'state_text': 'شُغّل لهذه الفترة — يعود الجدول من الفترة القادمة', 'disabled_now': false, 'window_to_ms': null};
    serve(item: _item('104'));
    server.reply('POST', '/api/v2/disable-schedules/4411/resume', 200, {'success': true, 'data': {'item': skipped, 'result': 'enabled'}});
    await openDetail(t);
    await openMoreTo(t, tile());
    expect(find.descendant(of: tile(), matching: find.text('معطّل حتى 11:00م')), findsOneWidget);
    await t.tap(tile());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('معطّلٌ الآن — يعود اليوم 11:00 مساءً'), findsOneWidget);
    expect(find.text('حفظ التعديل'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('ds-resume')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.calls('POST', '/api/v2/disable-schedules/4411/resume'), hasLength(1));
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('ds-sheet')), findsNothing);
    expect(find.text('شُغّل الآن — ويعود الجدول من الفترة القادمة'), findsOneWidget);
    await openMoreTo(t, tile());
    expect(find.descendant(of: tile(), matching: find.text('مُتخطّى هذه المرّة')), findsOneWidget);
    await close(t);
  });

  testWidgets('«إيقاف الجدول»: تأكيدٌ يذكر التشغيل ثمّ DELETE وتُغلق', (t) async {
    final stopped = {..._item('104'), 'status': 'stopped', 'state': 'stopped', 'state_text': 'موقوف', 'disabled_now': false};
    serve(item: _item('104'));
    server.reply('DELETE', '/api/v2/disable-schedules/4411', 200, {'success': true, 'data': {'item': stopped, 'result': 'enabled'}});
    await openDetail(t);
    await openSheet(t);
    await t.tap(find.byKey(const ValueKey('ds-stop')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(server.calls('DELETE', '/api/v2/disable-schedules/4411'), isEmpty, reason: 'لا شيء قبل التأكيد');
    expect(find.text('هو معطّلٌ بسببه الآن — فسيُشغَّل.'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('ds-stop-confirm')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.calls('DELETE', '/api/v2/disable-schedules/4411'), hasLength(1));
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('ds-sheet')), findsNothing);
    expect(find.text('أُوقف الجدول وشُغّل المشترك'), findsOneWidget);
    await close(t);
  });

  testWidgets('الخادم رفض ⇒ رسالته بالورقة ولا تُغلق', (t) async {
    serve();
    server.reply('PUT', '/api/v2/disable-schedules/4411', 409, {
      'success': false,
      'code': 'NO_SESSION',
      'message': 'لا جلسة محفوظة لهذه الصفحة للعمل بالخلفيّة — سجّل الدخول من التطبيق مرّةً ثمّ أعد المحاولة',
    });
    await openDetail(t);
    await openSheet(t);
    await tapSave(t, 'حفظ الجدول');
    expect(find.byKey(const ValueKey('ds-sheet')), findsOneWidget);
    expect(find.text('لا جلسة محفوظة لهذه الصفحة للعمل بالخلفيّة — سجّل الدخول من التطبيق مرّةً ثمّ أعد المحاولة'), findsOneWidget);
    await close(t);
  });

  testWidgets('الموظّف بعرض المشتركين بلا «تعطيل الحساب»: الزرّ بحاله مقفلٌ بمكانه؛ والمطفأة وغير المدعومة ⇒ لا زرّ', (t) async {
    PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true});
    serve(item: _item('104'));
    await openDetail(t);
    await openMoreTo(t, tile());
    expect(find.descendant(of: tile(), matching: find.byType(PermLockIcon)), findsOneWidget);
    await t.tap(tile(), warnIfMissed: false);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('ds-sheet')), findsNothing);
    await close(t);

    PermissionsService.debugReset();
    for (final off in [true, false]) {
      serve(on: !off, supported: off);
      await openDetail(t);
      await t.tap(find.text('المزيد'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(tile(), findsNothing, reason: off ? 'مطفأة' : 'غير مدعومة');
      await close(t);
    }
  });

  testWidgets('الشاشة: الفعّالة (المعطّل الآن أوّلاً) والسابقة، و«معطّلون الآن: 1»، والنقر يفتح الورقة', (t) async {
    final items = (_k['items'] as List).cast<Map<String, dynamic>>();
    await pumpSim(t, v,
        home: (_) => DisableSchedulesScreen(
              // مقلوبةً عن ترتيب الخادم: الشاشة نفسها تضع المعطّل الآن أوّلاً
              load: () async => DsResult(ok: true, data: DsList(available: true, supported: true, items: [for (final j in items.reversed) DsItem.fromJson(j)])),
            ),
        settle: false);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('الفعّالة (4)'), findsOneWidget);
    expect(find.text('السابقة (1)'), findsOneWidget);
    expect(find.text('معطّلون الآن: 1'), findsOneWidget);
    final y104 = t.getTopLeft(find.byKey(const ValueKey('ds-row-104'))).dy;
    final y101 = t.getTopLeft(find.byKey(const ValueKey('ds-row-101'))).dy;
    expect(y104, lessThan(y101), reason: 'المعطّل الآن أوّلاً');
    expect(find.text('معطّلٌ الآن — يعود اليوم 11:00 مساءً'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('ds-row-104')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('ds-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('ds-resume')), findsOneWidget);
    expect(find.byKey(const ValueKey('ds-stop')), findsOneWidget);
    await close(t);
    // ينتظر موعده: لا «شغّله الآن» (لا فترة الآن)، و«إيقاف الجدول» باقٍ
    await pumpSim(t, v,
        home: (_) => Scaffold(body: DisableScheduleSheet(idx: '101', title: 'x', username: 'sub101', current: DsItem.fromJson(_item('101', idx: '101')))),
        settle: false);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('ds-resume')), findsNothing);
    expect(find.byKey(const ValueKey('ds-stop')), findsOneWidget);
    await close(t);
  });

  testWidgets('٣٢٠ بخطّ ١٫٢: الورقة بجدولٍ أسبوعيّ ورسالةٍ وحالٍ طويل، والمرّة الواحدة — لا نصّ يتجاوز سطوره', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final now = (_k['now_ms'] as num).toInt();
    final weekly = DsItem.fromJson({..._item('102'), 'name': 'علي كريم عبد الأمير الموسوي', 'state': 'enable_failing', 'state_text': 'تعذّر تشغيله بنهاية الفترة — نعيد المحاولة كلّ دقيقة'});
    for (final it in [weekly, DsItem.fromJson(_item('103'))]) {
      await pumpSim(t, v,
          home: (_) => Scaffold(body: DisableScheduleSheet(idx: '4411', title: it.display, username: 'ali.k@sn', current: it, now: () => now)),
          settle: false);
      await t.pump(const Duration(seconds: 1));
      if (it.kind == DsKind.weekly) {
        expect(find.byKey(const ValueKey('ds-next-day')), findsOneWidget, reason: '22:00 ⇒ 06:00 يعبر منتصف الليل');
        await t.ensureVisible(find.byKey(const ValueKey('ds-notify')));
        await t.pump();
        await t.tap(find.byKey(const ValueKey('ds-notify')));
        await t.pump();
        expect(find.byKey(const ValueKey('ds-notice')), findsOneWidget);
      }
      expect(t.takeException(), isNull);
      for (final e in find.byType(RichText).evaluate()) {
        final rp = e.renderObject;
        if (rp is RenderParagraph && rp.maxLines != null) {
          expect(rp.didExceedMaxLines, isFalse, reason: rp.text.toPlainText());
        }
      }
      await close(t);
    }
  });
}
