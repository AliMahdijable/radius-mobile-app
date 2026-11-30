import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/debts_import_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/screens/debts_import/debts_import_screen.dart';
import 'package:rad_mysvcs/screens/reports/widgets/report_export.dart';
import 'package:rad_mysvcs/services/debts_import/xlsx_lite.dart';
import 'package:rad_mysvcs/services/file_share.dart';

import 'visual_perm/visual_perm_harness.dart';

/// ورقة المشاركة بموضعٍ دائماً (٣٠ نوفمبر — المالك: «تصدير الديون بالتطبيق يكتب فشل… الويب شغال طبيعي»). على الآيفون بـiOS 26+
/// يرفض share_plus النافذة بلا sharePositionOrigin (مثبتٌ على محاكي iPhone 17 بـiOS 26.5 و27: بلا موضع PlatformException، وبه تفتح).
/// شرطه على iOS: مستطيلٌ غير فارغ داخل حدود العرض. وفي الاستيراد: سبب ما لم يُطبَّق ظاهرٌ، و«لم يُطبَّق أيّ صفّ» بدل «تم تطبيق 0 دين».
const _repeat = 'هذا الصفّ طُبّق من ملفٍّ قبل أقلّ من ٣٠ دقيقة — لم يُطبَّق ثانيةً';

const _subsJson = [
  {
    'idx': '1',
    'username': 'ali1',
    'firstname': 'علي',
    'lastname': 'حسن',
    'phone': '07701110001',
    'hasDebt': true,
    'debt': 15000,
    'enabled': 1
  },
  {
    'idx': '2',
    'username': 'zainab',
    'firstname': 'زينب',
    'lastname': 'كاظم',
    'phone': '07701110002',
    'hasDebt': true,
    'debt': 20000,
    'enabled': 1
  },
];

/// خادمٌ وهميّ: [refuse] ⇒ كلّ صفوف الاستيراد مرفوضةٌ بسبب التكرار (كما رآها الوكيل ٣٠ نوفمبر).
class _Srv implements HttpClientAdapter {
  _Srv(this.inner, {this.refuse = false});
  final HttpClientAdapter inner;
  final bool refuse;

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final p = o.uri.path;
    if (o.method == 'GET' && p == '/api/v2/subscribers') {
      if (o.queryParameters['page'] != null) return _json(200, {'success': true, 'data': const []});
      return _json(200, {'success': true, 'data': _subsJson});
    }
    if (o.method == 'GET' && p == '/api/v2/deleted-debts') {
      return _json(200, {
        'success': true,
        'enabled': false,
        'data': const [],
        'totals': {'count': 0, 'debt': 0}
      });
    }
    if (o.method == 'GET' && p == '/api/v2/subscriber-contacts/all') return _json(200, {'success': true, 'enabled': false});
    if (o.method == 'POST' && p == '/api/v2/debts/bulk-import') {
      final rows = ((o.data as Map)['rows'] as List).cast<Map>();
      return _json(200, {
        'success': true,
        'data': {
          'total': rows.length,
          'applied': refuse ? 0 : rows.length,
          'not_found': const [],
          'invalid': const [],
          'failed': [
            if (refuse)
              for (final r in rows) {'username': r['username'], 'error': _repeat},
          ],
          'details': [
            if (!refuse)
              for (final r in rows) {'username': r['username'], 'idx': '1', 'previous': 0, 'new': r['amount'], 'delta': r['amount']},
          ],
        },
      });
    }
    return inner.fetch(o, rs, cf);
  }

  @override
  void close({bool force = false}) {}
}

typedef _Shared = ({List<String> names, Rect origin, String? subject});

/// شاشة 400×800 منطقيّاً — MediaQuery والرسم متّفقان.
void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(400, 800);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

void main() {
  late Directory tmp;
  final shared = <_Shared>[];

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('file_share_');
    FileShare.debugTempDir = () async => tmp;
    shared.clear();
    FileShare.debugSink = (files, {subject, text, required origin}) async =>
        shared.add((names: [for (final f in files) f.path.split('/').last], origin: origin, subject: subject));
  });

  tearDown(() {
    FileShare.debugSink = null;
    FileShare.debugTempDir = null;
    ReportExportActions.debugSink = null;
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  /// شرط share_plus على iOS (FPPSharePlusPlugin.m): غير فارغ، وداخل حدود العرض.
  void expectValid(Rect r, Size screen, {String? reason}) {
    expect(r.width >= 1 && r.height >= 1, isTrue, reason: 'غير فارغ: $r ${reason ?? ''}');
    expect((Offset.zero & screen).expandToInclude(r) == (Offset.zero & screen), isTrue, reason: 'داخل الشاشة $screen: $r ${reason ?? ''}');
  }

  /// كتابة الملفّ حقيقيّة (لا وقتٌ وهميّ) ⇒ ننتظرها حتى تصل المشاركة.
  Future<void> waitShared(WidgetTester t, int n) async {
    for (var i = 0; i < 80 && shared.length < n; i++) {
      await t.pump(const Duration(milliseconds: 50));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
  }

  group('FileShare.originOf', () {
    Future<Size> pumpAt(WidgetTester t, Widget child) async {
      _phone(t);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: child)));
      return const Size(400, 800);
    }

    testWidgets('زرٌّ مرسوم ⇒ مستطيله نفسه', (t) async {
      final screen = await pumpAt(t, Center(child: SizedBox(key: const ValueKey('b'), width: 120, height: 40, child: Container())));
      final r = FileShare.originOf(t.element(find.byKey(const ValueKey('b'))));
      expect(r, t.getRect(find.byKey(const ValueKey('b'))));
      expectValid(r, screen);
    });

    testWidgets('سياق الشاشة كلّها ⇒ نقطةٌ وسطها 1×1 (لا منبثقة على الشاشة كلّها بالآيباد)', (t) async {
      final screen = await pumpAt(t, const SizedBox.expand(key: ValueKey('all')));
      final r = FileShare.originOf(t.element(find.byKey(const ValueKey('all'))));
      expect(r, Rect.fromCenter(center: const Offset(200, 400), width: 1, height: 1));
      expectValid(r, screen);
    });

    testWidgets('زرٌّ نصفه خارج الشاشة ⇒ ما ظهر منه وحده', (t) async {
      final screen = await pumpAt(
        t,
        Stack(children: [
          Positioned(left: -60, top: 100, child: SizedBox(key: const ValueKey('half'), width: 120, height: 40, child: Container())),
        ]),
      );
      final r = FileShare.originOf(t.element(find.byKey(const ValueKey('half'))));
      expect(r, const Rect.fromLTWH(0, 100, 60, 40));
      expectValid(r, screen);
    });

    testWidgets('زرٌّ خارج الشاشة كلّه، أو سياقٌ أُغلق ⇒ وسط الشاشة — لا مستطيلٌ فارغ أبداً', (t) async {
      final screen = await pumpAt(
        t,
        Stack(children: [
          Positioned(left: -500, top: 100, child: SizedBox(key: const ValueKey('out'), width: 120, height: 40, child: Container())),
        ]),
      );
      final ctx = t.element(find.byKey(const ValueKey('out')));
      final r = FileShare.originOf(ctx);
      expect(r, Rect.fromCenter(center: const Offset(200, 400), width: 1, height: 1));
      expectValid(r, screen);
      await t.pumpWidget(const SizedBox());
      final gone = FileShare.originOf(ctx);
      expect(gone.width >= 1 && gone.height >= 1, isTrue, reason: 'سياقٌ مغلق لا يرمي ولا يعطي فارغاً: $gone');
    });
  });

  group('تصدير الديون', () {
    setUpAll(visualSetUpAll);

    Future<_Srv> open(WidgetTester t, {bool refuse = false}) async {
      final srv = _Srv(await visualSetUp(s1bSasOwner), refuse: refuse);
      ApiClient.dio.httpClientAdapter = srv;
      BigSubscribersApi.reset();
      SubscribersApi.clearAllCaches();
      await pumpVisual(t, const VisualDevice('', Size(430, 1400), 2), home: (_) => const DebtsImportScreen());
      await settle(t, seconds: 2);
      return srv;
    }

    Future<void> down(WidgetTester t) async {
      DebtsImportScreen.debugPick = null;
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      await visualTearDown();
    }

    testWidgets('الأزرار الثلاثة ⇒ ورقة المشاركة عند الزرّ المنقور نفسه (بلاه «فشل تصدير ملف الديون» على الآيفون)', (t) async {
      await open(t);
      try {
        for (final (key, name) in [
          ('dimp-export-debtors', RegExp(r'^debts-\d{4}-\d{2}-\d{2}\.xlsx$')),
          ('dimp-export-all', RegExp(r'^subscribers-\d{4}-\d{2}-\d{2}\.xlsx$')),
          ('dimp-export-template', RegExp(r'^debts-import-template\.xlsx$')),
        ]) {
          final f = find.byKey(ValueKey(key));
          await t.ensureVisible(f);
          await settle(t, seconds: 1);
          final at = t.getRect(f);
          final before = shared.length;
          await t.tap(f);
          await waitShared(t, before + 1);
          expect(shared.length, before + 1, reason: '$key: وصلت المشاركة');
          final s = shared.last;
          expect(s.names.single, matches(name), reason: key);
          expect(s.origin, at, reason: '$key: الموضع = الزرّ المنقور');
          expectValid(s.origin, const Size(430, 1400), reason: key);
          final file = File('${tmp.path}/${s.names.single}');
          expect(readXlsxRows(file.readAsBytesSync()).first.take(2), ['username', 'amount'], reason: '$key: ملفّ Excel حقيقيّ');
        }
        expect(shared.length, 3);
        expect(find.textContaining('فشل'), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('الخادم يرفض كلّ الصفوف (طُبّقت قبل ٣٠ دقيقة) ⇒ «لم يُطبَّق أيّ صفّ» وسببه ظاهرٌ بلا فتح القائمة — لا «تم تطبيق 0 دين»',
        (t) async {
      await open(t, refuse: true);
      DebtsImportScreen.debugPick = () async => (
            name: 'd.xlsx',
            bytes: writeXlsx(sheetName: 'Debts', headers: const [
              'username',
              'amount'
            ], rows: const [
              ['ali1', 25000],
              ['zainab', 30000],
            ]),
          );
      try {
        final pick = find.byKey(const ValueKey('dimp-pick'));
        await t.ensureVisible(pick);
        await t.tap(pick);
        await settle(t, seconds: 1);
        await t.ensureVisible(find.byKey(const ValueKey('dimp-apply')));
        await t.tap(find.byKey(const ValueKey('dimp-apply')));
        await settle(t, seconds: 1);
        await t.tap(find.text('تطبيق 2'));
        await settle(t, seconds: 1);
        expect(
            find.text('لم يُطبَّق أيّ صفّ — طُبّقت من ملفٍّ قبل أقلّ من ٣٠ دقيقة — لا تُطبَّق ثانيةً كي لا يتكرّر الدين'), findsOneWidget);
        expect(find.textContaining('تم تطبيق 0'), findsNothing);
        final note = find.byKey(const ValueKey('dimp-res-reasons'));
        await t.ensureVisible(note);
        expect(
          find.descendant(
              of: note, matching: find.text('لم يُطبَّق 2: طُبّقت من ملفٍّ قبل أقلّ من ٣٠ دقيقة — لا تُطبَّق ثانيةً كي لا يتكرّر الدين')),
          findsOneWidget,
        );
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });
  });

  group('رسائل الاستيراد', () {
    DebtImportResult res({int applied = 0, List<String> errors = const []}) => DebtImportResult(total: applied + errors.length)
      ..add({
        'applied': applied,
        'failed': [
          for (var i = 0; i < errors.length; i++) {'username': 'u$i', 'error': errors[i]}
        ],
      });

    test('كلّها مرفوضة بالتكرار ⇒ «لم يُطبَّق أيّ صفّ» بسببه، خطأ', () {
      final m = debtImportSummary(res(errors: List.filled(142, _repeat)));
      expect(m.text, 'لم يُطبَّق أيّ صفّ — طُبّقت من ملفٍّ قبل أقلّ من ٣٠ دقيقة — لا تُطبَّق ثانيةً كي لا يتكرّر الدين');
      expect(m.error, isTrue);
      expect(debtImportReasonsText(res(errors: List.filled(142, _repeat))),
          'لم يُطبَّق 142: طُبّقت من ملفٍّ قبل أقلّ من ٣٠ دقيقة — لا تُطبَّق ثانيةً كي لا يتكرّر الدين');
    });

    test('جزئيّ ⇒ كم طُبّق وكم لم يُطبَّق؛ كلّه ⇒ كما كان؛ توقّف ⇒ كما كان؛ لا شيء بلا سبب ⇒ «راجع النتيجة»', () {
      expect(debtImportSummary(res(applied: 2, errors: [_repeat])), (text: 'تم تطبيق 2 دين — ولم يُطبَّق 1، السبب بالنتيجة', error: false));
      expect(debtImportSummary(res(applied: 3)), (text: 'تم تطبيق 3 دين', error: false));
      expect(debtImportSummary(res(applied: 15), stopped: 'جارٍ نقل الديون'), (text: 'توقّف الاستيراد — 15 طُبِّق', error: true));
      expect(debtImportSummary(res()), (text: 'لم يُطبَّق أيّ صفّ — راجع النتيجة', error: true));
      expect(debtImportReasonsText(res(applied: 3)), '');
    });

    test('أسبابٌ عدّة ⇒ الأكثر أوّلاً بعددها، وما بعد الثلاثة «وأسبابٌ أخرى»، وسبب الخادم غير المعروف كما قاله', () {
      final r = res(errors: [
        'عمليّة أخرى على المشترك جارية — أعد هذا الصفّ لاحقاً',
        _repeat,
        _repeat,
        'رصيدٌ مقفل',
        'سببٌ رابع',
        'سببٌ رابع',
        '',
      ]);
      expect(
        debtImportReasonsText(r),
        'لم يُطبَّق 7: طُبّقت من ملفٍّ قبل أقلّ من ٣٠ دقيقة — لا تُطبَّق ثانيةً كي لا يتكرّر الدين (2) · سببٌ رابع (2) · '
        'عمليّةٌ أخرى كانت جارية على المشترك — أعدها بعد قليل (1) · وأسبابٌ أخرى (2)',
      );
      expect(debtImportReasonLabel(''), 'بلا سببٍ من الخادم');
    });
  });

  group('تقارير: Excel وإرسال PDF', () {
    testWidgets('«تصدير Excel» من الشريط ⇒ المشاركة عند الشريط، وملفّ xlsx', (t) async {
      _phone(t);
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: Center(
            child: ReportExportBar(
              key: ValueKey('bar'),
              title: 'تقرير',
              columns: ['اليوزر', 'المبلغ'],
              rows: [
                ['ali1', '15000'],
              ],
            ),
          ),
        ),
      ));
      await t.tap(find.byTooltip('تصدير Excel'));
      await waitShared(t, 1);
      expect(shared, hasLength(1));
      expect(shared.single.origin, t.getRect(find.byKey(const ValueKey('bar'))));
      expectValid(shared.single.origin, const Size(400, 800));
      expect(shared.single.names.single, matches(RegExp(r'^report_\d+\.xlsx$')));
      expect(find.textContaining('فشل'), findsNothing);
    });

    testWidgets('«إرسال PDF» ⇒ المشاركة بموضعٍ صالح', (t) async {
      _phone(t);
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (c) => TextButton(
                key: const ValueKey('pdf'),
                onPressed: () => ReportExportActions.sharePdf(c, title: 'تقرير', columns: const [
                  'اليوزر',
                  'المبلغ'
                ], rows: const [
                  ['ali1', '15000'],
                ]),
                child: const Text('PDF'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.byKey(const ValueKey('pdf')));
      await waitShared(t, 1);
      expect(find.textContaining('فشل'), findsNothing);
      expect(shared, hasLength(1));
      expect(shared.single.origin, t.getRect(find.byKey(const ValueKey('pdf'))));
      expectValid(shared.single.origin, const Size(400, 800));
      expect(shared.single.names.single, matches(RegExp(r'^report_\d+\.pdf$')));
    });
  });
}
