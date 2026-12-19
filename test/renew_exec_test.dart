import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printing/printing.dart';
import 'package:rad_mysvcs/api/receipt_facts.dart';
import 'package:rad_mysvcs/api/receipt_settings_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/platform/app_platform.dart';
import 'package:rad_mysvcs/services/print_output.dart';
import 'package:rad_mysvcs/services/print_prefs.dart';
import 'package:rad_mysvcs/api/renew_requests_api.dart';
import 'package:rad_mysvcs/screens/renew/renew_widgets.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/subscriber_events.dart';

import 'sim_el/sim_harness.dart';

/// «تفعيل الآن» / «تسديد الآن» من نافذة الطلب (١٣ ديسمبر — الخادم server/renewExec.js): الفحص قبل التنفيذ بسطوره، الزرّ بحسبه
/// («تفعيل الآن» · «بالكارت» · «رغم ذلك» · «تسديد الآن»)، التأكيد بأرقامه، expect كما جاء، والنتائج الخمس — «لم يتأكّد» لا «فشل».
const _v = SimVariant(390, dark: false);
const _lri = '\u2068';
const _pdi = '\u2069';
String _q(String s) => '$_lri$s$_pdi';

final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

class _BytesReply extends SimReply {
  const _BytesReply(this.bytes) : super(200);
  final Uint8List bytes;

  @override
  ResponseBody toBody() => ResponseBody(Stream.value(bytes), 200, headers: {
        Headers.contentTypeHeader: ['image/jpeg'],
      });
}

/// طابعةٌ وهميّة (كاختبار الوصولات): نافذة الطباعة «تمّت» بلا مكتبة.
class _FakePrinter implements PrintBackend {
  final calls = <String>[];
  @override
  Future<bool> layout(PrintDoc doc) async {
    calls.add('layout');
    return true;
  }

  @override
  Future<bool> direct(Printer printer, PrintDoc doc) async {
    calls.add('direct');
    return true;
  }

  @override
  Future<List<Printer>> printers() async => const [];
}

String _iso(Duration ago) => DateTime.now().toUtc().subtract(ago).toIso8601String();

Map<String, dynamic> _req(int id, String status, {int months = 1, int amount = 35000, String pay = 'master', String? doneSource, bool debt = false}) => {
      'id': id,
      'status': status,
      'kind': debt ? 'debt' : 'renew',
      'months': debt ? null : months,
      'package': debt ? null : {'id': '7', 'name': 'B-Economy', 'same': true},
      'unit_price': debt ? null : 35000,
      'amount': amount,
      'pay_method': pay,
      'created_at': _iso(const Duration(minutes: 1)),
      'decided_at': status == 'pending' ? null : _iso(Duration.zero),
      'done_at': status == 'done' ? _iso(Duration.zero) : null,
      'company_code': 'supernet',
      'subscriber': {'idx': '$id', 'username': 'g4@popq3', 'name': 'حسين فرحان'},
      'current_package': debt ? null : 'B-Economy',
      'via': 'web',
      'image': {'available': true, 'expires_at': DateTime.now().toUtc().add(const Duration(hours: 23)).toIso8601String()},
      'decided_by': status == 'pending' ? null : 'admin@m',
      'done_source': doneSource,
      if (debt) 'debt_before': 40000,
    };

Map<String, dynamic> _settings({bool exec = true}) => {
      'success': true,
      'available': true,
      'can_use': true,
      'can_edit': true,
      'enabled': true,
      'zaincash': '07801234567',
      if (exec) 'exec': true,
    };

/// الفحص كما يكتبه الخادم (decideRenew / decideDebt).
Map<String, dynamic> _chk({
  String kind = 'renew',
  Map<String, String>? blocked,
  String method = 'credit',
  bool force = false,
  int remaining = 1,
  int price = 35000,
  int need = 30000,
  int balance = 1750000,
  int? cards,
  String payType = 'cash',
  String via = 'master',
  int fee = 0,
  List<List<String>> lines = const [],
  int? amount,
  bool payAll = false,
  int? debtNow,
}) {
  final ok = blocked == null;
  return {
    'kind': kind,
    'ok': ok,
    'force': force,
    'blocked': blocked,
    'method': kind == 'debt' ? 'pay' : method,
    if (kind == 'renew') ...{
      'months': remaining,
      'remaining': remaining,
      'done': 0,
      'price': price,
      'need': need,
      'balance': balance,
      'cards': {'enabled': cards != null, 'available': cards},
    },
    'pay': {'type': payType, 'via': via, if (kind == 'renew') 'credit_fee': fee},
    'lines': [
      for (final l in lines) {'level': l[0], 'text': l[1]}
    ],
    if (kind == 'debt') ...{'amount': amount, 'pay_all': payAll, 'debt_now': debtNow},
    if (ok)
      'expect': kind == 'debt'
          ? {'method': 'pay', 'amount': amount, 'pay_all': payAll, 'via': via}
          : {'method': method, 'remaining': remaining, 'price': price, 'force': force, 'pay_type': payType, 'via': via, 'fee': fee},
  };
}

final _okLines = [
  ['ok', 'الرصيد يكفي — رصيدك ${_q('IQD 1,750,000')}، يبقى ${_q('IQD 1,720,000')}'],
  ['ok', '${_q('B-Economy')} · شهر بسعر قائمتك ${_q('IQD 35,000')}'],
  ['ok', 'يُسجَّل نقداً بطريقة ماستر — في «الحوالات» لا الصندوق'],
];

void main() {
  test('النماذج: الفحص والنتيجة وexec بالإعداد', () {
    final c = RenewCheck.fromJson(_chk(lines: [..._okLines, ['evil', 'x']]))!;
    expect([c.kind, c.ok, c.canRun, c.isBlocked, c.method, c.price, c.need, c.balance, c.payVia, c.lines.length], ['renew', true, true, false, 'credit', 35000, 30000, 1750000, 'master', 3]);
    expect(c.expect, {'method': 'credit', 'remaining': 1, 'price': 35000, 'force': false, 'pay_type': 'cash', 'via': 'master', 'fee': 0});
    final b = RenewCheck.fromJson(_chk(blocked: {'code': 'EXEC_PACKAGE_CHANGE', 'message': 'يطلب باقةً أخرى'}))!;
    expect([b.canRun, b.isBlocked, b.blockedCode, b.expect], [false, true, 'EXEC_PACKAGE_CHANGE', null]);
    final d = RenewCheck.fromJson(_chk(kind: 'debt', amount: 25000, debtNow: 40000))!;
    expect([d.isDebt, d.amount, d.debtNow, d.method, d.canRun], [true, 25000, 40000, 'pay', true]);
    expect(RenewCheck.fromJson({'kind': 'x'}), isNull);
    expect(RenewExecResult.fromJson({'status': 'unknown'})!.touched, isTrue);
    expect(RenewExecResult.fromJson({'status': 'failed'})!.touched, isFalse);
    expect(RenewExecResult.fromJson({'status': 'evil'}), isNull);
    expect(RenewAccess.fromJson(_settings()).exec, isTrue);
    expect(RenewAccess.fromJson(_settings(exec: false)).exec, isFalse);
  });

  group('النافذة', () {
    late SimServer server;
    setUpAll(simSetUpAll);
    // خطوط الـPDF خارج مناطق الاختبارات: وعدها المخبّأ من اختبارٍ يعلّق الذي بعده (وصلٌ ثانٍ لا يُبنى)
    setUpAll(() async => PdfFonts.theme());
    setUp(() async {
      RenewRequestsState.reset();
      server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@m'});
      server.on('GET', '/api/v2/portal/renew-requests/41/image', (_) => _BytesReply(_png));
      server.reply('GET', '/api/v2/portal/renew-settings', 200, _settings());
      server.reply('GET', '/api/v2/portal/renew-requests', 200, {'success': true, 'items': <Object>[], 'counts': {'pending': 0, 'accepted': 0}});
    });

    const pre = '/api/v2/portal/renew-requests/41/precheck';
    const exe = '/api/v2/portal/renew-requests/41/execute';

    Future<void> open(WidgetTester t, RenewRequest r, {bool exec = true, String? companyKey}) async {
      RenewRequestsState.debugSet(RenewSnapshot(access: RenewAccess.fromJson(_settings(exec: exec)), items: [r], pending: r.isPending ? 1 : 0));
      await pumpSim(t, _v, home: (_) => simLauncher((c) => showRenewRequestSheet(c, r, companyKey: companyKey)));
      await simOpen(t);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
    }

    Future<void> tapKey(WidgetTester t, String key) async {
      final f = find.byKey(ValueKey(key));
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    testWidgets('الرصيد يكفي: سطور الفحص، «تفعيل الآن» مكان «قبول»، التأكيد بأرقامه، expect كما جاء ⇒ «تمّ التنفيذ» والنافذة باقية', (t) async {
      server.reply('GET', pre, 200, {'success': true, 'check': _chk(lines: _okLines), 'request': _req(41, 'pending')});
      server.reply('POST', exe, 200, {
        'success': true,
        'message': 'فُعّل وأُبلغ المشترك',
        'result': {'status': 'applied', 'done': 1, 'months': 1, 'message': 'فُعّل وأُبلغ المشترك'},
        'request': _req(41, 'done', doneSource: 'executed'),
      });
      final before = SubscriberEvents.dataChanged.value;
      await open(t, RenewRequest.fromJson(_req(41, 'pending'))!);
      expect(find.text('راجع صورة التحويل ثمّ فعّل — يُبلَّغ المشترك فوراً'), findsOneWidget);
      expect(server.calls('GET', pre), hasLength(1));
      expect(find.byKey(const ValueKey('renew-exec-check')), findsOneWidget);
      expect(find.text('فحص قبل التفعيل'), findsOneWidget);
      expect(simText('الرصيد يكفي — رصيدك IQD 1,750,000، يبقى IQD 1,720,000'), findsOneWidget);
      expect(simText('يُسجَّل نقداً بطريقة ماستر — في «الحوالات» لا الصندوق'), findsOneWidget);
      expect(find.text('تفعيل الآن'), findsOneWidget);
      expect(find.text('فعّلته بنفسي'), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-accept')), findsNothing, reason: 'الزرّ مكان «قبول»');
      expect(find.text('تمّ التفعيل'), findsNothing);
      await tapKey(t, 'renew-exec');
      expect(find.byKey(const ValueKey('renew-exec-confirm')), findsOneWidget);
      expect(find.text('تفعيل حسين فرحان الآن؟'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('renew-exec-confirm')), matching: simText('B-Economy · شهر')), findsOneWidget);
      expect(find.text('نقدي — ماستر (بالحوالات)'), findsOneWidget);
      expect(simText('IQD 30,000 — يبقى IQD 1,720,000'), findsOneWidget);
      expect(find.text('يُبلَّغ المشترك بعد نجاح التفعيل وحده.'), findsOneWidget);
      expect(server.calls('POST', exe), isEmpty, reason: 'لا شيء قبل «نعم»');
      await tapKey(t, 'renew-exec-yes');
      final sent = server.bodies('POST', exe).single;
      expect(sent['expect'], {'method': 'credit', 'remaining': 1, 'price': 35000, 'force': false, 'pay_type': 'cash', 'via': 'master', 'fee': 0});
      expect(sent.containsKey('force'), isFalse);
      expect(find.byKey(const ValueKey('renew-exec-done')), findsOneWidget);
      expect(find.text('تمّ التنفيذ'), findsOneWidget);
      expect(find.text('فُعّل وأُبلغ المشترك'), findsWidgets);
      expect(find.text('سُجّل: نقدي — ماستر (بالحوالات)'), findsOneWidget);
      expect(find.text('طلب تجديد اشتراك'), findsOneWidget, reason: 'النافذة تبقى على نتيجتها');
      expect(find.byKey(const ValueKey('renew-exec')), findsNothing);
      expect(find.byKey(const ValueKey('renew-done')), findsNothing, reason: 'الطلب «تمّ»');
      expect(find.text('فُعّل من الطلب وأُبلغ المشترك (admin@m)'), findsNothing, reason: 'لوحة النتيجة تقوله — لا سطران');
      expect(SubscriberEvents.dataChanged.value, greaterThan(before), reason: 'القوائم تُقرأ من جديد');
      await simDrain(t);
    });

    /// حتى تنتهي الطباعة (يتوقّف مؤشّر «الوصل») — بالوقتين: الوهميّ للطلبات والحقيقيّ لبناء الـPDF.
    Future<void> settlePrint(WidgetTester t) async {
      for (var i = 0; i < 60; i++) {
        final spinning = find.descendant(of: find.byKey(const ValueKey('renew-exec-receipt')), matching: find.byType(CircularProgressIndicator));
        if (spinning.evaluate().isEmpty) break;
        await t.pump(const Duration(milliseconds: 100));
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      }
      await t.pump(const Duration(seconds: 1));
    }

    Future<_FakePrinter> receiptHarness() async {
      final fake = _FakePrinter();
      final prevBackend = PrintOutput.backend;
      PrintOutput.backend = fake;
      addTearDown(() => PrintOutput.backend = prevBackend);
      AppPlatform.debugIsDesktop = true;
      addTearDown(() => AppPlatform.debugIsDesktop = null);
      PrintPrefs.printer.value = null;
      SubscribersApi.clearAllCaches();
      ReceiptSettingsApi.clearCache();
      ReceiptFacts.clear();
      server.reply('GET', '/api/v2/receipt-settings', 200, {'success': true, 'data': {'shop_name': 'مكتب النجف', 'show_qr': 0, 'auto_print': 0}});
      server.reply('POST', '/api/printed-receipts', 200, {'success': true, 'receipt_no': 32});
      return fake;
    }

    Future<Map> printAndArchive(WidgetTester t, _FakePrinter fake) async {
      final before = server.calls('POST', '/api/printed-receipts').length;
      final rb = find.byKey(const ValueKey('renew-exec-receipt'));
      await t.ensureVisible(rb);
      await t.pump();
      await t.tap(rb);
      await t.pump();
      for (var i = 0; i < 60 && server.calls('POST', '/api/printed-receipts').length == before; i++) {
        await t.pump(const Duration(milliseconds: 100));
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      }
      for (var i = 0; i < 20 && !fake.calls.contains('layout'); i++) {
        await t.pump(const Duration(milliseconds: 100));
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      }
      final calls = server.calls('POST', '/api/printed-receipts');
      expect(calls.length, before + 1, reason: 'وصلٌ واحد يُؤرشف لكلّ ضغطة');
      return calls.last.data as Map;
    }

    testWidgets('«الوصل» بعد «تمّ التنفيذ»: وصل التفعيل نفسه يُؤرشف بالانتهاء الجديد والرصيد من ردّ الخادم؛ عدّة أشهر ⇒ وصلٌ واحد بمجموعها', (t) async {
      final fake = _FakePrinter();
      final prevBackend = PrintOutput.backend;
      PrintOutput.backend = fake;
      addTearDown(() => PrintOutput.backend = prevBackend);
      AppPlatform.debugIsDesktop = true;
      addTearDown(() => AppPlatform.debugIsDesktop = null);
      PrintPrefs.printer.value = null;
      SubscribersApi.clearAllCaches();
      ReceiptSettingsApi.clearCache();
      ReceiptFacts.clear();
      server.reply('GET', '/api/v2/receipt-settings', 200, {'success': true, 'data': {'shop_name': 'مكتب النجف', 'show_qr': 0, 'auto_print': 0}});
      server.reply('POST', '/api/printed-receipts', 200, {'success': true, 'receipt_no': 31});
      server.reply('GET', pre, 200, {'success': true, 'check': _chk(remaining: 3, need: 90000, lines: _okLines)});
      server.reply('POST', exe, 200, {
        'success': true,
        'message': 'فُعّلت 3 أشهر وأُبلغ المشترك',
        'result': {
          'status': 'applied', 'done': 3, 'months': 3,
          'facts': {'updated': {'expiration': '2027-03-13 16:00:00', 'remaining_days': 90}, 'new_balance': -5000},
        },
        'request': _req(41, 'done', months: 3, amount: 105000, doneSource: 'executed'),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'pending', months: 3, amount: 105000))!);
      await tapKey(t, 'renew-exec');
      await tapKey(t, 'renew-exec-yes');
      expect(find.byKey(const ValueKey('renew-exec-receipt')), findsOneWidget, reason: '«الوصل» الزرّ الأوّل بعد التمام');
      expect(find.text('الوصل'), findsOneWidget);
      // الطباعة تدور بمؤشّرٍ حتى تنتهي (بناء الـPDF بالوقت الحقيقيّ) ⇒ ضغطٌ بلا pumpAndSettle
      final rb = find.byKey(const ValueKey('renew-exec-receipt'));
      await t.ensureVisible(rb);
      await t.pump();
      await t.tap(rb);
      await t.pump();
      // الطلبات الوهميّة بالوقت المزيّف، وبناء الـPDF بالحقيقيّ — نناوب بينهما
      for (var i = 0; i < 60 && server.calls('POST', '/api/printed-receipts').isEmpty; i++) {
        await t.pump(const Duration(milliseconds: 100));
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      }
      for (var i = 0; i < 20 && !fake.calls.contains('layout'); i++) {
        await t.pump(const Duration(milliseconds: 100));
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      }
      final body = server.calls('POST', '/api/printed-receipts').single.data as Map;
      expect(body['operation_type'], 'activate');
      expect(body['amount'], 105000, reason: '٣ أشهر × 35,000 — وصلٌ واحد بمجموعها');
      final payload = body['payload'] as Map;
      final subP = payload['subscriber'] as Map;
      expect(subP['expiration'], '2027-03-13 16:00:00', reason: 'الانتهاء من الخادم لا تقديراً');
      expect(subP['remainingDays'], 90);
      expect(payload['newBalance'], -5000);
      expect(payload['paymentType'], 'cash');
      expect(subP['packagePrice'], 105000);
      expect('${subP['profileName']}'.replaceAll(RegExp('[\u2066-\u2069]'), ''), 'B-Economy · 3 أشهر');
      expect(fake.calls, contains('layout'));
      await settlePrint(t);
      await simDrain(t);
    });

    testWidgets('«الوصل» للتسديد بالمدفوع فعلاً والرصيد؛ ولباقي طلبٍ جزئيّ بما نُفّذ الآن وحده (شهران لا ثلاثة)', (t) async {
      var fake = await receiptHarness();
      server.reply('GET', pre, 200, {'success': true, 'check': _chk(kind: 'debt', amount: 25000, debtNow: 40000, via: 'zaincash', lines: _okLines)});
      server.reply('POST', exe, 200, {
        'success': true,
        'message': 'سُدِّد وأُبلغ المشترك',
        // دينه كان 20,000 وحوّل 25,000 ⇒ سُدِّد كاملاً 20,000 (والحقائق بلا amount_paid: المدفوع من النتيجة لا من الطلب)
        'result': {'status': 'applied', 'paid': 20000, 'facts': {'new_balance': 0}},
        'request': _req(41, 'done', debt: true, amount: 25000, pay: 'zaincash', doneSource: 'executed'),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'pending', debt: true, amount: 25000, pay: 'zaincash'))!);
      await tapKey(t, 'renew-exec');
      await tapKey(t, 'renew-exec-yes');
      var body = await printAndArchive(t, fake);
      expect(body['operation_type'], 'pay_debt');
      expect(body['amount'], 20000, reason: 'المدفوع فعلاً لا ما طلبه المشترك');
      expect((body['payload'] as Map)['newBalance'], 0);
      await settlePrint(t);
      await simDrain(t);
      // باقي طلبٍ جزئيّ: نُفّذ 1 من 3 قبلُ، والآن الشهران الباقيان ⇒ وصلٌ بشهرين (70,000)
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
      fake = await receiptHarness();
      final partialCheck = _chk(remaining: 2, need: 60000, lines: _okLines)..['done'] = 1;
      server.reply('GET', pre, 200, {'success': true, 'check': partialCheck});
      server.reply('POST', exe, 200, {
        'success': true,
        'message': 'فُعّلت 3 أشهر وأُبلغ المشترك',
        'result': {'status': 'applied', 'done': 3, 'months': 3, 'facts': {'updated': {'expiration': '2027-04-01 10:00:00', 'remaining_days': 75}, 'new_balance': 0}},
        'request': _req(41, 'done', months: 3, amount: 105000, doneSource: 'executed'),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'accepted', months: 3, amount: 105000))!);
      await tapKey(t, 'renew-exec');
      await tapKey(t, 'renew-exec-yes');
      body = await printAndArchive(t, fake);
      expect(body['amount'], 70000, reason: 'ما نُفّذ الآن: شهران');
      final subP = (body['payload'] as Map)['subscriber'] as Map;
      expect('${subP['profileName']}'.replaceAll(RegExp('[\u2066-\u2069]'), ''), 'B-Economy · شهرين');
      expect(subP['expiration'], '2027-04-01 10:00:00');
      await settlePrint(t);
      await simDrain(t);
      // جزئيٌّ الآن: ٣ أشهر وقف بعد الأوّل ⇒ «الوصل» بشهرٍ واحد (35,000) وبالآجل «غير نقدي»
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
      fake = await receiptHarness();
      server.reply('GET', pre, 200, {'success': true, 'check': _chk(remaining: 3, need: 90000, payType: 'non-cash', via: 'cash', lines: _okLines)});
      server.reply('POST', exe, 200, {
        'success': true,
        'code': 'EXEC_PARTIAL',
        'message': 'فُعّل 1 من 3 — كان منتهياً؛ فعّل الباقي عند انتهاء هذا الشهر من صفحة المشترك',
        'result': {'status': 'partial', 'done': 1, 'months': 3, 'facts': {'updated': {'expiration': '2027-01-13 16:00:00', 'remaining_days': 30}, 'new_balance': -35000}},
        'request': _req(41, 'accepted', months: 3, amount: 105000, pay: 'credit'),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'pending', months: 3, amount: 105000, pay: 'credit'))!);
      await tapKey(t, 'renew-exec');
      await tapKey(t, 'renew-exec-yes');
      expect(find.byKey(const ValueKey('renew-exec-partial')), findsOneWidget);
      body = await printAndArchive(t, fake);
      expect(body['amount'], 35000, reason: 'ما نُفّذ الآن: شهرٌ واحد');
      expect((body['payload'] as Map)['paymentType'], 'credit', reason: 'بالآجل ⇒ «غير نقدي»');
      final subQ = (body['payload'] as Map)['subscriber'] as Map;
      expect('${subQ['profileName']}'.replaceAll(RegExp('[\u2066-\u2069]'), ''), 'B-Economy');
      await settlePrint(t);
      await simDrain(t);
    });

    // «موعد التسديد» (١٤ ديسمبر — المالك: «لازم نكمل كلشي حبي»): طلبٌ «بالآجل» يُفعَّل ديناً ⇒ موعده تحت الفحص كنافذة التجديد،
    // وسطره بالتأكيد، ويُضبط بعد «تمّ» وحده بالاختيار (server/debtCutoff dueSet — الشكل نفسه).
    Map<String, dynamic> dueInfo() => {
          'success': true,
          'supported': true,
          'data': {'sub': '41', 'exempt': false, 'mode': 'disable', 'days': 7, 'presets': [3, 7, 14], 'max_days': 90, 'remind_times': 3,
            'remind_gap_days': 3, 'due_hour': 12, 'today': '2026-12-14', 'item': null, 'can_set': true, 'can_disable': true},
        };
    Map<String, dynamic> dueItem() => {
          'id': 9, 'idx': '41', 'username': 'g4@popq3', 'name': 'حسين فرحان', 'run_at': DateTime.utc(2026, 12, 17, 9).millisecondsSinceEpoch,
          'warn': true, 'status': 'pending', 'debt': 35000, 'done_at': null, 'message': null, 'created_by': 'admin@m', 'mode': 'disable',
          'source': 'due', 'due_at': DateTime.utc(2026, 12, 17, 9).millisecondsSinceEpoch, 'reminds': 0,
        };

    testWidgets('«بالآجل»: «موعد التسديد» تحت الفحص بالاقتراح، سطره بالتأكيد، ويُضبط بعد «تمّ» وحده بالاختيار', (t) async {
      server.reply('GET', '/api/v2/debt-cutoff/due/sub', 200, dueInfo());
      server.reply('POST', '/api/v2/debt-cutoff/due', 200, {'success': true, 'marked': true, 'item': dueItem()});
      server.reply('GET', pre, 200, {'success': true, 'check': _chk(payType: 'non-cash', via: 'cash', lines: _okLines)});
      server.reply('POST', exe, 200, {
        'success': true,
        'message': 'فُعّل وأُبلغ المشترك',
        'result': {'status': 'applied', 'done': 1, 'months': 1, 'message': 'فُعّل وأُبلغ المشترك'},
        'request': _req(41, 'done', doneSource: 'executed', pay: 'credit'),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'pending', pay: 'credit'))!);
      expect(server.calls('GET', '/api/v2/debt-cutoff/due/sub').single.queryParameters, {'idx': '41', 'username': 'g4@popq3'});
      expect(find.byKey(const ValueKey('renew-exec-due')), findsOneWidget);
      expect(find.text('الاثنين 2026/12/21'), findsNothing, reason: '«بلا موعد» افتراضيّاً — اختياريّ');
      expect(find.byKey(const ValueKey('debt-due-mode')), findsNothing);
      await tapKey(t, 'debt-due-preset-3');
      expect(find.text('الخميس 2026/12/17'), findsOneWidget);
      await tapKey(t, 'renew-exec');
      expect(find.descendant(of: find.byKey(const ValueKey('renew-exec-confirm')), matching: find.text('الخميس 2026/12/17 · يُوقَف')), findsOneWidget);
      expect(server.calls('POST', '/api/v2/debt-cutoff/due'), isEmpty, reason: 'لا شيء قبل «نعم»');
      await tapKey(t, 'renew-exec-yes');
      expect(server.calls('POST', exe), hasLength(1));
      expect(server.bodies('POST', '/api/v2/debt-cutoff/due'), [
        {'idx': '41', 'username': 'g4@popq3', 'due_date': '2026-12-17', 'mode': 'disable', 'name': 'حسين فرحان'},
      ]);
      expect(find.byKey(const ValueKey('renew-exec-done')), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-exec-due-follow')), findsNothing);
      await simDrain(t);
    });

    testWidgets('«بالآجل» بلا موعد (الافتراضيّ — اختياريّ): لا سطر «موعد التسديد» بالتأكيد ولا ضبط بعد «تمّ»', (t) async {
      server.reply('GET', '/api/v2/debt-cutoff/due/sub', 200, dueInfo());
      server.reply('POST', '/api/v2/debt-cutoff/due', 200, {'success': true, 'marked': true, 'item': dueItem()});
      server.reply('GET', pre, 200, {'success': true, 'check': _chk(payType: 'non-cash', via: 'cash', lines: _okLines)});
      server.reply('POST', exe, 200, {
        'success': true,
        'message': 'فُعّل وأُبلغ المشترك',
        'result': {'status': 'applied', 'done': 1, 'months': 1, 'message': 'فُعّل وأُبلغ المشترك'},
        'request': _req(41, 'done', doneSource: 'executed', pay: 'credit'),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'pending', pay: 'credit'))!);
      expect(find.byKey(const ValueKey('renew-exec-due')), findsOneWidget);
      expect(find.byKey(const ValueKey('debt-due-none')), findsOneWidget);
      await tapKey(t, 'renew-exec');
      expect(find.descendant(of: find.byKey(const ValueKey('renew-exec-confirm')), matching: find.text('موعد التسديد')), findsNothing);
      await tapKey(t, 'renew-exec-yes');
      expect(server.calls('POST', exe), hasLength(1));
      expect(server.calls('POST', '/api/v2/debt-cutoff/due'), isEmpty, reason: 'بلا موعد ⇒ لا ضبط');
      expect(find.byKey(const ValueKey('renew-exec-done')), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-exec-due-follow')), findsNothing);
      await simDrain(t);
    });

    testWidgets('«بالآجل» + «الوصل»: موعد التسديد الذي حُفظ بحمولة الأرشيف (dueDate) — بند 36', (t) async {
      final fake = await receiptHarness();
      server.reply('GET', '/api/v2/receipt-settings', 200, {'success': true, 'data': {'shop_name': 'مكتب النجف', 'show_qr': 0, 'auto_print': 0}});
      server.reply('POST', '/api/printed-receipts', 200, {'success': true, 'receipt_no': 33});
      server.reply('GET', '/api/v2/debt-cutoff/due/sub', 200, dueInfo());
      server.reply('POST', '/api/v2/debt-cutoff/due', 200, {'success': true, 'marked': true, 'item': dueItem()});
      server.reply('GET', pre, 200, {'success': true, 'check': _chk(payType: 'non-cash', via: 'cash', lines: _okLines)});
      server.reply('POST', exe, 200, {
        'success': true,
        'message': 'فُعّل وأُبلغ المشترك',
        'result': {'status': 'applied', 'done': 1, 'months': 1, 'message': 'فُعّل وأُبلغ المشترك',
          'facts': {'updated': {'expiration': '2027-01-13 16:00:00', 'remaining_days': 30}, 'new_balance': -35000}},
        'request': _req(41, 'done', doneSource: 'executed', pay: 'credit'),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'pending', pay: 'credit'))!);
      await tapKey(t, 'debt-due-preset-3');
      await tapKey(t, 'renew-exec');
      await tapKey(t, 'renew-exec-yes');
      expect(server.bodies('POST', '/api/v2/debt-cutoff/due').single['due_date'], '2026-12-17');
      final body = await printAndArchive(t, fake);
      expect((body['payload'] as Map)['dueDate'], '2026-12-17', reason: 'ما حُفظ وحده يُطبع');
      expect((body['payload'] as Map)['paymentType'], 'credit');
      await settlePrint(t);
      await simDrain(t);
    });

    testWidgets('«بالآجل» ولم يُنفَّذ ⇒ لا «موعد التسديد»؛ وطلبٌ نقديّ (بحوالة) ⇒ لا سؤال ولا قسم', (t) async {
      server.reply('GET', '/api/v2/debt-cutoff/due/sub', 200, dueInfo());
      server.reply('POST', '/api/v2/debt-cutoff/due', 200, {'success': true, 'marked': true, 'item': dueItem()});
      server.reply('GET', pre, 200, {'success': true, 'check': _chk(payType: 'non-cash', via: 'cash', lines: _okLines)});
      server.reply('POST', exe, 409, {
        'success': false,
        'code': 'SAS_REJECTED',
        'message': 'رصيدك في الساس لا يكفي — لم يُخصم شيء',
        'result': {'status': 'failed', 'code': 'SAS_REJECTED', 'message': 'رصيدك في الساس لا يكفي — لم يُخصم شيء'},
        'request': _req(41, 'pending', pay: 'credit'),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'pending', pay: 'credit'))!);
      expect(find.byKey(const ValueKey('renew-exec-due')), findsOneWidget);
      await tapKey(t, 'renew-exec');
      await tapKey(t, 'renew-exec-yes');
      expect(find.byKey(const ValueKey('renew-exec-failed')), findsOneWidget);
      expect(server.calls('POST', '/api/v2/debt-cutoff/due'), isEmpty, reason: 'لم يُنفَّذ ⇒ لا موعد');
      await simDrain(t);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
      server.reply('GET', pre, 200, {'success': true, 'check': _chk(lines: _okLines)});
      final before = server.calls('GET', '/api/v2/debt-cutoff/due/sub').length;
      await open(t, RenewRequest.fromJson(_req(41, 'pending'))!);
      expect(find.byKey(const ValueKey('renew-exec-check')), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-exec-due')), findsNothing, reason: 'نقدي ⇒ لا قسم');
      expect(server.calls('GET', '/api/v2/debt-cutoff/due/sub'), hasLength(before), reason: 'ولا سؤال');
      await simDrain(t);
    });

    testWidgets('بلا سعرٍ معروف (لا بالفحص ولا بالطلب) ⇒ لا «الوصل» بعد التمام (لا «0» على وصل)', (t) async {
      server.reply('GET', pre, 200, {'success': true, 'check': _chk(lines: _okLines)..['price'] = null});
      server.reply('POST', exe, 200, {
        'success': true,
        'message': 'فُعّل وأُبلغ المشترك',
        'result': {'status': 'applied', 'done': 1, 'months': 1},
        'request': _req(41, 'done', doneSource: 'executed')..['unit_price'] = null,
      });
      await open(t, RenewRequest.fromJson(_req(41, 'pending')..['unit_price'] = null)!);
      await tapKey(t, 'renew-exec');
      await tapKey(t, 'renew-exec-yes');
      expect(find.byKey(const ValueKey('renew-exec-done')), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-exec-receipt')), findsNothing);
      await simDrain(t);
    });

    testWidgets('الرصيد لا يكفي وكارتٌ متوفّر ⇒ «تفعيل الآن بالكارت» وسطر الكارت بالتأكيد', (t) async {
      server.reply('GET', pre, 200, {
        'success': true,
        'check': _chk(method: 'card', balance: 20000, cards: 3, lines: [
          ['warn', 'الرصيد ${_q('IQD 20,000')} لا يكفي — تحتاج ${_q('IQD 30,000')}'],
          ['ok', 'يُفعَّل بكارت ${_q('B-Economy')} من مخزونك — متوفّر 3'],
        ]),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'pending'))!);
      expect(find.text('تفعيل الآن بالكارت'), findsOneWidget);
      expect(simText('الرصيد IQD 20,000 لا يكفي — تحتاج IQD 30,000'), findsOneWidget);
      await tapKey(t, 'renew-exec');
      expect(find.text('كارتٌ من مخزونك — متوفّر 3'), findsOneWidget);
      await t.tap(find.text('رجوع'));
      await t.pumpAndSettle();
      expect(server.calls('POST', exe), isEmpty, reason: '«رجوع» لا ينفّذ');
      await simDrain(t);
    });

    testWidgets('لا رصيد ولا كارت ⇒ «تفعيل رغم ذلك» وforce صريح؛ رفض الساس ⇒ «لم يُنفَّذ» بسببه وفحصٌ جديد تحته', (t) async {
      var n = 0;
      server.on('GET', pre, (_) {
        n++;
        return SimReply(200, {
          'success': true,
          'check': _chk(force: true, balance: 20000, lines: [
            ['warn', 'الرصيد ${_q('IQD 20,000')} لا يكفي — تحتاج ${_q('IQD 30,000')}'],
            ['info', 'إن كان حسابك بالآجل فالساس يقرّر — إن رفض فلا يُخصم شيء'],
          ]),
        });
      });
      server.reply('POST', exe, 409, {
        'success': false,
        'code': 'SAS_REJECTED',
        'message': 'رصيدك في الساس لا يكفي — لم يُخصم شيء',
        'result': {'status': 'failed', 'code': 'SAS_REJECTED', 'message': 'رصيدك في الساس لا يكفي — لم يُخصم شيء'},
        'request': _req(41, 'pending'),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'pending'))!);
      expect(find.text('تفعيل رغم ذلك'), findsOneWidget);
      await tapKey(t, 'renew-exec');
      expect(find.text('نعم، فعّل رغم ذلك'), findsOneWidget);
      expect(find.text('الرصيد لا يكفي حسب الفحص — إن رفضه الساس فلا يُخصم شيء.'), findsOneWidget);
      expect(simText('IQD 30,000 — رصيدك IQD 20,000 لا يكفي'), findsOneWidget);
      await tapKey(t, 'renew-exec-yes');
      expect(server.bodies('POST', exe).single['force'], isTrue);
      expect(find.byKey(const ValueKey('renew-exec-failed')), findsOneWidget);
      expect(find.text('رصيدك في الساس لا يكفي — لم يُخصم شيء'), findsWidgets);
      expect(n, 2, reason: 'لم يُنفَّذ ⇒ فحصٌ جديد');
      expect(find.byKey(const ValueKey('renew-exec')), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('تغيّر الفحص بين النظر والضغط ⇒ لا تنفيذ، السطور الجديدة مكانها والزرّ باقٍ', (t) async {
      server.reply('GET', pre, 200, {'success': true, 'check': _chk(lines: _okLines)});
      server.reply('POST', exe, 409, {
        'success': false,
        'code': 'PRECHECK_CHANGED',
        'message': 'تغيّر شيءٌ منذ الفحص — راجع السطور الجديدة ثمّ أكّد. لم يُنفَّذ شيء',
        'check': _chk(method: 'card', balance: 1000, cards: 2, lines: [
          ['ok', 'يُفعَّل بكارت ${_q('B-Economy')} من مخزونك — متوفّر 2'],
        ]),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'pending'))!);
      await tapKey(t, 'renew-exec');
      await tapKey(t, 'renew-exec-yes');
      expect(find.text('تغيّر شيءٌ منذ الفحص — راجع السطور الجديدة ثمّ أكّد. لم يُنفَّذ شيء'), findsOneWidget);
      expect(simText('يُفعَّل بكارت B-Economy من مخزونك — متوفّر 2'), findsOneWidget);
      expect(find.text('تفعيل الآن بالكارت'), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-exec-done')), findsNothing);
      await simDrain(t);
    });

    testWidgets('لا ردّ (مهلة) ⇒ «لم يتأكّد التفعيل» و«صفحة المشترك» أوّلاً بلا إعادة تلقائيّة؛ «أعد الفحص» يقول الخادم الحال', (t) async {
      var blocked = false;
      server.on('GET', pre, (_) => SimReply(200, {
            'success': true,
            'check': blocked
                ? _chk(blocked: {'code': 'EXEC_UNKNOWN', 'message': 'لم يتأكّد تنفيذٌ سابق — افتح صفحة المشترك وتأكّد قبل أيّ إعادة؛ إن تمّ فاضغط «فعّلته بنفسي»'})
                : _chk(lines: _okLines),
          }));
      server.on('POST', exe, simTimeout);
      final before = SubscriberEvents.dataChanged.value;
      await open(t, RenewRequest.fromJson(_req(41, 'pending'))!);
      await tapKey(t, 'renew-exec');
      await tapKey(t, 'renew-exec-yes');
      expect(find.byKey(const ValueKey('renew-exec-unknown')), findsOneWidget);
      expect(find.text('لم يتأكّد التفعيل'), findsOneWidget);
      expect(find.text('تعذّر التأكّد من النتيجة — افتح صفحة المشترك وتأكّد قبل أيّ إعادة'), findsOneWidget);
      expect(find.text('افتح صفحة المشترك وتأكّد من تاريخ الانتهاء قبل أيّ إعادة — حتى لا يُخصم مرّتين'), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-exec')), findsNothing, reason: 'لا زرّ تنفيذٍ ثانٍ قبل التأكّد');
      expect(find.byKey(const ValueKey('renew-exec-open-subscriber')), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-open-subscriber')), findsNothing, reason: 'لا مرّتين');
      expect(find.text('فعّلته بنفسي'), findsOneWidget);
      expect(server.calls('GET', pre), hasLength(1), reason: 'لا فحص تلقائيّ بعد «لم يتأكّد»');
      expect(SubscriberEvents.dataChanged.value, greaterThan(before), reason: 'ربّما تغيّر ⇒ القوائم من جديد');
      blocked = true;
      await tapKey(t, 'renew-exec-recheck');
      expect(server.calls('GET', pre), hasLength(2));
      expect(find.byKey(const ValueKey('renew-exec-unknown')), findsNothing);
      expect(find.byKey(const ValueKey('renew-exec-blocked')), findsOneWidget);
      expect(find.textContaining('لم يتأكّد تنفيذٌ سابق'), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-exec')), findsNothing);
      await simDrain(t);
    });

    testWidgets('ردّ 5xx ⇒ «لم يتأكّد» لا «فشل»', (t) async {
      server.reply('POST', exe, 502, {'success': false, 'message': 'Bad gateway'});
      final r = await t.runAsync(() => RenewRequestsApi.execute(41, {'method': 'credit'}));
      expect([r!.ok, r.code, r.result?.status], [false, 'EXEC_UNSURE', 'unknown']);
      server.reply('POST', exe, 200, {'weird': true});
      final r2 = await t.runAsync(() => RenewRequestsApi.execute(41, {'method': 'credit'}));
      expect([r2!.ok, r2.result?.status], [false, 'unknown'], reason: 'ردٌّ بلا نتيجةٍ ولا رمز ⇒ لا نحكم');
      server.reply('POST', exe, 409, {'success': false, 'code': 'EXEC_BUSY', 'message': 'يُنفَّذ الآن — انتظر نتيجته'});
      final r3 = await t.runAsync(() => RenewRequestsApi.execute(41, {'method': 'credit'}));
      expect([r3!.ok, r3.code, r3.result], [false, 'EXEC_BUSY', null]);
    });

    testWidgets('عدّة أشهر جزئيّاً ⇒ «نُفّذ جزءٌ من الطلب» برسالة الخادم، الطلب مقبول، «فعّلته بنفسي» و«رفض» وحدهما', (t) async {
      server.reply('GET', pre, 200, {'success': true, 'check': _chk(remaining: 3, need: 90000, lines: _okLines)});
      server.reply('POST', exe, 200, {
        'success': true,
        'code': 'EXEC_PARTIAL',
        'message': 'فُعّل 1 من 3 — كان منتهياً فلا نعرف أيجمع ساسك الأشهر؛ فعّل الباقي عند انتهاء هذا الشهر من صفحة المشترك',
        'result': {'status': 'partial', 'code': 'EXEC_PARTIAL', 'done': 1, 'months': 3},
        'request': _req(41, 'accepted', months: 3, amount: 105000),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'pending', months: 3, amount: 105000))!);
      await tapKey(t, 'renew-exec');
      expect(simText('IQD 105,000 (IQD 35,000 للشهر)'), findsOneWidget);
      expect(find.text('شهرٌ بعد شهر — ويقف إن لم يتقدّم الانتهاء.'), findsOneWidget);
      await tapKey(t, 'renew-exec-yes');
      expect(find.byKey(const ValueKey('renew-exec-partial')), findsOneWidget);
      expect(find.textContaining('فُعّل 1 من 3'), findsOneWidget);
      expect(find.text('مقبول'), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-exec')), findsNothing);
      expect(find.byKey(const ValueKey('renew-accept')), findsNothing);
      expect(find.text('فعّلته بنفسي'), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-reject')), findsOneWidget);
      expect(find.textContaining('جدّد اشتراكه من صفحة المشترك'), findsNothing, reason: 'لا ملاحظتان متعارضتان');
      await simDrain(t);
    });

    testWidgets('محجوب (باقةٌ أخرى) ⇒ سببه و«أعد الفحص»، والأزرار كما كانت («قبول») مع «فعّلته بنفسي»', (t) async {
      server.reply('GET', pre, 200, {
        'success': true,
        'check': _chk(blocked: {'code': 'EXEC_PACKAGE_CHANGE', 'message': 'يطلب باقةً أخرى (${_q('Gold')}) — غيّر باقته وفعّله من نافذة التفعيل'}),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'pending'))!);
      expect(find.byKey(const ValueKey('renew-exec-blocked')), findsOneWidget);
      expect(simText('يطلب باقةً أخرى (Gold) — غيّر باقته وفعّله من نافذة التفعيل'), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-exec-recheck')), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-exec')), findsNothing);
      expect(find.byKey(const ValueKey('renew-accept')), findsOneWidget);
      expect(find.text('فعّلته بنفسي'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('الباقي قرب الانتهاء (طلبٌ مقبولٌ نُفّذ بعضه) ⇒ سببه وتاريخه، بلا ملاحظة «جدّد من صفحة المشترك» المعارضة', (t) async {
      server.reply('GET', pre, 200, {
        'success': true,
        'check': _chk(blocked: {'code': 'EXEC_PARTIAL_WAIT', 'message': 'نُفّذ 1 من 3 — الباقي يُفعَّل قرب انتهاء الشهر الحاليّ (ينتهي ${_q('12/01/2027')})؛ يعود الزرّ قبلها بثلاثة أيّام'}),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'accepted', months: 3, amount: 105000))!);
      expect(find.byKey(const ValueKey('renew-exec-blocked')), findsOneWidget);
      expect(simText('نُفّذ 1 من 3 — الباقي يُفعَّل قرب انتهاء الشهر الحاليّ (ينتهي 12/01/2027)؛ يعود الزرّ قبلها بثلاثة أيّام'), findsOneWidget);
      expect(find.textContaining('جدّد اشتراكه من صفحة المشترك'), findsNothing);
      expect(find.byKey(const ValueKey('renew-exec')), findsNothing);
      expect(find.byKey(const ValueKey('renew-accept')), findsNothing);
      expect(find.text('فعّلته بنفسي'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('التسديد ⇒ «فحص قبل التسديد» و«تسديد الآن» وتأكيده بالدين الباقي و«سدّدته بنفسي»', (t) async {
      server.reply('GET', pre, 200, {
        'success': true,
        'check': _chk(kind: 'debt', amount: 25000, debtNow: 40000, via: 'zaincash', lines: [
          ['ok', 'دينه الآن ${_q('IQD 40,000')} — يبقى عليه ${_q('IQD 15,000')} بعد التسديد'],
          ['ok', 'يُسجَّل تسديداً بطريقة زين كاش — في «الحوالات» لا الصندوق'],
        ]),
      });
      server.reply('POST', exe, 200, {
        'success': true,
        'message': 'سُدِّد ${_q('IQD 25,000')} وأُبلغ المشترك',
        'result': {'status': 'applied', 'paid': 25000},
        'request': _req(41, 'done', debt: true, amount: 25000, pay: 'zaincash', doneSource: 'executed'),
      });
      await open(t, RenewRequest.fromJson(_req(41, 'pending', debt: true, amount: 25000, pay: 'zaincash'))!);
      expect(find.text('طلب تسديد دين'), findsOneWidget);
      expect(find.text('راجع صورة التحويل ثمّ سدّد — يُبلَّغ المشترك فوراً'), findsOneWidget);
      expect(find.text('فحص قبل التسديد'), findsOneWidget);
      expect(find.text('تسديد الآن'), findsOneWidget);
      expect(find.text('سدّدته بنفسي'), findsOneWidget);
      await tapKey(t, 'renew-exec');
      expect(find.text('تسديد دين حسين فرحان الآن؟'), findsOneWidget);
      expect(simText('IQD 40,000 — يبقى IQD 15,000'), findsOneWidget);
      expect(find.text('تسديد — زين كاش (بالحوالات)'), findsOneWidget);
      expect(find.text('نعم، سدّد الآن'), findsOneWidget);
      await tapKey(t, 'renew-exec-yes');
      expect(server.bodies('POST', exe).single['expect'], {'method': 'pay', 'amount': 25000, 'pay_all': false, 'via': 'zaincash'});
      expect(simText('سُدِّد IQD 25,000 وأُبلغ المشترك'), findsWidgets);
      expect(find.text('سُجّل: تسديد — زين كاش (بالحوالات)'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('غير مفتوحةٍ لصفحته (EXEC_OFF بعد الإعداد) أو بلا exec أو طلب شركةٍ أخرى ⇒ كما كان حرفاً', (t) async {
      server.reply('GET', pre, 409, {'success': false, 'code': 'EXEC_OFF', 'message': 'التنفيذ من الطلب غير مفتوحٍ لصفحتك بعد — لم يُنفَّذ شيء'});
      await open(t, RenewRequest.fromJson(_req(41, 'pending'))!);
      expect(server.calls('GET', pre), hasLength(1));
      expect(find.byKey(const ValueKey('renew-exec-error')), findsNothing);
      expect(find.byKey(const ValueKey('renew-accept')), findsOneWidget);
      expect(find.text('تمّ التفعيل'), findsOneWidget);
      await simDrain(t);
      // بلا exec بالإعداد: لا فحص أصلاً
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
      await open(t, RenewRequest.fromJson(_req(41, 'pending'))!, exec: false);
      expect(server.calls('GET', pre), hasLength(1));
      expect(find.text('راجع صورة التحويل ثمّ اقبل — يُبلَّغ المشترك فوراً'), findsOneWidget);
      expect(find.text('تمّ التفعيل'), findsOneWidget);
      await simDrain(t);
      // «كل الشركات»: طلب شركةٍ غير المفتوحة ⇒ لا فحص (التنفيذ للمفتوحة وحدها)
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
      await open(t, RenewRequest.fromJson(_req(41, 'pending'))!, companyKey: 'c0000000000e1');
      expect(server.calls('GET', pre), hasLength(1));
      expect(find.text('تمّ التفعيل'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('تعذّر الفحص (شبكة) ⇒ رسالته و«أعد الفحص»؛ والأزرار كما كانت', (t) async {
      var fail = true;
      server.on('GET', pre, (o) => fail ? simTimeout(o) : SimReply(200, {'success': true, 'check': _chk(lines: _okLines)}));
      await open(t, RenewRequest.fromJson(_req(41, 'pending'))!);
      expect(find.byKey(const ValueKey('renew-exec-error')), findsOneWidget);
      expect(find.text('تعذّر الفحص الآن — تأكّد من الاتصال وأعد المحاولة'), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-accept')), findsOneWidget);
      fail = false;
      await tapKey(t, 'renew-exec-recheck');
      expect(find.byKey(const ValueKey('renew-exec-error')), findsNothing);
      expect(find.text('تفعيل الآن'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('موظّفٌ بلا «تفعيل مشترك» ⇒ الزرّ مقفلٌ بمكانه يقول السبب ولا ينفّذ؛ ومعها ⇒ «تفعيل الآن»', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: {'renew_requests.use': true, 'subscribers.pay_debt': true});
      addTearDown(PermissionsService.debugReset);
      server.reply('GET', pre, 200, {'success': true, 'check': _chk(lines: _okLines)});
      await open(t, RenewRequest.fromJson(_req(41, 'pending'))!);
      expect(find.byKey(const ValueKey('renew-exec')), findsNothing);
      expect(find.byKey(const ValueKey('renew-exec-locked')), findsOneWidget);
      expect(find.text('تفعيل الآن'), findsOneWidget, reason: 'مقفلٌ بمكانه لا مخفيّ');
      await tapKey(t, 'renew-exec-locked');
      expect(find.text('ليس لديك صلاحيّة «تفعيل مشترك» — اطلبها من مديرك'), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-exec-confirm')), findsNothing);
      expect(server.calls('POST', exe), isEmpty);
      await simDrain(t);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
      PermissionsService.debugSet(isEmployee: true, permissions: {'renew_requests.use': true, 'subscribers.activate': true});
      await open(t, RenewRequest.fromJson(_req(41, 'pending'))!);
      expect(find.byKey(const ValueKey('renew-exec')), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-exec-locked')), findsNothing);
      await simDrain(t);
    });

    testWidgets('٣٢٠ بخطّ ×١.٢: اللوحة والأزرار والتأكيد بلا قصٍّ ولا فيض', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      server.reply('GET', pre, 200, {
        'success': true,
        'check': _chk(force: true, balance: 20000, lines: [
          ['warn', 'الرصيد ${_q('IQD 20,000')} لا يكفي — تحتاج ${_q('IQD 30,000')}'],
          ['warn', 'لا كارت ${_q('B-Economy')} في مخزونك'],
          ['info', 'إن كان حسابك بالآجل فالساس يقرّر — إن رفض فلا يُخصم شيء'],
        ]),
      });
      RenewRequestsState.debugSet(RenewSnapshot(access: RenewAccess.fromJson(_settings()), items: const [], pending: 1));
      final r = RenewRequest.fromJson(_req(41, 'pending'))!;
      await pumpSim(t, const SimVariant(320, dark: true), home: (_) => simLauncher((c) => showRenewRequestSheet(c, r)));
      await simOpen(t);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('تفعيل رغم ذلك'), findsOneWidget);
      // «فعّلته بنفسي» كاملةً لا «فعّلته بنف…» (يصغر ولا يُقصّ)
      expect(t.renderObject<RenderParagraph>(find.text('فعّلته بنفسي')).didExceedMaxLines, isFalse);
      expect(t.renderObject<RenderParagraph>(find.text('تفعيل رغم ذلك')).didExceedMaxLines, isFalse);
      await tapKey(t, 'renew-exec');
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('renew-exec-confirm')), findsOneWidget);
      await simDrain(t);
    });

    // «ملاحظة العمليّة» (١٩ ديسمبر — المالك: «… ان كان طلب من برا من بورتال، او ان كان انه تفعيل داخلي»): ملاحظتك على هذا التفعيل
    // تخرج `note` مع التنفيذ (وملاحظة المشترك من طلبه ينقلها الخادم وحده)؛ التسديد بلا خانة.
    group('ملاحظة العمليّة', () {
      void statusOn() =>
          server.reply('GET', '/api/v2/op-notes/status', 200, {'success': true, 'enabled': true, 'max': 300});
      Map<String, Object?> done({bool debt = false}) => {
            'success': true,
            'message': 'تمّ',
            'result': {'status': 'applied', 'done': 1, 'months': 1, 'message': 'تمّ'},
            'request': _req(41, 'done', debt: debt, doneSource: 'executed'),
          };

      testWidgets('التفعيل: الخانة قبل «تفعيل الآن»، والنصّ `note` بطلب التنفيذ', (t) async {
        statusOn();
        server.reply('GET', pre, 200, {'success': true, 'check': _chk(lines: _okLines), 'request': _req(41, 'pending')});
        server.reply('POST', exe, 200, done());
        await open(t, RenewRequest.fromJson(_req(41, 'pending'))!);
        expect(find.byKey(const ValueKey('op-note-field')), findsOneWidget);
        final field = find.descendant(of: find.byKey(const ValueKey('op-note-field')), matching: find.byType(TextField));
        await t.ensureVisible(field);
        await t.enterText(field, '  حوّل بزين كاش للرقم الثاني ');
        await t.pump();
        await tapKey(t, 'renew-exec');
        await tapKey(t, 'renew-exec-yes');
        final sent = server.bodies('POST', exe).single;
        expect(sent['note'], 'حوّل بزين كاش للرقم الثاني');
        expect(sent['expect'], isA<Map>(), reason: 'بقيّة الطلب كما كانت');
        await simDrain(t);
      });

      testWidgets('التفعيل بلا نصّ ⇒ لا حقل بالطلب', (t) async {
        statusOn();
        server.reply('GET', pre, 200, {'success': true, 'check': _chk(lines: _okLines), 'request': _req(41, 'pending')});
        server.reply('POST', exe, 200, done());
        await open(t, RenewRequest.fromJson(_req(41, 'pending'))!);
        await tapKey(t, 'renew-exec');
        await tapKey(t, 'renew-exec-yes');
        expect(server.bodies('POST', exe).single.containsKey('note'), isFalse);
        await simDrain(t);
      });

      testWidgets('تسديد الدين ⇒ لا خانة ولا حقل', (t) async {
        statusOn();
        server.reply('GET', pre, 200, {'success': true, 'check': _chk(kind: 'debt', amount: 25000, debtNow: 40000, via: 'zaincash', lines: _okLines)});
        server.reply('POST', exe, 200, done(debt: true));
        await open(t, RenewRequest.fromJson(_req(41, 'pending', debt: true, amount: 25000, pay: 'zaincash'))!);
        expect(find.byKey(const ValueKey('op-note-field')), findsNothing);
        await tapKey(t, 'renew-exec');
        await tapKey(t, 'renew-exec-yes');
        expect(server.bodies('POST', exe).single.containsKey('note'), isFalse);
        await simDrain(t);
      });

      testWidgets('خادمٌ أقدم (لا ردّ للحال) ⇒ لا خانة، والطلب كما كان', (t) async {
        server.reply('GET', pre, 200, {'success': true, 'check': _chk(lines: _okLines), 'request': _req(41, 'pending')});
        server.reply('POST', exe, 200, done());
        await open(t, RenewRequest.fromJson(_req(41, 'pending'))!);
        expect(find.byKey(const ValueKey('op-note-field')), findsNothing);
        await tapKey(t, 'renew-exec');
        await tapKey(t, 'renew-exec-yes');
        expect(server.bodies('POST', exe).single.containsKey('note'), isFalse);
        await simDrain(t);
      });
    });
  });
}
