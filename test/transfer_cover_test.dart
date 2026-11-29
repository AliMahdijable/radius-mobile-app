import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/settlements_api.dart';
import 'package:rad_mysvcs/api/transfer_pay_api.dart';
import 'package:rad_mysvcs/screens/reports/v2/cash_by_via_card.dart';
import 'package:rad_mysvcs/screens/settlements/settle_widgets.dart';
import 'package:rad_mysvcs/screens/settlements/transfer_pots.dart';
import 'package:rad_mysvcs/screens/settlements/tw_cover_line.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'sim_el/sim_harness.dart';

/// «لمن السحب» (٢٩ نوفمبر — المالك على سطر «ماستر — سحب من الحوالات» بالتسوية: «لا بالتقارير ولا بالتسويه يكول ولا الفتره الزمنيه مال
/// منو… مايعرف هاي الي سحبهن للصندوق مال اي يوزر»). الخادم: GET /api/v2/transfer-pots/covers?ids= ⇒ لكلّ سحبٍ الحوالات التي غطّاها
/// (FIFO لكلّ طريقة). هنا: نصّ السطر، أيّ السحوبات تُطلب (لا الملغى ولا سطر الإلغاء ولا شركةٌ موجَّهة)، القائمة تحت الصفّ كلّه بعرضه
/// (العربيّ ثمّ اليوزر، والجزء بمبلغه)، «لمن؟» بالتقرير الماليّ بسحوبات الفترة وحدها، وخادمٌ أقدم بلا المسار ⇒ لا سطر.
int _b(int d, int h, [int m = 0]) => DateTime.utc(2026, 11, d, h - 3, m).millisecondsSinceEpoch;

final _cover7 = {
  'count': 3, 'from_ms': _b(25, 10), 'to_ms': _b(27, 18, 47), 'total': 135000, 'unmatched': 0, 'more': 0,
  'items': [
    {'id': 930001, 'sale_id': null, 'at_ms': _b(25, 10), 'who': 'maj.hz55', 'name': 'حارث زيدان ابو ايهم الفاو GTGH PON', 'op': 'activate', 'amount': 60000, 'x': 30000},
    {'id': 936582, 'sale_id': null, 'at_ms': _b(26, 20, 2), 'who': 'maj.su57', 'name': 'سفيان اسماعيل ابو ريان', 'op': 'pay', 'amount': 70000, 'x': 70000},
    {'id': 942586, 'sale_id': null, 'at_ms': _b(27, 18, 47), 'who': 'maj.smt', 'name': 'قصي صادق جمعية', 'op': 'activate', 'amount': 35000, 'x': 35000},
  ],
};
const _cover8 = {'count': 0, 'from_ms': null, 'to_ms': null, 'total': 0, 'unmatched': 20000, 'more': 0, 'items': []};
final _cover10 = {
  'count': 1, 'from_ms': _b(24, 9), 'to_ms': _b(24, 9), 'total': 25000, 'unmatched': 0, 'more': 0,
  'items': [
    {'id': 920000, 'at_ms': _b(24, 9), 'who': 'maj.qusay', 'name': null, 'op': 'pay', 'amount': 25000, 'x': 25000},
  ],
};
Map<String, Object?> get _covers => {'7': _cover7, '8': _cover8, '10': _cover10};

Map<String, dynamic> _w(int id, String via, String label, num amount, String at, {String kind = 'withdraw', bool voided = false, String? note}) => {
      'id': id, 'via': via, 'name': null, 'label': label, 'amount': amount, 'kind': kind, 'ref_id': kind == 'withdraw' ? null : 12,
      'voided': voided, 'note': note, 'created_at': at,
    };

Map<String, dynamic> get _pots => {
      'available': true,
      'pots': [
        {'key': 'master', 'via': 'master', 'name': null, 'label': 'ماستر', 'received': 200000, 'withdrawn': 200000, 'balance': 0, 'count': 5},
      ],
      'total': 0,
      'withdrawals': [
        _w(13, 'master', 'ماستر', -5000, '2026-11-27T06:00:00Z', kind: 'withdraw_void'),
        _w(7, 'master', 'ماستر', 135000, '2026-11-28T14:57:00Z'),
        _w(8, 'zaincash', 'زين كاش', 20000, '2026-11-28T09:00:00Z'),
        _w(12, 'master', 'ماستر', 5000, '2026-11-26T05:00:00Z', voided: true),
        _w(10, 'master', 'ماستر', 25000, '2026-11-24T09:00:00Z', note: 'سحب الصبح'),
        _w(11, 'master', 'ماستر', 40000, '2026-10-15T09:00:00Z'),
      ],
      'can_withdraw': true,
    };

BoxMovement _mv(Map<String, dynamic> j) => BoxMovement.fromJson(j)!;
final _moves = [
  _mv({'source': 'transfer', 'id': 7, 'kind': 'transfer_withdraw', 'direction': 'in', 'amount': 135000, 'created_at': '2026-11-28T14:57:00Z', 'description': 'سحب من ماستر للصندوق'}),
  _mv({'source': 'transfer', 'id': 8, 'kind': 'transfer_withdraw', 'direction': 'in', 'amount': 20000, 'created_at': '2026-11-28T09:00:00Z', 'description': 'سحب من زين كاش للصندوق'}),
  _mv({'source': 'transfer', 'id': 9, 'kind': 'transfer_withdraw_void', 'direction': 'out', 'amount': 5000, 'created_at': '2026-11-27T06:00:00Z', 'description': 'إلغاء سحب من ماستر للصندوق'}),
  _mv({'source': 'activity', 'id': 99, 'kind': 'cash_activation', 'direction': 'in', 'amount': 35000, 'created_at': '2026-11-26T14:00:00Z', 'subscriber': 'sub.one'}),
];

TwCover _c(Map<String, Object?> j) => TwCover.fromJson(j)!;

/// كلّ نصٍّ مرسومٍ تحت [of] (RichText) — بلا علامات العزل.
List<String> _texts(WidgetTester t, Finder of) => [
      for (final e in find.descendant(of: of, matching: find.byType(RichText)).evaluate())
        (e.renderObject as RenderParagraph).text.toPlainText().replaceAll(RegExp('[\u2066-\u2069]'), ''),
    ];

/// نصوص «لمن السحب» المقصوصة (السطر وقائمته وسحوبات الفترة) — سطر التفاصيل بالشكل القديم يُختصر بنقاطٍ عمداً (قبل هذا).
List<String> _cut(WidgetTester t) => [
      for (final k in const ['tw-cover-toggle', 'tw-cover-list', 'finance-tw-withdrawn-toggle', 'finance-tw-withdrawn-list'])
        for (final e in find.descendant(of: find.byKey(ValueKey(k)), matching: find.byType(RichText)).evaluate())
          if (e.renderObject case final RenderParagraph r when r.didExceedMaxLines) r.text.toPlainText(),
    ];

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': 'speednet-iq:859', 'auth.admin_username': 'admin@laith'});
    PermissionsService.debugSet(isEmployee: false);
    server.on('GET', '/api/v2/transfer-pots/covers', (req) {
      final ids = '${req.queryParameters['ids'] ?? ''}'.split(',');
      return SimReply(200, {
        'success': true,
        'data': {'covers': {for (final id in ids) if (_covers[id] != null) id: _covers[id]}},
      });
    });
    server.reply('GET', '/api/v2/transfer-pots', 200, {'success': true, 'data': _pots});
  });

  tearDown(PermissionsService.debugReset);

  List<String> coverIds() => [for (final r in server.calls('GET', '/api/v2/transfer-pots/covers')) '${r.queryParameters['ids']}'];

  group('النصّ', () {
    test('السطر: عددٌ ومدى، أو حوالةٌ باسمها ويومها، أو جزءٌ منها، أو «لا حوالة مسجّلة تقابله»', () {
      expect(_c(_cover7).summary, '3 حوالات · من 25/11 إلى 27/11');
      expect(_c(_cover10).summary, 'حوالة maj.qusay · 24/11');
      final named = {..._cover10, 'items': [{...(_cover10['items'] as List).first as Map<String, Object?>, 'name': 'قصي صادق'}]};
      expect(_c(named).summary, 'حوالة قصي صادق · 24/11', reason: 'الاسم العربيّ قبل اليوزر');
      final part = {..._cover10, 'items': [{...(_cover10['items'] as List).first as Map<String, Object?>, 'x': 10000}]};
      expect(_c(part).summary, 'جزء من حوالة maj.qusay · 24/11');
      expect(_c(_cover8).summary, 'لا حوالة مسجّلة تقابله');
      expect(_c(const {'count': 0, 'unmatched': 0, 'items': []}).summary, '');
      expect(_c({..._cover7, 'unmatched': 20000}).summary, '3 حوالات · من 25/11 إلى 27/11 · و20,000 بلا حوالةٍ مسجّلة تقابله');
      final sameDay = {..._cover7, 'to_ms': _b(25, 23)};
      expect(_c(sameDay).summary, '3 حوالات · 25/11');
    });

    test('العدد والأيّام: «حوالتان» و«5 حوالات» و«11 حوالة»، ويوم بغداد بعد منتصف الليل', () {
      expect(twCountText(2), 'حوالتان');
      expect(twCountText(5), '5 حوالات');
      expect(twCountText(10), '10 حوالات');
      expect(twCountText(11), '11 حوالة');
      final lateNight = DateTime.utc(2026, 11, 27, 22, 30).millisecondsSinceEpoch;   // 01:30 بغداد يوم 28
      expect(twDay(lateNight), '28/11');
      expect(twDayTime(lateNight), '28/11 01:30');
      expect(twCoverOpLabel('activate'), 'تفعيل');
      expect(twCoverOpLabel('pay'), 'تسديد دين');
      expect(twCoverOpLabel('credit'), 'إضافة رصيد');
      expect(twCoverOpLabel('manager'), 'مدير فرعيّ');
      expect(twCoverOpLabel('sale'), 'بيع مواد');
    });

    test('«ما يراه الموظّف»: اليوزر مخفيّ ⇒ الاسم وحده، ومن لا اسم له أو اسمه يوزره «بلا اسم»، والمدير والبيع كما هما', () {
      final noName = _c(_cover10);
      expect(noName.partsFor(usernames: false).lead, 'حوالة بلا اسم');
      expect(noName.summary, 'حوالة maj.qusay · 24/11', reason: 'من يرى اليوزرات كما كان');
      final c7 = _c(_cover7);
      expect(c7.items.map((x) => x.whoText(usernames: false)), ['حارث زيدان ابو ايهم الفاو GTGH PON', 'سفيان اسماعيل ابو ريان', 'قصي صادق جمعية']);
      const selfNamed = TwCoverItem(atMs: 1, who: 'maj.x', name: 'MAJ.X', op: 'pay', amount: 1, x: 1);
      expect(selfNamed.whoText(usernames: false), 'بلا اسم');
      const mgr = TwCoverItem(atMs: 1, who: 'مدير الكرادة', op: 'manager', amount: 1, x: 1);
      expect(mgr.whoText(usernames: false), 'مدير الكرادة');
      const sale = TwCoverItem(atMs: 1, op: 'sale', amount: 1, x: 1);
      expect(sale.whoText(usernames: false), 'بيع مواد');
    });

    test('القراءة متسامحة: سطرٌ بلا وقتٍ يُترك، والبيع بلا رقم سطر، والعدد لا يقلّ عن السطور', () {
      final c = _c({
        'count': 1, 'from_ms': _b(24, 9), 'total': 30000, 'unmatched': '0', 'more': '2',
        'items': [
          {'id': null, 'sale_id': 77, 'at_ms': _b(24, 9), 'who': null, 'op': 'sale', 'amount': 30000, 'x': 30000},
          {'id': 5, 'at_ms': null, 'who': 'x', 'op': 'pay', 'amount': 1, 'x': 1},
          {'id': 6, 'at_ms': _b(24, 10), 'who': 'y', 'op': 'pay', 'amount': 1, 'x': 1},
        ],
      });
      expect(c.items.length, 2);
      expect(c.items.first.id, isNull);
      expect(c.items.first.saleId, 77);
      expect(c.items.first.whoText(), 'بيع مواد');
      expect(c.count, 2);
      expect(c.more, 2);
      expect(TwCover.fromJson('x'), isNull);
    });
  });

  testWidgets('ما زاد عن حدّ السطور: «و3 حوالات غيرها» · «وحوالتان غيرها» · «وحوالة غيرها» · «و11 حوالة غيرها» — لا «و3 حوالة»', (t) async {
    for (final (more, want) in const [(3, 'و3 حوالات غيرها'), (2, 'وحوالتان غيرها'), (1, 'وحوالة غيرها'), (11, 'و11 حوالة غيرها')]) {
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => Scaffold(body: ListView(children: [TwCoverList(cover: _c({..._cover7, 'count': 3 + more, 'more': more}))])));
      final txt = (t.renderObject(find.byKey(const ValueKey('tw-cover-more'))) as RenderParagraph).text.toPlainText();
      expect(txt, want);
    }
    expect(t.takeException(), isNull);
  });

  group('أيّ السحوبات تُطلب', () {
    test('سحوبات الحركات وحدها (7,8 — لا سطر الإلغاء ولا التفعيل)، ولا شيء لشركةٍ موجَّهة أو بلا سحوبات', () async {
      final got = await loadTwCovers(_moves, openCompany: true);
      expect(coverIds(), ['7,8']);
      expect(got.keys.toSet(), {7, 8});
      expect(twCoverFor(got, _moves[0])!.count, 3);
      expect(twCoverFor(got, _moves[2]), isNull, reason: 'سطر الإلغاء بلا غطاء');
      expect(twCoverFor(got, _moves[3]), isNull);
      expect(await loadTwCovers(_moves, openCompany: false), isEmpty);
      expect(await loadTwCovers([_moves[3]], openCompany: true), isEmpty);
      expect(coverIds(), ['7,8'], reason: 'لا طلب آخر');
    });

    test('خادمٌ أقدم بلا المسار (404) أو ردٌّ تالف ⇒ لا شيء ولا رمي', () async {
      server.reply('GET', '/api/v2/transfer-pots/covers', 404, {'success': false, 'message': 'غير موجود'});
      expect(await loadTwCovers(_moves, openCompany: true), isEmpty);
      expect(await TransferPayApi.covers([7]), isNull);
      server.reply('GET', '/api/v2/transfer-pots/covers', 200, {'success': true, 'data': {'covers': 'x'}});
      expect(await TransferPayApi.covers([7]), isNull);
    });
  });

  // ── السطر بعمود النصّ، والقائمة تحت الصفّ كلّه بعرضه — ٣٢٠ × ١٫٢ إلى ٤١٤، فاتح وداكن، بالشكلين ──
  for (final (dev, width, dark, scale) in const <(String, double, bool, double)>[
    ('414', 414, false, 1.0),
    ('390 داكن', 390, true, 1.0),
    ('320×1.2', 320, false, 1.2),
    ('320×1.2 داكن', 320, true, 1.2),
  ]) {
    for (final grouped in [true, false]) {
      testWidgets('حركة «سحب من الحوالات» @$dev ${grouped ? 'الموحّد' : 'القديم'}: السطر ثمّ القائمة بعرض الصفّ', (t) async {
        if (scale != 1.0) {
          t.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        }
        await pumpSim(t, SimVariant(width, dark: dark),
            home: (_) => Scaffold(
                  body: ListView(padding: const EdgeInsets.all(12), children: [
                    MovementTile(key: const ValueKey('row7'), m: _moves[0], grouped: grouped, cover: _c(_cover7)),
                    MovementTile(key: const ValueKey('row8'), m: _moves[1], grouped: grouped, cover: _c(_cover8)),
                    MovementTile(key: const ValueKey('row99'), m: _moves[3], grouped: grouped),
                  ]),
                ));
        final row7 = find.byKey(const ValueKey('row7'));
        expect(_texts(t, row7).any((x) => x.contains('3 حوالات · من\u00A025/11\u00A0إلى\u00A027/11')), isTrue, reason: '${_texts(t, row7)}');
        expect(find.descendant(of: row7, matching: find.byKey(const ValueKey('tw-cover-list'))), findsNothing);
        expect(_texts(t, find.byKey(const ValueKey('row8'))).any((x) => x.contains('لا حوالة مسجّلة تقابله')), isTrue);
        expect(find.descendant(of: find.byKey(const ValueKey('row99')), matching: find.byKey(const ValueKey('tw-cover-toggle'))), findsNothing);
        // سطر «لا حوالة» لا يُفتح
        await t.tap(find.descendant(of: find.byKey(const ValueKey('row8')), matching: find.byKey(const ValueKey('tw-cover-toggle'))));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('tw-cover-list')), findsNothing);
        await t.tap(find.descendant(of: row7, matching: find.byKey(const ValueKey('tw-cover-toggle'))));
        await t.pumpAndSettle();
        final list = find.descendant(of: row7, matching: find.byKey(const ValueKey('tw-cover-list')));
        expect(list, findsOneWidget);
        final rowW = t.getSize(row7).width;
        expect(t.getSize(list).width, greaterThan(rowW * 0.85), reason: 'القائمة بعرض الصفّ لا بعمود النصّ');
        final texts = _texts(t, list).join(' | ');
        expect(texts.indexOf('حارث زيدان'), lessThan(texts.indexOf('maj.smt')), reason: 'الأقدم أوّلاً: $texts');
        expect(texts, contains('قصي صادق جمعية · maj.smt'), reason: 'العربيّ ثمّ اليوزر');
        expect(texts, contains('تفعيل · 25/11 10:00 · جزءٌ\u00A0من\u00A060,000'));
        expect(texts, contains('تسديد دين · 26/11 20:02'));
        expect(texts, contains('30,000'));
        expect(_cut(t), isEmpty, reason: '$dev: نصوصٌ مقصوصة');
        expect(t.takeException(), isNull, reason: '$dev: فيض');
        // إغلاقٌ ثانٍ
        await t.tap(find.descendant(of: row7, matching: find.byKey(const ValueKey('tw-cover-toggle'))));
        await t.pumpAndSettle();
        expect(list, findsNothing);
      });
    }
  }

  testWidgets('«رصيد الحوالات» › «آخر السحوبات»: الغطاء يُطلب حين تُفتح وحدها، للسحوبات القائمة وحدها', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final data = TransferPotsData.fromJson(_pots);
    await pumpSim(t, const SimVariant(320, dark: true),
        home: (_) => Scaffold(body: ListView(padding: const EdgeInsets.all(12), children: [TransferPotsCard(data: data, onVoid: (_) {})])));
    expect(coverIds(), isEmpty, reason: 'لا طلب قبل الفتح');
    await t.tap(find.byKey(const ValueKey('transfer-pots-log-toggle')));
    await t.pumpAndSettle();
    expect(coverIds(), ['7,8,10,11'], reason: 'لا 12 الملغى ولا 13 سطر الإلغاء');
    final w10 = find.byKey(const ValueKey('transfer-withdrawal-10'));
    await t.ensureVisible(w10);
    expect(_texts(t, w10).any((x) => x.contains('حوالة maj.qusay · 24/11')), isTrue, reason: '${_texts(t, w10)}');
    expect(find.descendant(of: find.byKey(const ValueKey('transfer-withdrawal-12')), matching: find.byKey(const ValueKey('tw-cover-toggle'))), findsNothing);
    final w7 = find.byKey(const ValueKey('transfer-withdrawal-7'));
    await t.ensureVisible(w7);
    await t.tap(find.descendant(of: w7, matching: find.byKey(const ValueKey('tw-cover-toggle'))));
    await t.pumpAndSettle();
    final list = find.descendant(of: w7, matching: find.byKey(const ValueKey('tw-cover-list')));
    expect(list, findsOneWidget);
    expect(t.getSize(list).width, greaterThan(t.getSize(w7).width * 0.85));
    expect(_cut(t), isEmpty);
    expect(t.takeException(), isNull);
    // إغلاق القائمة ثمّ فتحها ⇒ لا طلبٌ ثانٍ (السحوبات نفسها)
    await t.tap(find.byKey(const ValueKey('transfer-pots-log-toggle')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('transfer-pots-log-toggle')));
    await t.pumpAndSettle();
    expect(coverIds(), ['7,8,10,11']);
  });

  testWidgets('«ما يراه الموظّف»: موظّفٌ أُخفي عنه اليوزر يرى الأسماء وحدها و«حوالة بلا اسم» — لا يوزر', (t) async {
    PermissionsService.debugSet(isEmployee: true, permissions: const {'settlements.view': true}, hidden: const {'usernames'});
    await pumpSim(t, const SimVariant(390, dark: false),
        home: (_) => Scaffold(body: ListView(padding: const EdgeInsets.all(12), children: [TransferPotsCard(data: TransferPotsData.fromJson(_pots))])));
    await t.tap(find.byKey(const ValueKey('transfer-pots-log-toggle')));
    await t.pumpAndSettle();
    final w10 = find.byKey(const ValueKey('transfer-withdrawal-10'));
    await t.ensureVisible(w10);
    final t10 = _texts(t, w10).join(' | ');
    expect(t10, contains('حوالة بلا اسم · 24/11'));
    expect(t10, isNot(contains('maj.')));
    final w7 = find.byKey(const ValueKey('transfer-withdrawal-7'));
    await t.ensureVisible(w7);
    await t.tap(find.descendant(of: w7, matching: find.byKey(const ValueKey('tw-cover-toggle'))));
    await t.pumpAndSettle();
    final t7 = _texts(t, w7).join(' | ');
    expect(t7, contains('قصي صادق جمعية'));
    expect(t7, isNot(contains('maj.')), reason: t7);
    expect(t.takeException(), isNull);
  });

  testWidgets('«رصيد الحوالات» على خادمٍ أقدم (404): «آخر السحوبات» كما كانت بلا سطر', (t) async {
    server.reply('GET', '/api/v2/transfer-pots/covers', 404, {'success': false});
    await pumpSim(t, const SimVariant(390, dark: false),
        home: (_) => Scaffold(body: ListView(children: [TransferPotsCard(data: TransferPotsData.fromJson(_pots))])));
    await t.tap(find.byKey(const ValueKey('transfer-pots-log-toggle')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('transfer-withdrawal-7')), findsOneWidget);
    expect(find.byKey(const ValueKey('tw-cover-toggle')), findsNothing);
    expect(t.takeException(), isNull);
  });

  group('التقرير الماليّ «لمن؟»', () {
    final byVia = CashByViaData.fromJson({
      'cash': 130000, 'transfers_sum': 220000,
      'transfers': [
        {'key': 'master', 'via': 'master', 'label': 'ماستر', 'sum': 200000, 'count': 5},
        {'key': 'zaincash', 'via': 'zaincash', 'label': 'زين كاش', 'sum': 20000, 'count': 1},
      ],
    })!;
    final tw = FinanceTwData.fromJson({'withdrawn': 180000, 'withdrawn_by_via': [], 'pending_now': 0, 'pending_by_via': []});

    Future<void> card(WidgetTester t, {double width = 390, bool dark = false}) => pumpSim(t, SimVariant(width, dark: dark),
        home: (_) => Scaffold(
              body: ListView(padding: const EdgeInsets.all(12), children: [
                CashByViaCard(byVia: byVia, total: 350000, tw: tw, from: DateTime(2026, 11, 1), to: DateTime(2026, 11, 29, 23, 59, 59)),
              ]),
            ));

    for (final (dev, width, dark, scale) in const <(String, double, bool, double)>[('390', 390, false, 1.0), ('320×1.2 داكن', 320, true, 1.2)]) {
      testWidgets('@$dev: لا قراءة قبل الضغط؛ بعده سحوبات الفترة (لا تشرين الأوّل ولا سطر الإلغاء) وغطاؤها بلا الملغى', (t) async {
        if (scale != 1.0) {
          t.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        }
        await card(t, width: width, dark: dark);
        final toggle = find.byKey(const ValueKey('finance-tw-withdrawn-toggle'));
        expect(toggle, findsOneWidget);
        expect(_texts(t, toggle).join(), contains('لمن؟'));
        expect(server.calls('GET', '/api/v2/transfer-pots'), isEmpty);
        await t.tap(toggle);
        await t.pumpAndSettle();
        final pr = server.calls('GET', '/api/v2/transfer-pots');
        expect(pr.length, 1);
        expect('${pr.single.queryParameters['limit']}', '200');
        expect(coverIds(), ['7,8,10']);
        for (final id in [7, 8, 12, 10]) {
          expect(find.byKey(ValueKey('finance-tw-withdrawal-$id')), findsOneWidget, reason: 'السحب $id بالفترة');
        }
        expect(find.byKey(const ValueKey('finance-tw-withdrawal-11')), findsNothing, reason: 'تشرين الأوّل خارج الفترة');
        expect(find.byKey(const ValueKey('finance-tw-withdrawal-13')), findsNothing, reason: 'سطر الإلغاء');
        final w12 = find.byKey(const ValueKey('finance-tw-withdrawal-12'));
        expect(_texts(t, w12).join(), contains('أُلغي'));
        expect(find.descendant(of: w12, matching: find.byKey(const ValueKey('tw-cover-toggle'))), findsNothing);
        final w7 = find.byKey(const ValueKey('finance-tw-withdrawal-7'));
        expect(_texts(t, w7).any((x) => x.contains('3 حوالات')), isTrue);
        await t.ensureVisible(w7);
        await t.tap(find.descendant(of: w7, matching: find.byKey(const ValueKey('tw-cover-toggle'))));
        await t.pumpAndSettle();
        expect(find.descendant(of: w7, matching: find.byKey(const ValueKey('tw-cover-list'))), findsOneWidget);
        expect(_cut(t), isEmpty);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('فترةٌ فيها سحبٌ بلا حوالةٍ جديدة: «السحب من الحوالات» بلا تقسيمٍ ولا مجموع، و«لمن؟» تعمل', (t) async {
      await pumpSim(t, const SimVariant(320, dark: true),
          home: (_) => Scaffold(
                body: ListView(padding: const EdgeInsets.all(12), children: [
                  CashByViaCard(byVia: null, total: 0, tw: tw, from: DateTime(2026, 11, 28), to: DateTime(2026, 11, 28, 23, 59, 59)),
                ]),
              ));
      final card = find.byKey(const ValueKey('finance-cash-by-via'));
      final texts = _texts(t, card).join(' | ');
      expect(texts, contains('السحب من الحوالات'));
      expect(texts, isNot(contains('المجموع (نفسه')));
      expect(texts, isNot(contains('كاش')));
      await t.tap(find.byKey(const ValueKey('finance-tw-withdrawn-toggle')));
      await t.pumpAndSettle();
      expect(coverIds(), ['7,8'], reason: 'سحبا يوم 28/11 وحدهما');
      expect(find.byKey(const ValueKey('finance-tw-withdrawal-7')), findsOneWidget);
      expect(find.byKey(const ValueKey('finance-tw-withdrawal-10')), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('موظّفٌ بلا «تسوية الحساب»: السطر كما كان بلا «لمن؟» ولا قراءة', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: const {'reports.view': true});
      await card(t);
      expect(find.byKey(const ValueKey('finance-tw-withdrawn')), findsOneWidget);
      expect(find.byKey(const ValueKey('finance-tw-withdrawn-toggle')), findsNothing);
      expect(server.calls('GET', '/api/v2/transfer-pots'), isEmpty);
    });

    testWidgets('تعذّرت قراءة السحوبات ⇒ سطرٌ يقول ذلك، والضغط ثانيةً يغلق', (t) async {
      server.reply('GET', '/api/v2/transfer-pots', 500, {'success': false});
      await card(t);
      await t.tap(find.byKey(const ValueKey('finance-tw-withdrawn-toggle')));
      await t.pumpAndSettle();
      expect(find.textContaining('تعذّرت قراءة السحوبات'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('finance-tw-withdrawn-toggle')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('finance-tw-withdrawn-list')), findsNothing);
    });
  });
}
