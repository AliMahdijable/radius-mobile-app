import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/_print_receipt_checkbox.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «ثمن القسيمة على الوكيل» (٢٩ نوفمبر — المالك: «بالمشروع الوطني من جاي يفعل الوكيل من صفحه رصيد المشترك نكدر نسوي دين جزئي ونقدي
/// مثل بقية الحالات لان اكو حالات الوكيل هو يشتري القسيمة للمشترك ويفعل اله»). الخادم 0a66f5b (مفتاح watani_custpay):
///   • `customer_wallet.agent_pay` ⇒ تحت «محفظة المشترك» «ثمن القسيمة»: «من رصيده» (الافتراض — الطلب كما كان) · نقدي · دين · جزئي.
///   • غير «من رصيده» ⇒ `agent_paid: true` مع paymentType (وpartialAmount للجزئيّ) — البيع عندنا كأيّ تفعيل.
///   • بلا agent_pay ⇒ السطر القديم وحده والطلب كما كان (بلا agent_paid).
///   • 409 CUST_PAY_OFF (أُطفئ بين القراءة والتفعيل) ⇒ نصّه، وقراءةٌ جديدة، و«من رصيده» — لم يُفعَّل شيء.
const _v = SimVariant(390, dark: false);
const _idx = '13293073';
const _act = '/api/v2/subscribers/$_idx/activate';
const _data = '/api/v2/subscribers/$_idx/activation-data';

Map<String, dynamic> _activationData({bool agentPay = true, num balance = 0}) => {
      'success': true,
      'data': {
        'idx': _idx, 'username': 'dev-user', 'profile_name': 'BASIC', 'profile_id': 11, 'user_price': 40000,
        'price_after_discount': 40000, 'base_price': 40000, 'current_balance': balance, 'manager_balance': 478063,
        'provider': 'watani', 'provider_label': 'المشروع الوطني',
        'packages': [{'id': 11, 'name': 'BASIC', 'price': 40000, 'cost': 35000, 'days': 30}],
        'package_change_allowed': false, 'package_change_timing': ['now'],
        'customer_wallet': {'balance': 50000, 'price': 35000, 'enough': true, 'topup': true, if (agentPay) 'agent_pay': true},
      },
    };

Map<String, dynamic> _ok({bool agentPaid = true}) => {
      'success': true, 'amount': 40000, 'customer_wallet': true, 'customer_wallet_paid': 35000,
      if (agentPaid) 'agent_paid': true, 'data': {'new_balance': agentPaid ? -40000 : 0},
    };

Subscriber _sub() => Subscriber.fromJson({'idx': _idx, 'username': 'dev-user', 'firstname': 'مشترك', 'profile_id': 11, 'profile_name': 'BASIC'});

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': 'watani:2963757', 'auth.admin_username': 'owner'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet('watani', label: 'المشروع الوطني');
  });

  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  Future<void> open(WidgetTester t) async {
    await pumpSim(t, _v, home: (_) => Scaffold(
          body: Builder(builder: (c) => Center(child: TextButton(onPressed: () => showActivateSheet(c, _sub()), child: const Text('open')))),
        ));
    t.view.physicalSize = const Size(390 * 3, 1600 * 3);
    await t.tap(find.text('open'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String label) async {
    final f = find.text(label);
    expect(f, findsOneWidget, reason: label);
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pump();
    await t.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester t) => tap(t, 'تفعيل من محفظة المشترك');

  /// المختار بين الأربعة: 0 «من رصيده» · 1 نقدي · 2 دين · 3 جزئي (صفّان من اثنين).
  int selected(WidgetTester t) {
    final rows = t.widgetList<SheetChoiceTiles>(
      find.descendant(of: find.byKey(const ValueKey('cust-sale-choices')), matching: find.byType(SheetChoiceTiles)),
    ).toList();
    expect(rows, hasLength(2));
    expect(rows[0].labels, ['من رصيده', 'نقدي']);
    expect(rows[1].labels, ['دين', 'جزئي']);
    if (rows[0].selectedIndex >= 0) {
      expect(rows[1].selectedIndex, -1, reason: 'اختيارٌ واحد');
      return rows[0].selectedIndex;
    }
    return rows[1].selectedIndex + 2;
  }

  testWidgets('مطفأ (بلا agent_pay): السطر القديم وحده بلا «ثمن القسيمة»، والطلب «من رصيده» بلا agent_paid', (t) async {
    server.reply('GET', _data, 200, _activationData(agentPay: false));
    server.reply('POST', _act, 200, _ok(agentPaid: false));
    await open(t);
    await tap(t, 'محفظة المشترك');
    expect(find.textContaining('لا نقداً ولا ديناً عندك'), findsOneWidget);
    expect(find.text('ثمن القسيمة'), findsNothing);
    expect(find.text('من رصيده'), findsNothing);
    expect(find.text('الدين بعد التفعيل'), findsNothing, reason: 'لا بيع عندنا ⇒ لا «بعد التفعيل»');
    await confirm(t);
    final b = server.bodies('POST', _act).single;
    expect(b['method'], 'customer_wallet');
    expect(b.containsKey('agent_paid'), isFalse);
    expect(b.containsKey('partialAmount'), isFalse);
    await simDrain(t);
  });

  testWidgets('مفتوح: «ثمن القسيمة» بأربعة اختيارات و«من رصيده» الافتراض ⇒ لا دين بعده، والطلب كما كان (نقديّ بلا agent_paid)', (t) async {
    server.reply('GET', _data, 200, _activationData());
    server.reply('POST', _act, 200, _ok(agentPaid: false));
    await open(t);
    expect(find.text('ثمن القسيمة'), findsNothing, reason: '«محفظتي» مختارة ⇒ «طريقة الدفع» كما كانت');
    await tap(t, 'محفظة المشترك');
    expect(find.text('ثمن القسيمة'), findsOneWidget);
    expect(selected(t), 0);
    expect(find.textContaining('اشتريتَ القسيمة له؟'), findsOneWidget);
    expect(find.text('الرصيد بعد التفعيل'), findsOneWidget);
    expect(find.text('الدين بعد التفعيل'), findsNothing);
    await confirm(t);
    final b = server.bodies('POST', _act).single;
    expect(b['method'], 'customer_wallet');
    expect(b['paymentType'], 'cash', reason: '«من رصيده» يهمله الخادم — نقديّ ثابت لا جزئيٌّ فارغ');
    expect(b.containsKey('agent_paid'), isFalse);
    await simDrain(t);
  });

  testWidgets('«دين» ⇒ agent_paid + non-cash، والدين بعده بسعر البيع وشرح البيع', (t) async {
    server.reply('GET', _data, 200, _activationData());
    server.reply('POST', _act, 200, _ok());
    await open(t);
    await tap(t, 'محفظة المشترك');
    await tap(t, 'دين');
    expect(selected(t), 2);
    expect(find.textContaining('اشتريتَ القسيمة للمشترك'), findsOneWidget);
    expect(find.text('الدين بعد التفعيل'), findsOneWidget);
    expect(find.textContaining('40,000'), findsWidgets);
    await confirm(t);
    final b = server.bodies('POST', _act).single;
    expect((b['method'], b['agent_paid'], b['paymentType']), ('customer_wallet', true, 'non-cash'));
    expect(b.containsKey('partialAmount'), isFalse);
    expect(b.containsKey('months'), isFalse, reason: 'محفظة المشترك شهرٌ واحد');
    await simDrain(t);
  });

  testWidgets('«نقدي» ⇒ agent_paid + cash', (t) async {
    server.reply('GET', _data, 200, _activationData());
    server.reply('POST', _act, 200, _ok());
    await open(t);
    await tap(t, 'محفظة المشترك');
    await tap(t, 'نقدي');
    expect(selected(t), 1);
    expect(find.text('الرصيد بعد التفعيل'), findsOneWidget);
    await confirm(t);
    final b = server.bodies('POST', _act).single;
    expect((b['method'], b['agent_paid'], b['paymentType']), ('customer_wallet', true, 'cash'));
    await simDrain(t);
  });

  testWidgets('«جزئي»: بلا مبلغ لا تفعيل، ثمّ 15,000 ⇒ partial-cash + partialAmount + agent_paid', (t) async {
    server.reply('GET', _data, 200, _activationData());
    server.reply('POST', _act, 200, _ok());
    await open(t);
    await tap(t, 'محفظة المشترك');
    await tap(t, 'جزئي');
    expect(selected(t), 3);
    expect(find.text('المبلغ المدفوع نقداً'), findsOneWidget);
    await confirm(t);
    expect(server.calls('POST', _act), isEmpty, reason: 'جزئيٌّ بلا مبلغ ⇒ الزرّ معطّل');
    await tap(t, '15,000');
    await confirm(t);
    final b = server.bodies('POST', _act).single;
    expect((b['method'], b['agent_paid'], b['paymentType'], b['partialAmount']), ('customer_wallet', true, 'partial-cash', 15000));
    await simDrain(t);
  });

  testWidgets('«جزئي» بلا مبلغ ثمّ «من رصيده» ⇒ يُفعَّل بلا جزئيٍّ فارغ (لا 400 من الخادم)', (t) async {
    server.reply('GET', _data, 200, _activationData());
    server.reply('POST', _act, 200, _ok(agentPaid: false));
    await open(t);
    await tap(t, 'محفظة المشترك');
    await tap(t, 'جزئي');
    await tap(t, 'من رصيده');
    expect(selected(t), 0);
    expect(find.text('المبلغ المدفوع نقداً'), findsNothing);
    await confirm(t);
    final b = server.bodies('POST', _act).single;
    expect(b['paymentType'], 'cash');
    expect(b.containsKey('partialAmount'), isFalse);
    expect(b.containsKey('agent_paid'), isFalse);
    await simDrain(t);
  });

  testWidgets('«نقدي» ثمّ «محفظتي» ثمّ «محفظة المشترك» ⇒ «من رصيده» من جديد، والطلب بلا agent_paid', (t) async {
    server.reply('GET', _data, 200, _activationData());
    server.reply('POST', _act, 200, _ok(agentPaid: false));
    await open(t);
    await tap(t, 'محفظة المشترك');
    await tap(t, 'نقدي');
    expect(selected(t), 1);
    await tap(t, 'محفظتي');
    expect(find.text('ثمن القسيمة'), findsNothing);
    expect(find.text('طريقة الدفع'), findsOneWidget);
    await tap(t, 'محفظة المشترك');
    expect(selected(t), 0, reason: 'البيع عندنا اختيارٌ صريح كلّ مرّة');
    await confirm(t);
    expect(server.bodies('POST', _act).single.containsKey('agent_paid'), isFalse);
    await simDrain(t);
  });

  testWidgets('409 CUST_PAY_OFF ⇒ نصّ الخادم، وقراءةٌ جديدة بلا «ثمن القسيمة»، وطلبٌ واحد', (t) async {
    var reads = 0;
    server.on('GET', _data, (_) => SimReply(200, _activationData(agentPay: reads++ == 0)));
    server.reply('POST', _act, 409, {
      'success': false, 'code': 'CUST_PAY_OFF',
      'message': 'تسجيل ثمن القسيمة نقداً أو ديناً مع التفعيل من محفظة المشترك غير مفعّلٍ لحسابك بعد — اختر «من رصيده» (لم يُفعَّل شيء)',
    });
    await open(t);
    await tap(t, 'محفظة المشترك');
    await tap(t, 'دين');
    await confirm(t);
    expect(server.calls('POST', _act), hasLength(1));
    expect(find.textContaining('غير مفعّلٍ لحسابك بعد'), findsOneWidget);
    expect(server.calls('GET', _data), hasLength(2), reason: 'قراءةٌ جديدة بعد الرفض');
    expect(find.text('ثمن القسيمة'), findsNothing);
    expect(find.textContaining('لا نقداً ولا ديناً عندك'), findsOneWidget);
    await simDrain(t);
  });

  // ── الوصل بنوع الدفع المختار: «من رصيده» ⇒ «من محفظة المشترك» (يُؤرشَف نقديّاً كما كان)، والبيع ⇒ نوعه (دين ⇒ غير نقدي) ──
  for (final (pick, payType, method) in const [('دين', 'credit', 'credit'), ('جزئي', 'partial', 'partial'), ('من رصيده', 'wallet', 'cash')]) {
    testWidgets('الوصل: «$pick» ⇒ $payType ($method بالأرشيف)', (t) async {
      server.reply('GET', _data, 200, _activationData());
      server.reply('POST', _act, 200, _ok(agentPaid: pick != 'من رصيده'));
      server.reply('POST', '/api/printed-receipts', 200, {'success': true, 'data': {'receipt_no': 77}});
      await open(t);
      await tap(t, 'محفظة المشترك');
      await tap(t, pick);
      if (pick == 'جزئي') await tap(t, '15,000');
      final box = find.byType(PrintReceiptCheckbox);
      await t.ensureVisible(box);
      await t.pumpAndSettle();
      await t.tap(box);
      await t.pumpAndSettle();
      final go = find.text('تفعيل من محفظة المشترك');
      await t.ensureVisible(go);
      await t.pumpAndSettle();
      await t.tap(go);
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      final a = server.bodies('POST', '/api/printed-receipts').single;
      expect(((a['payload'] as Map)['paymentType'], a['payment_method']), (payType, method));
      expect(a['partial_amount'], pick == 'جزئي' ? 15000 : 0);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    });
  }

  // ── الشكل: لا تسمية مقصوصة ولا فيض — ٣٢٠ × ١٫٢ إلى ٤٨٠، فاتح وداكن ──
  for (final (dev, width, dark, scale) in const <(String, double, bool, double)>[
    ('480 داكن', 480, true, 1.0),
    ('360', 360, false, 1.0),
    ('320×1.2', 320, false, 1.2),
    ('320×1.2 داكن', 320, true, 1.2),
  ]) {
    testWidgets('الشكل @$dev: الأربعة صغيرة بلا قصّ، والجزئيّ بحقله وشرائحه', (t) async {
      server.reply('GET', _data, 200, _activationData());
      if (scale != 1.0) {
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      }
      await pumpSim(t, SimVariant(width, dark: dark), home: (_) => simLauncher((c) => showActivateSheet(c, _sub())), settle: false);
      t.view.physicalSize = Size(width, 1500);
      t.view.devicePixelRatio = 1.0;
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.tap(find.text(simOpenLabel));
      for (var i = 0; i < 40; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await tap(t, 'محفظة المشترك');
      for (final pick in ['من رصيده', 'جزئي']) {
        await tap(t, pick);
        final tiles = find.descendant(of: find.byKey(const ValueKey('cust-sale-choices')), matching: find.byType(SheetChoiceTiles));
        expect(tiles, findsNWidgets(2));
        for (final w in t.widgetList<SheetChoiceTiles>(tiles)) {
          expect(w.compact, isTrue);
        }
        final cut = <String>[];
        for (final e in find.descendant(of: find.byKey(const ValueKey('cust-sale-choices')), matching: find.byType(RichText)).evaluate()) {
          final r = e.renderObject;
          if (r is RenderParagraph && r.didExceedMaxLines) cut.add(r.text.toPlainText());
        }
        expect(cut, isEmpty, reason: '$dev/$pick: تسمياتٌ مقصوصة');
        final note = t.renderObject<RenderBox>(find.byKey(const ValueKey('cust-sale-note')));
        expect(note.size.width, greaterThan(150), reason: 'الشرح بعرض القسم');
        expect(t.takeException(), isNull, reason: '$dev/$pick: فيض');
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    });
  }
}
