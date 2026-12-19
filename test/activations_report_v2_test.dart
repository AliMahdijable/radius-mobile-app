import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/employee_filter.dart';
import 'package:rad_mysvcs/api/reports_api.dart';
import 'package:rad_mysvcs/api/transfer_pay_api.dart';
import 'package:rad_mysvcs/screens/reports/v2/activations_report_v2_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/activations_view.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_kit.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_period.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_sheets.dart';
import 'package:rad_mysvcs/screens/reports/widgets/report_export.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/transfer_pay.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'visual_perm/visual_perm_harness.dart';

// «التفعيلات» على الشكل الموحّد (٢٢ نوفمبر — «ادمج التفعيلات واليوميّة»):
//  ١) السطر: money_amount من الخادم (قاعدة التقرير الماليّ)، وغير المدفوع من «نقدي جزئي» (partialUnpaidExpr حرفاً)، والمزامَن.
//  ٢) الأرقام: «نقداً» = activate_cash_sum، «بالدين» = activate_non_cash_sum (+ الجزئيّ)، والعدّ يشمل المزامَن؛ المال المجهول لا يُعرض.
//  ٣) الجلب: نوعاً نوعاً صفحةً صفحة — الإشعارات لا تملأ السقف فتنقص التفعيلات.
//  ٤) الشاشة: الفترة والمقارنة، «اليوميّة» وحدها ⇒ اليوم وحده، كل الشركات، والتصدير بالفلاتر حرفاً.

final _now = DateTime(2026, 11, 22, 18);

Map<String, Object?> _row(int id, String type, String desc, String at,
        {num? money, bool sas = false, Map<String, Object?>? data, String first = 'مشترك', String? emp}) =>
    {
      'id': id,
      'action_type': type,
      'action_description': desc,
      'admin_username': 'admin@sup',
      if (emp != null) 'acting_employee_full_name': emp,
      'user_username': 'u$id',
      'user_firstname': first,
      'user_lastname': '$id',
      'created_at': at,
      'from_sas': sas ? 1 : 0,
      if (money != null) 'money_amount': '$money.00',
      'action_data': jsonEncode(data ?? const {}),
    };

/// يومٌ نموذجيّ: 3 نقديّ (35,000) + جزئيّ (دفع 20,000 من 35,000) + غير نقديّ (45,000) + مزامَن + تمديدان + 5 إشعارات.
List<Map<String, Object?>> _day(DateTime d, {int cash = 3, bool money = true}) {
  String at(int h) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} ${h.toString().padLeft(2, '0')}:10:00';
  final base = (d.month * 100 + d.day) * 100;
  num? m(num v) => money ? v : null;
  return [
    for (var i = 0; i < cash; i++)
      _row(base + i, 'SUBSCRIBER_ACTIVATE', 'تفعيل نقدي — FTTH 50 ميغا', at(15 - i),
          money: m(35000), data: {'package_name': 'FTTH 50', 'payment_type': 'نقدي', 'user_price': 35000}),
    _row(base + 10, 'SUBSCRIBER_ACTIVATE', 'تفعيل نقدي جزئي — Gaming 100', at(11),
        money: m(20000), data: {'package_name': 'Gaming 100', 'payment_type': 'نقدي جزئي', 'user_price': 35000, 'partial_cash_amount': 20000}),
    _row(base + 11, 'SUBSCRIBER_ACTIVATE', 'تفعيل غير نقدي — Gaming 100', at(10),
        money: m(45000), data: {'package_name': 'Gaming 100', 'payment_type': 'غير نقدي', 'user_price': 45000}, emp: 'زينب'),
    _row(base + 12, 'SUBSCRIBER_ACTIVATE', 'تفعيل (من الساس)', at(9), money: 0, sas: true, data: {'package_name': 'FTTH 50'}),
    _row(base + 13, 'SUBSCRIBER_EXTEND', 'تمديد', at(8), money: 0),
    _row(base + 14, 'SUBSCRIBER_EXTEND', 'تمديد', at(7), money: 0),
    for (var i = 0; i < 5; i++) _row(base + 20 + i, 'EXPIRY_NOTIFICATION', 'إشعار انتهاء', at(6)),
  ];
}

const _kSup = 'c000000000a01';
const _kEarth = 'c000000000a02';

class _Server implements HttpClientAdapter {
  _Server(this.inner);
  final VisualServer inner;

  /// كلّ السطور (الأحدث أوّلاً) لكلّ شركة (null = المفتوحة).
  final rows = <String?, List<Map<String, Object?>>>{};
  final asked = <(String?, Map<String, dynamic>)>[];
  bool echoEmployees = true;
  final failing = <String>{};

  /// «لم تُسحب / سُحبت» (٢٦ نوفمبر): ردّ /api/v2/transfer-pots/rows — null = الحاضنة (لا يُجاب)؛ والمعرّفات المطلوبة بترتيبها.
  Map<String, Object?>? twRows;
  final twAsked = <String>[];

  /// «الحوالات» مفتوحةٌ للصفحة (/api/v2/transfer-pay) — false ⇒ مطفأة.
  bool tpOn = true;

  /// «(سُدِّد)» (١٢ ديسمبر): ردّ /api/v2/activations/debt-state — null = الحاضنة (لا يُجاب)؛ dsFail ⇒ ردٌّ بلا نجاح. والمعرّفات المطلوبة.
  Map<String, Object?>? dsRows;
  bool dsFail = false;
  final dsAsked = <String>[];

  /// مفتاح شركة كلّ طلب «(سُدِّد)» (null = المفتوحة) — «كل الشركات» (١٩ ديسمبر): كلّ شركةٍ بمفتاحها.
  final dsKeys = <String?>[];

  /// «كل الشركات» (١٩ ديسمبر): مفاتيح طلبات «لم تُسحب» و«عمولة الموظف»، وعمولات كلّ شركة (null = بلا ردّ).
  final twKeys = <String?>[];
  final commKeys = <String?>[];
  final comm = <String?, Map<String, Object?>>{};

  /// «ملاحظة العمليّة» (١٩ ديسمبر): ردّ /api/v2/op-notes لسطور شركة الطلب وحدها (null = الحاضنة لا تُجيب)، والمعرّفات المطلوبة
  /// ومفاتيحها، وكلّ حفظٍ (PUT …/:id) بمفتاحه وجسمه — الحفظ يحدّث الخريطة كالخادم.
  Map<String, Map<String, Object?>>? noteRows;
  final noteAsked = <String>[];
  final noteKeys = <String?>[];
  final notePuts = <(String, String?, Map<String, dynamic>)>[];

  ResponseBody _json(Object body, String? key) => ResponseBody.fromString(jsonEncode(body), 200, headers: {
        Headers.contentTypeHeader: ['application/json'],
        if (key != null) 'x-company-key': [key],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final key = o.headers['x-company-key']?.toString();
    if (twRows != null && o.uri.path == '/api/v2/transfer-pay') {
      return _json({'success': true, 'data': {'available': tpOn, 'methods': ['cash', 'zaincash', 'master', 'other'], 'names': []}}, null);
    }
    if (twRows != null && o.uri.path == '/api/v2/transfer-pots/rows') {
      twAsked.add('${o.queryParameters['ids']}');
      twKeys.add(key);
      // الخادم بهويّة السائل: سطور شركة الطلب وحدها
      final own = {for (final r in rows[key] ?? const <Map<String, Object?>>[]) '${r['id']}'};
      return _json({'success': true, 'data': {'rows': {for (final e in twRows!.entries) if (own.contains(e.key)) e.key: e.value}, 'unmatched': 0}}, key);
    }
    if (o.uri.path == '/api/v2/employee-ledger/commissions' && comm.isNotEmpty) {
      commKeys.add(key);
      final c = comm[key];
      if (c != null) return _json({'success': true, 'data': c}, key);
    }
    if (noteRows != null && o.uri.path == '/api/v2/op-notes') {
      noteAsked.add('${o.queryParameters['ids']}');
      noteKeys.add(key);
      final own = {for (final r in rows[key] ?? const <Map<String, Object?>>[]) '${r['id']}'};
      return _json({'success': true, 'data': {'rows': {for (final e in noteRows!.entries) if (own.contains(e.key)) e.key: e.value}}}, key);
    }
    final notePut = RegExp(r'^/api/v2/op-notes/(\d+)$').firstMatch(o.uri.path);
    if (noteRows != null && notePut != null && o.method.toUpperCase() == 'PUT') {
      final b = Map<String, dynamic>.from(o.data as Map);
      notePuts.add((notePut.group(1)!, key, b));
      final text = '${b['note'] ?? ''}'.trim();
      final saved = <String, Object?>{
        'note': text.isEmpty ? null : text,
        'visible': false,
        'sub': null,
        'by': 'admin@sup',
        'at': '2026-11-22T15:05:00.000Z',
        'edited': true,
        'can_edit': true,
      };
      noteRows![notePut.group(1)!] = saved;
      return _json({'success': true, 'data': saved}, key);
    }
    if (o.uri.path == '/api/v2/activations/debt-state') {
      dsAsked.add('${o.queryParameters['ids']}');
      dsKeys.add(key);
      if (dsFail) return _json({'success': false, 'message': 'تعذّر'}, key);
      // الخادم بنطاق السائل: حال سطور شركة الطلب وحدها (سطرٌ من شركةٍ أخرى لا يُعاد) — كـactivationDebtState.allowedOf
      final own = {for (final r in rows[key] ?? const <Map<String, Object?>>[]) '${r['id']}'};
      if (dsRows != null) {
        return _json({'success': true, 'data': {'rows': {for (final e in dsRows!.entries) if (own.contains(e.key)) e.key: e.value}}}, key);
      }
    }
    if (o.method.toUpperCase() == 'GET' && o.uri.path == '/api/activities') {
      final q = Map<String, dynamic>.from(o.queryParameters);
      asked.add((key, q));
      if (key != null && failing.contains(key)) return _json({'success': false, 'message': 'انتهت جلستها'}, key);
      final lo = '${q['date_from']}', hi = '${q['date_to']}';
      final type = q['activity_type']?.toString();
      final all = [
        for (final r in rows[key] ?? const <Map<String, Object?>>[])
          if ('${r['created_at']}'.compareTo(lo) >= 0 &&
              '${r['created_at']}'.compareTo(hi) <= 0 &&
              (type == null || r['action_type'] == type))
            r,
      ];
      final limit = int.tryParse('${q['limit']}') ?? 100;
      final page = int.tryParse('${q['page'] ?? 1}') ?? 1;
      final slice = all.skip((page - 1) * limit).take(limit).toList();
      final emps = q['employee_ids']?.toString();
      return _json({
        'success': true,
        'data': slice,
        'pagination': {'total': all.length, 'page': page, 'limit': limit},
        // خادمٌ بعد dff8f91 يعلّم ردّه بالموظّفين الذين طبّقهم — echoEmployees=false خادمٌ قديم يتجاهلها
        if (echoEmployees && emps != null) 'employee_filter': [for (final s in emps.split(',')) int.parse(s)],
      }, key);
    }
    if (key != null) return _json({'success': true, 'data': const []}, key);
    return inner.fetch(o, body, cancel);
  }

  @override
  void close({bool force = false}) {}
}

List<Map<String, Object?>> _month({int toDay = 22, bool money = true}) => [
      for (var d = toDay; d >= 1; d--) ..._day(DateTime(2026, 11, d), money: money),
      for (var d = 31; d >= 1; d--) ..._day(DateTime(2026, 10, d), cash: 2, money: money),
    ];

Map<String, Object?> _companies() => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kSup, 'code': 'supernet', 'username': 'admin@sup', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': '11', 'ns': 'nA', 'currency': 'IQD', 'color_index': 0},
        {'key': _kEarth, 'code': 'earthlink', 'username': 'admin@el', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:22', 'ns': 'nB', 'currency': 'IQD', 'color_index': 1},
      ],
    };

/// يفتح قسماً مطويّاً بلمسة عنوانه (المالك ٢٢ نوفمبر: الأقسام الفرعيّة مقفولةٌ حتى يُنقر عليها).
Future<void> unfold(WidgetTester t, Type card) async {
  final title = find.descendant(of: find.byType(card), matching: find.byType(RpTitle)).first;
  await t.ensureVisible(title);
  await t.tap(title);
  await t.pump();
}

void main() {
  // ═══════════════════════════════ ١) السطر ═══════════════════════════════

  group('ActivityRow', () {
    test('money_amount والمزامَن والباقة — action_data نصّاً أو خريطة؛ غياب المبلغ مجهولٌ لا صفر', () {
      final a = ActivityRow.fromJson(Map<String, dynamic>.from(_day(DateTime(2026, 11, 3))[3]))!;
      expect(a.moneyAmount, 20000);
      expect(a.packageName, 'Gaming 100');
      expect(a.partialUnpaid, 15000);
      expect(a.fromSas, isFalse);
      final sas = ActivityRow.fromJson(Map<String, dynamic>.from(_day(DateTime(2026, 11, 3))[5]))!;
      expect(sas.fromSas, isTrue);
      final asMap = ActivityRow.fromJson({
        'id': 1,
        'action_type': 'SUBSCRIBER_ACTIVATE',
        'created_at': '2026-11-03 10:00:00',
        'action_data': {'package_name': 'X'},
      })!;
      expect(asMap.packageName, 'X');
      expect(asMap.moneyAmount, isNull, reason: 'خادمٌ لا يرسله ⇒ مجهول');
    });

    test('غير المدفوع من «نقدي جزئي» = partialUnpaidExpr حرفاً', () {
      num f(Map<String, dynamic> d, [String desc = '']) => ActivityRow.partialUnpaidOf(d, desc);
      expect(f({'payment_type': 'نقدي جزئي', 'user_price': 35000, 'partial_cash_amount': 20000}), 15000);
      expect(f({'user_price': '35000', 'partial_cash_amount': '20000'}, 'تفعيل نقدي جزئي'), 15000, reason: 'بالوصف، والأرقام نصّاً');
      expect(f({'payment_type': 'نقدي جزئي', 'price': 30000, 'partial_cash_amount': 10000}), 20000, reason: 'price حين لا user_price');
      expect(f({'payment_type': 'نقدي جزئي', 'user_price': 35000, 'partial_cash_amount': 50000}), 0, reason: 'لا دين سالب');
      expect(f({'payment_type': 'نقدي جزئي', 'user_price': 35000}), 0, reason: 'غياب partial_cash_amount صفرٌ لا السعر');
      expect(f({'payment_type': 'نقدي', 'user_price': 35000, 'partial_cash_amount': 0}), 0, reason: 'الكلاسيك يكتبه 0 لكلّ تفعيل');
    });
  });

  // ═══════════════════════════════ ٢) الأرقام ═══════════════════════════════

  group('ActivationsView', () {
    List<ActivityRow> rows(List<Map<String, Object?>> raw) =>
        [for (final m in raw) ActivityRow.fromJson(Map<String, dynamic>.from(m))!].where(ActivationsView.relevant).toList();

    test('قاعدة التقرير الماليّ: نقداً = النقديّ (والجزئيّ بما دُفع)، بالدين = غير النقديّ + غير المدفوع، والعدّ يشمل المزامَن', () {
      final r = rows(_day(DateTime(2026, 11, 3)));
      expect(r.length, 8, reason: 'الإشعارات خارج التقرير');
      final t = ActivationsView.totals(r);
      expect(t.activations, 6);
      expect(t.extends_, 2);
      expect(t.cashCount, 4);
      expect(t.debtCount, 1);
      expect(t.sasCount, 1);
      expect(t.cash, 3 * 35000 + 20000);
      expect(t.debt, 45000 + 15000);
      expect(t.known, isTrue);
      final k = {for (final x in ActivationsView.kpis(r, null)) x.id: x};
      expect(k.keys, [ActKpiIds.activations, ActKpiIds.extends_, ActKpiIds.cash, ActKpiIds.debt]);
      expect(k[ActKpiIds.debt]!.upIsGood, isFalse);
    });

    test('«نقداً» مقسوماً بطريقة الاستلام (٢٦ نوفمبر): كاش ثمّ كلّ حوالةٍ بمبلغها من pay_kind — وبلا حوالة كما كان', () {
      final raw = _day(DateTime(2026, 11, 3));
      final r0 = rows(raw);
      expect(ActivationsView.cashSplit(r0), isNull, reason: 'لا حوالة ⇒ لا سطر');
      expect({for (final x in ActivationsView.kpis(r0, null)) x.id: x}[ActKpiIds.cash]!.hint, isNull);
      // نقديّان بزين كاش وماستر، والجزئيّ (20,000 مدفوعة) بـ«أخرى»؛ غير النقديّ بطريقة «بالدين» لا يدخل
      final withVia = [
        for (final (i, m) in raw.indexed)
          {
            ...m,
            if (i == 0) 'pay_kind': 'zaincash',
            if (i == 1) 'pay_kind': 'master',
            if (i == 3) 'pay_kind': 'other',
            if (i == 4) 'pay_kind': 'debt',
          },
      ];
      final r = rows(withVia);
      expect(ActivationsView.cashSplit(r), 'كاش 35,000 • زين كاش 35,000 • ماستر 35,000 • أخرى 20,000');
      final cash = {for (final x in ActivationsView.kpis(r, null)) x.id: x}[ActKpiIds.cash]!;
      expect([cash.value, cash.hint], [125000, 'كاش 35,000 • زين كاش 35,000 • ماستر 35,000 • أخرى 20,000'], reason: 'المجموع نفسه');
      // كاشٌ صفر (فلتر «ماستر» مثلاً) ⇒ لا «كاش 0»: الطرق التي فيها مالٌ وحدها
      expect(ActivationsView.cashSplit(r.where((x) => x.payKind == 'master').toList()), 'ماستر 35,000');
      // مالٌ مجهول ⇒ لا قسمة
      expect(ActivationsView.cashSplit(rows([for (final m in withVia) {...m, 'money_amount': null}])), isNull);
    });

    test('«لم تُسحب / سُحبت» على السطر (٢٦ نوفمبر): بعد الطريقة — لم تُسحب، بعضها، سُحبت بيومها؛ وغير الحوالة بلا حال', () {
      final r = rows([
        for (final (i, m) in _day(DateTime(2026, 11, 3)).indexed) {...m, if (i == 0) 'pay_kind': 'master', if (i == 1) 'pay_kind': 'cash'},
      ]);
      final master = r.firstWhere((x) => x.payKind == 'master');
      final cash = r.firstWhere((x) => x.payKind == 'cash');
      expect(ActivationsView.isTransfer(master), isTrue);
      expect(ActivationsView.isTransfer(cash), isFalse);
      const pending = TwRowStatus(pending: 35000, withdrawn: 0);
      const part = TwRowStatus(pending: 15000, withdrawn: 20000, atMs: 1795600000000);
      final done = TwRowStatus(pending: 0, withdrawn: 35000, atMs: DateTime.utc(2026, 11, 24, 9).millisecondsSinceEpoch);
      expect(ActivationsView.kindWithVia(master, ActKind.cash, tw: pending), 'تفعيل نقدي · ماستر — لم تُسحب');
      expect(ActivationsView.kindWithVia(master, ActKind.cash, tw: part), 'تفعيل نقدي · ماستر — لم يُسحب منها 15,000');
      expect(ActivationsView.kindWithVia(master, ActKind.cash, tw: done), 'تفعيل نقدي · ماستر — سُحبت للصندوق 2026/11/24');
      expect(ActivationsView.kindWithVia(master, ActKind.cash), 'تفعيل نقدي · ماستر', reason: 'بلا حال (تعذّر/لا صلاحيّة) كما كان');
      expect(ActivationsView.kindWithVia(cash, ActKind.cash, tw: pending), 'تفعيل نقدي', reason: 'الكاش لا حال له');
      expect(ActivationsView.row(master, tw: pending).detail, startsWith('تفعيل نقدي · ماستر — لم تُسحب'));
      // ردّ الخادم
      final st = TwRowStatus.fromJson({'pending': '15000', 'withdrawn': 20000, 'at_ms': 1795600000000})!;
      expect([st.pending, st.withdrawn, st.atMs, st.isPending], [15000, 20000, 1795600000000, isTrue]);
      expect(TwRowStatus.fromJson({'pending': 0, 'withdrawn': 1, 'at_ms': null})!.atMs, isNull);
      expect(TwRowStatus.fromJson('x'), isNull);
    });

    test('مبلغٌ مجهول (خادمٌ قديم) ⇒ لا بطاقة مال ولا صفرٌ كاذب — الأعداد وحدها', () {
      final r = rows(_day(DateTime(2026, 11, 3), money: false));
      expect(ActivationsView.totals(r).known, isFalse);
      expect([for (final k in ActivationsView.kpis(r, null)) k.id], [ActKpiIds.activations, ActKpiIds.extends_]);
    });

    test('النوع والبطاقة والبحث والفرق', () {
      final r = rows(_day(DateTime(2026, 11, 3)));
      expect(ActivationsView.filter(r, const ['debt']).length, 1);
      expect(ActivationsView.filter(r, const ['cash', 'sas']).length, 5);
      expect(r.where(ActivationsView.drill(ActKpiIds.debt)).length, 2, reason: 'غير النقديّ والجزئيّ');
      expect(r.where(ActivationsView.drill(ActKpiIds.extends_)).length, 2);
      expect(ActivationsView.search(r, 'gaming').length, 2, reason: 'بالباقة');
      final prev = rows(_day(DateTime(2026, 10, 3), cash: 2));
      final k = {for (final x in ActivationsView.kpis(r, prev)) x.id: x};
      expect(k[ActKpiIds.activations]!.delta, closeTo((6 - 5) / 5, 1e-9));
      expect(k[ActKpiIds.cash]!.delta, closeTo((125000 - 90000) / 90000, 1e-9));
    });

    test('العدد يوماً بيوم عبر الشهرين بترتيبه، و«قسّم حسب» بالعدد', () {
      final r = rows(_month());
      final range = RpRange.of(RpPreset.last30, now: _now);
      final inRange = r.where((x) => x.createdAt.compareTo('2026-10-24') >= 0).toList();
      final t = ActivationsView.trend(inRange, range);
      expect([for (final p in t) p.day], [for (var d = 24; d <= 31; d++) d, for (var d = 1; d <= 22; d++) d]);
      expect(t.first.a, 5);
      expect(t.last.a, 6);
      expect(t.last.b, 2);
      final byPackage = ActivationsView.shares(r, (x) => x.packageName ?? 'بلا باقة');
      expect(byPackage.first.name, 'FTTH 50', reason: 'الأكثر عدداً أوّلاً');
      expect(byPackage.fold<double>(0, (a, s) => a + s.share), closeTo(1, 1e-9));
    });
  });

  // ═══════════════════════════════ ٣) الجلب ═══════════════════════════════

  group('ReportsApi.activitiesAll', () {
    setUpAll(visualSetUpAll);
    testWidgets('نوعاً نوعاً صفحةً صفحة حتى آخرها — بلا تكرار، والإشعارات لا تزاحم', (t) async {
      final server = _Server(await visualSetUp(s1bSasOwner));
      ApiClient.dio.httpClientAdapter = server;
      try {
        server.rows[null] = [
          for (var i = 4499; i >= 0; i--)
            _row(i, 'SUBSCRIBER_ACTIVATE', 'تفعيل نقدي', '2026-11-${(1 + i % 20).toString().padLeft(2, '0')} 10:00:00', money: 1),
          for (var i = 0; i < 6000; i++) _row(100000 + i, 'EXPIRY_NOTIFICATION', 'إشعار', '2026-11-05 10:00:00'),
        ];
        final r = await t.runAsync(() => ReportsApi.activitiesAll(
            from: DateTime(2026, 11, 1), to: DateTime(2026, 11, 22), activityType: 'SUBSCRIBER_ACTIVATE'));
        expect(r!.ok, isTrue);
        expect(r.complete, isTrue);
        expect(r.rows.length, 4500);
        expect(r.rows.map((x) => x.id).toSet().length, 4500);
        expect(server.asked.length, 3, reason: '2000 + 2000 + 500');
        expect(server.asked.every((a) => a.$2['activity_type'] == 'SUBSCRIBER_ACTIVATE'), isTrue);
        server.asked.clear();
        final capped = await t.runAsync(() => ReportsApi.activitiesAll(
            from: DateTime(2026, 11, 1), to: DateTime(2026, 11, 22), activityType: 'SUBSCRIBER_ACTIVATE', maxPages: 2));
        expect(capped!.complete, isFalse, reason: 'بلغ حدّ الصفحات ⇒ يُقال');
        expect(capped.rows.length, 4000);
      } finally {
        await visualTearDown();
      }
    });
  });

  // ═══════════════════════════════ ٤) الشاشة ═══════════════════════════════

  group('الشاشة', () {
    setUpAll(visualSetUpAll);
    late _Server server;

    Future<void> up({Map<String, Object>? prefs}) async {
      server = _Server(await visualSetUp(s1bSasOwner));
      ApiClient.dio.httpClientAdapter = server;
      if (prefs != null) SharedPreferences.setMockInitialValues(prefs);
      ActivationsReportV2Screen.clock = () => _now;
    }

    Future<void> down(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      MergedMode.reset();
      ReportExportActions.debugSink = null;
      ActivationsReportV2Screen.clock = DateTime.now;
      await visualTearDown();
    }

    Future<void> settleAsync(WidgetTester t, [int n = 12]) async {
      for (var i = 0; i < n; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> open(WidgetTester t) async {
      await pumpVisual(t, const VisualDevice('', Size(430, 2600), 2), home: (_) => const ActivationsReportV2Screen());
      await settleAsync(t);
    }

    Future<void> merged(WidgetTester t) async {
      AccountApi.tokenSource = ({bool force = false}) async => 'acct';
      MergedMode.reset();
      MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
      expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    }

    Map<String, RpKpi> kpis(WidgetTester t) => {for (final k in t.widget<RpKpiGrid>(find.byType(RpKpiGrid)).kpis) k.id: k};

    // المالك (٢٣ نوفمبر): «ماكدر اختار اكثر من موظف بالفلاتر بجميع التقارير»
    for (final echo in [true, false]) {
      testWidgets('موظّفان: employee_ids لكلّ نوع — ${echo ? 'الخادم يطبّقها ⇒ الأرقام' : 'خادمٌ قديم ⇒ «لا يدعم بعد» بلا أرقام'}', (t) async {
        await up(prefs: {
          'report.v2.activations': jsonEncode({
            'p': 'thisMonth',
            'e': {
              'open': ['9', '7'],
            },
            'ot': 'supernet:12',
          }),
        });
        server.echoEmployees = echo;
        try {
          await open(t);
          expect(server.asked, isNotEmpty);
          expect(server.asked.every((a) => a.$2['employee_ids'] == '7,9' && !a.$2.containsKey('employee_id')), isTrue);
          if (echo) {
            expect(find.byType(RpKpiGrid), findsOneWidget);
            expect(find.textContaining('الموظّفون: '), findsOneWidget);
          } else {
            expect(find.textContaining(kEmployeesUnsupported), findsWidgets);
            expect(find.byType(RpKpiGrid), findsNothing, reason: 'لا أرقامٌ غير مفلترة كأنّها مفلترة');
          }
          expect(t.takeException(), isNull);
        } finally {
          await down(t);
        }
      });
    }

    Future<void> tapExport(WidgetTester t, String label) async {
      await t.scrollUntilVisible(find.text(label), 600, scrollable: find.byType(Scrollable).first);
      await t.tap(find.text(label));
      await settleAsync(t, 6);
    }

    testWidgets('منفردة: هذا الشهر كاملاً بأنواعه الثلاثة، والأرقام بقاعدة الماليّ، والمقارنة بالأيّام نفسها من الماضي', (t) async {
      await up();
      server.rows[null] = _month();
      try {
        await open(t);
        final types = {for (final a in server.asked) a.$2['activity_type']};
        expect(types, {'SUBSCRIBER_ACTIVATE', 'SUBSCRIBER_EXTEND', 'SUBSCRIBER_ADD'});
        expect(server.asked.first.$2['date_from'], '2026-11-01 00:00:00');
        expect(server.asked.any((a) => a.$2['date_from'] == '2026-10-01 00:00:00' && a.$2['date_to'] == '2026-10-22 23:59:59'), isTrue,
            reason: 'المقارنة');
        final k = kpis(t);
        expect(k[ActKpiIds.activations]!.value, 22 * 6);
        expect(k[ActKpiIds.extends_]!.value, 44);
        expect(k[ActKpiIds.cash]!.value, 22 * 125000);
        expect(k[ActKpiIds.debt]!.value, 22 * 60000);
        expect(k[ActKpiIds.activations]!.delta, closeTo((132 - 110) / 110, 1e-9));
        expect(find.byType(RpTrendCard), findsNothing, reason: '«يوماً بيوم» أُلغي من كلّ التقارير (المالك ٢٢ نوفمبر)');
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('«التفعيلات اليوميّة» وحدها ⇒ اليوم وحده بلا مقارنة، ولو حُفظت فترةٌ أخرى', (t) async {
      await up(prefs: {'report.v2.activations': jsonEncode({'p': 'thisMonth', 'c': true})});
      PermissionsService.debugSet(isEmployee: true, permissions: const {'reports.daily_activations': true});
      server.rows[null] = _month();
      try {
        await open(t);
        expect(server.asked, isNotEmpty);
        expect(server.asked.every((a) => a.$2['date_from'] == '2026-11-22 00:00:00' && a.$2['date_to'] == '2026-11-22 23:59:59'), isTrue,
            reason: 'لا شهر ولا مقارنة');
        expect(kpis(t)[ActKpiIds.activations]!.value, 6);
        expect(kpis(t)[ActKpiIds.activations]!.delta, isNull);
        // الرأس بسطرٍ واحد (٢٢ نوفمبر): الفترة لا تُلمس لصلاحيّة اليوميّة وحدها، ولا «قارن»
        expect(t.widget<RpHeader>(find.byType(RpHeader)).onPeriod, isNull);
        expect(find.byKey(const ValueKey('rp-head-compare')), findsNothing);
        expect(find.textContaining('صلاحيّتك «التفعيلات اليوميّة»'), findsOneWidget);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('«لم تُسحب / سُحبت» (٢٦ نوفمبر): سطور الحوالة وحدها تُسأل، وحالها على السطر وفي الملفّ؛ والحوالات مطفأة ⇒ لا سؤال', (t) async {
      await up(prefs: {
        'report.v2.activations': jsonEncode({'p': 'thisMonth', 'c': false}),
      });
      final day = _day(DateTime(2026, 11, 22));
      server.rows[null] = [
        for (final (i, m) in day.indexed) {...m, if (i == 0) 'pay_kind': 'master', if (i == 1) 'pay_kind': 'zaincash', if (i == 2) 'pay_kind': 'cash'},
      ];
      final mId = day[0]['id'], zId = day[1]['id'];
      server.twRows = {
        '$mId': {'pending': 35000, 'withdrawn': 0, 'at_ms': null},
        '$zId': {'pending': 0, 'withdrawn': 35000, 'at_ms': DateTime.utc(2026, 11, 22, 12).millisecondsSinceEpoch},
      };
      TransferPay.available.value = true;
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await open(t);
        expect(server.twAsked, [([mId as int, zId as int]..sort()).join(',')], reason: 'الحوالتان وحدهما بطلبٍ واحد');
        await unfold(t, RpRowsCard);
        await t.pump(const Duration(milliseconds: 200));
        expect(find.textContaining('تفعيل نقدي · ماستر — لم تُسحب'), findsOneWidget);
        expect(find.textContaining('تفعيل نقدي · زين كاش — سُحبت للصندوق'), findsOneWidget);
        await tapExport(t, 'Excel');
        final cells = [for (final row in got.single.rows) ...row];
        expect(cells, contains('تفعيل نقدي · ماستر — لم تُسحب'));
        expect(cells.any((c) => c.startsWith('تفعيل نقدي · زين كاش — سُحبت للصندوق')), isTrue);
        expect(t.takeException(), isNull);
      } finally {
        TransferPay.available.value = false;
        await down(t);
      }
    });

    testWidgets('«لم تُسحب / سُحبت»: الحوالات مطفأة للصفحة ⇒ لا سؤال ولا كلمة', (t) async {
      await up(prefs: {
        'report.v2.activations': jsonEncode({'p': 'thisMonth', 'c': false}),
      });
      server.rows[null] = [
        for (final (i, m) in _day(DateTime(2026, 11, 22)).indexed) {...m, if (i == 0) 'pay_kind': 'master'},
      ];
      // الخادم يجيب السؤال لو جاء (فيُعدّ) — والحوالات مطفأة للصفحة
      server.twRows = {'${_day(DateTime(2026, 11, 22))[0]['id']}': {'pending': 35000, 'withdrawn': 0, 'at_ms': null}};
      server.tpOn = false;
      TransferPay.available.value = false;
      try {
        await open(t);
        expect(server.twAsked, isEmpty);
        await unfold(t, RpRowsCard);
        await t.pump(const Duration(milliseconds: 200));
        expect(find.textContaining('لم تُسحب'), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    // «(سُدِّد)» (١٢ ديسمبر — المالك: «… بين قوسين … ان سدد» ثمّ «نزلها بالاخير وخلي تاريخ الحركه مال تسديد» ثمّ «والتطبيق كملته»)
    testWidgets('«(سُدِّد)»: سطور الدين وحدها تُسأل بطلبٍ واحد، وحالها سطرٌ أخير تحت «الدين بعدها» بتاريخ التسديد، وفي الملفّ', (t) async {
      await up(prefs: {
        'report.v2.activations': jsonEncode({'p': 'thisMonth', 'c': false}),
      });
      final day = _day(DateTime(2026, 11, 22));
      final partial = day[3], credit = day[4]; // «نقدي جزئي» (15,000 دين) و«غير نقدي» (45,000)
      server.rows[null] = [for (final m in day) m['id'] == credit['id'] ? {...m, 'balance_after': '-45000.00'} : m];
      final at = DateTime.utc(2026, 11, 23, 7, 47).millisecondsSinceEpoch; // ١٠:٤٧ صباحاً ببغداد
      server.dsRows = {
        '${credit['id']}': {'state': 'paid', 'debt': 45000, 'paid': 45000, 'written_off': 0, 'remaining': 0, 'last_paid_at_ms': at},
        '${partial['id']}': {'state': 'partly', 'debt': 15000, 'paid': 5000, 'written_off': 0, 'remaining': 10000, 'last_paid_at_ms': at},
      };
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await open(t);
        expect(server.dsAsked, [([partial['id'] as int, credit['id'] as int]..sort()).join(',')], reason: 'الآجل والجزئيّ وحدهما بطلبٍ واحد');
        await unfold(t, RpRowsCard);
        await t.pump(const Duration(milliseconds: 200));
        const paid = '(سُدِّد 2026/11/23 · 10:47 صباحاً)';
        const part = '(سُدِّد 5,000 — الباقي 10,000 · 2026/11/23 · 10:47 صباحاً)';
        expect(find.text(paid), findsOneWidget);
        expect(find.text(part), findsOneWidget);
        // سطرٌ أخير تحت «الدين بعدها» — وسطر النوع كما كان بلا قوسين
        final bal = find.textContaining('الدين بعدها');
        expect(bal, findsWidgets);
        expect(t.getTopLeft(find.text(paid)).dy, greaterThan(t.getTopLeft(bal.first).dy));
        expect(find.textContaining('تفعيل بالدين (سُدِّد'), findsNothing);
        expect(find.byKey(const ValueKey('act-debt-mark')), findsNWidgets(2));
        await tapExport(t, 'Excel');
        final cells = [for (final row in got.single.rows) ...row];
        expect(cells, contains('تفعيل بالدين $paid'));
        expect(cells, contains('تفعيل نقدي $part'));
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('«(سُدِّد)»: التعذّر ⇒ لا سطر ولا كلمة على أيّ تفعيل (لا «سُدِّد» كاذبة)', (t) async {
      await up(prefs: {
        'report.v2.activations': jsonEncode({'p': 'thisMonth', 'c': false}),
      });
      server.rows[null] = _day(DateTime(2026, 11, 22));
      server.dsFail = true;
      try {
        await open(t);
        expect(server.dsAsked, hasLength(1));
        await unfold(t, RpRowsCard);
        await t.pump(const Duration(milliseconds: 200));
        expect(find.textContaining('سُدِّد'), findsNothing);
        expect(find.byKey(const ValueKey('act-debt-mark')), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('«(سُدِّد)» ٣٢٠ داكن بخطّ ١٫٣: أطول سطرٍ يلتفّ بلا فيض', (t) async {
      await up(prefs: {
        'report.v2.activations': jsonEncode({'p': 'thisMonth', 'c': false}),
      });
      final day = _day(DateTime(2026, 11, 22));
      server.rows[null] = day;
      final at = DateTime.utc(2026, 11, 23, 19, 47).millisecondsSinceEpoch;
      server.dsRows = {
        '${day[3]['id']}': {'state': 'partly', 'debt': 15000, 'paid': 4999, 'written_off': 0, 'remaining': 10001, 'last_paid_at_ms': at},
        '${day[4]['id']}': {'state': 'paid', 'debt': 45000, 'paid': 40000, 'written_off': 5000, 'remaining': 0, 'last_paid_at_ms': at},
      };
      try {
        await pumpVisual(t, const VisualDevice('', Size(320, 2600), 2, dark: true),
            home: (_) => const ActivationsReportV2Screen(),
            wrap: (child) => Builder(
                builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: const TextScaler.linear(1.3)), child: child)));
        await settleAsync(t);
        await unfold(t, RpRowsCard);
        await t.pump(const Duration(milliseconds: 200));
        expect(find.text('(سُدِّد بخصم 2026/11/23 · 10:47 مساءً)'), findsOneWidget);
        expect(find.text('(سُدِّد 4,999 — الباقي 10,001 · 2026/11/23 · 10:47 مساءً)'), findsOneWidget);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('التصدير بالفلاتر حرفاً: النوع والبحث، ورأسه يسمّيهما، والصفوف كاملة', (t) async {
      await up(prefs: {
        'report.v2.activations': jsonEncode({
          'p': 'thisMonth',
          'c': false,
          't': ['debt'],
        }),
      });
      server.rows[null] = _month();
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await open(t);
        await tapExport(t, 'Excel');
        final r = got.single;
        expect(r.rows.length, 22, reason: 'غير النقديّ وحده، كلّ أيّام الشهر');
        expect(r.rows.every((row) => row.contains('تفعيل بالدين')), isTrue);
        expect(r.details, contains('النوع: تفعيل بالدين'));
        expect(r.details, contains('عدد الحركات: 22'));
        expect(r.details.any((d) => d.startsWith('ناقص')), isFalse);
        got.clear();
        await unfold(t, RpRowsCard);
        final rows = find.byType(RpRowsCard);
        await t.scrollUntilVisible(find.descendant(of: rows, matching: find.byType(TextField)), 600,
            scrollable: find.byType(Scrollable).first);
        await t.enterText(find.descendant(of: rows, matching: find.byType(TextField)), '11031');
        await t.pump(const Duration(milliseconds: 200));
        await tapExport(t, 'PDF');
        expect(got.single.rows.length, 1);
        expect(got.single.details, contains('بحث: «11031»'));
        expect(got.single.summary, isEmpty, reason: 'البحث يحصر السطور ⇒ لا بطاقات الشاشة في رأس الـPDF');
        // تصميم الـPDF (٢٦ نوفمبر): بلا بحث ⇒ بطاقات الشاشة نفسها في رأسه، عناوينها وقيمها حرفاً
        await t.enterText(find.descendant(of: rows, matching: find.byType(TextField)), '');
        await t.pump(const Duration(milliseconds: 200));
        got.clear();
        await tapExport(t, 'PDF');
        final onScreen = t.widget<RpKpiGrid>(find.byType(RpKpiGrid).first).kpis;
        expect([for (final s in got.single.summary) s.label], [for (final k in onScreen) k.label]);
        expect([for (final s in got.single.summary) s.value], [for (final k in onScreen) k.text]);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('فلتر الباقة (بند المقترح ١٢): الأرقام والملفّ لباقتها وحدها، وورقة الفلاتر بباقات الفترة', (t) async {
      await up(prefs: {
        'report.v2.activations': jsonEncode({
          'p': 'thisMonth',
          'c': false,
          'pk': ['|Gaming 100'],
          'ot': 'supernet:12',
        }),
      });
      server.rows[null] = _month();
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await open(t);
        final k = kpis(t);
        expect(k[ActKpiIds.activations]!.value, 22 * 2, reason: 'الجزئيّ وغير النقديّ كلّ يوم');
        expect(k[ActKpiIds.cash]!.value, 22 * 20000);
        expect(k[ActKpiIds.debt]!.value, 22 * 60000, reason: 'بالدين + غير المدفوع من الجزئيّ');
        expect(find.text('الباقة: Gaming 100'), findsOneWidget);
        // الورقة: باقات الفترة كلّها (والتمديد بلا باقة اسمٌ صريح)
        await t.tap(find.byKey(const ValueKey('rp-head-period')));
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
        final sheet = t.widget<RpFilterSheet>(find.byType(RpFilterSheet));
        expect([for (final p in sheet.packages) p.$2], ['FTTH 50', 'Gaming 100', 'تمديد (بلا باقة)']);
        Navigator.of(t.element(find.byType(RpFilterSheet))).pop();
        await t.pump(const Duration(milliseconds: 500));
        await tapExport(t, 'Excel');
        final r = got.single;
        expect(r.rows.length, 44);
        expect(r.details, contains('الباقة: Gaming 100'));
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('كل الشركات: كلّ شركةٍ بمفتاحها ومديرها، والمتعذّرة خارج المجموع، والمال المجهول «—»', (t) async {
      await up();
      server.rows[_kSup] = _month();
      server.rows[_kEarth] = _month(money: false); // خادمٌ بلا money_amount
      try {
        await merged(t);
        await open(t);
        final ids = {for (final a in server.asked) a.$1: a.$2['user_ids']};
        expect(ids, {_kSup: '11', _kEarth: 'earthlink:22'});
        final table = t.widget<RpCompanyTable>(find.byType(RpCompanyTable));
        expect(table.heads, ['نقداً', 'بالدين', 'الحركات']);
        final earth = table.lines.firstWhere((l) => l.company.key == _kEarth);
        expect(earth.a, isNull, reason: 'مالٌ مجهول لا صفر');
        expect(table.total[0], isNull, reason: 'لا جمعٌ ناقص');
        expect(table.total[2], 2 * 22 * 8);
        expect(find.text('الشركات · 2 من 2'), findsOneWidget);
        expect([for (final k in t.widget<RpKpiGrid>(find.byType(RpKpiGrid)).kpis) k.id], [ActKpiIds.activations, ActKpiIds.extends_]);
        // «(سُدِّد)» (١٩ ديسمبر — المالك: «لازم يتعمم بكل الشركات»): كلّ شركةٍ تُسأل بمفتاحها، لا المفتوحة
        expect(server.dsKeys.toSet(), {_kSup, _kEarth});
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('كل الشركات: «(سُدِّد)» لكلّ شركةٍ بمفتاحها وحالها على سطرها (١٩ ديسمبر — «لازم يتعمم بكل الشركات»)', (t) async {
      await up(prefs: {
        'report.v2.activations': jsonEncode({'p': 'thisMonth', 'c': false}),
      });
      final sup = _day(DateTime(2026, 11, 22));
      final earth = _day(DateTime(2026, 11, 21));
      server.rows[_kSup] = sup;
      server.rows[_kEarth] = earth;
      final at = DateTime.utc(2026, 11, 23, 7, 47).millisecondsSinceEpoch; // ١٠:٤٧ صباحاً ببغداد
      final paidRow = {'state': 'paid', 'debt': 45000, 'paid': 45000, 'written_off': 0, 'remaining': 0, 'last_paid_at_ms': at};
      server.dsRows = {'${sup[4]['id']}': paidRow, '${earth[4]['id']}': paidRow};
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await merged(t);
        await open(t);
        expect(server.dsKeys.toSet(), {_kSup, _kEarth}, reason: 'كلّ شركةٍ بمفتاحها');
        expect(server.dsKeys, isNot(contains(null)), reason: 'لا شيء للمفتوحة');
        await unfold(t, RpRowsCard);
        await t.pump(const Duration(milliseconds: 200));
        expect(find.text('(سُدِّد 2026/11/23 · 10:47 صباحاً)'), findsNWidgets(2), reason: 'سطرٌ لكلّ شركة');
        await tapExport(t, 'Excel');
        final cells = [for (final row in got.single.rows) ...row];
        expect(cells.where((c) => c == 'تفعيل بالدين (سُدِّد 2026/11/23 · 10:47 صباحاً)').length, 2, reason: 'عمود النوع بالملفّ لكلّ شركة');
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('كل الشركات: «لم تُسحب» و«عمولة الموظف» لكلّ شركةٍ بمفتاحها (١٩ ديسمبر — «لازم يتعمم بكل الشركات»)', (t) async {
      await up(prefs: {
        'report.v2.activations': jsonEncode({'p': 'thisMonth', 'c': false}),
      });
      final sup = [for (final (i, m) in _day(DateTime(2026, 11, 22)).indexed) {...m, if (i == 0) 'pay_kind': 'master'}];
      final earth = _day(DateTime(2026, 11, 21));
      server.rows[_kSup] = sup;
      server.rows[_kEarth] = earth;
      server.twRows = {'${sup[0]['id']}': {'pending': 35000, 'withdrawn': 0, 'at_ms': null}};
      Map<String, Object?> commOf(Object? id) => {
            'feature_enabled': true,
            'employees': [
              {'id': 5, 'name': 'موظّف', 'ops': 1, 'amount': 5000},
            ],
            'totals': {'ops': 1, 'amount': 5000, 'payslip_amount': 0, 'unpaid': 5000, 'paid_in_period': 0},
            'by_activity': {'$id': 5000},
          };
      server.comm[_kSup] = commOf(sup[1]['id']);
      server.comm[_kEarth] = commOf(earth[1]['id']);
      try {
        await merged(t);
        await open(t);
        expect(server.twKeys, [_kSup], reason: 'الحوالة بمفتاح شركتها وحدها');
        expect(server.commKeys.toSet(), {_kSup, _kEarth}, reason: 'العمولة لكلّ شركةٍ بمفتاحها');
        expect(server.commKeys, isNot(contains(null)));
        await unfold(t, RpRowsCard);
        await t.pump(const Duration(milliseconds: 200));
        expect(find.textContaining('تفعيل نقدي · ماستر — لم تُسحب'), findsOneWidget);
        expect(find.textContaining('عمولة الموظف IQD 5,000'), findsNWidgets(2), reason: 'عمولةٌ لكلّ شركة');
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('«ملاحظة العمليّة» (١٩ ديسمبر): ملاحظات سطور العمليّات بطلبٍ واحد (لا الإشعارات)، سطرها تحت الحركة، والإضافة تحفظ وتظهر', (t) async {
      await up(prefs: {
        'report.v2.activations': jsonEncode({'p': 'thisMonth', 'c': false}),
      });
      final day = _day(DateTime(2026, 11, 22));
      final cash = day[0], credit = day[4], ext = day[6];
      server.rows[null] = day;
      server.noteRows = {
        '${cash['id']}': {'note': 'دفع بحوالة زين', 'visible': false, 'sub': 'حوّلت ٣٥ ألف', 'by': 'admin@sup', 'edited': false, 'can_edit': true},
        '${credit['id']}': {'note': null, 'visible': false, 'sub': null, 'edited': false, 'can_edit': true},
        '${ext['id']}': {'note': 'كتبها الموظّف', 'visible': false, 'sub': null, 'by': 'زينب', 'edited': false, 'can_edit': false},
      };
      try {
        await open(t);
        expect(server.noteAsked, hasLength(1), reason: 'طلبٌ واحد لكلّ السطور');
        final asked = server.noteAsked.single.split(',').toSet();
        final ops = {for (final r in day) if (r['action_type'] != 'EXPIRY_NOTIFICATION') '${r['id']}'};
        expect(asked, ops, reason: 'التفعيلات والتمديدات وحدها — لا الإشعارات');
        expect(server.noteKeys, [null], reason: 'المفتوحة بلا مفتاح');
        await unfold(t, RpRowsCard);
        await t.pump(const Duration(milliseconds: 200));
        expect(find.text('دفع بحوالة زين · ملاحظة المشترك: حوّلت ٣٥ ألف'), findsOneWidget);
        expect(find.text('كتبها الموظّف'), findsOneWidget);
        expect(find.byKey(const ValueKey('op-note-line')), findsNWidgets(2));
        expect(find.byKey(const ValueKey('op-note-add')), findsOneWidget, reason: 'سطر الدين بلا ملاحظة ⇒ «ملاحظة» لمن يضيفها');
        // ملاحظة غيرك ⇒ تُقرأ ولا تُعدَّل
        await t.ensureVisible(find.text('كتبها الموظّف'));
        await t.tap(find.text('كتبها الموظّف'));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('op-note-sheet')), findsOneWidget);
        expect(find.text('تعديل ملاحظة عمليّةٍ لغيرك للمدير وحده'), findsOneWidget);
        expect(find.text('حفظ الملاحظة'), findsNothing);
        await t.tapAt(const Offset(10, 10));
        await t.pumpAndSettle();
        // الإضافة على سطر الدين ⇒ PUT برقم السطر للمفتوحة ⇒ السطر يعرضها
        await t.ensureVisible(find.byKey(const ValueKey('op-note-add')));
        await t.tap(find.byKey(const ValueKey('op-note-add')));
        await t.pumpAndSettle();
        await t.enterText(find.descendant(of: find.byKey(const ValueKey('op-note-text')), matching: find.byType(TextField)), '  دفعها نقداً لاحقاً ');
        await t.pump();
        await t.tap(find.text('حفظ الملاحظة'));
        await t.pumpAndSettle();
        expect(server.notePuts, hasLength(1));
        final put = server.notePuts.single;
        expect([put.$1, put.$2, put.$3], ['${credit['id']}', null, {'note': 'دفعها نقداً لاحقاً', 'note_visible': false}]);
        expect(find.byKey(const ValueKey('op-note-sheet')), findsNothing, reason: 'النافذة تُغلق بعد الحفظ');
        expect(find.text('دفعها نقداً لاحقاً'), findsOneWidget);
        expect(find.byKey(const ValueKey('op-note-add')), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('«ملاحظة العمليّة»: خادمٌ أقدم (لا ردّ) ⇒ ما كُتب مع العمليّة نفسها يظهر قراءةً وحدها، بلا «ملاحظة» للإضافة', (t) async {
      await up(prefs: {
        'report.v2.activations': jsonEncode({'p': 'thisMonth', 'c': false}),
      });
      final day = _day(DateTime(2026, 11, 22));
      final cash = Map<String, Object?>.from(day[0]);
      cash['action_data'] = jsonEncode({'package_name': 'FTTH 50', 'payment_type': 'نقدي', 'user_price': 35000, 'op_note': 'من السجلّ نفسه'});
      server.rows[null] = [cash, ...day.skip(1)];
      try {
        await open(t);
        await unfold(t, RpRowsCard);
        await t.pump(const Duration(milliseconds: 200));
        expect(find.text('من السجلّ نفسه'), findsOneWidget);
        expect(find.byKey(const ValueKey('op-note-add')), findsNothing, reason: 'لا قدرة إضافة بلا ردّ الخادم');
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('كل الشركات: «ملاحظة العمليّة» لكلّ شركةٍ بمفتاحها، والحفظ لشركة السطر', (t) async {
      await up(prefs: {
        'report.v2.activations': jsonEncode({'p': 'thisMonth', 'c': false}),
      });
      final sup = _day(DateTime(2026, 11, 22));
      final earth = _day(DateTime(2026, 11, 21));
      server.rows[_kSup] = sup;
      server.rows[_kEarth] = earth;
      server.noteRows = {
        '${sup[0]['id']}': {'note': 'ملاحظة سوبرنت', 'visible': false, 'can_edit': true, 'by': 'admin@sup'},
        '${earth[4]['id']}': {'note': null, 'visible': false, 'can_edit': true},
      };
      try {
        await merged(t);
        await open(t);
        expect(server.noteKeys.toSet(), {_kSup, _kEarth}, reason: 'كلّ شركةٍ بمفتاحها');
        expect(server.noteKeys, isNot(contains(null)), reason: 'لا شيء للمفتوحة');
        await unfold(t, RpRowsCard);
        await t.pump(const Duration(milliseconds: 200));
        expect(find.text('ملاحظة سوبرنت'), findsOneWidget);
        await t.ensureVisible(find.byKey(const ValueKey('op-note-add')));
        await t.tap(find.byKey(const ValueKey('op-note-add')));
        await t.pumpAndSettle();
        await t.enterText(find.descendant(of: find.byKey(const ValueKey('op-note-text')), matching: find.byType(TextField)), 'ملاحظة ايرث لنك');
        await t.pump();
        await t.tap(find.text('حفظ الملاحظة'));
        await t.pumpAndSettle();
        expect(server.notePuts.single.$1, '${earth[4]['id']}');
        expect(server.notePuts.single.$2, _kEarth, reason: 'الحفظ لشركة السطر');
        expect(find.text('ملاحظة ايرث لنك'), findsOneWidget);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('كل الشركات: المتعذّرة تُسمّى خارج المجموع ولا تُعدّ صفراً، وتصديرها يسمّيها', (t) async {
      await up();
      server.rows[_kSup] = _month();
      server.rows[_kEarth] = _month();
      server.failing.add(_kEarth);
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await merged(t);
        await open(t);
        final table = t.widget<RpCompanyTable>(find.byType(RpCompanyTable));
        expect(table.lines.firstWhere((l) => l.company.key == _kEarth).state, RpCompanyState.failed);
        expect(table.outside, contains('ايرث لنك'));
        expect(kpis(t)[ActKpiIds.activations]!.value, 22 * 6, reason: 'سوبرنت وحدها');
        await tapExport(t, 'Excel');
        expect(got.single.details.first, 'الشركات: سوبرنت');
        expect(got.single.details[1], startsWith('خارج الملفّ: ايرث لنك'));
        expect({for (final r in got.single.rows) r.first}, {'سوبرنت'});
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });
  });
}
