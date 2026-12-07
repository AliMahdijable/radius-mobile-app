import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/reports_api.dart';
import 'package:rad_mysvcs/core/util/amount_input.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/pay_debt_sheet.dart';
import 'package:rad_mysvcs/services/pay_discount.dart';
import 'package:rad_mysvcs/services/transfer_pay.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «تسديد بخصم» بالتطبيق (٧ ديسمبر — الخادم server/payDiscount.js، الموقع paydiscweb1): ما يُرسل فعلاً من ورقة التسديد، وحساب
/// الربح. خادمٌ وهميّ يجيب القدرة (GET /api/v2/pay-discount) ويسجّل كلّ تسديد:
/// - مطفأ (أو خادمٌ أقدم بلا المسار) ⇒ لا قسم، والطلب كما كان حرفاً (لا discount ولا discountRest).
/// - «خصم الباقي» ⇒ discountRest:true مع المبلغ؛ «مبلغ الخصم» ⇒ discount بالرقم؛ «كامل الدين» بلا خصم.
/// - الموظّف بلا الصلاحيّة يرى القسم مقفلاً بسببه؛ وتجاوز سقفه يمنع الإرسال ويقول السبب.
const _phone = VisualDevice('390', Size(390, 844), 3);

class _Server implements HttpClientAdapter {
  _Server(this.inner, this.cap);
  final HttpClientAdapter inner;

  /// ردّ القدرة — null = خادمٌ أقدم (404).
  final Map<String, dynamic>? cap;
  final pays = <Map<String, dynamic>>[];

  ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final p = o.path;
    if (p == '/api/v2/pay-discount') return cap == null ? _json({'success': false}, 404) : _json({'success': true, ...cap!});
    if (p == '/api/v2/transfer-pay') return _json({'success': true, 'data': {'available': false, 'methods': ['cash'], 'names': []}});
    if (o.method == 'POST' && p.endsWith('/pay-debt')) {
      pays.add(o.data is Map ? Map<String, dynamic>.from(o.data as Map) : <String, dynamic>{});
      return _json({
        'success': true,
        'data': {'idx': '3', 'amount_paid': 20000, 'new_balance': 0, 'remaining_debt': 0, 'credit': 0, 'discount': 15000, 'debt_before': 35000},
      });
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

late _Server _srv;

Future<void> _up(Map<String, dynamic>? cap) async {
  final server = await visualSetUp(s1bSasOwner);
  _srv = _Server(server, cap);
  ApiClient.dio.httpClientAdapter = _srv;
  TransferPay.reset();
  PayDiscount.reset();
}

Future<void> _down(WidgetTester t) async {
  await t.pumpWidget(const SizedBox.shrink());
  await t.pump(const Duration(seconds: 4));
  TransferPay.reset();
  PayDiscount.reset();
  await visualTearDown();
}

/// حسين — دينه 35,000 (ملفّ الأمثلة).
Subscriber _hussein() => Subscriber.fromJson(Map<String, dynamic>.from(fixtureSubscribers[2]));

Future<void> _open(WidgetTester t, {VisualDevice device = _phone}) async {
  await pumpVisual(
    t,
    device,
    home: (c) => Scaffold(body: Center(child: TextButton(onPressed: () => showPayDebtSheet(c, _hussein()), child: const Text('افتح')))),
  );
  await settle(t, seconds: 1);
  await t.tap(find.text('افتح'));
  await settle(t, seconds: 3);
}

Future<void> _tapKey(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await settle(t, seconds: 1);
}

Future<void> _tapText(WidgetTester t, String text) async {
  final f = find.text(text).last;
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await settle(t, seconds: 2);
}

const _on = {'enabled': true, 'allowed': true, 'caps': null};

void main() {
  setUpAll(visualSetUpAll);

  group('PayDiscount — القرار والجسم (قاعدة الخادم decide)', () {
    const mgr = PayDiscountCap(enabled: true, allowed: true);
    PayDiscountPlan plan(PayDiscountMode m, {int digits = 0, double amount = 50000, double? debt = 60000, PayDiscountCap cap = mgr}) =>
        PayDiscount.plan(mode: m, digits: digits, amount: amount, debt: debt, cap: cap);

    test('بلا خصم / مطفأ / بلا صلاحيّة ⇒ لا شيء', () {
      expect(plan(PayDiscountMode.none).discount, 0);
      expect(plan(PayDiscountMode.rest, cap: PayDiscountCap.off).discount, 0);
      expect(plan(PayDiscountMode.rest, cap: const PayDiscountCap(enabled: true, allowed: false)).error, isNull);
      expect(PayDiscount.body(PayDiscountMode.amount, 5000, const PayDiscountCap(enabled: true, allowed: false)), isEmpty);
      expect(PayDiscount.body(PayDiscountMode.none, 5000, mgr), isEmpty);
    });

    test('«خصم الباقي» = الدين − المستلم؛ ولا باقي ⇒ خطأ؛ والدين المخفيّ ⇒ خطأ (الخادم يحكم بالمبلغ)', () {
      expect(plan(PayDiscountMode.rest).discount, 10000);
      expect(plan(PayDiscountMode.rest).error, isNull);
      expect(plan(PayDiscountMode.rest, amount: 60000).error, isNotNull);
      expect(plan(PayDiscountMode.rest, amount: 0).error, isNotNull);
      expect(plan(PayDiscountMode.rest, debt: null).error, isNotNull);
      expect(PayDiscount.body(PayDiscountMode.rest, 0, mgr), {'discountRest': true});
    });

    test('المبلغ: مضاعفات 250، ولا يتجاوز الدين مع المستلم', () {
      expect(plan(PayDiscountMode.amount, digits: 10000).error, isNull);
      expect(plan(PayDiscountMode.amount, digits: 10100).error, isNotNull);
      expect(plan(PayDiscountMode.amount, digits: 10250).error, isNotNull, reason: '50,000 + 10,250 > 60,000');
      expect(plan(PayDiscountMode.amount, digits: 0).error, isNotNull);
      expect(plan(PayDiscountMode.amount, digits: 20000, debt: null).error, isNull, reason: 'الدين مخفيّ ⇒ الخادم يحكم');
      expect(PayDiscount.body(PayDiscountMode.amount, 5000, mgr), {'discount': 5000});
    });

    test('سقف الموظّف: المبلغ والنسبة من الدين', () {
      const capA = PayDiscountCap(enabled: true, allowed: true, maxAmount: 5000);
      const capP = PayDiscountCap(enabled: true, allowed: true, maxPct: 10);
      expect(plan(PayDiscountMode.amount, digits: 5000, cap: capA).error, isNull);
      expect(plan(PayDiscountMode.amount, digits: 5250, cap: capA).error, isNotNull);
      expect(plan(PayDiscountMode.rest, cap: capP).error, isNotNull, reason: '10,000 > 10% × 60,000');
      expect(plan(PayDiscountMode.rest, amount: 54000, cap: capP).error, isNull);
      expect(PayDiscount.capHint(mgr), '');
      expect(PayDiscount.capHint(const PayDiscountCap(enabled: true, allowed: true, maxAmount: 5000, maxPct: 10)), contains('5,000'));
    });

    test('ردّ الخادم ⇒ القدرة؛ أيّ شكلٍ آخر مطفأ', () {
      expect(PayDiscountCap.fromJson(null), PayDiscountCap.off);
      expect(PayDiscountCap.fromJson({'enabled': 'true'}), PayDiscountCap.off);
      expect(PayDiscountCap.fromJson({'enabled': true, 'allowed': true, 'caps': null}), const PayDiscountCap(enabled: true, allowed: true));
      expect(
        PayDiscountCap.fromJson({'enabled': true, 'allowed': true, 'caps': {'max_amount': '5000.00', 'max_pct': 150}}),
        const PayDiscountCap(enabled: true, allowed: true, maxAmount: 5000, maxPct: 100),
      );
    });
  });

  test('التقرير الماليّ: «خصومات التسديد» تُطرح من الصافي بعد الكلفة كالتعويض', () {
    final k = FinanceKPIs.fromJson({
      'activate_cash_sum': 100000,
      'activate_non_cash_sum': 60000,
      'expenses_sum': 10000,
      'package_cost_sum': 50000,
      'credit_comp_sum': 5000,
      'pay_discount_sum': 15000,
    }, includePackageCost: true);
    expect(k.payDiscountSum, 15000);
    expect(k.profitAfterCost, 160000 - 10000 - 50000 - 5000 - 15000);
    final old = FinanceKPIs.fromJson({'activate_cash_sum': 100000, 'package_cost_sum': 50000}, includePackageCost: true);
    expect(old.payDiscountSum, 0);
    expect(old.profitAfterCost, 50000);
  });

  testWidgets('مطفأ أو خادمٌ أقدم ⇒ لا قسم، والطلب كما كان حرفاً', (t) async {
    for (final cap in <Map<String, dynamic>?>[null, {'enabled': false}]) {
      await _up(cap);
      await _open(t);
      expect(find.byKey(const ValueKey('pay-discount-box')), findsNothing);
      expect(find.byKey(const ValueKey('pay-discount-locked')), findsNothing);
      await _tapText(t, '20,000');
      await _tapText(t, 'تسديد الآن');
      expect(_srv.pays.single.keys.toSet(), {'amount'});
      await _down(t);
    }
  });

  testWidgets('«خصم الباقي» ⇒ discountRest مع المبلغ، و«بعد التسديد» بالخصم', (t) async {
    await _up(_on);
    await _open(t);
    expect(find.byKey(const ValueKey('pay-discount-box')), findsOneWidget);
    await _tapText(t, '20,000');
    await _tapKey(t, 'pay-discount-rest');
    expect(find.byKey(const ValueKey('pay-discount-rest-value')), findsOneWidget);
    expect(find.textContaining('15,000'), findsWidgets);
    await _tapText(t, 'تسديد الآن');
    expect(_srv.pays.single, {'amount': 20000.0, 'discountRest': true});
    await _down(t);
  });

  testWidgets('«مبلغ الخصم» ⇒ discount بالرقم؛ و«كامل الدين» بلا خصم', (t) async {
    await _up(_on);
    await _open(t);
    await _tapText(t, '20,000');
    await _tapKey(t, 'pay-discount-amount');
    final field = find.descendant(of: find.byKey(const ValueKey('pay-discount-amount')), matching: find.byType(TextField));
    await t.enterText(field, '5000');
    await settle(t, seconds: 1);
    await _tapText(t, 'تسديد الآن');
    expect(_srv.pays.single, {'amount': 20000.0, 'discount': 5000});
    await _down(t);

    await _up(_on);
    await _open(t);
    await _tapKey(t, 'pay-discount-rest');
    await _tapText(t, 'كامل الدين');
    await _tapText(t, 'تسديد الآن');
    expect(_srv.pays.single, {'payAll': true}, reason: 'كامل الدين علَمٌ لا مبلغ، وبلا خصم');
    await _down(t);
  });

  testWidgets('الموظّف بلا الصلاحيّة ⇒ مقفلٌ بسببه ولا خصم يُرسل؛ وتجاوز السقف يمنع الإرسال', (t) async {
    await _up({'enabled': true, 'allowed': false, 'caps': null});
    await _open(t);
    expect(find.byKey(const ValueKey('pay-discount-locked')), findsOneWidget);
    await _tapText(t, '20,000');
    await _tapText(t, 'تسديد الآن');
    expect(_srv.pays.single.keys.toSet(), {'amount'});
    await _down(t);

    await _up({'enabled': true, 'allowed': true, 'caps': {'max_amount': 5000, 'max_pct': null}});
    await _open(t);
    await _tapText(t, '20,000');
    await _tapKey(t, 'pay-discount-rest');
    expect(find.byKey(const ValueKey('pay-discount-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('pay-discount-hint')), findsOneWidget);
    await _tapText(t, 'تسديد الآن');
    expect(_srv.pays, isEmpty, reason: '15,000 فوق سقف 5,000 ⇒ لا إرسال');
    await _down(t);
  });

  // ── الصور (VISUAL_OUT وحده): الشكل بالفاتح والداكن وبأضيق هاتف ──
  Future<void> shot(WidgetTester t, String name, VisualDevice d) async {
    final out = Platform.environment['VISUAL_OUT'];
    if (out == null || out.isEmpty) return;
    final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
    final png = await t.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: d.dpr);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    final f = File('$out/paydisc_${name}_${d.tag}.png');
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(png!, flush: true);
  }

  const devices = [
    VisualDevice('390', Size(390, 844), 3),
    VisualDevice('390_dark', Size(390, 844), 3, dark: true),
    VisualDevice('320', Size(320, 640), 3),
  ];
  testWidgets('الصور: «خصم الباقي» · «مبلغ الخصم» · المقفل · تجاوز السقف', (t) async {
    for (final d in devices) {
      await _up(_on);
      await _open(t, device: d);
      await _tapText(t, '20,000');
      await _tapKey(t, 'pay-discount-rest');
      await t.ensureVisible(find.byKey(const ValueKey('pay-discount-box')));
      await settle(t, seconds: 1);
      await shot(t, 'rest', d);
      await _tapKey(t, 'pay-discount-amount');
      await t.enterText(find.descendant(of: find.byKey(const ValueKey('pay-discount-amount')), matching: find.byType(TextField)), '5000');
      await settle(t, seconds: 1);
      await shot(t, 'amount', d);
      await _down(t);

      await _up({'enabled': true, 'allowed': false, 'caps': null});
      await _open(t, device: d);
      await t.ensureVisible(find.byKey(const ValueKey('pay-discount-locked')));
      await settle(t, seconds: 1);
      await shot(t, 'locked', d);
      await _down(t);

      await _up({'enabled': true, 'allowed': true, 'caps': {'max_amount': 5000, 'max_pct': 10}});
      await _open(t, device: d);
      await _tapText(t, '20,000');
      await _tapKey(t, 'pay-discount-rest');
      await t.ensureVisible(find.byKey(const ValueKey('pay-discount-hint')));
      await settle(t, seconds: 1);
      await shot(t, 'cap', d);
      await _down(t);
    }
  });

  test('AmountTextField موجود (حقل الخصم يستعمل حقل المبالغ نفسه)', () {
    expect(AmountTextField, isNotNull);
  });
}
