import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/app_status_api.dart';
import 'package:rad_mysvcs/api/debt_cutoff_api.dart' show DcResult;
import 'package:rad_mysvcs/api/debt_cutoff_manual_api.dart';
import 'package:rad_mysvcs/api/subscriber_contacts_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/reports/debt_cutoff_manual_screen.dart';
import 'package:rad_mysvcs/screens/reports/debt_cutoff_manual_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «إيقاف بتاريخ» (١٠ ديسمبر ٢٠٢٦ — المالك: «تضيف زر الايقاف اليدوي … يحدد تاريخ ايقاف للمشترك اللي عليه دين … مرة واحدة» ثمّ «نضيف لهم
/// قسم … او فد شي يبين انه هذا اليوزر عليه جدول تايمر مؤقت راح يطفى للدين»)، أمام ردود **الخادم الحقيقيّ**
/// (debt_cutoff/server_contract_debt_cutoff_manual.json — من E2E الخادم على MySQL مؤقّت: ~/kits/debt_cutoff_manual/e2e/manual_e2e.js).
final _c = jsonDecode(File('test/debt_cutoff/server_contract_debt_cutoff_manual.json').readAsStringSync()) as Map<String, dynamic>;
Map<String, dynamic> _body(String k) => Map<String, dynamic>.from((_c[k] as Map)['body'] as Map);
const _path = '/api/v2/debt-cutoff/manual';

// «الآن» = الخميس ١٠ ديسمبر ٢٠٢٦ ١٢:٠٠ بغداد (ساعة E2E الخادم)
final _now = DateTime.fromMillisecondsSinceEpoch(DateTime.utc(2026, 12, 10, 9).millisecondsSinceEpoch);

void main() {
  late SimServer server;
  setUpAll(simSetUpAll);
  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': 'earthlink:1', 'auth.admin_username': 'owner'});
    AppStatusStore.debugReset();
    DcManualMarks.reset();
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
  });
  tearDown(() {
    DcManualMarks.reset();
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  group('العقد', () {
    test('القائمة: المعلّقة بموعدها (الأقرب أوّلاً) والسجلّ بحالاته والعدّ', () {
      final p = DcManualList.fromJson(_body('list_pending'));
      expect(p.supported, isTrue);
      expect(p.items.map((x) => x.username), ['e1', 'e2']);
      expect(p.items.first.name, 'كرار سلمان');
      expect(p.items.first.display, 'كرار سلمان');
      expect(p.items.first.debt, 35000);
      expect(p.items.every((x) => x.pending), isTrue);
      final f = DcManualList.fromJson(_body('list_final'));
      expect(f.items, isEmpty);
      expect(f.history.length, 11);
      expect(f.history.map((x) => x.status).toSet(),
          {DcManualStatus.done, DcManualStatus.paid, DcManualStatus.cancelled, DcManualStatus.failed, DcManualStatus.missed});
      expect(f.counts['done'], 4);
      expect(f.counts['failed'], 2);
      expect(dcmHistoryLine(f.counts), 'أُوقف 4 · سدّد قبل موعده 1 · أُلغي 3 · لم يُوقَف 3');
    });

    test('موعد المشترك، والميزة غير المتاحة، والضبط، والإلغاء', () {
      final one = DcManual.fromJson(_body('sub_item')['item']);
      expect(one!.id, 1);
      expect(one.idx, '101');
      expect(_body('sub_off')['supported'], isFalse);
      expect(_body('sub_off')['item'], isNull);
      expect(DcManual.fromJson(_body('post_new')['item'])!.status, DcManualStatus.pending);
      expect(DcManual.fromJson(_body('cancel')['item'])!.status, DcManualStatus.cancelled);
      expect(DcManual.fromJson({'id': 1}), isNull, reason: 'ناقصٌ ⇒ لا يُرسم');
    });

    test('النصوص بتوقيت بغداد والأرقام: «يُوقَف 2026/12/12 · 12:00 — بعد يومين» و«12/12»', () {
      final one = DcManual.fromJson(_body('sub_item')['item'])!;
      expect(dcmWhen(one.runAtMs), '2026/12/12 · 12:00');
      expect(dcmShort(one.runAtMs), '12/12');
      expect(dcmLeft(one.runAtMs, now: _now), 'بعد يومين');
      expect(dcmLeft(_now.millisecondsSinceEpoch + 3600000, now: _now), 'اليوم');
      expect(dcmLeft(_now.millisecondsSinceEpoch + 86400000, now: _now), 'غداً');
      expect(dcmTimerLine(one, now: _now), 'يُوقَف 2026/12/12 · 12:00 — بعد يومين');
      final done = DcManualList.fromJson(_body('list_final')).history.firstWhere((x) => x.status == DcManualStatus.done);
      expect(dcmResult(done), startsWith('أُوقف — دينه IQD'));
    });

    test('الطلبات: الضبط بجسمه، والإلغاء برقمه، والرفض بنصّ الخادم', () async {
      server.reply('POST', _path, 200, _body('post_new'));
      final ok = await DebtCutoffManualApi.schedule(idx: '101', username: 'e1', runAtMs: 1797066000000, warn: false);
      expect(ok.ok, isTrue);
      final sent = server.calls('POST', _path).single.data as Map;
      expect(sent, {'idx': '101', 'username': 'e1', 'run_at': 1797066000000, 'warn': false});
      server.reply('POST', _path, 409, _body('err_no_debt'));
      final no = await DebtCutoffManualApi.schedule(idx: '9', username: 'zero', runAtMs: 1797066000000, warn: true);
      expect([no.ok, no.code, no.message], [false, 'MANUAL_NO_DEBT', 'لا دين عليه — لا حاجة لإيقافه']);
      server.reply('DELETE', '$_path/2', 409, _body('err_closed'));
      final closed = await DebtCutoffManualApi.cancel(2);
      expect([closed.ok, closed.code], [false, 'MANUAL_CLOSED']);
      server.reply('GET', '$_path/sub', 200, _body('sub_item'));
      final sub = await DebtCutoffManualApi.forSub(idx: '101', username: 'e1');
      expect(sub.data!.supported, isTrue);
      expect(sub.data!.item!.id, 1);
      // ?with=remind (١٤ ديسمبر — «موعد التسديد»): ومعها مواعيد «تذكير فقط» بنوعها
      expect(server.calls('GET', '$_path/sub').single.queryParameters, {'idx': '101', 'username': 'e1', 'with': 'remind'});
    });

    test('علامات المؤقّت: بالرقم أو باليوزر (حروفٌ لا تفرق)، والمنتهي لا علامة له', () {
      DcManualMarks.put(DcManualList.fromJson(_body('list_pending')).items);
      expect(DcManualMarks.of(idx: '101')!.id, 1);
      expect(DcManualMarks.of(username: 'E1')!.id, 1);
      expect(DcManualMarks.of(idx: '999'), isNull);
      DcManualMarks.put(DcManualList.fromJson(_body('list_final')).history);
      expect(DcManualMarks.current.value, isEmpty);
    });
  });

  group('الورقة', () {
    Future<DcmOutcome?> openSheet(WidgetTester t, {DcManual? current, DcmSend? send, DcmCancel? cancel, double w = 390, double scale = 1}) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      DcmOutcome? out;
      await pumpSim(t, SimVariant(w, dark: scale > 1), home: (_) => Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: TextButton(
                  key: const ValueKey('open'),
                  onPressed: () async => out = await showDcManualSheet(ctx,
                      idx: '101', username: 'e1', title: 'كرار سلمان', debt: 35000, current: current, send: send, cancel: cancel, now: _now),
                  child: const Text('open'),
                ),
              ),
            ),
          ));
      await t.tap(find.byKey(const ValueKey('open')));
      await t.pumpAndSettle();
      return out;
    }

    testWidgets('الافتراض «غداً 10:00»، والاختيار يغيّر الموعد والسطر، والتحذير يُرسل كما اختير', (t) async {
      final calls = <({int runAt, bool warn})>[];
      Future<DcResult<DcManual>> send({String? idx, required String username, required int runAtMs, required bool warn}) async {
        calls.add((runAt: runAtMs, warn: warn));
        return DcResult(data: DcManual(id: 5, idx: idx, username: username, runAtMs: runAtMs, warn: warn, status: DcManualStatus.pending));
      }

      await openSheet(t, send: send);
      expect(find.text('يُوقَف الجمعة 2026/12/11 · 10:00 — غداً'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('dcm-day-7')));
      await t.tap(find.byKey(const ValueKey('dcm-hour-14')));
      await t.pump();
      expect(find.text('يُوقَف الخميس 2026/12/17 · 14:00 — بعد 7 أيام'), findsOneWidget);
      await t.tap(find.byType(Switch));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('dcm-save')));
      await t.pumpAndSettle();
      expect(calls.single.runAt, DateTime.utc(2026, 12, 17, 11).millisecondsSinceEpoch, reason: '14:00 بغداد = 11:00 UTC');
      expect(calls.single.warn, isFalse);
      expect(find.byKey(const ValueKey('dcm-sheet')), findsNothing, reason: 'أُغلقت بعد الحفظ');
    });

    testWidgets('رفض الخادم ⇒ نصّه بالورقة ولا تُغلق', (t) async {
      Future<DcResult<DcManual>> send({String? idx, required String username, required int runAtMs, required bool warn}) async =>
          const DcResult(message: 'هذا المشترك في قائمة «لا يُوقَف» — أعِده ضمن الإيقاف أوّلاً', code: 'MANUAL_EXEMPT');
      await openSheet(t, send: send);
      await t.tap(find.byKey(const ValueKey('dcm-save')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('dcm-error')), findsOneWidget);
      expect(find.textContaining('لا يُوقَف'), findsWidgets);
      expect(find.byKey(const ValueKey('dcm-sheet')), findsOneWidget);
    });

    testWidgets('موعدٌ قائم: يُعرض بسطره ومعه «ألغِ الموعد» ⇒ يُلغى برقمه', (t) async {
      final current = DcManual.fromJson(_body('sub_item')['item'])!;
      final cancelled = <int>[];
      await openSheet(t, current: current, cancel: (id) async {
        cancelled.add(id);
        return const DcResult(data: true);
      });
      expect(find.byKey(const ValueKey('dcm-current')), findsOneWidget);
      expect(find.text('يُوقَف 2026/12/12 · 12:00 — بعد يومين'), findsOneWidget);
      expect(find.byKey(const ValueKey('dcm-day-1')).evaluate().isNotEmpty, isTrue);
      await t.tap(find.byKey(const ValueKey('dcm-cancel')));
      await t.pumpAndSettle();
      expect(cancelled, [1]);
    });

    for (final w in [320.0, 480.0]) {
      for (final scale in [1.0, 1.2]) {
        testWidgets('بلا فيض ولا قصّ @ ${w.toInt()} × $scale', (t) async {
          await openSheet(t, w: w, scale: scale, current: DcManual.fromJson(_body('sub_item')['item']));
          expect(t.takeException(), isNull);
          for (final e in find.byType(RichText).evaluate()) {
            final ro = e.renderObject;
            if (ro is RenderParagraph) expect(ro.didExceedMaxLines, isFalse, reason: ro.text.toPlainText());
          }
        });
      }
    }
  });

  group('أين يظهر المؤقّت', () {
    Subscriber sub({String notes = '-35000', String? company}) => Subscriber.fromJson({
          'idx': '101', 'username': 'e1', 'firstname': 'كرار', 'lastname': 'سلمان', 'phone': '9647765670141', 'profile_name': '3--Standard',
          'profile_id': 7, 'expiration': '2026-12-20 14:30:00', 'online_status': 1, 'enabled': 1, 'notes': notes,
          'parent_username': 'admin@popq', 'package_price': 35000,
        }).withCompany(company);

    for (final w in [320.0, 480.0]) {
      testWidgets('قائمة المشتركين: «يُوقَف 12/12» بشريط الدين @ ${w.toInt()} — ولا شيء لصفّ شركةٍ أخرى', (t) async {
        DcManualMarks.put([DcManual.fromJson(_body('sub_item')['item'])!]);
        await pumpSim(t, SimVariant(w, dark: false), home: (_) => Scaffold(
              body: ListView(padding: const EdgeInsets.all(12), children: [
                SubscriberCardV3(sub: sub(), selected: false, onTap: () {}, onLongPress: () {}, onPayDebt: () {}, onSendDebtReminder: () {}),
                SubscriberCardV3(sub: sub(company: 'c0000000000b2'), selected: false, onTap: () {}, onLongPress: () {}, onPayDebt: () {}),
              ]),
            ));
        await t.pump();
        expect(find.text('يُوقَف 12/12'), findsOneWidget);
        expect(t.takeException(), isNull);
        // يختفي حين يُلغى (العلامات تُحدَّث)
        DcManualMarks.put(const []);
        await t.pump();
        expect(find.text('يُوقَف 12/12'), findsNothing);
      });
    }

    Future<void> openSub(WidgetTester t, Subscriber s, Map<String, dynamic> subReply) async {
      server.reply('GET', SubscriberContactsApi.path, 200, {'success': true, 'enabled': true, 'contact': null});
      server.reply('GET', '/api/v2/portal/app-status', 200, {'success': true, 'enabled': false});
      server.reply('GET', '$_path/sub', 200, subReply);
      await pumpSim(t, const SimVariant(480, dark: false), home: (_) => SubscriberDetailScreen(sub: s), settle: false);
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
    }

    Future<void> openMore(WidgetTester t) async {
      final more = find.text('المزيد');
      await t.ensureVisible(more.first);
      await t.pump();
      await t.tap(more.first);
      await t.pump(const Duration(seconds: 1));
    }

    Future<void> closeAll(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    }

    testWidgets('صفحة المشترك: الشارة بكرت الدين و«إيقاف بتاريخ» بموعده في «المزيد»', (t) async {
      await openSub(t, sub(), _body('sub_item'));
      expect(find.text('يُوقَف 2026/12/12 · 12:00'), findsOneWidget, reason: 'شارة كرت الدين');
      await openMore(t);
      expect(find.byKey(const ValueKey('sub-dc-manual')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('sub-dc-manual')), matching: find.text('يُوقَف 12/12')), findsOneWidget);
      await closeAll(t);
    });

    testWidgets('عليه دين بلا موعد ⇒ الزرّ بلا موعد؛ بلا دين ⇒ لا زرّ؛ غير متاحة ⇒ لا زرّ', (t) async {
      await openSub(t, sub(), {'success': true, 'supported': true, 'item': null});
      expect(find.textContaining('يُوقَف'), findsNothing);
      await openMore(t);
      expect(find.byKey(const ValueKey('sub-dc-manual')), findsOneWidget);
      await closeAll(t);

      await openSub(t, sub(notes: '0'), {'success': true, 'supported': true, 'item': null});
      await openMore(t);
      expect(find.byKey(const ValueKey('sub-dc-manual')), findsNothing);
      await closeAll(t);

      await openSub(t, sub(), _body('sub_off'));
      await openMore(t);
      expect(find.byKey(const ValueKey('sub-dc-manual')), findsNothing);
      await closeAll(t);
    });

    testWidgets('موظّفٌ بلا «إيقاف الحساب» ⇒ الزرّ مقفلٌ بمكانه (لا مخفيّ)', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true});
      await openSub(t, sub(), {'success': true, 'supported': true, 'item': null});
      await openMore(t);
      final b = find.byKey(const ValueKey('sub-dc-manual'));
      expect(b, findsOneWidget);
      await closeAll(t);
    });
  });

  group('قسم «مواعيد الإيقاف»', () {
    Future<void> host(WidgetTester t, Widget child, {double w = 390, double scale = 1}) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpSim(t, SimVariant(w, dark: scale > 1), home: (_) => Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [child])));
      await t.pump();
    }

    testWidgets('البطاقة: العدد وأقرب المواعيد بأسمائها وديونها و«تغيير»، وسطر السجلّ', (t) async {
      final list = DcManualList.fromJson({..._body('list_pending'), 'counts': {'pending': 2, 'done': 3, 'paid': 1, 'cancelled': 2}});
      await host(t, DcManualCard(list: list, onChanged: () {}, now: _now));
      expect(find.byKey(const ValueKey('dcm-count')), findsOneWidget);
      expect(find.text('كرار سلمان'), findsOneWidget);
      expect(find.text('يُوقَف 2026/12/12 · 12:00'), findsOneWidget);
      expect(find.text('— بعد يومين'), findsNWidgets(2), reason: 'موعدا e1 وe2 كلاهما ١٢ ديسمبر');
      expect(find.byKey(const ValueKey('dcm-edit-1')), findsOneWidget);
      expect(find.text('أُوقف 3 · سدّد قبل موعده 1 · أُلغي 2'), findsOneWidget);
    });

    testWidgets('فارغة ⇒ تقول من وين يُضبط', (t) async {
      await host(t, DcManualCard(list: const DcManualList(supported: true, items: [], history: [], counts: {}), onChanged: () {}, now: _now));
      expect(find.textContaining('«المزيد» ثمّ «إيقاف بتاريخ»'), findsOneWidget);
      expect(find.byKey(const ValueKey('dcm-count')), findsNothing);
    });

    testWidgets('الشاشة الكاملة: المعلّقة ثمّ السجلّ بنتائجه', (t) async {
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => DcManualScreen(load: () async => DcResult(data: DcManualList.fromJson(_body('list_final'))), now: _now));
      await t.pumpAndSettle();
      expect(find.text('السجلّ'), findsOneWidget);
      expect(find.textContaining('سدّد قبل الموعد — لم يُوقَف'), findsOneWidget);
      expect(find.textContaining('فات موعده — لم يُوقَف'), findsOneWidget);
    });

    for (final w in [320.0, 480.0]) {
      for (final scale in [1.0, 1.2]) {
        testWidgets('البطاقة بلا فيض ولا قصّ @ ${w.toInt()} × $scale', (t) async {
          final list = DcManualList.fromJson({..._body('list_pending'), 'counts': {'pending': 2, 'done': 3, 'paid': 1, 'cancelled': 2}});
          await host(t, DcManualCard(list: list, onChanged: () {}, now: _now), w: w, scale: scale);
          expect(t.takeException(), isNull);
          for (final e in find.byType(RichText).evaluate()) {
            final ro = e.renderObject;
            if (ro is RenderParagraph) expect(ro.didExceedMaxLines, isFalse, reason: ro.text.toPlainText());
          }
        });
      }
    }
  });
}
