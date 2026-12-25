import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/transfer_pay_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/settlements/settlements_screen.dart';
import 'package:rad_mysvcs/screens/settlements/transfer_pots.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/add_credit_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/pay_debt_sheet.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/transfer_pay.dart';
import 'package:rad_mysvcs/widgets/merged_section.dart';

import 'salary_due_test.dart' show dueJson;
import 'visual_perm/visual_perm_harness.dart';

/// «الحوالات» من «كل الشركات» (١١ ديسمبر — المالك: «شوف شنو تسوي الاكثر احترافي سوي»): صفّ شركةٍ معروضة **غير المفتوحة** يعرض
/// «استلمته» (كاش · زين كاش · ماستر · أخرى) في التسديد وإضافة الرصيد والتفعيل حين يعلنها خادم **شركته** وحده
/// (`routed_writes` في GET /api/v2/transfer-pay بمفتاحها ⇐ المفتاح `transfer_routed`):
///   • خادمٌ أقدم (بلا الحقل)، أو مفتاحٌ مطفأ، أو صفحةٌ بلا حوالات، أو رفضٌ ⇒ لا اختيار ولا `paid_via` — كاشٌ كما كان حرفاً، ولو كانت
///     «الحوالات» مفتوحةً للشركة المفتوحة (إعدادها لا يتسرّب لمال غيرها، ولا أسماؤها، ولا اختيارها المسبق برقم المشترك).
///   • صفّ المفتوحة بمفتاحها كما كان (إعدادها هي بلا طلبٍ موجَّه)، والشركات المُضافة لا تُسأل أصلاً.
///   • «رصيد الحوالات» في «تسوية الحساب» لشركةٍ معروضة: للعرض — لا سحب ولا إلغاء ولا كشوف (كلّها من صفحتها) بسطرٍ يقول ذلك.
const _kOpen = 'c0000000000a1';
const _kEl = 'c0000000000e1';
const _kSas = 'c0000000000b1';
const _kKit = 'c0000000000d1';
const _ref = 'r_AbCdEfGhIjKlMnOpQrStUv';
const _quote = 'r_QuOtEqUoTeQuOtEqUoTeQu';
const _tp = '/api/v2/transfer-pay';
const _pots = '/api/v2/transfer-pots';
const _potsNote = 'السحب للصندوق وكشف الحوالات من صفحة الشركة — افتح الشركة وحدها.';

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

Map<String, Object?> _potsOf(String label, int balance, {bool canWithdraw = true}) => {
      'available': true,
      'pots': [
        {'key': 'zaincash', 'via': 'zaincash', 'name': null, 'label': 'زين كاش', 'received': balance + 50000, 'withdrawn': 50000, 'balance': balance, 'count': 5},
        {'key': 'other:$label', 'via': 'other', 'name': label, 'label': label, 'received': 25000, 'withdrawn': 0, 'balance': 25000, 'count': 1},
      ],
      'total': balance + 25000,
      'withdrawals': [
        {'id': 7, 'via': 'zaincash', 'name': null, 'label': 'زين كاش', 'amount': 50000, 'kind': 'withdraw', 'ref_id': null, 'voided': false, 'note': null, 'created_at': '2026-12-10 18:10:00'},
      ],
      'can_withdraw': canWithdraw,
    };

/// خادمٌ لأربع شركات: المفتوحة (بلا مفتاح أو بمفتاحها)، ونبتل (ساس)، وايرث لنك، والوطني (شركةٌ مُضافة). يحفظ كلّ طلبٍ بمفتاحه،
/// وكلّ كتابةٍ بجسمها ومرجعها.
class _Srv implements HttpClientAdapter {
  final asked = <String>[];

  /// كلّ كتابة: (المسار، المفتاح أو null للمفتوحة، الجسم، مرجع النافذة).
  final writes = <(String, String?, Map<String, dynamic>, String?)>[];

  /// «الحوالات» للشركة المفتوحة (طلبٌ بلا مفتاح) وأسماؤها.
  bool openOn = true;

  /// ما يجيب به خادم كلّ شركةٍ بمفتاحها عن GET /api/v2/transfer-pay — غياب المفتاح = 409 (غير موجَّه: خادمٌ أقدم).
  final Map<String, Map<String, Object?>> info = {
    _kSas: {'available': true, 'methods': ['cash', 'zaincash', 'master', 'other'], 'names': ['حوالة نبتل'], 'routed_writes': true},
    _kEl: {'available': true, 'methods': ['cash', 'zaincash', 'master', 'other'], 'names': ['حوالة ايرث'], 'routed_writes': true},
  };

  /// رصيد حوالات كلّ شركةٍ بمفتاحها — غياب المفتاح = 409.
  final Map<String, Map<String, Object?>> pots = {
    _kSas: _potsOf('حوالة نبتل', 125000),
    _kEl: _potsOf('حوالة ايرث', 40000),
  };

  /// تأخيرٌ (بوقت الاختبار) لجواب القراءة الموجَّهة.
  Duration infoDelay = Duration.zero;

  /// «رواتب مستحقّة» لكلّ شركةٍ بمفتاحها ('-' = المفتوحة) — غياب المفتاح = بلا بطاقة.
  final Map<String, Map<String, dynamic>> due = {};

  int count(String path, String? key) => asked.where((a) => a == 'GET $path ${key ?? '-'}').length;

  List<(String, String?, Map<String, dynamic>, String?)> writesTo(String part) => [
        for (final w in writes)
          if (w.$1.endsWith(part)) w,
      ];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    final path = o.uri.path;
    final m = o.method.toUpperCase();
    final get = m == 'GET';
    asked.add('$m $path ${key ?? '-'}');
    final h = key == null ? const <String, List<String>>{} : {'x-company-key': [key]};
    if (!get) writes.add((path, key, o.data is Map ? Map<String, dynamic>.from(o.data as Map) : <String, dynamic>{}, o.headers['x-company-ref'] as String?));

    // ── «الحوالات»: إعداد الصفحة ──
    if (path == _tp && get) {
      if (key == null) {
        return _json(200, {'success': true, 'data': {'available': openOn, 'methods': ['cash', 'zaincash', 'master', 'other'], 'names': openOn ? ['حوالة المفتوحة'] : <String>[]}});
      }
      if (infoDelay > Duration.zero) await Future<void>.delayed(infoDelay);
      final d = info[key];
      if (d == null) return _json(409, {'success': false, 'code': 'COMPANY_ROUTE_NOT_ALLOWED', 'message': 'هذه الصفحة لا تعمل بعد من «كل الشركات»'}, headers: h);
      return _json(200, {'success': true, 'data': d}, headers: h);
    }
    // ── «الحوالات»: الأرصدة ──
    if (path == _pots && get) {
      if (key == null) return _json(200, {'success': true, 'data': _potsOf('حوالة المفتوحة', 300000)});
      final d = pots[key];
      if (d == null) return _json(409, {'success': false, 'code': 'COMPANY_ROUTE_NOT_ALLOWED', 'message': 'هذه الصفحة لا تعمل بعد من «كل الشركات»'}, headers: h);
      return _json(200, {'success': true, 'data': d}, headers: h);
    }
    if (path.startsWith('$_pots/')) return _json(200, {'success': true, 'data': {'covers': <String, Object>{}, 'rows': <String, Object>{}, 'items': <Object>[]}}, headers: h);
    // ── نافذة المشترك (تسكّ مرجعها للطلب الموجَّه) ──
    final subM = RegExp(r'^/api/v2/subscribers/(\d+)$').firstMatch(path);
    if (subM != null && get) {
      return _json(200, {'success': true, 'data': {'idx': subM.group(1), 'username': 'hussein77@najaf', 'notes': '-35000'}},
          headers: {...h, if (key != null) 'x-company-ref': [_ref]});
    }
    if (path.endsWith('/activation-data') && get) {
      return _json(200, {
        'success': true,
        'data': {
          'idx': '3', 'username': 'hussein77@najaf', 'firstname': 'حسين', 'lastname': 'عبد الأمير', 'user_price': 35000,
          'price_after_discount': 35000, 'base_price': 35000, 'profile_name': 'Plus', 'profile_id': 7, 'profile_duration': null,
          'current_balance': -35000, if (key == _kEl) 'provider': 'earthlink',
          if (key == _kEl) 'activation_methods': {'credit': true, 'deposit': true, 'card': true},
          'cards': {'enabled': false, 'profile_id': 7, 'profile_name': 'Plus', 'available': null},
          'packages': [
            {'id': 7, 'name': 'Plus', 'price': 35000, 'cost': 30000},
          ],
        },
      }, headers: {...h, if (key != null) 'x-company-ref': [_quote]});
    }
    if (path == '/api/v2/el/deposit-password') {
      return _json(200, {'success': true, 'data': {'saved': true, 'can_manage': true, 'updated_at': '2026-11-01 10:00:00'}}, headers: h);
    }
    if (!get && (path.endsWith('/pay-debt') || path.endsWith('/add-credit') || path.endsWith('/activate'))) {
      return _json(200, {
        'success': true,
        'message': 'تم',
        'data': {
          'new_balance': 0, 'remaining_debt': 0, 'credit': 0, 'amount_paid': 35000,
          'updated': {'idx': '3', 'username': 'hussein77@najaf', 'expiration': '2027-01-10 00:00:00', 'remaining_days': 30, 'notes': '0'},
        },
      }, headers: h);
    }
    // ── «تسوية الحساب» ──
    if (path == '/api/v2/settlements/current') {
      return _json(200, {
        'success': true,
        'data': {
          'started': true, 'head': null, 'period': {'start_at': '2026-12-01T00:00:00Z'},
          'totals': {
            'opening_balance': 0, 'cash_activations': {'count': 2, 'amount': 70000}, 'debt_payments': {'count': 0, 'amount': 0},
            'cash_in': 70000, 'expenses': {'count': 0, 'amount': 0}, 'new_debts': {'count': 0, 'amount': 0}, 'expected_amount': 70000,
          },
          'collectors': <Object>[], 'can_settle': true, 'can_void': true, if (key != null) 'routed_writes': false,
        },
      }, headers: h);
    }
    if (path == '/api/v2/settlements/movements') return _json(200, {'success': true, 'data': {'items': <Object>[], 'has_more': false}}, headers: h);
    if (path == '/api/v2/settlements') return _json(200, {'success': true, 'data': {'items': <Object>[], 'total': 0}}, headers: h);
    if (path == '/api/v2/employee-ledger/salary-due' && get) {
      final d = due[key ?? '-'];
      return _json(200, d == null ? {'success': false} : {'success': true, 'data': d}, headers: h);
    }
    return _json(404, {'success': false, 'message': 'غير موجود'}, headers: h);
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _companies() => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0},
        {'key': _kEl, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'u1', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'currency': 'IQD', 'color_index': 3},
        {'key': _kSas, 'code': 'nbtel', 'username': 'u2', 'name': 'نبتل', 'status': 'ok', 'admin_id': 'nbtel:7096', 'ns': 'n', 'currency': 'IQD', 'color_index': 1},
        {'key': _kKit, 'code': 'watani', 'provider': 'kit', 'username': 'u6', 'name': 'الوطني', 'status': 'ok', 'admin_id': 'watani:9', 'ns': 'w', 'currency': 'IQD', 'color_index': 6},
      ],
    };

/// مشتركٌ عليه دين 35,000 — برقمه «3» في كلّ شركة (الرقم يتكرّر بين الشركات عمداً).
Subscriber _sub([String? key]) {
  final s = Subscriber.fromJson({
    'idx': '3',
    'username': 'hussein77@najaf',
    'firstname': 'حسين',
    'lastname': 'عبد الأمير',
    'profile_name': 'Plus',
    'expiration': '2026-11-29 18:00:00',
    'remaining_days': -12,
    'notes': '-35000',
  });
  return key == null ? s : s.withCompany(key);
}

void main() {
  setUpAll(visualSetUpAll);
  late _Srv srv;
  final origToken = AccountApi.tokenSource;
  final origOnWrite = CompanyRoute.onWrite;

  Future<void> up(WidgetTester t, {String? focus}) async {
    await visualSetUp(s1bSasOwner);
    srv = _Srv();
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    TransferPay.reset();
    CompanyRefs.reset();
    MergedMode.reset();
    MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
    expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    MergedMode.focus.value = focus;
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
    AccountApi.tokenSource = origToken;
    CompanyRoute.onWrite = origOnWrite;
    TransferPay.reset();
    CompanyRefs.reset();
    MergedMode.reset();
    await visualTearDown();
  }

  Future<void> settleReal(WidgetTester t, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester t, Future<void> Function(BuildContext c) show, {double w = 390, double s = 1.0}) async {
    await pumpVisual(
      t,
      VisualDevice('', Size(w, 1500), 1),
      home: (c) => Scaffold(body: Center(child: TextButton(onPressed: () => show(c), child: const Text('افتح')))),
      wrap: (child) => Builder(
        builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(s)), child: child),
      ),
    );
    await settleReal(t, 3);
    await t.tap(find.text('افتح'));
    await settleReal(t, 12);
  }

  Future<void> tapKey(WidgetTester t, String key) async {
    final f = find.byKey(ValueKey(key));
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settleReal(t, 4);
  }

  Future<void> tapText(WidgetTester t, String text) async {
    final f = find.text(text).last;
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settleReal(t, 8);
  }

  /// لقطةٌ للنظر (حين يُطلب: MERGED_SHOTS=<مجلّد>) — لا أثر لها على الاختبار.
  Future<void> snap(WidgetTester t, String name) async {
    final out = Platform.environment['MERGED_SHOTS'];
    if (out == null || out.isEmpty) return;
    final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
    final png = await t.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    File('$out/$name.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(png!, flush: true);
  }

  /// لا نصٌّ مقصوصٌ داخل [scope].
  void noClipIn(Finder scope, String where) {
    for (final e in find.descendant(of: scope, matching: find.byType(RichText)).evaluate()) {
      final ro = e.renderObject;
      if (ro is RenderParagraph && ro.didExceedMaxLines) fail('«${ro.text.toPlainText()}» مقصوص $where');
    }
  }

  final picker = find.byKey(const ValueKey('paid-via-picker'));

  testWidgets('١ إعلان كلّ شركةٍ لها وحدها: الطلب بمفتاحها، و«استلمته» حين يعلنها خادمها صراحةً — وطلبٌ واحد جارٍ ودقيقةٌ بلا إلحاح', (t) async {
    await up(t);
    expect(TransferPay.onFor(_kSas), isFalse, reason: 'لم يُسأل بعد ⇒ مطفأ');
    // طلبان متزامنان ⇒ طلبٌ واحد
    final tick0 = TransferPay.companyTick.value;
    await t.runAsync(() => Future.wait([TransferPay.refreshCompany(_kSas), TransferPay.refreshCompany(_kSas)]));
    expect(srv.count(_tp, _kSas), 1, reason: '${srv.asked}');
    expect(TransferPay.companyTick.value, greaterThan(tick0), reason: 'وصول الجواب يُعلَن (الشيت المفتوح يُبنى من جديد)');
    expect(srv.count(_tp, null), 0, reason: 'لا طلب للمفتوحة عن شركةٍ أخرى');
    expect(TransferPay.onFor(_kSas), isTrue);
    expect(TransferPay.namesFor(_kSas), ['حوالة نبتل']);
    expect(TransferPay.onFor(_kEl), isFalse, reason: 'إعلان نبتل لا يفتح ايرث لنك');
    expect(TransferPay.available.value, isFalse, reason: 'ولا يفتح المفتوحة');
    // خلال الدقيقة: لا طلب ثانٍ — وبالإجبار طلب
    await t.runAsync(() => TransferPay.refreshCompany(_kSas));
    expect(srv.count(_tp, _kSas), 1);
    await t.runAsync(() => TransferPay.refreshCompany(_kSas, force: true));
    expect(srv.count(_tp, _kSas), 2);

    // ما لا يُعلن ⇒ مطفأ: المفتاح مطفأ · خادمٌ أقدم بلا الحقل · صفحةٌ بلا حوالات · رفض
    for (final (label, d) in <(String, Map<String, Object?>?)>[
      ('المفتاح مطفأ', {'available': true, 'names': ['س'], 'routed_writes': false}),
      ('خادمٌ أقدم بلا الحقل', {'available': true, 'names': ['س']}),
      ('صفحةٌ بلا حوالات', {'available': false, 'names': <String>[], 'routed_writes': true}),
      ('الحقل ليس منطقيّاً', {'available': true, 'names': ['س'], 'routed_writes': 'true'}),
    ]) {
      srv.info[_kEl] = d!;
      await t.runAsync(() => TransferPay.refreshCompany(_kEl, force: true));
      expect(TransferPay.onFor(_kEl), isFalse, reason: label);
      expect(TransferPay.namesFor(_kEl), isEmpty, reason: '$label: لا أسماء لما لا يُعرض');
    }
    // أُعلن ثمّ رُفضت القراءة ⇒ يبقى ما كان (تعذّرٌ لا يطفئ ولا يفتح)
    srv.info[_kEl] = {'available': true, 'names': ['حوالة ايرث'], 'routed_writes': true};
    await t.runAsync(() => TransferPay.refreshCompany(_kEl, force: true));
    expect(TransferPay.onFor(_kEl), isTrue);
    srv.info.remove(_kEl);
    await t.runAsync(() => TransferPay.refreshCompany(_kEl, force: true));
    expect(TransferPay.onFor(_kEl), isTrue, reason: 'تعذّرٌ يُبقي ما كان');

    // لا يُسأل أصلاً: شركةٌ مُضافة · مفتاحٌ لا يُعرف · مفتاحٌ غير صالح
    final before = srv.asked.length;
    await t.runAsync(() => TransferPay.refreshCompany(_kKit, force: true));
    await t.runAsync(() => TransferPay.refreshCompany('c0123456789ab', force: true));
    await t.runAsync(() => TransferPay.refreshCompany('not-a-key', force: true));
    expect(srv.asked.length, before, reason: '${srv.asked.skip(before)}');
    expect(TransferPay.routable(_kKit), isFalse);
    expect(await t.runAsync(() => TransferPayApi.info(companyKey: 'not-a-key')), isNull, reason: 'مفتاحٌ غير صالح لا يُرسل (كان يذهب للمفتوحة)');
    expect(await t.runAsync(() => TransferPayApi.pots(companyKey: 'not-a-key')), isNull);
    expect(srv.asked.length, before);

    // جلسةٌ جديدة: لا يرث أحدٌ إعلان سابقه
    final tick = TransferPay.companyTick.value;
    TransferPay.reset();
    expect(TransferPay.onFor(_kSas), isFalse);
    expect(TransferPay.onFor(_kEl), isFalse);
    expect(TransferPay.companyTick.value, isNot(tick));
    // جوابٌ بدأ قبل الجلسة الجديدة لا يُكتب عليها — وسؤالها هي بعده يعمل
    srv.info[_kEl] = {'available': true, 'names': ['حوالة ايرث'], 'routed_writes': true};
    srv.infoDelay = const Duration(milliseconds: 250);
    await t.runAsync(() async {
      final f = TransferPay.refreshCompany(_kEl, force: true);
      TransferPay.reset();
      await f;
    });
    expect(TransferPay.onFor(_kEl), isFalse, reason: 'ردّ الجلسة السابقة لا يُكتب');
    srv.infoDelay = Duration.zero;
    await t.runAsync(() => TransferPay.refreshCompany(_kEl));
    expect(TransferPay.onFor(_kEl), isTrue);
    await down(t);
  });

  testWidgets('٢ التسديد لصفّ شركةٍ غير المفتوحة: «استلمته» بإعلان خادمها وأسمائها — زين كاش ⇒ paid_via بمفتاحها ومرجع نافذتها', (t) async {
    await up(t);
    await open(t, (c) => showPayDebtSheet(c, _sub(_kSas)), w: 320, s: 1.2);
    expect(srv.count(_tp, _kSas), 1, reason: 'سُئل خادم نبتل بمفتاحها: ${srv.asked}');
    expect(picker, findsOneWidget);
    noClipIn(picker, '«استلمته» @320 ×1.2');
    await snap(t, 'mtw_pay_routed_320');
    // «أخرى»: أسماء نبتل لا أسماء المفتوحة
    await tapKey(t, 'paid-via-other');
    expect(find.text('حوالة نبتل'), findsOneWidget);
    expect(find.text('حوالة المفتوحة'), findsNothing, reason: 'أسماء المفتوحة لا تُعرض على مال غيرها');
    await tapKey(t, 'paid-via-zaincash');
    await tapText(t, 'كامل الدين');
    await tapText(t, 'تسديد الآن');
    final w = srv.writesTo('/pay-debt');
    expect(w.length, 1, reason: '${srv.writes}');
    expect((w.single.$2, w.single.$4), (_kSas, _ref), reason: 'بمفتاحها ومرجع نافذتها');
    expect(w.single.$3['paid_via'], 'zaincash');
    expect(w.single.$3.containsKey('paid_via_name'), isFalse);
    await down(t);
  });

  for (final (label, d) in <(String, Map<String, Object?>?)>[
    ('المفتاح مطفأ', {'available': true, 'names': ['س'], 'routed_writes': false}),
    ('خادمٌ أقدم بلا الحقل', {'available': true, 'names': ['س']}),
    ('صفحةٌ بلا حوالات', {'available': false, 'names': <String>[], 'routed_writes': true}),
    ('القراءة مرفوضة', null),
  ]) {
    testWidgets('٣ ($label) لا إعلان ⇒ لا «استلمته» ولا paid_via — ولو كانت «الحوالات» مفتوحةً للشركة المفتوحة', (t) async {
      await up(t);
      if (d == null) {
        srv.info.remove(_kSas);
      } else {
        srv.info[_kSas] = d;
      }
      // إعداد المفتوحة مفتوحٌ ومعروف — لا يتسرّب لصفّ غيرها
      await t.runAsync(() => TransferPay.refresh(force: true));
      expect(TransferPay.available.value, isTrue);
      // وطلبُ مشتركها حوّل بزين كاش: اختياره المسبق لا يُرسل ما لم يعلن خادمها
      TransferPay.hint('3', PaidVia.zaincash, companyKey: _kSas);
      await open(t, (c) => showPayDebtSheet(c, _sub(_kSas)));
      expect(srv.count(_tp, _kSas), 1, reason: '${srv.asked}');
      expect(picker, findsNothing);
      await tapText(t, 'كامل الدين');
      await tapText(t, 'تسديد الآن');
      final w = srv.writesTo('/pay-debt');
      expect(w.length, 1, reason: '${srv.writes}');
      expect(w.single.$2, _kSas);
      expect(w.single.$3.containsKey('paid_via'), isFalse, reason: 'كاشٌ كما كان حرفاً: ${w.single.$3}');
      await down(t);
    });
  }

  testWidgets('٤ صفّ المفتوحة بمفتاحها كما كان: إعدادها هي بلا طلبٍ موجَّه — ومطفأً لها لا يفتحه إعلان غيرها', (t) async {
    await up(t);
    await open(t, (c) => showPayDebtSheet(c, _sub(_kOpen)));
    expect(srv.count(_tp, _kOpen), 0, reason: 'لا طلب موجَّه للمفتوحة: ${srv.asked}');
    expect(srv.count(_tp, null), 1);
    expect(picker, findsOneWidget);
    await tapKey(t, 'paid-via-other');
    expect(find.text('حوالة المفتوحة'), findsOneWidget);
    await tapKey(t, 'paid-via-master');
    await tapText(t, 'كامل الدين');
    await tapText(t, 'تسديد الآن');
    final w = srv.writesTo('/pay-debt');
    expect((w.single.$2, w.single.$3['paid_via']), (_kOpen, 'master'));
    await down(t);

    // «الحوالات» مطفأةٌ للمفتوحة، ونبتل أعلنتها ⇒ صفّ المفتوحة بلا «استلمته»
    await up(t);
    srv.openOn = false;
    await t.runAsync(() => TransferPay.refreshCompany(_kSas));
    expect(TransferPay.onFor(_kSas), isTrue);
    await open(t, (c) => showPayDebtSheet(c, _sub(_kOpen)));
    expect(picker, findsNothing, reason: 'إعلان نبتل لا يفتح المفتوحة');
    // وصفٌّ بلا مفتاح (المفتوحة) كذلك
    await down(t);
    await up(t);
    srv.openOn = false;
    await t.runAsync(() => TransferPay.refreshCompany(_kSas));
    await open(t, (c) => showPayDebtSheet(c, _sub()));
    expect(picker, findsNothing);
    await down(t);
    // والعكس: إعلان نبتل لصفّها لا يتوقّف على إعداد المفتوحة
    await up(t);
    srv.openOn = false;
    await open(t, (c) => showPayDebtSheet(c, _sub(_kSas)));
    expect(TransferPay.available.value, isFalse);
    expect(picker, findsOneWidget, reason: 'خادم شركتها يحكم لها: ${srv.asked}');
    await down(t);
  });

  testWidgets('٥ شركةٌ مُضافة: لا تُسأل أصلاً، ولا «استلمته»', (t) async {
    await up(t);
    await t.runAsync(() => TransferPay.refresh(force: true));
    await open(t, (c) => showPayDebtSheet(c, _sub(_kKit)));
    expect(srv.count(_tp, _kKit), 0, reason: '${srv.asked}');
    expect(picker, findsNothing);
    await down(t);
  });

  testWidgets('٦ الاختيار المسبق بمفتاح شركته: رقم المشترك نفسه في شركةٍ أخرى لا يرثه', (t) async {
    await up(t);
    // طلب المفتوحة (بلا مفتاح) حوّل بماستر لمشتركها «3»
    TransferPay.hint('3', PaidVia.master);
    expect(TransferPay.initialFor('3'), PaidVia.master);
    expect(TransferPay.initialFor('3', companyKey: _kSas), PaidVia.cash, reason: '«3» في نبتل مشتركٌ آخر');
    await open(t, (c) => showPayDebtSheet(c, _sub(_kSas)));
    expect(picker, findsOneWidget);
    await tapText(t, 'كامل الدين');
    await tapText(t, 'تسديد الآن');
    expect(srv.writesTo('/pay-debt').single.$3.containsKey('paid_via'), isFalse, reason: 'كاشٌ — لا ماستر مشترك المفتوحة');
    await down(t);

    // طلب نبتل حوّل بزين كاش لمشتركها «3» ⇒ مسبقاً في صفّها هي، لا في ايرث لنك ولا المفتوحة
    await up(t);
    TransferPay.hint('3', PaidVia.zaincash, companyKey: _kSas);
    expect(TransferPay.initialFor('3'), PaidVia.cash);
    expect(TransferPay.initialFor('3', companyKey: _kEl), PaidVia.cash);
    await open(t, (c) => showPayDebtSheet(c, _sub(_kSas)));
    await tapText(t, 'كامل الدين');
    await tapText(t, 'تسديد الآن');
    expect(srv.writesTo('/pay-debt').single.$3['paid_via'], 'zaincash');
    TransferPay.clearHint('3', companyKey: _kSas);
    expect(TransferPay.initialFor('3', companyKey: _kSas), PaidVia.cash);
    await down(t);

    // صفّ المفتوحة بمفتاحها يأخذ اختيارها المسبق كما كان
    await up(t);
    TransferPay.hint('3', PaidVia.master);
    await open(t, (c) => showPayDebtSheet(c, _sub(_kOpen)));
    await tapText(t, 'كامل الدين');
    await tapText(t, 'تسديد الآن');
    expect(srv.writesTo('/pay-debt').single.$3['paid_via'], 'master');
    await down(t);
  });

  testWidgets('٧ إضافة رصيد لصفّ ايرث لنك: «استلمت المبلغ» بـ«أخرى» من أسمائها ⇒ الطريقة واسمها بمفتاحها؛ والتعويض بلا شيء', (t) async {
    await up(t);
    await t.runAsync(() => TransferPay.refresh(force: true));
    await open(t, (c) => showAddCreditSheet(c, _sub(_kEl), initialAmount: 10000));
    expect(srv.count(_tp, _kEl), 1, reason: '${srv.asked}');
    expect(find.text('استلمت المبلغ'), findsOneWidget, reason: 'وصول إعلان خادمها يعيد البناء بلا لمس');
    await tapText(t, 'استلمت المبلغ');
    expect(picker, findsOneWidget);
    await tapKey(t, 'paid-via-other');
    expect(find.text('حوالة المفتوحة'), findsNothing);
    await tapText(t, 'حوالة ايرث');
    await tapText(t, 'إضافة رصيد');
    await tapText(t, 'تأكيد');
    final w = srv.writesTo('/add-credit');
    expect(w.length, 1, reason: '${srv.writes}');
    expect((w.single.$2, w.single.$4), (_kEl, _ref));
    expect((w.single.$3['paid_via'], w.single.$3['paid_via_name']), ('other', 'حوالة ايرث'));
    await down(t);

    // لا إعلان ⇒ «استلمت نقداً» بلا «استلمته»
    await up(t);
    srv.info[_kEl] = {'available': true, 'names': ['حوالة ايرث'], 'routed_writes': false};
    // وطلبُ مشتركها حوّل بزين كاش: اختياره المسبق لا يُرسل ما لم يعلن خادمها
    TransferPay.hint('3', PaidVia.zaincash, companyKey: _kEl);
    await open(t, (c) => showAddCreditSheet(c, _sub(_kEl), initialAmount: 10000));
    expect(find.text('استلمت المبلغ'), findsNothing);
    await tapText(t, 'استلمت نقداً');
    expect(picker, findsNothing);
    await tapText(t, 'إضافة رصيد');
    await tapText(t, 'تأكيد');
    expect(srv.writesTo('/add-credit').single.$3.containsKey('paid_via'), isFalse);
    await down(t);

    // طلب المفتوحة حوّل بماستر لمشتركها «3» ⇒ «3» ايرث لنك لا يرثه: «استلمته» على كاش
    await up(t);
    TransferPay.hint('3', PaidVia.master);
    await open(t, (c) => showAddCreditSheet(c, _sub(_kEl), initialAmount: 10000));
    await tapText(t, 'استلمت المبلغ');
    expect(picker, findsOneWidget);
    await tapText(t, 'إضافة رصيد');
    await tapText(t, 'تأكيد');
    expect(srv.writesTo('/add-credit').single.$3.containsKey('paid_via'), isFalse, reason: '${srv.writes}');
    await down(t);
  });

  testWidgets('٨ التفعيل لصفّ شركةٍ غير المفتوحة: النقديّ بماستر ⇒ paid_via بمفتاحها ومرجع عرضها؛ و«دين» بلا «استلمته»', (t) async {
    await up(t);
    await open(t, (c) => showActivateSheet(c, _sub(_kSas)), w: 320, s: 1.2);
    expect(srv.count(_tp, _kSas), 1, reason: '${srv.asked}');
    await tapText(t, 'نقدي');
    expect(picker, findsOneWidget);
    noClipIn(picker, '«استلمته» بالتفعيل @320 ×1.2');
    await snap(t, 'mtw_activate_routed_320');
    await tapKey(t, 'paid-via-other');
    expect(find.text('حوالة نبتل'), findsOneWidget);
    expect(find.text('حوالة المفتوحة'), findsNothing, reason: 'أسماء المفتوحة لا تُعرض على مال غيرها');
    await tapKey(t, 'paid-via-master');
    await tapText(t, 'دين');
    expect(picker, findsNothing, reason: 'الآجل لا مال فيه');
    await tapText(t, 'نقدي');
    expect(picker, findsOneWidget);
    await tapText(t, 'تجديد الآن');
    final w = srv.writesTo('/activate');
    expect(w.length, 1, reason: '${srv.writes}');
    expect((w.single.$2, w.single.$4), (_kSas, _quote), reason: 'بمفتاحها ومرجع عرضها');
    expect(w.single.$3['paid_via'], 'master');
    await down(t);

    // لا إعلان ⇒ النقديّ بلا «استلمته» ولا paid_via
    await up(t);
    srv.info.remove(_kSas);
    await t.runAsync(() => TransferPay.refresh(force: true));
    TransferPay.hint('3', PaidVia.zaincash, companyKey: _kSas);
    await open(t, (c) => showActivateSheet(c, _sub(_kSas)));
    await tapText(t, 'نقدي');
    expect(picker, findsNothing);
    await tapText(t, 'تجديد الآن');
    expect(srv.writesTo('/activate').single.$3.containsKey('paid_via'), isFalse);
    await down(t);

    // طلب المفتوحة حوّل بزين كاش لمشتركها «3» ⇒ «3» نبتل لا يرثه: النقديّ على كاش
    await up(t);
    TransferPay.hint('3', PaidVia.zaincash);
    await open(t, (c) => showActivateSheet(c, _sub(_kSas)));
    await tapText(t, 'نقدي');
    expect(picker, findsOneWidget);
    await tapText(t, 'تجديد الآن');
    expect(srv.writesTo('/activate').single.$3.containsKey('paid_via'), isFalse, reason: '${srv.writes}');
    await down(t);
  });

  testWidgets('٩ الإعلان يصل والشيت مفتوح: «استلمته» تظهر عند وصوله — وقبله كاشٌ بلا اختيار', (t) async {
    await up(t);
    srv.infoDelay = const Duration(seconds: 3);
    await open(t, (c) => showPayDebtSheet(c, _sub(_kSas)));
    expect(picker, findsNothing, reason: 'الجواب لم يصل بعد');
    await t.pump(const Duration(seconds: 3));
    await settleReal(t, 6);
    expect(picker, findsOneWidget, reason: '${srv.asked}');
    await down(t);

    // والتفعيل: «نقدي» مختارٌ والجواب لم يصل ⇒ «استلمته» تظهر عند وصوله بلا لمس
    await up(t);
    await t.runAsync(() => TransferPay.refresh(force: true));
    srv.infoDelay = const Duration(seconds: 6);
    await open(t, (c) => showActivateSheet(c, _sub(_kSas)));
    await tapText(t, 'نقدي');
    expect(picker, findsNothing, reason: 'الجواب لم يصل بعد');
    await t.pump(const Duration(seconds: 6));
    await settleReal(t, 6);
    expect(picker, findsOneWidget, reason: '${srv.asked}');
    await down(t);
  });

  testWidgets('١٠ بطاقة «رصيد الحوالات» للعرض: لا سحب ولا «عرض الحوالات» ولا إلغاء ولا «لمن السحب» — والسبب بسطرٍ ظاهر بلا قصّ', (t) async {
    await up(t);
    final d = TransferPotsData.fromJson(Map<String, dynamic>.from(_potsOf('حوالة نبتل', 125000)));
    final dRo = TransferPotsData.fromJson(Map<String, dynamic>.from(_potsOf('حوالة نبتل', 125000, canWithdraw: false)));
    var withdrawTaps = 0;
    await pumpVisual(
      t,
      const VisualDevice('', Size(320, 1400), 1),
      home: (_) => Scaffold(
        body: SingleChildScrollView(
          child: Column(children: [
            TransferPotsCard(key: const ValueKey('ro'), data: dRo, viewOnlyNote: _potsNote, onWithdraw: (_) => withdrawTaps++, onVoid: (_) => withdrawTaps++),
            TransferPotsCard(key: const ValueKey('ro2'), data: d, viewOnlyNote: _potsNote, onWithdraw: (_) => withdrawTaps++, onVoid: (_) => withdrawTaps++),
            TransferPotsCard(key: const ValueKey('rw'), data: d, onWithdraw: (_) => withdrawTaps++, onVoid: (_) => withdrawTaps++),
          ]),
        ),
      ),
      wrap: (child) => Builder(
        builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: const TextScaler.linear(1.2)), child: child),
      ),
    );
    await settleReal(t, 3);
    final ro = find.byKey(const ValueKey('ro'));
    final rw = find.byKey(const ValueKey('rw'));
    Finder inRo(String key) => find.descendant(of: ro, matching: find.byKey(ValueKey(key)));
    Finder inRw(String key) => find.descendant(of: rw, matching: find.byKey(ValueKey(key)));
    expect(find.descendant(of: ro, matching: find.text(_potsNote)), findsOneWidget);
    expect(inRo('transfer-pots-owner-only'), findsNothing, reason: 'سطرٌ واحد للسبب');
    expect(inRo('transfer-withdraw-zaincash'), findsNothing);
    expect(inRo('transfer-pot-list-zaincash'), findsNothing);
    expect(inRo('transfer-pots-total'), findsOneWidget, reason: 'الأرصدة ومجموعها ظاهرة');
    // وردٌّ يقول can_withdraw=true لا يفتح شيئاً في بطاقة العرض
    final ro2 = find.byKey(const ValueKey('ro2'));
    expect(find.descendant(of: ro2, matching: find.byKey(const ValueKey('transfer-withdraw-zaincash'))), findsNothing);
    expect(find.descendant(of: ro2, matching: find.byKey(const ValueKey('transfer-pot-list-zaincash'))), findsNothing);
    await t.tap(find.descendant(of: ro2, matching: find.byKey(const ValueKey('transfer-pots-log-toggle'))));
    await settleReal(t, 4);
    expect(find.descendant(of: ro2, matching: find.byKey(const ValueKey('transfer-void-7'))), findsNothing);
    expect(srv.asked.where((a) => a.contains('/covers')), isEmpty, reason: '${srv.asked}');
    noClipIn(ro, 'بطاقة العرض @320 ×1.2');
    // «آخر السحوبات» تُفتح بما في الردّ — بلا إلغاء وبلا طلب «لمن السحب»
    final before = srv.asked.length;
    await t.tap(inRo('transfer-pots-log-toggle'));
    await settleReal(t, 4);
    expect(inRo('transfer-withdrawal-7'), findsOneWidget);
    expect(inRo('transfer-void-7'), findsNothing);
    expect(srv.asked.skip(before).where((a) => a.contains('/covers')), isEmpty, reason: '${srv.asked.skip(before)}');
    await snap(t, 'mtw_pots_view_only_320');
    // البطاقة العاديّة كما كانت: السحب والكشف، و«لمن السحب» يُطلب عند فتح السحوبات
    expect(inRw('transfer-withdraw-zaincash'), findsOneWidget);
    expect(inRw('transfer-pot-list-zaincash'), findsOneWidget);
    expect(find.descendant(of: rw, matching: find.text(_potsNote)), findsNothing);
    await t.ensureVisible(inRw('transfer-pots-log-toggle'));
    await t.tap(inRw('transfer-pots-log-toggle'));
    await settleReal(t, 4);
    expect(srv.asked.skip(before).where((a) => a.contains('/covers')), isNotEmpty);
    expect(inRw('transfer-void-7'), findsOneWidget);
    expect(withdrawTaps, 0);
    await down(t);
  });

  testWidgets('١١ «تسوية الحساب» بمكانها: رصيد حوالات الشركة المعروضة بمفتاحها للعرض — والمُضافة لا تُسأل، والمفتوحة كما كانت', (t) async {
    await up(t, focus: _kSas);
    const screen = MergedSection(prefixes: ['/api/v2/settlements'], child: SettlementsScreen());
    await pumpVisual(t, const VisualDevice('', Size(390, 2000), 1), home: (_) => screen);
    await settleReal(t);
    expect(t.takeException(), isNull);
    expect(srv.count(_pots, _kSas), 1, reason: '${srv.asked}');
    expect(srv.count(_pots, null), 0, reason: 'لا رصيد المفتوحة تحت اسم نبتل');
    final card = find.byKey(const ValueKey('transfer-pots-card'));
    expect(card, findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('حوالة نبتل')), findsOneWidget);
    expect(find.byKey(const ValueKey('transfer-pots-routed-note')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text(_potsNote)), findsOneWidget);
    expect(find.byKey(const ValueKey('transfer-withdraw-zaincash')), findsNothing);
    expect(find.byKey(const ValueKey('transfer-pot-list-zaincash')), findsNothing);
    expect(srv.asked.where((a) => a.contains('$_pots/')), isEmpty, reason: 'لا كشوف ولا «لمن السحب»: ${srv.asked}');
    expect(srv.writes, isEmpty);

    // ايرث لنك: رصيدها هي
    srv.asked.clear();
    MergedMode.focus.value = _kEl;
    await settleReal(t);
    expect(srv.count(_pots, _kEl), 1, reason: '${srv.asked}');
    expect(find.descendant(of: card, matching: find.text('حوالة ايرث')), findsOneWidget);
    expect(find.text('حوالة نبتل'), findsNothing, reason: 'لا رصيد شركةٍ تحت اسم غيرها');

    // شركةٌ مُضافة: لا تُسأل ولا بطاقة
    srv.asked.clear();
    MergedMode.focus.value = _kKit;
    await settleReal(t);
    expect(srv.asked.where((a) => a.contains(_pots)), isEmpty, reason: '${srv.asked}');
    expect(card, findsNothing);

    // «الكل» = المفتوحة: بطاقتها كما كانت (السحب والكشف)
    srv.asked.clear();
    MergedMode.focus.value = null;
    await settleReal(t);
    expect(srv.count(_pots, null), 1, reason: '${srv.asked}');
    expect(find.descendant(of: card, matching: find.text('حوالة المفتوحة')), findsOneWidget);
    expect(find.byKey(const ValueKey('transfer-withdraw-zaincash')), findsOneWidget);
    expect(find.byKey(const ValueKey('transfer-pots-routed-note')), findsNothing);

    // خادمٌ أقدم يرفض القراءة الموجَّهة ⇒ لا بطاقة (الشاشة كما كانت)
    srv.asked.clear();
    srv.pots.remove(_kSas);
    MergedMode.focus.value = _kSas;
    await settleReal(t);
    expect(srv.count(_pots, _kSas), 1, reason: '${srv.asked}');
    expect(card, findsNothing);
    expect(t.takeException(), isNull);
    await down(t);
  });

  // المالك (٢٥ ديسمبر) على المؤجَّل: «سويهن كلهن» — «رواتب مستحقّة» بصندوق الشركة المعروضة في «كل الشركات»، للعرض (الصرف من صفحتها)
  testWidgets('١٢ «تسوية الحساب» بمكانها: «رواتب مستحقّة» للشركة المعروضة بمفتاحها للعرض بلا «صرف» — والمفتوحة كما كانت بزرّها', (t) async {
    const duePath = '/api/v2/employee-ledger/salary-due';
    await up(t, focus: _kSas);
    srv.due[_kSas] = dueJson();
    srv.due['-'] = dueJson()..['count'] = 9;
    const screen = MergedSection(prefixes: ['/api/v2/settlements'], child: SettlementsScreen());
    await pumpVisual(t, const VisualDevice('', Size(390, 2400), 1), home: (_) => screen);
    await settleReal(t);
    expect(t.takeException(), isNull);
    expect(srv.count(duePath, _kSas), 1, reason: '${srv.asked}');
    expect(srv.count(duePath, null), 0, reason: 'لا مستحقّات المفتوحة تحت اسم نبتل');
    final card = find.byKey(const ValueKey('salary-due-card'));
    expect(card, findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('رواتب مستحقّة (2)')), findsOneWidget);
    expect(find.byKey(const ValueKey('salary-due-pay-7')), findsNothing, reason: 'للعرض: الصرف من صفحة الشركة');
    expect(find.descendant(of: card, matching: find.text('صرف')), findsNothing);
    expect(find.descendant(of: card, matching: find.text('صرف الرواتب من صفحة الشركة — افتح الشركة وحدها.')), findsOneWidget);
    expect(srv.writes, isEmpty);

    // شركةٌ بلا مستحقّ: لا بطاقة
    srv.asked.clear();
    MergedMode.focus.value = _kEl;
    await settleReal(t);
    expect(srv.count(duePath, _kEl), 1, reason: '${srv.asked}');
    expect(card, findsNothing);

    // «الكل» = المفتوحة: بطاقتها هي بزرّ «صرف» كما كانت
    srv.asked.clear();
    MergedMode.focus.value = null;
    await settleReal(t);
    expect(srv.count(duePath, null), 1, reason: '${srv.asked}');
    expect(find.descendant(of: card, matching: find.text('رواتب مستحقّة (9)')), findsOneWidget);
    expect(find.byKey(const ValueKey('salary-due-pay-7')), findsOneWidget);
    expect(t.takeException(), isNull);
    await down(t);
  });
}
