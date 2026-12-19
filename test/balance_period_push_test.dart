import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/balance_reports_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/models/app_notification.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/reports/balance_period_push.dart';
import 'package:rad_mysvcs/screens/reports/balance_period_screen.dart';
import 'package:rad_mysvcs/screens/reports/balance_reports_screen.dart';
import 'package:rad_mysvcs/services/balance_sub_names.dart';
import 'package:rad_mysvcs/services/notification_router.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'balance_reports/balance_fixture.dart';
import 'employee_ledger/ledger_fixture.dart' show LedgerDiskLoader;

/// «الفترة جاهزة للإغلاق» (١٩ ديسمبر — المالك: «يدزلي اشعار مباشرة ويكلي هل تحب غلق الفترة؟»؛ الخادم bc751eb0): نقرة الإشعار تفتح
/// تفاصيل الفترة ويُسأل فوقها «إغلاق الفترة؟» بحالها الآن — الإغلاق بالمسار نفسه الذي في القسم (POST …/close)، والإلغاء لا يكتب؛
/// أُغلقت قبل النقر ⇒ يُقال ولا سؤال؛ لم تعد مكتملة ⇒ يُقال كم بقي؛ حُذفت ⇒ يُقال والقائمة كما هي؛ موظّفٌ للعرض ⇒ لا سؤال.
void main() {
  late BalanceServer server;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    PermissionsService.debugReset();
    BalanceReportsState.reset();
    BalanceSubNames.probe = () async => 0;
    BalanceSubNames.loadAll = () async => null;
    BalanceSubNames.lookup = (_) async => const <Subscriber>[];
  });

  tearDown(() {
    PermissionsService.debugReset();
    BalanceReportsState.reset();
    BalanceSubNames.debugReset();
    NotificationRouter.reset();
  });

  void use(BalanceServer s) {
    server = s;
    ApiClient.dio.httpClientAdapter = s;
  }

  /// فترةٌ جارية بلغ محصَّلها مبلغها (2,000,000 = 1,700,000 نقداً + 300,000 تسديداً) وقبلها مغلقة — أو بحالٍ أخرى بالمفاتيح.
  BalanceServer ready({bool closed = false, num cash = 1700000}) {
    final s = BalanceServer();
    final older = balancePeriodJson(id: 3, start: balanceStart(60), closed: balanceStart(30, 12), amount: 1500000, cash: 1200000, paidIn: 300000, debts: 400000, open: 100000);
    final p = balancePeriodJson(id: 7, start: balanceStart(29), closed: closed ? balanceStart(1) : null, amount: 2000000, cash: cash, paidIn: 300000, debts: 500000, open: 200000);
    s.periods.addAll([older, p]);
    s.moves[3] = balanceMovesJson(older, 6);
    s.moves[7] = balanceMovesJson(p, 12);
    return s;
  }

  Widget app(GlobalKey<NavigatorState> nav) => EasyLocalization(
        supportedLocales: const [Locale('ar'), Locale('en')],
        path: 'assets/translations',
        startLocale: const Locale('ar'),
        fallbackLocale: const Locale('ar'),
        saveLocale: false,
        assetLoader: const LedgerDiskLoader(),
        child: Builder(
          builder: (c) => MaterialApp(
            navigatorKey: nav,
            locale: c.locale,
            supportedLocales: c.supportedLocales,
            localizationsDelegates: c.localizationDelegates,
            home: const Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: SizedBox())),
          ),
        ),
      );

  Future<void> settle(WidgetTester t, {int frames = 20}) async {
    for (var i = 0; i < frames; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> done(WidgetTester t) async {
    await t.pump(const Duration(seconds: 6));
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 1));
  }

  Map<String, String> push(Object id, {String kind = 'ready'}) => {'type': 'balance_period_ready', 'screen': 'balance_reports', 'period_id': '$id', 'kind': kind, 'ask_close': '1'};

  /// يفتح التطبيق ثمّ ينقر الإشعار (عبر الموجّه نفسه الذي تستعمله نقرة النظام وصندوق الوارد).
  Future<void> tapPush(WidgetTester t, Map<String, String> data, {double width = 400}) async {
    t.view.physicalSize = Size(width, 2400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(app(nav));
    await settle(t, frames: 3);
    NotificationRouter.attach(nav);
    NotificationRouter.markReady();
    NotificationRouter.handle(AppNotification.fromFcmPayload(messageId: 'bp-${data['period_id']}-${data['kind']}', title: 'فترة الشحن جاهزة للإغلاق', body: '…', data: data));
    await settle(t, frames: 30);
  }

  Finder k(String key) => find.byKey(ValueKey(key));
  Finder confirmSheet() => find.textContaining('ينحسب ربح');
  int closes() => server.writes.where((w) => w.method == 'POST' && w.path.endsWith('/close')).length;

  testWidgets('نوعٌ آخر: لا يتولّاه (يكمل الموجّه سلسلته)', (t) async {
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(app(nav));
    await settle(t, frames: 3); // الترجمة تُحمَّل قبل أن يُبنى التطبيق
    expect(await openBalancePeriodPush(nav.currentState!, {'type': 'salary_due'}), isFalse);
    expect(await openBalancePeriodPush(nav.currentState!, const {}), isFalse);
    await t.pump();
    expect(find.byType(BalanceReportsScreen), findsNothing);
  });

  testWidgets('جاهزة: النقرة تفتح الفترة ويُسأل «إغلاق الفترة؟» — التأكيد يغلقها بالمسار نفسه وتصير «مغلقة»', (t) async {
    use(ready());
    await tapPush(t, push(7));
    expect(find.byType(BalancePeriodScreen), findsOneWidget);
    expect(confirmSheet(), findsOneWidget, reason: 'السؤال فوق تفاصيل الفترة');
    expect(closes(), 0, reason: 'لا كتابة قبل التأكيد');
    await t.tap(find.text('إغلاق الفترة').last);
    await settle(t);
    expect(closes(), 1);
    expect(server.lastWrite('POST', RegExp(r'/periods/7/close$')), isNotNull);
    expect(t.widget<ToneChip>(k('bal-state')).label, 'مغلقة');
    expect(find.text('أُغلقت الفترة'), findsOneWidget);
    expect(server.listReads, 1, reason: 'اللوحة من ردّ الإغلاق — لا قراءة ثانية');
    // الرجوع: القسم تحتها بالحال نفسها
    Navigator.of(t.element(find.byType(BalancePeriodScreen))).pop();
    await settle(t);
    expect(find.byType(BalanceReportsScreen), findsOneWidget);
    expect(t.takeException(), isNull);
    await done(t);
  });

  testWidgets('التذكير (kind = reminder) كالأوّل — و«إلغاء» لا يكتب شيئاً والفترة تبقى مفتوحة أمامه', (t) async {
    use(ready());
    await tapPush(t, push(7, kind: 'reminder'));
    expect(confirmSheet(), findsOneWidget);
    await t.tap(find.text('إلغاء').last);
    await settle(t);
    expect(confirmSheet(), findsNothing);
    expect(closes(), 0);
    expect(find.byType(BalancePeriodScreen), findsOneWidget);
    expect(t.widget<ToneChip>(k('bal-state')).label, 'جارية');
    expect(k('bal-close-7'), findsOneWidget, reason: 'زرّ الإغلاق بمكانه إن غيّر رأيه');
    await done(t);
  });

  testWidgets('أُغلقت قبل النقر (من الموقع مثلاً): تُفتح ويُقال «مُغلقة» — لا سؤال ولا كتابة', (t) async {
    use(ready(closed: true));
    await tapPush(t, push(7));
    expect(find.byType(BalancePeriodScreen), findsOneWidget);
    expect(confirmSheet(), findsNothing);
    expect(find.text('هذه الفترة مُغلقة'), findsOneWidget);
    expect(server.writes, isEmpty);
    await done(t);
  });

  testWidgets('لم تعد مكتملة (أُلغي تسديدٌ بعد الإشعار): تُفتح ويُقال كم بقي — لا سؤال', (t) async {
    use(ready(cash: 1600000));
    await tapPush(t, push(7));
    expect(find.byType(BalancePeriodScreen), findsOneWidget);
    expect(confirmSheet(), findsNothing);
    expect(find.text('الفترة لم تعد جاهزة للإغلاق — المتبقّي ${balanceIqd(100000)}'), findsOneWidget);
    expect(server.writes, isEmpty);
    await done(t);
  });

  testWidgets('حُذف شحنها: القسم وحده برسالةٍ تقول ذلك — لا تفاصيل ولا سؤال', (t) async {
    use(ready());
    await tapPush(t, push(99));
    expect(find.byType(BalanceReportsScreen), findsOneWidget);
    expect(find.byType(BalancePeriodScreen), findsNothing);
    expect(find.text('لم تعد هذه الفترة موجودة — حُذف شحنها'), findsOneWidget);
    expect(server.writes, isEmpty);
    await done(t);
  });

  testWidgets('إشعارٌ بلا ask_close (خادمٌ لاحق لإشعار علمٍ وحده): تُفتح الفترة ولا يُسأل', (t) async {
    use(ready());
    await tapPush(t, {...push(7)}..remove('ask_close'));
    expect(find.byType(BalancePeriodScreen), findsOneWidget);
    expect(confirmSheet(), findsNothing);
    expect(server.writes, isEmpty);
    await done(t);
  });

  testWidgets('بلا رقم فترةٍ صالح: القسم وحده بلا رسالةٍ ولا سؤال', (t) async {
    use(ready());
    await tapPush(t, push('x'));
    expect(find.byType(BalanceReportsScreen), findsOneWidget);
    expect(find.byType(BalancePeriodScreen), findsNothing);
    expect(confirmSheet(), findsNothing);
    await done(t);
  });

  testWidgets('موظّفٌ للعرض (بلا «تسجيل»): تُفتح الفترة ولا يُسأل — ولا كتابة', (t) async {
    PermissionsService.debugSet(isEmployee: true);
    use(ready()
      ..employee = true
      ..empView = true);
    await tapPush(t, push(7));
    expect(find.byType(BalancePeriodScreen), findsOneWidget);
    expect(confirmSheet(), findsNothing);
    expect(server.writes, isEmpty);
    await done(t);
  });

  testWidgets('أضيق هاتف (320): السؤال كاملٌ بلا فيض', (t) async {
    use(ready());
    await tapPush(t, push(7), width: 320);
    expect(confirmSheet(), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.tap(find.text('إلغاء').last);
    await done(t);
  });
}
