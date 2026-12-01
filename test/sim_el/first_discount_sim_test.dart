import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/cards_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/add_subscriber_sheet.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_harness.dart';

/// «خصم أوّل تفعيل» (٢٩ نوفمبر ٢٠٢٦ — الخادم `server/firstDiscount.js`) بالشيتات الحقيقيّة أمام خادمٍ وهميّ، كلّ حالةٍ × (٣٢٠ · ٣٦٠ · ٣٩٠)
/// × (فاتح · داكن) ولقطتها في `shots/first_discount/`:
///   • ايرث لنك (رصيد أونلاين، دين): «5» ⇒ المطلوب 30,000 من Economy 35,000، والسعر قبله والخصم سطران، والدين بعد الإضافة 30,000،
///     والطلب يحمل first_discount=5000.
///   • الموظّف بلا صلاحيّته: المفتاح مقفلٌ بسببه (لا مخفيّ).
///   • ساس فور: «5» ⇒ «الخصم 5,000 · السعر بعده 40,000 35,000» والطلب يحمل الخصم؛ والمفتاح مطفأ بالخادم ⇒ لا حقل ولا خصم بالجسم.
///   • نافذة التفعيل: «خصم أوّل تفعيل» سطرٌ وحده بجانب خصم المشترك.
const _screen = 'first_discount';
const _createPath = '/api/v2/subscribers';
const _statusPath = '/api/v2/first-discount/status';
const _suffix = '@alnoor-net';

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  Finder field(String hint) => find.widgetWithText(TextField, hint);

  Future<void> reveal(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
  }

  String lineText(WidgetTester t) {
    final line = find.byKey(const ValueKey('first-discount-line'));
    return t
        .widgetList<Text>(find.descendant(of: line, matching: find.byType(Text)))
        .map((w) => (w.textSpan?.toPlainText() ?? w.data ?? '').replaceAll(RegExp(r'[\u2066-\u2069\u200E\u200F]'), ''))
        .join(' | ');
  }

  Future<void> turnOn(WidgetTester t, String amount) async {
    await reveal(t, find.byKey(const ValueKey('first-discount-toggle')));
    await t.tap(find.byKey(const ValueKey('first-discount-toggle')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('first-discount-amount')), amount);
    await t.pumpAndSettle();
  }

  group('ايرث لنك', () {
    setUp(() async {
      server = await simSetUp();
      ProviderService.debugSet('earthlink');
      server.reply('GET', '/api/v2/el/create-options', 200, {
        'success': true,
        'data': {
          'user_suffix': _suffix,
          'packages': [
            {'id': '7', 'name': 'Economy', 'price': 35000, 'cost_price': 20000},
            {'id': '8', 'name': 'Standard', 'price': 45000, 'cost_price': 28000},
          ],
          'deposit_balance': 100000,
          'test_count': 0,
          'methods': {'deposit': true, 'card': true, 'test': true},
        },
      });
      server.reply('POST', '/api/v2/el/check-username', 200, {
        'success': true,
        'data': {'available': true, 'user_id': 'ali1$_suffix'},
      });
      server.reply('POST', _createPath, 200, {
        'success': true,
        'data': {'username': 'ali1$_suffix', 'idx': 9, 'first_discount': {'amount': 5000, 'applied': true, 'saved': true}},
      });
      server.reply('GET', _statusPath, 200, {'success': true, 'enabled': true, 'allowed': true, 'max': 10000000});
    });

    Future<void> open(WidgetTester t, SimVariant v) async {
      await pumpSim(t, v, home: (_) => simLauncher((c) => showAddSubscriberSheet(c)));
      await simOpen(t);
    }

    Future<void> fillDeposit(WidgetTester t) async {
      await t.enterText(field('الاسم'), 'علي');
      await t.enterText(field('07XX XXX XXXX'), '07701234567');
      await t.enterText(field('ahmed'), 'ali1');
      await t.enterText(field('••••••••'), 'pw123456');
      await t.pump(const Duration(milliseconds: 600));
      await t.pumpAndSettle();
      await t.enterText(field('كلمة مرور الإيداع'), 'dep-pass');
      await t.pumpAndSettle();
      final pick = find.text('اختر الباقة');
      await reveal(t, pick);
      await t.tap(pick);
      await t.pumpAndSettle();
      await t.tap(find.textContaining('Economy').last);
      await t.pumpAndSettle();
    }

    simCase(_screen, 'el_deposit_on', (t, v) async {
      await open(t, v);
      await fillDeposit(t);
      expect(find.byKey(const ValueKey('first-discount-amount')), findsNothing, reason: 'مطفأ افتراضاً');
      await turnOn(t, '٥');
      expect(lineText(t), contains('الخصم IQD 5,000')); // «عممها» (١ ديسمبر)
      expect(lineText(t), contains('السعر بعده 35,000 IQD 30,000'));
      // «المبلغ المطلوب» بعده، والسعر قبله والخصم سطران، والدين بعد الإضافة 30,000
      expect(find.textContaining('30,000'), findsWidgets);
      expect(find.text('السعر قبل الخصم'), findsOneWidget);
      expect(find.text('خصم أوّل تفعيل'), findsWidgets);
      await reveal(t, find.byKey(const ValueKey('first-discount')));
      await simCheck(t, v, _screen, 'el_deposit_on');
      // الإرسال
      final submit = find.text('إضافة المشترك');
      await reveal(t, submit);
      await t.tap(submit);
      await t.pumpAndSettle();
      final sent = server.calls('POST', _createPath);
      expect(sent, hasLength(1));
      final body = Map<String, dynamic>.from(sent.single.data as Map);
      expect(body['first_discount'], 5000);
      expect(body['payment_type'], 'debt');
      await simDrain(t);
    });

    simCase(_screen, 'el_locked', (t, v) async {
      server.reply('GET', _statusPath, 200, {
        'success': true, 'enabled': true, 'allowed': false, 'max': 10000000,
        'locked_reason': 'يحتاج صلاحيّة «خصم أوّل تفعيل» من مديرك',
      });
      await open(t, v);
      final f = find.byKey(const ValueKey('first-discount'));
      await reveal(t, f);
      expect(find.textContaining('يحتاج صلاحيّة'), findsOneWidget);
      final sw = t.widget<Switch>(find.descendant(of: f, matching: find.byType(Switch)));
      expect(sw.onChanged, isNull);
      await simCheck(t, v, _screen, 'el_locked');
    });
  });

  group('ساس فور', () {
    setUp(() async {
      server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@test'});
      ProviderService.debugSet(null);
      server.reply('GET', '/api/v2/packages', 200, {
        'success': true,
        'data': [
          {'id': 9, 'name': 'FTTH 40', 'price': 40000},
          {'id': 10, 'name': 'FTTH 50', 'price': 50000},
        ],
      });
      server.reply('POST', _createPath, 200, {'success': true, 'data': {'username': 'new1'}});
      server.reply('GET', _statusPath, 200, {'success': true, 'enabled': true, 'allowed': true, 'max': 10000000});
    });

    Future<void> open(WidgetTester t, SimVariant v) async {
      await pumpSim(t, v, home: (_) => simLauncher((c) => showAddSubscriberSheet(c)));
      await simOpen(t);
      expect(find.text('مشترك جديد'), findsOneWidget);
    }

    Future<void> fill(WidgetTester t) async {
      await t.enterText(field('مثال: ahmed@rezz'), 'new1');
      await t.enterText(field('••••••••'), 'p4ss');
      // القائمة المنسدلة نفسها (نصّ «اختر الباقة» تحت IgnorePointer)
      final pick = find.byType(DropdownButton<int>);
      await reveal(t, pick);
      await t.tap(pick);
      await t.pumpAndSettle();
      await t.tap(find.textContaining('FTTH 40').last);
      await t.pumpAndSettle();
    }

    simCase(_screen, 'sas_on', (t, v) async {
      await open(t, v);
      await fill(t);
      await turnOn(t, '5');
      expect(lineText(t), contains('الخصم IQD 5,000')); // «عممها» (١ ديسمبر)
      expect(lineText(t), contains('السعر بعده 40,000 IQD 35,000'));
      await reveal(t, find.byKey(const ValueKey('first-discount')));
      await simCheck(t, v, _screen, 'sas_on');
      // أكبر من السعر ⇒ خطأ، والإرسال يقف بالخطأ نفسه
      await t.enterText(find.byKey(const ValueKey('first-discount-amount')), '50');
      await t.pumpAndSettle();
      expect(find.text('الخصم أكبر من سعر الباقة'), findsWidgets);
      await t.enterText(find.byKey(const ValueKey('first-discount-amount')), '5');
      await t.pumpAndSettle();
      final submit = find.text('إضافة المشترك');
      await reveal(t, submit);
      await t.tap(submit);
      await t.pumpAndSettle();
      final sent = server.calls('POST', _createPath);
      expect(sent, hasLength(1));
      expect(Map<String, dynamic>.from(sent.single.data as Map)['first_discount'], 5000);
      await simDrain(t);
    });

    simCase(_screen, 'sas_off', (t, v) async {
      server.reply('GET', _statusPath, 200, {'success': true, 'enabled': false, 'allowed': false, 'max': 10000000});
      await open(t, v);
      expect(find.byKey(const ValueKey('first-discount')), findsNothing);
      await fill(t);
      final submit = find.text('إضافة المشترك');
      await reveal(t, submit);
      await t.tap(submit);
      await t.pumpAndSettle();
      final body = Map<String, dynamic>.from(server.calls('POST', _createPath).single.data as Map);
      expect(body.containsKey('first_discount'), isFalse, reason: 'الطلب كما كان حرفاً');
      await simDrain(t);
    });
  });

  group('نافذة التفعيل', () {
    setUp(() async {
      server = await simSetUp();
      ProviderService.debugSet('earthlink');
      CardsState.reset();
    });

    Subscriber sub() => Subscriber.fromJson({
          'idx': '55',
          'username': 'ali1@alnoor-net',
          'firstname': 'علي',
          'lastname': 'حسن',
          'profile_id': 7,
          'profile_name': 'Economy',
          'notes': '-15000',
          'enabled': 1,
          'expiration': '2026-10-12 10:00:00',
        });

    void data({required num discount, required num first}) {
      server.reply('GET', '/api/v2/subscribers/55/activation-data', 200, {
        'success': true,
        'data': {
          'idx': '55',
          'username': 'ali1@alnoor-net',
          'provider': 'earthlink',
          'profile_id': 7,
          'profile_name': 'Economy',
          'user_price': 35000,
          'base_price': 35000,
          'discount_amount': discount,
          'first_discount': first,
          'price_after_discount': 35000 - discount,
          'price_source': 'normal',
          'custom_price': null,
          'needs_repricing': false,
          'manager_cost': 20000,
          'current_balance': 0,
          'manager_balance': 250000,
          'reward_points': 0,
          'expiration': '2026-10-12 10:00:00',
          'activation_methods': {'credit': true, 'deposit': true, 'card': true},
          'cards': {'enabled': false, 'profile_id': 7, 'profile_name': 'Economy', 'available': null},
          'packages': [
            {'id': 7, 'name': 'Economy', 'price': 35000, 'cost': 20000},
          ],
          'package_change_allowed': true,
        },
      });
    }

    simCase(_screen, 'activate_first_only', (t, v) async {
      data(discount: 5000, first: 5000);
      await pumpSim(t, v, home: (_) => simLauncher((c) => showActivateSheet(c, sub())));
      await simOpen(t);
      final row = find.text('خصم أوّل تفعيل');
      await reveal(t, row);
      expect(row, findsOneWidget);
      expect(find.textContaining('-5,000'), findsWidgets);
      await simCheck(t, v, _screen, 'activate_first_only');
    });

    simCase(_screen, 'activate_both', (t, v) async {
      data(discount: 7000, first: 5000);
      await pumpSim(t, v, home: (_) => simLauncher((c) => showActivateSheet(c, sub())));
      await simOpen(t);
      final row = find.text('خصم أوّل تفعيل');
      await reveal(t, row);
      expect(row, findsOneWidget);
      expect(find.textContaining('-2,000'), findsWidgets, reason: 'خصم المشترك الدائم وحده');
      expect(find.textContaining('-5,000'), findsWidgets);
      await simCheck(t, v, _screen, 'activate_both');
    });
  });
}
