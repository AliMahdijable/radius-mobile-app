import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/auto_activate_api.dart';
import 'package:rad_mysvcs/api/debt_cutoff_manual_api.dart' show DcmMode;
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/widgets/permission_locked.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/auto_activate/auto_activate_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «التفعيل التلقائي» (المالك ١٠ ديسمبر: «اضافة ميزة التفعيل المجدول التلقائي لمشتركين معينين مع اضافة شعار للوكيل بقرب تفعيلهم» +
/// «ولازم تضيف الدفع والاشعار قبل كم يوم … وتخلي بيها صلاحيه للموظفين» — الخادم ffbaf389، الموقع 7357f87b):
///   • النصوص: الموعد بتوقيت بغداد، سطر الحال وآخر نتيجة.
///   • صفحة المشترك: زرّ «التفعيل التلقائي» بموعده حين الميزة مفتوحة ⇒ الورقة ⇒ الحفظ بجسمه (الدفع، الإشعار قبل كم يوم)؛ الموظّف بلا
///     صلاحيّته يراه مقفلاً حين الميزة مفتوحة؛ مطفأةٌ ⇒ لا زرّ.
///   • الورقة: التحقّق (جزئيّ بلا مبلغ، أيّامٌ فوق الحدّ ⇒ لا حفظ)، «ألغِ هذه المرّة»، «إيقاف».
///   • الشاشة: كلّ المجدولين مرتّبين، وإشعار «تفعيل تلقائي» يفتحها.
Map<String, Object?> _row() => {
      'idx': '4411',
      'username': 'ali.k@sn',
      'firstname': 'علي',
      'lastname': 'كريم',
      'phone': '07801112233',
      'profile_name': 'Economy',
      'profile_id': 7,
      'expiration': '2026-12-15 14:30:00',
      'remaining_days': 5,
      'online_status': 1,
      'enabled': 1,
      'notes': '0',
    };

Map<String, dynamic> _rule({
  String idx = '4411',
  String? name = 'علي كريم',
  String username = 'ali.k@sn',
  String mode = 'expiry',
  bool repeat = true,
  String payment = 'non-cash',
  int? partial,
  int notifyDays = 1,
  bool enabled = true,
  String? nextAt = '2026-12-15T11:30:00.000Z',
  bool skipped = false,
  String? lastStatus,
  String? lastMessage,
  int? dueDays,
  String? dueMode,
}) =>
    {
      'idx': idx,
      'username': username,
      'name': name,
      'mode': mode,
      'runAt': mode == 'date' ? nextAt : null,
      'repeat': repeat,
      'payment': payment,
      'partialAmount': partial,
      'notifyDays': notifyDays,
      'enabled': enabled,
      'nextAt': nextAt,
      'skipped': skipped,
      'lastStatus': lastStatus,
      'lastMessage': lastMessage,
      'lastRunAt': null,
      if (dueDays != null) 'dueDays': dueDays,
      if (dueMode != null) 'dueMode': dueMode,
    };

/// ردّ «موعد التسديد» للمشترك (server/debtCutoff dueOfSub — الشكل نفسه).
Map<String, Object?> _due({bool supported = true, bool exempt = false, String mode = 'disable', bool canDisable = true}) => {
      'success': true,
      'supported': supported,
      'data': supported
          ? {'sub': '4411', 'exempt': exempt, 'mode': mode, 'days': 7, 'presets': [3, 7, 14], 'max_days': 90, 'remind_times': 3,
              'remind_gap_days': 3, 'due_hour': 12, 'today': '2026-12-14', 'item': null, 'can_set': true, 'can_disable': canDisable}
          : null,
    };

void main() {
  group('النصوص', () {
    test('القاعدة من الخادم، والموعد بتوقيت بغداد', () {
      final r = AaRule.fromJson(_rule(payment: 'partial-cash', partial: 10000, lastStatus: 'applied', lastMessage: 'تم التفعيل'));
      expect(r.payment, AaPayment.partial);
      expect(r.partialAmount, 10000);
      expect(r.display, 'علي كريم');
      expect(aaWhen(r.nextAt), 'يوم 15/12 الساعة 2:30 م');
      expect(aaWhenShort(r.nextAt), '15/12 2:30م');
      expect(aaHeadline(r).text, 'يتفعّل تلقائياً يوم 15/12 الساعة 2:30 م — جزئيّاً IQD 10,000 والباقي دين');
      expect(aaHeadline(r).ok, isTrue);
      expect(aaLastText(r), 'آخر مرّة: تمّ التفعيل — تم التفعيل');
      expect(aaHeadline(AaRule.fromJson(_rule(skipped: true))).text, startsWith('ألغيته لهالمرّة'));
      expect(aaHeadline(AaRule.fromJson(_rule(nextAt: null))).text, 'ينتظر تفعيلك اليدويّ — ثمّ يعود تلقائيّاً');
      expect(aaLastText(AaRule.fromJson(_rule(lastStatus: 'unknown', lastMessage: 'x'))), 'آخر مرّة: غير مؤكَّد — تأكّد من انتهائه قبل أن تفعّله يدويّاً');
      expect(aaNotifyLabel(0), 'قبل التفعيل بـ٣ ساعات');
      expect(aaNotifyLabel(3), 'قبله بـ3 أيّام');
      expect(AaPayment.debt.wire, 'non-cash');
      expect(AaPaymentX.of('cash'), AaPayment.cash);
    });

    test('«موعد التسديد» بالقاعدة (١٤ ديسمبر): الحقلان وسطر الحال؛ القديمة والنقديّة كما كانتا', () {
      final r = AaRule.fromJson(_rule(dueDays: 7, dueMode: 'remind'));
      expect((r.dueDays, r.dueMode), (7, DcmMode.remind));
      expect(aaHeadline(r).text, 'يتفعّل تلقائياً يوم 15/12 الساعة 2:30 م — دين على المشترك · موعد التسديد بعد أسبوع');
      expect(AaRule.fromJson(_rule(dueDays: 3)).dueMode, DcmMode.disable);
      expect(aaHeadline(AaRule.fromJson(_rule(dueDays: 3))).text, endsWith(' · موعد التسديد بعد 3 أيام'));
      final old = AaRule.fromJson(_rule());
      expect((old.dueDays, old.dueMode), (null, null));
      expect(aaHeadline(old).text, 'يتفعّل تلقائياً يوم 15/12 الساعة 2:30 م — دين على المشترك');
      expect(aaHeadline(AaRule.fromJson(_rule(payment: 'cash', dueDays: 7))).text, endsWith('— نقداً'));
    });
  });

  late SimServer server;
  setUpAll(simSetUpAll);
  setUp(() async {
    server = await simSetUp();
    SubscribersApi.clearAllCaches();
    AutoActivateState.reset();
  });
  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    AutoActivateState.reset();
  });

  const v = SimVariant(320, dark: false);
  Finder tile() => find.byKey(const ValueKey('sub-auto-activate'));

  Future<void> openDetail(WidgetTester t) async {
    final sub = Subscriber.fromJson(Map<String, dynamic>.from(_row()));
    await pumpSim(t, v, home: (_) => SubscriberDetailScreen(sub: sub), settle: false);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
  }

  Future<void> openMoreTo(WidgetTester t, Finder target) async {
    await t.tap(find.text('المزيد'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.scrollUntilVisible(target, 200, scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  }

  void serve({required bool on, List<Map<String, dynamic>> rules = const [], bool supported = true}) {
    server.reply('GET', '/api/v2/auto-activate', 200, {
      'success': true,
      'enabled': on,
      'supported': supported,
      'notifyDaysMax': 30,
      'rules': rules,
    });
    server.reply('GET', '/api/v2/auto-activate/marks', 200, {'success': true, 'enabled': on, 'marks': {}});
    server.on('PUT', '/api/v2/auto-activate/4411', (o) {
      final b = Map<String, dynamic>.from(o.data as Map);
      return SimReply(200, {
        'success': true,
        'rule': _rule(payment: '${b['payment']}', notifyDays: (b['notifyDays'] as num).round(), partial: b['partialAmount'] as int?, repeat: b['repeat'] == true),
      });
    });
    server.on('POST', '/api/v2/auto-activate/4411/skip', (o) => SimReply(200, {'success': true, 'rule': _rule(skipped: (o.data as Map)['skip'] == true)}));
    server.reply('DELETE', '/api/v2/auto-activate/4411', 200, {'success': true, 'deleted': true});
  }

  testWidgets('المدير: الزرّ بموعده ⇒ الورقة ⇒ نقداً وقبل ٣ أيّام ⇒ PUT بجسمه، والزرّ بالقاعدة الجديدة', (t) async {
    serve(on: true, rules: [_rule()]);
    await openDetail(t);
    expect(server.calls('GET', '/api/v2/auto-activate').single.queryParameters, {'idx': '4411'});
    await openMoreTo(t, tile());
    expect(find.descendant(of: tile(), matching: find.text('التفعيل التلقائي')), findsOneWidget);
    expect(find.descendant(of: tile(), matching: find.text('15/12 2:30م')), findsOneWidget);
    await t.tap(tile());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('aa-sheet')), findsOneWidget);
    expect(find.text('يتفعّل تلقائياً يوم 15/12 الساعة 2:30 م — دين على المشترك'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('aa-pay-cash')));
    await t.pump();
    await t.ensureVisible(find.byKey(const ValueKey('aa-notify-3')));
    await t.tap(find.byKey(const ValueKey('aa-notify-3')));
    await t.pump();
    await t.tap(find.descendant(of: find.byKey(const ValueKey('aa-save')), matching: find.text('حفظ التعديل')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.bodies('PUT', '/api/v2/auto-activate/4411'), [
      {'mode': 'expiry', 'repeat': true, 'payment': 'cash', 'notifyDays': 3},
    ]);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('aa-sheet')), findsNothing);
    await close(t);
  });

  testWidgets('بلا قاعدة: «تشغيل التفعيل التلقائي» بتاريخٍ لازمه موعد؛ وجزئيٌّ بلا مبلغ ⇒ لا حفظ', (t) async {
    serve(on: true);
    await openDetail(t);
    await openMoreTo(t, tile());
    await t.tap(tile());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('تشغيل التفعيل التلقائي'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('aa-pay-partial')));
    await t.pump();
    await t.tap(find.descendant(of: find.byKey(const ValueKey('aa-save')), matching: find.text('تشغيل التفعيل التلقائي')));
    await t.pump(const Duration(seconds: 1));
    expect(server.calls('PUT', '/api/v2/auto-activate/4411'), isEmpty, reason: 'جزئيٌّ بلا مبلغ');
    await t.enterText(find.byKey(const ValueKey('aa-partial')), '١٠٠٠٠');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('aa-mode-date')));
    await t.pump();
    await t.tap(find.descendant(of: find.byKey(const ValueKey('aa-save')), matching: find.text('تشغيل التفعيل التلقائي')));
    await t.pump(const Duration(seconds: 1));
    expect(server.calls('PUT', '/api/v2/auto-activate/4411'), isEmpty, reason: 'بتاريخٍ بلا موعد');
    await t.tap(find.byKey(const ValueKey('aa-mode-expiry')));
    await t.pump();
    await t.enterText(find.byKey(const ValueKey('aa-notify-days')), '45');
    await t.pump();
    expect(find.text('من 0 إلى 30 يوماً'), findsOneWidget);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('aa-save')), matching: find.text('تشغيل التفعيل التلقائي')));
    await t.pump(const Duration(seconds: 1));
    expect(server.calls('PUT', '/api/v2/auto-activate/4411'), isEmpty, reason: 'أيّامٌ فوق الحدّ');
    await t.enterText(find.byKey(const ValueKey('aa-notify-days')), '0');
    await t.pump();
    await t.tap(find.descendant(of: find.byKey(const ValueKey('aa-save')), matching: find.text('تشغيل التفعيل التلقائي')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.bodies('PUT', '/api/v2/auto-activate/4411'), [
      {'mode': 'expiry', 'repeat': true, 'payment': 'partial-cash', 'partialAmount': 10000, 'notifyDays': 0},
    ]);
    await close(t);
  });

  testWidgets('«ألغِ هذه المرّة» و«إيقاف» من الورقة', (t) async {
    serve(on: true, rules: [_rule()]);
    await openDetail(t);
    await openMoreTo(t, tile());
    await t.tap(tile());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byKey(const ValueKey('aa-skip')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.bodies('POST', '/api/v2/auto-activate/4411/skip'), [{'skip': true}]);
    await openMoreTo(t, tile());
    expect(find.descendant(of: tile(), matching: find.text('ملغى لهالمرّة')), findsOneWidget);
    await t.tap(tile());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byKey(const ValueKey('aa-stop')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.calls('DELETE', '/api/v2/auto-activate/4411'), hasLength(1));
    await close(t);
  });

  // «موعد التسديد» بعد التفعيل (١٤ ديسمبر — المالك: «لازم نكمل كلشي حبي»): قسمه بالورقة لدفعٍ يبقى فيه دين، بأيّام القاعدة أو اقتراح الخادم.
  testWidgets('«موعد التسديد» بالورقة: قاعدةٌ بأسبوعين «تذكير فقط» ⇒ مختارةٌ وسطرها؛ ٣ أيّام و«يُوقَف» ⇒ PUT بهما', (t) async {
    serve(on: true, rules: [_rule(dueDays: 14, dueMode: 'remind')]);
    server.reply('GET', '/api/v2/debt-cutoff/due/sub', 200, _due());
    await openDetail(t);
    await openMoreTo(t, tile());
    await t.tap(tile());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.calls('GET', '/api/v2/debt-cutoff/due/sub').single.queryParameters, {'idx': '4411', 'username': 'ali.k@sn'});
    expect(find.text('يتفعّل تلقائياً يوم 15/12 الساعة 2:30 م — دين على المشترك · موعد التسديد بعد أسبوعين'), findsOneWidget);
    expect(find.byKey(const ValueKey('aa-due')), findsOneWidget);
    expect(find.text('موعد التسديد بعد التفعيل'), findsOneWidget);
    expect(find.byKey(const ValueKey('debt-due-date')), findsNothing, reason: 'لا «تاريخ…» بالقاعدة');
    expect(find.text('لا يُوقَف — يصله تذكيرٌ بالتسديد بعد أسبوعين من التفعيل ثمّ كلّ 3 أيام (3 مرّات)'), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('debt-due-preset-3')));
    await t.tap(find.byKey(const ValueKey('debt-due-preset-3')));
    await t.pump();
    await t.ensureVisible(find.byKey(const ValueKey('debt-due-mode')));
    await t.tap(find.descendant(of: find.byKey(const ValueKey('debt-due-mode')), matching: find.text('يُوقَف')));
    await t.pump();
    expect(find.text('يُوقَف بعد 3 أيام من التفعيل إن لم يسدّد — يصله تنبيهٌ قبلها بيوم، ويرجع وحده عند السداد'), findsOneWidget);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('aa-save')), matching: find.text('حفظ التعديل')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.bodies('PUT', '/api/v2/auto-activate/4411'), [
      {'mode': 'expiry', 'repeat': true, 'payment': 'non-cash', 'notifyDays': 1, 'dueDays': 3, 'dueMode': 'disable'},
    ]);
    await close(t);
  });

  testWidgets('«موعد التسديد» بالورقة: «نقداً» ⇒ لا قسم ولا حقلان؛ والميزة غير متاحة للصفحة ⇒ لا قسم والحفظ كما كان', (t) async {
    serve(on: true, rules: [_rule()]);
    server.reply('GET', '/api/v2/debt-cutoff/due/sub', 200, _due(supported: false));
    await openDetail(t);
    await openMoreTo(t, tile());
    await t.tap(tile());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.calls('GET', '/api/v2/debt-cutoff/due/sub'), hasLength(1));
    expect(find.byKey(const ValueKey('aa-due')), findsOneWidget, reason: 'الغلاف موجود');
    expect(find.text('موعد التسديد بعد التفعيل'), findsNothing, reason: 'غير متاحة ⇒ لا قسم');
    await t.tap(find.descendant(of: find.byKey(const ValueKey('aa-save')), matching: find.text('حفظ التعديل')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.bodies('PUT', '/api/v2/auto-activate/4411'), [
      {'mode': 'expiry', 'repeat': true, 'payment': 'non-cash', 'notifyDays': 1},
    ]);
    await close(t);
  });

  testWidgets('«موعد التسديد» بالورقة: قاعدةٌ نقديّة ⇒ لا سؤال؛ «دين» ⇒ يُسأل ويظهر باقتراح الخادم (أسبوع، «يُوقَف»)؛ «نقداً» ثانيةً ⇒ يختفي', (t) async {
    serve(on: true, rules: [_rule(payment: 'cash')]);
    server.reply('GET', '/api/v2/debt-cutoff/due/sub', 200, _due());
    await openDetail(t);
    await openMoreTo(t, tile());
    await t.tap(tile());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.calls('GET', '/api/v2/debt-cutoff/due/sub'), isEmpty, reason: 'النقد بلا موعد');
    expect(find.text('موعد التسديد بعد التفعيل'), findsNothing);
    await t.tap(find.byKey(const ValueKey('aa-pay-debt')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.calls('GET', '/api/v2/debt-cutoff/due/sub'), hasLength(1));
    expect(find.text('موعد التسديد بعد التفعيل'), findsOneWidget);
    expect(find.byKey(const ValueKey('debt-due-mode')), findsNothing, reason: '«بلا موعد» افتراضيّاً — اختياريّ');
    await t.ensureVisible(find.byKey(const ValueKey('debt-due-preset-7')));
    await t.tap(find.byKey(const ValueKey('debt-due-preset-7')));
    await t.pump();
    expect(find.text('يُوقَف بعد أسبوع من التفعيل إن لم يسدّد — يصله تنبيهٌ قبلها بيوم، ويرجع وحده عند السداد'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('aa-pay-cash')));
    await t.pump();
    expect(find.text('موعد التسديد بعد التفعيل'), findsNothing);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('aa-save')), matching: find.text('حفظ التعديل')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.bodies('PUT', '/api/v2/auto-activate/4411'), [
      {'mode': 'expiry', 'repeat': true, 'payment': 'cash', 'notifyDays': 1},
    ]);
    await close(t);
  });

  testWidgets('«موعد التسديد» بالورقة اختياريّ: «دين» بلا موعد ⇒ PUT بلا حقلَيه؛ وقاعدةٌ بموعد ثمّ «بلا موعد» ⇒ يُمسح', (t) async {
    serve(on: true, rules: [_rule(payment: 'cash')]);
    server.reply('GET', '/api/v2/debt-cutoff/due/sub', 200, _due());
    await openDetail(t);
    await openMoreTo(t, tile());
    await t.tap(tile());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byKey(const ValueKey('aa-pay-debt')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('debt-due-none')), findsOneWidget);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('aa-save')), matching: find.text('حفظ التعديل')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(server.bodies('PUT', '/api/v2/auto-activate/4411'), [
      {'mode': 'expiry', 'repeat': true, 'payment': 'non-cash', 'notifyDays': 1},
    ]);
    await close(t);

    serve(on: true, rules: [_rule(dueDays: 14, dueMode: 'remind')]);
    server.reply('GET', '/api/v2/debt-cutoff/due/sub', 200, _due());
    await openDetail(t);
    await openMoreTo(t, tile());
    await t.tap(tile());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('debt-due-mode')), findsOneWidget, reason: 'قاعدته بموعدها ⇒ مختار');
    await t.ensureVisible(find.byKey(const ValueKey('debt-due-none')));
    await t.tap(find.byKey(const ValueKey('debt-due-none')));
    await t.pump();
    expect(find.byKey(const ValueKey('debt-due-mode')), findsNothing);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('aa-save')), matching: find.text('حفظ التعديل')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final puts = server.bodies('PUT', '/api/v2/auto-activate/4411');
    expect(puts, hasLength(2));
    expect(puts.last, {'mode': 'expiry', 'repeat': true, 'payment': 'non-cash', 'notifyDays': 1}, reason: '«بلا موعد» ⇒ بلا dueDays (يُمسح)');
    await close(t);
  });

  testWidgets('الموظّف بلا صلاحيّته: الزرّ مقفلٌ بمكانه (الميزة مفتوحة) بلا قراءة القواعد؛ والمطفأة ⇒ لا زرّ', (t) async {
    PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true});
    serve(on: true, rules: [_rule()]);
    await openDetail(t);
    expect(server.calls('GET', '/api/v2/auto-activate'), isEmpty);
    expect(server.calls('GET', '/api/v2/auto-activate/marks'), hasLength(1));
    await openMoreTo(t, tile());
    expect(find.descendant(of: tile(), matching: find.byType(PermLockIcon)), findsOneWidget);
    await t.tap(tile(), warnIfMissed: false);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('aa-sheet')), findsNothing);
    await close(t);

    PermissionsService.debugReset();
    serve(on: false);
    await openDetail(t);
    await t.tap(find.text('المزيد'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(tile(), findsNothing);
    await close(t);
  });

  testWidgets('الشاشة: المجدولون مرتّبين (القادم ثمّ المنتظر ثمّ المتوقّف)، والنقر يفتح الورقة', (t) async {
    final list = AaList.fromJson({
      'enabled': true,
      'supported': true,
      'notifyDaysMax': 30,
      'rules': [
        _rule(idx: '3', name: 'متوقّف', enabled: false, nextAt: null),
        _rule(idx: '2', name: 'منتظر', nextAt: null, lastStatus: 'unknown'),
        _rule(idx: '1', name: 'قادم'),
      ],
    });
    await pumpSim(t, v, home: (_) => AutoActivateScreen(load: () async => AaResult(ok: true, data: list)), settle: false);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    final y = [for (final k in ['1', '2', '3']) t.getTopLeft(find.byKey(ValueKey('aa-row-$k'))).dy];
    expect(y[0] < y[1] && y[1] < y[2], isTrue, reason: '$y');
    expect(find.text('آخر مرّة: غير مؤكَّد — تأكّد من انتهائه قبل أن تفعّله يدويّاً'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('aa-row-1')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('aa-sheet')), findsOneWidget);
    await close(t);
  });

  testWidgets('الشاشة: مطفأة للصفحة أو شركةٌ غير مدعومة ⇒ سطرها', (t) async {
    await pumpSim(t, v,
        home: (_) => AutoActivateScreen(load: () async => AaResult(ok: true, data: AaList.fromJson({'enabled': false, 'supported': true}))),
        settle: false);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('التفعيل التلقائي غير مفتوحٍ لصفحتك بعد'), findsOneWidget);
    await close(t);
    await pumpSim(t, v,
        home: (_) => AutoActivateScreen(
            load: () async => AaResult(ok: true, data: AaList.fromJson({'enabled': true, 'supported': false, 'reason': 'التفعيل التلقائي متاحٌ لشركات الساس الآن — شركتك تجي بعدين'}))),
        settle: false);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('التفعيل التلقائي متاحٌ لشركات الساس الآن — شركتك تجي بعدين'), findsOneWidget);
    await close(t);
  });

  testWidgets('نقرة إشعار «التفعيل التلقائي» ⇒ الشاشة؛ وغيره لا', (t) async {
    serve(on: true, rules: [_rule()]);
    final key = GlobalKey<NavigatorState>();
    await pumpSim(t, v, home: (_) => Navigator(key: key, onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => const SizedBox())), settle: false);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(await openAutoActivatePush(key.currentState!, {'type': 'renew_request'}), isFalse);
    final opened = openAutoActivatePush(key.currentState!, {'type': 'auto_activate', 'stage': 'soon', 'idx': '4411'});
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(AutoActivateScreen), findsOneWidget);
    expect(find.text('علي كريم'), findsOneWidget);
    key.currentState!.pop();
    await t.pump(const Duration(seconds: 1));
    expect(await opened, isTrue);
    await close(t);
  });
}
