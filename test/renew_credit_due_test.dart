import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/renew_requests_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart' show SheetQuickChip;
import 'package:rad_mysvcs/screens/renew/renew_settings_card.dart';
import 'package:rad_mysvcs/screens/renew/renew_widgets.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «موعد التسديد بالآجل» (١٤ ديسمبر ٢٠٢٦ — المالك: «تمام ابدي بالاقتراح، بلا موعد افتراضي»):
///
/// - الإعداد: «أقصى مدّة للتسديد» تحت خيارات «بالآجل» — «بلا موعد» افتراضاً، والاختيار ⇒ PUT { credit_due_max } وحده.
/// - الطلب: «اختار أن يسدّد خلال 3 أيام من التفعيل» تحت دينه، وبنافذة «تفعيل الآن» موعده مختارٌ سلفاً («اختاره المشترك…») والوكيل
///   يغيّره أو يشيله؛ مدّةٌ خارج الثلاثة (يومين) تظهر زرّاً مختاراً؛ والتأكيد ثمّ الضبط باختياره.
/// - طلبٌ بلا اختيار (نسخةٌ قديمة) أو بالتحويل ⇒ كما كان.
const _v = SimVariant(390, dark: false);
String _clean(String s) => s.replaceAll(RegExp('[\u2066-\u2069]'), '');

Map<String, dynamic> _settings({int? dueMax, bool credit = true, bool dueKnown = true}) => {
      'success': true, 'available': true, 'can_use': true, 'can_edit': true, 'enabled': true, 'exec': true,
      'zaincash': '07701234567', 'master': null, 'note': null,
      'credit_available': true, 'credit_enabled': credit, 'credit_block_debtors': false, 'credit_max_months': 1, 'credit_own': true,
      'credit_fee_available': true,
      if (dueKnown) 'credit_due_max': dueMax,
    };

String _iso(Duration ago) => DateTime.now().toUtc().subtract(ago).toIso8601String();

Map<String, dynamic> _req({int? dueDays, String pay = 'credit'}) => {
      'id': 41, 'status': 'pending', 'kind': 'renew', 'months': 1,
      'package': {'id': '7', 'name': 'B-Economy', 'same': true}, 'unit_price': 35000, 'amount': 35000, 'pay_method': pay,
      'created_at': _iso(const Duration(minutes: 4)), 'company_code': 'supernet',
      'subscriber': {'idx': '41', 'username': 'g4@popq3', 'name': 'حسين فرحان'}, 'current_package': 'B-Economy', 'via': 'app',
      'image': {'available': false}, if (pay == 'credit') 'debt_before': 0,
      if (dueDays != null) 'due_days': dueDays,
    };

Map<String, dynamic> _chk() => {
      'kind': 'renew', 'ok': true, 'force': false, 'blocked': null, 'method': 'credit',
      'months': 1, 'remaining': 1, 'done': 0, 'price': 35000, 'need': 35000, 'balance': 1750000,
      'cards': {'enabled': false, 'available': null},
      'pay': {'type': 'non-cash', 'via': 'cash', 'credit_fee': 0},
      'lines': [
        {'level': 'ok', 'text': 'يُسجَّل ديناً عليه (بالآجل)'},
      ],
      'expect': {'method': 'credit', 'remaining': 1, 'price': 35000, 'force': false, 'pay_type': 'non-cash', 'via': 'cash', 'fee': 0},
    };

Map<String, dynamic> _dueInfo() => {
      'success': true,
      'supported': true,
      'data': {'sub': '41', 'exempt': false, 'mode': 'disable', 'days': 7, 'presets': [3, 7, 14], 'max_days': 90, 'remind_times': 3,
        'remind_gap_days': 3, 'due_hour': 12, 'today': '2026-12-14', 'item': null, 'can_set': true, 'can_disable': true},
    };

Map<String, dynamic> _dueItem(String ymd) => {
      'id': 9, 'idx': '41', 'username': 'g4@popq3', 'name': 'حسين فرحان', 'run_at': DateTime.parse('${ymd}T09:00:00Z').millisecondsSinceEpoch,
      'warn': true, 'status': 'pending', 'debt': 35000, 'done_at': null, 'message': null, 'created_by': 'admin@m', 'mode': 'disable',
      'source': 'due', 'due_at': DateTime.parse('${ymd}T09:00:00Z').millisecondsSinceEpoch, 'reminds': 0,
    };

void main() {
  test('النموذج: credit_due_max من الحدود المسموحة وحدها، وdue_days موجبٌ معقول وحده؛ وغيابهما = null كما كان', () {
    for (final d in kRenewDueMaxChoices) {
      expect(RenewAccess.fromJson(_settings(dueMax: d)).creditDueMax, d);
    }
    for (final bad in [0, 4, 6, 31, -1]) {
      expect(RenewAccess.fromJson(_settings(dueMax: bad)).creditDueMax, isNull, reason: '$bad');
    }
    expect(RenewAccess.fromJson(_settings()).creditDueMax, isNull);
    expect(RenewRequest.fromJson(_req(dueDays: 3))!.dueDays, 3);
    expect(RenewRequest.fromJson(_req())!.dueDays, isNull);
    for (final bad in [0, -2, 200]) {
      expect(RenewRequest.fromJson(_req(dueDays: bad))!.dueDays, isNull, reason: '$bad');
    }
    expect([1, 2, 3, 5, 7, 10, 14, 30].map(renewDueLabel).map(_clean).toList(),
        ['يوم', 'يومين', '3 أيام', '5 أيام', 'أسبوع', '10 أيام', 'أسبوعين', 'شهر']);
  });

  late SimServer server;
  setUpAll(simSetUpAll);
  setUp(() async {
    RenewRequestsState.reset();
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@m'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    server.reply('GET', '/api/v2/portal/renew-requests', 200, {'success': true, 'items': <Object>[], 'counts': {'pending': 0, 'accepted': 0}});
  });
  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  Future<void> tapKey(WidgetTester t, String key) async {
    final f = find.byKey(ValueKey(key));
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  // ── الإعداد ──

  Future<void> openCard(WidgetTester t) async {
    await pumpSim(t, _v, home: (_) => const Scaffold(body: SingleChildScrollView(child: RenewSettingsCard())));
    await t.pump();
    await t.pumpAndSettle();
  }

  bool selected(WidgetTester t, String key) => t.widget<ChoiceChip>(find.byKey(ValueKey(key))).selected;

  testWidgets('الإعداد: «بلا موعد» افتراضاً؛ «أسبوع» ⇒ PUT { credit_due_max: 7 } وحده والبطاقة بالجواب؛ «بلا موعد» ⇒ null', (t) async {
    server.reply('GET', '/api/v2/portal/renew-settings', 200, _settings());
    final saved = <Map<String, dynamic>>[];
    int? next = 7;
    server.on('PUT', '/api/v2/portal/renew-settings', (r) {
      saved.add(Map<String, dynamic>.from(r.data as Map));
      return SimReply(200, _settings(dueMax: next));
    });
    await openCard(t);
    expect(find.byKey(const ValueKey('renew-credit-due-title')), findsOneWidget);
    expect(selected(t, 'renew-credit-due-none'), isTrue);
    expect(_clean(t.widget<Text>(find.byKey(const ValueKey('renew-credit-due-desc'))).data!),
        'بلا موعد — لا يُسأل المشترك، وتحدّد الموعد أنت عند التفعيل إن شئت');
    for (final d in kRenewDueMaxChoices) {
      expect(find.byKey(ValueKey('renew-credit-due-$d')), findsOneWidget, reason: '$d');
    }
    await tapKey(t, 'renew-credit-due-7');
    expect(saved, [
      {'credit_due_max': 7},
    ]);
    expect(selected(t, 'renew-credit-due-7'), isTrue);
    expect(selected(t, 'renew-credit-due-none'), isFalse);
    expect(_clean(t.widget<Text>(find.byKey(const ValueKey('renew-credit-due-desc'))).data!),
        'يختار المشترك متى يسدّد خلال أسبوع من التفعيل، وإن لم يسدّد بالموعد يتوقّف اشتراكه ويرجع وحده حين يسدّد');
    expect(find.text('أقصى مدّة للتسديد: أسبوع'), findsOneWidget, reason: 'رسالة الحفظ');
    next = null;
    await tapKey(t, 'renew-credit-due-none');
    expect(saved.last, {'credit_due_max': null});
    expect(selected(t, 'renew-credit-due-none'), isTrue);
    await simDrain(t);
  });

  testWidgets('الإعداد: خادمٌ أقدم بلا الحقل ⇒ لا قسم «أقصى مدّة للتسديد» (لا اختيارٌ يُرفض حفظه)', (t) async {
    server.reply('GET', '/api/v2/portal/renew-settings', 200, _settings(dueKnown: false));
    await openCard(t);
    expect(find.byKey(const ValueKey('renew-credit-options')), findsOneWidget);
    expect(find.byKey(const ValueKey('renew-credit-due-title')), findsNothing);
    expect(RenewAccess.fromJson(_settings(dueKnown: false)).creditDueAvailable, isFalse);
    expect(RenewAccess.fromJson(_settings()).creditDueAvailable, isTrue);
    await simDrain(t);
  });

  testWidgets('الإعداد: «بالآجل» موقوف ⇒ لا خيارات ولا «أقصى مدّة للتسديد»', (t) async {
    server.reply('GET', '/api/v2/portal/renew-settings', 200, _settings(credit: false, dueMax: 7));
    await openCard(t);
    expect(find.byKey(const ValueKey('renew-credit-due-title')), findsNothing);
    await simDrain(t);
  });

  // ── الطلب و«تفعيل الآن» ──

  const pre = '/api/v2/portal/renew-requests/41/precheck';
  const exe = '/api/v2/portal/renew-requests/41/execute';

  Future<void> openReq(WidgetTester t, RenewRequest r) async {
    server.reply('GET', '/api/v2/portal/renew-settings', 200, _settings(dueMax: 7));
    RenewRequestsState.debugSet(RenewSnapshot(access: RenewAccess.fromJson(_settings(dueMax: 7)), items: [r], pending: 1));
    await pumpSim(t, _v, home: (_) => simLauncher((c) => showRenewRequestSheet(c, r)));
    await simOpen(t);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
  }

  bool chipOn(WidgetTester t, String key) {
    final f = find.byKey(ValueKey(key));
    expect(f, findsOneWidget, reason: key);
    return t.widget<SheetQuickChip>(f).selected;
  }

  testWidgets('طلبٌ بالآجل باختيار المشترك (3 أيام): سطره بالطلب، ومختارٌ سلفاً بالنافذة، والتأكيد ثمّ الضبط بتاريخه', (t) async {
    server.reply('GET', '/api/v2/debt-cutoff/due/sub', 200, _dueInfo());
    server.reply('POST', '/api/v2/debt-cutoff/due', 200, {'success': true, 'marked': true, 'item': _dueItem('2026-12-17')});
    server.reply('GET', pre, 200, {'success': true, 'check': _chk()});
    server.reply('POST', exe, 200, {
      'success': true,
      'message': 'فُعّل وأُبلغ المشترك',
      'result': {'status': 'applied', 'done': 1, 'months': 1, 'message': 'فُعّل وأُبلغ المشترك'},
      'request': {..._req(dueDays: 3), 'status': 'done', 'done_source': 'executed'},
    });
    await openReq(t, RenewRequest.fromJson(_req(dueDays: 3))!);
    expect(_clean(t.widget<Text>(find.byKey(const ValueKey('renew-credit-due-41'))).data!), 'اختار أن يسدّد خلال 3 أيام من التفعيل');
    expect(_clean(t.widget<Text>(find.byKey(const ValueKey('renew-exec-due-chosen'))).data!), 'اختاره المشترك: 3 أيام من التفعيل — يمكنك تغييره');
    expect(chipOn(t, 'debt-due-preset-3'), isTrue, reason: 'مختارٌ سلفاً');
    expect(chipOn(t, 'debt-due-none'), isFalse);
    expect(find.text('الخميس 2026/12/17'), findsOneWidget);
    await tapKey(t, 'renew-exec');
    expect(find.descendant(of: find.byKey(const ValueKey('renew-exec-confirm')), matching: find.text('الخميس 2026/12/17 · يُوقَف')), findsOneWidget);
    expect(server.calls('POST', '/api/v2/debt-cutoff/due'), isEmpty, reason: 'لا شيء قبل «نعم»');
    await tapKey(t, 'renew-exec-yes');
    expect(server.calls('POST', exe), hasLength(1));
    expect(server.bodies('POST', '/api/v2/debt-cutoff/due'), [
      {'idx': '41', 'username': 'g4@popq3', 'due_date': '2026-12-17', 'mode': 'disable', 'name': 'حسين فرحان'},
    ]);
    await simDrain(t);
  });

  testWidgets('اختيار المشترك خارج الثلاثة (يومين): زرٌّ مختارٌ بمكانه، والوكيل يشيله ⇒ «بلا موعد» ولا ضبط', (t) async {
    server.reply('GET', '/api/v2/debt-cutoff/due/sub', 200, _dueInfo());
    server.reply('POST', '/api/v2/debt-cutoff/due', 200, {'success': true, 'marked': true, 'item': _dueItem('2026-12-16')});
    server.reply('GET', pre, 200, {'success': true, 'check': _chk()});
    server.reply('POST', exe, 200, {
      'success': true,
      'message': 'فُعّل وأُبلغ المشترك',
      'result': {'status': 'applied', 'done': 1, 'months': 1, 'message': 'فُعّل وأُبلغ المشترك'},
      'request': {..._req(dueDays: 2), 'status': 'done', 'done_source': 'executed'},
    });
    await openReq(t, RenewRequest.fromJson(_req(dueDays: 2))!);
    expect(chipOn(t, 'debt-due-preset-2'), isTrue);
    expect(find.text('الأربعاء 2026/12/16'), findsOneWidget);
    await tapKey(t, 'debt-due-none');
    expect(chipOn(t, 'debt-due-none'), isTrue);
    expect(find.text('الأربعاء 2026/12/16'), findsNothing);
    await tapKey(t, 'renew-exec');
    expect(find.descendant(of: find.byKey(const ValueKey('renew-exec-confirm')), matching: find.textContaining('2026/12/16')), findsNothing);
    await tapKey(t, 'renew-exec-yes');
    expect(server.calls('POST', exe), hasLength(1));
    expect(server.calls('POST', '/api/v2/debt-cutoff/due'), isEmpty, reason: 'شاله الوكيل ⇒ لا ضبط');
    await simDrain(t);
  });

  testWidgets('طلبٌ بالآجل بلا اختيار (نسخةٌ قديمة) ⇒ لا سطر، و«بلا موعد» افتراضاً كما كان', (t) async {
    server.reply('GET', '/api/v2/debt-cutoff/due/sub', 200, _dueInfo());
    server.reply('GET', pre, 200, {'success': true, 'check': _chk()});
    await openReq(t, RenewRequest.fromJson(_req())!);
    expect(find.byKey(const ValueKey('renew-credit-due-41')), findsNothing);
    expect(find.byKey(const ValueKey('renew-exec-due-chosen')), findsNothing);
    expect(chipOn(t, 'debt-due-none'), isTrue);
    await simDrain(t);
  });
}
