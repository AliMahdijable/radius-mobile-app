import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/employee_filter.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/reports_api.dart';
import 'package:rad_mysvcs/api/transfer_pay_api.dart';
import 'package:rad_mysvcs/screens/reports/v2/activity_log_v2_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/activity_log_view.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_kit.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_period.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_sheets.dart';
import 'package:rad_mysvcs/screens/reports/widgets/report_export.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/transfer_pay.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'visual_perm/visual_perm_harness.dart';

// «سجلّ الحركات» على الشكل الموحّد (٢٢ نوفمبر — «كمل بقية التقارير»): كلّ حركات الفترة صفحةً صفحة بلا الإشعارات (الخادم 9bfabd2:
// exclude_types/activity_types)، والصرفيّات من قائمتها للمفتوحة، و«الدين بعدها» على سطره، والتصدير بالفلاتر حرفاً وكاملاً.

final _now = DateTime(2026, 11, 22, 18); // الأحد — «هذا الأسبوع» من السبت 21 نوفمبر (أسبوع العراق)

Map<String, Object?> _row(int id, String type, String desc, String at, {num? money, num? balance, String? emp}) => {
      'id': id,
      'action_type': type,
      'action_description': desc,
      'admin_username': 'admin@sup',
      if (emp != null) 'acting_employee_full_name': emp,
      'user_username': 'u$id',
      'user_firstname': 'مشترك',
      'user_lastname': '$id',
      'created_at': at,
      'from_sas': 0,
      if (money != null) 'money_amount': '$money.00',
      if (balance != null) 'balance_after': '$balance.00',
      'action_data': '{}',
    };

/// يومٌ: تفعيلان نقديّان، تسديد (والدين بعده)، إضافة دين، تعديل مشترك، و4 إشعارات آليّة.
List<Map<String, Object?>> _day(int d) {
  String at(int h) => '2026-11-${d.toString().padLeft(2, '0')} ${h.toString().padLeft(2, '0')}:00:00';
  final b = d * 100;
  return [
    _row(b + 1, 'SUBSCRIBER_ACTIVATE', 'تفعيل نقدي — FTTH 50', at(15), money: 35000),
    _row(b + 2, 'SUBSCRIBER_ACTIVATE', 'تفعيل نقدي — Gaming 100', at(14), money: 45000, emp: 'زينب'),
    _row(b + 3, 'DEBT_PAY', 'تسديد دين', at(13), money: 20000, balance: -5000),
    _row(b + 4, 'BALANCE_ADD', 'إضافة دين', at(12), money: 10000, balance: -15000),
    _row(b + 5, 'SUBSCRIBER_EDIT', 'تعديل بيانات المشترك', at(11)),
    for (var i = 0; i < 4; i++) _row(b + 10 + i, 'EXPIRY_NOTIFICATION', 'إشعار انتهاء', at(10)),
  ];
}

List<Map<String, Object?>> _month() => [for (var d = 22; d >= 1; d--) ..._day(d)];

const _kSup = 'c000000000a01';
const _kEarth = 'c000000000a02';

class _Server implements HttpClientAdapter {
  _Server(this.inner);
  final VisualServer inner;
  final rows = <String?, List<Map<String, Object?>>>{};
  final asked = <(String?, Map<String, dynamic>)>[];
  final expensesAsked = <(String?, Map<String, dynamic>)>[];
  final failing = <String>{};

  /// «لم تُسحب / سُحبت» (٢٦ نوفمبر): ردّ /api/v2/transfer-pots/rows — null = الحاضنة؛ والمعرّفات المطلوبة.
  Map<String, Object?>? twRows;
  final twAsked = <String>[];

  /// خادمٌ بعد dff8f91: يطبّق employee_ids ويعلّم ردّه بـemployee_filter (أعلاه) — false = خادمٌ قديم.
  bool echoEmployees = true;

  /// «ملاحظة العمليّة» (١٩ ديسمبر): ردّ /api/v2/op-notes لسطور شركة الطلب وحدها (null = الحاضنة)، والمعرّفات ومفاتيحها والحفظ.
  Map<String, Map<String, Object?>>? noteRows;
  final noteAsked = <String>[];
  final noteKeys = <String?>[];
  final notePuts = <(String, String?, Map<String, dynamic>)>[];

  Map<String, Object?> _echo(Map<String, dynamic> q) {
    final e = q['employee_ids']?.toString();
    return echoEmployees && e != null ? {'employee_filter': [for (final s in e.split(',')) int.parse(s)]} : const {};
  }

  ResponseBody _json(Object body, String? key) => ResponseBody.fromString(jsonEncode(body), 200, headers: {
        Headers.contentTypeHeader: ['application/json'],
        if (key != null) 'x-company-key': [key],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final key = o.headers['x-company-key']?.toString();
    final q = Map<String, dynamic>.from(o.queryParameters);
    if (twRows != null && o.uri.path == '/api/v2/transfer-pay') {
      return _json({'success': true, 'data': {'available': true, 'methods': ['cash', 'zaincash', 'master', 'other'], 'names': []}}, null);
    }
    if (noteRows != null && o.uri.path == '/api/v2/op-notes') {
      noteAsked.add('${q['ids']}');
      noteKeys.add(key);
      final own = {for (final r in rows[key] ?? const <Map<String, Object?>>[]) '${r['id']}'};
      return _json({'success': true, 'data': {'rows': {for (final e in noteRows!.entries) if (own.contains(e.key)) e.key: e.value}}}, key);
    }
    final notePut = RegExp(r'^/api/v2/op-notes/(\d+)$').firstMatch(o.uri.path);
    if (noteRows != null && notePut != null && o.method.toUpperCase() == 'PUT') {
      final b = Map<String, dynamic>.from(o.data as Map);
      notePuts.add((notePut.group(1)!, key, b));
      final text = '${b['note'] ?? ''}'.trim();
      final saved = <String, Object?>{'note': text.isEmpty ? null : text, 'visible': false, 'by': 'admin@sup', 'edited': true, 'can_edit': true};
      noteRows![notePut.group(1)!] = saved;
      return _json({'success': true, 'data': saved}, key);
    }
    if (twRows != null && o.uri.path == '/api/v2/transfer-pots/rows') {
      twAsked.add('${q['ids']}');
      return _json({'success': true, 'data': {'rows': twRows, 'unmatched': 0}}, null);
    }
    if (o.method.toUpperCase() == 'GET' && o.uri.path == '/api/activities') {
      asked.add((key, q));
      if (key != null && failing.contains(key)) return _json({'success': false, 'message': 'انتهت جلستها'}, key);
      final lo = '${q['date_from']}', hi = '${q['date_to']}';
      final inT = '${q['activity_types'] ?? ''}'.split(',').where((s) => s.isNotEmpty).toSet();
      final exT = '${q['exclude_types'] ?? ''}'.split(',').where((s) => s.isNotEmpty).toSet();
      final all = [
        for (final r in rows[key] ?? const <Map<String, Object?>>[])
          if ('${r['created_at']}'.compareTo(lo) >= 0 &&
              '${r['created_at']}'.compareTo(hi) <= 0 &&
              (inT.isEmpty || inT.contains(r['action_type'])) &&
              !exT.contains(r['action_type']))
            r,
      ];
      final limit = int.tryParse('${q['limit']}') ?? 100;
      final page = int.tryParse('${q['page'] ?? 1}') ?? 1;
      return _json({
        'success': true,
        'data': all.skip((page - 1) * limit).take(limit).toList(),
        'pagination': {'total': all.length, 'page': page, 'limit': limit},
        ..._echo(q),
      }, key);
    }
    if (o.method.toUpperCase() == 'GET' && o.uri.path == '/api/admin/expenses') {
      expensesAsked.add((key, q));
      return _json({
        'success': true,
        'expenses': [
          {'id': 1, 'amount': 15000, 'expense_date': '2026-11-22', 'note': 'وقود المولّدة'},
          {'id': 2, 'amount': 5000, 'expense_date': '2026-11-21', 'note': 'قرطاسية'},
        ],
        'total': 20000,
        ..._echo(q),
      }, key);
    }
    if (key == null && o.method.toUpperCase() == 'GET' && o.uri.path == '/api/v2/managers') {
      return _json({
        'success': true,
        'data': [
          {'id': 55, 'username': 'm55', 'parent_id': 12},
        ],
      }, key);
    }
    if (key != null) return _json({'success': true, 'data': const []}, key);
    return inner.fetch(o, body, cancel);
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _companies() => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kSup, 'code': 'supernet', 'username': 'admin@sup', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': '11', 'ns': 'nA', 'currency': 'IQD', 'color_index': 0},
        {'key': _kEarth, 'code': 'earthlink', 'username': 'admin@el', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:22', 'ns': 'nB', 'currency': 'IQD', 'color_index': 1},
      ],
    };

void main() {
  group('ActivityLogView', () {
    List<ActivityRow> rows(List<Map<String, Object?>> raw) => [for (final m in raw) ActivityRow.fromJson(Map<String, dynamic>.from(m))!];

    test('الإشعارات خارج السجلّ، والأعداد، والمال على سطره وحده (والتعديل بلا رقم)', () {
      final r = ActivityLogView.filter(rows(_day(20)), const []);
      expect(r.length, 5);
      final k = {for (final x in ActivityLogView.kpis(r)) x.id: x.value};
      expect(k, {LogKpiIds.all: 5, LogKpiIds.subs: 2, LogKpiIds.debts: 2, LogKpiIds.expenses: 0});
      final edit = r.firstWhere((x) => x.actionType == 'SUBSCRIBER_EDIT');
      expect(ActivityLogView.moneyOf(edit), isNull);
      final pay = r.firstWhere((x) => x.actionType == 'DEBT_PAY');
      expect(ActivityLogView.moneyOf(pay), 20000);
      final row = ActivityLogView.row(pay);
      expect(row.balanceAfter, -5000, reason: '«الدين بعدها» (طلب ٤ سبتمبر) على سطره');
      expect(rpBalanceText(-5000), 'الدين بعدها: IQD 5,000');
      expect(rpBalanceText(0), 'لا دين بعدها');
      expect(rpBalanceText(2500), 'رصيد دائن: IQD 2,500');
      expect(ActivityLogView.row(edit).amount, isNull);
    });

    test('«لم تُسحب / سُحبت» (٢٦ نوفمبر): بعد الوصف لسطر الحوالة وحده — والصرفيّة برقمٍ مثله لا تأخذ حاله', () {
      final raw = [
        for (final m in _day(20))
          {...m, if (m['id'] == 2003) 'pay_kind': 'master', if (m['id'] == 2001) 'pay_kind': 'cash'},
      ];
      final r = rows(raw);
      final pay = r.firstWhere((x) => x.id == 2003);
      final cash = r.firstWhere((x) => x.id == 2001);
      expect(ActivityLogView.isTransfer(pay), isTrue);
      expect(ActivityLogView.isTransfer(cash), isFalse);
      const pending = TwRowStatus(pending: 20000, withdrawn: 0);
      expect(ActivityLogView.headOf(pay, tw: pending), 'تسديد دين — لم تُسحب');
      expect(ActivityLogView.row(pay, tw: pending).detail, startsWith('تسديد دين — لم تُسحب'));
      expect(ActivityLogView.row(pay).detail, startsWith('تسديد دين'), reason: 'بلا حال كما كان');
      expect(ActivityLogView.row(pay).detail.contains('لم تُسحب'), isFalse);
      expect(ActivityLogView.headOf(cash, tw: pending), 'تفعيل نقدي — FTTH 50', reason: 'الكاش لا حال له');
      final exp = ActivityLogView.expenseRow(id: 2003, amount: 1000, date: '2026-11-20', note: 'وقود');
      final days = ActivityLogView.days([pay, exp], twOf: (x) => ActivityLogView.isTransfer(x) ? pending : null);
      expect(days.single.rows.where((x) => x.detail.contains('لم تُسحب')).length, 1, reason: 'الحوالة وحدها');
    });

    test('مجموع اليوم ما دخل نقداً (تفعيلٌ نقديّ وتسديد)، والصرفيّة صفّاً بتاريخها', () {
      final r = [...rows(_day(20)), ActivityLogView.expenseRow(id: 1, amount: 15000, date: '2026-11-20', note: 'وقود')];
      final days = ActivityLogView.days(ActivityLogView.filter(r, const []));
      expect(days.single.sum, 35000 + 45000 + 20000);
      expect(days.single.count, 6);
      final exp = days.single.rows.firstWhere((x) => x.title == 'وقود' || x.detail.startsWith('وقود'));
      expect(exp.amount, 15000);
      expect(exp.negative, isTrue);
    });
  });

  group('الشاشة', () {
    setUpAll(visualSetUpAll);
    late _Server server;

    Future<void> up({Map<String, Object>? prefs}) async {
      server = _Server(await visualSetUp(s1bSasOwner));
      ApiClient.dio.httpClientAdapter = server;
      if (prefs != null) SharedPreferences.setMockInitialValues(prefs);
      ActivityLogV2Screen.clock = () => _now;
    }

    Future<void> down(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      MergedMode.reset();
      ReportExportActions.debugSink = null;
      ActivityLogV2Screen.clock = DateTime.now;
      await visualTearDown();
    }

    Future<void> settleAsync(WidgetTester t, [int n = 12]) async {
      for (var i = 0; i < n; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> open(WidgetTester t) async {
      await pumpVisual(t, const VisualDevice('', Size(430, 2600), 2), home: (_) => const ActivityLogV2Screen());
      await settleAsync(t);
    }

    Map<String, num> kpis(WidgetTester t) => {for (final k in t.widget<RpKpiGrid>(find.byType(RpKpiGrid)).kpis) k.id: k.value};

    Future<void> tapExport(WidgetTester t, String label) async {
      await t.scrollUntilVisible(find.text(label), 600, scrollable: find.byType(Scrollable).first);
      await t.tap(find.text(label));
      await settleAsync(t, 6);
    }

    testWidgets('«لم تُسحب / سُحبت» (٢٦ نوفمبر): سطور الحوالة وحدها تُسأل، وحالها على السطر وفي الملفّ', (t) async {
      await up();
      server.rows[null] = [
        for (final m in _month())
          {...m, if (m['id'] == 2203) 'pay_kind': 'zaincash', if (m['id'] == 2201) 'pay_kind': 'master', if (m['id'] == 2202) 'pay_kind': 'cash'},
      ];
      server.twRows = {
        '2201': {'pending': 35000, 'withdrawn': 0, 'at_ms': null},
        '2203': {'pending': 0, 'withdrawn': 20000, 'at_ms': DateTime.utc(2026, 11, 22, 12).millisecondsSinceEpoch},
      };
      TransferPay.available.value = true;
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await open(t);
        expect(server.twAsked, ['2201,2203']);
        // قائمة الحركات قد تكون مطويّة ⇒ لمسة عنوانها
        if (find.textContaining('— لم تُسحب').evaluate().isEmpty) {
          final title = find.descendant(of: find.byType(RpRowsCard), matching: find.byType(RpTitle)).first;
          await t.ensureVisible(title);
          await t.tap(title);
          await t.pump(const Duration(milliseconds: 200));
        }
        expect(find.textContaining('تفعيل نقدي — FTTH 50 — لم تُسحب'), findsOneWidget);
        expect(find.textContaining('تسديد دين — سُحبت للصندوق'), findsOneWidget);
        await tapExport(t, 'Excel');
        final cells = [for (final row in got.single.rows) ...row];
        expect(cells, contains('تفعيل نقدي — FTTH 50 — لم تُسحب'));
        expect(t.takeException(), isNull);
      } finally {
        TransferPay.available.value = false;
        await down(t);
      }
    });

    testWidgets('هذا الأسبوع افتراضاً: الإشعارات تُستثنى من الخادم، والصرفيّات تُدمج، ولا مقارنة', (t) async {
      await up();
      server.rows[null] = _month();
      try {
        await open(t);
        expect(server.asked, isNotEmpty);
        expect(server.asked.first.$2['date_from'], '2026-11-21 00:00:00', reason: 'الأسبوع يبدأ السبت');
        expect(server.asked.first.$2['exclude_types'], 'EXPIRY_NOTIFICATION,NEAR_EXPIRY_NOTIFICATION,AUTO_NOTIFICATION');
        expect(server.asked.first.$2.containsKey('activity_types'), isFalse);
        expect(server.expensesAsked.single.$2['include_archived'], 1);
        final k = kpis(t);
        expect(k[LogKpiIds.all], 2 * 5 + 2, reason: 'يومان (السبت والأحد) × 5 حركات + صرفيّتان');
        expect(k[LogKpiIds.expenses], 2);
        expect(find.text('قارن'), findsNothing, reason: 'سجلّ تدقيق بلا مقارنة');
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('نوعٌ مختار ⇒ activity_types من الخادم ولا صرفيّات؛ والتصدير به وبالبحث، ورأسه يسمّيهما، والصفوف كلّها', (t) async {
      await up(prefs: {
        'report.v2.activity_log': jsonEncode({
          'p': 'thisMonth',
          't': ['DEBT_PAY'],
        }),
      });
      server.rows[null] = _month();
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await open(t);
        expect(server.asked.first.$2['activity_types'], 'DEBT_PAY');
        expect(server.asked.first.$2.containsKey('exclude_types'), isFalse);
        expect(server.expensesAsked, isEmpty, reason: 'نوعٌ ليس صرفيّة ⇒ لا قائمة صرفيّات');
        await tapExport(t, 'Excel');
        expect(got.single.rows.length, 22);
        // بالتسلسل (١٠ ديسمبر — المالك: «مفروض يبدي بالتسلسل»): الشاشة الأحدث أوّلاً، والملفّ من الأقدم إلى الأحدث
        final when = [for (final r in got.single.rows) _when(r[3])];
        expect(when.every((w) => w > 0), isTrue, reason: 'كلّ سطرٍ بتاريخه: ${got.single.rows.map((r) => r[3]).toList()}');
        expect(when, [...when]..sort(), reason: 'من الأقدم إلى الأحدث');
        expect(when.first, lessThan(when.last));
        expect(got.single.details, contains('عدد الحركات: 22'));
        expect(got.single.details.any((d) => d.startsWith('النوع: ')), isTrue);
        got.clear();
        final rows = find.byType(RpRowsCard);
        await t.scrollUntilVisible(find.descendant(of: rows, matching: find.byType(TextField)), 600,
            scrollable: find.byType(Scrollable).first);
        await t.enterText(find.descendant(of: rows, matching: find.byType(TextField)), '2003');
        await t.pump(const Duration(milliseconds: 200));
        await tapExport(t, 'PDF');
        expect(got.single.rows.length, 1);
        expect(got.single.details, contains('بحث: «2003»'));
        expect(got.single.columnWeights, isNotNull);
        expect(got.single.summary, isEmpty, reason: 'البحث يحصر السطور ⇒ لا بطاقات الشاشة في رأس الـPDF');
        // تصميم الـPDF (٢٦ نوفمبر): بلا بحث ⇒ بطاقات الشاشة نفسها في رأسه، عناوينها وقيمها حرفاً
        await t.enterText(find.descendant(of: rows, matching: find.byType(TextField)), '');
        await t.pump(const Duration(milliseconds: 200));
        got.clear();
        await tapExport(t, 'PDF');
        await t.scrollUntilVisible(find.byType(RpKpiGrid), -600, scrollable: find.byType(Scrollable).first);
        final onScreen = t.widget<RpKpiGrid>(find.byType(RpKpiGrid).first).kpis;
        expect([for (final s in got.single.summary) s.label], [for (final k in onScreen) k.label]);
        expect([for (final s in got.single.summary) s.value], [for (final k in onScreen) k.text]);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    // الصرفيّات لصاحب الصفحة: بفلتر الموظّف صرفيّاته وحده، وبمديرٍ غير صاحبها أو بمدير المشترك لا صرفيّات (كانت تُدمج تحت أيّ فلتر)
    for (final (name, extra, want) in <(String, Map<String, Object?>, String)>[
      ('بالموظّف', {'e': {'open': '7'}}, 'emp'),
      ('بمديرٍ فرعيّ', {'m': {'open': ['55']}, 'mm': 'actor'}, 'none'),
      ('بمدير المشترك', {'m': {'open': ['55']}, 'mm': 'owner'}, 'none'),
      ('بصاحب الصفحة', {'m': {'open': ['supernet:12']}, 'mm': 'actor'}, 'all'),
    ]) {
      testWidgets('الصرفيّات تتبع الفلاتر — $name', (t) async {
        await up(prefs: {
          'report.v2.activity_log': jsonEncode({'p': 'thisMonth', 'ot': 'supernet:12', ...extra}),
        });
        server.rows[null] = _month();
        try {
          await open(t);
          expect(server.asked, isNotEmpty);
          switch (want) {
            case 'none':
              expect(server.expensesAsked, isEmpty);
              expect(kpis(t)[LogKpiIds.expenses], 0);
            case 'emp':
              expect('${server.expensesAsked.single.$2['employee_id']}', '7');
            default:
              expect(server.expensesAsked.single.$2.containsKey('employee_id'), isFalse);
              expect(kpis(t)[LogKpiIds.expenses], 2);
          }
          if (want == 'none' && name == 'بمدير المشترك') expect(server.asked.first.$2['user_manager'], 'm55');
          expect(t.takeException(), isNull);
        } finally {
          await down(t);
        }
      });
    }

    // ايرث لنك (d9 ٢٣ نوفمبر): خادمها لا يفرز الصرفيّة بالموظّف ⇒ لا تُدمج تحت فلتره (كانت تظهر كلّها) ويُقال ذلك بالشاشة والرأس
    testWidgets('ايرث لنك بفلتر موظّف: لا صرفيّات تحته، ويُقال لماذا — بالشاشة ورأس الملفّ', (t) async {
      await up(prefs: {
        'report.v2.activity_log': jsonEncode({
          'p': 'thisMonth',
          'e': {
            'open': ['7'],
          },
          'ot': 'supernet:12',
        }),
      });
      server.rows[null] = _month();
      ProviderService.debugSet('earthlink');
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await open(t);
        expect(server.asked, isNotEmpty);
        expect(server.expensesAsked, isEmpty, reason: 'صرفيّات الحساب كلّه ليست للموظّف');
        expect(kpis(t)[LogKpiIds.expenses], 0);
        expect(find.textContaining('ايرث لنك: الصرفيّات لا تُفرز بالموظّف'), findsOneWidget);
        await tapExport(t, 'Excel');
        expect(got.single.details.any((d) => d.startsWith('ايرث لنك: الصرفيّات لا تُفرز بالموظّف')), isTrue);
        expect(t.takeException(), isNull);
      } finally {
        ProviderService.debugSet(null);
        await down(t);
      }
    });

    // المالك (٢٣ نوفمبر): «ماكدر اختار اكثر من موظف بالفلاتر بجميع التقارير» — والحفظ الأقدم (نصّ) ما زال موظّفاً واحداً أعلاه
    for (final echo in [true, false]) {
      testWidgets('موظّفان: employee_ids للسجلّ وللصرفيّات — ${echo ? 'الخادم يطبّقها ⇒ السطور' : 'خادمٌ قديم ⇒ «لا يدعم بعد» بلا أرقام'}',
          (t) async {
        await up(prefs: {
          'report.v2.activity_log': jsonEncode({
            'p': 'thisMonth',
            'e': {
              'open': ['9', '7'],
            },
            'ot': 'supernet:12',
          }),
        });
        server.rows[null] = _month();
        server.echoEmployees = echo;
        try {
          await open(t);
          expect(server.asked, isNotEmpty);
          expect(server.asked.every((a) => a.$2['employee_ids'] == '7,9' && !a.$2.containsKey('employee_id')), isTrue);
          if (echo) {
            expect(server.expensesAsked.single.$2['employee_ids'], '7,9');
            expect(kpis(t)[LogKpiIds.all], greaterThan(0));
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

    testWidgets('التعديل بما تغيّر «من … إلى …» (المالك ٢٢ نوفمبر)، والسطر القديم بأسماء حقوله، وبحثٌ في نافذة الرقم', (t) async {
      await up();
      server.rows[null] = [
        {
          ..._row(9001, 'SUBSCRIBER_EDIT', 'تعديل المشترك — phone', '2026-11-22 15:57:00'),
          'action_data': jsonEncode({
            'diff': [
              {'f': 'phone', 'from': '07701234567', 'to': '07809876543'},
              {'f': 'password', 'secret': true},
            ],
          }),
        },
        {
          ..._row(9002, 'SUBSCRIBER_EDIT', 'تعديل المشترك — profile → 6, phone', '2026-11-21 10:00:00'),
          'action_data': jsonEncode({
            'changes': ['profile → 6', 'phone'],
          }),
        },
        ..._day(20),
      ];
      try {
        await open(t);
        String plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069]'), '');
        final texts = [for (final e in find.byType(Text).evaluate()) plain((e.widget as Text).data ?? '')];
        expect(texts.any((x) => x.startsWith('رقم الهاتف: من 07701234567 إلى 07809876543 · كلمة المرور: تغيّرت')), isTrue, reason: '$texts');
        expect(texts.any((x) => x.startsWith('عُدّل: الباقة، رقم الهاتف')), isTrue);
        expect(texts.any((x) => x.contains('— phone')), isFalse, reason: 'لا «تعديل المشترك — phone»');
        // نافذة «الحركات» خلف الرقم: بحثٌ يحصرها
        await t.tap(find.text('الحركات').first);
        await settleAsync(t, 3);
        final sheet = find.byType(RpDrillSheet);
        expect(sheet, findsOneWidget);
        await t.enterText(find.descendant(of: sheet, matching: find.byType(TextField)), 'مشترك 9001');
        await t.pump(const Duration(milliseconds: 200));
        final rows = t.widget<RpRowsCard>(find.descendant(of: sheet, matching: find.byType(RpRowsCard)));
        expect(rows.total, 1);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    // «ملاحظة العمليّة» (١٩ ديسمبر): التفعيل والتمديد والدين والتسديد اليدويّ — سطرها تحت الحركة، والإضافة لسطرٍ بلا ملاحظة.
    Future<void> unfoldRows(WidgetTester t) async {
      if (find.byKey(const ValueKey('op-note-line')).evaluate().isNotEmpty) return;
      final title = find.descendant(of: find.byType(RpRowsCard), matching: find.byType(RpTitle)).first;
      await t.ensureVisible(title);
      await t.tap(title);
      await t.pump(const Duration(milliseconds: 200));
    }

    testWidgets('«ملاحظة العمليّة»: سطور التفعيل والدين وحدها تُسأل بطلبٍ واحد، والسطر تحت الحركة، والإضافة تحفظ للمفتوحة', (t) async {
      await up();
      server.rows[null] = _day(22);
      server.noteRows = {
        '2201': {'note': 'دفع بحوالة زين', 'visible': false, 'by': 'admin@sup', 'can_edit': true},
        '2204': {'note': null, 'visible': false, 'can_edit': true},
      };
      try {
        await open(t);
        expect(server.noteAsked, hasLength(1));
        expect(server.noteAsked.single.split(',').toSet(), {'2201', '2202', '2204'},
            reason: 'أنواع الملاحظة وحدها (التفعيل والتمديد وBALANCE_ADD/DEDUCT) — لا DEBT_PAY ولا التعديل ولا الإشعارات');
        expect(server.noteKeys, [null]);
        await unfoldRows(t);
        expect(find.text('دفع بحوالة زين'), findsOneWidget);
        await t.ensureVisible(find.byKey(const ValueKey('op-note-add')));
        await t.tap(find.byKey(const ValueKey('op-note-add')));
        await settleAsync(t, 6);
        await t.enterText(find.descendant(of: find.byKey(const ValueKey('op-note-text')), matching: find.byType(TextField)), 'دين التركيب');
        await t.pump();
        await t.tap(find.text('حفظ الملاحظة'));
        await settleAsync(t, 6);
        expect(server.notePuts.single.$1, '2204');
        expect(server.notePuts.single.$2, isNull);
        expect(server.notePuts.single.$3, {'note': 'دين التركيب', 'note_visible': false});
        expect(find.text('دين التركيب'), findsOneWidget);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('«ملاحظة العمليّة» بترتيبٍ غير التاريخ (قائمةٌ واحدة): السطر نفسه تحت الحركة', (t) async {
      await up(prefs: {'report.v2.activity_log.sort': jsonEncode({'k': 'amount', 'd': 'desc'})});
      server.rows[null] = _day(22);
      server.noteRows = {
        '2202': {'note': 'بالترتيب بالمبلغ', 'visible': false, 'can_edit': false},
      };
      try {
        await open(t);
        await unfoldRows(t);
        expect(find.text('بالترتيب بالمبلغ'), findsOneWidget);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('كل الشركات: «ملاحظة العمليّة» لكلّ شركةٍ بمفتاحها وحدها', (t) async {
      await up();
      server.rows[_kSup] = _day(22);
      server.rows[_kEarth] = _day(21);
      server.noteRows = {
        '2201': {'note': 'ملاحظة سوبرنت', 'visible': false, 'can_edit': true},
        '2101': {'note': 'ملاحظة ايرث لنك', 'visible': false, 'can_edit': true},
      };
      try {
        AccountApi.tokenSource = ({bool force = false}) async => 'acct';
        MergedMode.reset();
        MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
        expect(await t.runAsync(() => MergedMode.enter()), isTrue);
        await open(t);
        expect(server.noteKeys.toSet(), {_kSup, _kEarth});
        expect(server.noteKeys, isNot(contains(null)));
        await unfoldRows(t);
        expect(find.text('ملاحظة سوبرنت'), findsOneWidget);
        expect(find.text('ملاحظة ايرث لنك'), findsOneWidget);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('كل الشركات: كلّ شركةٍ بمفتاحها، والصرفيّات لا تُخلط (ويُقال)، والمتعذّرة خارج المجموع', (t) async {
      await up();
      server.rows[_kSup] = _month();
      server.rows[_kEarth] = _month();
      server.failing.add(_kEarth);
      try {
        AccountApi.tokenSource = ({bool force = false}) async => 'acct';
        MergedMode.reset();
        MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
        expect(await t.runAsync(() => MergedMode.enter()), isTrue);
        await open(t);
        expect({for (final a in server.asked) a.$1}, {_kSup, _kEarth});
        expect(server.expensesAsked, isEmpty);
        final table = t.widget<RpCompanyTable>(find.byType(RpCompanyTable));
        expect(table.lines.firstWhere((l) => l.company.key == _kEarth).state, RpCompanyState.failed);
        expect(kpis(t)[LogKpiIds.all], 2 * 5, reason: 'يومان (السبت والأحد) × 5 — المتعذّرة خارج المجموع');
        expect(find.textContaining('الصرفيّات لا تُخلط هنا'), findsOneWidget);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    // «عمليّات الموظّفين» (٢٣ نوفمبر): نقر الإشعار يفتح السجلّ بفلتر الموظّف وفترة عمليّاته — لهذا الفتح وحده
    Future<void> openPush(WidgetTester t, EmployeeOpsPush push) async {
      await pumpVisual(t, const VisualDevice('', Size(430, 2600), 2), home: (_) => ActivityLogV2Screen(push: push));
      await settleAsync(t);
    }

    testWidgets('إشعار «عمليّات الموظّفين»: اليوم بفلتر موظّفه، وإزالته لا تكتب فوق فلاتر الوكيل المحفوظة', (t) async {
      final saved = jsonEncode({'p': 'thisMonth', 'ot': 'supernet:12'});
      await up(prefs: {'report.v2.activity_log': saved});
      server.rows[null] = _month();
      try {
        await openPush(t, const EmployeeOpsPush(employeeId: '7'));
        expect(server.asked, isNotEmpty);
        final q = server.asked.first.$2;
        expect(q['date_from'], '2026-11-22 00:00:00', reason: 'اليوم لا «هذا الشهر» المحفوظ');
        expect('${q['date_to']}', startsWith('2026-11-22 '));
        expect('${q['employee_id']}', '7');
        expect('${server.expensesAsked.single.$2['employee_id']}', '7', reason: 'صرفيّاته وحده كفلتر الموظّف');
        expect(find.textContaining('الموظّف: '), findsOneWidget);
        server.asked.clear();
        await t.tap(find.textContaining('الموظّف: '));
        await settleAsync(t);
        expect(server.asked, isNotEmpty);
        expect(server.asked.first.$2.containsKey('employee_id'), isFalse, reason: 'أُزيل ⇒ كلّ حركات اليوم');
        final p = await t.runAsync(SharedPreferences.getInstance);
        expect(p!.getString('report.v2.activity_log'), saved, reason: 'فلاتر الوكيل المحفوظة كما هي');
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('ملخّص السكون (بلا موظّف): كلّ الحركات من أوّل أمس', (t) async {
      await up();
      server.rows[null] = _month();
      try {
        await openPush(t, const EmployeeOpsPush());
        final q = server.asked.first.$2;
        expect(q['date_from'], '2026-11-21 00:00:00');
        expect(q.containsKey('employee_id'), isFalse);
        expect(find.textContaining('الموظّف: '), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('إشعار «عمليّات الموظّفين» و«كل الشركات» مفتوحة ⇒ صفحته وحدها بفلتر موظّفه', (t) async {
      await up();
      server.rows[null] = _month();
      server.rows[_kSup] = _month();
      server.rows[_kEarth] = _month();
      try {
        AccountApi.tokenSource = ({bool force = false}) async => 'acct';
        MergedMode.reset();
        MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
        expect(await t.runAsync(() => MergedMode.enter()), isTrue);
        await openPush(t, const EmployeeOpsPush(employeeId: '7'));
        expect(server.asked, isNotEmpty);
        expect(server.asked.any((a) => a.$1 == _kEarth), isFalse, reason: 'لا طلب لشركةٍ أخرى');
        expect(server.asked.every((a) => '${a.$2['employee_id']}' == '7'), isTrue);
        expect(find.byType(RpCompanyTable), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });
  });

  group('فترة إشعار «عمليّات الموظّفين»', () {
    test('اليوم؛ والساعة الأولى بعد منتصف الليل أو ملخّص السكون ⇒ من أوّل أمس حتى آخر اليوم', () {
      final day = employeeOpsRange(DateTime(2026, 11, 23, 10), digest: false);
      expect(day.preset, RpPreset.today);
      expect(day.from, DateTime(2026, 11, 23));
      final night = employeeOpsRange(DateTime(2026, 11, 23, 0, 40), digest: false);
      expect(night.preset, RpPreset.custom);
      expect((night.from, night.to), (DateTime(2026, 11, 22), DateTime(2026, 11, 23, 23, 59, 59)));
      expect(employeeOpsRange(DateTime(2026, 11, 23, 1), digest: false).preset, RpPreset.today);
      final dig = employeeOpsRange(DateTime(2026, 12, 1, 8, 5), digest: true);
      expect((dig.from, dig.to), (DateTime(2026, 11, 30), DateTime(2026, 12, 1, 23, 59, 59)), reason: 'أوّل الشهر ⇒ آخر يومٍ قبله');
    });
  });
}

/// «2026-12-09 6:22 مساءً» (stampAr) ⇒ رقمٌ يُرتَّب به — أو -1 لما لا يُقرأ.
int _when(String s) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2}) (\d{1,2}):(\d{2}) (صباحاً|مساءً)$').firstMatch(s.trim());
  if (m == null) return -1;
  var h = int.parse(m[4]!) % 12;
  if (m[6] == 'مساءً') h += 12;
  return int.parse('${m[1]}${m[2]}${m[3]}') * 10000 + h * 100 + int.parse(m[5]!);
}
