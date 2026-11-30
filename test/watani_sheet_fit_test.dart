import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// ورقة تفعيل الوطني بلا نصٍّ مقصوص (٣٠ نوفمبر — المالك: «صلح قصّ كلفة الباقة بالوطني»): على ٣٢٠ وخطّ ١٫٢ كان سطر
/// «كلفة الباقة عند المشروع الوطني» يُقصّ بـ«…» لأنّ تسميات صفوف [SheetRowsGroup] سطرٌ واحد. التسمية الآن تنزل سطراً ثانياً
/// والمبلغ بجانبها كاملاً — قاعدة المالك: لا نصّ يُقصّ ولا رقم (320–480 × 1.2).
///
/// الفحص يمرّ على الورقة كلّها لا السطر وحده: كلّ نصٍّ فيها بكلّ طريقة دفع («محفظتي» ونقدي/دين/جزئي، «محفظة المشترك» وثمن
/// القسيمة، «بطاقة»، ومعاينة «شهران» بعروضها)، فاتحاً وداكناً.
const _idx = '13293073';
const _data = '/api/v2/subscribers/$_idx/activation-data';
const _quote = '/api/v2/subscribers/$_idx/activation-quote';
const _label = 'المشروع الوطني';
const _costLabel = 'كلفة الباقة عند $_label';

Map<String, dynamic> _activationData() => {
      'success': true,
      'data': {
        'idx': _idx, 'username': 'dev-user', 'profile_name': 'BASIC', 'profile_id': 11, 'user_price': 40000,
        'price_after_discount': 40000, 'base_price': 40000, 'current_balance': -1250000, 'manager_balance': 1478063,
        'provider': 'watani', 'provider_label': _label,
        'packages': [{'id': 11, 'name': 'BASIC', 'price': 40000, 'cost': 35000, 'days': 30}],
        'package_change_allowed': false, 'package_change_timing': ['now'],
        'card_payment': true,
        'months_options': [1, 2, 3, 6],
        'customer_wallet': {'balance': 50000, 'price': 35000, 'enough': true, 'topup': true, 'agent_pay': true},
      },
    };

Map<String, dynamic> _quoteData() => {
      'success': true,
      'data': {
        'months': 2, 'cost': 59000, 'single_month_cost': 35000,
        'offers': [
          {'description': 'عرض الوطني الجديد', 'discount': 11000, 'percentage': null, 'valid_to': '2027-11-18'},
        ],
        'offers_discount': 11000, 'monthly_price': 40000, 'price': 80000, 'sale_price_missing': false, 'blocked': null,
        'manager_balance': 1478063, 'new_expiration': '2027-01-02',
      },
    };

Subscriber _sub() => Subscriber.fromJson({'idx': _idx, 'username': 'dev-user', 'firstname': 'مشترك', 'profile_id': 11, 'profile_name': 'BASIC'});

/// كلّ نصٍّ ظاهرٍ قُصّ («…» أو تجاوز أسطره).
List<String> _clipped(WidgetTester t) {
  final out = <String>[];
  for (final e in find.byType(RichText).evaluate()) {
    final r = e.renderObject;
    if (r is RenderParagraph && r.hasSize && r.didExceedMaxLines) out.add(r.text.toPlainText());
  }
  return out;
}

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': 'watani:2963757', 'auth.admin_username': 'owner'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet('watani', label: _label);
  });

  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  // ── صفّ المجموعة نفسه: تسميةٌ طويلة بجانب مبلغٍ طويل في أضيق عرض ──
  for (final scale in const [1.0, 1.2]) {
    testWidgets('SheetRowsGroup ×$scale: التسمية الطويلة تنزل سطراً ثانياً بلا «…»، والمبلغ كاملٌ بسطرٍ واحد', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      t.view.physicalSize = const Size(320, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(const MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: SheetRowsGroup(rows: [
                SheetRowData(label: _costLabel, value: '1,250,000 IQD'),
                SheetRowData(label: 'رصيد', value: '0 IQD'),
              ]),
            ),
          ),
        ),
      ));
      await t.pump();
      expect(t.takeException(), isNull, reason: 'فيض');
      expect(_clipped(t), isEmpty);
      final label = t.renderObject<RenderParagraph>(find.descendant(of: find.text(_costLabel), matching: find.byType(RichText)));
      final value = t.renderObject<RenderParagraph>(find.descendant(of: find.text('1,250,000 IQD'), matching: find.byType(RichText)));
      final line = value.size.height;
      if (scale > 1.0) {
        expect(label.size.height, greaterThan(line * 1.5), reason: 'التسمية بسطرين على ٣٢٠ × ١٫٢');
      }
      expect(value.size.height, lessThan(line * 1.5), reason: 'المبلغ سطرٌ واحد');
      // المبلغ داخل حدود المجموعة كاملاً
      final group = t.getRect(find.byType(SheetRowsGroup));
      final v = t.getRect(find.text('1,250,000 IQD'));
      expect(group.left <= v.left && v.right <= group.right, isTrue, reason: 'المبلغ داخل الكارت');
    });
  }

  // ── بطاقة الباقة: «المبلغ المطلوب» بسطر المبلغ حين يتّسع، وفوقه حين يضيق — والمبلغ عند طرفه بحجمه ──
  for (final (width, scale, stacked) in const <(double, double, bool)>[(320, 1.2, true), (480, 1.0, false)]) {
    testWidgets('SheetPlanCard @${width.toInt()}×$scale: ${stacked ? 'التسمية فوق المبالغ' : 'سطرٌ واحد'} بلا قصّ', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      t.view.physicalSize = Size(width, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(const MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: SheetPlanCard(
                planLabel: 'الباقة', planName: 'BASIC', durationLabel: 'شهران',
                amountLabel: 'المبلغ المطلوب', amount: '80,000 IQD', strikethrough: '91,000',
              ),
            ),
          ),
        ),
      ));
      await t.pump();
      expect(t.takeException(), isNull, reason: 'فيض');
      expect(_clipped(t), isEmpty);
      final card = t.getRect(find.byType(SheetPlanCard));
      final label = t.getRect(find.text('المبلغ المطلوب'));
      final amount = t.getRect(find.text('80,000 IQD'));
      final strike = t.getRect(find.text('91,000'));
      for (final r in [label, amount, strike]) {
        expect(card.left <= r.left && r.right <= card.right, isTrue, reason: 'داخل البطاقة');
      }
      if (stacked) {
        expect(label.bottom, lessThanOrEqualTo(amount.top + 1), reason: 'التسمية فوق المبلغ');
      } else {
        expect(label.top < amount.bottom && amount.top < label.bottom, isTrue, reason: 'بسطرٍ واحد');
      }
      expect(amount.left - card.left, lessThan(40), reason: 'المبلغ عند الطرف الأيسر كما كان');
      // المبلغ بحجمه (لا تصغير) — ارتفاع سطر ٢٢ بالمقياس
      expect(amount.height, greaterThan(22 * scale), reason: 'المبلغ بحجمه');
    });
  }

  // ── الورقة كلّها: ٣٢٠ × ١٫٢ إلى ٤٨٠، فاتح وداكن ──
  for (final (dev, width, dark, scale) in const <(String, double, bool, double)>[
    ('320×1.2', 320, false, 1.2),
    ('320×1.2 داكن', 320, true, 1.2),
    ('360×1.2', 360, false, 1.2),
    ('390', 390, false, 1.0),
    ('480 داكن', 480, true, 1.0),
  ]) {
    testWidgets('ورقة الوطني @$dev: «$_costLabel» كاملة ولا نصّ مقصوص بكلّ طرق الدفع', (t) async {
      server.reply('GET', _data, 200, _activationData());
      server.reply('GET', _quote, 200, _quoteData());
      if (scale != 1.0) {
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      }
      await pumpSim(t, SimVariant(width, dark: dark), home: (_) => simLauncher((c) => showActivateSheet(c, _sub())), settle: false);
      t.view.physicalSize = Size(width, 2600);
      t.view.devicePixelRatio = 1.0;
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.tap(find.text(simOpenLabel));
      for (var i = 0; i < 40; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }

      Future<void> tap(String label) async {
        final f = find.text(label);
        expect(f, findsWidgets, reason: label);
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pump();
        await t.pumpAndSettle();
      }

      void check(String step) {
        expect(t.takeException(), isNull, reason: '$dev/$step: فيض');
        expect(_clipped(t), isEmpty, reason: '$dev/$step: نصٌّ مقصوص');
      }

      expect(find.text(_costLabel), findsOneWidget, reason: 'سطر الكلفة بنصّه الكامل');
      check('محفظتي');
      for (final pick in ['دين', 'جزئي', 'نقدي']) {
        await tap(pick);
        check('محفظتي/$pick');
      }
      await tap('شهران');
      expect(server.calls('GET', _quote), isNotEmpty, reason: 'معاينة الأشهر');
      check('شهران');
      await tap('شهر');
      await tap('محفظة المشترك');
      for (final pick in ['من رصيده', 'جزئي']) {
        await tap(pick);
        check('محفظة المشترك/$pick');
      }
      await tap('بطاقة');
      check('بطاقة');
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    });
  }
}
