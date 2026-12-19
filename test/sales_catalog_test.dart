import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/sales_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/screens/sales/camera_scan.dart';
import 'package:rad_mysvcs/screens/sales/sales_screen.dart';
import 'package:rad_mysvcs/services/barcode_scanner.dart';
import 'package:rad_mysvcs/services/label_print.dart';
import 'package:rad_mysvcs/services/sale_categories.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «الأفرع» والكود والمسح والملصق في المبيعات (١٩ ديسمبر — المالك: «أفرع مخزون بها أفرع» ⇒ «أقسامٌ للموادّ»، و«بحث عن مادة …
/// بيع مادة … توليد باركود وطباعته»، و«جهاز الباركود ريدر هم دعمه»). الخادم /api/v2/sales/categories و`category_id`/`code_auto`،
/// والويب lib/sales-categories.ts + lib/barcode-scanner.ts — السلوك نفسه.
class _CatServer implements HttpClientAdapter {
  _CatServer(this.inner);
  final HttpClientAdapter inner;

  /// خادمٌ أقدم بلا «الأفرع» ⇒ ٤٠٤.
  bool categories = true;
  final writes = <(String, String, Object?)>[];

  static Map<String, dynamic> item(int id, String name, String? code, int? cat,
          {String unit = 'piece', num qty = 3, num price = 25000, num cost = 20000}) =>
      {
        'id': id, 'name': name, 'code': code, 'unit': unit, 'unit_label': unit == 'meter' ? 'متر' : 'قطعة',
        'sale_price': price, 'cost_avg': cost, 'qty': qty, 'stock_value': qty * cost, 'margin': price - cost,
        'active': true, 'category_id': cat,
      };

  static final items = [
    item(11, 'راوتر TP-Link Archer C6', '6935364072650', 3, qty: 4, price: 45000, cost: 38000),
    item(12, 'راوتر Tenda F3', 'MS-00012', 2),
    item(13, 'راوتر Mercusys MR30G', null, 2, qty: 0, price: 30000, cost: 26000),
    item(14, 'كيبل Cat6', 'CAT6-305', 4, unit: 'meter', qty: 305, price: 500, cost: 300),
    item(16, 'محوّل كهرباء 12V', null, null, price: 5000, cost: 3000),
  ];

  static Map<String, dynamic> cat(int id, int? parent, String name, int sort, int items, num value) =>
      {'id': id, 'parent_id': parent, 'name': name, 'sort': sort, 'items': items, 'qty': items, 'stock_value': value};

  static final cats = [
    cat(1, null, 'أجهزة', 1, 0, 0),
    cat(2, 1, 'راوترات', 1, 2, 60000),
    cat(3, 2, 'TP-Link', 1, 1, 152000),
    cat(4, null, 'كيبلات', 2, 1, 91500),
    cat(5, null, 'ملحقات', 3, 0, 0),
  ];

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final m = o.method.toUpperCase();
    final get = m == 'GET';
    if (o.path == '/api/v2/sales/probe') {
      return _json(200, {'success': true, 'enabled': true, 'can': {'view': true, 'sell': true, 'items': true, 'void': true}});
    }
    if (o.path == '/api/v2/sales/items' && get) {
      return _json(200, {
        'success': true, 'enabled': true, 'data': items,
        'totals': {'count': items.length, 'stock_value': 425500, 'out_of_stock': 1},
      });
    }
    if (o.path == '/api/v2/sales/categories' && get) {
      if (!categories) return _json(404, {'success': false, 'message': 'Not found'});
      return _json(200, {
        'success': true, 'enabled': true, 'data': cats,
        'uncategorized': {'items': 1, 'qty': 3, 'stock_value': 9000}, 'max_depth': 4,
      });
    }
    if (o.path == '/api/v2/sales' && get) {
      return _json(200, {
        'success': true, 'enabled': true, 'data': const [],
        'totals': {'count': 0, 'revenue': 0, 'cost': 0, 'profit': 0, 'cash': 0, 'debt': 0}, 'unresolved': 0,
      });
    }
    if (o.path.startsWith('/api/v2/sales') && !get) {
      writes.add((m, o.path, o.data));
      final body = o.data is Map ? Map<String, dynamic>.from(o.data as Map) : const <String, dynamic>{};
      if (m == 'PUT' && o.path.startsWith('/api/v2/sales/items/') && body['code_auto'] == true) {
        return _json(200, {'success': true, 'data': {'id': 13, 'code': 'MS-00013'}});
      }
      return _json(200, {'success': true, 'data': {'id': 9}});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

List<SaleCategory> _tree() => _CatServer.cats.map((c) => SaleCategory.fromJson(c)!).toList();

var _clock = 0;

LogicalKeyboardKey _keyOf(String ch) {
  final c = ch.toLowerCase().codeUnitAt(0);
  if (c >= 0x61 && c <= 0x7a) return LogicalKeyboardKey.findKeyByKeyId(LogicalKeyboardKey.keyA.keyId + c - 0x61)!;
  if (c >= 0x30 && c <= 0x39) return LogicalKeyboardKey.findKeyByKeyId(LogicalKeyboardKey.digit0.keyId + c - 0x30)!;
  if (ch == '-') return LogicalKeyboardKey.minus;
  throw ArgumentError(ch);
}

/// قارئٌ يكتب [code] كلوحة مفاتيح: محرفٌ كلّ [gapMs] ثمّ Enter.
Future<void> _scan(WidgetTester t, String code, {int gapMs = 5}) async {
  for (final ch in code.split('')) {
    _clock += gapMs;
    final k = _keyOf(ch);
    await t.sendKeyDownEvent(k, character: ch);
    await t.sendKeyUpEvent(k);
  }
  _clock += gapMs;
  await t.sendKeyEvent(LogicalKeyboardKey.enter);
}

Finder _inSheet(Finder f) => find.descendant(of: find.byType(DesignSheet).last, matching: f);

/// كتابةٌ سجّلها الخادم: الطريقة والمسار والجسم (الخرائط بمحتواها — السجلّات تقارنها بالهويّة).
void _expectWrite((String, String, Object?) w, String method, String path, Object? body) {
  expect(w.$1, method);
  expect(w.$2, path);
  expect(w.$3, body);
}

void main() {
  setUpAll(visualSetUpAll);

  group('الأفرع — دوالٌّ نقيّة (كالويب)', () {
    test('المسار والاسم، وموادّ الفرع مع ذرّيّته، وترتيب الشجرة', () {
      final c = _tree();
      expect(SaleCategoryTree.pathOf(c, 3).map((x) => x.name), ['أجهزة', 'راوترات', 'TP-Link']);
      expect(SaleCategoryTree.label(c, 3), 'أجهزة › راوترات › TP-Link');
      expect(SaleCategoryTree.label(c, null), 'بلا فرع');
      expect(SaleCategoryTree.label(c, 99), 'بلا فرع', reason: 'فرعٌ مجهول');
      final t1 = SaleCategoryTree.subtreeTotals(c, 1);
      expect((t1.items, t1.stockValue), (3, 212000), reason: 'أجهزة = راوترات (٢) + TP-Link (١)');
      expect(SaleCategoryTree.options(c).map((o) => o.label),
          ['أجهزة', 'أجهزة › راوترات', 'أجهزة › راوترات › TP-Link', 'كيبلات', 'ملحقات']);
      expect(SaleCategoryTree.childrenOf(c, null).map((x) => x.name), ['أجهزة', 'كيبلات', 'ملحقات']);
      // حلقةٌ تالفة لا تدور
      final loop = [const SaleCategory(id: 1, parentId: 2, name: 'أ'), const SaleCategory(id: 2, parentId: 1, name: 'ب')];
      expect(SaleCategoryTree.pathOf(loop, 1).length, 2);
    });

    test('أماكن النقل: لا تحت ذرّيّته ولا أعمق من الحدّ؛ والجديد يقبل ما عمقه دون الحدّ', () {
      final c = _tree();
      expect(SaleCategoryTree.parentChoices(c, 4, movingId: 1).map((o) => o.id), [4, 5],
          reason: 'أجهزة بارتفاع ٣ — لا تحت نفسها ولا ذرّيّتها، وكيبلات/ملحقات (عمق ١) + ٣ = ٤');
      expect(SaleCategoryTree.parentChoices(c, 3, movingId: 1), isEmpty, reason: 'حدٌّ ٣ ⇒ أعلى المستويات وحده');
      expect(SaleCategoryTree.parentChoices(c, 4).map((o) => o.id), [1, 2, 3, 4, 5]);
      expect(SaleCategoryTree.parentChoices(c, 3).map((o) => o.id), [1, 2, 4, 5], reason: 'TP-Link بعمق ٣ لا يأخذ رابعاً بحدّ ٣');
    });

    test('نصّ الحذف كالخادم: الأعلى ⇒ موادّه «بلا فرع» وأفرعه أعلى المستويات؛ غيره ⇒ إلى أبيه', () {
      final c = _tree();
      expect(SaleCategoryTree.afterDeleteText(c, c[0]), 'موادّه تصير «بلا فرع» وأفرعه تصير في أعلى المستويات');
      expect(SaleCategoryTree.afterDeleteText(c, c[4], done: true), 'موادّه صارت «بلا فرع»');
      expect(SaleCategoryTree.afterDeleteText(c, c[1]), 'موادّه وأفرعه تصير في «أجهزة»');
      expect(SaleCategoryTree.afterDeleteText(c, c[2], done: true), 'موادّه صارت في «أجهزة › راوترات»');
    });

    test('الكود: مطابقةٌ تامّة بلا حساسيّة حالة ولا فراغات، وعزله في الجملة لا ينكسر عند شرطته', () {
      final items = _CatServer.items.map((j) => SaleItem.fromJson(j)!).toList();
      expect(SaleCategoryTree.findByCode(items, ' cat6-305 ')?.id, 14);
      expect(SaleCategoryTree.findByCode(items, 'MS-0001'), isNull, reason: 'لا مطابقة جزئيّة');
      expect(SaleCategoryTree.findByCode(items, ''), isNull);
      expect(SaleCategoryTree.codeInText('MS-00013'), '\u2066MS-\u206000013\u2069');
      expect(items.firstWhere((i) => i.id == 16).categoryId, isNull);
      expect(items.firstWhere((i) => i.id == 12).categoryId, 2);
    });
  });

  group('قارئ الباركود — المنطق النقيّ', () {
    test('سريعٌ ثمّ Enter ⇒ كود؛ كتابة إنسان أو قصير أو Enter متأخّر ⇒ لا شيء؛ Shift لا يقطع', () {
      String? run(String code, {int gap = 5, int enterGap = 5, int min = 4}) {
        final b = ScanBuffer(minLen: min);
        var t = 0;
        String? out;
        for (final ch in code.split('')) {
          t += gap;
          out = b.feed(char: ch, at: Duration(milliseconds: t));
        }
        t += enterGap;
        return b.feed(enter: true, at: Duration(milliseconds: t)) ?? out;
      }

      expect(run('MS-00012'), 'MS-00012');
      expect(run('Tenda', gap: 120), isNull, reason: 'إنسانٌ يكتب');
      expect(run('M12'), isNull, reason: 'أقصر من ٤');
      expect(run('MS-00012', enterGap: 200), isNull, reason: 'Enter بعد توقّف ⇒ ليس من القارئ');
      final b = ScanBuffer();
      var t = 0;
      for (final k in ['M', null, 'S', '-', '1', '2']) {
        t += 5;
        if (k == null) {
          b.feed(modifier: true, at: Duration(milliseconds: t));
        } else {
          b.feed(char: k, at: Duration(milliseconds: t));
        }
      }
      expect(b.feed(enter: true, at: Duration(milliseconds: t + 5)), 'MS-12', reason: 'Shift قبل الحرف الكبير لا يقطع');
      final c = ScanBuffer();
      c.feed(char: 'A', at: const Duration(milliseconds: 5));
      c.feed(char: 'B', at: const Duration(milliseconds: 10));
      c.feed(at: const Duration(milliseconds: 15)); // سهمٌ بلا محرف
      c.feed(char: 'C', at: const Duration(milliseconds: 20));
      c.feed(char: 'D', at: const Duration(milliseconds: 25));
      expect(c.feed(enter: true, at: const Duration(milliseconds: 30)), isNull, reason: 'مفتاحٌ بلا محرف يقطع القراءة');
    });
  });

  group('قارئ الباركود — بالواجهة', () {
    setUp(() {
      _clock = 0;
      BarcodeScanner.debugReset();
      BarcodeScanner.debugClock = () => Duration(milliseconds: _clock);
    });
    tearDown(BarcodeScanner.debugReset);

    testWidgets('Enter الذي أكمل القراءة لا يضغط الزرّ المركَّز؛ وEnter باليد يضغطه', (t) async {
      var pressed = 0;
      final codes = <String>[];
      await t.pumpWidget(MaterialApp(
        home: BarcodeScanScope(
          onScan: codes.add,
          child: Scaffold(
            body: Center(child: FilledButton(autofocus: true, onPressed: () => pressed++, child: const Text('زرّ'))),
          ),
        ),
      ));
      await t.pump();
      await _scan(t, 'ABC123');
      await t.pump();
      expect(codes, ['ABC123']);
      expect(pressed, 0, reason: 'Enter القارئ مبتلَع قبل اختصار التفعيل');
      _clock += 800;
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(pressed, 1, reason: 'Enter باليد كما كان');
    });

    testWidgets('ما كتبه القارئ في خانةٍ مركَّزة يُمسح منها، وما كتبه الإنسان يبقى', (t) async {
      final ctrl = TextEditingController();
      addTearDown(ctrl.dispose);
      final codes = <String>[];
      await t.pumpWidget(MaterialApp(
        home: BarcodeScanScope(
          onScan: codes.add,
          child: Scaffold(body: TextField(controller: ctrl, autofocus: true)),
        ),
      ));
      await t.pump();
      await t.enterText(find.byType(TextField), 'TendaMS-0001');
      await t.pump();
      await _scan(t, 'MS-0001');
      await t.pump(const Duration(milliseconds: 200));
      expect(codes, ['MS-0001']);
      expect(ctrl.text, 'Tenda');
    });

    testWidgets('الأعلى يأخذ الكود وحده، والمعطَّل لا، وصفحةٌ تحت نافذةٍ مفتوحة لا', (t) async {
      final page = <String>[];
      final top = <String>[];
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(MaterialApp(
        navigatorKey: nav,
        home: BarcodeScanScope(onScan: page.add, child: const Scaffold(body: Text('الصفحة'))),
      ));
      await _scan(t, 'P-0001');
      expect(page, ['P-0001']);
      // نافذةٌ فوقها بلا قارئ ⇒ لا أحد
      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('فوق'))));
      await t.pumpAndSettle();
      await _scan(t, 'P-0002');
      expect(page, ['P-0001'], reason: 'الصفحة ليست في الأعلى');
      // نافذةٌ بقارئها ⇒ هي
      nav.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => BarcodeScanScope(onScan: top.add, child: const Scaffold(body: Text('بقارئ')))));
      await t.pumpAndSettle();
      await _scan(t, 'T-0001');
      expect(page.length, 1);
      expect(top, ['T-0001']);
      nav.currentState!.pop();
      nav.currentState!.pop();
      await t.pumpAndSettle();
      await _scan(t, 'P-0003');
      expect(page, ['P-0001', 'P-0003']);
      expect(BarcodeScanner.debugRegistrations, 1);
      await t.pumpWidget(const SizedBox());
      expect(BarcodeScanner.debugRegistrations, 0);
    });
  });

  group('الواجهة البرمجيّة', () {
    tearDown(visualTearDown);

    testWidgets('الأفرع: القراءة، و٤٠٤ ⇒ بلا أفرع؛ والكتابات بأجسامها', (t) async {
      final server = _CatServer(await visualSetUp(s1bSasOwner));
      ApiClient.dio.httpClientAdapter = server;
      final r = (await t.runAsync(() => SalesApi.categories(companyKey: null)))!;
      expect((r.page?.categories.length, r.page?.maxDepth, r.page?.uncategorizedItems), (5, 4, 1));
      server.categories = false;
      final old = (await t.runAsync(() => SalesApi.categories(companyKey: null)))!;
      expect(old.page, isNull);
      await t.runAsync(() async {
        await SalesApi.createCategory(name: 'سويتشات', parentId: 1, companyKey: null);
        await SalesApi.updateCategory(5, {'name': 'ملحقات وأدوات', 'parent_id': null}, companyKey: null);
        await SalesApi.deleteCategory(5, companyKey: null);
        await SalesApi.createItem(name: 'راوتر', salePrice: 1000, categoryId: 2, codeAuto: true, companyKey: null);
        await SalesApi.createItem(name: 'كيبل', salePrice: 500, code: 'X1', codeAuto: true, companyKey: null);
      });
      final g = (await t.runAsync(() => SalesApi.generateCode(13, companyKey: null)))!;
      expect((g.ok, g.code), (true, 'MS-00013'));
      expect(server.writes.length, 6);
      _expectWrite(server.writes[0], 'POST', '/api/v2/sales/categories', {'name': 'سويتشات', 'parent_id': 1});
      _expectWrite(server.writes[1], 'PUT', '/api/v2/sales/categories/5', {'name': 'ملحقات وأدوات', 'parent_id': null});
      _expectWrite(server.writes[2], 'DELETE', '/api/v2/sales/categories/5', null);
      _expectWrite(server.writes[3], 'POST', '/api/v2/sales/items',
          {'name': 'راوتر', 'sale_price': 1000, 'unit': 'piece', 'category_id': 2, 'code_auto': true});
      _expectWrite(server.writes[4], 'POST', '/api/v2/sales/items', {'name': 'كيبل', 'sale_price': 500, 'unit': 'piece', 'code': 'X1'});
      _expectWrite(server.writes[5], 'PUT', '/api/v2/sales/items/13', {'code_auto': true});
    });
  });

  group('الملصق', () {
    test('Code128 لما يحمله وإلّا QR؛ والعدد بتمييزه؛ والمستند بعدد النسخ', () async {
      expect(LabelPrint.kindOf('MS-00012', LabelCode.barcode), LabelCode.barcode);
      expect(LabelPrint.kindOf('راوتر-1', LabelCode.barcode), LabelCode.qr, reason: 'حروفٌ عربيّة لا يحملها الباركود');
      expect(LabelPrint.kindOf('MS-00012', LabelCode.qr), LabelCode.qr);
      expect(
          [1, 2, 3, 10, 11, 500].map(LabelPrint.printLabel).toList(),
          ['اطبع ملصقاً واحداً', 'اطبع ملصقين', 'اطبع 3 ملصقات', 'اطبع 10 ملصقات', 'اطبع 11 ملصقاً', 'اطبع 500 ملصقاً']);
      String money(num v) => 'IQD $v';
      final theme = pw.ThemeData.base();
      final items = [(name: 'Tenda F3', code: 'MS-00012', price: 25000)];
      final label = await LabelPrint.build(
          items: items, copies: 3, paper: LabelPaper.label50x30, code: LabelCode.barcode, showPrice: true, money: money, theme: theme);
      expect(label.document.pdfPageList.pages.length, 3, reason: 'طابعة الملصقات: ملصقٌ لكلّ صفحة');
      final roll = await LabelPrint.build(
          items: items, copies: 3, paper: LabelPaper.receipt58, code: LabelCode.qr, showPrice: false, money: money, theme: theme);
      await roll.save();
      expect(roll.document.pdfPageList.pages.length, 1, reason: 'لفّة الوصولات: الملصقات تحت بعضها');
      final many = await LabelPrint.build(
          items: items, copies: 9999, paper: LabelPaper.label50x30, code: LabelCode.barcode, showPrice: true, money: money, theme: theme);
      expect(many.document.pdfPageList.pages.length, kMaxLabelCopies, reason: 'سقف ٥٠٠');
    });
  });

  group('الشاشة', () {
    setUp(() {
      _clock = 0;
      BarcodeScanner.debugReset();
      BarcodeScanner.debugClock = () => Duration(milliseconds: _clock);
    });
    tearDown(() async {
      BarcodeScanner.debugReset();
      await visualTearDown();
    });

    Future<_CatServer> open(WidgetTester t, {bool cats = true}) async {
      final server = _CatServer(await visualSetUp(s1bSasOwner))..categories = cats;
      ApiClient.dio.httpClientAdapter = server;
      await pumpVisual(t, phoneTall, home: (_) => const SalesScreen());
      await settle(t, seconds: 2);
      await t.tap(find.text('الموادّ والمخزون'));
      await settle(t, seconds: 1);
      return server;
    }

    testWidgets('التصفّح: «كلّ الموادّ» بأفرعها وما بلا فرع؛ الفرع بأبنائه وموادّه؛ والبحث بالمسار', (t) async {
      await open(t);
      expect(find.byKey(const ValueKey('sales-cat-crumb-root')), findsOneWidget);
      for (final id in [1, 4, 5]) {
        expect(find.byKey(ValueKey('sales-cat-$id')), findsOneWidget);
      }
      expect(find.text('IQD 212,000'), findsOneWidget, reason: 'أجهزة بذرّيّتها');
      expect(find.text('بلا فرع (1)'), findsOneWidget);
      expect(find.textContaining('محوّل كهرباء 12V'), findsOneWidget);
      expect(find.textContaining('راوتر Tenda F3'), findsNothing);
      await t.tap(find.byKey(const ValueKey('sales-cat-1')));
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('sales-cat-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('sales-cat-empty')), findsOneWidget, reason: 'لا موادّ مباشرةً في أجهزة');
      await t.tap(find.byKey(const ValueKey('sales-cat-2')));
      await settle(t, seconds: 1);
      expect(find.text('موادّ «راوترات» نفسها (2)'), findsOneWidget);
      expect(find.textContaining('راوتر Tenda F3'), findsOneWidget);
      expect(find.byKey(const ValueKey('sales-cat-3')), findsOneWidget);
      // البحث: الموادّ كلّها، ومسار الفرع تحت الاسم
      await t.enterText(find.byType(TextField).first, 'Archer');
      await settle(t, seconds: 1);
      expect(find.textContaining('أجهزة › راوترات › TP-Link'), findsOneWidget);
      expect(find.byKey(const ValueKey('sales-cat-crumb-root')), findsNothing);
      await settle(t, seconds: 4);
      expect(t.takeException(), isNull);
    });

    testWidgets('فرعٌ جديد داخل المفتوح، وتعديل الاسم، وحذفٌ بتأكيدٍ يقول أين تذهب الموادّ', (t) async {
      final server = await open(t);
      await t.tap(find.byKey(const ValueKey('sales-cat-1')));
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('sales-cat-add')));
      await settle(t, seconds: 1);
      expect(find.text('فرعٌ جديد'), findsOneWidget);
      expect(_inSheet(find.textContaining('أجهزة')), findsWidgets, reason: 'مكانه الفرع المفتوح');
      await t.enterText(_inSheet(find.byType(TextField)).first, 'سويتشات');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('sales-cat-save')));
      await settle(t, seconds: 1);
      _expectWrite(server.writes.last, 'POST', '/api/v2/sales/categories', {'name': 'سويتشات', 'parent_id': 1});
      await t.tap(find.byKey(const ValueKey('sales-cat-crumb-root')));
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('sales-cat-edit-5')));
      await settle(t, seconds: 1);
      await t.enterText(_inSheet(find.byType(TextField)).first, 'ملحقات وأدوات');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('sales-cat-save')));
      await settle(t, seconds: 1);
      _expectWrite(server.writes.last, 'PUT', '/api/v2/sales/categories/5', {'name': 'ملحقات وأدوات'});
      await t.tap(find.byKey(const ValueKey('sales-cat-edit-1')));
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('sales-cat-delete')));
      await settle(t, seconds: 1);
      expect(find.textContaining('موادّه تصير «بلا فرع» وأفرعه تصير في أعلى المستويات'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('sales-cat-delete-confirm')));
      await settle(t, seconds: 1);
      _expectWrite(server.writes.last, 'DELETE', '/api/v2/sales/categories/1', null);
      await settle(t, seconds: 4);
      expect(t.takeException(), isNull);
    });

    testWidgets('مادّةٌ جديدة من فرعٍ مفتوح: فرعها مسبقاً و«ولّد كوداً» يُرسلان', (t) async {
      final server = await open(t);
      await t.tap(find.byKey(const ValueKey('sales-cat-1')));
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('sales-cat-2')));
      await settle(t, seconds: 1);
      await t.tap(find.byType(FloatingActionButton));
      await settle(t, seconds: 1);
      expect(find.descendant(of: find.byKey(const ValueKey('sales-item-cat')), matching: find.textContaining('راوترات')),
          findsOneWidget);
      final fields = _inSheet(find.byType(TextField));
      await t.enterText(fields.at(0), 'راوتر Huawei AX2');
      await t.enterText(fields.at(1), '32000');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('sales-item-code-auto')));
      await t.pump();
      expect(find.textContaining('يُولَّد عند الحفظ'), findsOneWidget);
      await t.tap(find.text('إضافة المادّة'));
      await settle(t, seconds: 1);
      final w = server.writes.last;
      expect((w.$1, w.$2), ('POST', '/api/v2/sales/items'));
      final body = w.$3 as Map;
      expect((body['category_id'], body['code_auto'], body['sale_price']), (2, true, 32000));
      await settle(t, seconds: 4);
      expect(t.takeException(), isNull);
    });

    testWidgets('المسح: كودٌ معروف ⇒ المادّة و«بيع» بسطرها، ومسحٌ آخر بالبيع يزيدها، وكودٌ مجهول بالبيع ينبّه', (t) async {
      await open(t);
      await _scan(t, 'MS-00012');
      await settle(t, seconds: 1);
      expect(find.text('وُجدت المادّة'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('sales-scan-name'))).data, contains('راوتر Tenda F3'));
      await t.tap(find.descendant(of: find.byKey(const ValueKey('sales-scan-sell')), matching: find.text('بيع')));
      await settle(t, seconds: 1);
      String qtyOf() => t.widgetList<EditableText>(_inSheet(find.byType(EditableText))).first.controller.text;
      expect(qtyOf(), '1');
      await _scan(t, 'MS-00012');
      await settle(t, seconds: 1);
      expect(qtyOf(), '2', reason: 'السطر نفسه قطعةً أخرى');
      await _scan(t, 'ZZ-99999');
      await settle(t, seconds: 1);
      expect(find.textContaining('لا يطابق مادّةً فعّالة'), findsOneWidget);
      expect(find.text('وُجدت المادّة'), findsNothing, reason: 'نافذة البيع تأخذ الكود لا الصفحة');
      await settle(t, seconds: 4);
      expect(t.takeException(), isNull);
    });

    testWidgets('المسح: كودٌ جديد ⇒ «أسنده لمادّة موجودة» يرسل الكود لها', (t) async {
      final server = await open(t);
      await _scan(t, '6901443400017');
      await settle(t, seconds: 1);
      expect(find.text('كودٌ لم يُسجَّل بعد'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('sales-scan-assign-pick')));
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('sales-cat-pick-13')));
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('sales-scan-assign')));
      await settle(t, seconds: 1);
      _expectWrite(server.writes.last, 'PUT', '/api/v2/sales/items/13', {'code': '6901443400017'});
      await settle(t, seconds: 4);
      expect(t.takeException(), isNull);
    });

    testWidgets('الملصق: مادّةٌ بلا كود ⇒ «ولّد كوداً» ثمّ المعاينة بكودها', (t) async {
      final server = await open(t);
      await t.tap(find.byKey(const ValueKey('sales-cat-1')));
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('sales-cat-2')));
      await settle(t, seconds: 1);
      await t.ensureVisible(find.byKey(const ValueKey('sales-item-label-13')));
      await t.tap(find.byKey(const ValueKey('sales-item-label-13')));
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('sales-label-preview')), findsNothing);
      await t.tap(find.byKey(const ValueKey('sales-label-generate')));
      await settle(t, seconds: 1);
      _expectWrite(server.writes.last, 'PUT', '/api/v2/sales/items/13', {'code_auto': true});
      expect(find.byKey(const ValueKey('sales-label-preview')), findsOneWidget);
      expect(find.text('MS-00013'), findsOneWidget);
      await settle(t, seconds: 4);
      expect(t.takeException(), isNull);
    });

    testWidgets('الكاميرا (الهاتف): بالصفحة ⇒ نتيجة المسح؛ بنافذة البيع ⇒ سطرٌ جديد؛ بنافذة المادّة ⇒ خانة الكود', (t) async {
      final codes = ['MS-00012', 'CAT6-305', '6901443400017'];
      CameraScan.debugAvailable = true;
      CameraScan.debugOpen = (_) async => codes.removeAt(0);
      addTearDown(() {
        CameraScan.debugAvailable = null;
        CameraScan.debugOpen = null;
      });
      await open(t);
      await t.tap(find.byKey(const ValueKey('sales-camera-scan')));
      await settle(t, seconds: 1);
      expect(find.text('وُجدت المادّة'), findsOneWidget);
      await t.tap(find.descendant(of: find.byKey(const ValueKey('sales-scan-sell')), matching: find.text('بيع')));
      await settle(t, seconds: 1);
      await t.ensureVisible(find.byKey(const ValueKey('sale-camera-scan')));
      await t.tap(find.byKey(const ValueKey('sale-camera-scan')));
      await settle(t, seconds: 1);
      expect(_inSheet(find.textContaining('كيبل Cat6')), findsWidgets, reason: 'الكاميرا تضيف المادّة لسلّة البيع');
      Navigator.of(t.element(find.byType(DesignSheet).last)).pop();
      await settle(t, seconds: 1);
      await t.tap(find.byType(FloatingActionButton));
      await settle(t, seconds: 1);
      await t.ensureVisible(find.byKey(const ValueKey('item-camera-scan')));
      await t.tap(find.byKey(const ValueKey('item-camera-scan')));
      await settle(t, seconds: 1);
      final texts = t.widgetList<EditableText>(_inSheet(find.byType(EditableText))).map((e) => e.controller.text).toList();
      expect(texts, contains('6901443400017'));
      await settle(t, seconds: 4);
      expect(t.takeException(), isNull);
    });

    testWidgets('خادمٌ بلا أفرع: القائمة كما كانت، ولا حقل فرعٍ ولا «ولّد كوداً»، والمسح يعمل', (t) async {
      await open(t, cats: false);
      expect(find.byKey(const ValueKey('sales-cat-crumb-root')), findsNothing);
      expect(find.textContaining('راوتر Tenda F3'), findsOneWidget);
      await t.tap(find.byType(FloatingActionButton));
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('sales-item-cat')), findsNothing);
      expect(find.byKey(const ValueKey('sales-item-code-auto')), findsNothing);
      Navigator.of(t.element(find.byType(DesignSheet).last)).pop();
      await settle(t, seconds: 1);
      await _scan(t, 'CAT6-305');
      await settle(t, seconds: 1);
      expect(find.text('وُجدت المادّة'), findsOneWidget);
      await settle(t, seconds: 4);
      expect(t.takeException(), isNull);
    });
  });
}
