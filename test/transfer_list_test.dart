import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/transfer_pay_api.dart';
import 'package:rad_mysvcs/screens/reports/v2/cash_by_via_card.dart';
import 'package:rad_mysvcs/screens/reports/widgets/report_export.dart';
import 'package:rad_mysvcs/screens/settlements/transfer_list_sheet.dart';
import 'package:rad_mysvcs/screens/settlements/transfer_pots.dart';
import 'package:rad_mysvcs/screens/settlements/tw_cover_line.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'sim_el/sim_harness.dart';

/// «حوالات الطريقة» (٦ ديسمبر — وكيلٌ على بطاقة «رصيد الحوالات» ونقلها المالك: «الحركات ما جا نعرفها … منو اللي يحوّل، لا بالتسوية
/// ولا بالتقارير، بس مجموع كلّي طالع» ثمّ «دقق بهل شي بكل مكان يظهر بي … عرض المشترك وتحميلهم كاكسل و pdf وواتساب»). الخادم:
/// GET /api/v2/transfer-pots/list (`783b15ed`+`e9fe52af`) ⇒ الحوالات وراء كلّ رقم بمقابلة «لمن السحب» نفسها. البيانات نفسها التي فحص
/// بها الموقع (`8717d429`، ~/work_1206twweb/chk): «لم تُسحب» = 95,000 = رصيد ماستر، «وصل» 230,000، «سُحب» 135,000.
int _b(int d, int h, [int m = 0]) => DateTime.utc(2026, 11, d, h - 3, m).millisecondsSinceEpoch;
int _d12(int d, int h, [int m = 0]) => DateTime.utc(2026, 12, d, h - 3, m).millisecondsSinceEpoch;

Map<String, Object?> _it(Map<String, Object?> o) =>
    {'sale_id': null, 'emp': null, 'emp_name': null, 'key': 'master', 'via': 'master', 'label': 'ماستر', 'last_wd_ms': null, ...o};

final _list = [
  _it({'id': 930001, 'at_ms': _b(25, 10), 'op': 'activate', 'who': 'maj.hz55', 'name': 'حارث زيدان ابو ايهم الفاو GTGH PON', 'emp': 'emp.ali', 'emp_name': 'علي الموظّف', 'amount': 60000, 'pending': 30000, 'withdrawn': 30000, 'last_wd_ms': _b(28, 17, 57)}),
  _it({'id': 936582, 'at_ms': _b(26, 20, 2), 'op': 'pay', 'who': 'maj.su57', 'name': 'سفيان اسماعيل ابو ريان', 'amount': 70000, 'pending': 0, 'withdrawn': 70000, 'last_wd_ms': _b(28, 17, 57)}),
  _it({'id': 942586, 'at_ms': _b(27, 18, 47), 'op': 'activate', 'who': 'maj.smt', 'name': 'قصي صادق جمعية', 'amount': 35000, 'pending': 0, 'withdrawn': 35000, 'last_wd_ms': _b(28, 17, 57)}),
  _it({'id': 950001, 'at_ms': _b(29, 10, 5), 'op': 'activate', 'who': 'maj.new', 'name': null, 'amount': 35000, 'pending': 35000, 'withdrawn': 0}),
  _it({'id': 950010, 'at_ms': _b(29, 14), 'op': 'manager', 'who': 'مدير الكرادة', 'name': null, 'amount': 30000, 'pending': 20000, 'withdrawn': 0}),
  _it({'id': 950020, 'at_ms': _b(30, 9), 'op': 'credit', 'who': 'maj.su57', 'name': 'سفيان اسماعيل ابو ريان', 'amount': -10000, 'pending': 0, 'withdrawn': 0}),
  _it({'id': null, 'sale_id': 77, 'at_ms': _d12(1, 11, 30), 'op': 'sale', 'who': 'cust.user', 'name': 'زبون المحلّ أحمد', 'emp': 'emp.ali', 'emp_name': 'علي الموظّف', 'amount': 10000, 'pending': 10000, 'withdrawn': 0}),
];
const _w7 = [(930001, 30000), (936582, 70000), (942586, 35000)];
final _pots = [
  {'key': 'master', 'via': 'master', 'name': null, 'label': 'ماستر', 'received': 230000, 'withdrawn': 135000, 'balance': 95000, 'count': 7},
  {'key': 'zaincash', 'via': 'zaincash', 'name': null, 'label': 'زين كاش', 'received': 20000, 'withdrawn': 20000, 'balance': 0, 'count': 1},
];
Map<String, dynamic> get _potsData => {'available': true, 'pots': _pots, 'total': 95000, 'withdrawals': const [], 'can_withdraw': true};

num _sum(List<Map<String, Object?>> xs, String k) => xs.fold<num>(0, (a, x) => a + (x[k] as num? ?? 0));

List<String> _texts(WidgetTester t, Finder of) => [
      for (final e in find.descendant(of: of, matching: find.byType(RichText)).evaluate())
        (e.renderObject as RenderParagraph).text.toPlainText().replaceAll(RegExp('[\u2066-\u2069]'), '').replaceAll('\u00A0', ' '),
    ];

/// نصوص النافذة المقصوصة — لا يُقبل شيء (الأسماء تنكسر أسطراً ولا تُختصر، والأرقام تصغر ولا تُقصّ).
List<String> _cut(WidgetTester t) => [
      for (final e in find.descendant(of: find.byKey(const ValueKey('tw-list-sheet')), matching: find.byType(RichText)).evaluate())
        if (e.renderObject case final RenderParagraph r when r.didExceedMaxLines) r.text.toPlainText(),
    ];

Future<void> _shot(WidgetTester t, String name, SimVariant v) async {
  final out = Platform.environment['VISUAL_OUT'];
  if (out == null || out.isEmpty) return;
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(simRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('$out/${name}_${v.tag}.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
}

void main() {
  late SimServer server;
  late List<Map<String, String>> listQs;
  late int failNext;
  late bool namesOk;
  final exports = <ReportExportRequest>[];

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': 'speednet-iq:859', 'auth.admin_username': 'admin@laith'});
    PermissionsService.debugSet(isEmployee: false);
    listQs = [];
    failNext = 0;
    namesOk = true;
    exports.clear();
    ReportExportActions.debugSink = (r) async => exports.add(r);
    server.reply('GET', '/api/v2/transfer-pots', 200, {'success': true, 'data': _potsData});
    server.on('GET', '/api/v2/transfer-pots/list', (req) {
      final q = {for (final e in req.queryParameters.entries) e.key: '${e.value}'};
      listQs.add(q);
      if (failNext > 0) {
        failNext--;
        return SimReply(409, {'success': false, 'code': 'TRANSFER_FAILED', 'message': 'تعذّرت قراءة الحوالات'});
      }
      List<Map<String, Object?>> items;
      var found = true;
      if (q['wid'] != null) {
        found = q['wid'] == '7';
        items = found ? [for (final (id, x) in _w7) {..._list.firstWhere((i) => i['id'] == id), 'x': x}] : [];
      } else {
        items = [for (final i in _list) if (q['key'] == null || i['key'] == q['key']) i];
        if (q['ops'] != null) {
          final ops = q['ops']!.split(',');
          items = [for (final i in items) if (ops.contains(i['op'])) i];
        }
      }
      return SimReply(200, {
        'success': true,
        'data': {
          'items': items,
          'found': found,
          'unmatched': 0,
          'names_ok': namesOk,
          'totals': {'count': items.length, 'amount': _sum(items, 'amount'), 'pending': _sum(items, 'pending'), 'withdrawn': _sum(items, 'withdrawn')},
          'pots': _pots,
        },
      });
    });
  });

  tearDown(() {
    PermissionsService.debugReset();
    ReportExportActions.debugSink = null;
  });

  group('القراءة والحساب', () {
    test('السطر: الحقول، والبيع بلا رقم سطر، والاسم العربيّ ثمّ اليوزر، والحال', () {
      final items = [for (final j in _list) TwListItem.fromJson(j)!];
      expect(items.length, 7);
      final a = items.first;
      expect([a.id, a.op, a.who, a.empName, a.pending, a.withdrawn, a.state], [930001, 'activate', 'maj.hz55', 'علي الموظّف', 30000, 30000, TwItemState.partial]);
      expect(a.nameFor(), 'حارث زيدان ابو ايهم الفاو GTGH PON');
      expect(a.userFor(), 'maj.hz55');
      final noName = items[3];
      expect(noName.nameFor(), 'maj.new');
      expect(noName.userFor(), isNull, reason: 'اليوزر مرّةً واحدة');
      expect(noName.state, TwItemState.pending);
      expect(items[1].state, TwItemState.withdrawn);
      expect(items[4].nameFor(), 'مدير الكرادة');
      expect(items[4].userFor(), isNull, reason: 'المدير الفرعيّ بلا يوزر مشترك');
      expect(items[5].state, TwItemState.negative);
      final sale = items[6];
      expect([sale.id, sale.saleId, sale.nameFor(), sale.userFor()], [null, 77, 'زبون المحلّ أحمد', 'cust.user']);
      expect(TwListItem.fromJson({'at_ms': null}), isNull);
      expect(TwListItem.fromJson('x'), isNull);
      expect(TwListData.fromJson({'items': 'x'}), isNull);
    });

    test('«ما يراه الموظّف»: اليوزر مخفيّ ⇒ الاسم أو «بلا اسم»، ولا يوزر بعد الاسم', () {
      final items = [for (final j in _list) TwListItem.fromJson(j)!];
      expect(items[3].nameFor(usernames: false), 'بلا اسم');
      expect(items[0].nameFor(usernames: false), 'حارث زيدان ابو ايهم الفاو GTGH PON');
      expect(items.every((i) => i.userFor(usernames: false) == null), isTrue);
      expect(items[6].nameFor(usernames: false), 'زبون المحلّ أحمد');
      final saleNoName = TwListItem.fromJson({..._list[6], 'name': null})!;
      expect(saleNoName.nameFor(usernames: false), 'زبون المحلّ', reason: 'يوزر زبون البيع مخفيٌّ أيضاً');
      expect(saleNoName.nameFor(), 'cust.user');
    });

    test('الشرائح والمجاميع: «لم تُسحب» = الرصيد 95,000، «الكلّ» = وصل 230,000، «سُحبت» 135,000، والبحث بالعربيّ والأرقام', () {
      final items = [for (final j in _list) TwListItem.fromJson(j)!];
      final p = twListPick(items, TwListTab.pending);
      expect(p.map((i) => i.id ?? -i.saleId!), [930001, 950001, 950010, -77]);
      expect(twListSums(p).pending, 95000);
      final all = twListSums(twListPick(items, TwListTab.all));
      expect([all.count, all.amount, all.pending, all.withdrawn], [7, 230000, 95000, 135000]);
      expect(twListPick(items, TwListTab.withdrawn).length, 3);
      expect(twListSearch(items, 'زيدان').single.id, 930001);
      expect(twListSearch(items, 'MAJ.SMT').single.id, 942586);
      expect(twListSearch(items, '٣٥٠٠٠').length, 2, reason: 'الأرقام العربيّة كالإنجليزيّة');
      expect(twListSearch(items, 'maj.smt', usernames: false), isEmpty, reason: 'اليوزر المخفيّ لا يُبحث به');
      expect(twListSearch(items, 'علي الموظّف').length, 2, reason: 'بمن سجّلها');
      expect(twStamp(_b(25, 10)), '2026/11/25 10:00');
    });

    test('«المستلم حسب الطريقة»: السطور تحمل مفتاح الطريقة (للقائمة)، والكاش «cash»', () {
      final c = CashByViaData.fromJson({
        'cash': 50000, 'transfers_sum': 220000,
        'transfers': [
          {'key': 'master', 'via': 'master', 'label': 'ماستر', 'sum': 200000, 'count': 5},
          {'key': 'other:آسيا', 'via': 'other', 'label': 'آسيا', 'sum': 20000, 'count': 1},
        ],
      })!;
      expect(c.rows(270000).map((r) => r.key), ['cash', 'master', 'other:آسيا']);
      expect(c.rows(270000).first.sum, 50000);
    });

    test('الملفّ: العربيّ ثمّ اليوزر، المبالغ بإشارتها، الحال ومن سجّلها؛ والموظّف المخفيّ عنه اليوزر بلا عمودٍ له', () {
      final items = [for (final j in _list) TwListItem.fromJson(j)!];
      final t = twListExportTable(items, usernames: true, withX: false);
      expect(t.columns, ['المشترك', 'اليوزر', 'العمليّة', 'المبلغ', 'سُحب منها', 'الباقي', 'الحال', 'الوقت', 'سجّلها']);
      expect(t.weights.length, t.columns.length);
      expect(t.rows.first, ['حارث زيدان ابو ايهم الفاو GTGH PON', 'maj.hz55', 'تفعيل', '60,000', '30,000', '30,000', 'سُحب IQD 30,000 · باقي IQD 30,000', '2026/11/25 10:00', 'علي الموظّف']);
      expect(t.rows[5][3], '−10,000');
      expect(t.rows[5][6], 'إلغاء — يُنقص الرصيد');
      expect(t.rows[3][8], 'المدير');
      expect(t.rows[4][1], '', reason: 'المدير الفرعيّ بلا يوزر');
      expect(t.summary.map((s) => s.label), ['عدد الحوالات', 'المبلغ', 'سُحب للصندوق', 'لم يُسحب']);
      expect(t.summary[1].value, 'IQD 230,000');
      final h = twListExportTable(items, usernames: false, withX: true);
      expect(h.columns.contains('اليوزر'), isFalse);
      expect(h.columns, contains('سُحب بهذا السحب'));
      expect(h.rows.expand((r) => r).any((c) => c.contains('maj.') || c.contains('cust.user')), isFalse);
      expect(h.rows[3].first, 'بلا اسم');
    });
  });

  group('النافذة', () {
    for (final v in const [SimVariant(320, dark: true), SimVariant(390, dark: false)]) {
      testWidgets('«رصيد الحوالات» › «عرض الحوالات ومن حوّلها» @${v.tag}: «لم تُسحب» = الرصيد، الشرائح، والأسماء والحال ومن سجّلها', (t) async {
        if (v.width == 320) {
          t.platformDispatcher.textScaleFactorTestValue = 1.2;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        }
        await pumpSim(t, v,
            home: (_) => Scaffold(body: ListView(padding: const EdgeInsets.all(12), children: [TransferPotsCard(data: TransferPotsData.fromJson(_potsData))])));
        expect(find.byKey(const ValueKey('transfer-pot-list-master')), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('transfer-pot-list-master')));
        await t.pumpAndSettle();
        expect(listQs, [
          {'key': 'master'}
        ], reason: 'key وحده — لا فترة ولا أنواع ولا أرشيف');
        final sheet = find.byKey(const ValueKey('tw-list-sheet'));
        expect(sheet, findsOneWidget);
        final all = _texts(t, sheet).join(' | ');
        expect(all, contains('حوالات ماستر'));
        expect(all, contains('IQD 230,000'));
        expect(all, contains('IQD 135,000'));
        expect(all, contains('IQD 95,000'));
        expect(all, contains('لم تُسحب (4)'));
        expect(all, contains('الكلّ (7)'));
        expect(all, contains('سُحبت (3)'));
        expect(find.byKey(const ValueKey('tw-list-mismatch')), findsNothing, reason: 'المجموع = رصيد الطريقة');
        // الأحدث أوّلاً: البيع، المدير، maj.new، حارث
        final ids = [for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && '${(w.key as ValueKey<String>).value}'.startsWith('tw-list-item-')).evaluate()) '${(e.widget.key as ValueKey<String>).value}'];
        expect(ids, ['tw-list-item-s77', 'tw-list-item-950010', 'tw-list-item-950001', 'tw-list-item-930001']);
        final a = _texts(t, find.byKey(const ValueKey('tw-list-item-930001'))).join(' | ');
        expect(a, contains('حارث زيدان ابو ايهم الفاو GTGH PON · maj.hz55'));
        expect(a, contains('بيد علي الموظّف'));
        expect(a, contains('سُحب IQD 30,000 · باقي IQD 30,000'));
        final d = _texts(t, find.byKey(const ValueKey('tw-list-item-950001'))).join(' | ');
        expect('maj.new'.allMatches(d).length, 1, reason: d);
        expect(d, contains('بيد المدير'));
        expect(_texts(t, find.byKey(const ValueKey('tw-list-sum'))).join(' '), contains('IQD 95,000'));
        expect(find.byKey(const ValueKey('tw-list-export')), findsOneWidget);
        expect(_cut(t), isEmpty);
        expect(t.takeException(), isNull);
        await _shot(t, 'tw_list_pending', v);
        // «الكلّ»: 7 والإلغاء بمبلغه السالب
        await t.tap(find.text('الكلّ (7)'));
        await t.pumpAndSettle();
        final neg = _texts(t, find.byKey(const ValueKey('tw-list-item-950020'))).join(' | ');
        expect(neg, contains('IQD −10,000'));
        expect(neg, contains('إلغاء — يُنقص الرصيد'));
        await _shot(t, 'tw_list_all', v);
        await t.tap(find.text('سُحبت (3)'));
        await t.pumpAndSettle();
        final c = _texts(t, find.byKey(const ValueKey('tw-list-item-942586'))).join(' | ');
        expect(c, contains('سُحبت 28/11'));
        expect(find.byKey(const ValueKey('tw-list-item-950001')), findsNothing);
        expect(_cut(t), isEmpty);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('التصدير: PDF · Excel · واتساب (PDF للمشاركة) بما على الشاشة — الشريحة والبحث في رأس الملفّ', (t) async {
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => Scaffold(body: Builder(builder: (c) => Center(child: TextButton(onPressed: () => showTransferListSheet(c, const TwPotScope(key: 'master', label: 'ماستر', via: 'master')), child: const Text('فتح'))))));
      await t.tap(find.text('فتح'));
      await t.pumpAndSettle();
      for (final label in ['PDF', 'Excel', 'واتساب']) {
        await t.tap(find.descendant(of: find.byKey(const ValueKey('tw-list-export')), matching: find.text(label)));
        await t.pumpAndSettle();
      }
      expect(exports.map((r) => r.how), ['pdf', 'csv', 'share']);
      final pdf = exports.first;
      expect(pdf.title, 'حوالات ماستر');
      expect(pdf.columns.take(2), ['المشترك', 'اليوزر']);
      expect(pdf.rows.length, 4, reason: '«لم تُسحب» وحدها');
      // بالتسلسل (١٠ ديسمبر): الشاشة الأحدث أوّلاً، والملفّ من الأقدم — الأحدث آخره
      expect(pdf.rows.last.take(2), ['زبون المحلّ أحمد', 'cust.user'], reason: 'الأحدث آخر الملفّ');
      expect(pdf.rows.first.take(2), ['حارث زيدان ابو ايهم الفاو GTGH PON', 'maj.hz55'], reason: 'الأقدم أوّله');
      expect(pdf.details, containsAll(['الحال: لم تُسحب', 'المجموع: IQD 135,000 · 4 حوالات']));
      expect(pdf.summary.map((s) => s.label), contains('لم يُسحب'));
      // البحث يحصر القائمة والملفّ، ورأسه يسمّيه
      await t.enterText(find.descendant(of: find.byKey(const ValueKey('tw-list-search')), matching: find.byType(TextField)), 'زيدان');
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byKey(const ValueKey('tw-list-export')), matching: find.text('Excel')));
      await t.pumpAndSettle();
      final x = exports.last;
      expect(x.rows.length, 1);
      expect(x.rows.single.first, 'حارث زيدان ابو ايهم الفاو GTGH PON');
      expect(x.details, contains('بحث: زيدان'));
      expect(t.takeException(), isNull);
    });

    testWidgets('موظّفٌ أُخفي عنه اليوزر: «بلا اسم» ولا يوزر بالنافذة ولا بالملفّ', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: const {'settlements.view': true}, hidden: const {'usernames'});
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => Scaffold(body: Builder(builder: (c) => Center(child: TextButton(onPressed: () => showTransferListSheet(c, const TwPotScope(key: 'master', label: 'ماستر', via: 'master')), child: const Text('فتح'))))));
      await t.tap(find.text('فتح'));
      await t.pumpAndSettle();
      await t.tap(find.text('الكلّ (7)'));
      await t.pumpAndSettle();
      final all = _texts(t, find.byKey(const ValueKey('tw-list-sheet'))).join(' | ');
      expect(all, isNot(contains('maj.')));
      expect(all, isNot(contains('cust.user')));
      expect(all, contains('بلا اسم'));
      await t.tap(find.descendant(of: find.byKey(const ValueKey('tw-list-export')), matching: find.text('Excel')));
      await t.pumpAndSettle();
      final x = exports.single;
      expect(x.columns.contains('اليوزر'), isFalse);
      expect(x.rows.expand((r) => r).any((c) => c.contains('maj.') || c.contains('cust.user')), isFalse);
    });

    testWidgets('تعذّر القراءة ⇒ «تعذّرت» بلا مجاميع ولا تصدير، و«أعد المحاولة» ⇒ القائمة؛ وتعذّر الأسماء يُقال', (t) async {
      failNext = 1;
      namesOk = false;
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => Scaffold(body: Builder(builder: (c) => Center(child: TextButton(onPressed: () => showTransferListSheet(c, const TwPotScope(key: 'master', label: 'ماستر', via: 'master')), child: const Text('فتح'))))));
      await t.tap(find.text('فتح'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('tw-list-error')), findsOneWidget);
      expect(find.byKey(const ValueKey('tw-list-totals')), findsNothing);
      expect(find.byKey(const ValueKey('tw-list-export')), findsNothing);
      await t.tap(find.byKey(const ValueKey('tw-list-retry')));
      await t.pumpAndSettle();
      expect(listQs.length, 2);
      expect(find.byKey(const ValueKey('tw-list-item-930001')), findsOneWidget);
      expect(find.byKey(const ValueKey('tw-list-names')), findsOneWidget);
    });

    testWidgets('«سحب للصندوق»: «يغطّي هذا السحب» الأقدم أوّلاً — كامل الرصيد 4 حوالات، و50,000 حارث + جزءٌ من maj.new', (t) async {
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => Scaffold(body: Builder(builder: (c) => Center(child: TextButton(onPressed: () => showTransferWithdrawSheet(c, TransferPotData.fromJson(_pots.first)!), child: const Text('سحب'))))));
      await t.tap(find.text('سحب'));
      await t.pumpAndSettle();
      final box = find.byKey(const ValueKey('transfer-withdraw-covers'));
      await t.ensureVisible(box);
      var txt = _texts(t, box).join(' | ');
      expect(txt, contains('يغطّي هذا السحب — 4 حوالات'));
      expect(txt.indexOf('حارث') < txt.indexOf('maj.new'), isTrue, reason: 'الأقدم أوّلاً');
      expect(txt, contains('جزءٌ من 60,000'));
      expect(txt, contains('وحوالة غيرها — عرض الكلّ'));
      await _shot(t, 'tw_withdraw_covers', const SimVariant(390, dark: false));
      await t.enterText(find.byKey(const ValueKey('transfer-withdraw-amount')), '50000');
      await t.pumpAndSettle();
      txt = _texts(t, box).join(' | ');
      expect(txt, contains('يغطّي هذا السحب — حوالتان'));
      expect(txt, contains('IQD 20,000'));
      expect(txt, contains('جزءٌ من 35,000'));
      expect(txt, isNot(contains('مدير الكرادة')));
      expect(listQs.length, 1, reason: 'قراءةٌ واحدة للنافذة');
      expect(t.takeException(), isNull);
    });

    testWidgets('«لمن السحب» › «عرض الكلّ وتصديرها»: نافذة السحب بحصّة كلّ حوالة', (t) async {
      final cover = TwCover.fromJson({
        'count': 3, 'from_ms': _b(25, 10), 'to_ms': _b(27, 18, 47), 'total': 135000, 'unmatched': 0, 'more': 0,
        'items': [
          for (final (id, x) in _w7) {..._list.firstWhere((i) => i['id'] == id), 'x': x},
        ],
      })!;
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => Scaffold(body: ListView(padding: const EdgeInsets.all(12), children: [TwCoverLine(cover: cover, wid: 7)])));
      await t.tap(find.byKey(const ValueKey('tw-cover-toggle')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('tw-cover-export')));
      await t.pumpAndSettle();
      expect(listQs, [
        {'wid': '7'}
      ]);
      final all = _texts(t, find.byKey(const ValueKey('tw-list-sheet'))).join(' | ');
      expect(all, contains('ما غطّاه السحب'));
      expect(all, contains('سحب IQD 135,000 من ماستر'));
      expect(find.byKey(const ValueKey('tw-list-tabs')), findsNothing);
      final a = _texts(t, find.byKey(const ValueKey('tw-list-item-930001'))).join(' | ');
      expect(a, contains('IQD 30,000'));
      expect(a, contains('من IQD 60,000'));
      await _shot(t, 'tw_list_withdrawal', const SimVariant(390, dark: false));
      expect(t.takeException(), isNull);
    });

    testWidgets('التقرير الماليّ: الطريقة تفتح حوالات الفترة بأنواع التقرير وأرشيفه، ومجموعها رقمه؛ وبالفلاتر تلميح', (t) async {
      PermissionsService.debugSet(isEmployee: false, permissions: const {'settlements.view': true});
      final byVia = CashByViaData.fromJson({
        'cash': 50000, 'transfers_sum': 200000,
        'transfers': [
          {'key': 'master', 'via': 'master', 'label': 'ماستر', 'sum': 200000, 'count': 6},
        ],
      });
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => Scaffold(
              body: ListView(padding: const EdgeInsets.all(12), children: [
                CashByViaCard(byVia: byVia, total: 250000, from: DateTime(2026, 11, 23), to: DateTime(2026, 12, 6), drill: true, hideArchived: true),
              ])));
      expect(_texts(t, find.byKey(const ValueKey('finance-via-hint'))).join(), contains('اضغط الطريقة لترى من حوّل'));
      await t.tap(find.byKey(const ValueKey('finance-via-open-master')));
      await t.pumpAndSettle();
      expect(listQs, [
        {'key': 'master', 'from': '2026-11-23', 'to': '2026-12-06', 'ops': 'activate,pay,credit,income,sale', 'archived': 'exclude'}
      ]);
      final all = _texts(t, find.byKey(const ValueKey('tw-list-sheet'))).join(' | ');
      expect(all, contains('حوالات ماستر بالفترة'));
      expect(all, contains('من 2026/11/23 إلى 2026/12/06'));
      expect(find.byKey(const ValueKey('tw-list-mismatch')), findsNothing, reason: '200,000 = رقم التقرير');
      expect(find.byKey(const ValueKey('tw-list-item-950010')), findsNothing, reason: 'التقرير بلا سطور المدراء');
      await _shot(t, 'tw_list_period', const SimVariant(390, dark: false));
      Navigator.of(t.element(find.byKey(const ValueKey('tw-list-sheet')))).pop();
      await t.pumpAndSettle();
      // رقمٌ آخر للتقرير ⇒ الفرق يُقال
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => Scaffold(
              body: ListView(padding: const EdgeInsets.all(12), children: [
                CashByViaCard(
                    byVia: CashByViaData.fromJson({
                      'cash': 50000, 'transfers_sum': 210000,
                      'transfers': [
                        {'key': 'master', 'via': 'master', 'label': 'ماستر', 'sum': 210000, 'count': 6},
                      ],
                    }),
                    total: 260000,
                    from: DateTime(2026, 11, 23),
                    to: DateTime(2026, 12, 6),
                    drill: true),
              ])));
      await t.tap(find.byKey(const ValueKey('finance-via-open-master')));
      await t.pumpAndSettle();
      expect(_texts(t, find.byKey(const ValueKey('tw-list-mismatch'))).join(), contains('أبلغ الدعم'));
      expect(listQs.last.containsKey('archived'), isFalse, reason: '«مع الأرشيف» ⇒ بلا archived');
      Navigator.of(t.element(find.byKey(const ValueKey('tw-list-sheet')))).pop();
      await t.pumpAndSettle();
      // بفلاتر ⇒ لا زرّ والتلميح يقول «امسح الفلاتر»
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => Scaffold(
              body: ListView(padding: const EdgeInsets.all(12), children: [
                CashByViaCard(byVia: byVia, total: 250000, from: DateTime(2026, 11, 23), to: DateTime(2026, 12, 6), drill: false),
              ])));
      expect(find.byKey(const ValueKey('finance-via-open-master')), findsNothing);
      expect(_texts(t, find.byKey(const ValueKey('finance-via-hint'))).join(), contains('امسح الفلاتر'));
      expect(t.takeException(), isNull);
    });
  });
}
