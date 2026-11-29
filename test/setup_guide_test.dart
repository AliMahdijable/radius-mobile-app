import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/setup_guide_api.dart';
import 'package:rad_mysvcs/screens/dashboard/dashboard_screen.dart';
import 'package:rad_mysvcs/screens/employees/employees_screen.dart';
import 'package:rad_mysvcs/screens/settings_screen.dart';
import 'package:rad_mysvcs/screens/setup/setup_guide.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «جهّز حسابك» بالتطبيق (٢٩ نوفمبر) على **ردود الخادم الحقيقيّ** (setup_guide/server_contract_setup_guide.json — ولّدها
/// server/setupGuide.js register() نفسه): قراءة الردود، والكارت بالرئيسيّة، والتخطّي، والإخفاء و«تراجع»، والموظّف والمطفأ،
/// وسطر الإعدادات، وزرّ الخطوة يفتح شاشتها ثمّ يقرأ الحال من جديد.
final _c = jsonDecode(File('test/setup_guide/server_contract_setup_guide.json').readAsStringSync()) as Map<String, dynamic>;
Map<String, dynamic> _data(String k) => ((_c[k] as Map)['body'] as Map)['data'] as Map<String, dynamic>;

/// خادم الرئيسيّة الوهميّ + مسار «جهّز حسابك» بردود العقد.
class _GuideServer implements HttpClientAdapter {
  _GuideServer(this.inner, {this.getKey = 'get_mid'});
  final HttpClientAdapter inner;
  String getKey;
  final puts = <Map<String, dynamic>>[];
  final gets = <Map<String, dynamic>>[];
  Map<String, dynamic>? _current;

  static ResponseBody _json(int status, Object body) =>
      ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (o.path == SetupGuideApi.path) {
      if (o.method.toUpperCase() == 'PUT') {
        final body = Map<String, dynamic>.from(o.data as Map);
        puts.add(body);
        final key = body.containsKey('skip')
            ? 'put_skip'
            : body.containsKey('unskip')
                ? 'put_unskip'
                : (body['hidden'] == true ? 'put_hidden' : 'put_shown');
        final r = _c[key] as Map<String, dynamic>;
        _current = r;
        return _json(r['status'] as int, r['body'] as Object);
      }
      gets.add(Map<String, dynamic>.from(o.queryParameters));
      final r = _current ?? _c[getKey] as Map<String, dynamic>;
      return _json(r['status'] as int, r['body'] as Object);
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

void main() {
  setUpAll(visualSetUpAll);
  const d = VisualDevice('480', Size(480, 1400), 1);

  Future<_GuideServer> up({String getKey = 'get_mid', bool employee = false}) async {
    final vs = await visualSetUp(s1bSasOwner);
    SetupGuideState.reset();
    final g = _GuideServer(vs, getKey: getKey);
    ApiClient.dio.httpClientAdapter = g;
    if (employee) PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true});
    return g;
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 4));
    await visualTearDown();
    SetupGuideState.reset();
  }

  Finder k(String key) => find.byKey(ValueKey(key));
  String textOf(WidgetTester t, String key) => (t.widget<Text>(k(key))).data ?? '';

  group('ردود الخادم الحقيقيّ', () {
    test('بنصف الطريق: تلغرام يكفي للقناة، والأسعار متخطّاة، والتالية «الموظّفين»', () {
      final r = SetupGuideReply.fromJson(_data('get_mid'))!;
      expect([r.enabled, r.hidden, r.steps.length], [true, false, 7]);
      final d = SetupGuideData(r.steps);
      expect([d.done, d.skipped, d.left], [4, 1, 2]);
      expect(d.next!.id, SetupStepId.employees);
      final ch = r.steps.firstWhere((s) => s.id == SetupStepId.channel);
      expect([ch.state, ch.detail], [SetupStepState.done, 'تلغرام مربوط']);
      expect(r.steps.firstWhere((s) => s.id == SetupStepId.agentCode).detail, 'الرمز جاهز · 38 مشترك عنده التطبيق');
      expect(setupProgressLine(d), '4 من 7 تمّت · تخطّيت 1 · باقي 2');
    });

    test('المفاتيح كلّها بقرارٍ هنا', () {
      expect(_data('get_mid').keys.toSet(), {'enabled', 'hidden', 'steps'});
      for (final s in _data('get_mid')['steps'] as List) {
        expect((s as Map).keys.toSet(), {'id', 'done', 'skipped', 'detail'});
      }
      expect({for (final s in _data('get_mid')['steps'] as List) (s as Map)['id']}, {for (final i in SetupStepId.values) i.name});
    });

    test('مطفأ أو موظّف ⇒ enabled:false ⇒ لا كارت؛ وما لا ينطبق قسمه لا يُعدّ', () {
      for (final k in ['get_off', 'get_employee']) {
        SetupGuideState.apply(SetupGuideReply.fromJson(_data(k)));
        expect(SetupGuideState.data.value, isNull, reason: k);
      }
      SetupGuideState.applies = (id) => id != SetupStepId.employees && id != SetupStepId.agentCode;
      SetupGuideState.apply(SetupGuideReply.fromJson(_data('get_mid')));
      final d = SetupGuideState.data.value!;
      expect([d.total, d.done, d.left], [5, 3, 1]);
      expect(d.next!.id, SetupStepId.expenses);
      SetupGuideState.reset();
    });
  });

  group('الشاشة', () {
    testWidgets('الرئيسيّة: الكارت بحال الخادم، و«تخطّاها» يحفظ ويقدّم التالية', (t) async {
      final g = await up();
      await pumpVisual(t, d, home: (_) => const DashboardScreen());
      await settle(t, seconds: 4);
      expect(k('setup-card'), findsOneWidget);
      expect(textOf(t, 'setup-progress'), '4 من 7 تمّت · تخطّيت 1 · باقي 2');
      expect(find.descendant(of: k('setup-next'), matching: find.text('الموظّفين')), findsOneWidget);
      expect(g.gets, isNotEmpty);
      await t.tap(k('setup-skip-next'));
      await settle(t, seconds: 2);
      expect(g.puts, [
        {'skip': 'employees'},
      ]);
      expect(find.descendant(of: k('setup-next'), matching: find.text('المصاريف')), findsOneWidget);
      await down(t);
    });

    testWidgets('أخفاه بالغلط ⇒ «تراجع» يرجعه — والحفظ بالخادم بالاتّجاهين', (t) async {
      final g = await up();
      await pumpVisual(t, d, home: (_) => const DashboardScreen());
      await settle(t, seconds: 4);
      await t.tap(k('setup-all'));
      await settle(t, seconds: 2);
      await t.ensureVisible(k('setup-hide'));
      await t.pump();
      await t.tap(k('setup-hide'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 900));
      expect(k('setup-card'), findsNothing);
      expect(g.puts.last, {'hidden': true});
      await t.tap(find.text('تراجع'));
      await settle(t, seconds: 2);
      expect(g.puts.last, {'hidden': false});
      expect(k('setup-card'), findsOneWidget);
      await down(t);
    });

    testWidgets('الموظّف لا يرى الكارت ولا يُسأل الخادم عنه؛ والمطفأ لا كارت', (t) async {
      var g = await up(employee: true);
      await pumpVisual(t, d, home: (_) => const DashboardScreen());
      await settle(t, seconds: 4);
      expect(k('setup-card'), findsNothing);
      expect(g.gets, isEmpty);
      await down(t);
      g = await up(getKey: 'get_off');
      await pumpVisual(t, d, home: (_) => const DashboardScreen());
      await settle(t, seconds: 4);
      expect(g.gets, isNotEmpty);
      expect(k('setup-card'), findsNothing);
      await down(t);
    });

    testWidgets('زرّ الخطوة يفتح شاشتها، وحين يرجع يقرأ الحال من الخادم (fresh)', (t) async {
      final g = await up();
      await pumpVisual(t, d, home: (_) => const DashboardScreen());
      await settle(t, seconds: 4);
      await t.tap(k('setup-start'));
      await settle(t, seconds: 3);
      expect(find.byType(EmployeesScreen), findsOneWidget);
      final before = g.gets.length;
      Navigator.of(t.element(find.byType(EmployeesScreen))).pop();
      await settle(t, seconds: 2);
      expect(g.gets.length, greaterThan(before));
      expect(g.gets.last, {'fresh': '1'});
      await down(t);
    });

    testWidgets('الإعدادات: «جهّز حسابك · 4 من 7» يفتح الخطوات (ولو أُخفي الكارت) و«أظهر الكارت بالرئيسية»', (t) async {
      final g = await up();
      SetupGuideState.apply(SetupGuideReply.fromJson(_data('put_hidden')));
      await pumpVisual(t, d, home: (_) => const SettingsScreen());
      await settle(t, seconds: 3);
      expect(k('settings-help-center'), findsOneWidget);
      expect(find.descendant(of: k('settings-help-center'), matching: find.text('جهّز حسابك')), findsOneWidget);
      expect(find.descendant(of: k('settings-help-center'), matching: find.text('4 من 7')), findsOneWidget);
      await t.tap(k('settings-help-center'));
      await settle(t, seconds: 2);
      expect(find.byType(SetupGuideSheet), findsOneWidget);
      await t.ensureVisible(k('setup-show'));
      await t.pump();
      await t.tap(k('setup-show'));
      await settle(t, seconds: 2);
      expect(g.puts.last, {'hidden': false});
      expect(SetupGuideState.hidden.value, isFalse);
      await down(t);
    });
  });
}
