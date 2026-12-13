import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/screens/comms/comms_screen.dart';
import 'package:rad_mysvcs/screens/whatsapp/schedules_v2.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'schedules_v2/sched_server.dart';
import 'visual_perm/visual_perm_harness.dart';

/// «الرسائل المجدولة» بـ«كل الشركات» (١٣ ديسمبر — المالك: «سوي الرسائل المجدولة لكل الشركات»؛ الخادم 1213mxw):
///   • ملخّص كلّ شركةٍ وعدّاه وصفّا جدولتيها ومعاينة دينها وقوالبها — بمفتاحها ومعرّف مديرها في المسار، ولا شيء للمفتوحة.
///   • الرمز يعدّ ما يعمل في الشركات كلّها؛ الورقة قسمٌ لكلّ شركةٍ باسمها؛ سطر شركةٍ ⇒ ورقة إدارتها بشركتها: «أوقف مؤقّتاً» و«إيقاف»
///     بمفتاحها وadminId مديرها في الجسم، وحالها يتحدّث وحدها (الشركة الأخرى كما هي).
///   • «تعديل الوقت والأيّام» (شاشة الضبط القائمة) للشركة المفتوحة وحدها — غيرها مقفلٌ بسببه.
///   • شاشة «كلّ الجدولات»: شركةٌ شركة بكروتها.
const _dev = VisualDevice('390', Size(390, 1400), 1);
final _now = DateTime(2026, 12, 13, 0, 20);
const _kA = 'c0000000000aa'; // المفتوحة (معرّف الجلسة supernet:12)
const _kB = 'c0000000000bb';

/// ما لا يعرفه خادم الجدولات الوهميّ ⇒ 404 (لا شبكة).
class _Nope implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async =>
      ResponseBody.fromString(jsonEncode({'success': false, 'message': 'Not found'}), 404, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });
  @override
  void close({bool force = false}) {}
}

/// الطلب الموجَّه (x-company-key) ⇒ خادم جدولات تلك الشركة (حالٌ لكلٍّ وحدها) ويصدي المفتاح؛ وما بلا مفتاح ⇒ المفتوحة.
class _Merged implements HttpClientAdapter {
  _Merged(this.open);
  final SchedServer open;
  final byKey = <String, SchedServer>{};
  final seen = <RequestOptions>[];

  SchedServer of(String key) => byKey.putIfAbsent(key, () => SchedServer(_Nope(), now: _now));

  List<RequestOptions> paths(String prefix, [String? key]) => [
        for (final o in seen)
          if (o.path.startsWith(prefix) && (key == null || o.headers['x-company-key'] == key)) o,
      ];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    final key = o.headers['x-company-key'] as String?;
    if (key == null) return open.fetch(o, s, c);
    seen.add(o);
    final rb = await of(key).fetch(o, s, c);
    return ResponseBody(rb.stream, rb.statusCode, headers: {
      ...rb.headers,
      'x-company-key': [key],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(visualSetUpAll);

  late _Merged srv;
  final origToken = AccountApi.tokenSource;

  Future<void> up(WidgetTester t, {Widget? home, bool preload = true}) async {
    final vs = await visualSetUp(s1bSasOwner);
    srv = _Merged(SchedServer(vs, now: _now));
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct-1';
    SchedHintState.reset();
    SchedHintState.clock = () => _now;
    MergedMode.reset();
    CompanyRoute.debugReset();
    MergedMode.fetchRaw = () async => {
          'routing': true,
          'writes': true,
          'companies': [
            {'key': _kA, 'code': 'supernet', 'username': 'admin@a', 'name': 'شركة ألف', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'nA'},
            {'key': _kB, 'code': 'jt', 'username': 'admin@b', 'name': 'شركة باء', 'status': 'ok', 'admin_id': 'jt:7', 'ns': 'nB'},
          ],
        };
    await t.runAsync(() => MergedMode.load(fresh: true));
    MergedMode.active.value = true;
    await pumpVisual(t, _dev, home: (_) => home ?? const Scaffold(body: Center(child: ScheduledChip())));
    if (preload) await t.runAsync(() => SchedHintState.refreshMerged(SchedHintState.mergedKeys(), fresh: true));
    await settle(t, seconds: 1);
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 2));
    await visualTearDown();
    AccountApi.tokenSource = origToken;
    SchedHintState.reset();
    MergedMode.reset();
    CompanyRoute.debugReset();
    PermissionsService.debugReset();
  }

  Finder k(String key) => find.byKey(ValueKey(key));
  SchedSummary itemOf(String key, SchedKind kind) => SchedHintState.of(key).data.value!.firstWhere((s) => s.kind == kind);

  testWidgets('كلّ شركةٍ بقراءاتها هي: المفتاح ومعرّف مديرها في المسار، والأعداد لها — ولا شيء للمفتوحة بلا مفتاح', (t) async {
    await up(t);
    for (final (key, admin) in [(_kA, 'supernet:12'), (_kB, 'jt:7')]) {
      final enc = Uri.encodeComponent(admin);
      for (final p in ['/api/whatsapp/schedules-summary/', '/api/whatsapp/schedules/', '/api/whatsapp/schedule-debt-preview/', '/api/whatsapp/templates/']) {
        final got = srv.paths(p, key);
        expect(got, isNotEmpty, reason: '$key $p');
        for (final o in got) {
          expect(o.path, anyOf(startsWith('$p$admin'), startsWith('$p$enc')), reason: '$key $p ⇒ مدير شركته');
          expect(o.headers['x-account-token'], 'acct-1');
          expect(o.headers.keys.map((h) => h.toLowerCase()), isNot(contains('authorization')), reason: 'لا توكن شركةٍ على طلبٍ موجَّه');
        }
      }
      expect(srv.paths('/api/whatsapp/schedules-summary/', key).where((o) => o.path.endsWith('/expiry-calendar')), isNotEmpty, reason: '$key: عدّ القادم');
      expect(itemOf(key, SchedKind.debt).upcoming.first.count, 53, reason: '$key: عدد تذكير الدين من شركته');
    }
    expect(srv.open.log, isEmpty, reason: 'لا قراءة للمفتوحة بلا مفتاح');
    // الرمز: ما يعمل في الشركتين معاً
    expect(find.descendant(of: k('sched-chip'), matching: find.text('4')), findsOneWidget);
    await down(t);
  });

  testWidgets('الورقة قسمٌ لكلّ شركة ⇒ سطر «باء» ⇒ إدارتها بشركتها: «أوقف مؤقّتاً» و«إيقاف» بمفتاحها ومديرها، و«ألف» كما هي', (t) async {
    await up(t);
    await t.tap(k('sched-chip'));
    await settle(t, seconds: 1);
    expect(k('sched-co-$_kA'), findsOneWidget);
    expect(k('sched-co-$_kB'), findsOneWidget);
    await t.tap(k('sched-hint-$_kB-expiry'));
    await settle(t, seconds: 1);
    expect(k('sched-manage'), findsOneWidget);
    expect(find.textContaining('«شركة باء»'), findsOneWidget, reason: 'الورقة تسمّي شركتها');
    // «تعديل الوقت والأيّام» لغير المفتوحة مقفلٌ بسببه
    await t.ensureVisible(k('sched-edit'));
    expect(find.textContaining('من صفحة الشركة نفسها'), findsOneWidget);
    await t.ensureVisible(k('sched-pause'));
    await t.tap(k('sched-pause'));
    await settle(t, seconds: 1);
    await t.tap(k('sched-pause-1'));
    await t.tap(k('sched-pause-go'));
    await settle(t, seconds: 1);
    final ctl = srv.paths('/api/whatsapp/schedule-control');
    expect(ctl.map((o) => o.headers['x-company-key']), [_kB]);
    expect(srv.of(_kB).controls.single, {'adminId': 'jt:7', 'scheduleType': 'expiry_warning', 'action': 'pause', 'days': 3});
    expect(itemOf(_kB, SchedKind.expiry).state, SchedState.paused);
    expect(itemOf(_kA, SchedKind.expiry).state, SchedState.on, reason: 'الشركة الأخرى كما هي');
    expect(srv.open.controls, isEmpty, reason: 'لا شيء للمفتوحة بلا مفتاح');

    await t.ensureVisible(k('sched-stop'));
    await t.tap(k('sched-stop'));
    await settle(t, seconds: 1);
    await t.tap(k('sched-confirm'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(t, seconds: 2);
    expect(srv.paths('/api/whatsapp/schedule-toggle').map((o) => o.headers['x-company-key']), [_kB]);
    expect(srv.of(_kB).toggles.single, {'adminId': 'jt:7', 'scheduleType': 'expiry_warning', 'isEnabled': false});
    expect(srv.open.toggles, isEmpty);
    await down(t);
  });

  testWidgets('«تعديل الوقت والأيّام» للشركة المفتوحة يبقى مفتوحاً بـ«كل الشركات»', (t) async {
    await up(t);
    await t.tap(k('sched-chip'));
    await settle(t, seconds: 1);
    await t.tap(k('sched-hint-$_kA-debt'));
    await settle(t, seconds: 1);
    await t.ensureVisible(k('sched-edit'));
    expect(find.textContaining('من صفحة الشركة نفسها'), findsNothing);
    await down(t);
  });

  testWidgets('شاشة «كلّ الجدولات» بـ«كل الشركات»: شركةٌ شركة بكروتها، والكرت يفتح إدارتها بشركتها', (t) async {
    await up(t, home: const SchedulesV2Screen(merged: true));
    await settle(t, seconds: 1);
    expect(k('sched-screen-co-$_kA'), findsOneWidget);
    expect(k('sched-screen-co-$_kB'), findsOneWidget);
    expect(k('sched-card-$_kB-debt'), findsOneWidget);
    expect(k('sched-settings'), findsNothing, reason: 'الضبط الكامل من صفحة الشركة');
    await t.ensureVisible(k('sched-card-$_kB-debt'));
    await t.tap(k('sched-card-$_kB-debt'));
    await settle(t, seconds: 1);
    expect(find.textContaining('«شركة باء»'), findsOneWidget);
    await down(t);
  });

  testWidgets('الشاشة تُفتح قبل الرئيسيّة (من «التواصل»): شركاتها من «كل الشركات» نفسها، كلٌّ بقراءاته', (t) async {
    await up(t, home: const SchedulesV2Screen(merged: true), preload: false);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(t, seconds: 2);
    expect(SchedHintState.merged.value, [_kA, _kB]);
    expect(k('sched-screen-co-$_kA'), findsOneWidget);
    expect(k('sched-screen-co-$_kB'), findsOneWidget);
    expect(srv.paths('/api/whatsapp/schedules-summary/', _kB), isNotEmpty);
    expect(srv.open.log, isEmpty, reason: 'لا قراءة للمفتوحة بلا مفتاح');
    await down(t);
  });

  testWidgets('«التواصل» ⇒ «الرسائل المجدولة»: بـ«كل الشركات» شاشة الشركات كلّها، وخارجه المفتوحة كما كانت', (t) async {
    await up(t, preload: false);
    SchedulesV2Screen pageOf() {
      final e = buildCommsEntries().firstWhere((x) => x.module.id == 'wa_schedules');
      return e.module.page() as SchedulesV2Screen;
    }

    expect(pageOf().merged, isTrue);
    MergedMode.active.value = false;
    expect(pageOf().merged, isFalse);
    await down(t);
  });
}
