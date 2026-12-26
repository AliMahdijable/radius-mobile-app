import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/portal_services_api.dart' show ServiceImage;
import 'package:rad_mysvcs/api/portal_store_api.dart';
import 'package:rad_mysvcs/api/sales_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/screens/portal_settings/widgets/package_image.dart';
import 'package:rad_mysvcs/screens/sales/sales_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/transfer_pay.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «متجر الوكيل» من «كل الشركات» (١١ ديسمبر — الدفعة د؛ المالك: «بلش بيهن كلهن بالتسلسل، وكل ما تبلش بشغلة تأكد ودقق»):
///   • شركةٌ معروضة غير المفتوحة: تبويب «المتجر» يظهر لها بمعروضاتها وطلباتها **بمفتاحها**، وقرارات الطلبات (قبول · رفض · تمّ · بيع)
///     حين تعلن قراءة طلباتها قبول الخادم (routed_writes ⇐ store_routed) — وإلّا مقفلةٌ بسببها بسطرٍ ظاهر ولا طلب كتابة.
///   • إدارة المعروضات (الظهور والوصف وسعر العرض والصور — ٢٦ ديسمبر، المالك: «تمام سويهن كلهن»): من هنا **بمفتاحها** حين تعلنه
///     قراءة متجرها (routed_items ⇐ store_items_routed فوق store_routed) — وإلّا مقفلةٌ بسببها كما كانت (مفتاحٌ مطفأ، خادمٌ أقدم).
///   • «بيع» من الطلب: البيع الموجَّه نفسه (مرجع نافذة المشترك) ثمّ «تمّ» برقم البيع — كلاهما بمفتاحها؛ وطلبٌ مدفوعٌ بحوالة:
///     «استلمته» بطريقته حين يعلن خادم شركته «البيع بحوالة» من هنا (`transfer.routed_writes` ⇐ transfer_routed — «الحوالات» من
///     «كل الشركات»)، وإلّا يُقال صراحةً أنّه يُسجَّل كاشاً من هنا.
///   • تبدّل الشريط: لا طلبات شركةٍ تبقى تحت اسم غيرها، و«الكل» بلا تبويب، والمفتوحة كما كانت حرفاً.
const _kOpen = 'c0000000000a1';
const _kEl = 'c0000000000e1';
const _store = '/api/v2/portal/store';
const _storeOff = 'قبول طلبات متجر هذه الشركة ورفضها من صفحتها الآن — افتحها وحدها من «شركاتي» (لم يُحفظ شيء)';
const _ordersLock = 'قبول طلبات متجر هذه الشركة ورفضها من صفحتها الآن — افتح الشركة وحدها';
const _itemsLock = 'إدارة معروضات المتجر من صفحة الشركة — افتح الشركة وحدها';
const _itemsOff = 'تعديل معروضات متجر هذه الشركة من صفحتها الآن — افتحها وحدها من «شركاتي» (لم يُحفظ شيء)';
const _ref = 'r_AbCdEfGhIjKlMnOpQrStUv';

final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=');

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

Map<String, dynamic> _order(int id, String status,
        {required int item, required String name, required int price, required Map<String, dynamic> sub, String pay = 'cash', bool receipt = false, String code = 'earthlink'}) =>
    {
      'id': id, 'item_id': 30 + item, 'sales_item_id': item, 'name': name, 'qty': 1, 'unit_price': price, 'total': price, 'note': null,
      'status': status, 'reason': null, 'created_at': '2026-12-11T05:10:00Z', 'decided_at': null, 'done_at': null,
      'subscriber': {...sub, 'company_code': code}, 'via': 'app', 'sale_id': null, 'decided_by': null,
      'pay_method': pay, 'has_receipt': receipt,
    };

Map<String, dynamic> _saleItem(int id, String name) => {
      'id': id, 'name': name, 'code': null, 'unit': 'piece', 'unit_label': 'قطعة', 'sale_price': 45000,
      'cost_avg': 32000, 'qty': 5, 'stock_value': 160000, 'margin': 13000, 'active': true,
    };

/// خادمٌ لشركتين: المفتوحة (بلا مفتاح) متجرها «راوتر سوبرنت» وطلبها #7، وايرث لنك (بمفتاحها) متجرها «ONU ايرث» وطلباها #71
/// (جديدٌ كاش) و#72 (مقبولٌ بحوالة زين كاش بصورتها). يحفظ كلّ طلبٍ بمفتاحه ومرجعه.
class _Srv implements HttpClientAdapter {
  final asked = <String>[];

  /// كلّ كتابة: (المسار، المفتاح أو null للمفتوحة، الجسم، مرجع النافذة).
  final writes = <(String, String?, Object?, String?)>[];

  /// ما تعلنه قراءة طلبات متجر ايرث لنك: true/false، أو null = بلا الحقل (خادمٌ أقدم).
  bool? storeWrites = true;

  /// ما تعلنه قوائم مبيعات ايرث لنك (sales_routed): مفتوحٌ افتراضاً هنا.
  bool salesWrites = true;

  /// المفتاح أُطفئ بعد فتح التبويب: القرار يُرفض بنصّ الخادم.
  bool refuse = false;

  /// قراءة متجر المفتوحة تتعذّر (500).
  bool failOpenView = false;

  /// ما يعلنه فحص مبيعات ايرث لنك عن «البيع بحوالة» من هنا: true/false، أو null = بلا الحقل (خادمٌ أقدم).
  bool? twRouted;

  /// «البيع بحوالة» مفتوحٌ لصفحة ايرث لنك نفسها.
  bool twAvailable = true;

  /// فحص مبيعاتها الموجَّه يتعذّر (500)، أو يتأخّر (بوقت الاختبار).
  bool failProbe = false;
  Duration probeDelay = Duration.zero;

  /// ما تعلنه قراءة متجر ايرث لنك عن إدارة معروضاته من هنا (routed_items ⇐ store_items_routed): true/false، أو null = بلا الحقل
  /// (خادمٌ أقدم).
  bool? itemsRouted;

  /// المفتاح أُطفئ بعد فتح التبويب: حفظ المعروضات يُرفض بنصّ الخادم.
  bool refuseItems = false;

  /// معروضة كلّ شركةٍ كما حُفظت (الظهور، الوصف، سعر العرض، الصور) — مادّة ايرث لنك 7 ومادّة المفتوحة 1.
  final listings = <bool, Map<String, dynamic>>{
    true: {'id': 37, 'visible': true, 'description': '', 'price': null, 'shown_price': 45000, 'images': <Object>[]},
    false: {'id': 31, 'visible': true, 'description': '', 'price': null, 'shown_price': 45000, 'images': <Object>[]},
  };
  int _img = 900;

  late List<Map<String, dynamic>> el = [
    _order(71, 'pending', item: 7, name: 'ONU ايرث', price: 45000, sub: {'idx': '88', 'username': 'zaid.el', 'name': 'زيد ايرث', 'phone': null}),
    _order(72, 'accepted', item: 7, name: 'ONU ايرث', price: 45000, sub: {'idx': '89', 'username': 'huda.el', 'name': 'هدى ايرث', 'phone': null},
        pay: 'zaincash', receipt: true),
  ];
  late List<Map<String, dynamic>> open = [
    _order(7, 'pending', item: 1, name: 'راوتر سوبرنت', price: 45000, sub: {'idx': '501', 'username': 'ali.sn', 'name': 'علي سوبرنت', 'phone': null}, code: 'supernet'),
  ];

  List<(String, String?, Object?, String?)> writesTo(String part) => [
        for (final w in writes)
          if (w.$1.contains(part)) w,
      ];

  Map<String, dynamic> _view(bool isEl) {
    final rows = isEl ? el : open;
    final p = rows.where((o) => o['status'] == 'pending').length;
    final a = rows.where((o) => o['status'] == 'accepted').length;
    return {
      'success': true,
      'available': true,
      'items': [
        {
          'item_id': isEl ? 7 : 1, 'name': isEl ? 'ONU ايرث' : 'راوتر سوبرنت', 'unit': 'قطعة', 'sale_price': 45000, 'qty_on_hand': 5, 'active': true,
          'listing': Map<String, dynamic>.from(listings[isEl]!),
        },
      ],
      'open_orders': p + a,
      'counts': {'pending': p, 'accepted': a},
      'limits': {'images': 3, 'desc': 500},
      if (isEl && itemsRouted != null) 'routed_items': itemsRouted,
    };
  }

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    final path = o.uri.path;
    final m = o.method.toUpperCase();
    final get = m == 'GET';
    asked.add('$m $path ${key ?? '-'}');
    if (!get && path != '/api/v2/sales/debt-status') writes.add((path, key, o.data, o.headers['x-company-ref'] as String?));
    final h = key == null ? const <String, List<String>>{} : {'x-company-key': [key]};
    final isEl = key == _kEl;

    // ── نافذة المشترك (تسكّ مرجعها للطلب الموجَّه) ──
    final subM = RegExp(r'^/api/v2/subscribers/(\d+)$').firstMatch(path);
    if (subM != null && get) {
      return _json(200, {'success': true, 'data': {'idx': subM.group(1), 'username': isEl ? 'zaid.el' : 'ali.sn'}},
          headers: {...h, if (key != null) 'x-company-ref': [_ref]});
    }
    // ── المبيعات ──
    if (path == '/api/v2/sales' && get) {
      return _json(200, {
        'success': true, 'enabled': true, 'data': <Object>[],
        'totals': {'count': 0, 'revenue': 0, 'cost': 0, 'profit': 0, 'cash': 0, 'debt': 0}, 'unresolved': 0,
        if (key != null) 'routed_writes': isEl && salesWrites,
      }, headers: h);
    }
    if (path == '/api/v2/sales/items' && get) {
      return _json(200, {
        'success': true, 'enabled': true, 'data': [isEl ? _saleItem(7, 'ONU ايرث') : _saleItem(1, 'راوتر سوبرنت')],
        'totals': {'count': 1, 'stock_value': 160000, 'out_of_stock': 0, 'defective_items': 0, 'defective_value': 0},
        if (key != null) 'routed_writes': isEl && salesWrites,
      }, headers: h);
    }
    if (path == '/api/v2/sales/debt-status') return _json(200, {'success': true, 'data': <Object>[]}, headers: h);
    if (path == '/api/v2/sales/probe') {
      // «البيع بحوالة» مفتوحٌ لكلّ صفحة — ولطلبٍ موجَّه يعلن الخادم (أو لا يعلن) قبوله من «كل الشركات»
      if (key != null && probeDelay > Duration.zero) await Future<void>.delayed(probeDelay);
      if (key != null && failProbe) return _json(500, {'success': false, 'message': 'Internal error'}, headers: h);
      return _json(200, {
        'success': true, 'enabled': true, 'can': {'view': true, 'sell': true, 'items': true, 'void': true},
        'transfer': {
          'available': key == null || twAvailable, 'methods': ['cash', 'zaincash', 'master', 'other'],
          'names': key == null ? ['حوالة المفتوحة'] : ['حوالة ايرث'],
          if (key != null && twRouted != null) 'routed_writes': twRouted,
        },
      }, headers: h);
    }
    if (path == '/api/v2/sales' && m == 'POST') {
      final b = o.data is Map ? Map<String, dynamic>.from(o.data as Map) : <String, dynamic>{};
      final c = Map<String, dynamic>.from(b['customer'] as Map);
      return _json(200, {
        'success': true,
        'data': {
          'id': 30, 'payment': b['payment'], 'status': 'done', 'total': 45000, 'cost': 32000, 'profit': 13000,
          'customer': {'kind': 'subscriber', 'idx': c['idx'], 'username': c['username'], 'name': c['name'], 'phone': null},
          'note': null, 'by': null, 'employee_id': null, 'created_at': '2026-12-11T05:20:00Z', 'voided_at': null, 'void_reason': null,
          'lines': [
            {'item_id': 7, 'name': 'ONU ايرث', 'unit': 'piece', 'qty': 1, 'unit_price': 45000, 'unit_cost': 32000, 'total': 45000, 'cost': 32000, 'profit': 13000},
          ],
          if (b['paid_via'] != null) 'paid_via': b['paid_via'],
        },
      }, headers: h);
    }
    // ── المتجر ──
    if (path == _store && get) {
      if (!isEl && failOpenView) return _json(500, {'success': false, 'message': 'Internal error'}, headers: h);
      return _json(200, _view(isEl), headers: h);
    }
    if (path == '$_store/orders' && get) {
      final rows = isEl ? el : open;
      final all = o.uri.queryParameters['status'] == 'all';
      return _json(200, {
        'success': true,
        'orders': all ? rows : rows.where((x) => x['status'] == 'pending' || x['status'] == 'accepted').toList(),
        'counts': _view(isEl)['counts'],
        if (isEl && storeWrites != null) 'routed_writes': storeWrites,
      }, headers: h);
    }
    final rc = RegExp(r'^/api/v2/portal/store/orders/(\d+)/receipt$').firstMatch(path);
    if (rc != null && get) {
      if (rc.group(1) == '72' && isEl) {
        return ResponseBody.fromBytes(_png, 200, headers: {
          Headers.contentTypeHeader: ['image/jpeg'],
          ...h,
        });
      }
      return _json(404, {'success': false, 'code': 'RECEIPT_NOT_FOUND', 'message': 'لا صورة حوالة لهذا الطلب'}, headers: h);
    }
    // ── إدارة المعروضات: الحفظ والصور — مادّة كلّ شركةٍ لها وحدها ──
    final itM = RegExp(r'^/api/v2/portal/store/items/(\d+)$').firstMatch(path);
    final imgAdd = RegExp(r'^/api/v2/portal/store/items/(\d+)/images$').firstMatch(path);
    final imgDel = RegExp(r'^/api/v2/portal/store/images/(\d+)$').firstMatch(path);
    if ((itM != null && m == 'PUT') || (imgAdd != null && m == 'POST') || (imgDel != null && m == 'DELETE')) {
      if (isEl && (refuseItems || itemsRouted != true)) {
        return _json(409, {'success': false, 'code': 'STORE_ITEMS_ROUTED_OFF', 'message': _itemsOff}, headers: h);
      }
      final l = listings[isEl]!;
      final own = isEl ? 7 : 1;
      final itemId = itM ?? imgAdd;
      if (itemId != null && int.parse(itemId.group(1)!) != own) {
        return _json(404, {'success': false, 'code': 'ITEM_NOT_FOUND', 'message': 'لم يُعثر على هذه المادّة'}, headers: h);
      }
      final b = o.data is Map ? Map<String, dynamic>.from(o.data as Map) : <String, dynamic>{};
      if (itM != null) {
        if (b.containsKey('visible')) l['visible'] = b['visible'];
        if (b.containsKey('description')) l['description'] = b['description'];
        if (b.containsKey('price')) {
          l['price'] = b['price'];
          l['shown_price'] = b['price'] ?? 45000;
        }
      } else if (imgAdd != null) {
        final id = ++_img;
        l['images'] = [...(l['images'] as List), {'id': id, 'url': '/api/portal/store-img/$id-0123456789ab.webp'}];
      } else {
        final id = int.parse(imgDel!.group(1)!);
        final before = (l['images'] as List).length;
        l['images'] = [for (final x in l['images'] as List) if ((x as Map)['id'] != id) x];
        // صورةٌ ليست لمادّةٍ من موادّ هذه الشركة
        if ((l['images'] as List).length == before) {
          return _json(404, {'success': false, 'code': 'IMAGE_NOT_FOUND', 'message': 'لم يُعثر على هذه الصورة'}, headers: h);
        }
      }
      return _json(200, {'success': true, 'item': (_view(isEl)['items'] as List).first}, headers: h);
    }
    final act = RegExp(r'^/api/v2/portal/store/orders/(\d+)/(accept|reject|done)$').firstMatch(path);
    if (act != null && m == 'POST') {
      final id = int.parse(act.group(1)!);
      final rows = isEl ? el : open;
      final i = rows.indexWhere((x) => x['id'] == id);
      // كلّ طلبٍ لشركته وحدها
      if (i < 0) return _json(404, {'success': false, 'code': 'ORDER_NOT_FOUND', 'message': 'لم يُعثر على هذا الطلب'}, headers: h);
      if (isEl && (refuse || storeWrites != true)) {
        return _json(409, {'success': false, 'code': 'STORE_ROUTED_OFF', 'message': _storeOff}, headers: h);
      }
      final kind = act.group(2)!;
      final body = o.data is Map ? Map<String, dynamic>.from(o.data as Map) : <String, dynamic>{};
      rows[i] = {
        ...rows[i],
        'status': switch (kind) { 'accept' => 'accepted', 'reject' => 'rejected', _ => 'done' },
        if (kind == 'reject') 'reason': body['reason'],
        if (kind == 'done' && body['sale_id'] != null) 'sale_id': body['sale_id'],
      };
      return _json(200, {'success': true, 'order': rows[i]}, headers: h);
    }
    return _json(404, {'success': false, 'message': 'غير موجود'}, headers: h);
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _companies({String elProvider = 'earthlink'}) => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0},
        {'key': _kEl, 'code': 'earthlink', 'provider': elProvider, 'username': 'u1', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'currency': 'IQD', 'color_index': 3},
      ],
    };

void main() {
  setUpAll(visualSetUpAll);
  late _Srv srv;
  final origToken = AccountApi.tokenSource;
  final origOnWrite = CompanyRoute.onWrite;

  Future<void> up(WidgetTester t, {String? focus = _kEl, String elProvider = 'earthlink'}) async {
    await visualSetUp(s1bSasOwner);
    srv = _Srv();
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    PortalStoreApi.debugClearReceipts();
    SalesState.reset();
    TransferPay.reset();
    CompanyRefs.reset();
    MergedMode.reset();
    MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies(elProvider: elProvider));
    expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    MergedMode.focus.value = focus;
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
    AccountApi.tokenSource = origToken;
    CompanyRoute.onWrite = origOnWrite;
    PortalStoreApi.debugClearReceipts();
    storeImagePickerForTest = null;
    SalesState.reset();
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

  Future<void> openSales(WidgetTester t, {double w = 390, double s = 1.0}) async {
    await pumpVisual(
      t,
      VisualDevice('', Size(w, 2400), 1),
      home: (_) => const SalesScreen(),
      wrap: (child) => Builder(
        builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(s)), child: child),
      ),
    );
    await settleReal(t);
  }

  Future<void> toStore(WidgetTester t) async {
    final tabs = find.byKey(const ValueKey('sales-tabs-store'));
    expect(tabs, findsOneWidget, reason: 'تبويب «المتجر» ظاهر: ${srv.asked}');
    await t.tap(find.descendant(of: tabs, matching: find.textContaining('المتجر')));
    await settleReal(t);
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

  List<String> keyed(String pathPart) => [
        for (final a in srv.asked)
          if (a.contains(pathPart)) a.split(' ').last,
      ];

  /// طلبات المتجر التي ذهبت للمفتوحة (بلا مفتاح).
  Iterable<String> storeToOpen() => srv.asked.where((a) => a.contains(_store) && a.endsWith(' -'));

  for (final (label, flag) in [('المفتاح مطفأ', false), ('خادمٌ أقدم بلا الحقل', null)]) {
    testWidgets('١ ($label) متجر شركةٍ غير المفتوحة: طلباتها بمفتاحها، والقرارات مقفلةٌ بسببها بسطرٍ ظاهر — ولا طلب كتابة', (t) async {
      await up(t);
      srv.storeWrites = flag;
      await openSales(t, w: 320, s: 1.2);
      await toStore(t);
      expect(find.byKey(const ValueKey('store-order-71')), findsOneWidget);
      expect(find.byKey(const ValueKey('store-order-7')), findsNothing, reason: 'طلب المفتوحة لا يظهر تحت اسم غيرها');
      final lock = find.byKey(const ValueKey('store-orders-routed-lock'));
      expect(find.descendant(of: lock, matching: find.text(_ordersLock)), findsOneWidget);
      noClipIn(find.byKey(const ValueKey('store-tab')), 'التبويب @320 ×1.2');
      if (flag == false) await snap(t, 'store_locked_320');
      await t.ensureVisible(find.byKey(const ValueKey('store-accept-71')));
      await t.tap(find.byKey(const ValueKey('store-accept-71')), warnIfMissed: false);
      await settleReal(t, 3);
      expect(find.text(_ordersLock), findsNWidgets(2), reason: 'لمس الزرّ المقفل يقول سبب الشركة نفسه (السطر + رسالة اللمس)');
      for (final k in ['store-sell-71', 'store-reject-71', 'store-done-72', 'store-sell-72']) {
        await t.ensureVisible(find.byKey(ValueKey(k)));
        await t.tap(find.byKey(ValueKey(k)), warnIfMissed: false);
        await settleReal(t, 3);
      }
      expect(find.text('sales.sell_title'.tr()), findsNothing, reason: 'لا نافذة بيع');
      expect(find.text('رفض الطلب'), findsNothing, reason: 'لا ورقة رفض');
      expect(srv.writes, isEmpty, reason: 'لا كتابة: ${srv.writes}');
      expect(keyed('$_store/orders').toSet(), {_kEl}, reason: 'الطلبات بمفتاح شركتها');
      expect(keyed(_store).toSet(), {_kEl});
      expect(storeToOpen(), isEmpty, reason: '${srv.asked}');
      expect(t.takeException(), isNull);
      await down(t);
    });
  }

  for (final (w, s) in [(320.0, 1.2), (390.0, 1.0)]) {
    testWidgets('٢ @$w ×$s الخادم يقبلها: قبول · «تمّ التسليم» · رفضٌ بسببه · صورة الحوالة — كلٌّ بمفتاح شركتها وحدها، ولا قائمة تُسقَط', (t) async {
      await up(t);
      final dropped = <String>[];
      CompanyRoute.onWrite = dropped.add;
      await openSales(t, w: w, s: s);
      await toStore(t);
      expect(find.byKey(const ValueKey('store-orders-routed-lock')), findsNothing, reason: 'لا قفل والخادم يقبل قراراتها');
      noClipIn(find.byKey(const ValueKey('store-tab')), 'التبويب @$w ×$s');
      await snap(t, 'store_on_${w.toInt()}');

      // صورة حوالة الطلب 72 بمفتاح شركتها
      await t.ensureVisible(find.byKey(const ValueKey('store-receipt-72')));
      await t.tap(find.byKey(const ValueKey('store-receipt-72')));
      await settleReal(t);
      expect(keyed('$_store/orders/72/receipt'), [_kEl]);
      final viewer = find.text('صورة الحوالة — هدى ايرث');
      expect(viewer, findsOneWidget, reason: 'الصورة فُتحت (لا «تعذّر»)');
      Navigator.of(t.element(viewer)).pop();
      await settleReal(t, 6);
      expect(viewer, findsNothing);

      await t.ensureVisible(find.byKey(const ValueKey('store-accept-71')));
      await t.tap(find.byKey(const ValueKey('store-accept-71')));
      await settleReal(t);
      expect(find.text('قُبل الطلب — أُبلغ المشترك'), findsOneWidget);
      await settleReal(t, 12);
      await t.ensureVisible(find.byKey(const ValueKey('store-done-72')));
      await t.tap(find.byKey(const ValueKey('store-done-72')));
      await settleReal(t, 12);
      await t.ensureVisible(find.byKey(const ValueKey('store-reject-71')));
      await t.tap(find.byKey(const ValueKey('store-reject-71')));
      await settleReal(t, 4);
      await t.enterText(find.byKey(const ValueKey('store-reject-reason')), 'نفدت الكمّيّة');
      await t.tap(find.text('رفض وإبلاغ المشترك'));
      await settleReal(t, 12);

      final ws = srv.writesTo('$_store/orders');
      expect(ws.map((x) => (x.$1, x.$2)).toList(), [
        ('$_store/orders/71/accept', _kEl),
        ('$_store/orders/72/done', _kEl),
        ('$_store/orders/71/reject', _kEl),
      ]);
      expect(ws[0].$3, equals(<String, dynamic>{}));
      expect(ws[1].$3, equals(<String, dynamic>{}));
      expect(ws[2].$3, equals({'reason': 'نفدت الكمّيّة'}));
      expect(srv.writes.length, 3, reason: 'لا كتابة سواها: ${srv.writes}');
      expect(find.text('لا طلبات مفتوحة الآن'), findsOneWidget);
      expect(storeToOpen(), isEmpty, reason: 'لا شيء للمفتوحة: ${srv.asked}');
      expect(dropped, isEmpty, reason: 'قرار طلب المتجر لا يُسقط قائمة مشتركي الشركة');
      expect(t.takeException(), isNull);
      await down(t);
    });
  }

  for (final (label, flag) in [('المفتاح مطفأ', false), ('خادمٌ أقدم بلا الحقل', null)]) {
  testWidgets('٣ ($label) إدارة المعروضات لشركةٍ غير المفتوحة لم يعلنها خادمها: مقفلةٌ بسببها — لا ورقة تعديل ولا تبديل ظهور ولا طلب كتابة', (t) async {
    await up(t);
    srv.itemsRouted = flag;
    await openSales(t, w: 320, s: 1.2);
    await toStore(t);
    final lock = find.byKey(const ValueKey('store-items-routed-lock'));
    expect(find.descendant(of: lock, matching: find.text(_itemsLock)), findsOneWidget);
    noClipIn(find.byKey(const ValueKey('store-items')), 'الموادّ @320 ×1.2');
    await t.ensureVisible(find.byKey(const ValueKey('store-edit-7')));
    await t.tap(find.byKey(const ValueKey('store-edit-7')));
    await settleReal(t, 4);
    expect(find.text('المادّة بالمتجر'), findsNothing, reason: 'لا ورقة تعديل');
    expect(find.text(_itemsLock), findsNWidgets(2), reason: 'السطر + رسالة اللمس بالسبب نفسه');
    await t.tap(find.byKey(const ValueKey('store-visible-7')), warnIfMissed: false);
    await settleReal(t, 4);
    expect(t.widget<Switch>(find.byKey(const ValueKey('store-visible-7'))).onChanged, isNull);
    expect(srv.writes, isEmpty, reason: '${srv.writes}');
    await settleReal(t, 20);
    expect(t.takeException(), isNull);
    await down(t);
  });
  }

  for (final (w, s) in [(320.0, 1.2), (390.0, 1.0)]) {
    testWidgets('٣ب @$w ×$s خادمها يعلن إدارة المعروضات: الظهور والوصف وسعر العرض والصور — كلّها بمفتاح شركتها وحدها، والورقة تسمّيها', (t) async {
      await up(t);
      srv.itemsRouted = true;
      final dropped = <String>[];
      CompanyRoute.onWrite = dropped.add;
      storeImagePickerForTest = () async => PreparedPackageImage(ServiceImage(Uint8List.fromList([1, 2, 3]), 'image/jpeg'), 10, 10);
      await openSales(t, w: w, s: s);
      await toStore(t);
      expect(find.byKey(const ValueKey('store-items-routed-lock')), findsNothing, reason: 'لا قفل والخادم يعلن إدارتها من هنا');
      noClipIn(find.byKey(const ValueKey('store-items')), 'الموادّ @$w ×$s');

      // ١. مفتاح الظهور من القائمة
      final sw = find.byKey(const ValueKey('store-visible-7'));
      await t.ensureVisible(sw);
      expect(t.widget<Switch>(sw).onChanged, isNotNull);
      await t.tap(sw);
      await settleReal(t, 12);
      expect(srv.writes.map((x) => (x.$1, x.$2)).toList(), [('$_store/items/7', _kEl)]);
      expect(srv.writes.single.$3, equals({'visible': false}));
      expect(srv.listings[true]!['visible'], isFalse);

      // ٢. ورقة المادّة: اسم الشركة في رأسها، ثمّ الوصف وسعر العرض
      await t.ensureVisible(find.byKey(const ValueKey('store-edit-7')));
      await t.tap(find.byKey(const ValueKey('store-edit-7')));
      await settleReal(t, 6);
      final sheet = find.byType(DesignSheet);
      expect(find.descendant(of: sheet, matching: find.text('المادّة بالمتجر')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.textContaining('«ايرث لنك»')), findsOneWidget, reason: 'الورقة تسمّي شركة المتجر');
      noClipIn(sheet, 'ورقة المادّة @$w ×$s');
      await snap(t, 'store_item_sheet_${w.toInt()}');

      // صورةٌ تُرفع ثمّ تُحذف — فوراً وبمفتاحها
      await t.ensureVisible(find.byKey(const ValueKey('store-sheet-add-img')));
      await t.tap(find.byKey(const ValueKey('store-sheet-add-img')));
      await settleReal(t, 8);
      expect(find.byKey(const ValueKey('store-sheet-img-901')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('store-sheet-img-del-901')));
      await settleReal(t, 8);
      expect(find.byKey(const ValueKey('store-sheet-img-901')), findsNothing);

      await t.ensureVisible(find.byKey(const ValueKey('store-sheet-desc')));
      await t.enterText(find.byKey(const ValueKey('store-sheet-desc')), 'راوتر بضمان سنة');
      await t.ensureVisible(find.byKey(const ValueKey('store-sheet-price')));
      await t.enterText(find.byKey(const ValueKey('store-sheet-price')), '40000');
      await t.pump();
      await t.tap(find.text('sales.save'.tr()));
      await settleReal(t, 12);
      expect(find.descendant(of: sheet, matching: find.text('المادّة بالمتجر')), findsNothing, reason: 'حُفظ فأُغلقت');

      expect(srv.writes.map((x) => (x.$1, x.$2)).toList(), [
        ('$_store/items/7', _kEl),
        ('$_store/items/7/images', _kEl),
        ('$_store/images/901', _kEl),
        ('$_store/items/7', _kEl),
      ]);
      expect(srv.writes.last.$3, equals({'visible': false, 'description': 'راوتر بضمان سنة', 'price': 40000}));
      expect(srv.listings[true], containsPair('shown_price', 40000));
      expect(srv.listings[false], containsPair('shown_price', 45000), reason: 'معروضة المفتوحة لم تُمسّ');
      expect(storeToOpen(), isEmpty, reason: 'لا شيء للمفتوحة: ${srv.asked}');
      expect(dropped, isEmpty, reason: 'حفظ معروضات المتجر لا يُسقط قائمة مشتركي الشركة');
      await settleReal(t, 20);
      expect(t.takeException(), isNull);
      await down(t);
    });
  }

  testWidgets('٣ج المفتاح أُطفئ بعد فتح التبويب: رفض الخادم برسالته — لا شيء حُفظ، والورقة باقيةٌ بما كُتب فيها', (t) async {
    await up(t);
    srv.itemsRouted = true;
    await openSales(t);
    await toStore(t);
    srv.refuseItems = true;
    await t.ensureVisible(find.byKey(const ValueKey('store-edit-7')));
    await t.tap(find.byKey(const ValueKey('store-edit-7')));
    await settleReal(t, 6);
    await t.ensureVisible(find.byKey(const ValueKey('store-sheet-price')));
    await t.enterText(find.byKey(const ValueKey('store-sheet-price')), '39000');
    await t.pump();
    await t.tap(find.text('sales.save'.tr()));
    await settleReal(t, 8);
    expect(srv.writes.single.$2, _kEl);
    expect(find.text(_itemsOff), findsOneWidget, reason: 'نصّ الخادم كما هو');
    expect(find.text('المادّة بالمتجر'), findsOneWidget, reason: 'الورقة باقية');
    expect(srv.listings[true], containsPair('shown_price', 45000));
    await settleReal(t, 20);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٣د المفتوحة داخل «كل الشركات» كما كانت حرفاً: إدارة معروضاتها بلا مفتاح ولا قفل — ولو لم يعلن خادمها شيئاً', (t) async {
    await up(t, focus: _kOpen);
    await openSales(t);
    await toStore(t);
    expect(find.byKey(const ValueKey('store-items-routed-lock')), findsNothing);
    final sw = find.byKey(const ValueKey('store-visible-1'));
    await t.ensureVisible(sw);
    await t.tap(sw);
    await settleReal(t, 12);
    expect(srv.writes.map((x) => (x.$1, x.$2)).toList(), [('$_store/items/1', null)]);
    expect(srv.listings[false]!['visible'], isFalse);
    expect(srv.listings[true]!['visible'], isTrue, reason: 'معروضة ايرث لنك لم تُمسّ');
    await settleReal(t, 20);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٤ المفتاح أُطفئ بعد فتح التبويب: رفض الخادم برسالته، والطلب كما كان', (t) async {
    await up(t);
    await openSales(t);
    await toStore(t);
    srv.refuse = true;
    await t.ensureVisible(find.byKey(const ValueKey('store-accept-71')));
    await t.tap(find.byKey(const ValueKey('store-accept-71')));
    await settleReal(t);
    expect(srv.writes.single.$2, _kEl);
    expect(find.text(_storeOff), findsOneWidget, reason: 'نصّ الخادم كما هو');
    expect(srv.el.first['status'], 'pending');
    expect(find.byKey(const ValueKey('store-accept-71')), findsOneWidget);
    await settleReal(t, 20);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٥ «بيع» من طلب شركة التبويب: نافذة البيع باسمها ⇒ مرجع نافذة المشترك ثمّ البيع ثمّ «تمّ» برقمه — كلّها بمفتاحها', (t) async {
    await up(t);
    await openSales(t);
    await toStore(t);
    srv.asked.clear();
    await t.ensureVisible(find.byKey(const ValueKey('store-sell-71')));
    await t.tap(find.byKey(const ValueKey('store-sell-71')));
    await settleReal(t);
    final sheet = find.byType(DesignSheet);
    expect(find.descendant(of: sheet, matching: find.text('sales.sell_for'.tr(args: ['ايرث لنك']))), findsOneWidget, reason: 'اسم شركة البيع برأس النافذة');
    expect(find.byKey(const ValueKey('sale-tw-off')), findsNothing, reason: 'طلبٌ كاش: لا ملاحظة حوالة');
    final sell = 'sales.sell_debt_n'.tr(namedArgs: {'amount': 'IQD 45,000'});
    expect(find.text(sell), findsOneWidget, reason: 'على دين المشترك افتراضاً كما في صفحتها');
    await t.tap(find.text(sell));
    await settleReal(t, 4);
    await t.tap(find.text('sales.confirm_n'.tr(namedArgs: {'amount': 'IQD 45,000'})));
    await settleReal(t, 14);
    final sale = srv.writesTo('/api/v2/sales').single;
    expect((sale.$1, sale.$2, sale.$4), ('/api/v2/sales', _kEl, _ref), reason: 'البيع بمفتاحها ومرجع نافذة مشتركها');
    final body = Map<String, dynamic>.from(sale.$3! as Map);
    expect(body['payment'], 'debt');
    expect(body['lines'], [
      {'item_id': 7, 'qty': 1, 'unit_price': 45000}
    ]);
    expect((body['customer'] as Map)['idx'], '88');
    expect(body.containsKey('paid_via'), isFalse);
    final done = srv.writesTo('$_store/orders').single;
    expect((done.$1, done.$2), ('$_store/orders/71/done', _kEl));
    expect(done.$3, equals({'sale_id': 30}));
    final iSub = srv.asked.indexOf('GET /api/v2/subscribers/88 $_kEl');
    final iSale = srv.asked.indexOf('POST /api/v2/sales $_kEl');
    final iDone = srv.asked.indexOf('POST $_store/orders/71/done $_kEl');
    expect(iSub >= 0 && iSale > iSub && iDone > iSale, isTrue, reason: 'الترتيب: المشترك ⇒ البيع ⇒ «تمّ»: ${srv.asked}');
    expect(srv.asked.where((a) => a.endsWith(' -') && (a.contains(_store) || a.startsWith('POST '))), isEmpty, reason: 'لا شيء للمفتوحة: ${srv.asked}');
    await settleReal(t, 20);
    expect(t.takeException(), isNull);
    await down(t);
  });

  const twNote = 'الطلب مدفوعٌ بحوالة زين كاش — «البيع بحوالة» من صفحة الشركة نفسها؛ من هنا يُسجَّل كاشاً ويدخل الصندوق.';

  Future<void> sellTw(WidgetTester t) async {
    await toStore(t);
    srv.asked.clear();
    await t.ensureVisible(find.byKey(const ValueKey('store-sell-72')));
    await t.tap(find.byKey(const ValueKey('store-sell-72')));
    await settleReal(t);
  }

  for (final (label, routed, available, fail) in <(String, bool?, bool, bool)>[
    ('المفتاح مطفأ', false, true, false),
    ('خادمٌ أقدم بلا الحقل', null, true, false),
    ('صفحتها بلا بيعٍ بحوالة', true, false, false),
    ('تعذّر سؤال خادمها', true, true, true),
  ]) {
    testWidgets('٦ ($label) طلبٌ مدفوعٌ بحوالة لشركةٍ لم يعلن خادمها «البيع بحوالة» من هنا: لا «استلمته» — يُقال صراحةً أنّه كاش، والبيع بلا paid_via', (t) async {
      await up(t);
      srv.twRouted = routed;
      srv.twAvailable = available;
      srv.failProbe = fail;
      await openSales(t, w: 320, s: 1.2);
      await sellTw(t);
      expect(keyed('/api/v2/sales/probe'), [_kEl], reason: 'سُئل خادم شركتها بمفتاحها وحده: ${srv.asked}');
      expect(find.byKey(const ValueKey('sale-paid-via')), findsNothing, reason: 'لا «استلمته» بلا إعلان خادمها');
      final note = find.byKey(const ValueKey('sale-tw-off'));
      expect(note, findsOneWidget);
      expect(t.widget<Text>(note).data, twNote);
      noClipIn(find.byType(DesignSheet), 'نافذة البيع @320 ×1.2');
      await t.ensureVisible(note);
      await t.pump(const Duration(milliseconds: 300));
      if (routed == false) await snap(t, 'sale_tw_320');
      final sell = 'sales.sell_cash_n'.tr(namedArgs: {'amount': 'IQD 45,000'});
      await t.ensureVisible(find.text(sell));
      await t.tap(find.text(sell));
      await settleReal(t, 14);
      final sale = srv.writesTo('/api/v2/sales').single;
      final body = Map<String, dynamic>.from(sale.$3! as Map);
      expect((sale.$2, body['payment']), (_kEl, 'cash'));
      expect(body.containsKey('paid_via'), isFalse, reason: 'كاشٌ كما قيل — لا طريقة حوالة');
      expect(srv.writesTo('$_store/orders').single.$3, equals({'sale_id': 30}));
      await settleReal(t, 20);
      expect(t.takeException(), isNull);
      await down(t);
    });
  }

  testWidgets('٦ب خادم شركتها يعلن «البيع بحوالة» من هنا: «استلمته» بطريقة الطلب مسبقاً وبأسمائها — البيع بمفتاحها بطريقته ثمّ «تمّ» برقمه', (t) async {
    await up(t);
    srv.twRouted = true;
    await openSales(t, w: 320, s: 1.2);
    await sellTw(t);
    expect(keyed('/api/v2/sales/probe'), [_kEl], reason: '${srv.asked}');
    final pick = find.byKey(const ValueKey('sale-paid-via'));
    expect(pick, findsOneWidget);
    expect(find.byKey(const ValueKey('sale-tw-off')), findsNothing, reason: 'لا «يُسجَّل كاشاً» وقد أعلن خادمها الحوالة');
    noClipIn(find.byType(DesignSheet), 'نافذة البيع بحوالة @320 ×1.2');
    await t.ensureVisible(pick);
    await t.pump(const Duration(milliseconds: 300));
    await snap(t, 'sale_tw_on_320');
    // «أخرى»: أسماء ايرث لنك لا أسماء المفتوحة — ثمّ طريقة الطلب
    await t.tap(find.byKey(const ValueKey('paid-via-other')));
    await settleReal(t, 3);
    expect(find.text('حوالة ايرث'), findsOneWidget);
    expect(find.text('حوالة المفتوحة'), findsNothing);
    expect(TransferPay.recentOthers.value, isNot(contains('حوالة ايرث')), reason: 'أسماء شركةٍ أخرى لا تُكتب على المفتوحة');
    await t.tap(find.byKey(const ValueKey('paid-via-zaincash')));
    await settleReal(t, 3);
    final sell = 'sales.sell_tw_n'.tr(namedArgs: {'via': 'حوالة زين كاش', 'amount': 'IQD 45,000'});
    await t.ensureVisible(find.text(sell));
    await t.tap(find.text(sell));
    await settleReal(t, 14);
    final sale = srv.writesTo('/api/v2/sales').single;
    final body = Map<String, dynamic>.from(sale.$3! as Map);
    expect((sale.$2, sale.$4), (_kEl, _ref), reason: 'بمفتاحها ومرجع نافذة مشتركها');
    expect((body['payment'], body['paid_via']), ('cash', 'zaincash'));
    expect(body.containsKey('paid_via_name'), isFalse);
    final done = srv.writesTo('$_store/orders').single;
    expect((done.$1, done.$2), ('$_store/orders/72/done', _kEl));
    expect(done.$3, equals({'sale_id': 30}));
    expect(srv.asked.where((a) => a.endsWith(' -') && (a.contains('/probe') || a.startsWith('POST '))), isEmpty, reason: 'لا شيء للمفتوحة: ${srv.asked}');
    await settleReal(t, 20);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٦ج الجواب لم يصل بعد: لا «استلمته» ولا سطر «يُسجَّل كاشاً» قبله — ثمّ ما يعلنه خادمها', (t) async {
    await up(t);
    srv.twRouted = true;
    srv.probeDelay = const Duration(seconds: 4);
    await openSales(t);
    await sellTw(t);
    expect(find.byKey(const ValueKey('sale-paid-via')), findsNothing);
    expect(find.byKey(const ValueKey('sale-tw-off')), findsNothing, reason: 'لا يُقال «كاش» ثمّ يُسحب الكلام');
    await t.pump(const Duration(seconds: 4));
    await settleReal(t, 6);
    expect(find.byKey(const ValueKey('sale-paid-via')), findsOneWidget, reason: '${srv.asked}');
    expect(find.byKey(const ValueKey('sale-tw-off')), findsNothing);
    await settleReal(t, 20);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٦د شركةٌ لا يعرف خادمها «الحوالات» (مُضافة): لا سؤال — والسطر الصريح من أوّل لحظة', (t) async {
    await up(t, elProvider: 'kit');
    srv.twRouted = true;
    await openSales(t);
    await sellTw(t);
    expect(keyed('/api/v2/sales/probe'), isEmpty, reason: '${srv.asked}');
    expect(find.byKey(const ValueKey('sale-paid-via')), findsNothing);
    expect(t.widget<Text>(find.byKey(const ValueKey('sale-tw-off'))).data, twNote);
    await settleReal(t, 20);
    expect(t.takeException(), isNull);
    await down(t);
  });

  for (final storeOn in [true, false]) {
  testWidgets('٧ (مفتاح المتجر ${storeOn ? 'مفتوح' : 'مطفأ'}) مبيعات الشركة نفسها للعرض (sales_routed مطفأ): المتجر مقفلٌ بسببها هي — تنبيهٌ واحد ولا كتابة', (t) async {
    await up(t);
    srv.salesWrites = false;
    srv.storeWrites = storeOn;
    await openSales(t);
    await toStore(t);
    expect(find.byKey(const ValueKey('store-orders-routed-lock')), findsNothing, reason: 'السبب سبب المبيعات — لا سطران');
    final why = find.textContaining('«ايرث لنك» للعرض هنا — البيع والمخزون والإلغاء من صفحتها');
    final before = why.evaluate().length;
    await t.ensureVisible(find.byKey(const ValueKey('store-accept-71')));
    await t.tap(find.byKey(const ValueKey('store-accept-71')));
    await settleReal(t, 4);
    expect(why.evaluate().length, before + 1, reason: 'لمس الزرّ المقفل يقول سبب المبيعات نفسه');
    expect(find.text(_ordersLock), findsNothing, reason: 'لا سبب ثانٍ فوق سبب المبيعات');
    expect(srv.writes, isEmpty);
    await settleReal(t, 20);
    expect(t.takeException(), isNull);
    await down(t);
  });
  }

  testWidgets('٨ تبدّل الشريط: متجر كلّ شركةٍ لها وحدها — المفتوحة كما كانت بلا مفتاح ولا قفل، و«الكل» بلا تبويب', (t) async {
    await up(t);
    await openSales(t);
    await toStore(t);
    expect(find.byKey(const ValueKey('store-order-71')), findsOneWidget);
    // ⇒ المفتوحة
    srv.asked.clear();
    MergedMode.focus.value = _kOpen;
    await settleReal(t, 12);
    expect(find.byKey(const ValueKey('store-order-71')), findsNothing, reason: 'طلب ايرث لنك لا يبقى تحت «سوبرنت»');
    expect(find.byKey(const ValueKey('store-order-7')), findsOneWidget, reason: 'طلب المفتوحة: ${srv.asked}');
    expect(find.byKey(const ValueKey('store-orders-routed-lock')), findsNothing);
    expect(find.byKey(const ValueKey('store-items-routed-lock')), findsNothing);
    expect(keyed(_store).toSet(), {'-'}, reason: 'متجر المفتوحة بلا مفتاح: ${srv.asked}');
    await t.ensureVisible(find.byKey(const ValueKey('store-accept-7')));
    await t.tap(find.byKey(const ValueKey('store-accept-7')));
    await settleReal(t);
    final w = srv.writes.single;
    expect((w.$1, w.$2), ('$_store/orders/7/accept', null));
    // ⇒ «الكل»: لا تبويب ولا طلب متجر
    srv.asked.clear();
    MergedMode.focus.value = null;
    await settleReal(t, 12);
    expect(find.byKey(const ValueKey('sales-tabs-store')), findsNothing);
    expect(find.byKey(const ValueKey('store-tab')), findsNothing);
    expect(srv.asked.where((a) => a.contains(_store)), isEmpty, reason: '${srv.asked}');
    // ⇒ ايرث لنك من جديد: متجرها بمفتاحها
    MergedMode.focus.value = _kEl;
    await settleReal(t, 12);
    expect(keyed(_store).toSet(), {_kEl});
    await settleReal(t, 20);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٨ب متجر الشركة الجديدة تعذّرت قراءته: متجر السابقة لا يبقى معروضاً تحت اسمها — لا تبويب ولا موادّ غيرها', (t) async {
    await up(t);
    await openSales(t);
    await toStore(t);
    expect(find.byKey(const ValueKey('store-item-7')), findsOneWidget, reason: 'موادّ ايرث لنك');
    srv.failOpenView = true;
    MergedMode.focus.value = _kOpen;
    await settleReal(t, 12);
    expect(find.byKey(const ValueKey('store-item-7')), findsNothing, reason: 'موادّ ايرث لنك لا تبقى تحت «سوبرنت»');
    expect(find.byKey(const ValueKey('store-order-71')), findsNothing);
    expect(find.byKey(const ValueKey('store-tab')), findsNothing, reason: 'تعذّر متجرها ⇒ لا تبويب («المبيعات» كما كانت)');
    expect(srv.writes, isEmpty);
    await settleReal(t, 20);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٩ موظّفٌ بصفحاته: صفحةٌ بلا «عرض المبيعات» بخريطتها لا يُسأل متجرها؛ وصفحةٌ ليست صفحته الحاليّة مقفلةٌ ولو أعلن الخادم', (t) async {
    await up(t);
    final origEmp = MergedMode.fetchEmployeeRaw;
    addTearDown(() {
      MergedMode.fetchEmployeeRaw = origEmp;
      PermissionsService.debugReset();
    });
    PermissionsService.debugSet(isEmployee: true, permissions: {'sales.view': true, 'sales.sell': true, 'sales.items': true});
    Map<String, dynamic> pages(Map<String, bool> elPerms) => {
          'success': true,
          'routing': true,
          'writes': true,
          'companies': [
            {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0,
              'employee_id': 11, 'current': true, 'primary': true, 'writes': true, 'permissions': {'sales.view': true, 'sales.sell': true, 'sales.items': true}},
            {'key': _kEl, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'u1', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'currency': 'IQD',
              'color_index': 3, 'employee_id': 13, 'current': false, 'primary': false, 'writes': false, 'permissions': elPerms},
          ],
        };
    // (أ) بلا sales.view في صفحة ايرث لنك ⇒ لا سؤال متجرها
    MergedMode.reset();
    MergedMode.fetchEmployeeRaw = () async => pages({'sales.view': false});
    expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    expect(MergedMode.employeeSession, isTrue);
    MergedMode.focus.value = _kEl;
    await openSales(t);
    expect(srv.asked.where((a) => a.contains(_store)), isEmpty, reason: 'لا متجر لصفحةٍ بلا عرض المبيعات: ${srv.asked}');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
    // (ب) بصلاحيّتها لكنّها ليست صفحته الحاليّة ⇒ التبويب للعرض: القرارات مقفلة ولا كتابة
    MergedMode.reset();
    MergedMode.fetchEmployeeRaw = () async => pages({'sales.view': true, 'sales.sell': true, 'sales.items': true});
    expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    MergedMode.focus.value = _kEl;
    srv.asked.clear();
    // وخادمها يعلن إدارة المعروضات (٢٦ ديسمبر) — صفحةٌ ليست صفحته الحاليّة تبقى مقفلةً بسببها
    srv.itemsRouted = true;
    await openSales(t);
    await toStore(t);
    expect(keyed('$_store/orders').toSet(), {_kEl});
    await t.ensureVisible(find.byKey(const ValueKey('store-accept-71')));
    await t.tap(find.byKey(const ValueKey('store-accept-71')));
    await settleReal(t, 4);
    expect(srv.writes, isEmpty, reason: '${srv.writes}');
    expect(find.byKey(const ValueKey('store-items-routed-lock')), findsOneWidget, reason: 'المعروضات مقفلةٌ بسبب الصفحة ولو أعلن الخادم');
    await t.ensureVisible(find.byKey(const ValueKey('store-edit-7')));
    await t.tap(find.byKey(const ValueKey('store-edit-7')));
    await settleReal(t, 4);
    expect(find.text('المادّة بالمتجر'), findsNothing, reason: 'لا ورقة تعديل');
    expect(t.widget<Switch>(find.byKey(const ValueKey('store-visible-7'))).onChanged, isNull);
    expect(srv.writes, isEmpty, reason: '${srv.writes}');
    await settleReal(t, 20);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('١٠ الواجهة البرمجيّة: الطلبات تقرأ routed_writes، ومفتاحٌ ليس مفتاح شركة لا يُرسل به شيء (لا يذهب للمفتوحة باسم غيرها)', (t) async {
    await up(t, focus: null);
    for (final (flag, want) in [(true, true), (false, false), (null, null)]) {
      srv.storeWrites = flag;
      final r = await t.runAsync(() => PortalStoreApi.orders(all: false, companyKey: _kEl));
      expect(r!.routedWrites, want, reason: 'routed_writes=$flag');
      expect(r.orders!.map((o) => o.id), [71, 72]);
    }
    final o = await t.runAsync(() => PortalStoreApi.orders(all: false));
    expect(o!.routedWrites, isNull, reason: 'المفتوحة بلا الحقل');
    expect(o.orders!.single.id, 7);
    final v = await t.runAsync(() => PortalStoreApi.view(companyKey: _kEl));
    expect(v!.view!.items.single.itemId, 7);
    expect(keyed(_store).toSet(), {_kEl, '-'});

    srv.asked.clear();
    const bad = 'ايرث لنك';
    final r1 = await t.runAsync(() => PortalStoreApi.view(companyKey: bad));
    final r2 = await t.runAsync(() => PortalStoreApi.orders(all: false, companyKey: bad));
    final r3 = await t.runAsync(() => PortalStoreApi.receipt(72, companyKey: bad));
    final r4 = await t.runAsync(() => PortalStoreApi.accept(71, companyKey: bad));
    final r5 = await t.runAsync(() => PortalStoreApi.reject(71, 'x', companyKey: bad));
    final r6 = await t.runAsync(() => PortalStoreApi.done(71, saleId: 3, companyKey: bad));
    // وفحص المبيعات كذلك (كان يذهب للمفتوحة فيُقرأ إعلانها لغيرها) — وبمفتاحٍ صالح يقرأ إعلان شركته
    final r7 = await t.runAsync(() => SalesApi.probe(companyKey: bad));
    expect(srv.asked, isEmpty, reason: 'لا طلب بمفتاحٍ غير صالح: ${srv.asked}');
    expect(r7, isNull);
    for (final (flag, want) in [(true, true), (false, false), (null, null)]) {
      srv.twRouted = flag;
      final p = await t.runAsync(() => SalesApi.probe(companyKey: _kEl));
      expect((p!.transferAvailable, p.transferRoutedWrites), (true, want), reason: 'routed_writes=$flag');
      expect(p.transferNames, ['حوالة ايرث']);
    }
    final po = await t.runAsync(() => SalesApi.probe());
    expect(po!.transferRoutedWrites, isNull, reason: 'المفتوحة بلا الحقل');
    expect(po.transferNames, ['حوالة المفتوحة']);
    expect(keyed('/api/v2/sales/probe'), [_kEl, _kEl, _kEl, '-']);
    expect((r1!.view, r2!.orders, r3!.bytes), (null, null, null));
    expect(r1.error, isNotNull);
    for (final w in [r4!, r5!, r6!]) {
      expect(w.ok, isFalse);
      expect(w.message, 'تعذّر تحديد الشركة — أغلق القسم وافتحه من جديد');
    }
    // إعلان إدارة المعروضات (٢٦ ديسمبر): يُقرأ من قراءة المتجر الموجَّهة وحدها — والمفتوحة بلاه
    for (final (flag, want) in [(true, true), (false, false), (null, null)]) {
      srv.itemsRouted = flag;
      final rv = await t.runAsync(() => PortalStoreApi.view(companyKey: _kEl));
      expect(rv!.view!.routedItems, want, reason: 'routed_items=$flag');
    }
    final ov = await t.runAsync(() => PortalStoreApi.view());
    expect(ov!.view!.routedItems, isNull, reason: 'المفتوحة بلا الحقل');
    // ومفتاحٌ ليس مفتاح شركة لا يحفظ معروضةً ولا صورة
    srv.asked.clear();
    for (final w in [
      await t.runAsync(() => PortalStoreApi.saveItem(7, visible: false, companyKey: bad)),
      await t.runAsync(() => PortalStoreApi.addImage(7, 'data:image/png;base64,AA==', companyKey: bad)),
      await t.runAsync(() => PortalStoreApi.removeImage(901, companyKey: bad)),
    ]) {
      expect(w!.ok, isFalse);
      expect(w.message, 'تعذّر تحديد الشركة — أغلق القسم وافتحه من جديد');
    }
    expect(srv.asked, isEmpty, reason: 'لا طلب بمفتاحٍ غير صالح: ${srv.asked}');
    await down(t);
  });
}
