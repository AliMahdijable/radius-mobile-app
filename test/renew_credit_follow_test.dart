import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/renew_requests_api.dart';
import 'package:rad_mysvcs/screens/renew/renew_settings_card.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «بالآجل يتبع الرئيسي» (١٠ ديسمبر ٢٠٢٦ — المالك: «اي ابدي بيها، والزيادة تتبع الفرعي»؛ الخادم 0430e9e4، الموقع f317f81d) و«زيادة
/// الآجل» لا تظهر إلّا مع «التفعيل بالآجل» (المالك: «ما تظهر إلّا يفعّل تفعيل الآجل»):
///
/// - الفرعيّ الذي لم يقرّر: «يتبع الوكيل X (مفعّل عنده) — إن غيّرته هنا يصبح القرار قرارك» بقيم الوكيل.
/// - الفرعيّ الذي قرّر وله وكيلٌ يُتبع: «خلّيه يتبع الوكيل X» ⇒ PUT { credit_enabled: null } وحده.
/// - الوكيل: «يسري على مشتركي مدرائك الفرعيّين أيضاً (يتبعك منهم N) — عدا: Y (موقوف عنده)».
/// - «زيادة الآجل»: مع «بالآجل» مفعّلاً أو زيادةٍ محفوظة؛ وإلّا لا سطر.
const _v = SimVariant(390, dark: false);

Map<String, dynamic> _settings({
  bool credit = true,
  bool own = true,
  bool follows = false,
  Map<String, dynamic>? parent,
  List<Map<String, dynamic>>? subs,
  int? fee,
}) =>
    {
      'success': true, 'available': true, 'can_use': true, 'can_edit': true, 'enabled': true,
      'zaincash': '07701234567', 'master': null, 'note': null,
      'credit_available': true, 'credit_enabled': credit, 'credit_block_debtors': credit, 'credit_max_months': credit ? 1 : null,
      'credit_own': own,
      if (follows) 'credit_follows': true,
      if (parent != null) 'credit_parent': parent,
      if (subs != null) 'sub_pages': subs,
      'credit_fee_available': true,
      if (fee != null) 'credit_fee': fee,
    };

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '638', 'auth.admin_username': 'admin@moh30'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    server.reply('GET', '/api/v2/portal/renew-requests', 200, {'success': true, 'items': const []});
  });

  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  Future<void> open(WidgetTester t) async {
    await pumpSim(t, _v, home: (_) => const Scaffold(body: SingleChildScrollView(child: RenewSettingsCard())));
    await t.pump();
    await t.pumpAndSettle();
  }

  String textOf(WidgetTester t, String key) => t.widget<Text>(find.byKey(ValueKey(key))).data!;
  String clean(String s) => s.replaceAll(RegExp('[\u2066-\u2069]'), '');

  // ── النموذج والدالّتان ──

  test('النموذج: credit_own/credit_parent/credit_follows/sub_pages تُقرأ؛ الصفّ المعطوب يسقط؛ وغيابها كما كان', () {
    final a = RenewAccess.fromJson(_settings(own: false, follows: true, parent: {'page': '8', 'label': 'admin@bxto'}, subs: [
      {'page': '77', 'label': 'sub@x', 'credit': 'off'},
      {'page': '', 'label': 'x', 'credit': 'on'},
      {'page': '9', 'label': 'y', 'credit': 'maybe'},
      {'page': '10', 'credit': 'follows'},
    ]));
    expect((a.creditOwn, a.creditFollows, a.creditParent!.page, a.creditParent!.label), (false, true, '8', 'admin@bxto'));
    expect([for (final p in a.subPages) '${p.page}:${p.label}:${p.credit}'], ['77:sub@x:off', '10:10:follows']);
    final old = RenewAccess.fromJson({'available': true, 'credit_available': true, 'credit_enabled': true});
    expect((old.creditOwn, old.creditFollows, old.creditParent), (false, false, null));
    expect(old.subPages, isEmpty);
  });

  test('«زيادة الآجل» بالبطاقة: مع «بالآجل» مفعّلاً، أو زيادةٍ محفوظة؛ وإلّا لا — ومفتاحها المغلق لا شيء', () {
    RenewAccess a({bool enabled = true, bool credit = true, int? fee, bool avail = true}) => RenewAccess(
        available: true, enabled: enabled, creditEnabled: credit, creditFee: fee, creditFeeAvailable: avail);
    expect(renewFeeRowShown(a()), isTrue);
    expect(renewFeeRowShown(a(credit: false)), isFalse);
    expect(renewFeeRowShown(a(enabled: false)), isFalse, reason: '«طلب التجديد» موقوف ⇒ الآجل موقوف');
    expect(renewFeeRowShown(a(credit: false, fee: 5000)), isTrue, reason: 'زيادةٌ محفوظة تبقى ليزيلها');
    expect(renewFeeRowShown(a(avail: false)), isFalse);
  });

  test('سطر المدراء الفرعيّين: من يتبعك عددٌ، والمخالفون بأسمائهم وحالهم', () {
    RenewAccess a(bool credit, List<RenewSubPage> subs) => RenewAccess(available: true, creditEnabled: credit, subPages: subs);
    const off = RenewSubPage(page: '638', label: 'admin@moh30', credit: 'off');
    const fol = RenewSubPage(page: '2497', label: 'admin@hom', credit: 'follows');
    const on = RenewSubPage(page: '3001', label: 'admin@k7', credit: 'on');
    expect(clean(renewSubPagesLine(a(true, const [off, fol, on]))),
        'يسري على مشتركي مدرائك الفرعيّين أيضاً (يتبعك منهم 1) — عدا: admin@moh30 (موقوف عنده)');
    expect(clean(renewSubPagesLine(a(false, const [off, fol, on]))),
        'يسري على مشتركي مدرائك الفرعيّين أيضاً (يتبعك منهم 1) — عدا: admin@k7 (مفعّل عنده)');
    expect(clean(renewSubPagesLine(a(true, const [fol]))), 'يسري على مشتركي مدرائك الفرعيّين أيضاً (يتبعك منهم 1)');
    expect(clean(renewSubPagesLine(a(true, const [on]))), 'يسري على مشتركي مدرائك الفرعيّين أيضاً');
  });

  // ── البطاقة ──

  testWidgets('الفرعيّ التابع: «يتبع الوكيل admin@bxto (مفعّل عنده)…» بقيم الوكيل، ولا رابط رجوع', (t) async {
    server.reply('GET', '/api/v2/portal/renew-settings', 200,
        _settings(own: false, follows: true, parent: {'page': '8', 'label': 'admin@bxto'}));
    await open(t);
    expect(clean(textOf(t, 'renew-credit-follows')), 'يتبع الوكيل admin@bxto (مفعّل عنده) — إن غيّرته هنا يصبح القرار قرارك');
    expect(find.byKey(const ValueKey('renew-credit-follow')), findsNothing);
    expect(t.widget<Switch>(find.byKey(const ValueKey('renew-credit-switch'))).value, isTrue);
    expect(find.byKey(const ValueKey('renew-credit-options')), findsOneWidget, reason: 'خيارات الوكيل ظاهرة');
    await simDrain(t);
  });

  testWidgets('الفرعيّ الذي قرّر بنفسه: «خلّيه يتبع الوكيل» ⇒ PUT { credit_enabled: null } وحده، والبطاقة بالجواب', (t) async {
    server.reply('GET', '/api/v2/portal/renew-settings', 200,
        _settings(credit: false, own: true, parent: {'page': '8', 'label': 'admin@bxto'}));
    final saved = <Map<String, dynamic>>[];
    server.on('PUT', '/api/v2/portal/renew-settings', (r) {
      saved.add(Map<String, dynamic>.from(r.data as Map));
      return SimReply(200, _settings(own: false, follows: true, parent: {'page': '8', 'label': 'admin@bxto'}));
    });
    await open(t);
    expect(find.byKey(const ValueKey('renew-credit-follows')), findsNothing);
    expect(find.byKey(const ValueKey('renew-credit-fee-setting')), findsNothing, reason: '«بالآجل» موقوف وبلا زيادة ⇒ لا سطر زيادة');
    final link = find.byKey(const ValueKey('renew-credit-follow'));
    await t.ensureVisible(link);
    await t.pumpAndSettle();
    await t.tap(link);
    await t.pumpAndSettle();
    expect(saved, [
      {'credit_enabled': null}
    ]);
    expect(find.byKey(const ValueKey('renew-credit-follows')), findsOneWidget, reason: 'الجواب: يتبع');
    expect(find.byKey(const ValueKey('renew-credit-fee-setting')), findsOneWidget, reason: '«بالآجل» صار مفعّلاً ⇒ سطر الزيادة');
    await simDrain(t);
  });

  testWidgets('الوكيل: سطر مدرائه الفرعيّين بالمخالف، ولا «يتبع» ولا رابط', (t) async {
    server.reply('GET', '/api/v2/portal/renew-settings', 200, _settings(subs: [
      {'page': '638', 'label': 'admin@moh30', 'credit': 'off'},
      {'page': '2497', 'label': 'admin@hom', 'credit': 'follows'},
    ], fee: 5000));
    await open(t);
    expect(clean(textOf(t, 'renew-credit-subs')),
        'يسري على مشتركي مدرائك الفرعيّين أيضاً (يتبعك منهم 1) — عدا: admin@moh30 (موقوف عنده)');
    expect(find.byKey(const ValueKey('renew-credit-follows')), findsNothing);
    expect(find.byKey(const ValueKey('renew-credit-follow')), findsNothing);
    expect(find.byKey(const ValueKey('renew-credit-fee-setting')), findsOneWidget);
    await simDrain(t);
  });

  testWidgets('«زيادة الآجل»: موقوفٌ بلا زيادة ⇒ لا سطر؛ موقوفٌ بزيادةٍ محفوظة ⇒ السطر ليزيلها', (t) async {
    server.reply('GET', '/api/v2/portal/renew-settings', 200, _settings(credit: false, fee: 4000));
    await open(t);
    expect(find.byKey(const ValueKey('renew-credit-fee-setting')), findsOneWidget);
    await simDrain(t);
  });

  testWidgets('بلا حقول «يتبع» (خادمٌ أقدم): البطاقة كما كانت', (t) async {
    server.reply('GET', '/api/v2/portal/renew-settings', 200, {
      'success': true, 'available': true, 'can_use': true, 'can_edit': true, 'enabled': true,
      'credit_available': true, 'credit_enabled': true, 'credit_fee_available': true,
    });
    await open(t);
    for (final k in ['renew-credit-follows', 'renew-credit-follow', 'renew-credit-subs']) {
      expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
    }
    expect(find.byKey(const ValueKey('renew-credit-fee-setting')), findsOneWidget);
    await simDrain(t);
  });
}
