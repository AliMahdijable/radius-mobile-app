import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/employees_api.dart';
import 'package:rad_mysvcs/api/reports_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/util/amount_input.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/employees/sheets/employee_editor_sheet.dart';
import 'package:rad_mysvcs/screens/reports/v2/activations_view.dart';
import 'package:rad_mysvcs/screens/reports/v2/activity_log_view.dart';
import 'package:rad_mysvcs/screens/reports/v2/finance_view.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/services/quick_discount.dart';

import 'sim_el/sim_harness.dart';

/// «الخصم السريع» عند التفعيل (٢٠ ديسمبر ٢٠٢٦ — المالك: «من يفعل نقدي نقدر نسوي له خصم سريع … 5000 او مبلغ معين احنا نكتبه …
/// يسجل بالتقارير … بس بالحالات النقدية، والحالات بالتفعيل الجزئي كذلك … من ينطي [مبلغاً] قيمته اعلى من الاشتراك مو اقل»؛ الخادم
/// server/quickDiscount.js). نافذة التفعيل أمام خادمٍ وهميّ بعقد activation-data/activate الحقيقيّ:
///
/// - خادمٌ أقدم أو الميزة غير مفتوحة (لا `quick_discount`) ⇒ لا حقل، والطلب بلا `quickDiscount` كما كان حرفاً.
/// - نقديّ ⇒ الحقل بشرائحه؛ ضغطةٌ على مبلغ ⇒ «المبلغ المطلوب» بعده والأصليّ مشطوباً، ويُرسل `quickDiscount`.
/// - آجل ⇒ بلا حقل ولا إرسال. جزئيّ ⇒ يُقبل حين يغطّي المدفوع الاشتراك بعد الخصم؛ دونه خطأٌ تحت الحقل ولا إرسال.
/// - موظّفٌ بلا الصلاحيّة ⇒ مقفلٌ بسببه (لا مخفيّ)؛ وسقفه يحدّ الشرائح والمبلغ المكتوب.
/// - مع «زيادة الآجل» لا يجتمعان؛ 409 QUICK_DISCOUNT_OFF ⇒ لا تفعيل وتُعاد قراءة النافذة بلا الحقل.
/// - الأسعار مخفيّة عن الموظّف ⇒ لا حقل. والتقارير: «بعد خصم سريع X» تحت المبلغ و«خصومات سريعة» بسطر الماليّ.
/// - «كل الشركات»: صفّ شركةٍ غير المفتوحة ⇒ العرض من خادم شركته (activation-data بمفتاحها)، والخصم يخرج بمفتاحها ومرجع عرضها.
/// - محرّر الموظّف (للمدير وحين يحمل الكتالوج الصلاحيّة): «سقف الخصم السريع عند التفعيل» يُقرأ ويُحفظ؛ بلا الصلاحيّة بالكتالوج لا قسم ولا قراءة.
const _v = SimVariant(390, dark: false);
const _idx = '55';

Map<String, dynamic> _data({Map<String, dynamic>? quick, Map<String, dynamic>? fee, num balance = 0}) => {
      'success': true,
      'data': {
        'user_price': 46000,
        'price_after_discount': 46000,
        'profile_name': 'Family',
        'profile_id': 4,
        'profile_duration': '30',
        'current_balance': balance,
        'manager_balance': 0,
        if (quick != null) 'quick_discount': quick,
        if (fee != null) 'credit_fee': fee,
      },
    };

Map<String, dynamic> _quick({bool allowed = true, num? max}) => {'allowed': allowed, 'max_amount': max, 'step': 250};

const _kOpen = 'c0000000000a1';
const _kB = 'c0000000000b2';
const _quoteRef = 'r_QuOtEqUoTeQuOtEqUoTeQu';

Map<String, Object?> _companies() => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kOpen, 'code': 'supernet', 'username': 'owner', 'name': 'الشركة المفتوحة', 'provider': 'sas4', 'status': 'ok',
          'admin_id': '2', 'ns': 'supernet|owner', 'currency': 'IQD', 'color_index': 0},
        {'key': _kB, 'code': 'jt', 'username': 'admin@jt', 'name': 'الشركة الثانية', 'provider': 'sas4', 'status': 'ok',
          'admin_id': 'jt:6836', 'ns': 'jt|admin@jt', 'currency': 'IQD', 'color_index': 1},
      ],
    };

/// خادم المحاكاة + صدى مفتاح الشركة كالخادم الحقيقيّ، ومرجع العرض على قراءة نافذة التفعيل الموجَّهة.
class _Echo implements HttpClientAdapter {
  _Echo(this.inner);
  final SimServer inner;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final r = await inner.fetch(o, rs, cf);
    final key = o.headers['x-company-key'] as String?;
    if (key == null) return r;
    final extra = <String, List<String>>{
      'x-company-key': [key],
      if (o.method.toUpperCase() == 'GET' && o.uri.path.endsWith('/activation-data')) 'x-company-ref': [_quoteRef],
    };
    return ResponseBody(r.stream, r.statusCode, headers: {...r.headers, ...extra});
  }

  @override
  void close({bool force = false}) {}
}

PermissionsCatalog _catalog({bool withQuick = true}) => PermissionsCatalog.fromJson({
      'permissions': {
        'subscribers.view': {'category': 'subscribers', 'label': 'عرض المشتركين', 'default': true},
        'subscribers.activate': {'category': 'subscribers', 'label': 'تفعيل', 'default': true},
        if (withQuick)
          'subscribers.quick_discount': {
            'category': 'subscribers',
            'label': 'خصم سريع عند التفعيل النقديّ (بسقفٍ يحدّده المدير)',
            'default': false,
          },
      },
      'categories': {'subscribers': {'label': 'المشتركون'}},
      'defaults': {'subscribers.view': true, 'subscribers.activate': true, if (withQuick) 'subscribers.quick_discount': false},
      'presets': {},
    });

Employee _emp({bool quick = true}) => Employee.fromJson({
      'id': 7,
      'username': 'ahmed',
      'full_name': 'أحمد',
      'is_active': true,
      'permissions': {'subscribers.view': true, 'subscribers.activate': true, 'subscribers.quick_discount': quick},
    })!;

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'owner'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
  });

  tearDown(() {
    MergedMode.reset();
    CompanyRefs.reset();
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  Future<void> open(WidgetTester t, {String idx = _idx, String? companyKey}) async {
    final row = Subscriber.fromJson({'idx': idx, 'username': 'ali@net', 'firstname': 'علي', 'profile_id': 4, 'profile_name': 'Family'});
    final sub = companyKey == null ? row : row.withCompany(companyKey);
    await pumpSim(t, _v, home: (_) => Scaffold(
          body: Builder(builder: (c) => Center(child: TextButton(onPressed: () => showActivateSheet(c, sub), child: const Text('open')))),
        ));
    await t.tap(find.text('open'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester t, String text) async {
    final f = find.text(text);
    await t.ensureVisible(f.last);
    await t.pumpAndSettle();
    await t.tap(f.last);
    await t.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester t, String key) async {
    final f = find.byKey(ValueKey(key));
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  /// يكتب مبلغاً في حقل مبلغ (الجزئيّ أو «مبلغ آخر») — [at] ترتيبه بين حقول المبالغ الظاهرة.
  Future<void> typeAmount(WidgetTester t, String digits, {int at = 0}) async {
    final field = find.descendant(of: find.byType(AmountTextField).at(at), matching: find.byType(TextField));
    await t.ensureVisible(field);
    await t.pumpAndSettle();
    await t.enterText(field, digits);
    await t.pumpAndSettle();
  }

  Future<void> submit(WidgetTester t) async {
    await tapText(t, 'تجديد الآن');
  }

  Text textOf(WidgetTester t, String key) => t.widget<Text>(find.byKey(ValueKey(key)));

  List<Map<String, dynamic>> activations() => server.bodies('POST', '/api/v2/subscribers/$_idx/activate');

  const box = ValueKey('quick-discount-box');
  const locked = ValueKey('quick-discount-locked');

  // ─────────────── القاعدة (بلا واجهة) ───────────────

  test('القاعدة: نقديّ يُقبل؛ آجل بلا خصم؛ المضاعفات والسعر والسقف وزيادة الآجل والجزئيّ — كقاعدة الخادم', () {
    const q = QuickDiscountQuote(allowed: true);
    QuickDiscountState s(int d, {QuickDiscountQuote? quote = q, num price = 40000, QuickDiscountPay pay = QuickDiscountPay.cash, num partial = 0, num fee = 0}) =>
        QuickDiscount.state(quote: quote, digits: d, price: price, pay: pay, partial: partial, fee: fee);
    expect((s(5000).applied, s(5000).error), (5000, null), reason: 'مثال المالك: 40 والخصم 5');
    expect((s(0).applied, s(0).error), (0, null));
    expect((s(5000, quote: null).applied, s(5000, quote: null).error), (0, null), reason: 'الميزة غير معروضة');
    expect((s(5000, quote: const QuickDiscountQuote(allowed: false)).applied), 0, reason: 'موظّفٌ بلا الصلاحيّة');
    expect((s(5000, pay: QuickDiscountPay.debt).applied, s(5000, pay: QuickDiscountPay.debt).error), (0, null), reason: 'الآجل بلا خصمٍ ولا خطأ');
    expect(s(300).error, 'الخصم من مضاعفات 250');
    expect((s(40000).applied, s(40000).error), (0, 'الخصم يجب أن يكون أقلّ من سعر التفعيل (40,000)'));
    expect(s(45000).applied, 0);
    expect(s(39750).applied, 39750);
    expect(s(5000, price: 0).error, 'انتظر سعر التفعيل ثمّ اكتب الخصم');
    const capped = QuickDiscountQuote(allowed: true, maxAmount: 3000);
    expect((s(5000, quote: capped).applied, s(5000, quote: capped).error), (0, 'أقصى خصمٍ لك بالعمليّة 3,000'));
    expect(s(3000, quote: capped).applied, 3000);
    expect(s(5000, pay: QuickDiscountPay.partial, partial: 60000, fee: 3000).error, 'الخصم السريع لا يجتمع مع «زيادة الآجل» — أزل الزيادة أوّلاً');
    // الجزئيّ: يغطّي الاشتراك بعد الخصم (35,000) ⇒ يمضي والزائد لدينه السابق؛ دونه خطأ
    expect(s(5000, pay: QuickDiscountPay.partial, partial: 35000).applied, 5000);
    expect(s(5000, pay: QuickDiscountPay.partial, partial: 55000).applied, 5000);
    final short = s(5000, pay: QuickDiscountPay.partial, partial: 34750);
    expect((short.applied, short.error), (0, 'مع الدفع الجزئيّ يُقبل الخصم حين يغطّي المدفوع الاشتراك بعد الخصم (35,000)'));
  });

  test('العرض والشرائح والوصف: quick_discount من الخادم، والمبالغ الجاهزة دون السعر وضمن السقف، و«خصم سريع X» من الوصف', () {
    expect(QuickDiscountQuote.parse(null), isNull);
    expect(QuickDiscountQuote.parse('x'), isNull);
    final q = QuickDiscountQuote.parse({'allowed': true, 'max_amount': null, 'step': 250})!;
    expect((q.allowed, q.maxAmount, q.step), (true, null, 250));
    final e = QuickDiscountQuote.parse({'allowed': false, 'max_amount': '3000.00'})!;
    expect((e.allowed, e.maxAmount, e.step), (false, 3000, 250));
    expect(QuickDiscount.presets(q, 46000), [1000, 2000, 5000]);
    expect(QuickDiscount.presets(q, 5000), [1000, 2000], reason: 'دون السعر وحده');
    expect(QuickDiscount.presets(const QuickDiscountQuote(allowed: true, maxAmount: 2000), 46000), [1000, 2000]);
    expect(QuickDiscount.presets(q, 0), isEmpty);
    expect(QuickDiscount.ofDesc('تفعيل نقدي (خصم سريع 5000) - المستخدم: u | السعر: 35000 د.ع'), 5000);
    expect(QuickDiscount.ofDesc('تفعيل المشترك u — نقدي (سعر 35000 د.ع، خصم سريع 5,000)'), 5000);
    expect(QuickDiscount.ofDesc('تفعيل نقدي - المستخدم: u | السعر: 40000 د.ع'), 0);
    expect(QuickDiscount.ofDesc(null), 0);
    expect(QuickDiscount.note(5000), 'بعد خصم سريع 5,000');
    expect(QuickDiscount.note(0), isNull);
  });

  // ─────────────── نافذة التفعيل ───────────────

  testWidgets('خادمٌ أقدم (لا quick_discount): لا حقل، والطلب النقديّ بلا quickDiscount كما كان حرفاً', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data());
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true, 'data': {'new_balance': 0}});
    await open(t);
    await tapText(t, 'نقدي');
    expect(find.byKey(box), findsNothing);
    expect(find.byKey(locked), findsNothing);
    await submit(t);
    final b = activations().single;
    expect(b['paymentType'], 'cash');
    expect(b.containsKey('quickDiscount'), isFalse);
    await simDrain(t);
  });

  testWidgets('آجل (الافتراض): بلا حقل؛ نقديّ: الحقل، وضغطة «5,000» ⇒ المطلوب 41,000 والأصليّ مشطوب، ويُرسل quickDiscount = 5000', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(quick: _quick()));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {
      'success': true,
      'data': {'new_balance': 0, 'package_price': 41000, 'cash_paid': 41000, 'quick_discount': 5000, 'price_before_quick_discount': 46000},
    });
    await open(t);
    expect(find.byKey(box), findsNothing, reason: 'الآجل بلا خصمٍ سريع');
    await tapText(t, 'نقدي');
    expect(find.byKey(box), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-discount-total')), findsNothing, reason: 'بلا خصمٍ افتراضاً');
    expect(find.text('IQD 46,000'), findsWidgets);
    await tapKey(t, 'quick-discount-5000');
    expect(textOf(t, 'quick-discount-total').data, 'IQD 41,000');
    expect(find.text('IQD 41,000'), findsNWidgets(2), reason: 'بطاقة الباقة «المبلغ المطلوب» + سطر الصندوق');
    expect(find.text('46,000'), findsOneWidget, reason: 'سعر التفعيل قبل الخصم مشطوباً');
    await submit(t);
    final b = activations().single;
    expect((b['paymentType'], b['quickDiscount']), ('cash', 5000));
    expect(b.containsKey('creditFee'), isFalse);
    await simDrain(t);
  });

  testWidgets('«بلا خصم» بعد اختيار مبلغ، والرجوع للآجل: لا يُرسل quickDiscount', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(quick: _quick()));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true});
    await open(t);
    await tapText(t, 'نقدي');
    await tapKey(t, 'quick-discount-2000');
    expect(textOf(t, 'quick-discount-total').data, 'IQD 44,000');
    await tapKey(t, 'quick-discount-none');
    expect(find.byKey(const ValueKey('quick-discount-total')), findsNothing);
    await tapKey(t, 'quick-discount-1000');
    await tapText(t, 'دين');
    expect(find.byKey(box), findsNothing);
    await submit(t);
    final b = activations().single;
    expect(b['paymentType'], 'non-cash');
    expect(b.containsKey('quickDiscount'), isFalse, reason: 'الآجل لا يحمل خصماً ولو بقي المبلغ مختاراً');
    await simDrain(t);
  });

  testWidgets('«مبلغ آخر»: يُكتب؛ الأكبر من السعر وغير المضاعف خطأٌ تحت الحقل ولا إرسال؛ والصحيح يُرسل', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(quick: _quick()));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true, 'data': {'new_balance': 0, 'quick_discount': 3500}});
    await open(t);
    await tapText(t, 'نقدي');
    await tapKey(t, 'quick-discount-custom');
    await typeAmount(t, '46000');
    expect(textOf(t, 'quick-discount-error').data, 'الخصم يجب أن يكون أقلّ من سعر التفعيل (46,000)');
    await submit(t);
    expect(activations(), isEmpty, reason: 'خطأ الخصم يمنع الإرسال');
    await typeAmount(t, '3100');
    expect(textOf(t, 'quick-discount-error').data, 'الخصم من مضاعفات 250');
    await typeAmount(t, '3500');
    expect(find.byKey(const ValueKey('quick-discount-error')), findsNothing);
    expect(textOf(t, 'quick-discount-total').data, 'IQD 42,500');
    await submit(t);
    expect(activations().single['quickDiscount'], 3500);
    await simDrain(t);
  });

  testWidgets('جزئيّ: دون تغطية الاشتراك بعد الخصم خطأٌ ولا إرسال؛ ومع التغطية يُرسل والزائد لدينه السابق', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(quick: _quick(), balance: -20000));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true, 'data': {'new_balance': -11000, 'quick_discount': 5000}});
    await open(t);
    await tapText(t, 'جزئي');
    expect(find.byKey(box), findsOneWidget);
    await typeAmount(t, '30000');
    await tapKey(t, 'quick-discount-5000');
    expect(textOf(t, 'quick-discount-error').data, 'مع الدفع الجزئيّ يُقبل الخصم حين يغطّي المدفوع الاشتراك بعد الخصم (41,000)');
    await submit(t);
    expect(activations(), isEmpty);
    await typeAmount(t, '50000');
    expect(find.byKey(const ValueKey('quick-discount-error')), findsNothing);
    expect(textOf(t, 'quick-discount-total').data, 'IQD 41,000');
    // الدين بعده: −20,000 − 41,000 + 50,000 = −11,000
    expect(find.text('IQD 11,000'), findsOneWidget);
    await submit(t);
    final b = activations().single;
    expect((b['paymentType'], b['partialAmount'], b['quickDiscount']), ('partial-cash', 50000, 5000));
    await simDrain(t);
  });

  testWidgets('موظّفٌ بلا الصلاحيّة: مقفلٌ بسببه (لا مخفيّ) ولا شرائح ولا إرسال؛ وبسقفٍ 2,000: الشرائح ضمنه والمكتوب فوقه خطأ', (t) async {
    PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true, 'subscribers.activate': true});
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(quick: _quick(allowed: false)));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true});
    await open(t);
    await tapText(t, 'نقدي');
    expect(find.byKey(locked), findsOneWidget);
    expect(find.text('مقفل — اطلب صلاحيّته من مديرك'), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-discount-5000')), findsNothing);
    await submit(t);
    expect(activations().single.containsKey('quickDiscount'), isFalse);
    await simDrain(t);
  });

  testWidgets('سقف الموظّف 2,000: الشرائح ضمنه، وسطر السقف ظاهر، والمكتوب فوقه خطأٌ ولا إرسال', (t) async {
    PermissionsService.debugSet(
      isEmployee: true,
      permissions: const {'subscribers.view': true, 'subscribers.activate': true, 'subscribers.quick_discount': true},
    );
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(quick: _quick(max: 2000)));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true, 'data': {'new_balance': 0, 'quick_discount': 2000}});
    await open(t);
    await tapText(t, 'نقدي');
    expect(find.byKey(const ValueKey('quick-discount-1000')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-discount-2000')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-discount-5000')), findsNothing, reason: 'فوق السقف');
    expect(textOf(t, 'quick-discount-hint').data, contains('أقصاه لك IQD 2,000'));
    await tapKey(t, 'quick-discount-custom');
    await typeAmount(t, '3000');
    expect(textOf(t, 'quick-discount-error').data, 'أقصى خصمٍ لك بالعمليّة 2,000');
    await submit(t);
    expect(activations(), isEmpty);
    await tapKey(t, 'quick-discount-2000');
    await submit(t);
    expect(activations().single['quickDiscount'], 2000);
    await simDrain(t);
  });

  testWidgets('مع «زيادة الآجل» بالجزئيّ: لا يجتمعان — خطأٌ ولا إرسال؛ وبعد إزالة الزيادة يُرسل الخصم وcreditFee: 0', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(
          quick: _quick(),
          fee: {'amount': 3000, 'months': 1, 'total': 3000, 'can_waive': true},
        ));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true, 'data': {'new_balance': 0, 'quick_discount': 5000}});
    await open(t);
    await tapText(t, 'جزئي');
    await typeAmount(t, '60000');
    await tapKey(t, 'quick-discount-5000');
    expect(textOf(t, 'quick-discount-error').data, 'الخصم السريع لا يجتمع مع «زيادة الآجل» — أزل الزيادة أوّلاً');
    await submit(t);
    expect(activations(), isEmpty);
    await tapKey(t, 'credit-fee-waive');
    expect(find.byKey(const ValueKey('quick-discount-error')), findsNothing);
    await submit(t);
    final b = activations().single;
    expect((b['quickDiscount'], b['creditFee'], b['partialAmount']), (5000, 0, 60000));
    await simDrain(t);
  });

  testWidgets('الخادم يؤكّد الخصم بردّه ⇒ لا تنبيه؛ وخادمٌ يتجاهل الحقل (ردٌّ بلا quick_discount) ⇒ «لم يُسجَّل — بالسعر الكامل»', (t) async {
    const miss = 'الخصم السريع (5,000) لم يُسجَّل — سُجّل التفعيل بالسعر الكامل';
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(quick: _quick()));
    // ساس فور وايرث لنك يؤكّدان داخل data؛ الشركات المُضافة وفايبر اكس بأعلى الردّ — كلاهما يُقرأ
    for (final ok in [
      {'success': true, 'data': {'new_balance': 0, 'quick_discount': 5000}},
      {'success': true, 'amount': 41000, 'quick_discount': 5000},
    ]) {
      server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, ok);
      await open(t);
      await tapText(t, 'نقدي');
      await tapKey(t, 'quick-discount-5000');
      await submit(t);
      await t.pump(const Duration(seconds: 8));
      expect(find.text(miss), findsNothing, reason: '$ok');
      await simDrain(t);
    }
    // خادمٌ أُعيد لنسخةٍ أقدم والنافذة مفتوحة: يفعّل ويتجاهل الحقل
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true, 'data': {'new_balance': 0}});
    await open(t);
    await tapText(t, 'نقدي');
    await tapKey(t, 'quick-discount-5000');
    await submit(t);
    expect(activations().last['quickDiscount'], 5000);
    var seen = false;
    for (var i = 0; i < 40 && !seen; i++) {
      await t.pump(const Duration(milliseconds: 500));
      seen = find.text(miss).evaluate().isNotEmpty;
    }
    expect(seen, isTrue, reason: 'يُقال صراحةً بعد إشعار النجاح');
    expect(SubscribersApi.takeAppliedQuickDiscount(_idx), 0, reason: 'قُرئ مرّةً');
    await simDrain(t);
  });

  testWidgets('409 QUICK_DISCOUNT_OFF: لا تفعيل، تُعاد قراءة النافذة بلا الحقل، والضغطة التالية بلا خصم', (t) async {
    var reads = 0;
    server.on('GET', '/api/v2/subscribers/$_idx/activation-data', (_) {
      reads++;
      return SimReply(200, _data(quick: reads == 1 ? _quick() : null));
    });
    var posts = 0;
    server.on('POST', '/api/v2/subscribers/$_idx/activate', (_) {
      posts++;
      return posts == 1
          ? const SimReply(409, {'success': false, 'code': 'QUICK_DISCOUNT_OFF', 'message': '«الخصم السريع» غير مفعّل لحسابك بعد — لم يُفعَّل شيء'})
          : const SimReply(200, {'success': true});
    });
    await open(t);
    await tapText(t, 'نقدي');
    await tapKey(t, 'quick-discount-5000');
    await submit(t);
    expect(activations().single['quickDiscount'], 5000);
    expect(reads, 2, reason: 'أُعيدت قراءة النافذة');
    expect(find.textContaining('«الخصم السريع» غير مفعّل لحسابك بعد'), findsOneWidget);
    expect(find.byKey(box), findsNothing, reason: 'الخادم لم يعد يعرضه');
    await t.pump(const Duration(seconds: 6)); // الإشعار يغطّي الزرّ حتى يختفي
    await t.pumpAndSettle();
    await submit(t);
    expect(activations().last.containsKey('quickDiscount'), isFalse);
    await simDrain(t);
  });

  testWidgets('الأسعار مخفيّة عن الموظّف: لا حقل ولا إرسال (الخصم من السعر المخفيّ)', (t) async {
    PermissionsService.debugSet(
      isEmployee: true,
      permissions: const {'subscribers.view': true, 'subscribers.activate': true, 'subscribers.quick_discount': true},
      hidden: {'prices'},
    );
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(quick: _quick()));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true});
    await open(t);
    await tapText(t, 'نقدي');
    expect(find.byKey(box), findsNothing);
    expect(find.byKey(locked), findsNothing);
    await submit(t);
    expect(activations().single.containsKey('quickDiscount'), isFalse);
    await simDrain(t);
  });

  testWidgets('ايرث لنك (الإيداع المحفوظ): الحقل بالنقديّ ويُرسل quickDiscount مع method=deposit', (t) async {
    ProviderService.debugSet('earthlink');
    server.reply('GET', '/api/v2/el/deposit-password', 200, {'success': true, 'data': {'saved': true, 'can_manage': true}});
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, {
      'success': true,
      'data': {
        'user_price': 35000, 'price_after_discount': 35000, 'base_price': 35000, 'profile_name': 'Plus', 'profile_id': 7,
        'current_balance': 0, 'provider': 'earthlink',
        'activation_methods': {'credit': true, 'deposit': true, 'card': true},
        'packages': [{'id': 7, 'name': 'Plus', 'price': 35000, 'cost': 30000}],
        'quick_discount': _quick(),
      },
    });
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true, 'data': {'new_balance': 0, 'quick_discount': 5000}});
    await open(t);
    await tapText(t, 'نقدي');
    await tapKey(t, 'quick-discount-5000');
    expect(textOf(t, 'quick-discount-total').data, 'IQD 30,000');
    await submit(t);
    final b = activations().single;
    expect((b['method'], b['paymentType'], b['quickDiscount']), ('deposit', 'cash', 5000));
    await simDrain(t);
  });

  testWidgets('الشركة المُضافة: الحقل بالنقديّ ويُرسل quickDiscount', (t) async {
    ProviderService.debugSet('watani', label: 'المشروع الوطني');
    const kidx = '13293073';
    server.reply('GET', '/api/v2/subscribers/$kidx/activation-data', 200, {
      'success': true,
      'data': {
        'idx': kidx, 'username': 'dev-user', 'profile_name': 'BASIC', 'profile_id': 11, 'user_price': 40000,
        'price_after_discount': 40000, 'base_price': 40000, 'current_balance': 0, 'manager_balance': 478063,
        'provider': 'watani', 'provider_label': 'المشروع الوطني',
        'packages': [{'id': 11, 'name': 'BASIC', 'price': 40000, 'cost': 35000, 'days': 30}],
        'package_change_allowed': false, 'package_change_timing': ['now'],
        'quick_discount': _quick(),
      },
    });
    server.reply('POST', '/api/v2/subscribers/$kidx/activate', 200, {'success': true, 'amount': 35000, 'quick_discount': 5000});
    await open(t, idx: kidx);
    await tapText(t, 'نقدي');
    await tapKey(t, 'quick-discount-5000');
    expect(textOf(t, 'quick-discount-total').data, 'IQD 35,000');
    await submit(t);
    final b = server.bodies('POST', '/api/v2/subscribers/$kidx/activate').single;
    expect((b['paymentType'], b['quickDiscount']), ('cash', 5000));
    await simDrain(t);
  });

  // ─────────────── «كل الشركات» ───────────────

  testWidgets('«كل الشركات»: صفّ شركةٍ غير المفتوحة ⇒ العرض من خادم شركته، والخصم يخرج بمفتاحها ومرجع عرضها (لا توكن المفتوحة)', (t) async {
    ApiClient.dio.httpClientAdapter = _Echo(server);
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    MergedMode.reset();
    CompanyRefs.reset();
    MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
    expect(await t.runAsync(() => MergedMode.enter()), isTrue, reason: 'الوضع يُفتح بشركتين صالحتين');
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(quick: _quick()));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true, 'data': {'new_balance': 0, 'quick_discount': 5000}});
    await open(t, companyKey: _kB);
    final read = server.calls('GET', '/api/v2/subscribers/$_idx/activation-data').single;
    expect((read.headers['x-company-key'], read.headers.containsKey('Authorization')), (_kB, false), reason: 'العرض يُسأل من شركة الصفّ');
    await tapText(t, 'نقدي');
    expect(find.byKey(box), findsOneWidget);
    await tapKey(t, 'quick-discount-5000');
    expect(textOf(t, 'quick-discount-total').data, 'IQD 41,000');
    await submit(t);
    final post = server.calls('POST', '/api/v2/subscribers/$_idx/activate').single;
    expect(
      (post.headers['x-company-key'], post.headers['x-company-ref'], post.headers.containsKey('Authorization')),
      (_kB, _quoteRef, false),
      reason: 'الكتابة بمفتاح شركة الصفّ ومرجع عرضها — لا توكن الشركة المفتوحة',
    );
    final body = Map<String, dynamic>.from(post.data as Map);
    expect((body['paymentType'], body['quickDiscount']), ('cash', 5000));
    await simDrain(t);
  });

  // ─────────────── سقف الموظّف بمحرّره ───────────────

  const capPath = '/api/v2/employees/7/quick-discount-cap';
  const capSection = ValueKey('emp-quickdisc-section');
  const capAmount = ValueKey('emp-quickdisc-amount');

  Future<void> openEditor(WidgetTester t, {PermissionsCatalog? catalog, Employee? employee, Object? cap}) async {
    server.reply('GET', '/api/v2/managers', 200, {'success': true, 'data': []});
    server.reply('PUT', '/api/v2/employees/7', 200, {'success': true});
    if (cap != null) server.reply('GET', capPath, 200, {'success': true, 'data': cap});
    server.reply('PUT', capPath, 200, {'success': true, 'data': {'max_amount': null}});
    await pumpSim(t, _v,
        home: (_) => simLauncher((ctx) => showEmployeeEditorSheet(ctx, catalog: catalog ?? _catalog(), employee: employee ?? _emp())));
    await simOpen(t);
  }

  Future<void> scrollToCap(WidgetTester t) async {
    await t.dragUntilVisible(find.byKey(capAmount), find.byType(ListView).first, const Offset(0, -200));
    await t.pumpAndSettle();
  }

  Future<void> typeCap(WidgetTester t, String digits) async {
    await t.enterText(find.descendant(of: find.byKey(capAmount), matching: find.byType(TextField)), digits);
    await t.pumpAndSettle();
  }

  Future<void> saveEditor(WidgetTester t) async {
    await t.tap(find.text('حفظ').last);
    await t.pumpAndSettle();
  }

  testWidgets('محرّر الموظّف: الكتالوج يحمل الصلاحيّة ⇒ قسم السقف بقيمته المحفوظة؛ تعديله يُحفظ max_amount، ومسحه = null (بلا حدّ)', (t) async {
    await openEditor(t, cap: {'max_amount': 3000, 'has_permission': true});
    await scrollToCap(t);
    expect(find.byKey(capSection), findsOneWidget);
    expect(find.text('سقف الخصم السريع عند التفعيل'), findsOneWidget);
    expect(find.text('3,000'), findsOneWidget, reason: 'السقف المحفوظ');
    expect(find.text('فارغ = بلا حدّ، والخصم يُنقص ما يُقبض من المشترك.'), findsOneWidget);
    await typeCap(t, '5000');
    await saveEditor(t);
    expect(server.bodies('PUT', capPath), [
      {'max_amount': 5000},
    ]);
    await simDrain(t);
  });

  testWidgets('محرّر الموظّف: مسح السقف يُرسل null؛ وبلا تغيير لا يُرسل شيء', (t) async {
    await openEditor(t, cap: {'max_amount': 3000, 'has_permission': true});
    await scrollToCap(t);
    await saveEditor(t);
    expect(server.calls('PUT', capPath), isEmpty, reason: 'لم يتغيّر ⇒ لا كتابة');
    await simDrain(t);
    await openEditor(t, cap: {'max_amount': 3000, 'has_permission': true});
    await scrollToCap(t);
    await typeCap(t, '');
    await saveEditor(t);
    expect(server.bodies('PUT', capPath).last, {'max_amount': null});
    await simDrain(t);
  });

  testWidgets('محرّر الموظّف: بلا الصلاحيّة للموظّف يُقال ما يحتاجه؛ ومبلغٌ ليس من مضاعفات 250 يُنبَّه ولا يُكتب', (t) async {
    await openEditor(t, employee: _emp(quick: false), cap: {'max_amount': null, 'has_permission': false});
    await scrollToCap(t);
    expect(find.text('يحتاج صلاحيّة «خصم سريع عند التفعيل النقديّ» من الصلاحيّات. فارغ = بلا حدّ.'), findsOneWidget);
    await typeCap(t, '300');
    expect(textOf(t, 'emp-quickdisc-problem').data, 'المبلغ من مضاعفات 250');
    await saveEditor(t);
    expect(server.calls('PUT', capPath), isEmpty);
    expect(server.calls('PUT', '/api/v2/employees/7'), hasLength(1), reason: 'الموظّف نفسه حُفظ');
    expect(find.textContaining('سقف الخصم السريع: المبلغ من مضاعفات 250'), findsOneWidget);
    await simDrain(t);
  });

  testWidgets('محرّر الموظّف: الكتالوج بلا الصلاحيّة (الميزة غير مفتوحة للحساب) ⇒ لا قسم ولا قراءة', (t) async {
    await openEditor(t, catalog: _catalog(withQuick: false), cap: {'max_amount': 3000, 'has_permission': true});
    expect(find.byKey(capSection, skipOffstage: false), findsNothing);
    expect(server.calls('GET', capPath), isEmpty);
    await simDrain(t);
  });

  testWidgets('محرّر الموظّف: المستعمل موظّفٌ (لا مدير الصفحة) ⇒ لا قسم ولا قراءة', (t) async {
    PermissionsService.debugSet(isEmployee: true, permissions: const {'employees.manage': true});
    await openEditor(t, cap: {'max_amount': 3000, 'has_permission': true});
    expect(find.byKey(capSection, skipOffstage: false), findsNothing);
    expect(server.calls('GET', capPath), isEmpty);
    await simDrain(t);
  });

  // ─────────────── التقارير ───────────────

  test('التقرير الماليّ: quick_discount_sum/count للعرض وسطر «خصومات سريعة» — غيابهما أصفار وبلا سطر', () {
    final k = FinanceKPIs.fromJson({'quick_discount_sum': '15000', 'quick_discount_count': 3});
    expect((k.quickDiscountSum, k.quickDiscountCount), (15000, 3));
    expect(FinanceView.quickDiscountLine(k), ' • خصومات سريعة 15,000 (على 3 تفعيلات، خارج المبيعات)');
    final one = FinanceKPIs.fromJson({'quick_discount_sum': 5000, 'quick_discount_count': 1});
    expect(FinanceView.quickDiscountLine(one), ' • خصومات سريعة 5,000 (على تفعيلٍ واحد، خارج المبيعات)');
    final old = FinanceKPIs.fromJson(const {});
    expect((old.quickDiscountSum, old.quickDiscountCount), (0, 0));
    expect(FinanceView.quickDiscountLine(old), '');
  });

  test('التقرير الماليّ: السطر تحت البطاقة الكبرى بكلّ الصيغ — النقد بلا كلفة، بعد كلفة الباقات، «احسب كلفة الباقات» مطفأ، و«كل الشركات»', () {
    const line = ' • خصومات سريعة 15,000 (على 3 تفعيلات، خارج المبيعات)';
    final plain = FinanceKPIs.fromJson({'quick_discount_sum': 15000, 'quick_discount_count': 3, 'activate_cash_sum': 123000});
    expect(FinanceView.heroNote(plain), endsWith(line), reason: 'صيغة النقد (بلا كلفة)');
    final withCost = FinanceKPIs.fromJson(
        {'quick_discount_sum': 15000, 'quick_discount_count': 3, 'package_cost_sum': 90000, 'cost_rows': 3, 'cost_known_rows': 3, 'activate_cash_sum': 123000},
        includePackageCost: true);
    expect((withCost.packageCost != null, withCost.profitAfterCost != null), (true, true));
    expect(FinanceView.heroNote(withCost), endsWith(line), reason: 'صيغة الربح بعد كلفة الباقات');
    expect(FinanceView.heroNote(withCost, cash: true), endsWith(line), reason: '«احسب كلفة الباقات» مطفأ (النقديّ)');
    expect(FinanceView.heroNote(withCost, mergedRule: true), endsWith(line), reason: '«كل الشركات» بقاعدتها');
    expect(FinanceView.heroNote(plain, mergedRule: true), endsWith(line), reason: '«كل الشركات» بلا كلفة');
    // مع «أرباح الآجل»: كلاهما، والخصم بعدها
    final both = FinanceKPIs.fromJson({'quick_discount_sum': 15000, 'quick_discount_count': 3, 'credit_fee_sum': 6000, 'credit_fee_count': 2});
    expect(FinanceView.heroNote(both), allOf(contains('منها أرباح الآجل 6,000'), endsWith(line)));
    // بلا خصمٍ بالفترة: الصيغ كما كانت حرفاً
    for (final k in [FinanceKPIs.fromJson(const {'activate_cash_sum': 123000}),
      FinanceKPIs.fromJson(const {'package_cost_sum': 90000, 'cost_rows': 3, 'cost_known_rows': 3, 'activate_cash_sum': 123000}, includePackageCost: true)]) {
      for (final cash in [false, true]) {
        expect(FinanceView.heroNote(k, cash: cash), isNot(contains('خصومات سريعة')));
      }
      expect(FinanceView.heroNote(k, mergedRule: true), isNot(contains('خصومات سريعة')));
    }
  });

  test('سطور الحركات: «بعد خصم سريع» بسجلّ الحركات وسطر التقرير الماليّ — ومع «ما يراه الموظّف» (السعر مخفيّ) لا سطر ولا مجموع', () {
    const desc = 'تفعيل نقدي (خصم سريع 5000) - المستخدم: ali@net | السعر: 41000 د.ع';
    final r = ActivityRow.fromJson({
      'id': 1, 'action_type': 'SUBSCRIBER_ACTIVATE', 'created_at': '2026-12-20 10:00:00', 'money_amount': 41000, 'action_description': desc,
      'action_data': {'quick_discount': 5000, 'user_price': 41000, 'payment_type': 'نقدي'},
    })!;
    final log = FinanceLog.fromJson({'id': 9, 'action_type': 'SUBSCRIBER_ACTIVATE', 'created_at': '2026-12-20 10:00:00', 'amount': 41000, 'action_description': desc})!;
    final k = FinanceKPIs.fromJson({'quick_discount_sum': 15000, 'quick_discount_count': 3});
    expect(ActivityLogView.row(r).cost, 'بعد خصم سريع 5,000');
    expect(ActivityLogView.row(r, commission: 1000).cost, allOf(contains('بعد خصم سريع 5,000'), contains('1,000')));
    expect(FinanceView.row(log).cost, 'بعد خصم سريع 5,000');
    // الجزئيّ الذي غطّى الاشتراك نقديٌّ بالتقرير ⇒ سطره كذلك
    final partial = ActivityRow.fromJson({
      'id': 2, 'action_type': 'SUBSCRIBER_ACTIVATE', 'created_at': '2026-12-20 10:00:00', 'money_amount': 50000,
      'action_description': 'تفعيل نقدي جزئي (خصم سريع 2000) - المستخدم: ali@net | السعر: 44000 د.ع | المدفوع: 50000 د.ع | الدين: 0 د.ع',
      'action_data': {'quick_discount': 2000, 'user_price': 44000, 'partial_cash_amount': 50000, 'payment_type': 'نقدي جزئي'},
    })!;
    expect(ActivationsView.kindOf(partial), ActKind.cash);
    expect(ActivationsView.row(partial).cost, contains('بعد خصم سريع 2,000'));
    PermissionsService.debugSet(isEmployee: true, permissions: const {'reports.activity_log': true, 'reports.financial': true}, hidden: {'prices'});
    expect(QuickDiscount.note(5000), isNull);
    expect(ActivityLogView.row(r).cost, isNull);
    expect(ActivationsView.row(r).cost, isNull);
    expect(FinanceView.row(log).cost, isNull);
    expect(FinanceView.quickDiscountLine(k), '');
    expect(FinanceView.heroNote(k), isNot(contains('خصومات سريعة')));
  });

  test('تقرير التفعيلات: quick_discount من action_data أو من الوصف — «بعد خصم سريع» تحت مبلغ النقديّ، ولا شيء بلاه', () {
    ActivityRow row(Object? data, {String desc = 'تفعيل نقدي (خصم سريع 5000) - المستخدم: ali@net | السعر: 41000 د.ع'}) => ActivityRow.fromJson({
          'id': 1, 'action_type': 'SUBSCRIBER_ACTIVATE', 'created_at': '2026-12-20 10:00:00', 'money_amount': 41000, 'action_data': data,
          'action_description': desc,
        })!;
    final cash = row('{"quick_discount":5000,"price_before_quick_discount":46000,"user_price":41000,"payment_type":"نقدي"}');
    expect(ActivationsView.kindOf(cash), ActKind.cash);
    expect(cash.quickDiscount, 5000);
    final r = ActivationsView.row(cash);
    expect(r.amount, 41000, reason: 'المبلغ بعد الخصم (المقبوض)');
    expect(r.cost, 'بعد خصم سريع 5,000');
    // سطرٌ بلا المفتاح يُقرأ من وصفه (خادمٌ يكتبهما معاً)
    expect(row({'user_price': 41000, 'payment_type': 'نقدي'}).quickDiscount, 5000);
    const plain = 'تفعيل نقدي - المستخدم: ali@net | السعر: 46000 د.ع';
    final none = row({'user_price': 46000, 'payment_type': 'نقدي'}, desc: plain);
    expect(none.quickDiscount, 0);
    expect(ActivationsView.row(none).cost, isNull);
    expect(row({'quick_discount': 'x'}, desc: plain).quickDiscount, 0);
    expect(row({'quick_discount': -5}, desc: plain).quickDiscount, 0);
  });
}
