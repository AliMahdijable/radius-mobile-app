import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/employee_ledger_api.dart';
import 'package:rad_mysvcs/screens/employees/employee_ledger_widgets.dart';
import 'package:rad_mysvcs/services/op_date.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'employee_ledger/ledger_fixture.dart';

/// «تحديد تاريخ الحركة» (١٠ ديسمبر ٢٠٢٦ — المالك: «ماكو تعين تاريخ لازم تفكر بي كيف تضمن التاريخ»): حقل «التاريخ» بنافذة «حركة موظف»
/// (اليوم · أمس · يومٌ آخر) بقدرة «تاريخ العمليّة» نفسها، وما يُرسل، وتنبيه التسوية المسكّرة، و«سُجّلت …» على الحركة المتأخّرة.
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
    OpDate.reset();
  });

  tearDown(() {
    PermissionsService.debugReset();
    EmployeeLedgerState.reset();
    OpDate.reset();
  });

  // ─────────────── نقيّة ───────────────
  group('نقيّة (كالموقع حرفاً)', () {
    test('اليوم ببغداد، وأمس، والأيّام', () {
      expect(baghdadDayOf(DateTime.utc(2026, 12, 9, 22, 30)), '2026-12-10', reason: '01:30 بغداد يوم ١٠');
      expect(baghdadDayOf(DateTime.utc(2026, 12, 9, 20, 59)), '2026-12-09');
      expect(addDayStr('2026-12-01', -1), '2026-11-30');
      expect(addDayStr('2026-03-01', -1), '2026-02-28');
      expect(moveDayOf(MoveDateMode.today, '2026-12-01', '2026-12-10'), '2026-12-10');
      expect(moveDayOf(MoveDateMode.yesterday, null, '2026-12-10'), '2026-12-09');
      expect(moveDayOf(MoveDateMode.pick, '2026-12-05', '2026-12-10'), '2026-12-05');
      expect(moveDayOf(MoveDateMode.pick, 'x', '2026-12-10'), '2026-12-10', reason: 'ناقصٌ ⇒ اليوم');
      expect(moveDayLabel('2026-12-05'), '2026/12/05');
    });

    test('ما يمنع: ناقص، مستقبل، أقدم من الحدّ — والحدّ نفسه مسموح', () {
      const t = '2026-12-10';
      expect(moveDateProblem(MoveDateMode.today, null, 31, t), isNull);
      expect(moveDateProblem(MoveDateMode.yesterday, null, 7, t), isNull);
      expect(moveDateProblem(MoveDateMode.pick, null, 31, t), MoveDateProblem.incomplete);
      expect(moveDateProblem(MoveDateMode.pick, '2026-12-11', 31, t), MoveDateProblem.future);
      expect(moveDateProblem(MoveDateMode.pick, '2026-11-09', 31, t), isNull, reason: '٣١ يوماً بالضبط');
      expect(moveDateProblem(MoveDateMode.pick, '2026-11-08', 31, t), MoveDateProblem.tooOld);
      expect(moveDateProblem(MoveDateMode.pick, '2026-12-03', 7, t), isNull);
      expect(moveDateProblem(MoveDateMode.pick, '2026-12-02', 7, t), MoveDateProblem.tooOld);
    });

    test('التسوية التي يمسّها نقد الحركة، وتنبيهها حين يقع اليوم داخلها', () {
      expect(settlementOfMove(LedgerKind.advance, 'box'), 'box');
      expect(settlementOfMove(LedgerKind.loan, 'hand'), 'hand');
      expect(settlementOfMove(LedgerKind.advance, 'own'), isNull, reason: 'من مالي الخاص لا نقد');
      expect(settlementOfMove(LedgerKind.withdraw, 'box'), 'hand', reason: 'السحب بيده دائماً');
      expect(settlementOfMove(LedgerKind.repayment, 'hand'), 'box');
      expect(settlementOfMove(LedgerKind.bonus, 'box'), isNull);
      expect(settlementOfMove(LedgerKind.deduction, 'box'), isNull);
      const s = EmpSettled(box: SettledCut(day: '2026-12-08', number: 7), hand: SettledCut(day: '2026-12-01'));
      const t = '2026-12-10';
      expect(closedSettlementNote(LedgerKind.advance, 'box', '2026-12-08', t, s),
          'هذا اليوم ضمن «تسوية الحساب» رقم 7 المسكّرة (2026/12/08) — المبلغ يدخل التسوية المفتوحة الآن، والتقرير يحسبه بيومه.');
      expect(closedSettlementNote(LedgerKind.advance, 'box', '2026-12-09', t, s), isNull, reason: 'بعد آخر تسوية');
      expect(closedSettlementNote(LedgerKind.withdraw, 'box', '2026-11-30', t, s),
          'هذا اليوم ضمن «تسوية مع الموظف» المسكّرة (2026/12/01) — المبلغ يدخل التسوية المفتوحة الآن، والتقرير يحسبه بيومه.');
      expect(closedSettlementNote(LedgerKind.bonus, 'box', '2026-12-01', t, s), isNull, reason: 'بلا نقد');
      expect(closedSettlementNote(LedgerKind.advance, 'box', t, t, s), isNull, reason: 'اليوم نفسه');
      expect(closedSettlementNote(LedgerKind.advance, 'box', '2026-12-01', t, null), isNull);
      expect(moveDateAfter(LedgerKind.advance, 'box'), 'وتُحسب بتقارير ذلك اليوم، والمبلغ يدخل التسوية المفتوحة الآن.');
      expect(moveDateAfter(LedgerKind.bonus, 'box'), 'وتُحسب بتقارير ذلك اليوم.');
    });

    test('النماذج: «سُجّلت لاحقاً» من الخادم، وآخر تسوية', () {
      final late = LedgerMove.fromJson({
        'id': 5, 'kind': 'advance', 'amount': 5000, 'date': '2026-12-08', 'recorded_late': true, 'created_at': '2026-12-10T15:30:00.000Z',
      })!;
      expect(late.recordedAt, DateTime.utc(2026, 12, 10, 15, 30));
      final same = LedgerMove.fromJson({'id': 6, 'kind': 'advance', 'amount': 5000, 'date': '2026-12-10', 'created_at': '2026-12-10T15:30:00.000Z'})!;
      expect(same.recordedAt, isNull, reason: 'بلا العلم ⇒ لا «سُجّلت»');
      final s = EmpSettled.fromJson({
        'box': {'cut_at': '2026-12-09T22:30:00.000Z', 'day': '2026-12-10', 'number': 7},
        'hand': {'day': 'x'},
      });
      expect(s.box!.day, '2026-12-10');
      expect(s.box!.number, 7);
      expect(s.hand, isNull, reason: 'يومٌ تالف ⇒ لا تنبيه');
      expect(EmpSettled.fromJson(null).box, isNull);
    });
  });

  // ─────────────── الورقة ───────────────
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
    t.view.physicalSize = Size(width, 1600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
  }

  Future<void> settle(WidgetTester t, {int frames = 20}) async {
    for (var i = 0; i < frames; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester t, void Function(Object? r) onResult) async {
    await t.pumpWidget(app(Builder(
      builder: (c) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async => onResult(await showEmployeeMoveSheet(c, employeeId: 7, name: 'أحمد')),
            child: const Text('افتح'),
          ),
        ),
      ),
    )));
    await t.pumpAndSettle();
    await t.tap(find.text('افتح'));
    await settle(t);
  }

  Finder amountField() => find.descendant(of: find.byKey(const ValueKey('emp-move-amount')), matching: find.byType(EditableText));
  String noteText(WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey('emp-move-date-note'))).data!;
  final today = baghdadDayOf(DateTime.now());

  testWidgets('المدير: «اليوم» افتراضاً ⇒ «أمس» بتاريخه وتنبيه التسوية المسكّرة ⇒ يُرسل date ويقول التاريخ', (t) async {
    await phone(t);
    OpDate.debugSet(const OpDateCap(enabled: true, can: true, maxDays: 31));
    server.settled = {
      'box': {'cut_at': '${today}T05:00:00.000Z', 'day': today, 'number': 7},
      'hand': null,
    };
    Object? result;
    await open(t, (r) => result = r);
    expect(find.byKey(const ValueKey('emp-move-date')), findsOneWidget);
    expect(noteText(t), 'تُسجَّل بتاريخ اليوم.');
    expect(server.paths.where((x) => x == '/api/v2/employee-ledger/7/settled'), isEmpty, reason: 'لا قراءة تسوية لليوم');
    await t.enterText(amountField(), '50');
    await t.pump();
    await t.ensureVisible(find.byKey(const ValueKey('emp-move-date-yesterday')));
    await t.tap(find.byKey(const ValueKey('emp-move-date-yesterday')));
    await settle(t, frames: 6);
    final y = addDayStr(today, -1);
    expect(noteText(t), 'تُسجَّل بتاريخ ${moveDayLabel(y)} — وتُحسب بتقارير ذلك اليوم، والمبلغ يدخل التسوية المفتوحة الآن.');
    expect(find.byKey(const ValueKey('emp-move-date-warn')), findsOneWidget, reason: 'أمس داخل تسوية الصندوق المسكّرة اليوم');
    expect(find.textContaining('«تسوية الحساب» رقم 7 المسكّرة'), findsOneWidget);
    await t.tap(find.textContaining('تسجيل سلفة'));
    await settle(t);
    final posts = server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements');
    expect(posts, hasLength(1));
    expect(posts.single['date'], y);
    expect(posts.single['amount'], 50000);
    expect(result, 'سُجّلت: سلفة IQD 50,000 · بتاريخ ${moveDayLabel(y)}');
  });

  testWidgets('«اليوم»: الطلب بلا date كما كان حرفاً', (t) async {
    await phone(t);
    OpDate.debugSet(const OpDateCap(enabled: true, can: true, maxDays: 31));
    Object? result;
    await open(t, (r) => result = r);
    await t.enterText(amountField(), '7');
    await t.pump();
    await t.tap(find.textContaining('تسجيل سلفة'));
    await settle(t);
    final posts = server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements');
    expect(posts.single.containsKey('date'), isFalse);
    expect(result, 'سُجّلت: سلفة IQD 7,000');
  });

  testWidgets('موظّفٌ بلا الصلاحيّة: «اليوم» مقفلة وسببها، والطلب بلا date', (t) async {
    await phone(t);
    OpDate.debugSet(const OpDateCap(enabled: true, can: false, maxDays: 0));
    await open(t, (_) {});
    expect(find.byKey(const ValueKey('emp-move-date-locked')), findsOneWidget);
    expect(find.text('تسجيلها بتاريخٍ سابق يحتاج صلاحيةً من مديرك.'), findsOneWidget);
    expect(find.byKey(const ValueKey('emp-move-date-yesterday')), findsNothing);
    await t.enterText(amountField(), '9');
    await t.pump();
    await t.tap(find.textContaining('تسجيل سلفة'));
    await settle(t);
    expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements').single.containsKey('date'), isFalse);
  });

  testWidgets('المفتاح مطفأ للصفحة: لا حقل، والطلب كما كان', (t) async {
    await phone(t);
    await open(t, (_) {});
    expect(find.byKey(const ValueKey('emp-move-date')), findsNothing);
    expect(find.byKey(const ValueKey('emp-move-date-locked')), findsNothing);
  });

  testWidgets('رفض الخادم للتاريخ (OP_DATE_*) ⇒ رسالته، والحقل يرجع «اليوم»', (t) async {
    await phone(t);
    OpDate.debugSet(const OpDateCap(enabled: true, can: true, maxDays: 31));
    server.moveReplies.add((403, {'success': false, 'code': 'OP_DATE_FORBIDDEN', 'message': 'تسجيلها بتاريخٍ سابق يحتاج صلاحيةً من مديرك — سجّلها بتاريخ اليوم'}));
    await open(t, (_) {});
    await t.enterText(amountField(), '5');
    await t.pump();
    await t.ensureVisible(find.byKey(const ValueKey('emp-move-date-yesterday')));
    await t.tap(find.byKey(const ValueKey('emp-move-date-yesterday')));
    await settle(t, frames: 4);
    await t.tap(find.textContaining('تسجيل سلفة'));
    await settle(t);
    expect(find.textContaining('يحتاج صلاحيةً من مديرك'), findsWidgets);
    expect(server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements').single['date'], addDayStr(today, -1));
    // القدرة تُسأل من جديد (الخادم هنا بلا /op-date ⇒ مطفأ) والاختيار رجع لليوم: الحقل غاب، والإعادة بلا date
    expect(server.paths.where((x) => x == '/api/v2/op-date'), hasLength(1));
    expect(find.byKey(const ValueKey('emp-move-date')), findsNothing);
    await settle(t, frames: 60); // رسالة الخطأ تغطّي الزرّ ثوانيَ
    await t.tap(find.textContaining('تسجيل سلفة'));
    await settle(t);
    final posts = server.bodiesOf('POST', '/api/v2/employee-ledger/7/movements');
    expect(posts, hasLength(2));
    expect(posts.last.containsKey('date'), isFalse, reason: 'رجع لليوم');
  });
}
