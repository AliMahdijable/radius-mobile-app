import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/conn_refresh_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/widgets/permission_locked.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/conn_refresh/conn_refresh_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «تحديث الاتصال المجدول» (المالك ١٢ ديسمبر: «مقترح اضافة جدول اطفاء مشترك جهاز النانو مالته…» ثمّ «… نسوي شي من يمنا افضل» —
/// الخادم server/connRefresh.js):
///   • النصوص: الوقت صباحاً/مساءً، التكرار، زمن الرجوع بتمييزه، ونصّ كلّ نتيجة.
///   • صفحة المشترك: زرّ «تحديث الاتصال المجدول» بوقته حين الميزة مفتوحة ⇒ الورقة ⇒ الحفظ بجسمه؛ «جرّب الآن» بتأكيدٍ ثمّ نتيجته من
///     الخادم وسطرها بآخر التنفيذات؛ «إيقاف الجدول»؛ الموظّف بلا صلاحيّة «فصل» يراه مقفلاً بمكانه؛ مطفأةٌ ⇒ لا زرّ.
///   • ٣٢٠ بخطّ ١٫٢: لا نصّ يتجاوز سطوره.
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

Map<String, dynamic> _rule({String time = '05:00', int every = 1, bool enabled = true, String? lastOutcome, int? lastBackS}) => {
      'idx': '4411',
      'name': 'علي كريم',
      'username': 'ali.k@sn',
      'time': time,
      'every_days': every,
      'enabled': enabled,
      'next_at': '2026-12-13T02:00:00.000Z',
      'postponed': 0,
      'running': false,
      'last_at': lastOutcome == null ? null : '2026-12-12T02:00:20.000Z',
      'last_outcome': lastOutcome,
      'last_back_s': lastBackS,
    };

Map<String, dynamic> _run(String id, String outcome, {int? backS, String kind = 'manual'}) => {
      'id': id,
      'idx': '4411',
      'kind': kind,
      'started_at': '2026-12-12T14:00:00.000Z',
      'ended_at': outcome == 'running' ? null : '2026-12-12T14:00:25.000Z',
      'outcome': outcome,
      'back_s': backS,
      'detail': null,
      'by': null,
    };

void main() {
  group('النصوص', () {
    test('الوقت والتكرار وزمن الرجوع بتمييزه', () {
      expect(crTimeLabel('05:00'), '5:00 صباحاً');
      expect(crTimeLabel('00:15'), '12:15 صباحاً');
      expect(crTimeLabel('12:00'), '12:00 مساءً');
      expect(crTimeLabel('17:30'), '5:30 مساءً');
      expect(crEveryLabel(1), 'يومياً');
      expect(crEveryLabel(2), 'كلّ يومين');
      expect(crEveryLabel(3), 'كلّ 3 أيام');
      expect(crEveryLabel(7), 'أسبوعيّاً');
      expect(crBackText(2), 'ثانيتين');
      expect(crBackText(5), '5 ثوانٍ');
      expect(crBackText(20), '20 ثانية');
      expect(crBackText(150), '3 دقائق');
      expect(crBackText(0), 'ثانية');
    });

    test('نصّ كلّ نتيجة، ولونها', () {
      expect(crOutcomeText('done', backS: 20), 'تمّ — رجع متّصلاً خلال 20 ثانية');
      expect(crOutcomeText('done'), 'تمّ — رجع متّصلاً');
      expect(crOutcomeText('failed', detail: 'تعذّر الفصل من SAS4'), 'الشركة لم تفصل الجلسة: تعذّر الفصل من SAS4');
      expect(crOutcomeText('failed'), 'الشركة لم تفصل الجلسة');
      expect(crOutcomeText('not_back'), 'فُصلت جلسته ولم يرجع متّصلاً خلال ستّ دقائق — افحص جهازه');
      expect(crOutcomeText('something_new'), 'لم يتمّ');
      expect(crOutcomeGood('done'), isTrue);
      expect(crOutcomeNeutral('postponed'), isTrue);
      expect(crOutcomeNeutral('not_back'), isFalse);
    });

    test('الحال من الخادم: قاعدة هذا المشترك وحده، وآخر التنفيذات', () {
      final s = CrState.fromJson({
        'success': true,
        'enabled': true,
        'supported': true,
        'rules': [
          {..._rule(), 'idx': '9'},
          _rule(time: '06:30', every: 3, lastOutcome: 'done', lastBackS: 14),
        ],
        'runs': [_run('5', 'done', backS: 14, kind: 'scheduled')],
        'running': false,
      }, '4411');
      expect(s.usable, isTrue);
      expect(s.rule!.time, '06:30');
      expect(s.rule!.everyDays, 3);
      expect(s.rule!.lastBackS, 14);
      expect(s.runs.single.text, 'تمّ — رجع متّصلاً خلال 14 ثانية');
      expect(s.runs.single.done, isTrue);
      expect(CrState.fromJson({'enabled': true, 'supported': false}, '4411').usable, isFalse);
    });
  });

  late SimServer server;
  setUpAll(simSetUpAll);
  setUp(() async {
    server = await simSetUp();
    SubscribersApi.clearAllCaches();
  });
  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  const v = SimVariant(320, dark: false);
  Finder tile() => find.byKey(const ValueKey('sub-conn-refresh'));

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
    expect(find.byKey(const ValueKey('cr-sheet')), findsOneWidget);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  }

  void serve({required bool on, Map<String, dynamic>? rule, List<Map<String, dynamic>> runs = const [], bool supported = true}) {
    server.reply('GET', '/api/v2/conn-refresh', 200, {
      'success': true,
      'enabled': on,
      'supported': supported,
      'defaults': {'time': '05:00', 'every_days': 1},
      'every_max': 30,
      'rules': [if (rule != null) rule],
      'runs': runs,
      'running': false,
    });
    server.reply('GET', '/api/v2/conn-refresh/status', 200, {'success': true, 'enabled': on && supported});
    server.on('PUT', '/api/v2/conn-refresh/4411', (o) {
      final b = Map<String, dynamic>.from(o.data as Map);
      return SimReply(200, {'success': true, 'rule': _rule(time: '${b['time']}', every: (b['every_days'] as num).round())});
    });
    server.reply('DELETE', '/api/v2/conn-refresh/4411', 200, {'success': true, 'deleted': true});
  }

  testWidgets('المدير: الزرّ بوقته ⇒ الورقة بحالها وآخر نتيجة ⇒ «كلّ يومين» ⇒ PUT بجسمه وتُغلق', (t) async {
    serve(on: true, rule: _rule(lastOutcome: 'done', lastBackS: 20));
    await openDetail(t);
    expect(server.calls('GET', '/api/v2/conn-refresh').single.queryParameters, {'idx': '4411'});
    expect(server.calls('GET', '/api/v2/conn-refresh/status'), isEmpty, reason: 'المدير يقرأ حاله مباشرةً');
    await openMoreTo(t, tile());
    expect(find.descendant(of: tile(), matching: find.text('تحديث الاتصال المجدول')), findsOneWidget);
    expect(find.descendant(of: tile(), matching: find.text('5:00 صباحاً')), findsOneWidget);
    await t.tap(tile());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('cr-current')), findsOneWidget);
    expect(find.textContaining('تمّ — رجع متّصلاً خلال 20 ثانية'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('cr-every-2')));
    await t.pump();
    await t.tap(find.descendant(of: find.byKey(const ValueKey('cr-save')), matching: find.text('حفظ التعديل')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.bodies('PUT', '/api/v2/conn-refresh/4411'), [
      {'time': '05:00', 'every_days': 2, 'enabled': true},
    ]);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('cr-sheet')), findsNothing);
    await close(t);
  });

  testWidgets('بلا قاعدة: «تشغيل الجدول» بالافتراضيّ (5:00 يومياً) بلا «إيقاف»', (t) async {
    serve(on: true);
    await openDetail(t);
    await openSheet(t);
    expect(find.byKey(const ValueKey('cr-current')), findsNothing);
    expect(find.byKey(const ValueKey('cr-stop')), findsNothing);
    expect(find.text('5:00 صباحاً'), findsOneWidget);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('cr-save')), matching: find.text('تشغيل الجدول')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.bodies('PUT', '/api/v2/conn-refresh/4411'), [
      {'time': '05:00', 'every_days': 1, 'enabled': true},
    ]);
    await close(t);
  });

  testWidgets('«جرّب الآن»: تأكيدٌ ثمّ النتيجة من الخادم حين تنتهي، وسطرها بآخر التنفيذات', (t) async {
    serve(on: true);
    var asked = 0;
    server.reply('POST', '/api/v2/conn-refresh/4411/run', 200, {'success': true, 'run_id': '77'});
    server.on('GET', '/api/v2/conn-refresh/runs/77', (o) {
      asked += 1;
      return SimReply(200, {'success': true, 'run': asked < 3 ? _run('77', 'running') : _run('77', 'done', backS: 20)});
    });
    await openDetail(t);
    await openSheet(t);
    await t.tap(find.byKey(const ValueKey('cr-try')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(server.calls('POST', '/api/v2/conn-refresh/4411/run'), isEmpty, reason: 'لا شيء قبل التأكيد');
    await t.tap(find.byKey(const ValueKey('cr-try-confirm')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(server.calls('POST', '/api/v2/conn-refresh/4411/run'), hasLength(1));
    expect(find.text('جارٍ — فُصلت جلسته وننتظر رجوعه…'), findsOneWidget);
    for (var i = 0; i < 4 && asked < 3; i++) {
      await t.pump(const Duration(seconds: 3));
      await t.pump(const Duration(milliseconds: 200));
    }
    await t.pump(const Duration(milliseconds: 300));
    expect(asked, 3);
    expect(find.descendant(of: find.byKey(const ValueKey('cr-trial')), matching: find.text('تمّ — رجع متّصلاً خلال 20 ثانية')), findsOneWidget);
    expect(find.byKey(const ValueKey('cr-run-77')), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    expect(asked, 3, reason: 'لا سؤال بعد النهاية');
    await close(t);
  });

  testWidgets('«إيقاف الجدول» ⇒ DELETE وتُغلق', (t) async {
    serve(on: true, rule: _rule());
    await openDetail(t);
    await openSheet(t);
    await t.tap(find.byKey(const ValueKey('cr-stop')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.calls('DELETE', '/api/v2/conn-refresh/4411'), hasLength(1));
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('cr-sheet')), findsNothing);
    await close(t);
  });

  testWidgets('الخادم رفض ⇒ رسالته بالورقة ولا تُغلق', (t) async {
    serve(on: true);
    server.reply('PUT', '/api/v2/conn-refresh/4411', 409, {'success': false, 'code': 'CONN_REFRESH_FROZEN', 'message': 'تحديث الاتصال المجدول موقوفٌ مؤقّتاً — لم يُحفظ شيء'});
    await openDetail(t);
    await openSheet(t);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('cr-save')), matching: find.text('تشغيل الجدول')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('cr-sheet')), findsOneWidget);
    expect(find.text('تحديث الاتصال المجدول موقوفٌ مؤقّتاً — لم يُحفظ شيء'), findsOneWidget);
    await close(t);
  });

  testWidgets('الموظّف بلا صلاحيّة «فصل»: الزرّ مقفلٌ بمكانه (الميزة مفتوحة) بلا قراءة القاعدة؛ والمطفأة ⇒ لا زرّ', (t) async {
    PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true});
    serve(on: true, rule: _rule());
    await openDetail(t);
    expect(server.calls('GET', '/api/v2/conn-refresh'), isEmpty);
    expect(server.calls('GET', '/api/v2/conn-refresh/status'), hasLength(1));
    await openMoreTo(t, tile());
    expect(find.descendant(of: tile(), matching: find.byType(PermLockIcon)), findsOneWidget);
    await t.tap(tile(), warnIfMissed: false);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('cr-sheet')), findsNothing);
    await close(t);

    PermissionsService.debugReset();
    serve(on: false);
    await openDetail(t);
    await t.tap(find.text('المزيد'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(tile(), findsNothing);
    await close(t);
  });

  testWidgets('٣٢٠ بخطّ ١٫٢: الورقة بقاعدةٍ ونتيجةٍ طويلة ولا نصّ يتجاوز سطوره', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final st = CrState.fromJson({
      'enabled': true,
      'supported': true,
      'rules': [_rule(time: '17:30', every: 3, lastOutcome: 'not_dropped')],
      'runs': [
        _run('1', 'not_back', kind: 'scheduled'),
        {..._run('2', 'failed'), 'detail': 'تعذّر الفصل من SAS4 لأنّ الشركة لم تردّ بعد ثلاث محاولات متتالية'},
      ],
    }, '4411');
    await pumpSim(t, v, home: (_) => Scaffold(body: ConnRefreshSheet(idx: '4411', title: 'علي كريم عبد الأمير الموسوي', state: st)), settle: false);
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
    for (final e in find.byType(RichText).evaluate()) {
      final rp = e.renderObject;
      if (rp is RenderParagraph && rp.maxLines != null) {
        expect(rp.didExceedMaxLines, isFalse, reason: rp.text.toPlainText());
      }
    }
    await close(t);
  });
}
