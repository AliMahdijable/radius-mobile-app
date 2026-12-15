import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/auto_activate_api.dart';
import 'package:rad_mysvcs/api/free_users_api.dart';
import 'package:rad_mysvcs/core/widgets/permission_locked.dart';
import 'package:rad_mysvcs/screens/auto_activate/auto_activate_screen.dart';
import 'package:rad_mysvcs/screens/free_users/free_users_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'sim_el/sim_harness.dart';

/// «التجديد التلقائي» لليوزرات الفري (١٥ ديسمبر — المالك: «لازم نخلي مثل جدول التفعيل تلقائي بالدين او نقدي او اجل حال اليوزر
/// العادي» ثمّ «تمام ابدي، ينطفي بوقته وسقف الدين اختياري»؛ الخادم f6cad870، الموقع 858ecf9a):
///   • النموذج: kind «free» و«سقف الدين» من الخادم، وسطر الحال «يُجدَّد تلقائياً شهراً…» بسقفه.
///   • صفحة الفري: «المزيد» ← «التجديد التلقائي» ⇒ الورقة بوضع الفري (لا «بتاريخ» ولا «موعد تسديد»، سقف الدين اختياريّ) ⇒ PUT بجسم
///     الموقع نفسه؛ سطر الحال على البطاقة حين تكون له قاعدة؛ الموظّف بلا صلاحيّته يراه مقفلاً؛ مطفأة ⇒ لا زرّ؛ شركةٌ لا تدعمه ⇒ مقفلٌ بسببه.
///   • قائمة «التفعيل التلقائي»: وسم «فري»، وقاعدته تُفتح بوضع الفري.
///   • لا قصّ ولا فيض ٣٢٠–٣٩٠ فاتحاً وداكناً، و٣٢٠ بخطٍّ ×١٫٢.

const _idx = '259672';

Map<String, dynamic> _item(int id, {String? name = 'محمد علي', String user = 'review@poox', String idx = _idx, String state = 'active'}) => {
      'id': id,
      'idx': idx,
      'username': user,
      'sub_name': name,
      'sub_phone': '077023920320',
      'price': 35000,
      'state': state,
      'paid_until': state == 'pending' ? null : '2026-12-26 12:33',
      'minutes_left': state == 'pending' ? null : 43000,
      'sas_enabled': state == 'active' ? 1 : 0,
      'last_error': null,
      'fail_count': 0,
      'holder_from': '2026-11-26 12:30',
    };

Map<String, dynamic> _list(List<Map<String, dynamic>> items) => {
      'success': true,
      'enabled': true,
      'family': 'sas4',
      'test': false,
      'items': items,
      'summary': {
        'active': items.where((x) => x['state'] == 'active').length,
        'expired': 0,
        'pending': items.where((x) => x['state'] == 'pending').length,
        'ending_soon': 0,
        'last30': {'sales': 0, 'total': 0, 'paid': 0, 'debt': 0},
      },
    };

/// قاعدةٌ كما يردّها الخادم (ruleOut): kind و maxDebt (السقف للفري وحده).
Map<String, dynamic> _rule({
  String idx = _idx,
  String? kind = kAaKindFree,
  int? maxDebt,
  String payment = 'non-cash',
  int? partial,
  bool repeat = true,
  int notifyDays = 1,
  bool enabled = true,
  String? nextAt = '2026-12-26T09:30:00.000Z',
  bool skipped = false,
  String? lastStatus,
  String? lastMessage,
}) =>
    {
      'idx': idx,
      'username': 'review@poox',
      'name': 'محمد علي',
      'mode': 'expiry',
      'runAt': null,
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
      'kind': kind,
      'maxDebt': maxDebt,
    };

const _head = 'يُجدَّد تلقائياً شهراً يوم 26/12 الساعة 12:30 م — دين على المشترك';
const _headCap = '$_head · سقف الدين IQD 50,000';

void main() {
  group('النموذج والنصوص', () {
    test('kind «free» وسقف الدين من الخادم؛ العاديّ بلا سقفٍ ولو وصل؛ صفرٌ = بلا سقف؛ الخادم الأقدم = عاديّ', () {
      final r = AaRule.fromJson(_rule(maxDebt: 50000));
      expect((r.isFree, r.kind, r.maxDebt), (true, 'free', 50000));
      final n = AaRule.fromJson(_rule(kind: null, maxDebt: 50000));
      expect((n.isFree, n.kind, n.maxDebt), (false, null, null));
      expect(AaRule.fromJson(_rule(maxDebt: 0)).maxDebt, isNull);
      expect(AaRule.fromJson(_rule(kind: 'other')).isFree, isFalse);
      final old = AaRule.fromJson(_rule()
        ..remove('kind')
        ..remove('maxDebt'));
      expect((old.isFree, old.maxDebt), (false, null), reason: 'خادمٌ أقدم بلا الحقلين');
    });

    test('سطر الحال: «يُجدَّد تلقائياً شهراً» بالدفع وسقف الدين إن ضُبط؛ الملغى والموقوف ونصّ الانتظار كالعاديّ', () {
      expect(aaHeadline(AaRule.fromJson(_rule())).text, _head);
      expect(aaHeadline(AaRule.fromJson(_rule())).ok, isTrue);
      expect(aaHeadline(AaRule.fromJson(_rule(maxDebt: 50000))).text, _headCap);
      expect(aaHeadline(AaRule.fromJson(_rule(maxDebt: 50000, payment: 'partial-cash', partial: 10000))).text,
          'يُجدَّد تلقائياً شهراً يوم 26/12 الساعة 12:30 م — جزئيّاً IQD 10,000 والباقي دين · سقف الدين IQD 50,000');
      expect(aaHeadline(AaRule.fromJson(_rule(payment: 'cash'))).text, endsWith('— نقداً'));
      expect(aaHeadline(AaRule.fromJson(_rule(skipped: true))).text, startsWith('ألغيته لهالمرّة'));
      expect(aaHeadline(AaRule.fromJson(_rule(enabled: false))).text, 'متوقّف — انتهت مرّته');
      const wait = 'غير مبيعٍ أو انتهت مدّته — يُجدَّد تلقائيّاً بعد أوّل بيعٍ يدويّ';
      expect(aaHeadline(AaRule.fromJson(_rule(nextAt: null, lastStatus: 'waiting_manual', lastMessage: wait))).text, wait);
      expect(aaNotifyLabel(0, free: true), 'قبل التجديد بـ٣ ساعات');
      expect(aaNotifyLabel(0), 'قبل التفعيل بـ٣ ساعات');
      expect(aaNotifyLabel(2, free: true), 'قبله بيومين');
    });
  });

  group('صفحة اليوزرات الفري', () {
    late SimServer server;
    setUpAll(simSetUpAll);
    setUp(() async {
      FreeUsersState.reset();
      AutoActivateState.reset();
      PermissionsService.debugSet(isEmployee: false);
      server = await simSetUp(secure: {'auth.admin_id': '2251', 'auth.admin_username': 'admin@poox'});
    });
    tearDown(() {
      PermissionsService.debugReset();
      AutoActivateState.reset();
    });

    void serveAa({bool on = true, bool supported = true, String? reason, List<Map<String, dynamic>> rules = const []}) {
      server.reply('GET', '/api/v2/auto-activate', 200, {
        'success': true,
        'enabled': on,
        'supported': supported,
        if (reason != null) 'reason': reason,
        'notifyDaysMax': 30,
        'rules': rules,
      });
      server.reply('GET', '/api/v2/auto-activate/marks', 200, {'success': true, 'enabled': on, 'marks': {}});
      server.on('PUT', '/api/v2/auto-activate/$_idx', (o) {
        final b = Map<String, dynamic>.from(o.data as Map);
        return SimReply(200, {
          'success': true,
          'rule': _rule(payment: '${b['payment']}', maxDebt: b['maxDebt'] as int?, repeat: b['repeat'] == true, notifyDays: (b['notifyDays'] as num).round()),
        });
      });
      server.reply('DELETE', '/api/v2/auto-activate/$_idx', 200, {'success': true, 'deleted': true});
    }

    Future<void> open(WidgetTester t, {SimVariant v = const SimVariant(390, dark: false)}) async {
      await pumpSim(t, v, home: (_) => const FreeUsersScreen());
      await t.pumpAndSettle();
    }

    Future<void> openMore(WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey('free-btn-more-1')));
      await t.pumpAndSettle();
      expect(find.text('إجراءات أخرى'), findsOneWidget);
    }

    Finder saveBtn(String label) => find.descendant(of: find.byKey(const ValueKey('aa-save')), matching: find.text(label));

    testWidgets('المدير بلا قاعدة: لا سطر؛ «المزيد» ← «التجديد التلقائي» ⇒ ورقة الفري (لا «بتاريخ» ولا «موعد تسديد») ⇒ PUT بسقف الدين', (t) async {
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1)]));
      serveAa();
      await open(t);
      expect(server.calls('GET', '/api/v2/auto-activate'), hasLength(1));
      expect(find.byKey(const ValueKey('free-auto-status-1')), findsNothing, reason: 'بلا قاعدة ⇒ لا سطر');
      for (final b in ['sell-1', 'hist-1', 'stmt-1', 'more-1']) {
        expect(find.byKey(ValueKey('free-btn-$b')), findsOneWidget, reason: 'البلاطات الأربع كما هي ($b)');
      }
      expect(find.byKey(const ValueKey('free-btn-auto-1')), findsNothing, reason: 'الزرّ في «المزيد» لا على البطاقة');
      await openMore(t);
      expect(find.byKey(const ValueKey('free-btn-auto-1')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('free-btn-auto-1')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('aa-sheet')), findsOneWidget);
      expect(find.text('التجديد التلقائي — فري'), findsOneWidget);
      expect(find.text('متى يُجدَّد'), findsOneWidget);
      expect(find.byKey(const ValueKey('aa-mode-date')), findsNothing, reason: 'الفري عند الانتهاء وحده');
      expect(find.byKey(const ValueKey('aa-mode-expiry')), findsNothing);
      expect(find.text('كلّ شهر'), findsOneWidget);
      expect(find.byKey(const ValueKey('aa-due')), findsNothing, reason: 'لا «موعد تسديد» للفري');
      expect(server.calls('GET', '/api/v2/debt-cutoff/due/sub'), isEmpty, reason: 'ولا قراءة له');
      expect(find.text('يصلك إشعار قبل التجديد'), findsOneWidget);
      expect(find.text('إذا بلغ دينه هذا المبلغ لا يُجدَّد ويُطفأ بموعده — اتركه فارغاً بلا سقف.'), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('aa-max-debt')));
      await t.enterText(find.byKey(const ValueKey('aa-max-debt')), '٥٠٠٠٠');
      await t.pump();
      // ما يردّه الخادم بعد الحفظ ⇒ سطر الحال على البطاقة
      serveAa(rules: [_rule(maxDebt: 50000)]);
      await t.tap(saveBtn('تشغيل التجديد التلقائي'));
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '/api/v2/auto-activate/$_idx'), [
        {'mode': 'expiry', 'repeat': true, 'payment': 'non-cash', 'notifyDays': 1, 'maxDebt': 50000},
      ]);
      expect(find.byKey(const ValueKey('aa-sheet')), findsNothing);
      expect(find.text('حُفظ التجديد التلقائي'), findsOneWidget);
      expect(server.calls('GET', '/api/v2/auto-activate'), hasLength(2), reason: 'القواعد من جديد');
      expect(find.descendant(of: find.byKey(const ValueKey('free-auto-status-1')), matching: find.text(_headCap)), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('قاعدةٌ قائمة: سطر حالها على البطاقة ⇒ نقرته الورقة بسقفها؛ مسح السقف ⇒ PUT بلا maxDebt؛ «إيقاف التجديد التلقائي» ⇒ DELETE', (t) async {
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1)]));
      serveAa(rules: [_rule(maxDebt: 50000)]);
      await open(t);
      final status = find.byKey(const ValueKey('free-auto-status-1'));
      expect(find.descendant(of: status, matching: find.text(_headCap)), findsOneWidget);
      await openMore(t);
      expect(find.descendant(of: find.byKey(const ValueKey('free-btn-auto-1')), matching: find.text('26/12 12:30م')), findsOneWidget,
          reason: 'سطر الزرّ بموعده القصير');
      Navigator.of(t.element(find.text('إجراءات أخرى'))).pop();
      await t.pumpAndSettle();
      await t.tap(status);
      await t.pumpAndSettle();
      expect(find.text('التجديد التلقائي — فري'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('aa-current')), matching: find.text(_headCap)), findsOneWidget);
      expect(t.widget<TextField>(find.byKey(const ValueKey('aa-max-debt'))).controller!.text, '50000');
      await t.ensureVisible(find.byKey(const ValueKey('aa-max-debt')));
      await t.enterText(find.byKey(const ValueKey('aa-max-debt')), '');
      await t.pump();
      await t.tap(saveBtn('حفظ التعديل'));
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '/api/v2/auto-activate/$_idx'), [
        {'mode': 'expiry', 'repeat': true, 'payment': 'non-cash', 'notifyDays': 1},
      ], reason: 'فارغ = بلا سقف (غائبٌ كالموقع)');
      await t.pump(const Duration(seconds: 6)); // رسالة «حُفظ» تزول قبل التالية (الرسائل بالدور)
      await t.pumpAndSettle();
      await t.tap(status);
      await t.pumpAndSettle();
      expect(find.text('إيقاف التجديد التلقائي'), findsOneWidget);
      serveAa();
      await t.tap(find.byKey(const ValueKey('aa-stop')));
      await t.pumpAndSettle();
      expect(server.calls('DELETE', '/api/v2/auto-activate/$_idx'), hasLength(1));
      expect(find.text('توقّف التجديد التلقائي'), findsOneWidget);
      expect(find.byKey(const ValueKey('free-auto-status-1')), findsNothing, reason: 'لا قاعدة بعد الإيقاف');
      await simDrain(t);
    });

    testWidgets('سقف الدين غير صالح (صفر، فوق ١٠٠ مليون) ⇒ رسالةٌ ولا حفظ؛ ثمّ مبلغٌ صالح ⇒ PUT به', (t) async {
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1)]));
      serveAa();
      await open(t);
      await openMore(t);
      await t.tap(find.byKey(const ValueKey('free-btn-auto-1')));
      await t.pumpAndSettle();
      const bad = 'اكتب مبلغاً من 1 إلى 100,000,000 أو اتركه فارغاً';
      for (final v in ['0', '999999999']) {
        await t.ensureVisible(find.byKey(const ValueKey('aa-max-debt')));
        await t.enterText(find.byKey(const ValueKey('aa-max-debt')), v);
        await t.pump();
        expect(find.text(bad), findsOneWidget, reason: v);
        await t.tap(saveBtn('تشغيل التجديد التلقائي'));
        await t.pumpAndSettle();
        expect(server.calls('PUT', '/api/v2/auto-activate/$_idx'), isEmpty, reason: 'لا حفظ بسقف $v');
      }
      await t.enterText(find.byKey(const ValueKey('aa-max-debt')), '25000');
      await t.pump();
      expect(find.text(bad), findsNothing);
      await t.tap(find.byKey(const ValueKey('aa-pay-cash')));
      await t.pump();
      await t.tap(saveBtn('تشغيل التجديد التلقائي'));
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '/api/v2/auto-activate/$_idx'), [
        {'mode': 'expiry', 'repeat': true, 'payment': 'cash', 'notifyDays': 1, 'maxDebt': 25000},
      ]);
      await simDrain(t);
    });

    testWidgets('الموظّف بلا صلاحيّته والميزة مفتوحة ⇒ الزرّ مقفلٌ بمكانه بـ«المزيد»، لا سطر ولا قراءة قواعد ولا طلب', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: const {'free.view': true, 'free.sell': true});
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1)]));
      serveAa(rules: [_rule(maxDebt: 50000)]);
      await open(t);
      expect(server.calls('GET', '/api/v2/auto-activate'), isEmpty, reason: 'بلا الصلاحيّة لا يقرأ القواعد');
      expect(server.calls('GET', '/api/v2/auto-activate/marks'), hasLength(1));
      expect(find.byKey(const ValueKey('free-auto-status-1')), findsNothing);
      await openMore(t);
      expect(find.descendant(of: find.byKey(const ValueKey('free-btn-auto-1')), matching: find.byType(PermLockIcon)), findsOneWidget);
      final before = server.requests.length;
      await t.tap(find.byKey(const ValueKey('free-btn-auto-1')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('aa-sheet')), findsNothing, reason: 'نقرة المقفل رسالةٌ وحدها');
      expect(server.requests.length, before);
      await simDrain(t);
    });

    testWidgets('الميزة مطفأة للصفحة ⇒ لا زرّ ولا سطر', (t) async {
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1)]));
      serveAa(on: false, rules: [_rule()]);
      await open(t);
      expect(find.byKey(const ValueKey('free-auto-status-1')), findsOneWidget, reason: 'القاعدة القائمة تُعرض كما هي');
      await openMore(t);
      expect(find.byKey(const ValueKey('free-btn-auto-1')), findsNothing);
      await simDrain(t);
    });

    testWidgets('شركةٌ لا تدعمه ⇒ الزرّ مقفلٌ بسبب الخادم، ولا ورقة', (t) async {
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1)]));
      serveAa(on: false, supported: false, reason: 'التفعيل التلقائي غير متاحٍ لشركتك بعد');
      await open(t);
      await openMore(t);
      expect(find.descendant(of: find.byKey(const ValueKey('free-btn-auto-1')), matching: find.byType(PermLockIcon)), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('free-btn-auto-1')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('aa-sheet')), findsNothing);
      expect(find.text('التفعيل التلقائي غير متاحٍ لشركتك بعد'), findsWidgets, reason: 'السبب برسالة القفل');
      await t.pump(const Duration(seconds: 6));
      await simDrain(t);
    });

    testWidgets('تعذّر قراءة القواعد ⇒ لا زرّ ولا سطر (لا حالٌ كاذبة)، والبيع يعمل', (t) async {
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1)]));
      server.reply('GET', '/api/v2/auto-activate', 500, {'success': false});
      await open(t);
      expect(find.byKey(const ValueKey('free-auto-status-1')), findsNothing);
      await openMore(t);
      expect(find.byKey(const ValueKey('free-btn-auto-1')), findsNothing);
      await simDrain(t);
    });

    for (final v in [...simVariants, const SimVariant(480, dark: false), const SimVariant(480, dark: true)]) {
      testWidgets('العرض @${v.tag}: البطاقة بسطر الحال (اسمٌ طويل وسقف) ثمّ الورقة — بلا فيض', (t) async {
        server.reply('GET', '/api/v2/free-users', 200, _list([_item(1, name: 'عبد الرحمن عبد الكريم الموسوي', user: 'admin@laith7-long-username')]));
        serveAa(rules: [_rule(maxDebt: 50000, payment: 'partial-cash', partial: 10000)]);
        await open(t, v: v);
        expect(t.takeException(), isNull);
        expect(find.byKey(const ValueKey('free-auto-status-1')), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('free-auto-status-1')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'الورقة');
        expect(find.text('التجديد التلقائي — فري'), findsOneWidget);
        await simDrain(t);
      });
    }

    testWidgets('العرض @320 بخطٍّ ×١٫٢: البطاقة والورقة بلا فيض', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1, name: 'عبد الرحمن عبد الكريم الموسوي')]));
      serveAa(rules: [_rule(maxDebt: 50000, payment: 'partial-cash', partial: 10000)]);
      await open(t, v: const SimVariant(320, dark: false));
      expect(t.takeException(), isNull);
      await t.tap(find.byKey(const ValueKey('free-auto-status-1')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.ensureVisible(find.byKey(const ValueKey('aa-max-debt')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await simDrain(t);
    });
  });

  group('قائمة «التفعيل التلقائي»', () {
    setUpAll(simSetUpAll);
    setUp(() async {
      AutoActivateState.reset();
      PermissionsService.debugSet(isEmployee: false);
      await simSetUp();
    });
    tearDown(() {
      PermissionsService.debugReset();
      AutoActivateState.reset();
    });

    testWidgets('وسم «فري» لقاعدة الفري وحدها، وقاعدته تُفتح بوضع الفري وسقفها', (t) async {
      final l = AaList.fromJson({
        'enabled': true,
        'supported': true,
        'notifyDaysMax': 30,
        'rules': [
          _rule(maxDebt: 50000),
          _rule(idx: '4411', kind: null, nextAt: '2026-12-27T09:30:00.000Z'),
        ],
      });
      await pumpSim(t, const SimVariant(320, dark: false), home: (_) => AutoActivateScreen(load: () async => AaResult(ok: true, data: l)));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('aa-row-free-$_idx')), findsOneWidget);
      expect(find.byKey(const ValueKey('aa-row-free-4411')), findsNothing, reason: 'العاديّ بلا وسم');
      expect(find.text(_headCap), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('aa-row-$_idx')));
      await t.pumpAndSettle();
      expect(find.text('التجديد التلقائي — فري'), findsOneWidget);
      expect(t.widget<TextField>(find.byKey(const ValueKey('aa-max-debt'))).controller!.text, '50000');
      expect(find.byKey(const ValueKey('aa-mode-date')), findsNothing);
      Navigator.of(t.element(find.byKey(const ValueKey('aa-sheet')))).pop();
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('aa-row-4411')));
      await t.pumpAndSettle();
      expect(find.text('التفعيل التلقائي'), findsWidgets, reason: 'العاديّ بعنوانه');
      expect(find.byKey(const ValueKey('aa-mode-date')), findsOneWidget);
      expect(find.byKey(const ValueKey('aa-max-debt')), findsNothing, reason: 'لا سقف للعاديّ');
      await simDrain(t);
    });
  });
}
