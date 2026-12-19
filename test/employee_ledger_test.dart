import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/employee_ledger_api.dart';
import 'package:rad_mysvcs/api/employee_limits_api.dart' hide MoneyCount;
import 'package:rad_mysvcs/api/employees_api.dart';
import 'package:rad_mysvcs/api/expenses_api.dart';
import 'package:rad_mysvcs/api/merged_finance_api.dart';
import 'package:rad_mysvcs/api/reports_api.dart';
import 'package:rad_mysvcs/api/settlements_api.dart';
import 'package:rad_mysvcs/core/util/format.dart';
import 'package:rad_mysvcs/screens/employees/employee_account_screen.dart';
import 'package:rad_mysvcs/screens/employees/employee_ledger_widgets.dart';
import 'package:rad_mysvcs/screens/employees/employee_my_ledger_screen.dart';
import 'package:rad_mysvcs/screens/employees/employees_screen.dart';
import 'package:rad_mysvcs/screens/employees/sheets/employee_editor_sheet.dart';
import 'package:rad_mysvcs/screens/reports/widgets/action_labels.dart';
import 'package:rad_mysvcs/screens/reports/widgets/report_log_tile.dart';
import 'package:rad_mysvcs/screens/settlements/settle_widgets.dart';
import 'package:rad_mysvcs/screens/reports/v2/finance_view.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'employee_ledger/ledger_fixture.dart';

/// «حركات الموظف» وراتبه (١٣ نوفمبر): النماذج، لوحة «له / عليه»، «حركة جديدة»، «كشف الراتب» (ما تراه هو ما يُصرف)، حقول الراتب
/// في المحرّر، منتقي الإضافة السريعة، بطاقة الموظّف، وأثرها في الصندوق والتقرير الماليّ والصرفيات والتسوية مع الموظف.
void main() {
  late LedgerServer server;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    server = LedgerServer();
    ApiClient.dio.httpClientAdapter = server;
    PermissionsService.debugReset();
    EmployeeLedgerState.reset();
  });

  tearDown(() {
    PermissionsService.debugReset();
    EmployeeLedgerState.reset();
  });

  Widget app(Widget child) => EasyLocalization(
        supportedLocales: const [Locale('ar'), Locale('en')],
        path: 'assets/translations',
        startLocale: const Locale('ar'),
        fallbackLocale: const Locale('ar'),
        saveLocale: false,
        assetLoader: const LedgerDiskLoader(),
        child: Builder(
          builder: (c) => MaterialApp(
            locale: c.locale,
            supportedLocales: c.supportedLocales,
            localizationsDelegates: c.localizationDelegates,
            home: Directionality(textDirection: TextDirection.rtl, child: child),
          ),
        ),
      );

  Future<void> phone(WidgetTester t, {double width = 400}) async {
    t.view.physicalSize = Size(width, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
  }

  /// إطاراتٌ بزمنٍ محدود (لا pumpAndSettle حين تدور دوّارةٌ أو إشعار).
  Future<void> settle(WidgetTester t, {int frames = 20}) async {
    for (var i = 0; i < frames; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  /// زرٌّ يفتح ورقةً ويحفظ ما أعادته.
  Future<void> opener(WidgetTester t, Future<Object?> Function(BuildContext c) open, void Function(Object? r) onResult) async {
    await t.pumpWidget(app(Builder(
      builder: (c) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async => onResult(await open(c)),
            child: const Text('افتح'),
          ),
        ),
      ),
    )));
    await t.pumpAndSettle();
    await t.tap(find.text('افتح'));
    await settle(t);
  }

  Finder field(String key) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(TextField));

  group('النماذج', () {
    test('الحساب من JSON الخادم: له/عليه، القروض، الحركات، الكشوف، الراتب', () {
      final a = LedgerAccount.fromJson(ledgerAccountJson())!;
      expect(a.summary.employeeId, 7);
      expect(a.summary.displayName, 'أحمد');
      expect(a.summary.owed, 100000);
      expect(a.summary.loansTotal, 400000);
      expect(a.summary.owesTotal, 500000);
      expect(a.summary.duePending, 25000);
      expect(a.summary.salary.amount, 500000);
      expect(a.summary.salary.payDay, 28);
      expect(a.summary.salary.dueCount, 1);
      expect(a.summary.salaryDue, isTrue);
      expect(a.loans.single.remaining, 400000);
      expect(a.movements, hasLength(3));
      expect(a.movements.first.kind, 'advance');
      expect(a.movements.first.fromHand, isTrue);
      expect(a.movements.first.isMinus, isTrue);
      expect(a.movements[1].byEmployee, 'cashier');
      expect(a.movements[2].voided, isTrue);
      expect(a.movements[2].voidReason, 'سُجّلت خطأً');
      expect(a.payslips, hasLength(2));
      expect(a.latestPaid!.id, 3, reason: 'آخر كشفٍ مصروف — الملغى لا يُحسب');
      expect(a.payslips.first.periodLabels, ['2026/10'], reason: 'من مفتاح الفترة لا اسم الشهر الذي يرسله الخادم');
      expect(a.payslips.first.deducted, 150000);
      expect(a.featureEnabled, isTrue);
    });

    test('ردٌّ بلا موظّف ⇒ null (لا حساب بأصفار)', () {
      expect(LedgerAccount.fromJson({'owed': 0}), isNull);
      expect(LedgerAccount.fromJson(null), isNull);
      expect(LedgerSummary.fromJson({'employee': {'id': 0}}), isNull);
    });

    test('وصف الراتب: شهريّ، أسبوعيّ، عمولة، الاثنان، وغير المضبوط', () {
      String money(num v) => v.round().toString();
      expect(const LedgerSalary(amount: 500000, payDay: 28, configured: true).describe(money), '500000 شهريّاً — يوم 28');
      expect(const LedgerSalary(amount: 100000, weekly: true, payDay: 4, configured: true).describe(money), '100000 أسبوعيّاً — الخميس');
      expect(const LedgerSalary(mode: 'commission', configured: true).describe(money), 'عمولة العمليّات');
      expect(const LedgerSalary(amount: 300000, payDay: 1, mode: 'both', configured: true).describe(money), '300000 شهريّاً — يوم 1 + عمولة العمليّات');
      expect(const LedgerSalary(amount: 500000).describe(money), isNull, reason: 'غير مضبوط ⇒ لا سطر');
    });

    test('«عليه / له / خصم» للقائمة', () {
      LedgerSummary s({double owes = 0, double due = 0}) => LedgerSummary(employeeId: 1, owesTotal: owes, duePending: due);
      expect(ledgerBalanceText(s(owes: 100000, due: 25000))!.text, 'عليه 100,000');
      expect(ledgerBalanceText(s(owes: 100000))!.owes, isTrue);
      expect(ledgerBalanceText(s(due: 25000))!.text, 'له 25,000');
      expect(ledgerBalanceText(s(due: 25000))!.owes, isFalse);
      expect(ledgerBalanceText(s(due: -10000))!.text, 'خصم 10,000');
      expect(ledgerBalanceText(s()), isNull);
      expect(ledgerBalanceText(null), isNull);
    });

    test('المعاينة: لا تُصرف بلا expected، وأقساط القروض المستقطعة وحدها', () {
      final p = PayslipPreview.fromJson(ledgerPreviewJson())!;
      expect(p.canPay, isTrue);
      expect(p.selectedKeys, ['2026-11']);
      expect(p.gross, 525000);
      expect(p.net, 375000);
      expect(p.recover, 100000);
      expect(p.loanTakes, hasLength(1));
      expect(p.loanTakes.single.take, 50000);
      expect(p.bonusCount, 1);
      expect(p.cut['ledger_id'], 42);
      final no = PayslipPreview.fromJson(ledgerPreviewJson()
        ..['can_pay'] = true
        ..['expected'] = null)!;
      expect(no.canPay, isFalse, reason: 'بلا أرقامٍ يُؤكَّد بها لا «صرف»');
      expect(PayslipPreview.fromJson({'gross': 1}), isNull, reason: 'بلا cut ليست معاينة');
    });

    test('مفتاح منع التكرار بصيغة الخادم، ويتجدّد', () {
      final re = RegExp(r'^[A-Za-z0-9_-]{8,64}$');
      final a = EmployeeLedgerApi.newRef('m');
      final b = EmployeeLedgerApi.newRef('m');
      expect(re.hasMatch(a), isTrue, reason: a);
      expect(a, isNot(b));
    });

    test('المبلغ كما سيُحفظ: اختصار الآلاف يُطبَّق ولو لم يخرج المؤشّر', () {
      expect(ledgerAmountOf(TextEditingController(text: '25')), 25000);
      expect(ledgerAmountOf(TextEditingController(text: '100,000')), 100000);
      expect(ledgerAmountOf(TextEditingController(text: '')), 0);
    });

    test('من أنا: المدير يدير، الموظّف بالصلاحيّة يدير ولا يُعدّ مديراً، والمطفأة لا أحد', () {
      const mgr = LedgerMe(isEmployee: false, featureEnabled: true, canManage: true);
      expect(mgr.manages, isTrue);
      expect(mgr.isManager, isTrue);
      const payroll = LedgerMe(isEmployee: true, featureEnabled: true, canManage: true);
      expect(payroll.manages, isTrue);
      expect(payroll.isManager, isFalse);
      const plain = LedgerMe(isEmployee: true, featureEnabled: true, canManage: false);
      expect(plain.manages, isFalse);
      const off = LedgerMe(isEmployee: false, featureEnabled: false, canManage: true);
      expect(off.manages, isFalse);
      expect(off.isManager, isFalse);
    });
  });

  group('لوحة «له / عليه»', () {
    testWidgets('المدير: الأرقام والراتب المستحقّ والقروض والحركات والكشوف — والإلغاء لما يُلغى وحده', (t) async {
      await phone(t);
      final voided = <int>[];
      final voidedSlips = <int>[];
      await t.pumpWidget(app(Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: EmployeeLedgerPanel(
            account: LedgerAccount.fromJson(ledgerAccountJson())!,
            onMove: () {},
            onPayslip: () {},
            onVoidMove: (m) => voided.add(m.id),
            onVoidPayslip: (p) => voidedSlips.add(p.id),
          ),
        ),
      )));
      await t.pumpAndSettle();
      expect(find.text('عليه (سلف وقروض)'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-ledger-owes'))).data, 'IQD 500,000');
      expect(find.text('له في كشفه القادم'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-ledger-due'))).data, 'IQD 25,000');
      expect(find.text('سلف وسحوبات 100,000 · قروض 400,000'), findsOneWidget);
      expect(find.text('الراتب: 500,000 شهريّاً — يوم 28'), findsOneWidget);
      expect(find.text('راتبٌ مستحقّ'), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-ledger-move')), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-ledger-slip')), findsOneWidget);
      expect(find.text('القروض'), findsOneWidget);
      // القرض: مبلغه المتبقّي وكلمته تحته
      expect(find.text('قرض 600,000'), findsOneWidget);
      expect(find.text('IQD 400,000'), findsOneWidget);
      expect(find.text('المتبقّي'), findsOneWidget);
      // الحركة: النوع عنواناً، ومصدرها ومن سجّلها بسطر التفاصيل، وملاحظتها بسطرها
      Finder inMove(int id, Finder f) => find.descendant(of: find.byKey(ValueKey('emp-ledger-move-$id')), matching: f);
      expect(inMove(11, find.text('سلفة')), findsOneWidget);
      expect(inMove(11, find.textContaining('من النقد الذي بيده')), findsOneWidget);
      expect(inMove(11, find.text('عيد')), findsOneWidget);
      expect(inMove(11, find.text('IQD 100,000')), findsOneWidget);
      expect(inMove(12, find.textContaining('سجّلها cashier')), findsOneWidget);
      // الملغاة: شارةٌ بعد العنوان، سببها بسطره، ومبلغها مشطوب
      expect(inMove(13, find.text('خصم')), findsOneWidget);
      expect(inMove(13, find.text('ملغاة')), findsOneWidget);
      expect(inMove(13, find.text('سبب الإلغاء: سُجّلت خطأً')), findsOneWidget);
      expect(t.widget<Text>(inMove(13, find.text('IQD 5,000'))).style!.decoration, TextDecoration.lineThrough);
      expect(find.text('كشف 2 — 2026/10'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('emp-ledger-slip-3')), matching: find.text('استُقطع 150,000')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('emp-ledger-slip-2')), matching: find.text('كشف 1')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('emp-ledger-slip-2')), matching: find.text('ملغى')), findsOneWidget);
      // ثلاث حركات وكشفان: لا عدّ ولا «عرض المزيد»
      expect(find.byKey(const ValueKey('emp-ledger-moves-count')), findsNothing);
      expect(find.byKey(const ValueKey('emp-ledger-moves-more')), findsNothing);
      expect(find.byKey(const ValueKey('emp-ledger-slips-more')), findsNothing);
      // الإلغاء: حركتان فعّالتان + آخر كشفٍ مصروف — لا الملغاة ولا الكشف الملغى
      expect(find.text('إلغاء'), findsNWidgets(3));
      await t.tap(find.descendant(of: find.byKey(const ValueKey('emp-ledger-move-11')), matching: find.text('إلغاء')));
      await t.tap(find.descendant(of: find.byKey(const ValueKey('emp-ledger-slip-3')), matching: find.text('إلغاء')));
      expect(voided, [11]);
      expect(voidedSlips, [3]);
      expect(find.descendant(of: find.byKey(const ValueKey('emp-ledger-move-13')), matching: find.text('إلغاء')), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('emp-ledger-slip-2')), matching: find.text('إلغاء')), findsNothing);
    });

    testWidgets('الموظّف يرى حسابه قراءةً فقط: بصيغته، وبلا أزرار', (t) async {
      await phone(t);
      await t.pumpWidget(app(Scaffold(
        body: SingleChildScrollView(child: EmployeeLedgerPanel(account: LedgerAccount.fromJson(ledgerAccountJson())!, selfView: true)),
      )));
      await t.pumpAndSettle();
      expect(find.text('عليك (سلف وقروض)'), findsOneWidget);
      expect(find.text('لك في كشفك القادم'), findsOneWidget);
      expect(find.text('راتبك: 500,000 شهريّاً — يوم 28'), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-ledger-move')), findsNothing);
      expect(find.byKey(const ValueKey('emp-ledger-slip')), findsNothing);
      expect(find.text('إلغاء'), findsNothing);
    });

    testWidgets('بعرض ٣٢٠: لا فيضان (أرقامٌ كبيرة وأسماء طويلة)', (t) async {
      await phone(t, width: 320);
      final json = ledgerAccountJson()
        ..['owes_total'] = 123456789
        ..['due_pending'] = -98765432;
      await t.pumpWidget(app(Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: EmployeeLedgerPanel(account: LedgerAccount.fromJson(json)!, onMove: () {}, onPayslip: () {}, onVoidMove: (_) {}, onVoidPayslip: (_) {}),
        ),
      )));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('خصومات لكشفه القادم'), findsOneWidget);
    });
  });

  // المالك ١٥ نوفمبر (صورة حساب موظف): «حركات هنا تصميمها كلش مو صحيح وخلي القراءات اقصى شي ٥ قراءات ويكدر يحمل المزيد».
  group('قوائم اللوحة: خمسةٌ ثمّ «عرض المزيد»', () {
    const more = ValueKey('emp-ledger-moves-more');
    const less = ValueKey('emp-ledger-moves-less');
    const retry = ValueKey('emp-ledger-moves-retry');
    const count = ValueKey('emp-ledger-moves-count');
    Finder move(int id) => find.byKey(ValueKey('emp-ledger-move-$id'));
    int shownMoves(WidgetTester t) => t.widgetList(find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('emp-ledger-move-'))).length;
    String countText(WidgetTester t) => t.widget<Text>(find.byKey(count)).data!;

    /// حسابٌ يحمل أوّل [loaded] حركة من [all] بعددها الكلّيّ (كما يردّه الخادم).
    LedgerAccount accountOf(List<Map<String, dynamic>> all, {int loaded = 30}) => LedgerAccount.fromJson(ledgerAccountJson()
      ..['movements'] = all.take(loaded).toList()
      ..['movements_total'] = all.length)!;

    Future<void> tapMore(WidgetTester t, [Key key = more]) async {
      await t.ensureVisible(find.byKey(key));
      await t.pump();
      await t.tap(find.byKey(key));
      await settle(t, frames: 6);
    }

    /// يعيد بناء الأب (كما تفعل الشاشة بعد تحميل الحساب) — اللوحة تأخذ ما يردّه `account()` لحظتها.
    late StateSetter rebuild;
    Future<void> refresh(WidgetTester t) async {
      rebuild(() {});
      await settle(t, frames: 6);
    }

    Widget host(LedgerAccount Function() account, {bool selfView = false, void Function(LedgerMove m)? onVoid}) => app(Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: StatefulBuilder(
              builder: (c, set) {
                rebuild = set;
                return EmployeeLedgerPanel(account: account(), selfView: selfView, onVoidMove: selfView ? null : (onVoid ?? (_) {}));
              },
            ),
          ),
        ));

    test('القراءة من الخادم: limit و offset، وتُفهم الصفحة وعددها الكلّيّ — والرفض برسالته', () async {
      server.allMoves = ledgerMovesJson(47);
      final r = await EmployeeLedgerApi.movements(7, offset: 30, limit: 30);
      expect(server.movePages, [(30, 30)]);
      expect(r.ok, isTrue);
      expect(r.data!.total, 47);
      expect(r.data!.items.map((m) => m.id).toList(), [for (var i = 17; i >= 1; i--) i]);
      server.pageReplies.add((409, {'success': false, 'message': 'تعذّر التحميل الآن'}));
      final bad = await EmployeeLedgerApi.movements(7, offset: 0);
      expect(bad.ok, isFalse);
      expect(bad.message, 'تعذّر التحميل الآن');
      final slips = await EmployeeLedgerApi.payslips(7, offset: 1, limit: 5);
      expect(server.slipPages, [(1, 5)]);
      expect(slips.data!.items.single.id, 2);
      expect(slips.data!.total, 2);
    });

    testWidgets('١٢ حركة محمولة: خمسٌ، ثمّ خمسٌ، ثمّ الباقي و«عرض أقلّ» — بلا طلبٍ للخادم', (t) async {
      await phone(t);
      final a = accountOf(ledgerMovesJson(12));
      await t.pumpWidget(host(() => a));
      await t.pumpAndSettle();
      expect(shownMoves(t), 5);
      expect(move(12), findsOneWidget);
      expect(move(8), findsOneWidget);
      expect(move(7), findsNothing);
      expect(countText(t), '5 من 12');
      await tapMore(t);
      expect(shownMoves(t), 10);
      expect(countText(t), '10 من 12');
      await tapMore(t);
      expect(shownMoves(t), 12);
      expect(countText(t), '12');
      expect(find.byKey(more), findsNothing);
      await tapMore(t, less);
      expect(shownMoves(t), 5);
      expect(find.byKey(more), findsOneWidget);
      expect(server.movePages, isEmpty);
    });

    testWidgets('خمس حركات فأقلّ: الكرت وحده — لا عدّ ولا زرّ', (t) async {
      await phone(t);
      final a = accountOf(ledgerMovesJson(5));
      await t.pumpWidget(host(() => a));
      await t.pumpAndSettle();
      expect(shownMoves(t), 5);
      expect(find.byKey(count), findsNothing);
      expect(find.byKey(more), findsNothing);
      expect(find.byKey(less), findsNothing);
    });

    testWidgets('المدير: بعد ما حمله الحساب تُطلب صفحةٌ من الخادم مرّةً، وتُعرض خمسةً خمسة حتى آخرها', (t) async {
      await phone(t);
      server.allMoves = ledgerMovesJson(47);
      final a = accountOf(server.allMoves!);
      await t.pumpWidget(host(() => a));
      await t.pumpAndSettle();
      expect(countText(t), '5 من 47');
      for (var i = 0; i < 5; i++) {
        await tapMore(t);
      }
      expect(shownMoves(t), 30);
      expect(server.movePages, isEmpty, reason: 'الثلاثون الأولى من الحساب نفسه');
      await tapMore(t);
      expect(server.movePages, [(30, 30)]);
      expect(shownMoves(t), 35);
      expect(move(13), findsOneWidget);
      expect(move(12), findsNothing);
      expect(countText(t), '35 من 47');
      await tapMore(t);
      await tapMore(t);
      await tapMore(t);
      expect(shownMoves(t), 47);
      expect(move(1), findsOneWidget);
      expect(countText(t), '47');
      expect(find.byKey(more), findsNothing);
      expect(find.byKey(less), findsOneWidget);
      expect(server.movePages, [(30, 30)], reason: 'صفحةٌ واحدة حملت الباقي — الضغطات بعدها ممّا حُمل');
    });

    testWidgets('تعذّر تحميل المزيد: السبب بمكان الزرّ وما ظهر باقٍ — وإعادة المحاولة تكمل', (t) async {
      await phone(t);
      server.allMoves = ledgerMovesJson(47);
      final a = accountOf(server.allMoves!, loaded: 5);
      server.pageReplies.add((409, {'success': false, 'message': 'تعذّر التحميل الآن'}));
      await t.pumpWidget(host(() => a));
      await t.pumpAndSettle();
      await tapMore(t);
      expect(server.movePages, [(5, 30)]);
      expect(shownMoves(t), 5);
      expect(find.text('تعذّر تحميل المزيد — أعد المحاولة'), findsOneWidget);
      expect(find.byKey(more), findsNothing);
      await tapMore(t, retry);
      expect(server.movePages, [(5, 30), (5, 30)]);
      expect(shownMoves(t), 10);
      expect(find.byKey(retry), findsNothing);
    });

    testWidgets('حسابٌ جديد من الخادم (بعد إلغاءٍ أو تحديث): ما حُمّل بعده يُعاد طلبه، ولا يرجع لخمسة', (t) async {
      await phone(t);
      server.allMoves = ledgerMovesJson(47);
      var a = accountOf(server.allMoves!);
      await t.pumpWidget(host(() => a));
      await t.pumpAndSettle();
      for (var i = 0; i < 6; i++) {
        await tapMore(t);
      }
      expect(shownMoves(t), 35);
      expect(find.descendant(of: move(15), matching: find.text('إلغاء')), findsOneWidget);
      // المدير ألغى الحركة ١٥ (في الصفحة الإضافيّة) فأعادت الشاشة تحميل الحساب
      server.allMoves = [
        for (final m in server.allMoves!)
          if (m['id'] == 15) {...m, 'status': 'voided', 'void': {'reason': 'خطأ'}} else m,
      ];
      a = accountOf(server.allMoves!);
      await refresh(t);
      expect(server.movePages, [(30, 30), (30, 30)]);
      expect(shownMoves(t), 35, reason: 'بقي على ما كان يعرضه');
      expect(find.descendant(of: move(15), matching: find.text('ملغاة')), findsOneWidget);
      expect(find.descendant(of: move(15), matching: find.text('إلغاء')), findsNothing);
    });

    testWidgets('إعادة بناءٍ بالحساب نفسه لا تطلب شيئاً ولا تُسقط ما حُمّل', (t) async {
      await phone(t);
      server.allMoves = ledgerMovesJson(47);
      final a = accountOf(server.allMoves!);
      await t.pumpWidget(host(() => a));
      await t.pumpAndSettle();
      for (var i = 0; i < 6; i++) {
        await tapMore(t);
      }
      await refresh(t);
      expect(server.movePages, [(30, 30)]);
      expect(shownMoves(t), 35);
    });

    testWidgets('ردٌّ وصل بعد حسابٍ أحدث يُهمل (لا صفوف قديمة تحت حسابٍ جديد)', (t) async {
      await phone(t);
      final old = ledgerMovesJson(12);
      server.allMoves = old;
      var a = accountOf(old, loaded: 5);
      await t.pumpWidget(host(() => a));
      await t.pumpAndSettle();
      // الردّ المحجوز يحمل الصفحة القديمة (٧ حركات) مهما تغيّر «الخادم» بعدها
      server.pageReplies.add((200, {'success': true, 'data': old.skip(5).toList(), 'total': 12}));
      server.holdPages = Completer<void>();
      await t.ensureVisible(find.byKey(more));
      await t.pump();
      await t.tap(find.byKey(more));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('جارٍ التحميل…'), findsOneWidget);
      // أثناء الانتظار: حسابٌ جديد بخمس حركاتٍ كلّها (حُذف الباقي عند «الخادم» افتراضاً)
      server.allMoves = ledgerMovesJson(12).take(5).toList();
      a = accountOf(server.allMoves!, loaded: 5);
      rebuild(() {});
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('جارٍ التحميل…'), findsNothing);
      server.holdPages!.complete();
      server.holdPages = null;
      await settle(t, frames: 6);
      expect(shownMoves(t), 5);
      expect(find.byKey(more), findsNothing);
      expect(find.byKey(retry), findsNothing);
    });

    testWidgets('حركةٌ سُجّلت بين الحساب والصفحة: الصفّ المكرَّر يظهر مرّةً واحدة، والزرّ لا يدور بلا نهاية', (t) async {
      await phone(t);
      final old = ledgerMovesJson(47);
      final a = accountOf(old);
      // عند «الخادم» الآن حركةٌ أحدث (٤٨) ⇒ كلّ الصفوف انزاحت واحداً
      server.allMoves = [
        {'id': 48, 'kind': 'bonus', 'label': 'مكافأة', 'amount': 1000, 'date': '2026-11-15', 'status': 'active'},
        ...old,
      ];
      await t.pumpWidget(host(() => a));
      await t.pumpAndSettle();
      for (var i = 0; i < 10; i++) {
        if (find.byKey(more).evaluate().isEmpty) break;
        await tapMore(t);
      }
      expect(t.takeException(), isNull);
      expect(move(18), findsOneWidget, reason: 'آخر صفّ الحساب عاد أوّل الصفحة — يُصفّى');
      expect(shownMoves(t), 47);
      expect(move(1), findsOneWidget);
      // العدّ يقول ٤٨ ⇒ ضغطةٌ أخيرة تطلب ما بعد ما حُمّل فتعود فارغة وينتهي الزرّ
      for (var i = 0; i < 3; i++) {
        if (find.byKey(more).evaluate().isEmpty) break;
        await tapMore(t);
      }
      expect(find.byKey(more), findsNothing);
      expect(find.byKey(less), findsOneWidget);
      expect(server.movePages, [(30, 30), (48, 30)]);
    });

    testWidgets('الموظّف يرى حسابه: خمسةً خمسة ممّا حمله حسابه وحده، ثمّ سطرٌ يقول أين الأقدم — بلا طلب', (t) async {
      await phone(t);
      server.allMoves = ledgerMovesJson(47);
      final a = accountOf(server.allMoves!);
      await t.pumpWidget(host(() => a, selfView: true));
      await t.pumpAndSettle();
      expect(countText(t), '5 من 47');
      expect(find.text('إلغاء'), findsNothing);
      expect(find.byKey(const ValueKey('emp-ledger-moves-cap')), findsNothing);
      for (var i = 0; i < 5; i++) {
        await tapMore(t);
      }
      expect(shownMoves(t), 30);
      expect(countText(t), '30 من 47');
      expect(find.byKey(more), findsNothing);
      expect(find.text('هذه أحدث 30 حركة — الأقدم منها عند مديرك.'), findsOneWidget);
      expect(server.movePages, isEmpty);
    });

    testWidgets('«إلغاء» على صفٍّ ظهر بعد «عرض المزيد» يصل بحركته هو', (t) async {
      await phone(t);
      final voided = <int>[];
      final a = accountOf(ledgerMovesJson(12));
      await t.pumpWidget(host(() => a, onVoid: (m) => voided.add(m.id)));
      await t.pumpAndSettle();
      await tapMore(t);
      final link = find.descendant(of: move(6), matching: find.text('إلغاء'));
      await t.ensureVisible(link);
      await t.pump();
      await t.tap(link);
      expect(voided, [6]);
    });

    testWidgets('كشوف الرواتب بالقاعدة نفسها: خمسةٌ ثمّ المزيد من الخادم', (t) async {
      await phone(t);
      Map<String, dynamic> slip(int id) => {
            'id': id,
            'number': id,
            'status': 'paid',
            'pay_date': '2026-${(id % 12 + 1).toString().padLeft(2, '0')}-28',
            'gross': 500000,
            'recover_sum': 0,
            'installment_sum': 0,
            'net': 500000,
            'source': 'box',
            'periods': [],
          };
      server.allSlips = [for (var i = 8; i >= 1; i--) slip(i)];
      final a = LedgerAccount.fromJson(ledgerAccountJson()
        ..['payslips'] = server.allSlips!.take(6).toList()
        ..['payslips_total'] = 8)!;
      await t.pumpWidget(app(Scaffold(body: SingleChildScrollView(child: EmployeeLedgerPanel(account: a, onVoidPayslip: (_) {})))));
      await t.pumpAndSettle();
      Finder slipRow(int id) => find.byKey(ValueKey('emp-ledger-slip-$id'));
      expect(slipRow(4), findsOneWidget);
      expect(slipRow(3), findsNothing);
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-ledger-slips-count'))).data, '5 من 8');
      // الإلغاء لآخر كشفٍ مصروف وحده
      expect(find.descendant(of: slipRow(8), matching: find.text('إلغاء')), findsOneWidget);
      expect(find.descendant(of: slipRow(7), matching: find.text('إلغاء')), findsNothing);
      await tapMore(t, const ValueKey('emp-ledger-slips-more'));
      expect(server.slipPages, [(6, 30)]);
      expect(slipRow(1), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-ledger-slips-count'))).data, '8');
    });

    testWidgets('بعرض ٣٢٠ وخطٍّ مكبَّر: لا فيضان بأنواعها كلّها وملاحظةٍ طويلة', (t) async {
      await phone(t, width: 320);
      final all = ledgerMovesJson(12);
      all[0] = {...all[0], 'note': 'تسديدٌ نقديّ على دفعتين بعد اتّفاقٍ مع المدير على تأجيل الباقي إلى الشهر القادم', 'amount': 123456789};
      final a = accountOf(all);
      await t.pumpWidget(app(MediaQuery(
        data: const MediaQueryData(size: Size(320, 1400), textScaler: TextScaler.linear(1.2)),
        child: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: EmployeeLedgerPanel(account: a, onMove: () {}, onPayslip: () {}, onVoidMove: (_) {}, onVoidPayslip: (_) {}),
          ),
        ),
      )));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await tapMore(t);
      await tapMore(t);
      expect(t.takeException(), isNull);
      expect(shownMoves(t), 12);
    });

    testWidgets('شاشة الحساب: إلغاء حركةٍ بعد «عرض المزيد» يُبقي ما كان معروضاً', (t) async {
      await phone(t);
      server.allMoves = ledgerMovesJson(12);
      await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'أحمد', limitsOn: false, ledger: (canWrite: true, canVoid: true))));
      await t.pumpAndSettle();
      expect(shownMoves(t), 5);
      await tapMore(t);
      expect(shownMoves(t), 10);
      final link = find.descendant(of: move(11), matching: find.text('إلغاء'));
      await t.ensureVisible(link);
      await t.pump();
      await t.tap(link);
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('emp-ledger-void-reason')), 'سُجّلت مرّتين');
      await t.tap(find.byKey(const ValueKey('emp-ledger-void-confirm')));
      await settle(t, frames: 40);
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements/11/void').single['reason'], 'سُجّلت مرّتين');
      expect(shownMoves(t), 10);
    });
  });

  group('حركة جديدة', () {
    testWidgets('سلفة: المبلغ بالاختصار، من الصندوق، ومفتاح منع التكرار — وتُرجع نصّ النجاح', (t) async {
      await phone(t);
      Object? result;
      await opener(t, (c) => showEmployeeMoveSheet(c, employeeId: 7, name: 'أحمد'), (r) => result = r);
      expect(find.text('حركة موظف'), findsOneWidget);
      expect(find.text('اكتب المبلغ'), findsOneWidget, reason: 'الزرّ يقول ما ينقص');
      expect(find.byKey(const ValueKey('emp-move-source')), findsOneWidget);
      // الزرّ معطَّل بلا مبلغ
      await t.tap(find.text('اكتب المبلغ'));
      await settle(t, frames: 3);
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements'), isEmpty);
      await t.enterText(field('emp-move-amount'), '100');
      await t.pump();
      expect(find.text('تسجيل سلفة — IQD 100,000'), findsOneWidget, reason: 'ما سيُحفظ هو ما يقوله الزرّ');
      await t.tap(find.text('تسجيل سلفة — IQD 100,000'));
      await settle(t);
      final posts = server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements');
      expect(posts, hasLength(1));
      expect(posts.single['kind'], 'advance');
      expect(posts.single['amount'], 100000);
      expect(posts.single['source'], 'box');
      expect(posts.single.containsKey('installment'), isFalse);
      expect(RegExp(r'^[A-Za-z0-9_-]{8,64}$').hasMatch(posts.single['client_ref'] as String), isTrue);
      expect(result, 'سُجّلت: سلفة IQD 100,000');
    });

    testWidgets('قرض: القسط إلزاميّ ولا يتجاوز المبلغ، ومن النقد الذي بيده', (t) async {
      await phone(t);
      Object? result;
      await opener(t, (c) => showEmployeeMoveSheet(c, employeeId: 7, name: 'أحمد'), (r) => result = r);
      await t.tap(find.byKey(const ValueKey('emp-move-kind-loan')));
      await t.pump();
      expect(find.text('يُسدَّد بقسطٍ يُستقطع مع كلّ راتب'), findsOneWidget);
      await t.enterText(field('emp-move-amount'), '600');
      await t.pump();
      expect(find.text('اكتب قسط القرض'), findsOneWidget);
      await t.enterText(field('emp-move-installment'), '700');
      await t.pump();
      expect(find.text('القسط أكبر من مبلغ القرض'), findsOneWidget);
      await t.enterText(field('emp-move-installment'), '100');
      await t.pump();
      await t.tap(find.text('من النقد الذي بيده'));
      await t.pump();
      await t.tap(find.text('تسجيل قرض — IQD 600,000'));
      await settle(t);
      final b = server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements').single;
      expect(b['kind'], 'loan');
      expect(b['amount'], 600000);
      expect(b['installment'], 100000);
      expect(b['source'], 'hand');
      expect(result, 'سُجّلت: قرض IQD 600,000');
    });

    testWidgets('سحب ومكافأة: بلا «من أين يُدفع؟» ولا مصدرٍ في الطلب', (t) async {
      await phone(t);
      await opener(t, (c) => showEmployeeMoveSheet(c, employeeId: 7, name: 'أحمد', initialKind: LedgerKind.withdraw), (_) {});
      expect(find.byKey(const ValueKey('emp-move-source')), findsNothing);
      await t.tap(find.byKey(const ValueKey('emp-move-kind-bonus')));
      await t.pump();
      expect(find.byKey(const ValueKey('emp-move-source')), findsNothing);
      await t.enterText(field('emp-move-amount'), '25');
      await t.pump();
      await t.tap(find.text('تسجيل مكافأة — IQD 25,000'));
      await settle(t);
      final b = server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements').single;
      expect(b['kind'], 'bonus');
      expect(b.containsKey('source'), isFalse);
    });

    testWidgets('تسديد: لا يتجاوز ما عليه', (t) async {
      await phone(t);
      await opener(t, (c) => showEmployeeMoveSheet(c, employeeId: 7, name: 'أحمد', owes: 100000, initialKind: LedgerKind.repayment), (_) {});
      expect(find.text('عليه الآن: IQD 100,000'), findsOneWidget);
      await t.enterText(field('emp-move-amount'), '150');
      await t.pump();
      expect(find.text('المبلغ أكبر ممّا عليه (IQD 100,000)'), findsOneWidget);
      await t.enterText(field('emp-move-amount'), '100');
      await t.pump();
      expect(find.text('تسجيل تسديد — IQD 100,000'), findsOneWidget);
    });

    testWidgets('رفض الخادم يُعرض برسالته والورقة تبقى — وإعادة الضغط بالمفتاح نفسه (لا حركتان)', (t) async {
      await phone(t);
      Object? result = 'x';
      server.moveReplies.add((409, {'success': false, 'code': 'BUSY', 'message': 'عمليّةٌ أخرى جارية على هذا الموظف — أعد المحاولة'}));
      await opener(t, (c) => showEmployeeMoveSheet(c, employeeId: 7, name: 'أحمد'), (r) => result = r);
      await t.enterText(field('emp-move-amount'), '50');
      await t.pump();
      await t.tap(find.text('تسجيل سلفة — IQD 50,000'));
      await settle(t, frames: 40);
      expect(find.text('حركة موظف'), findsOneWidget, reason: 'لم تُغلق');
      expect(result, 'x');
      await t.tap(find.text('تسجيل سلفة — IQD 50,000'));
      await settle(t);
      final posts = server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements');
      expect(posts, hasLength(2));
      expect(posts[0]['client_ref'], posts[1]['client_ref'], reason: 'النيّة الواحدة مفتاحٌ واحد');
      expect(result, 'سُجّلت: سلفة IQD 50,000');
    });
  });

  group('كشف الراتب', () {
    testWidgets('ما تراه هو ما يُصرف: الفترات والحدّ والأرقام تعود للخادم كما عُرضت', (t) async {
      await phone(t);
      Object? result;
      await opener(t, (c) => showEmployeePayslipSheet(c, employeeId: 7, name: 'أحمد'), (r) => result = r);
      expect(find.text('كشف الراتب'), findsOneWidget);
      expect(find.text('2026/11'), findsOneWidget);
      expect(find.text('الراتب'), findsOneWidget);
      expect(find.text('مكافآت (1)'), findsOneWidget);
      expect(find.text('المستحقّ — ينزل في المصاريف'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-payslip-gross'))).data, 'IQD 525,000');
      expect(find.text('استقطاع السلف والسحوبات'), findsOneWidget);
      expect(find.text('قسط قرض (المتبقّي 400,000)'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-payslip-net'))).data, 'IQD 375,000');
      await t.tap(find.text('صرف — يستلم IQD 375,000'));
      await settle(t);
      final b = server.bodiesOf('POST', '/api/v2/employee-ledger/7/payslip').single;
      expect(b['periods'], ['2026-11']);
      expect(b['cut'], {'ledger_id': 42, 'comm_to': null});
      expect(b['expected'], {'gross': 525000, 'net': 375000});
      expect(b['source'], 'box');
      expect(RegExp(r'^[A-Za-z0-9_-]{8,64}$').hasMatch(b['client_ref'] as String), isTrue);
      expect(result, 'صُرف كشف أحمد — IQD 375,000');
    });

    testWidgets('تبديل فترة ⇒ معاينةٌ جديدة من الخادم بالاختيار نفسه (لا حساب هنا)', (t) async {
      await phone(t);
      await opener(t, (c) => showEmployeePayslipSheet(c, employeeId: 7, name: 'أحمد'), (_) {});
      expect(server.previewQueries, [null], reason: 'الأولى: ما يختاره الخادم');
      await t.tap(find.byKey(const ValueKey('emp-payslip-period-2026-11')));
      await settle(t);
      expect(server.previewQueries, [null, ''], reason: 'أُلغي اختيار الوحيدة ⇒ قائمةٌ فارغة صريحة');
    });

    testWidgets('STALE ⇒ معاينةٌ جديدة بمفتاحٍ جديد، والورقة تبقى', (t) async {
      await phone(t);
      Object? result = 'x';
      server.payReplies.add((409, {'success': false, 'code': 'STALE', 'message': 'تغيّرت الأرقام منذ فتحت الكشف — راجعها واصرف من جديد'}));
      await opener(t, (c) => showEmployeePayslipSheet(c, employeeId: 7, name: 'أحمد'), (r) => result = r);
      await t.tap(find.text('صرف — يستلم IQD 375,000'));
      await settle(t, frames: 40);
      expect(server.previewQueries, [null, '2026-11'], reason: 'الاختيار نفسه يُعاد صريحاً');
      expect(find.text('كشف الراتب'), findsOneWidget);
      expect(result, 'x');
      await t.tap(find.text('صرف — يستلم IQD 375,000'));
      await settle(t);
      final posts = server.bodiesOf('POST', '/api/v2/employee-ledger/7/payslip');
      expect(posts, hasLength(2));
      expect(posts[0]['client_ref'], isNot(posts[1]['client_ref']), reason: 'أرقامٌ جديدة ⇒ نيّةٌ جديدة');
      expect(result, 'صُرف كشف أحمد — IQD 375,000');
    });

    testWidgets('لا شيء يُصرف: سبب الخادم يُعرض والزرّ معطَّل', (t) async {
      await phone(t);
      server.preview = ledgerPreviewJson()
        ..['can_pay'] = false
        ..['expected'] = null
        ..['problem'] = {'code': 'NOTHING_TO_PAY', 'message': 'لا شيء يُصرف لهذا الموظف الآن'};
      await opener(t, (c) => showEmployeePayslipSheet(c, employeeId: 7, name: 'أحمد'), (_) {});
      expect(find.byKey(const ValueKey('emp-payslip-problem')), findsOneWidget);
      await t.tap(find.text('لا شيء يُصرف الآن'));
      await settle(t, frames: 3);
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/payslip'), isEmpty);
    });

    testWidgets('«تخطٍّ» للمدير وحده، لراتبٍ استحقّ ولم يُختر', (t) async {
      await phone(t);
      server.preview = ledgerPreviewJson()
        ..['periods'] = [
          {'key': '2026-10', 'label': 'تشرين الأوّل 2026', 'due_date': '2026-10-28', 'due': true, 'amount': 500000, 'selected': false},
          {'key': '2026-11', 'label': 'تشرين الثاني 2026', 'due_date': '2026-11-28', 'due': true, 'amount': 500000, 'selected': true},
        ];
      await opener(t, (c) => showEmployeePayslipSheet(c, employeeId: 7, name: 'أحمد', canSkip: true), (_) {});
      expect(find.byKey(const ValueKey('emp-payslip-skip-2026-10')), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-payslip-skip-2026-11')), findsNothing, reason: 'المختار يُصرف لا يُتخطّى');
      await t.tap(find.byKey(const ValueKey('emp-payslip-skip-2026-10')));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(TextButton, 'تخطٍّ').last);
      await settle(t);
      expect(server.paths, contains('/api/v2/employee-ledger/7/periods/2026-10/skip'));
    });

    testWidgets('صاحب الصلاحيّة (لا المدير): لا «تخطٍّ»', (t) async {
      await phone(t);
      server.preview = ledgerPreviewJson()
        ..['periods'] = [
          {'key': '2026-10', 'label': 'تشرين الأوّل 2026', 'due_date': '2026-10-28', 'due': true, 'amount': 500000, 'selected': false},
        ];
      await opener(t, (c) => showEmployeePayslipSheet(c, employeeId: 7, name: 'أحمد'), (_) {});
      expect(find.byKey(const ValueKey('emp-payslip-skip-2026-10')), findsNothing);
    });

    testWidgets('تعذّرت المعاينة ⇒ السبب و«إعادة المحاولة» بلا زرّ صرف', (t) async {
      await phone(t);
      server.previewFails = true;
      await opener(t, (c) => showEmployeePayslipSheet(c, employeeId: 7, name: 'أحمد'), (_) {});
      expect(find.text('إعادة المحاولة'), findsOneWidget);
      expect(find.textContaining('صرف —'), findsNothing);
      server.previewFails = false;
      await t.tap(find.text('إعادة المحاولة'));
      await settle(t);
      expect(find.text('صرف — يستلم IQD 375,000'), findsOneWidget);
    });
  });

  // «من مالي الخاص» (٢٣ نوفمبر — المالك: «بعد ما ينقر يخيره النظام من مالي الخاص او من الصندوق على ان تنبه للحركه كيف تسجل بالنظام
  // بدقة»): المصادر ونصّها من payoutSources الحقيقيّ في الخادم (test/employee_ledger/payout_sources_contract.json — لا تُكتب باليد).
  group('«من مالي الخاص» بعد «صرف»', () {
    final contract = jsonDecode(File('test/employee_ledger/payout_sources_contract.json').readAsStringSync()) as Map<String, dynamic>;
    Map<String, dynamic> pv(String which) {
      final p = ledgerPreviewJson()..['sources'] = contract[which];
      if (which == 'zero') {
        p
          ..['gross'] = 100000
          ..['recover'] = 100000
          ..['installment_sum'] = 0
          ..['net'] = 0
          ..['loans'] = <Object>[]
          ..['expected'] = {'gross': 100000, 'net': 0};
      }
      return p;
    }

    Finder key(String k) => find.byKey(ValueKey(k));
    Future<void> openOwn(WidgetTester t, void Function(Object?) onResult, {String which = 'manager'}) async {
      server.preview = pv(which);
      await opener(t, (c) => showEmployeePayslipSheet(c, employeeId: 7, name: 'أحمد'), onResult);
    }

    testWidgets('«صرف» لا يصرف: يسأل من أين بثلاثة مصادر بلا اختيار، و«من مالي الخاص» يقول ما يُسجَّل ثمّ يُرسَل', (t) async {
      await phone(t);
      Object? result = 'x';
      await openOwn(t, (r) => result = r);
      expect(find.text('من أين يُدفع؟'), findsNothing, reason: 'الاختيار القديم قبل الزرّ يختفي حين يرسل الخادم المصادر');
      await t.tap(find.text('صرف — يستلم IQD 375,000'));
      await settle(t, frames: 5);
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/payslip'), isEmpty, reason: 'الضغطة الأولى تسأل ولا تصرف');
      expect(key('emp-payslip-step-source'), findsOneWidget);
      expect(find.text('من أين تدفع الراتب؟'), findsOneWidget);
      expect(t.widget<Text>(key('emp-payslip-step-net')).data, 'أحمد يستلم IQD 375,000 — المستحقّ IQD 525,000');
      for (final k in ['box', 'own', 'hand']) {
        expect(key('emp-payslip-src-$k'), findsOneWidget);
      }
      // الترتيب كالخادم: الصندوق، مالي الخاص، بيده
      final ys = [for (final k in ['box', 'own', 'hand']) t.getTopLeft(key('emp-payslip-src-$k')).dy];
      expect(ys[0] < ys[1] && ys[1] < ys[2], isTrue, reason: '$ys');
      expect(find.text('يخرج من الصندوق 375,000 د.ع'), findsOneWidget);
      expect(find.text('تدفع 375,000 د.ع من مالك — الصندوق لا يتغيّر'), findsOneWidget);
      expect(find.text('يسلّمك أقلّ بـ375,000 د.ع في «تسوية مع الموظف»'), findsOneWidget);
      // لا اختيار مسبق: «تأكيد الصرف» مقفلٌ لا يصرف حتى يختار
      expect(key('emp-payslip-src-pick'), findsOneWidget);
      expect(t.widget<SheetFooterBar>(key('emp-payslip-confirm')).enabled, isFalse);
      await t.tap(find.text('تأكيد الصرف'));
      await settle(t, frames: 5);
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/payslip'), isEmpty);
      await t.tap(key('emp-payslip-src-own'));
      await t.pump();
      expect(key('emp-payslip-src-lines'), findsOneWidget);
      for (final l in (contract['manager'] as List)[1]['lines'] as List) {
        expect(find.text('•  $l'), findsOneWidget, reason: l as String);
      }
      expect(find.text('•  الصندوق لا يتغيّر: لا صرفيّة ولا استقطاع في «تسوية الحساب»'), findsOneWidget);
      await t.tap(find.text('تأكيد الصرف'));
      await settle(t);
      final b = server.bodiesOf('POST', '/api/v2/employee-ledger/7/payslip').single;
      expect(b['source'], 'own');
      expect(b['periods'], ['2026-11']);
      expect(b['cut'], {'ledger_id': 42, 'comm_to': null});
      expect(b['expected'], {'gross': 525000, 'net': 375000});
      expect(RegExp(r'^[A-Za-z0-9_-]{8,64}$').hasMatch(b['client_ref'] as String), isTrue);
      expect(result, 'صُرف كشف أحمد — IQD 375,000 من مالك الخاص');
    });

    testWidgets('«رجوع» يعيد المراجعة والاختيار باقٍ، و«من الصندوق» يرسل box بما قاله', (t) async {
      await phone(t);
      Object? result;
      await openOwn(t, (r) => result = r);
      await t.tap(find.text('صرف — يستلم IQD 375,000'));
      await settle(t, frames: 5);
      await t.tap(key('emp-payslip-src-box'));
      await t.pump();
      expect(find.text('•  ينقص متوقَّع «تسوية الحساب» 375,000 د.ع — ما يستلمه نقداً'), findsOneWidget);
      await t.tap(find.text('رجوع'));
      await settle(t, frames: 5);
      expect(key('emp-payslip'), findsOneWidget);
      expect(key('emp-payslip-step-source'), findsNothing);
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/payslip'), isEmpty);
      await t.tap(find.text('صرف — يستلم IQD 375,000'));
      await settle(t, frames: 5);
      expect(find.text('•  ينقص متوقَّع «تسوية الحساب» 375,000 د.ع — ما يستلمه نقداً'), findsOneWidget, reason: 'الاختيار باقٍ');
      await t.tap(find.text('تأكيد الصرف'));
      await settle(t);
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/payslip').single['source'], 'box');
      expect(result, 'صُرف كشف أحمد — IQD 375,000');
    });

    testWidgets('موظّف الصلاحيّة (بلا «مالي الخاص» من الخادم): مصدران، و«من النقد الذي بيده» يرسل hand', (t) async {
      await phone(t);
      await openOwn(t, (_) {}, which: 'employee');
      await t.tap(find.text('صرف — يستلم IQD 375,000'));
      await settle(t, frames: 5);
      expect(key('emp-payslip-src-own'), findsNothing);
      expect(key('emp-payslip-src-box'), findsOneWidget);
      await t.tap(key('emp-payslip-src-hand'));
      await t.pump();
      expect(find.text('•  يأخذ 375,000 د.ع من النقد الذي جمعه — ينقص ما يسلّمه، ومتوقَّع «تسوية الحساب» 375,000 د.ع'), findsOneWidget);
      await t.tap(find.text('تأكيد الصرف'));
      await settle(t);
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/payslip').single['source'], 'hand');
    });

    testWidgets('OWN_OFF: رسالة الخادم، والمصادر من جديد بلا «مالي الخاص» ولا اختيار — والورقة باقية', (t) async {
      await phone(t);
      Object? result = 'x';
      await openOwn(t, (r) => result = r);
      await t.tap(find.text('صرف — يستلم IQD 375,000'));
      await settle(t, frames: 5);
      await t.tap(key('emp-payslip-src-own'));
      await t.pump();
      server.payReplies.add((409, {'success': false, 'code': 'OWN_OFF', 'message': '«من مالي الخاص» غير مفعّل لحسابك — اختر «من الصندوق» أو «من النقد الذي بيده»'}));
      server.preview = pv('employee');
      await t.tap(find.text('تأكيد الصرف'));
      await settle(t, frames: 40);
      expect(server.previewQueries, [null, '2026-11']);
      expect(key('emp-payslip-step-source'), findsOneWidget, reason: 'الخطوة باقية بمصادرها الجديدة');
      expect(key('emp-payslip-src-own'), findsNothing);
      expect(key('emp-payslip-src-pick'), findsOneWidget, reason: 'بلا اختيار');
      expect(t.widget<SheetFooterBar>(key('emp-payslip-confirm')).enabled, isFalse, reason: 'لا يُعاد «مالي الخاص» بضغطة');
      expect(result, 'x');
      await t.tap(key('emp-payslip-src-box'));
      await t.pump();
      await t.tap(find.text('تأكيد الصرف'));
      await settle(t);
      final posts = server.bodiesOf('POST', '/api/v2/employee-ledger/7/payslip');
      expect(posts.map((b) => b['source']).toList(), ['own', 'box']);
      expect(posts[0]['client_ref'], isNot(posts[1]['client_ref']), reason: 'معاينةٌ جديدة ⇒ نيّةٌ جديدة');
    });

    testWidgets('STALE من الخطوة الثانية ⇒ المراجعة من جديد بمعاينةٍ جديدة', (t) async {
      await phone(t);
      await openOwn(t, (_) {});
      await t.tap(find.text('صرف — يستلم IQD 375,000'));
      await settle(t, frames: 5);
      await t.tap(key('emp-payslip-src-own'));
      await t.pump();
      server.payReplies.add((409, {'success': false, 'code': 'STALE', 'message': 'تغيّرت الأرقام منذ فتحت الكشف — راجعه وأكّد من جديد'}));
      await t.tap(find.text('تأكيد الصرف'));
      await settle(t, frames: 40);
      expect(server.previewQueries, [null, '2026-11']);
      expect(key('emp-payslip'), findsOneWidget);
      expect(key('emp-payslip-step-source'), findsNothing);
    });

    testWidgets('صافٍ صفر: لا اختيار — ما يُسجَّل وحده، و«تأكيد الصرف» يصرف بالصندوق', (t) async {
      await phone(t);
      await openOwn(t, (_) {}, which: 'zero');
      await t.tap(find.text('صرف — يستلم IQD 0'));
      await settle(t, frames: 5);
      expect(find.text('لا نقد يُدفع — المستحقّ كلّه استُقطع من سلفه وأقساطه.'), findsOneWidget);
      expect(key('emp-payslip-src-own'), findsNothing);
      expect(find.text('•  الصندوق لا يتغيّر'), findsOneWidget);
      await t.tap(find.text('تأكيد الصرف'));
      await settle(t);
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/payslip').single['source'], 'box');
    });

    testWidgets('أضيق هاتف (320) وخطٌّ ×1.3: الخطوة كاملة بلا فيضان، وكلّ سطرٍ يُقرأ', (t) async {
      await phone(t, width: 320);
      t.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await openOwn(t, (_) {});
      await t.tap(find.text('صرف — يستلم IQD 375,000'));
      await settle(t, frames: 5);
      for (final k in ['own', 'hand', 'box']) {
        await t.tap(key('emp-payslip-src-$k'));
        await t.pump();
        expect(t.takeException(), isNull, reason: k);
        final texts = [
          ...t.renderObjectList<RenderParagraph>(find.descendant(of: key('emp-payslip-src-lines'), matching: find.byType(RichText))),
          ...t.renderObjectList<RenderParagraph>(find.descendant(of: key('emp-payslip-src-$k'), matching: find.byType(RichText))),
        ];
        expect(texts.length, greaterThan(3));
        for (final r in texts) {
          expect(r.didExceedMaxLines, isFalse, reason: '$k: ${r.text.toPlainText()}');
        }
      }
    });

    testWidgets('قائمة الكشوف: الكشف «من مالي الخاص» يقول «من مال المدير الخاص»، وكشف الصندوق بلاها', (t) async {
      await phone(t);
      final json = ledgerAccountJson();
      final slips = (json['payslips'] as List).cast<Map<String, dynamic>>();
      slips.firstWhere((s) => s['id'] == 3)['source'] = 'own';
      await t.pumpWidget(app(Scaffold(
        body: SingleChildScrollView(
          child: EmployeeLedgerPanel(account: LedgerAccount.fromJson(json)!, onMove: () {}, onPayslip: () {}, onVoidMove: (_) {}, onVoidPayslip: (_) {}),
        ),
      )));
      await t.pump();
      expect(find.descendant(of: key('emp-ledger-slip-3'), matching: find.textContaining('من مال المدير الخاص')), findsOneWidget);
      expect(find.descendant(of: key('emp-ledger-slip-2'), matching: find.textContaining('من مال المدير الخاص')), findsNothing);
    });

    test('التقرير الماليّ (١٣ ديسمبر): بطاقة «رواتب من مالك الخاص» من salaries_own_* حين يوجد وحده — ولو بلا قسم الموظّفين، ولا تُفتح', () {
      // الخادم أخرج صافي كشوف المال الخاص من المصاريف والصافي ويرسله سطراً — البطاقة للعلم وحده
      final k = FinanceKPIs.fromJson({'emp_salaries_sum': 375000, 'salaries_own_sum': 1000000, 'salaries_own_count': 2, 'emp_receivable_outstanding': 0});
      expect([k.ownSalariesSum, k.ownSalariesCount], [1000000, 2]);
      final byId = {for (final x in FinanceView.kpis(k, null)) x.id: x};
      expect(byId['salaries']?.value, 375000);
      expect(byId['salaries_own']?.value, 1000000);
      expect(byId['salaries_own']?.label, 'رواتب من مالك الخاص');
      expect(byId['salaries_own']?.hint, 'خارج المصاريف والصافي');
      expect(FinanceView.tappable(byId['salaries_own']!), isFalse, reason: 'حركاتها خارج التقرير');
      expect(FinanceView.tappable(byId['salaries']!), isTrue);
      // صفحة 2 (بلا حركات موظّفين — لا قسم): البطاقة تظهر من حقلها وحده
      final bare = {for (final x in FinanceView.kpis(FinanceKPIs.fromJson({'salaries_own_sum': 900000, 'salaries_own_count': 1}), null)) x.id};
      expect(bare.contains('salaries_own'), isTrue);
      // بلا حقل ⇒ لا بطاقة؛ وحقل الخادم القديم emp_salaries_own_* (كان «منها» داخل المصاريف) لا يُقرأ
      final none = {for (final x in FinanceView.kpis(FinanceKPIs.fromJson({'emp_salaries_sum': 900000, 'emp_salaries_own_sum': 525000, 'emp_receivable_outstanding': 0}), null)) x.id};
      expect(none.contains('salaries'), isTrue);
      expect(none.contains('salaries_own'), isFalse);
      FinanceLog log(int id, String type, String desc) =>
          FinanceLog.fromJson({'id': id, 'action_type': type, 'action_description': desc, 'amount': 1, 'created_at': '2026-11-28T09:00:00Z'})!;
      expect(FinanceView.drill('salaries_own')(log(1, 'ADMIN_EXPENSE', 'راتب علي — من مال المدير الخاص')), isFalse);
      expect(FinanceView.drill('salaries')(log(3, 'ADMIN_EXPENSE', 'مولّد')), isTrue, reason: '«منها رواتب ومكافآت» كما كانت');
      // «كل الشركات»: يُجمع كما هو
      final merged = MergedFinanceApi.sumKpis([k, FinanceKPIs.fromJson({'emp_salaries_sum': 100000, 'salaries_own_sum': 250000, 'salaries_own_count': 1, 'emp_receivable_outstanding': 0})]);
      expect([merged.empSalariesSum, merged.ownSalariesSum, merged.ownSalariesCount], [475000, 1250000, 3]);
    });

    // السلفة والقرض «من مالي الخاص» (المالك: «اي سوي للسلفة والقرض من مالي الخاص هم»)
    testWidgets('السلفة: ثلاثة مصادر حين يقول الخادم own_allowed، وسطرٌ يقول ما يحدث للنقد، و«من مالي الخاص» يُرسَل', (t) async {
      await phone(t);
      EmployeeLedgerState.debugSet(const LedgerMe(isEmployee: false, featureEnabled: true, canManage: true, ownAllowed: true));
      Object? result;
      await opener(t, (c) => showEmployeeMoveSheet(c, employeeId: 7, name: 'أحمد'), (r) => result = r);
      expect(key('emp-move-sources'), findsOneWidget);
      expect(key('emp-move-source'), findsNothing, reason: 'الشريحة القديمة لا تسع ثلاثة');
      for (final k in ['box', 'hand', 'own']) {
        expect(key('emp-move-src-$k'), findsOneWidget);
      }
      expect(t.widget<Text>(key('emp-move-source-note')).data, 'تخرج من الصندوق — ينقص متوقَّع «تسوية الحساب»، وتُستقطع من راتبه القادم');
      await t.enterText(find.descendant(of: key('emp-move-amount'), matching: find.byType(TextField)), '50');
      await t.pump();
      await t.tap(key('emp-move-src-own'));
      await t.pump();
      expect(t.widget<Text>(key('emp-move-source-note')).data, 'من مالك IQD 50,000 — الصندوق و«تسوية مع الموظف» لا يتغيّران، وتُستقطع من راتبه القادم');
      await t.tap(key('emp-move-src-hand'));
      await t.pump();
      expect(t.widget<Text>(key('emp-move-source-note')).data, 'يأخذها من النقد الذي جمعه IQD 50,000 — يسلّمك أقلّ في «تسوية مع الموظف»، وتُستقطع من راتبه القادم');
      await t.tap(key('emp-move-src-own'));
      await t.pump();
      await t.tap(find.text('تسجيل سلفة — IQD 50,000'));
      await settle(t);
      final b = server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements').single;
      expect([b['kind'], b['amount'], b['source']], ['advance', 50000, 'own']);
      expect(result, 'سُجّلت: سلفة IQD 50,000 من مالك الخاص');
    });

    testWidgets('القرض «من مالي الخاص»: السطر يقول القسط، ويُرسَل own بقسطه', (t) async {
      await phone(t);
      EmployeeLedgerState.debugSet(const LedgerMe(isEmployee: false, featureEnabled: true, canManage: true, ownAllowed: true));
      await opener(t, (c) => showEmployeeMoveSheet(c, employeeId: 7, name: 'أحمد', initialKind: LedgerKind.loan), (_) {});
      await t.enterText(find.descendant(of: key('emp-move-amount'), matching: find.byType(TextField)), '300');
      await t.enterText(find.descendant(of: key('emp-move-installment'), matching: find.byType(TextField)), '50');
      await t.pump();
      await t.tap(key('emp-move-src-own'));
      await t.pump();
      expect(t.widget<Text>(key('emp-move-source-note')).data, 'من مالك IQD 300,000 — الصندوق و«تسوية مع الموظف» لا يتغيّران، ويُستقطع قسطه مع كلّ راتب');
      await t.tap(find.text('تسجيل قرض — IQD 300,000'));
      await settle(t);
      final b = server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements').single;
      expect([b['kind'], b['amount'], b['installment'], b['source']], ['loan', 300000, 50000, 'own']);
    });

    testWidgets('بلا own_allowed (موظّف الصلاحيّة أو خادمٌ أقدم): الشريحة القديمة، والسطر يقول ما يحدث، والحفظ بالصندوق', (t) async {
      await phone(t);
      EmployeeLedgerState.debugSet(const LedgerMe(isEmployee: false, featureEnabled: true, canManage: true));
      await opener(t, (c) => showEmployeeMoveSheet(c, employeeId: 7, name: 'أحمد'), (_) {});
      expect(key('emp-move-sources'), findsNothing);
      expect(key('emp-move-source'), findsOneWidget);
      expect(key('emp-move-src-own'), findsNothing);
      await t.enterText(find.descendant(of: key('emp-move-amount'), matching: find.byType(TextField)), '20');
      await t.pump();
      expect(t.widget<Text>(key('emp-move-source-note')).data, 'تخرج من الصندوق IQD 20,000 — ينقص متوقَّع «تسوية الحساب»، وتُستقطع من راتبه القادم');
      await t.tap(find.text('تسجيل سلفة — IQD 20,000'));
      await settle(t);
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements').single['source'], 'box');
    });

    testWidgets('OWN_OFF عند الحفظ: رسالة الخادم، والاختيار يعود للصندوق — والورقة باقية', (t) async {
      await phone(t);
      EmployeeLedgerState.debugSet(const LedgerMe(isEmployee: false, featureEnabled: true, canManage: true, ownAllowed: true));
      Object? result = 'x';
      server.moveReplies.add((409, {'success': false, 'code': 'OWN_OFF', 'message': '«من مالي الخاص» غير مفعّل لحسابك — اختر «من الصندوق» أو «من النقد الذي بيده»'}));
      await opener(t, (c) => showEmployeeMoveSheet(c, employeeId: 7, name: 'أحمد'), (r) => result = r);
      await t.enterText(find.descendant(of: key('emp-move-amount'), matching: find.byType(TextField)), '10');
      await t.pump();
      await t.tap(key('emp-move-src-own'));
      await t.pump();
      await t.tap(find.text('تسجيل سلفة — IQD 10,000'));
      await settle(t, frames: 6);
      expect(find.textContaining('غير مفعّل لحسابك'), findsWidgets, reason: 'رسالة الخادم');
      expect(t.widget<Text>(key('emp-move-source-note')).data, startsWith('تخرج من الصندوق IQD 10,000'), reason: 'الاختيار عاد للصندوق');
      await settle(t, frames: 30);
      expect(result, 'x', reason: 'الورقة باقية');
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements').single['source'], 'own');
    });

    test('/me: own_allowed للمدير يُقرأ، وغيابه = لا', () async {
      server.meOwnAllowed = true;
      expect((await EmployeeLedgerApi.me())!.ownAllowed, isTrue);
      server.meOwnAllowed = false;
      expect((await EmployeeLedgerApi.me())!.ownAllowed, isFalse);
    });

    testWidgets('سطر الحركة: سلفةٌ «من مالي الخاص» تقول «من مال المدير الخاص»', (t) async {
      await phone(t);
      final json = ledgerAccountJson();
      final moves = (json['movements'] as List).cast<Map<String, dynamic>>();
      final adv = moves.firstWhere((m) => m['kind'] == 'advance');
      adv['source'] = 'own';
      await t.pumpWidget(app(Scaffold(
        body: SingleChildScrollView(
          child: EmployeeLedgerPanel(account: LedgerAccount.fromJson(json)!, onMove: () {}, onPayslip: () {}, onVoidMove: (_) {}, onVoidPayslip: (_) {}),
        ),
      )));
      await t.pump();
      expect(find.descendant(of: key('emp-ledger-move-${adv['id']}'), matching: find.textContaining('من مال المدير الخاص')), findsOneWidget);
      expect(LedgerMove.fromJson(adv)!.fromOwn, isTrue);
      expect(LedgerMove.fromJson({...adv, 'source': 'hand'})!.fromOwn, isFalse);
    });

    test('النماذج: مصادر الخادم تُقرأ (ومصدرٌ مجهول يُسقط)، والكشف والصرفيّة والتقرير يعرفون «من مالي الخاص»', () {
      final p = PayslipPreview.fromJson(pv('manager')..['sources'] = [...(contract['manager'] as List), {'key': 'card', 'label': 'بطاقة'}])!;
      expect(p.sources.map((s) => s.key).toList(), ['box', 'own', 'hand']);
      expect(p.sources[1].boxChange, 0);
      expect(p.sources[0].boxChange, -375000);
      expect(p.sources[2].handChange, -375000);
      expect(p.sources[1].lines, hasLength(3));
      expect(PayslipPreview.fromJson(ledgerPreviewJson())!.sources, isEmpty, reason: 'خادمٌ أقدم ⇒ لا مصادر');
      final slip = LedgerPayslip.fromJson({'id': 9, 'number': 3, 'status': 'paid', 'source': 'own', 'gross': 525000, 'net': 375000})!;
      expect([slip.fromOwn, slip.fromHand], [true, false]);
      final row = ExpenseRow.fromJson({
        'id': 77, 'amount': 525000, 'expense_date': '2026-11-28 12:00:00',
        'payslip': {'id': 9, 'number': 3, 'employee_id': 7, 'employee_name': 'أحمد', 'source': 'own'},
      })!;
      expect([row.isPayslip, row.payslipOwn], [true, true]);
      final plain = ExpenseRow.fromJson({'id': 78, 'amount': 1000, 'expense_date': '2026-11-28 12:00:00', 'payslip': {'id': 8, 'number': 2, 'source': 'box'}})!;
      expect(plain.payslipOwn, isFalse);
      final k = FinanceKPIs.fromJson({'emp_salaries_sum': 900000, 'salaries_own_sum': 525000, 'salaries_own_count': 1, 'emp_receivable_outstanding': 0});
      expect([k.empSalariesSum, k.ownSalariesSum, k.ownSalariesCount], [900000, 525000, 1]);
      expect(FinanceKPIs.fromJson({'emp_salaries_sum': 900000}).ownSalariesSum, 0);
    });
  });

  group('شاشة حساب الموظف', () {
    testWidgets('الميزة مفتوحة ⇒ «له / عليه» فوق حدوده وتسويته', (t) async {
      await phone(t);
      await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'أحمد', ledger: (canWrite: true, canVoid: true))));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('emp-ledger-panel')), findsOneWidget);
      expect(find.text('حدوده وتسويته معك'), findsOneWidget);
      expect(find.text('الفترة الحاليّة'), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-ledger-move')), findsOneWidget);
    });

    testWidgets('بلا الميزة ⇒ الشاشة كما كانت، ولا نداء للدفتر', (t) async {
      await phone(t);
      await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'أحمد')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('emp-ledger-panel')), findsNothing);
      expect(find.text('حدوده وتسويته معك'), findsNothing);
      expect(find.text('الفترة الحاليّة'), findsOneWidget);
      expect(server.paths.where((p) => p.startsWith('/api/v2/employee-ledger')), isEmpty);
    });

    testWidgets('صاحب الصلاحيّة: اللوحة وحدها — لا حدود ولا تسوية ولا إلغاء، ولا نداء للحدود', (t) async {
      await phone(t);
      await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'أحمد', limitsOn: false, ledger: (canWrite: true, canVoid: false))));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('emp-ledger-panel')), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-ledger-move')), findsOneWidget);
      expect(find.text('إلغاء'), findsNothing);
      expect(find.text('حدوده وتسويته معك'), findsNothing);
      expect(find.byKey(const ValueKey('emp-settle-open')), findsNothing);
      expect(server.paths.where((p) => p.startsWith('/api/v2/employee-limits')), isEmpty);
    });

    testWidgets('نفسه (صاحب الصلاحيّة على حسابه): قراءةٌ بلا أزرار', (t) async {
      await phone(t);
      await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'أحمد', limitsOn: false, ledger: (canWrite: false, canVoid: false))));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('emp-ledger-panel')), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-ledger-move')), findsNothing);
      expect(find.byKey(const ValueKey('emp-ledger-slip')), findsNothing);
    });

    testWidgets('إلغاء حركة: بسببٍ مكتوب ثمّ يُحدَّث الحساب', (t) async {
      await phone(t);
      await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'أحمد', limitsOn: false, ledger: (canWrite: true, canVoid: true))));
      await t.pumpAndSettle();
      final before = server.paths.where((p) => p == '/api/v2/employee-ledger/7').length;
      await t.tap(find.descendant(of: find.byKey(const ValueKey('emp-ledger-move-11')), matching: find.text('إلغاء')));
      await t.pumpAndSettle();
      expect(find.text('إلغاء سلفة'), findsOneWidget);
      // بلا سبب ⇒ لا نداء
      await t.tap(find.byKey(const ValueKey('emp-ledger-void-confirm')));
      await settle(t, frames: 40);
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements/11/void'), isEmpty);
      await t.tap(find.descendant(of: find.byKey(const ValueKey('emp-ledger-move-11')), matching: find.text('إلغاء')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('emp-ledger-void-reason')), 'سُجّلت مرّتين');
      await t.tap(find.byKey(const ValueKey('emp-ledger-void-confirm')));
      await settle(t, frames: 40);
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements/11/void').single['reason'], 'سُجّلت مرّتين');
      expect(server.paths.where((p) => p == '/api/v2/employee-ledger/7').length, before + 1, reason: 'يُعاد التحميل بعد الإلغاء');
    });

    testWidgets('إلغاء آخر كشف: بسببٍ مكتوب', (t) async {
      await phone(t);
      await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'أحمد', limitsOn: false, ledger: (canWrite: true, canVoid: true))));
      await t.pumpAndSettle();
      final btn = find.descendant(of: find.byKey(const ValueKey('emp-ledger-slip-3')), matching: find.text('إلغاء'));
      await t.ensureVisible(btn);
      await t.pumpAndSettle();
      await t.tap(btn);
      await t.pumpAndSettle();
      expect(find.text('إلغاء كشف الراتب 2'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('emp-ledger-void-reason')), 'صُرف خطأً');
      await t.tap(find.byKey(const ValueKey('emp-ledger-void-confirm')));
      await settle(t, frames: 40);
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/payslips/3/void').single['reason'], 'صُرف خطأً');
    });

    testWidgets('تعذّر الدفتر والحدود وصلت ⇒ السبب مكانه، والحدود كما هي', (t) async {
      await phone(t);
      server.accountFails = true;
      await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'أحمد', ledger: (canWrite: true, canVoid: true))));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('emp-ledger-unavailable')), findsOneWidget);
      expect(find.text('الفترة الحاليّة'), findsOneWidget);
    });
  });

  group('التسوية مع الموظف: ما أخذه من النقد الذي بيده', () {
    test('النماذج: hand_taken/to_hand_over — وغيابهما (خادمٌ قبله) null لا صفر', () {
      final p = SettlementPreview.fromJson({
        'cut': {'head_id': 3},
        'cash_in': 350000,
        'hand_taken': 50000,
        'to_hand_over': 300000,
      })!;
      expect(p.handTaken, 50000);
      expect(p.toHandOver, 300000);
      final old = SettlementPreview.fromJson({'cut': {'head_id': 3}, 'cash_in': 350000})!;
      expect(old.handTaken, isNull);
      expect(old.toHandOver, isNull);
      final s = EmployeeLimitStatus.fromJson({'employee': {'id': 7}, 'hand_taken': 50000, 'to_hand_over': 300000})!;
      expect(s.handTaken, 50000);
      expect(s.toHandOver, 300000);
      expect(EmployeeLimitStatus.fromJson({'employee': {'id': 7}})!.handTaken, 0);
    });

    testWidgets('المعاينة تعرض ما يسلّمه فعلاً، والتأكيد يعيد hand_taken للخادم', (t) async {
      await phone(t);
      server.settlePreviewExtra = {'hand_taken': 50000, 'to_hand_over': 300000};
      await opener(t, (c) => showEmployeeSettleSheet(c, employeeId: 7, name: 'أحمد'), (_) {});
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-settle-cash'))).data, 'IQD 300,000');
      expect(find.text('النقد الذي استلمه'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-settle-hand-taken'))).data, 'IQD -50,000');
      await t.tap(find.text('تأكيد التسوية — تصفير النقد'));
      await settle(t, frames: 40);
      final b = server.bodiesOf('POST', '/api/v2/employee-limits/7/settlement').single;
      expect((b['expected'] as Map)['hand_taken'], 50000);
      expect((b['expected'] as Map)['cash_in'], 350000);
    });

    test('«من أين دُفع المبلغ؟» (١٩ ديسمبر): hand_expenses — منها صرفيّاتٌ دفعها من يده، وغيابه صفر', () {
      final p = SettlementPreview.fromJson({'cut': {'head_id': 3}, 'cash_in': 350000, 'hand_taken': 75000, 'hand_expenses': 25000, 'to_hand_over': 275000})!;
      expect((p.handTaken, p.handExpenses, p.toHandOver), (75000, 25000, 275000));
      expect(SettlementPreview.fromJson({'cut': {'head_id': 3}, 'cash_in': 1, 'hand_taken': 5})!.handExpenses, 0);
      final s = EmployeeLimitStatus.fromJson({'employee': {'id': 7}, 'hand_taken': 75000, 'hand_expenses': 25000})!;
      expect((s.handTaken, s.handExpenses), (75000, 25000));
      expect(EmployeeLimitStatus.fromJson({'employee': {'id': 7}})!.handExpenses, 0);
    });

    testWidgets('المعاينة: «منها صرفيّات دفعها» تحت ما أخذه، ولا يُعاد للخادم', (t) async {
      await phone(t);
      server.settlePreviewExtra = {'hand_taken': 75000, 'hand_expenses': 25000, 'to_hand_over': 275000};
      await opener(t, (c) => showEmployeeSettleSheet(c, employeeId: 7, name: 'أحمد'), (_) {});
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-settle-cash'))).data, 'IQD 275,000');
      expect(find.text('أخذ منه (سحب، سلفة، راتب، صرفيّات)'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-settle-hand-expenses'))).data, 'منها صرفيّات دفعها: IQD 25,000');
      await t.tap(find.text('تأكيد التسوية — تصفير النقد'));
      await settle(t, frames: 40);
      final b = server.bodiesOf('POST', '/api/v2/employee-limits/7/settlement').single;
      expect((b['expected'] as Map)['hand_taken'], 75000);
      expect((b['expected'] as Map).containsKey('hand_expenses'), isFalse);
    });

    testWidgets('بلا الحقل ⇒ الورقة والطلب كما كانا حرفاً', (t) async {
      await phone(t);
      await opener(t, (c) => showEmployeeSettleSheet(c, employeeId: 7, name: 'أحمد'), (_) {});
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-settle-cash'))).data, 'IQD 350,000');
      expect(find.byKey(const ValueKey('emp-settle-hand-taken')), findsNothing);
      await t.tap(find.text('تأكيد التسوية — تصفير النقد'));
      await settle(t, frames: 40);
      final b = server.bodiesOf('POST', '/api/v2/employee-limits/7/settlement').single;
      expect(b['expected'], {'cash_in': 350000, 'debt_out': 120000, 'ops_count': 4, 'profit': 20000});
    });
  });

  group('المحرّر: راتب الموظف للمدير وحده', () {
    final catalog = PermissionsCatalog.fromJson({
      'permissions': {
        'subscribers.view': {'label': 'عرض المشتركين', 'category': 'subscribers'},
      },
      'categories': {
        'subscribers': {'label': 'المشتركون'},
      },
      'defaults': {'subscribers.view': true},
      'presets': <String, Object>{},
    });
    final emp = Employee.fromJson({'id': 7, 'username': 'emp1', 'full_name': 'أحمد', 'is_active': true, 'permissions': {}})!;

    Future<void> openEditor(WidgetTester t) => opener(t, (c) => showEmployeeEditorSheet(c, catalog: catalog, employee: emp), (_) {});

    testWidgets('الميزة مفتوحة ⇒ «راتب الموظف» بقيمه المحفوظة، والحفظ يرسل ما تغيّر', (t) async {
      await phone(t);
      PermissionsService.debugSet(isEmployee: false);
      await openEditor(t);
      expect(find.byKey(const ValueKey('emp-salary-section')), findsOneWidget);
      expect(find.text('الراتب الشهريّ'), findsOneWidget);
      expect(find.text('طريقة الأجر'), findsOneWidget);
      expect(t.widget<TextField>(field('emp-salary-amount')).controller!.text, '500,000');
      await t.enterText(field('emp-salary-amount'), '600');
      await t.pump();
      await t.ensureVisible(find.text('عمولة'));
      await settle(t, frames: 5);
      await t.tap(find.text('الاثنان'));
      await t.pump();
      await t.tap(find.text('حفظ'));
      await settle(t, frames: 40);
      final put = server.bodiesOf('PUT', '/api/v2/employee-ledger/7/salary');
      expect(put, hasLength(1));
      expect(put.single, {'amount': 600000, 'cycle': 'monthly', 'pay_day': 28, 'comp_mode': 'both'});
    });

    testWidgets('لم يتغيّر الراتب ⇒ لا نداء', (t) async {
      await phone(t);
      PermissionsService.debugSet(isEmployee: false);
      await openEditor(t);
      expect(find.byKey(const ValueKey('emp-salary-section')), findsOneWidget);
      await t.tap(find.text('حفظ'));
      await settle(t, frames: 40);
      expect(server.bodiesOf('PUT', '/api/v2/employee-ledger/7/salary'), isEmpty);
    });

    testWidgets('أسبوعيّ ⇒ يومٌ من أيّام الأسبوع', (t) async {
      await phone(t);
      PermissionsService.debugSet(isEmployee: false);
      await openEditor(t);
      await t.ensureVisible(find.text('أسبوعيّ'));
      await settle(t, frames: 5);
      await t.tap(find.text('أسبوعيّ'));
      await t.pump();
      expect(find.text('الراتب الأسبوعيّ'), findsOneWidget);
      expect(find.text('الخميس'), findsOneWidget, reason: 'يوم 28 ليس يوم أسبوع ⇒ الخميس');
      await t.tap(find.text('حفظ'));
      await settle(t, frames: 40);
      expect(server.bodiesOf('PUT', '/api/v2/employee-ledger/7/salary').single, {'amount': 500000, 'cycle': 'weekly', 'pay_day': 4, 'comp_mode': 'salary'});
    });

    testWidgets('الميزة مطفأة ⇒ لا حقول ولا قراءة حساب', (t) async {
      await phone(t);
      PermissionsService.debugSet(isEmployee: false);
      server.ledgerFeature = false;
      await openEditor(t);
      expect(find.byKey(const ValueKey('emp-salary-section')), findsNothing);
      expect(server.paths.contains('/api/v2/employee-ledger/7'), isFalse);
    });

    testWidgets('الموظّف (ولو بصلاحيّة الرواتب) ⇒ لا حقول ولا نداء', (t) async {
      await phone(t);
      PermissionsService.debugSet(isEmployee: true, permissions: {'employees.manage': true, 'employees.payroll': true});
      await openEditor(t);
      expect(find.byKey(const ValueKey('emp-salary-section')), findsNothing);
      expect(server.paths.where((p) => p.startsWith('/api/v2/employee-ledger')), isEmpty);
    });

    test('رفض الخادم يعود برسالته، ولم تُقرأ القيم ⇒ لا حفظ', () async {
      final form = EmployeeSalaryForm();
      addTearDown(form.dispose);
      expect(await form.save(7), isNull, reason: 'لم تُعرض ⇒ لا نداء');
      expect(server.bodiesOf('PUT', '/api/v2/employee-ledger/7/salary'), isEmpty);
      expect(await form.load(7), isTrue);
      form.amountCtrl.text = '700,000';
      server.salaryReply = (409, {'success': false, 'code': 'DUE_PENDING', 'message': 'له رواتب مستحقّة لم تُصرف — اصرفها أو تخطَّها قبل تغيير يوم الصرف'});
      expect(await form.save(7), contains('رواتب مستحقّة'));
    });
  });

  group('الإضافة السريعة: «على أيّ موظف؟»', () {
    testWidgets('المنتقي يجلب القائمة، يستثني المستعمل نفسه، ثمّ تُسجَّل الحركة', (t) async {
      await phone(t);
      EmployeeLedgerState.debugSet(LedgerMe(
        isEmployee: true,
        featureEnabled: true,
        canManage: true,
        account: LedgerAccount.fromJson(ledgerAccountJson()
          ..['employee'] = {'id': 9, 'username': 'cashier', 'name': 'صراف'}),
      ));
      Object? result;
      await opener(t, (c) => quickEmployeeMove(c), (r) => result = r);
      expect(find.text('اختر الموظف'), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-pick-7')), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-pick-8')), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-pick-9')), findsNothing, reason: 'لا يسجّل على نفسه');
      expect(find.text('عليه 500,000'), findsOneWidget);
      expect(find.text('راتبٌ مستحقّ'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('emp-pick-7')));
      await settle(t);
      expect(find.text('حركة موظف'), findsOneWidget);
      await t.enterText(field('emp-move-amount'), '30');
      await t.pump();
      await t.tap(find.text('تسجيل سلفة — IQD 30,000'));
      await settle(t, frames: 40);
      expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements').single['amount'], 30000);
      expect(result, isTrue);
    });

    testWidgets('تعذّرت القائمة ⇒ «إعادة المحاولة» لا قائمةٌ فارغة', (t) async {
      await phone(t);
      server.listFails = true;
      await opener(t, (c) => showEmployeePickSheet(c), (_) {});
      expect(find.text('تعذّر تحميل الموظفين الآن'), findsOneWidget);
      expect(find.text('لا موظفين في هذه الصفحة بعد'), findsNothing);
      server.listFails = false;
      await t.tap(find.text('إعادة المحاولة'));
      await settle(t);
      expect(find.byKey(const ValueKey('emp-pick-7')), findsOneWidget);
    });

    test('الحال: بلا جلسة لا نداء؛ و«يدير» من ردّ الخادم وحده', () async {
      await EmployeeLedgerState.ensureFresh(force: true);
      expect(EmployeeLedgerState.manages, isFalse);
      expect(server.paths, isEmpty, reason: 'بلا توكن لا يُسأل الخادم');
      EmployeeLedgerState.note(const LedgerMe(isEmployee: false, featureEnabled: true, canManage: true));
      expect(EmployeeLedgerState.manages, isTrue);
      EmployeeLedgerState.reset();
      expect(EmployeeLedgerState.manages, isFalse, reason: 'تبديل الجلسة يصفّرها');
    });
  });

  group('قسم الموظفين', () {
    testWidgets('المدير والميزة مفتوحة ⇒ زرّ الحساب لكلّ موظف، نقطةٌ لمن له راتبٌ مستحقّ، و«حركة موظف» بالرأس', (t) async {
      // خطّ الاختبار عريض (كلّ حرفٍ مربّع): عرضٌ يسع سطر البطاقة بأزرارها الأربعة
      await phone(t, width: 640);
      PermissionsService.debugSet(isEmployee: false);
      await t.pumpWidget(app(const EmployeesScreen()));
      await settle(t);
      expect(find.byKey(const ValueKey('employee-account-7')), findsOneWidget);
      expect(find.byKey(const ValueKey('employee-account-8')), findsOneWidget);
      expect(find.byKey(const ValueKey('employee-ledger-dot-7')), findsOneWidget, reason: 'راتبٌ مستحقّ');
      expect(find.byKey(const ValueKey('employee-ledger-dot-8')), findsNothing, reason: 'لا شيء له ولا عليه');
      expect(t.takeException(), isNull);
      // «حركة موظف» من الرأس ⇒ «على أيّ موظف؟»
      await t.tap(find.byKey(const ValueKey('employees-ledger-move')));
      await settle(t);
      expect(find.text('اختر الموظف'), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-pick-7')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('emp-pick-8')));
      await settle(t);
      expect(find.text('حركة موظف'), findsOneWidget);
      expect(find.text('سارة'), findsWidgets);
    });

    testWidgets('زرّ الحساب يفتح «له / عليه» فوق حدوده', (t) async {
      // خطّ الاختبار عريض (كلّ حرفٍ مربّع): عرضٌ يسع سطر البطاقة بأزرارها الأربعة
      await phone(t, width: 640);
      PermissionsService.debugSet(isEmployee: false);
      await t.pumpWidget(app(const EmployeesScreen()));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('employee-account-7')));
      await settle(t);
      expect(find.byKey(const ValueKey('emp-ledger-panel')), findsOneWidget);
      expect(find.text('حدوده وتسويته معك'), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-ledger-move')), findsOneWidget);
    });

    testWidgets('الميزة مطفأة لهذه الصفحة ⇒ القسم كما كان (زرّ الحساب للحدود وحدها، بلا نقاط ولا بند الرأس)', (t) async {
      // خطّ الاختبار عريض (كلّ حرفٍ مربّع): عرضٌ يسع سطر البطاقة بأزرارها الأربعة
      await phone(t, width: 640);
      PermissionsService.debugSet(isEmployee: false);
      server.ledgerFeature = false;
      await t.pumpWidget(app(const EmployeesScreen()));
      await settle(t);
      expect(find.byKey(const ValueKey('employee-account-7')), findsOneWidget, reason: 'حدود الموظّف مفتوحة');
      expect(find.byKey(const ValueKey('employee-ledger-dot-7')), findsNothing);
      expect(find.byKey(const ValueKey('employees-ledger-move')), findsNothing);
      expect(server.paths.contains('/api/v2/employee-ledger'), isFalse, reason: 'لا قائمة تُطلب');
      await t.tap(find.byKey(const ValueKey('employee-account-7')));
      await settle(t);
      expect(find.byKey(const ValueKey('emp-ledger-panel')), findsNothing);
      expect(find.text('الفترة الحاليّة'), findsOneWidget);
    });

    testWidgets('موظّفٌ بصلاحيّة الرواتب: يفتح حساب زميله للتسجيل بلا حدودٍ ولا إلغاء، وحسابه هو قراءةً', (t) async {
      // خطّ الاختبار عريض (كلّ حرفٍ مربّع): عرضٌ يسع سطر البطاقة بأزرارها الأربعة
      await phone(t, width: 640);
      PermissionsService.debugSet(isEmployee: true, permissions: {'employees.view': true, 'employees.payroll': true});
      server.meAsEmployee = 9;
      await t.pumpWidget(app(const EmployeesScreen()));
      await settle(t);
      expect(find.byKey(const ValueKey('employee-account-7')), findsOneWidget);
      expect(server.paths.where((p) => p.startsWith('/api/v2/employee-limits/')).where((p) => !p.endsWith('/me')), isEmpty);
      await t.tap(find.byKey(const ValueKey('employee-account-7')));
      await settle(t);
      expect(find.byKey(const ValueKey('emp-ledger-move')), findsOneWidget);
      expect(find.text('إلغاء'), findsNothing, reason: 'الإلغاء للمدير وحده');
      expect(find.text('حدوده وتسويته معك'), findsNothing);
      expect(server.paths.contains('/api/v2/employee-limits/7'), isFalse);
      t.state<NavigatorState>(find.byType(Navigator)).pop();
      await settle(t);
      // حسابه هو: بلا أزرار (الخادم يرفض تسجيله على نفسه)
      await t.tap(find.byKey(const ValueKey('employee-account-9')));
      await settle(t);
      expect(find.byKey(const ValueKey('emp-ledger-panel')), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-ledger-move')), findsNothing);
    });

    testWidgets('موظّفٌ بلا الصلاحيّة ⇒ لا زرّ حساب ولا بند', (t) async {
      // خطّ الاختبار عريض (كلّ حرفٍ مربّع): عرضٌ يسع سطر البطاقة بأزرارها الأربعة
      await phone(t, width: 640);
      PermissionsService.debugSet(isEmployee: true, permissions: {'employees.view': true});
      server.meAsEmployee = 9;
      server.meCanManage = false;
      await t.pumpWidget(app(const EmployeesScreen()));
      await settle(t);
      expect(find.byKey(const ValueKey('employee-account-7')), findsNothing);
      expect(find.byKey(const ValueKey('employees-ledger-move')), findsNothing);
      expect(server.paths.contains('/api/v2/employee-ledger'), isFalse);
    });
  });

  group('بطاقة الموظّف «سلفي وراتبي»', () {
    testWidgets('عليه شيء ⇒ سطرٌ واحد بما عليه، والنقر يفتح حسابه قراءةً', (t) async {
      await phone(t);
      final a = LedgerAccount.fromJson(ledgerAccountJson())!;
      await t.pumpWidget(app(Scaffold(body: EmployeeLedgerCard(loader: () async => a))));
      await t.pumpAndSettle();
      expect(find.text('سلفي وراتبي'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-ledger-card-headline'))).data, 'عليك 500,000');
    });

    testWidgets('لا شيء له (لا راتب ولا حركة) ⇒ لا بطاقة ولا مساحة', (t) async {
      await phone(t);
      final empty = LedgerAccount.fromJson({
        'employee': {'id': 7, 'username': 'emp1', 'name': 'أحمد'},
        'owed': 0,
        'loans_total': 0,
        'owes_total': 0,
        'due_pending': 0,
        'salary': {'amount': null, 'cycle': 'monthly', 'pay_day': 1, 'comp_mode': 'salary', 'configured': false},
        'loans': [],
        'movements': [],
        'payslips': [],
      })!;
      await t.pumpWidget(app(Scaffold(body: EmployeeLedgerCard(loader: () async => empty))));
      await t.pumpAndSettle();
      expect(find.text('سلفي وراتبي'), findsNothing);
    });

    testWidgets('راتبٌ مضبوط بلا حركات ⇒ البطاقة براتبه', (t) async {
      await phone(t);
      final a = LedgerAccount.fromJson({
        'employee': {'id': 7, 'username': 'emp1'},
        'salary': {'amount': 500000, 'cycle': 'monthly', 'pay_day': 28, 'comp_mode': 'salary', 'configured': true},
      })!;
      await t.pumpWidget(app(Scaffold(body: EmployeeLedgerCard(loader: () async => a))));
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-ledger-card-headline'))).data, '500,000 شهريّاً — يوم 28');
    });

    testWidgets('شاشة حسابه: قراءةٌ فقط', (t) async {
      await phone(t);
      final a = LedgerAccount.fromJson(ledgerAccountJson())!;
      await t.pumpWidget(app(EmployeeMyLedgerScreen(initial: a, loader: () async => a)));
      await t.pumpAndSettle();
      expect(find.text('عليك (سلف وقروض)'), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-ledger-move')), findsNothing);
      expect(find.text('إلغاء'), findsNothing);
    });
  });

  group('أثرها في الصندوق', () {
    test('النماذج تقرأ employee_moves — وغيابه (خادمٌ قبله) صفر', () {
      final s = SettlementRecord.fromJson({
        'id': 5,
        'kind': 'settlement',
        'number': 2,
        'status': 'active',
        'expected_amount': 250000,
        'employee_moves': {'sum': -150000, 'count': 2},
        'collectors': [
          {'employee_id': null, 'net_amount': 250000, 'employee_moves': {'sum': -150000, 'count': 2}},
        ],
      })!;
      expect(s.employeeMoves.sum, -150000);
      expect(s.employeeMoves.count, 2);
      expect(s.collectors.single.employeeMoves.count, 2);
      expect(s.moveCount, 2);
      final old = SettlementRecord.fromJson({'id': 5, 'kind': 'settlement', 'status': 'active'})!;
      expect(old.employeeMoves.count, 0);
      final cur = CurrentAccount.fromJson({
        'started': true,
        'totals': {'expected_amount': 100000, 'employee_moves': {'sum': 50000, 'count': 1}},
      })!;
      expect(cur.employeeMoves.sum, 50000);
    });

    testWidgets('سطر الصندوق: خرج (سلف وقروض) / عاد (تسديد واستقطاع)', (t) async {
      late ({String label, String value, bool out}) out, back, zero;
      await t.pumpWidget(app(Builder(builder: (c) {
        out = employeeBoxLine(const MoneyCount(-150000, 2));
        back = employeeBoxLine(const MoneyCount(50000, 1));
        zero = employeeBoxLine(const MoneyCount(0, 2));
        return const SizedBox();
      })));
      await t.pumpAndSettle();
      expect(out.label, 'سلف وقروض الموظفين');
      expect(out.value, '−150,000');
      expect(out.out, isTrue);
      expect(back.label, 'رجع من سلف الموظفين');
      expect(back.value, '+50,000');
      expect(back.out, isFalse);
      expect(zero.label, 'حركات الموظفين (صافيها صفر)');
    });

    testWidgets('حركة الصندوق: نوعها واسم الموظف (لا «تسديد دين —»)', (t) async {
      await phone(t);
      final m = BoxMovement.fromJson({
        'source': 'employee',
        'id': 11,
        'kind': 'emp_advance',
        'direction': 'out',
        'amount': 100000,
        'created_at': '2026-11-13T10:00:00.000Z',
        'subscriber': null,
        'description': 'سلفة: أحمد — عيد',
        'employee_id': null,
      })!;
      final back = BoxMovement.fromJson({
        'source': 'employee',
        'id': 3,
        'kind': 'emp_payslip_recover',
        'direction': 'in',
        'amount': 150000,
        'created_at': '2026-11-13T11:00:00.000Z',
        'description': 'استقطاع سلف وأقساط من كشف راتب رقم 2: أحمد',
      })!;
      await t.pumpWidget(app(Scaffold(body: Column(children: [MovementTile(m: m), MovementTile(m: back)]))));
      await t.pumpAndSettle();
      expect(m.isIn, isFalse);
      expect(find.textContaining('أحمد — عيد'), findsOneWidget);
      expect(find.textContaining('سلفة موظف'), findsOneWidget);
      expect(find.textContaining('استقطاع من راتب'), findsOneWidget);
      expect(find.textContaining('تسديد دين'), findsNothing);
      expect(t.takeException(), isNull);
    });
  });

  group('أثرها في التقرير الماليّ والصرفيات', () {
    test('أرقام الموظفين للعرض وحده: لا تمسّ صافي النقد', () {
      Map<String, dynamic> base() => {'activate_cash_sum': 1000000, 'expenses_sum': 525000, 'expenses_count': 1};
      final plain = FinanceKPIs.fromJson(base());
      expect(plain.hasEmployeeMoves, isFalse);
      expect(plain.showEmployeeReceivable, isFalse);
      final k = FinanceKPIs.fromJson(base()
        ..addAll({
          'emp_salaries_sum': 525000,
          'emp_given_sum': 200000,
          'emp_recovered_sum': 150000,
          'emp_repaid_sum': 20000,
          'emp_receivable_outstanding': 30000,
        }));
      expect(k.hasEmployeeMoves, isTrue);
      expect(k.empSalariesSum, 525000);
      expect(k.empGivenSum, 200000);
      expect(k.empBackSum, 170000);
      expect(k.empOutstanding, 30000);
      expect(k.showEmployeeReceivable, isTrue);
      expect(k.netCash, plain.netCash, reason: 'السلف ليست مصروفاً — الصافي كما كان');
      expect(k.totalCashRevenue, plain.totalCashRevenue);
    });

    test('تسمية سطر «حركة موظف» من أوّل وصفه', () {
      expect(employeeMoveLabel('سلفة: أحمد — عيد'), 'سلفة موظف');
      expect(employeeMoveLabel('قرض: أحمد'), 'قرض موظف');
      expect(employeeMoveLabel('تسديد: أحمد'), 'تسديد موظف');
      expect(employeeMoveLabel('شيءٌ آخر'), 'حركة موظف');
      expect(arabicActionLabel('EMPLOYEE_MOVE', 'مكافأة: أحمد'), 'مكافأة موظف');
    });

    testWidgets('سطر التقرير: السلفة خارجة بالأحمر، التسديد داخل، والمكافأة بلا إشارة نقد', (t) async {
      await phone(t);
      Widget tile(String desc) => ReportLogTile(actionType: 'EMPLOYEE_MOVE', description: desc, amount: 100000, targetName: 'أحمد', createdAt: '2026-11-13T10:00:00.000Z');
      await t.pumpWidget(app(Scaffold(body: Column(children: [tile('سلفة: أحمد'), tile('تسديد: أحمد'), tile('مكافأة: أحمد')]))));
      await t.pumpAndSettle();
      expect(find.text('سلفة موظف'), findsOneWidget);
      expect(find.text('تسديد موظف'), findsOneWidget);
      expect(find.text('مكافأة موظف'), findsOneWidget);
      expect(find.text('IQD -100,000'), findsOneWidget, reason: 'السلفة وحدها خارجة');
      expect(find.text('IQD 100,000'), findsNWidgets(2));
    });

    test('صرفيّة كشف الراتب تُعرَّف برقم كشفها واسم الموظف', () {
      final r = ExpenseRow.fromJson({
        'id': 90,
        'amount': 525000,
        'expense_date': '2026-11-13',
        'note': 'راتب أحمد',
        'payslip': {'id': 3, 'number': 2, 'employee_id': 7, 'employee_name': 'أحمد'},
      })!;
      expect(r.isPayslip, isTrue);
      expect(r.payslipNumber, 2);
      expect(r.payslipEmployee, 'أحمد');
      expect(ExpenseRow.fromJson({'id': 91, 'amount': 1000, 'expense_date': '2026-11-13'})!.isPayslip, isFalse);
    });
  });

  group('راتبٌ واحد للموظف في كلّ صفحاته (المالك ١٤ نوفمبر)', () {
    test('العقد: salary.elsewhere ⇒ أين وكم؛ بلا مبلغٍ ⇒ لا شيء؛ بلا اسمٍ ⇒ «في صفحةٍ أخرى»', () {
      final s = LedgerSalary.fromJson(elsewhereSalaryJson());
      expect(s.configured, isFalse);
      expect(s.describe((n) => '$n'), isNull);
      final e = s.elsewhere!;
      expect(e.pageName, 'صفحة الراتب');
      expect(e.where, 'في صفحة «صفحة الراتب»');
      expect(e.salary.describe(formatIQD), '400,000 شهريّاً — يوم 25');
      expect(LedgerSalaryElsewhere.fromJson({'amount': null, 'cycle': 'monthly'}), isNull);
      expect(LedgerSalaryElsewhere.fromJson({'amount': 100000, 'cycle': 'weekly', 'pay_day': 4})!.where, 'في صفحةٍ أخرى');
      expect(LedgerSalary.fromJson(ledgerAccountJson()['salary']).elsewhere, isNull, reason: 'العقد القديم كما هو');
    });

    testWidgets('اللوحة: «الراتب في صفحة «…»: المبلغ» للمدير و«راتبك …» للموظف', (t) async {
      await phone(t);
      Widget panel(bool selfView) => app(Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: EmployeeLedgerPanel(
                account: LedgerAccount.fromJson(ledgerAccountJson()..['salary'] = elsewhereSalaryJson())!,
                selfView: selfView,
              ),
            ),
          ));
      await t.pumpWidget(panel(false));
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-ledger-salary'))).data, 'الراتب في صفحة «صفحة الراتب»: 400,000 شهريّاً — يوم 25');
      expect(find.byKey(const ValueKey('emp-ledger-salary-due')), findsNothing);
      await t.pumpWidget(panel(true));
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-ledger-salary'))).data, 'راتبك في صفحة «صفحة الراتب»: 400,000 شهريّاً — يوم 25');
    });

    testWidgets('بطاقة «سلفي وراتبي»: لا شيء عليه ولا له ⇒ «راتبك في صفحة «…»»', (t) async {
      await phone(t);
      final a = LedgerAccount.fromJson(ledgerAccountJson()
        ..['owed'] = 0
        ..['loans_total'] = 0
        ..['owes_total'] = 0
        ..['due_pending'] = 0
        ..['loans'] = []
        ..['salary'] = elsewhereSalaryJson())!;
      await t.pumpWidget(app(Scaffold(body: EmployeeLedgerCard(loader: () async => a))));
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const ValueKey('emp-ledger-card-headline'))).data, 'راتبك في صفحة «صفحة الراتب»');
    });

    testWidgets('المحرّر: راتبه في صفحةٍ أخرى ⇒ سطرٌ يقول أين بدل الحقول، والحفظ لا يرسل راتباً', (t) async {
      await phone(t);
      PermissionsService.debugSet(isEmployee: false);
      server.salaryElsewhere = true;
      final catalog = PermissionsCatalog.fromJson({
        'permissions': {
          'subscribers.view': {'label': 'عرض المشتركين', 'category': 'subscribers'},
        },
        'categories': {
          'subscribers': {'label': 'المشتركون'},
        },
        'defaults': {'subscribers.view': true},
        'presets': <String, Object>{},
      });
      final emp = Employee.fromJson({'id': 7, 'username': 'emp1', 'full_name': 'أحمد', 'is_active': true, 'permissions': {}})!;
      await opener(t, (c) => showEmployeeEditorSheet(c, catalog: catalog, employee: emp), (_) {});
      expect(find.byKey(const ValueKey('emp-salary-section')), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('emp-salary-elsewhere')));
      await settle(t, frames: 5);
      expect(find.text('400,000 شهريّاً — يوم 25 — في صفحة «صفحة الراتب»'), findsOneWidget);
      expect(find.text('للموظف راتبٌ واحد لكلّ صفحاته — يُعدَّل ويُصرف من تلك الصفحة.'), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-salary-amount')), findsNothing);
      expect(find.text('طريقة الأجر'), findsNothing);
      await t.tap(find.text('حفظ'));
      await settle(t, frames: 40);
      expect(server.bodiesOf('PUT', '/api/v2/employee-ledger/7/salary'), isEmpty);
    });
  });
}
