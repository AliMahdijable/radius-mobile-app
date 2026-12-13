import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/settlements_api.dart';
import 'package:rad_mysvcs/api/transfer_pay_api.dart';
import 'package:rad_mysvcs/screens/reports/widgets/report_export.dart';
import 'package:rad_mysvcs/screens/settlements/settle_moves_export.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «لمن السحب» بملفّ حركات التسوية (١٣ ديسمبر — المالك على سطر «ماستر 105,000» بلا يوزر في «حركات التسوية #27»: «حركات الماستر
/// بالتقارير وبكل مكان يخص شي بي حركه تقرير مجاي يذكر منو الحركه ومنين من يا يوزر دقق بهل شي وحله»).
///
/// سطر «سحب من الحوالات» بالملفّ (PDF · Excel · واتساب) يحمل أصحاب الحوالات التي غطّاها (GET /api/v2/transfer-pots/covers — FIFO
/// كسطر الشاشة): الاسم العربيّ وما سُحب من حوالته بعمود «الاسم أو البند»، اليوزرات بعمود «اليوزر»، والعدد والمدى بالوصف. الموظّف
/// الذي لا يرى اليوزرات: «مخفي» ولا يوزر يتسرّب. تعذّر الجلب أو شركةٌ غير المفتوحة ⇒ رقاقةٌ برأس الملفّ تقول ذلك (لا سكوت).
void main() {
  setUpAll(visualSetUpAll);
  tearDown(() async {
    SettleMovesExport.debugCovers = null;
    ReportExportActions.debugSink = null;
    await visualTearDown();
  });

  const phone = VisualDevice('', Size(430, 900), 1);

  Future<void> boot(WidgetTester t) async {
    await visualSetUp(s1bSasOwner);
    await pumpVisual(t, phone, home: (_) => const SizedBox());
    await settle(t, seconds: 1);
  }

  final master = _m({'source': 'transfer', 'id': 27, 'kind': 'transfer_withdraw', 'direction': 'in', 'amount': 105000, 'description': 'سحب من ماستر للصندوق'});
  final act = _m({'source': 'activity', 'id': 1, 'kind': 'cash_activation', 'direction': 'in', 'amount': 35000, 'subscriber': 'maj.mw4', 'subscriber_name': 'مهيمن وسام'});
  final voidRow = _m({'source': 'transfer', 'id': 28, 'kind': 'transfer_withdraw_void', 'direction': 'out', 'amount': 5000, 'description': 'إلغاء سحب من ماستر للصندوق'});

  TwCover three({int more = 0}) => TwCover.fromJson({
        'count': 3 + more, 'from_ms': _b(12, 21), 'to_ms': _b(13, 18), 'total': 105000, 'unmatched': 0, 'more': more,
        'items': [
          {'id': 1, 'at_ms': _b(12, 21), 'who': 'maj.gge', 'name': 'ايهاب حميد الكرطاني', 'op': 'activate', 'amount': 35000, 'x': 35000},
          {'id': 2, 'at_ms': _b(13, 10), 'who': 'maj.gtj', 'name': 'كرار رائد برج خميسية', 'op': 'activate', 'amount': 35000, 'x': 35000},
          {'id': 3, 'at_ms': _b(13, 18), 'who': 'maj.ve', 'name': 'علي حمادي خميسية', 'op': 'pay', 'amount': 35000, 'x': 35000},
        ],
      })!;

  group('سطر السحب', () {
    testWidgets('ثلاث حوالات: أسماؤها وما سُحب منها بالاسم، يوزراتها باليوزر، والعدد والمدى بالوصف — والمبلغ كما هو', (t) async {
      await boot(t);
      final r = SettleMovesExport.row(master, cover: three());
      final plain = SettleMovesExport.row(master);
      expect(plain.take(2).toList(), ['ماستر', ''], reason: 'قبله: «ماستر» بلا يوزر (صورة المالك)');
      expect(r[0], 'ماستر: ايهاب حميد الكرطاني 35,000 · كرار رائد برج خميسية 35,000 · علي حمادي خميسية 35,000');
      expect(r[1], 'maj.gge، maj.gtj، maj.ve');
      expect(r[2], '105000');
      expect(r[4], startsWith('3 حوالات · من 12/12 إلى 13/12'));
      expect([r[3], r[5], r[6]], [plain[3], plain[5], plain[6]], reason: 'التاريخ والنوع والمنفّذ كما كانت');
    });

    testWidgets('حوالةٌ واحدة جزئيّة: «جزء من حوالة» بالوصف و«جزء» بالاسم؛ وما زاد عن القائمة «و… غيرها» و«+N»', (t) async {
      await boot(t);
      final one = TwCover.fromJson({
        'count': 1, 'from_ms': _b(13, 9), 'to_ms': _b(13, 9), 'total': 10000, 'unmatched': 0,
        'items': [
          {'id': 5, 'at_ms': _b(13, 9), 'who': 'maj.ok', 'name': 'عدي كامل', 'op': 'activate', 'amount': 35000, 'x': 10000},
        ],
      })!;
      final r = SettleMovesExport.row(master, cover: one);
      expect(r[0], 'ماستر: عدي كامل جزء 10,000');
      expect(r[1], 'maj.ok');
      expect(r[4], startsWith('جزء من حوالة · 13/12'));
      final more = SettleMovesExport.row(master, cover: three(more: 3));
      expect(more[0], endsWith(' · و3 حوالات غيرها'));
      expect(more[1], 'maj.gge، maj.gtj، maj.ve، +3');
    });

    testWidgets('«ما يراه الموظّف» (اليوزر مخفيّ): «مخفي» باليوزر والأسماء العربيّة وحدها — لا يوزر يتسرّب في أيّ عمود', (t) async {
      await boot(t);
      PermissionsService.debugSet(isEmployee: true, permissions: const {'settlements.view': true}, hidden: const {'usernames'});
      final noName = TwCover.fromJson({
        'count': 2, 'from_ms': _b(12, 21), 'to_ms': _b(13, 10), 'total': 70000, 'unmatched': 0,
        'items': [
          {'id': 1, 'at_ms': _b(12, 21), 'who': 'maj.gge', 'name': 'ايهاب حميد الكرطاني', 'op': 'activate', 'amount': 35000, 'x': 35000},
          {'id': 2, 'at_ms': _b(13, 10), 'who': 'maj.gtj', 'name': null, 'op': 'pay', 'amount': 35000, 'x': 35000},
        ],
      })!;
      final r = SettleMovesExport.row(master, cover: noName);
      expect(r[0], 'ماستر: ايهاب حميد الكرطاني 35,000 · بلا اسم 35,000');
      expect(r[1], 'مخفي');
      expect(r.any((v) => v.contains('maj.')), isFalse);
    });

    testWidgets('سحبٌ بلا حوالةٍ تقابله: العنوان كما هو، بلا يوزر، و«لا حوالة مسجّلة تقابله» بالوصف؛ وغير السحب لا يتغيّر', (t) async {
      await boot(t);
      final none = TwCover.fromJson({'count': 0, 'total': 0, 'unmatched': 20000, 'items': []})!;
      final r = SettleMovesExport.row(master, cover: none);
      expect(r.take(2).toList(), ['ماستر', '']);
      expect(r[4], startsWith('لا حوالة مسجّلة تقابله'));
      expect(SettleMovesExport.row(act, cover: three()), SettleMovesExport.row(act), reason: 'تفعيلٌ لا يأخذ غطاء سحب');
      expect(SettleMovesExport.row(voidRow, cover: three()), SettleMovesExport.row(voidRow), reason: 'إلغاء السحب ليس سحباً');
    });
  });

  group('الجلب والرأس', () {
    test('لا سحب ⇒ لا طلب؛ شركةٌ غير المفتوحة ⇒ لا طلب ورقاقة؛ تعذّر ⇒ null ورقاقة؛ السحوبات وحدها تُطلب', () async {
      final asked = <List<int>>[];
      SettleMovesExport.debugCovers = (ids) async {
        asked.add(ids);
        return {27: three()};
      };
      expect(await SettleMovesExport.coversFor([act], openCompany: true), isEmpty);
      expect(await SettleMovesExport.coversFor([act, master], openCompany: false), isEmpty);
      expect(asked, isEmpty);
      final got = await SettleMovesExport.coversFor([act, master, voidRow], openCompany: true);
      expect(asked, [
        [27]
      ]);
      expect(got!.keys, [27]);
      expect(SettleMovesExport.coversNote([act], null, openCompany: true), isNull, reason: 'لا سحب ⇒ لا رقاقة');
      expect(SettleMovesExport.coversNote([master], got, openCompany: true), isNull);
      expect(SettleMovesExport.coversNote([master], null, openCompany: true), 'تعذّر جلب أصحاب سحوبات الحوالات — السحوبات بلا أسماء');
      expect(SettleMovesExport.coversNote([master], const {}, openCompany: false), 'أصحاب سحوبات الحوالات: من صفحة الشركة نفسها');
    });

    final c = jsonDecode(File('test/settlements/server_contract_settle_search.json').readAsStringSync()) as Map<String, dynamic>;

    Future<List<ReportExportRequest>> export(WidgetTester t, {required Future<Map<int, TwCover>?> Function(List<int>) covers, String? companyKey}) async {
      await boot(t);
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      SettleMovesExport.debugCovers = covers;
      late BuildContext ctx;
      await pumpVisual(t, phone, home: (_) => Builder(builder: (b) {
        ctx = b;
        return const SizedBox();
      }));
      await settle(t, seconds: 1);
      await SettleMovesExport.run(
        ctx,
        how: 'pdf',
        current: CurrentAccount.fromJson(_current(c))!,
        companyKey: companyKey,
        page: (offset, limit) async => (items: [master, act], hasMore: false, message: null),
      );
      return got;
    }

    testWidgets('الملفّ: سطر «ماستر» بأصحابه (الأقدم أوّلاً كما كان)', (t) async {
      final got = await export(t, covers: (ids) async => {27: three()});
      final rows = got.single.rows;
      expect(rows.map((r) => r[0].split(':').first).toList(), ['مهيمن وسام', 'ماستر']);
      expect(rows.last[1], 'maj.gge، maj.gtj، maj.ve');
      expect(got.single.details.any((d) => d.contains('سحوبات الحوالات')), isFalse);
    });

    testWidgets('الملفّ: تعذّر الجلب ⇒ «ماستر» كما كان ورقاقةٌ تقول ذلك (لا سكوت)', (t) async {
      final got = await export(t, covers: (ids) async => null);
      expect(got.single.rows.last.take(2).toList(), ['ماستر', '']);
      expect(got.single.details, contains('تعذّر جلب أصحاب سحوبات الحوالات — السحوبات بلا أسماء'));
    });
  });
}

/// يومٌ وساعةٌ ببغداد (UTC+3) من كانون الأول ٢٠٢٦ ⇒ ملّي ثانية.
int _b(int day, int hour, [int minute = 0]) => DateTime.utc(2026, 12, day, hour - 3, minute).millisecondsSinceEpoch;

BoxMovement _m(Map<String, Object?> j) => BoxMovement.fromJson({'created_at': '2026-12-13T07:00:00.000Z', ...j})!;

Map<String, dynamic> _record(Map<String, dynamic> c, int id) {
  final r = ((c['list'] as Map)['data']['items'] as List).cast<Map<String, dynamic>>().firstWhere((x) => x['id'] == id);
  const zero = {'sum': 0, 'count': 0};
  return {
    ...r,
    'totals': {
      'opening_balance': 0, 'cash_activations': zero, 'debt_payments': zero, 'sales_cash': zero, 'cash_in': 0, 'expenses': zero,
      'goods_purchases': zero, 'employee_moves': zero, 'transfer_withdrawals': zero, 'manager_moves': zero, 'new_debts': zero,
      'expected_amount': 0,
    },
  };
}

Map<String, dynamic> _current(Map<String, dynamic> c) {
  final head = ((c['list'] as Map)['data']['items'] as List).first as Map<String, dynamic>;
  const zero = {'sum': 0, 'count': 0};
  return {
    'started': true,
    'head': _record(c, head['id'] as int),
    'period': {'start_at': head['cut_at'], 'until_at': '2026-12-13T18:00:00.000Z'},
    'cut': {'head_id': head['id'], 'activity_id': 999, 'expense_id': 99, 'sale_id': 0, 'sale_cash_id': 0},
    'totals': {
      'opening_balance': 0, 'cash_activations': {'sum': 35000, 'count': 1}, 'debt_payments': zero, 'sales_cash': zero, 'cash_in': 140000,
      'expenses': zero, 'goods_purchases': zero, 'employee_moves': zero, 'transfer_withdrawals': {'sum': 105000, 'count': 1}, 'manager_moves': zero,
      'new_debts': zero, 'expected_amount': 140000,
    },
    'collectors': [],
    'can_settle': true,
    'can_void': true,
  };
}
