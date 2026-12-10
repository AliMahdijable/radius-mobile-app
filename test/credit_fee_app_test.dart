import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/renew_requests_api.dart';
import 'package:rad_mysvcs/api/reports_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/renew/renew_settings_card.dart';
import 'package:rad_mysvcs/screens/reports/v2/activations_view.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «زيادة الآجل» (٩ ديسمبر ٢٠٢٦ — المالك: «اضيف سعر زيادة على السعر الاصلي لان هو يفعل آجل»؛ الخادم server/creditFee.js 6d5cffb9 +
/// d7569b64، الموقع 95b66344 + 48e2f6a4). نافذة التفعيل أمام خادمٍ وهميّ بعقد activation-data/activate الحقيقيّ:
///
/// - خادمٌ أقدم أو بلا إعداد (لا `credit_fee`) ⇒ لا سطر، والطلب بلا `creditFee` كما كان حرفاً.
/// - آجل/جزئي ⇒ السطر وما على المشترك (السعر + الزيادة) والدين بعده، ويُرسل `creditFee` = ما عُرض؛ النقديّ ⇒ بلا سطر و`creditFee: 0`.
/// - الإزالة لهذا المشترك ⇒ `creditFee: 0`؛ ومن لا يملكها يراها مقفلةً بسببها ويُرسل المبلغ كاملاً.
/// - 409 CREDIT_FEE_CHANGED ⇒ لا تفعيل، تُعاد قراءة النافذة بالجديدة وتُلغى الإزالة، والضغطة التالية بالمبلغ الجديد.
/// - الأسعار مخفيّة عن الموظّف ⇒ «مخفي» مكان المبالغ، والمبلغ يُرسل كما هو (الخادم يطابقه).
/// - الشركة المُضافة بعدّة أشهر ⇒ الزيادة × الأشهر.
const _v = SimVariant(390, dark: false);
const _idx = '55';

Map<String, dynamic> _data({Map<String, dynamic>? fee, num balance = 0}) => {
      'success': true,
      'data': {
        'user_price': 46000,
        'price_after_discount': 46000,
        'profile_name': 'Family',
        'profile_id': 4,
        'profile_duration': '30',
        'current_balance': balance,
        'manager_balance': 0,
        if (fee != null) 'credit_fee': fee,
      },
    };

Map<String, dynamic> _fee({num amount = 5000, bool canWaive = true, bool locked = false}) => {
      'amount': amount,
      'months': 1,
      'total': amount,
      'can_waive': canWaive,
      if (locked) 'locked': true,
    };

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'owner'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
  });

  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  Future<void> open(WidgetTester t, {String idx = _idx}) async {
    final sub = Subscriber.fromJson({'idx': idx, 'username': 'ali@net', 'firstname': 'علي', 'profile_id': 4, 'profile_name': 'Family'});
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

  Future<void> submit(WidgetTester t) async {
    await tapText(t, 'تجديد الآن');
  }

  Text amountOf(WidgetTester t, String key) => t.widget<Text>(find.byKey(ValueKey(key)));

  List<Map<String, dynamic>> activations() => server.bodies('POST', '/api/v2/subscribers/$_idx/activate');

  testWidgets('خادمٌ أقدم (لا credit_fee): لا سطر، والطلب بلا creditFee كما كان حرفاً', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data());
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true, 'data': {'new_balance': -46000}});
    await open(t);
    expect(find.byKey(const ValueKey('credit-fee-line')), findsNothing);
    await submit(t);
    final b = activations().single;
    expect(b['paymentType'], 'non-cash');
    expect(b.containsKey('creditFee'), isFalse);
    await simDrain(t);
  });

  testWidgets('بلا مبلغ (credit_fee بصفرٍ أو null): كأنّها غائبة', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(fee: _fee(amount: 0)));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true});
    await open(t);
    expect(find.byKey(const ValueKey('credit-fee-line')), findsNothing);
    await submit(t);
    expect(activations().single.containsKey('creditFee'), isFalse);
    await simDrain(t);
  });

  testWidgets('آجل (الافتراض): السطر + ما على المشترك + الدين بعده بالزيادة، ويُرسل creditFee = 5000', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(fee: _fee()));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {
      'success': true,
      'data': {'new_balance': -51000, 'package_price': 51000, 'credit_fee': 5000, 'price_before_credit_fee': 46000},
    });
    await open(t);
    expect(find.byKey(const ValueKey('credit-fee-line')), findsOneWidget);
    expect(find.text('زيادة الآجل'), findsOneWidget);
    expect(amountOf(t, 'credit-fee-amount').data, '+IQD 5,000');
    expect(amountOf(t, 'credit-fee-total').data, 'IQD 51,000', reason: '46,000 + 5,000');
    expect(find.text('على المشترك بهذا التفعيل'), findsOneWidget);
    expect(find.text('بدون زيادة لهذا المشترك'), findsOneWidget);
    expect(find.text('IQD 51,000'), findsWidgets, reason: 'الدين بعد التفعيل بالزيادة');
    expect(find.byKey(const ValueKey('credit-fee-locked')), findsNothing);
    await submit(t);
    final b = activations().single;
    expect((b['paymentType'], b['creditFee']), ('non-cash', 5000));
    await simDrain(t);
  });

  testWidgets('نقدي: لا سطر، ويُرسل creditFee: 0 (لا تسري على النقد)', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(fee: _fee()));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true});
    await open(t);
    await tapText(t, 'نقدي');
    expect(find.byKey(const ValueKey('credit-fee-line')), findsNothing);
    await submit(t);
    final b = activations().single;
    expect((b['paymentType'], b['creditFee']), ('cash', 0));
    await simDrain(t);
  });

  testWidgets('جزئي: السطر ظاهر، والدين بعده = السعر + الزيادة − المدفوع، ويُرسل creditFee مع partialAmount', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(fee: _fee()));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true});
    await open(t);
    await tapText(t, 'جزئي');
    expect(find.byKey(const ValueKey('credit-fee-line')), findsOneWidget);
    await tapText(t, '20,000');
    expect(find.text('IQD 31,000'), findsWidgets, reason: '46,000 + 5,000 − 20,000');
    await submit(t);
    final b = activations().single;
    expect((b['paymentType'], b['partialAmount'], b['creditFee']), ('partial-cash', 20000, 5000));
    await simDrain(t);
  });

  testWidgets('«بدون زيادة لهذا المشترك»: المبلغ مشطوب، ولا «على المشترك»، ويُرسل creditFee: 0', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(fee: _fee()));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true});
    await open(t);
    final sw = find.byKey(const ValueKey('credit-fee-waive'));
    await t.ensureVisible(sw);
    await t.pumpAndSettle();
    await t.tap(sw);
    await t.pumpAndSettle();
    expect(amountOf(t, 'credit-fee-amount').style?.decoration, TextDecoration.lineThrough);
    expect(find.byKey(const ValueKey('credit-fee-total')), findsNothing);
    expect(find.text('IQD 46,000'), findsWidgets, reason: 'الدين بعده بلا زيادة');
    await submit(t);
    expect(activations().single['creditFee'], 0);
    await simDrain(t);
  });

  testWidgets('موظّفٌ بلا إذن الإزالة: «إزالتها تحتاج إذن المدير» والمفتاح مقفل، ويُرسل المبلغ كاملاً', (t) async {
    PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true, 'subscribers.activate': true});
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(fee: _fee(canWaive: false)));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true});
    await open(t);
    expect(find.text('إزالتها تحتاج إذن المدير'), findsOneWidget);
    final sw = t.widget<Switch>(find.byKey(const ValueKey('credit-fee-waive')));
    expect(sw.onChanged, isNull, reason: 'مقفلٌ لا مخفيّ');
    expect(sw.value, isFalse);
    await submit(t);
    expect(activations().single['creditFee'], 5000);
    await simDrain(t);
  });

  testWidgets('بسعر طلبه (locked): سطر «كما شافه المشترك»', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(fee: _fee(locked: true)));
    await open(t);
    expect(find.text('بسعر طلبه من التطبيق — كما شافه المشترك'), findsOneWidget);
    await simDrain(t);
  });

  testWidgets('409 CREDIT_FEE_CHANGED: لا تفعيل، تُعاد القراءة بالجديدة وتُلغى الإزالة، والضغطة التالية بالمبلغ الجديد', (t) async {
    var reads = 0;
    server.on('GET', '/api/v2/subscribers/$_idx/activation-data', (_) {
      reads++;
      return SimReply(200, _data(fee: _fee(amount: reads == 1 ? 5000 : 7000)));
    });
    var posts = 0;
    server.on('POST', '/api/v2/subscribers/$_idx/activate', (_) {
      posts++;
      return posts == 1
          ? const SimReply(409, {
              'success': false,
              'code': 'CREDIT_FEE_CHANGED',
              'message': 'زيادة الآجل صارت 7,000 — راجع المبلغ وفعّل من جديد. لم يُفعَّل شيء',
              'credit_fee': {'amount': 7000, 'months': 1, 'total': 7000},
            })
          : const SimReply(200, {'success': true});
    });
    await open(t);
    final sw = find.byKey(const ValueKey('credit-fee-waive'));
    await t.ensureVisible(sw);
    await t.pumpAndSettle();
    await t.tap(sw);
    await t.pumpAndSettle();
    await submit(t);
    expect(activations().single['creditFee'], 0, reason: 'أزالها ثمّ ضغط');
    expect(reads, 2, reason: 'أُعيدت قراءة النافذة');
    expect(find.textContaining('زيادة الآجل صارت 7,000'), findsOneWidget);
    expect(amountOf(t, 'credit-fee-amount').data, '+IQD 7,000');
    expect(t.widget<Switch>(sw).value, isFalse, reason: 'الإزالة أُلغيت مع المبلغ الجديد');
    await t.pump(const Duration(seconds: 6)); // الإشعار يغطّي الزرّ حتى يختفي
    await t.pumpAndSettle();
    await submit(t);
    expect(activations().last['creditFee'], 7000);
    await simDrain(t);
  });

  testWidgets('الأسعار مخفيّة عن الموظّف: «مخفي» مكان المبالغ، والمبلغ يُرسل كما هو؛ ورسالة التغيّر بلا رقم', (t) async {
    PermissionsService.debugSet(
      isEmployee: true,
      permissions: const {'subscribers.view': true, 'subscribers.activate': true},
      hidden: {'prices'},
    );
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _data(fee: _fee(canWaive: false)));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 409, {
      'success': false,
      'code': 'CREDIT_FEE_CHANGED',
      'message': 'زيادة الآجل صارت 9,000 — راجع المبلغ وفعّل من جديد. لم يُفعَّل شيء',
    });
    await open(t);
    expect(amountOf(t, 'credit-fee-amount').data, 'مخفي');
    expect(amountOf(t, 'credit-fee-total').data, 'مخفي');
    expect(find.textContaining('5,000'), findsNothing);
    await submit(t);
    expect(activations().single['creditFee'], 5000);
    expect(find.textContaining('9,000'), findsNothing, reason: 'الرقم من رسالة الخادم لا يظهر لمن أُخفيت عنه الأسعار');
    expect(find.text('تغيّرت «زيادة الآجل» — راجعها وفعّل من جديد. لم يُفعَّل شيء'), findsOneWidget);
    await simDrain(t);
  });

  testWidgets('الشركة المُضافة بعدّة أشهر: الزيادة × الأشهر («زيادة الآجل · شهران» +10,000) وcreditFee = 10000', (t) async {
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
        'months_options': [1, 2],
        'credit_fee': _fee(),
      },
    });
    server.reply('GET', '/api/v2/subscribers/$kidx/activation-quote', 200, {
      'success': true,
      'data': {'months': 2, 'cost': 70000, 'single_month_cost': 35000, 'offers': const [], 'monthly_price': 40000, 'price': 80000,
        'sale_price_missing': false, 'blocked': null, 'new_expiration': '2027-01-02'},
    });
    server.reply('POST', '/api/v2/subscribers/$kidx/activate', 200, {'success': true, 'months': 2, 'amount': 90000, 'credit_fee': 10000});
    await open(t, idx: kidx);
    expect(amountOf(t, 'credit-fee-amount').data, '+IQD 5,000', reason: 'شهرٌ واحد');
    await tapText(t, 'شهران');
    expect(find.text('زيادة الآجل · شهران'), findsOneWidget);
    expect(amountOf(t, 'credit-fee-amount').data, '+IQD 10,000');
    expect(amountOf(t, 'credit-fee-total').data, 'IQD 90,000', reason: '80,000 + 10,000');
    await submit(t);
    final b = server.bodies('POST', '/api/v2/subscribers/$kidx/activate').single;
    expect((b['months'], b['creditFee']), (2, 10000));
    await simDrain(t);
  });

  testWidgets('ايرث لنك (الإيداع المحفوظ): السطر بالآجل ويُرسل creditFee مع method=deposit', (t) async {
    ProviderService.debugSet('earthlink');
    server.reply('GET', '/api/v2/el/deposit-password', 200, {'success': true, 'data': {'saved': true, 'can_manage': true}});
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, {
      'success': true,
      'data': {
        'user_price': 35000, 'price_after_discount': 35000, 'base_price': 35000, 'profile_name': 'Plus', 'profile_id': 7,
        'current_balance': 0, 'provider': 'earthlink',
        'activation_methods': {'credit': true, 'deposit': true, 'card': true},
        'packages': [{'id': 7, 'name': 'Plus', 'price': 35000, 'cost': 30000}],
        'credit_fee': _fee(amount: 3000),
      },
    });
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true, 'data': {'new_balance': -38000, 'credit_fee': 3000}});
    await open(t);
    expect(amountOf(t, 'credit-fee-amount').data, '+IQD 3,000');
    expect(amountOf(t, 'credit-fee-total').data, 'IQD 38,000');
    await submit(t);
    final b = activations().single;
    expect((b['method'], b['paymentType'], b['creditFee']), ('deposit', 'non-cash', 3000));
    await simDrain(t);
  });

  // ── الإعداد ببطاقة «طلب التجديد من التطبيق» ──

  // ١٠ ديسمبر: سطر الزيادة مع «التفعيل بالآجل» مفعّلاً (أو زيادةٍ محفوظة) ⇒ الإعداد هنا بالآجل مفعّلاً
  Map<String, dynamic> settings({bool feeAvail = true, int? fee}) => {
        'success': true, 'available': true, 'can_use': true, 'can_edit': true, 'enabled': true,
        'credit_available': true, 'credit_enabled': true,
        'zaincash': '07701234567', 'master': null, 'note': null,
        if (feeAvail) 'credit_fee_available': true,
        if (fee != null) 'credit_fee': fee,
      };

  Future<void> openSettings(WidgetTester t) async {
    await pumpSim(t, _v, home: (_) => const Scaffold(body: SingleChildScrollView(child: RenewSettingsCard())));
    await t.pump();
    await t.pumpAndSettle();
  }

  testWidgets('الإعداد: لمن فُتح له مفتاحها وحده؛ يُكتب ويُحفظ وحده (credit_fee) ويُزال بـ«بلا زيادة»', (t) async {
    server.reply('GET', '/api/v2/portal/renew-settings', 200, settings());
    var saved = <Map<String, dynamic>>[];
    server.on('PUT', '/api/v2/portal/renew-settings', (r) {
      final b = Map<String, dynamic>.from(r.data as Map);
      saved = [...saved, b];
      return SimReply(200, settings(fee: b['credit_fee'] as int?));
    });
    server.reply('GET', '/api/v2/portal/renew-requests', 200, {'success': true, 'items': const []});
    await openSettings(t);
    expect(find.byKey(const ValueKey('renew-credit-fee-setting')), findsOneWidget);
    expect(find.text('بلا زيادة — التفعيل بالآجل بنفس سعر النقد'), findsOneWidget);
    final field = find.descendant(of: find.byKey(const ValueKey('renew-credit-fee')), matching: find.byType(TextField));
    await t.ensureVisible(field);
    await t.pumpAndSettle();
    await t.enterText(field, '5000');
    await t.pumpAndSettle();
    await tapText(t, 'حفظ الزيادة');
    expect(saved.single, {'credit_fee': 5000}, reason: 'الزيادة وحدها — لا أرقام التحويل');
    expect(find.textContaining('5,000'), findsWidgets);
    expect(find.byKey(const ValueKey('renew-credit-fee-clear')), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    await tapText(t, 'بلا زيادة');
    expect(saved.last, {'credit_fee': null});
    await simDrain(t);
  });

  testWidgets('الإعداد: مفتاحها مغلقٌ للحساب ⇒ لا سطر (البطاقة كما كانت)', (t) async {
    server.reply('GET', '/api/v2/portal/renew-settings', 200, settings(feeAvail: false));
    await openSettings(t);
    expect(find.byKey(const ValueKey('renew-settings-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('renew-credit-fee-setting')), findsNothing);
    await simDrain(t);
  });

  // ── النماذج: الطلب والتقريران ──

  test('الطلب: credit_fee يُقرأ (null بلاه أو بصفر)، والإعداد credit_fee_available/credit_fee', () {
    RenewRequest req(Object? fee) => RenewRequest.fromJson({
          'id': 9, 'status': 'pending', 'subscriber': {'idx': '7'}, 'months': 2, 'amount': 102000, 'pay_method': 'credit',
          if (fee != null) 'credit_fee': fee,
        })!;
    expect(req(5000).creditFee, 5000);
    expect(req(null).creditFee, isNull);
    expect(req(0).creditFee, isNull);
    final a = RenewAccess.fromJson({'available': true, 'credit_fee_available': true, 'credit_fee': 2500});
    expect((a.creditFeeAvailable, a.creditFee), (true, 2500));
    final old = RenewAccess.fromJson({'available': true});
    expect((old.creditFeeAvailable, old.creditFee), (false, null));
  });

  test('التقرير الماليّ: credit_fee_sum/count للعرض — غيابهما أصفار', () {
    final k = FinanceKPIs.fromJson({'credit_fee_sum': '15000', 'credit_fee_count': 3});
    expect((k.creditFeeSum, k.creditFeeCount), (15000, 3));
    final old = FinanceKPIs.fromJson(const {});
    expect((old.creditFeeSum, old.creditFeeCount), (0, 0));
  });

  test('تقرير التفعيلات: credit_fee من action_data (نصّاً أو خريطة) — «منه زيادة آجل» تحت المبلغ، والتمديد بلا', () {
    ActivityRow row(String type, Object? data, {String desc = 'تفعيل غير نقدي (زيادة آجل 5000)'}) => ActivityRow.fromJson({
          'id': 1, 'action_type': type, 'created_at': '2026-12-09 10:00:00', 'money_amount': 51000, 'action_data': data,
          'action_description': desc,
        })!;
    final debt = row('SUBSCRIBER_ACTIVATE', '{"credit_fee":5000,"price_before_credit_fee":46000,"user_price":51000}');
    expect(ActivationsView.kindOf(debt), ActKind.debt);
    expect((debt.creditFee, ActivationsView.creditFeeOf(debt)), (5000, 5000));
    final r = ActivationsView.row(debt);
    expect(r.amount, 51000, reason: 'المبلغ نفسه يشملها');
    expect(r.cost, 'منه زيادة آجل 5,000');
    // بلا زيادةٍ لا وسم في الوصف أيضاً (الخادم يكتبهما معاً) — وسطرٌ بلا action_data يُقرأ من وصفه (credit_fee_reports_test)
    const plain = 'تفعيل غير نقدي';
    final none = row('SUBSCRIBER_ACTIVATE', {'user_price': 46000}, desc: plain);
    expect(none.creditFee, 0);
    expect(ActivationsView.row(none).cost, isNull);
    expect(row('SUBSCRIBER_ACTIVATE', {'credit_fee': 'x'}, desc: plain).creditFee, 0);
    expect(row('SUBSCRIBER_ACTIVATE', {'credit_fee': -5}, desc: plain).creditFee, 0);
    final ext = row('SUBSCRIBER_EXTEND', {'credit_fee': 5000}, desc: 'تمديد');
    expect(ActivationsView.creditFeeOf(ext), 0, reason: 'التمديد بلا مال');
    final partial = ActivityRow.fromJson({
      'id': 2, 'action_type': 'SUBSCRIBER_ACTIVATE', 'created_at': '2026-12-09 10:00:00', 'money_amount': 20000,
      'action_description': 'تفعيل نقدي جزئي', 'action_data': {'credit_fee': 5000, 'user_price': 51000, 'partial_cash_amount': 20000},
    })!;
    final pc = ActivationsView.row(partial).cost ?? '';
    expect(pc, contains('منها بالدين'));
    expect(pc, contains('منه زيادة آجل 5,000'));
  });
}
