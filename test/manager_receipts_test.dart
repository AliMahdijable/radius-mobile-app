import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:rad_mysvcs/api/el_managers_api.dart';
import 'package:rad_mysvcs/api/manager_receipts_api.dart';
import 'package:rad_mysvcs/api/managers_api.dart';
import 'package:rad_mysvcs/api/receipt_settings_api.dart';
import 'package:rad_mysvcs/api/whatsapp_api.dart';
import 'package:rad_mysvcs/core/platform/app_platform.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/screens/managers/sheets/add_custom_debt_sheet.dart';
import 'package:rad_mysvcs/screens/managers/sheets/balance_op_sheet.dart';
import 'package:rad_mysvcs/screens/managers/sheets/pay_debt_sheet.dart';
import 'package:rad_mysvcs/screens/receipts/receipts_archive_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/_print_receipt_checkbox.dart';
import 'package:rad_mysvcs/services/manager_receipt_print.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/print_output.dart';
import 'package:rad_mysvcs/services/print_prefs.dart';

import 'sim_el/sim_harness.dart';

/// «وصولات المدراء» بالتطبيق (١٦ ديسمبر ٢٠٢٦ — الخادم server/managerReceipts.js، الويب client-v2/src/lib/manager-receipts.ts).
///   • النموذج والمعاملات: رقم العمليّة من الردّ (خادمٌ أقدم ⇒ null)، الصفّ والوصل، والمدّة بأيّام بغداد والبحث رقماً أو اسماً.
///   • الوصل المطبوع: أسطره (لا رصيد ايرث لنك، الفائدة، المتبقّي بعد التسديد، «نسخة») وصفحةٌ لكلّ وصل بالكاشير وA4.
///   • الطباعة: وصلٌ لكلّ رقم ثمّ مستندٌ واحد؛ ما تعذّر إصداره يُقال والباقي يُطبع.
///   • النوافذ: خانة «طباعة وصل» مطفأةٌ افتراضاً؛ معلَّمةً ⇒ الوصل برقم العمليّة قبل الإغلاق؛ «ديون أخرى» بأكثر من دين ⇒ مستندٌ واحد.
///   • الأرشيف: تبويب «المدراء» حين يراه المستخدم وحده؛ الصفوف بلا قصّ؛ الطباعة من الصفّ تُصدر الرقم ثمّ تحدّث القائمة.

class _FakeBackend implements PrintBackend {
  final calls = <String>[];
  final docs = <PrintDoc>[];

  @override
  Future<bool> layout(PrintDoc doc) async {
    calls.add('layout');
    docs.add(doc);
    return true;
  }

  @override
  Future<bool> direct(Printer printer, PrintDoc doc) async {
    calls.add('direct');
    docs.add(doc);
    return true;
  }

  @override
  Future<List<Printer>> printers() async => const [];
}

/// صفحات PDF: كائنات «/Type /Page» (لا «/Pages»).
int _pages(PrintDoc d) => RegExp(r'/Type\s*/Page(?![s])').allMatches(latin1.decode(d.bytes, allowInvalid: true)).length;

Map<String, dynamic> _printable(Map<String, dynamic> ref, int no, {bool copy = false}) {
  final src = ref['source'];
  final pay = src == 'mdpay';
  return {
    'id': 500 + (ref['ref_id'] as int),
    'receipt_no': no,
    'source': src,
    'ref_id': ref['ref_id'],
    'kind': pay ? 'other_debt_pay' : (src == 'mdebt' ? 'other_debt' : 'points'),
    'title': 'وصل',
    'label': '',
    'manager': {'id': '1520', 'username': 'admin@must1982'},
    'amount': pay ? 10000 : 2,
    'unit': pay || src == 'mdebt' ? 'IQD' : 'points',
    'note': null,
    'pay_type': null,
    'fee': null,
    'balance': null,
    'debt': pay ? {'reason': 'سلفة', 'total': 50000, 'paid_upto': 30000, 'remaining': 20000} : null,
    'by': null,
    'operation_at': 1765900000000,
    'printed_at': 1765900060000,
    'printed_by': 'admin@popq',
    'reprint_count': copy ? 1 : 0,
    'copy': copy,
  };
}

void main() {
  const v = SimVariant(390, dark: false);
  setUpAll(simSetUpAll);

  // ═══════════════════════════ النموذج والمعاملات ═══════════════════════════
  group('النموذج والمعاملات', () {
    test('رقم العمليّة من الردّ: الصالح وحده — خادمٌ أقدم أو ردٌّ تالف ⇒ null', () {
      expect(ManagerReceiptRef.fromJson({'source': 'mbm', 'ref_id': 901}), const ManagerReceiptRef('mbm', 901));
      expect(ManagerReceiptRef.fromJson({'source': 'el', 'ref_id': '77'}), const ManagerReceiptRef('el', 77));
      for (final bad in [
        null,
        'x',
        <String, dynamic>{},
        {'source': 'mbm'},
        {'source': 'x', 'ref_id': 1},
        {'source': 'mbm', 'ref_id': 0},
        {'source': 'mbm', 'ref_id': -3},
        {'source': 'mbm', 'ref_id': 1.5},
      ]) {
        expect(ManagerReceiptRef.fromJson(bad), isNull, reason: '$bad');
      }
    });

    test('ردود العمليّات تحمل الرقم (الإيداع وايرث لنك)', () {
      final el = ElTopupResult.fromBody({'success': true, 'message': 'تمّ', 'receipt_ref': {'source': 'el', 'ref_id': 12}});
      expect(el.receipt, const ManagerReceiptRef('el', 12));
      expect(ElTopupResult.fromBody({'success': true}).receipt, isNull);
    });

    test('الصفّ: المطبوع برقمه ونسخه، والنقاط بالنقاط، والملغاة لا تُطبع', () {
      final it = ManagerArchiveItem.fromJson({
        'key': 'el:77', 'source': 'el', 'ref_id': 77, 'kind': 'el_topup_loan', 'kind_label': 'شحن رصيد بالآجل',
        'manager': {'id': '3', 'username': 'وكيل'}, 'amount': '1500000.00', 'unit': 'IQD', 'note': null, 'at': 1765900000000,
        'by': 'acc.emp', 'voided': false, 'printable': true,
        'receipt': {'id': 12, 'receipt_no': 41, 'printed_at': 1765900060000, 'reprint_count': 2},
      })!;
      expect((it.key, it.amount, it.printed, it.receiptNo, it.reprints, it.by, it.points), ('el:77', 1500000, true, 41, 2, 'acc.emp', false));
      final pts = ManagerArchiveItem.fromJson({'source': 'mbm', 'ref_id': 898, 'kind': 'points', 'amount': 25, 'unit': 'points', 'printable': true})!;
      expect((pts.points, pts.printed, pts.blockedReason), (true, false, null));
      final v0 = ManagerArchiveItem.fromJson({'source': 'mbm', 'ref_id': 899, 'kind': 'withdraw', 'amount': 1, 'voided': true, 'printable': false})!;
      expect(v0.blockedReason, isNotNull);
      expect(ManagerArchiveItem.fromJson({'source': 'zz', 'ref_id': 1}), isNull);
    });

    test('الوصل: الفائدة المسجَّلة، والدين وتسديده، و«نسخة»', () {
      final p = ManagerPrintable.fromJson({
        'id': 9, 'receipt_no': 41, 'source': 'mbm', 'ref_id': 901, 'kind': 'deposit_cash', 'title': 'وصل إيداع رصيد', 'label': 'إيداع رصيد نقداً',
        'manager': {'id': '41', 'username': 'mgr.north'}, 'amount': '250000.00', 'unit': 'IQD', 'pay_type': 'cash',
        'fee': {'amount': 5000, 'collect': 'cash', 'kind': 'percent', 'value': 2, 'recorded': true},
        'balance': {'before': 900000, 'after': 850000}, 'by': 'acc.emp', 'operation_at': 1765900000000, 'printed_by': 'boss', 'copy': true,
      })!;
      expect((p.receiptNo, p.amount, p.payLoan, p.fee!.amount, p.fee!.cash, p.fee!.percent, p.copy), (41, 250000, false, 5000, true, true, true));
      expect(ManagerPrintable.fromJson({'id': 1, 'source': 'mbm', 'fee': {'amount': 0}})!.fee, isNull, reason: 'فائدةٌ صفر لا تُطبع');
    });

    test('المعاملات: أيّام بغداد، والبحث رقماً (والعربيّة) أو اسماً، والحال والنوع والموضع', () {
      final now = DateTime.utc(2026, 12, 16, 22, 30); // 01:30 بغداد ١٧ ديسمبر
      expect(ManagerReceiptsApi.params(now: now), {'limit': 40, 'to': '2026-12-17', 'from': '2026-11-18'});
      expect(ManagerReceiptsApi.params(now: now, spanDays: 7)['from'], '2026-12-11');
      expect(ManagerReceiptsApi.params(now: now, query: ' ٤١ ')['no'], '41');
      expect(ManagerReceiptsApi.params(now: now, query: '00041')['no'], '41');
      final byName = ManagerReceiptsApi.params(now: now, query: 'mgr.n', type: ManagerReceiptType.payDebt, state: ManagerReceiptState.unprinted, cursor: '1.mbm.3');
      expect((byName['manager'], byName['no'], byName['type'], byName['state'], byName['cursor']), ('mgr.n', null, 'pay_debt', 'unprinted', '1.mbm.3'));
      expect(ManagerReceiptsApi.params(now: now, spanDays: 9999)['from'], '2025-11-13', reason: 'الخادم يقبل حتى ٤٠٠ يوم');
    });
  });

  // ═══════════════════════════ الوصل المطبوع ═══════════════════════════
  group('الوصل المطبوع', () {
    ManagerPrintable p(Map<String, dynamic> m) => ManagerPrintable.fromJson({
          'id': 1, 'receipt_no': 41, 'source': 'mbm', 'ref_id': 1, 'manager': {'id': '41', 'username': 'mgr.north'}, 'operation_at': 1765900000000,
          ...m,
        })!;

    test('الأسطر: لا رصيد ايرث لنك، والفائدة وطريقتها، والمتبقّي بعد التسديد، والنقاط', () {
      final dep = ManagerReceiptPrint.lines(p({
        'kind': 'el_topup_loan', 'source': 'el', 'amount': 70000, 'pay_type': 'loan', 'by': 'acc.emp',
        'fee': {'amount': 2000, 'collect': 'debt', 'kind': 'fixed', 'value': 2000, 'recorded': true}, 'balance': {'before': 900000, 'after': 830000},
      }));
      final text = dep.map((l) => '${l.k}: ${l.v}').join('\n');
      expect(text, contains('شحن رصيد بالآجل'));
      expect(text, contains('70,000 د.ع'));
      expect(text, contains('آجل (دين على المدير)'));
      expect(text, contains('2,000 د.ع — أُضيفت ديناً'));
      expect(text, contains('acc.emp'));
      expect(text, isNot(contains('900,000')), reason: 'رصيد الوكيل نفسه لا يُطبع على وصل الفرعيّ');
      expect(dep.where((l) => l.strong).map((l) => l.v).toList(), ['70,000 د.ع']);
      final pay = ManagerReceiptPrint.lines(p({
        'kind': 'other_debt_pay', 'source': 'mdpay', 'amount': 10000, 'debt': {'reason': 'سلفة', 'total': 50000, 'paid_upto': 30000, 'remaining': 20000},
      }));
      expect(pay.map((l) => (l.k, l.v)).toList(), containsAll([('الدين', 'سلفة'), ('أصل الدين', '50,000 د.ع'), ('المتبقّي بعد التسديد', '20,000 د.ع')]));
      final pts = ManagerReceiptPrint.lines(p({'kind': 'points', 'amount': 25, 'unit': 'points'}));
      expect(pts.firstWhere((l) => l.strong).v, '25 نقطة');
    });

    testWidgets('صفحةٌ لكلّ وصل بالكاشير وA4، و«نسخة»', (t) async {
      final list = [p({'kind': 'withdraw', 'amount': 40000}), p({'kind': 'points', 'amount': 3, 'unit': 'points', 'copy': true, 'receipt_no': 42})];
      await t.runAsync(() async {
        for (final f in [PdfPageFormat.roll80, PdfPageFormat.a4]) {
          final d = await ManagerReceiptPrint.buildForTest(list, f, shop: 'محلّ الاختبار');
          expect(d.document.pdfPageList.pages.length, 2, reason: '$f');
          final bytes = await d.save();
          expect(String.fromCharCodes(bytes.take(4)), '%PDF');
        }
      });
    });
  });

  // ═══════════════════════════ الطباعة والنوافذ ═══════════════════════════
  group('الطباعة والنوافذ', () {
    late SimServer server;
    late _FakeBackend fake;
    var issued = <Map<String, dynamic>>[];
    var nextNo = 41;

    const m = Manager(id: 1520, username: 'admin@must1982', firstname: 'مصطفى', lastname: 'حمزه', mobile: '', totalDebt: 0);

    setUp(() async {
      server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@popq'});
      WhatsAppApi.clearCaches();
      PermissionsService.debugSet(isEmployee: false);
      ReceiptSettingsApi.clearCache();
      fake = _FakeBackend();
      PrintOutput.backend = fake;
      AppPlatform.debugIsDesktop = true;
      PrintPrefs.printer.value = null;
      issued = [];
      nextNo = 41;
      server.reply('GET', '/api/v2/receipt-settings', 200, {'success': true, 'data': {'shop_name': 'محلّ الاختبار', 'paper_size': 'pos', 'show_qr': 0}});
      server.on('POST', '/api/printed-receipts/manager-issue', (o) {
        final b = Map<String, dynamic>.from(o.data as Map);
        issued.add(b);
        if (b['ref_id'] == 666) return const SimReply(409, {'success': false, 'code': 'RECEIPT_VOIDED', 'message': 'هذه العمليّة أُلغيت — لا وصل لها'});
        return SimReply(200, {'success': true, 'existing': false, 'receipt': _printable(b, nextNo++)});
      });
      server.reply('POST', '/api/fcm/send-manager-balance-update', 200, {'success': true});
      server.reply('POST', '/api/whatsapp/send-message', 200, {'success': true});
    });
    tearDown(() {
      AppPlatform.debugIsDesktop = null;
      ReceiptSettingsApi.clearCache();
    });

    testWidgets('وصلٌ لكلّ رقم ثمّ مستندٌ واحد؛ وما تعذّر يُقال والباقي يُطبع', (t) async {
      late ({PrintResult? result, String? error}) r;
      await t.runAsync(() async => r = await ManagerReceiptPrint.printRefs(const [ManagerReceiptRef('mdpay', 61), ManagerReceiptRef('mdpay', 62)]));
      expect(issued.map((b) => '${b['source']}:${b['ref_id']}').toList(), ['mdpay:61', 'mdpay:62']);
      expect((r.result!.ok, r.error), (true, null));
      expect(fake.calls, ['layout']);
      expect(_pages(fake.docs.single), 2);
      await t.runAsync(() async => r = await ManagerReceiptPrint.printRefs(const [ManagerReceiptRef('mbm', 666), ManagerReceiptRef('mbm', 5)]));
      expect((r.result!.ok, r.error), (true, 'هذه العمليّة أُلغيت — لا وصل لها'));
      expect(_pages(fake.docs.last), 1);
      await t.runAsync(() async => r = await ManagerReceiptPrint.printRefs(const [ManagerReceiptRef('mbm', 666)]));
      expect((r.result, r.error), (null, 'هذه العمليّة أُلغيت — لا وصل لها'));
      expect(fake.calls, hasLength(2), reason: 'لا طباعة بلا وصل');
    });

    Future<void> openPoints(WidgetTester t, {required bool tick}) async {
      await pumpSim(
        t,
        v,
        home: (ctx) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showBalanceOpSheet(ctx, m, preselected: BalanceOpKind.addPoints, otherDebts: 0),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.byType(PrintReceiptCheckbox), findsOneWidget, reason: 'الخانة فوق الزرّ');
      expect(t.widget<PrintReceiptCheckbox>(find.byType(PrintReceiptCheckbox)).value, isFalse, reason: 'مطفأةٌ افتراضاً');
      if (tick) {
        await t.tap(find.byType(PrintReceiptCheckbox));
        await t.pumpAndSettle();
      }
      await t.enterText(find.byType(TextField).first, '2');
      await t.pumpAndSettle();
    }

    Future<void> submit(WidgetTester t) async {
      await t.tap(find.byType(SheetFooterBar));
      for (var i = 0; i < 40; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pumpAndSettle();
    }

    testWidgets('النقاط والخانة معلَّمة ⇒ الوصل برقم حركة الدفتر ثمّ الإغلاق', (t) async {
      server.reply('POST', '/api/v2/managers/1520/add-points', 200, {'success': true, 'receipt_ref': {'source': 'mbm', 'ref_id': 901}});
      await openPoints(t, tick: true);
      await submit(t);
      expect(issued, [
        {'source': 'mbm', 'ref_id': 901}
      ]);
      expect(fake.calls, ['layout']);
      expect(find.byType(SheetFooterBar), findsNothing, reason: 'الورقة أُغلقت بعد الطباعة');
      await simDrain(t);
    });

    testWidgets('الخانة مطفأة ⇒ لا وصل؛ وخادمٌ أقدم بلا رقم ⇒ لا طلب ولا طباعة', (t) async {
      server.reply('POST', '/api/v2/managers/1520/add-points', 200, {'success': true, 'receipt_ref': {'source': 'mbm', 'ref_id': 902}});
      await openPoints(t, tick: false);
      await submit(t);
      expect(issued, isEmpty);
      expect(fake.calls, isEmpty);
      await simDrain(t);
      server.reply('POST', '/api/v2/managers/1520/add-points', 200, {'success': true});
      await openPoints(t, tick: true);
      await submit(t);
      expect(issued, isEmpty);
      expect(fake.calls, isEmpty);
      await simDrain(t);
    });

    testWidgets('«ديون أخرى» بأكثر من دين (الأقدم أوّلاً) ⇒ وصلان بمستندٍ واحد', (t) async {
      server.reply('GET', '/api/admin/manager-debts', 200, {
        'success': true,
        'debts': [
          {'id': 8, 'debtor_admin_id': 1520, 'amount': 20000, 'paid_amount': 0, 'remaining_amount': 20000, 'status': 'open', 'debt_date': '2026-12-05'},
          {'id': 7, 'debtor_admin_id': 1520, 'amount': 30000, 'paid_amount': 20000, 'remaining_amount': 10000, 'status': 'partial', 'debt_date': '2026-12-01'},
        ],
      });
      for (final id in [7, 8]) {
        server.reply('POST', '/api/admin/manager-debts/$id/payments', 200, {
          'success': true, 'paymentId': 54 + id, 'status': 'paid', 'receipt_ref': {'source': 'mdpay', 'ref_id': 54 + id},
        });
      }
      await pumpSim(
        t,
        v,
        home: (ctx) => Scaffold(
          body: Center(
            child: ElevatedButton(onPressed: () => showPayDebtSheet(ctx, m, initialCustomRemaining: 30000), child: const Text('open')),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.byType(PrintReceiptCheckbox));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, '30000');
      await t.pumpAndSettle();
      await submit(t);
      expect(server.calls('POST', '/api/admin/manager-debts/7/payments'), hasLength(1));
      expect(server.calls('POST', '/api/admin/manager-debts/8/payments'), hasLength(1));
      expect(issued.map((b) => b['ref_id']).toList(), [61, 62]);
      expect(fake.calls, ['layout']);
      expect(_pages(fake.docs.single), 2);
      await simDrain(t);
    });

    testWidgets('«دين آخر» جديد ⇒ الوصل برقم الدين نفسه', (t) async {
      server.reply('POST', '/api/admin/manager-debts', 200, {'success': true, 'id': 501, 'receipt_ref': {'source': 'mdebt', 'ref_id': 501}});
      await pumpSim(
        t,
        v,
        home: (ctx) => Scaffold(
          body: Center(child: ElevatedButton(onPressed: () => showAddCustomDebtSheet(ctx, m), child: const Text('open'))),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.byType(PrintReceiptCheckbox));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, '70000');
      await t.pumpAndSettle();
      await submit(t);
      expect(issued, [
        {'source': 'mdebt', 'ref_id': 501}
      ]);
      expect(fake.calls, ['layout']);
      await simDrain(t);
    });
  });

  // ═══════════════════════════ الأرشيف ═══════════════════════════
  group('الأرشيف — تبويب «المدراء»', () {
    late SimServer server;
    late _FakeBackend fake;
    final queries = <Map<String, dynamic>>[];
    final posts = <(String, Map<String, dynamic>)>[];

    Map<String, dynamic> row(String key, String kind, int amount, {Map<String, dynamic> o = const {}}) {
      final parts = key.split(':');
      return {
        'key': key, 'source': parts[0], 'ref_id': int.parse(parts[1]), 'kind': kind, 'kind_label': kind,
        'manager': {'id': '41', 'username': 'mgr.north'}, 'amount': amount, 'unit': kind == 'points' ? 'points' : 'IQD', 'note': null,
        'at': 1765900000000, 'by': null, 'voided': false, 'printable': true, 'receipt': null, ...o,
      };
    }

    final rows = [
      row('mbm:901', 'deposit_cash', 250000, o: {'by': 'acc.emp', 'note': 'نقداً باليد'}),
      row('el:77', 'el_topup_loan', 1500000, o: {
        'manager': {'id': '3', 'username': 'وكيل الجنوب الكبير للاتصالات والإنترنت'},
        'receipt': {'id': 12, 'receipt_no': 41, 'printed_at': 1765900060000, 'reprint_count': 2},
      }),
      row('mbm:899', 'withdraw', 40000, o: {'voided': true, 'printable': false}),
      row('mbm:898', 'points', 25),
      row('mdpay:55', 'other_debt_pay', 10000, o: {'by': 'acc.emp', 'note': 'دفعةٌ أولى من سلفةٍ طويلة الوصف جدّاً لاختبار السطر الطويل على الشاشات الضيّقة'}),
      row('mdebt:20', 'other_debt', 70000),
    ];

    Future<void> setUpArchive({bool canView = true}) async {
      server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@popq'});
      PermissionsService.debugSet(isEmployee: false);
      ReceiptSettingsApi.clearCache();
      fake = _FakeBackend();
      PrintOutput.backend = fake;
      AppPlatform.debugIsDesktop = true;
      PrintPrefs.printer.value = null;
      queries.clear();
      posts.clear();
      server.reply('GET', '/api/v2/receipt-settings', 200, {'success': true, 'data': {'shop_name': 'محلّ الاختبار', 'paper_size': 'pos', 'show_qr': 0}});
      server.on('GET', '/api/printed-receipts/archive', (o) => o.queryParameters['probe'] == '1'
          ? const SimReply(200, {'success': true, 'available': true, 'can_view': true})
          : const SimReply(200, {'success': true, 'available': true, 'data': [], 'next': null}));
      server.on('GET', '/api/printed-receipts/manager-archive', (o) {
        if (o.queryParameters['probe'] == '1') return SimReply(200, {'success': true, 'available': true, 'can_view': canView});
        queries.add(Map<String, dynamic>.from(o.queryParameters));
        return SimReply(200, {'success': true, 'available': true, 'data': rows, 'next': null, 'own_only': false});
      });
      for (final name in ['manager-issue', 'manager-reprint']) {
        server.on('POST', '/api/printed-receipts/$name', (o) {
          final b = Map<String, dynamic>.from(o.data as Map);
          posts.add((name, b));
          final ref = name == 'manager-issue' ? b : {'source': 'el', 'ref_id': 77};
          return SimReply(200, {'success': true, 'existing': name != 'manager-issue', 'receipt': _printable(ref, name == 'manager-issue' ? 43 : 41, copy: name != 'manager-issue')});
        });
      }
    }

    tearDown(() {
      AppPlatform.debugIsDesktop = null;
      ReceiptSettingsApi.clearCache();
    });

    Future<void> openManagersTab(WidgetTester t, SimVariant variant, {double scale = 1}) async {
      await pumpSim(t, variant, home: (_) => MediaQuery.withClampedTextScaling(
            minScaleFactor: scale,
            maxScaleFactor: scale,
            child: const ReceiptsArchiveScreen(),
          ));
      await t.pumpAndSettle();
      expect(find.text('المدراء'), findsOneWidget, reason: 'التبويب ظاهر');
      await t.tap(find.text('المدراء'));
      await t.pumpAndSettle();
    }

    testWidgets('تبويب «المدراء»: الصفوف، والملغاة معطّلة، والطباعة تُصدر ثمّ تحدّث', (t) async {
      await setUpArchive();
      await openManagersTab(t, v);
      expect(find.byType(MgrReceiptRowTile), findsNWidgets(6));
      expect(queries.first['from'], isNotNull);
      expect(find.text('No. 00041'), findsOneWidget);
      expect(find.text('25 نقطة'), findsOneWidget);
      final voided = t.widget<IconButton>(find.byKey(const ValueKey('mgr-print-mbm:899')));
      expect(voided.onPressed, isNull, reason: 'الملغاة لا تُطبع');
      await t.tap(find.byKey(const ValueKey('mgr-print-mbm:901')));
      for (var i = 0; i < 30; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pumpAndSettle();
      expect(posts.single.$1, 'manager-issue');
      expect(posts.single.$2, {'source': 'mbm', 'ref_id': 901});
      expect(fake.calls, ['layout']);
      expect(queries.length, greaterThanOrEqualTo(2), reason: 'القائمة تُحدَّث بعد الإصدار');
      await t.tap(find.byKey(const ValueKey('mgr-print-el:77')));
      for (var i = 0; i < 30; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pumpAndSettle();
      expect(posts.last.$1, 'manager-reprint');
      expect(posts.last.$2, {'id': 12});
      await simDrain(t);
    });

    testWidgets('البحث: الرقم رقمُ وصل والاسم اسمُ مدير', (t) async {
      await setUpArchive();
      await openManagersTab(t, v);
      await t.enterText(find.byType(TextField).first, '٤١');
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(queries.last['no'], '41');
      await t.enterText(find.byType(TextField).first, 'mgr');
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect((queries.last['manager'], queries.last['no']), ('mgr', null));
      await simDrain(t);
    });

    testWidgets('لا يراه المستخدم ⇒ لا تبويب، والأرشيف كما كان', (t) async {
      await setUpArchive(canView: false);
      await pumpSim(t, v, home: (_) => const ReceiptsArchiveScreen());
      await t.pumpAndSettle();
      expect(find.text('المدراء'), findsNothing);
      expect(find.byType(MgrReceiptRowTile), findsNothing);
      await simDrain(t);
    });

    for (final w in [320.0, 390.0]) {
      testWidgets('عرض $w × خطّ ١٫٢: لا فيضان، والمبلغ والاسم كاملان', (t) async {
        await setUpArchive();
        await openManagersTab(t, SimVariant(w, dark: false), scale: 1.2);
        expect(t.takeException(), isNull);
        for (final k in ['mbm:901', 'el:77', 'mdpay:55']) {
          final amount = t.getRect(find.byKey(ValueKey('mgr-amount-$k')));
          final tile = t.getRect(find.byKey(ValueKey('mgr-row-$k')));
          expect(amount.left >= tile.left - 0.5 && amount.right <= tile.right + 0.5, isTrue, reason: '$k: المبلغ داخل صفّه');
          final p = t.renderObject<RenderParagraph>(find.byKey(ValueKey('mgr-amount-$k')));
          expect(p.didExceedMaxLines, isFalse, reason: '$k: المبلغ لا يُقصّ');
          final n = t.renderObject<RenderParagraph>(find.byKey(ValueKey('mgr-name-$k')));
          expect(n.didExceedMaxLines, isFalse, reason: '$k: الاسم لا يُقصّ');
        }
        await simDrain(t);
      });
    }
  });
}
