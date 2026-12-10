import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/settlements_api.dart';
import 'package:rad_mysvcs/screens/reports/widgets/report_export.dart';
import 'package:rad_mysvcs/screens/settlements/settle_moves_export.dart';
import 'package:rad_mysvcs/screens/settlements/settle_widgets.dart';
import 'package:rad_mysvcs/screens/settlements/settlements_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «سحب حركات التسوية» (٦ ديسمبر — المالك: «بالتسويات تكدر تضيف سحب الاسماء الي موجودة بالتسوية على شكل جدول PDF نفس مال
/// تقارير بالضبط لكن للتسوية … نريد سحب مو بس ملخص حتى الحركات»).
///
/// الحركات من `settlements/server_contract_settle_search.json` (ولّدها كود الخادم نفسه) + الاسم العربيّ كما يضيفه مسار /movements.
/// هنا: الجلب كاملاً بالصفحات (٥٠٠ سقف الخادم) بلا تكرار، وما تعذّر لا يُصدَّر؛ سطر الجدول = سطر الشاشة (العنوان والنوع والمنفّذ
/// من دوالّها)، العربيّ أوّلاً ثمّ اليوزر، والخارج سالب؛ الرأس (الفترة، الشركة، العدد، «ناقص») وبطاقات الشاشة؛ ثمّ الأزرار في
/// «حركات الفترة» وفي سند التسوية: PDF · Excel · واتساب بالملفّ كلّه — وأضيق هاتف بخطّ ×1.2 بلا فيض؛ ولقطاتٌ وملفّا PDF للعين.
void main() {
  setUpAll(visualSetUpAll);

  final c = jsonDecode(File('test/settlements/server_contract_settle_search.json').readAsStringSync()) as Map<String, dynamic>;

  // ── الجلب كاملاً ──────────────────────────────────────────────────────────────────────────────────────────────────────────
  group('الجلب كاملاً', () {
    BoxMovement mv(int id, {String source = 'activity'}) => BoxMovement.fromJson({
          'source': source, 'id': id, 'kind': 'debt_payment', 'direction': 'in', 'amount': 1000,
          'created_at': '2026-12-01T09:00:00.000Z', 'subscriber': 'u$id',
        })!;

    test('ثلاث صفحاتٍ من ٥٠٠ حتى has_more: false — بترتيب الخادم، وكلّ طلبٍ بسقفه', () async {
      final asked = <List<int>>[];
      final all = List.generate(1003, (i) => mv(i + 1));
      final r = await SettleMovesExport.loadAll((offset, limit) async {
        asked.add([offset, limit]);
        final end = (offset + limit).clamp(0, all.length);
        return (items: all.sublist(offset, end), hasMore: end < all.length, message: null);
      });
      expect(asked, [
        [0, 500],
        [500, 500],
        [1000, 500],
      ]);
      expect([r.items.length, r.error, r.capped, r.requests], [1003, null, false, 3]);
      expect(r.items.map((m) => m.id).toList(), List.generate(1003, (i) => i + 1));
    });

    test('الحساب الحاليّ حيّ: حركةٌ جديدة تزيح الصفحة ⇒ ما تكرّر لا يتكرّر، ولا يسقط شيء', () async {
      // صفحةٌ ثانية تبدأ بآخر سطرين من الأولى (وصلت حركتان أحدث بين الطلبين)
      final p1 = List.generate(500, (i) => mv(i + 1));
      final p2 = List.generate(500, (i) => mv(i + 499));
      final p3 = [mv(999), mv(1000)];
      final r = await SettleMovesExport.loadAll((offset, limit) async => switch (offset) {
            0 => (items: p1, hasMore: true, message: null),
            500 => (items: p2, hasMore: true, message: null),
            _ => (items: p3, hasMore: false, message: null),
          });
      expect(r.items.length, 1000);
      expect(r.items.map((m) => m.id).toSet().length, 1000);
      // المصدر جزءٌ من الهويّة: صرفيّةٌ برقم تسديدٍ ليست هو
      final mixed = await SettleMovesExport.loadAll((o, l) async => (items: [mv(7), mv(7, source: 'expense')], hasMore: false, message: null));
      expect(mixed.items.length, 2);
    });

    test('صفحةٌ تعذّرت ⇒ خطأ ولا ملفّ (لا ملفّ ناقصٌ بصمت)؛ و«في المزيد» بلا سطرٍ ⇒ خطأ لا حلقة', () async {
      final r = await SettleMovesExport.loadAll((offset, limit) async =>
          offset == 0 ? (items: List.generate(500, (i) => mv(i + 1)), hasMore: true, message: null) : (items: const <BoxMovement>[], hasMore: false, message: 'تعذّر جلب الحركات'));
      expect([r.error, r.requests], ['تعذّر جلب الحركات', 2]);
      var calls = 0;
      final stuck = await SettleMovesExport.loadAll((o, l) async {
        calls++;
        return (items: const <BoxMovement>[], hasMore: true, message: null);
      });
      expect([stuck.error, calls], ['ردّ الخادم ناقص', 1]);
    });

    test('فوق السقف ⇒ الأحدث وحده و capped (يُسمّى «ناقص» برأس الملفّ)', () async {
      final all = List.generate(1500, (i) => mv(i + 1));
      final r = await SettleMovesExport.loadAll((offset, limit) async {
        final end = (offset + limit).clamp(0, all.length);
        return (items: all.sublist(offset, end), hasMore: end < all.length, message: null);
      }, maxRows: 600);
      expect([r.items.length, r.capped, r.requests, r.items.last.id], [600, true, 2, 600]);
    });
  });

  // ── السطر والرأس — نصوص الشاشة نفسها ─────────────────────────────────────────────────────────────────────────────────────
  group('السطر والرأس', () {
    tearDown(visualTearDown);

    testWidgets('كلّ نوعٍ بسطره: العربيّ أوّلاً ثمّ اليوزر، الخارج سالب، النوع والمنفّذ كالشاشة — وعنوانه = عنوان MovementTile حرفاً', (t) async {
      await visualSetUp(s1bSasOwner);
      final moves = _kinds();
      await pumpVisual(t, const VisualDevice('', Size(430, 4000), 1), home: (_) => Scaffold(
            body: SingleChildScrollView(child: Column(children: [for (final m in moves) MovementTile(m: m, grouped: true)])),
          ));
      await settle(t, seconds: 1);
      final rows = [for (final m in moves) SettleMovesExport.row(m)];
      expect(SettleMovesExport.columns, ['الاسم أو البند', 'اليوزر', 'المبلغ', 'التاريخ', 'الوصف', 'النوع', 'المنفّذ']);
      expect(SettleMovesExport.weights.length, SettleMovesExport.columns.length);
      String cut(List<String> r) => [r[0], r[1], r[2], r[4], r[5], r[6]].join(' | ');
      expect(rows.map(cut).toList(), [
        'علي كاظم | ali.k | 35000 | Light--1 | تفعيل نقديّ | المدير',
        'ali77 | ali77 | 20000 |  | تسديد دين | أحمد المحاسب',
        'وقود المولّدة | -15000 | بتاريخ 2026-11-20 | مصروف | أحمد المحاسب'.replaceFirst(' | -15000', ' |  | -15000'),
        'مكتب الإسراء |  | 45000 | راوتر TP-Link ×1 | بيع مواد | المدير',
        'زبون |  | 45000 | راوتر TP-Link ×1 | بيع مواد | المدير',
        'زهراء محمد | zahra@x | 25000 | سلك ×20 | بيع مواد | المدير',
        'مدير حي الجامعة |  | 100000 |  | شحن رصيد مدير فرعيّ | المدير',
        'حسين علي | hussein77 | -20000 |  | إلغاء تسديد | من حصّة أحمد المحاسب',
        'أحمد المحاسب — سلفة الشهر |  | -50000 |  | سلفة موظف | المدير',
        'زين كاش — حوالة اليوم |  | 80000 |  | سحب من الحوالات | المدير',
        'راوتر TP-Link ×10 |  | -300000 |  | شراء مواد | المدير',
      ]);
      // التاريخ بساعة ١٢ (كالتقرير الماليّ) والمبلغ رقمٌ خامّ (يُنسَّق بالفواصل في الملفّ لأنّ العمود عمود مال)
      expect(rows.first[3], matches(RegExp(r'^2026-11-28 \d{1,2}:\d{2} (صباحاً|مساءً)$')));
      expect(ReportPdf.moneyColumn(SettleMovesExport.columns[2]), isTrue);
      expect(SettleMovesExport.columns.where(ReportPdf.moneyColumn).length, 1, reason: 'المبلغ وحده عمود مال');
      // عنوان الملفّ = عنوان السطر على الشاشة (بلا عزل الاتّجاه) — دالّةٌ واحدة
      final shown = t
          .widgetList<Text>(find.descendant(of: find.byType(MovementTile), matching: find.byType(Text)))
          .map((w) => (w.data ?? '').replaceAll(RegExp('[\u2066-\u2069\u200e\u200f]'), ''))
          .toSet();
      for (final r in rows) {
        expect(shown.contains(r[0]), isTrue, reason: 'عنوان «${r[0]}» على الشاشة');
      }
      expect(t.takeException(), isNull);
    });

    testWidgets('«ما يراه الموظّف» (اليوزر مخفيّ): عمود اليوزر «مخفي» والعنوان بلا يوزر «بلا اسم» — والاسم العربيّ يبقى', (t) async {
      await visualSetUp(s1bSasOwner);
      await pumpVisual(t, phone, home: (_) => const SizedBox());
      await settle(t, seconds: 1);
      PermissionsService.debugSet(isEmployee: true, permissions: const {'settlements.view': true}, hidden: const {'usernames'});
      final rows = [for (final m in _kinds()) SettleMovesExport.row(m)];
      expect([rows[0][0], rows[0][1]], ['علي كاظم', 'مخفي']);
      expect([rows[1][0], rows[1][1]], ['بلا اسم', 'مخفي']);
      expect([rows[2][0], rows[2][1]], ['وقود المولّدة', ''], reason: 'الصرفيّة بلا يوزر');
      expect(rows.expand((r) => r).any((v) => v.contains('ali77') || v.contains('hussein77') || v.contains('ali.k')), isFalse,
          reason: 'لا يوزر مخفيّ يتسرّب في أيّ عمود');
    });

    testWidgets('الرأس: العنوان والفترة والرقائق (الشركة، المنفّذ، الإلغاء، العدد، «ناقص») وبطاقات الشاشة بأرقامها', (t) async {
      await visualSetUp(s1bSasOwner);
      await pumpVisual(t, phone, home: (_) => const SizedBox());
      await settle(t, seconds: 1);
      final s = SettlementRecord.fromJson(_record(c, 12, voided: true, actor: 'acc.ahmed'))!;
      expect(SettleMovesExport.titleFor(s), 'حركات التسوية #6');
      expect(SettleMovesExport.titleFor(null), 'حركات الحساب الحاليّ');
      expect(SettleMovesExport.subtitleFor(s: s), matches(RegExp(r'^من 2026-\d\d-\d\d .+ إلى 2026-\d\d-\d\d .+$')));
      expect(SettleMovesExport.fileBaseFor(s), 'settlement-6');
      final d = SettleMovesExport.detailsFor(s: s, company: 'شركة النور', count: 1234, capped: true);
      expect(d[0], 'الشركة: شركة النور');
      expect(d[1], 'نفّذها: acc.ahmed');
      expect(d[2], startsWith('ملغاة: 2026-'));
      expect(d[2], endsWith(' — خطأ بالمبلغ'));
      expect(d[3], 'عدد الحركات: 1,234');
      expect(d[4], 'ناقص: أحدث 10,000 حركة فقط — ما قبلها لم يدخل الملفّ');
      expect(SettleMovesExport.detailsFor(company: null, count: 3), ['عدد الحركات: 3'], reason: 'الحساب الحاليّ بلا شركةٍ معروفة');
      final sum = SettleMovesExport.summaryFor(s: s);
      expect(sum.map((x) => '${x.label}=${x.value}').toList(), [
        'رصيد مدوَّر=IQD 5,000',
        'تفعيلات نقدية=IQD 70,000'.replaceFirst('تفعيلات نقدية', sum[1].label),
        '${sum[2].label}=IQD 20,000',
        '${sum[3].label}=IQD 15,000',
        'المتوقّع في الصندوق=IQD 80,000',
        'المستلَم فعلاً=IQD 75,000',
        'المُرحَّل للفترة التالية=IQD 5,000',
      ]);
      expect([sum[1].tone, sum[3].tone, sum[5].tone, sum[6].tone], [PdfTone.good, PdfTone.bad, PdfTone.good, PdfTone.warn]);
      final cur = CurrentAccount.fromJson(_current(c))!;
      final cs = SettleMovesExport.summaryFor(cur: cur);
      expect('${cs.first.label}=${cs.first.value}', 'في الصندوق الآن=IQD 1,000,000');
      expect(cs.map((x) => x.label), contains('من المدراء الفرعيّين'), reason: 'بطاقة المدراء كما على الشاشة');
    });
  });

  // ── الشاشة: «حركات الفترة» وسند التسوية ───────────────────────────────────────────────────────────────────────────────────
  group('الشاشة', () {
    late _Server server;
    late List<ReportExportRequest> got;
    setUp(() {
      got = [];
      ReportExportActions.debugSink = (r) async => got.add(r);
    });
    tearDown(() async {
      ReportExportActions.debugSink = null;
      await visualTearDown();
    });

    Future<void> open(WidgetTester t, {VisualDevice d = _tall, int extra = 0, int? failAt, double? textScale}) async {
      final inner = await visualSetUp(s1bSasOwner);
      server = _Server(c, inner, extra: extra)..failAt = failAt;
      ApiClient.dio.httpClientAdapter = server;
      // صفحة ٥٠٠ حركة أكبر من ٥٠KB ⇒ Dio يفكّها بخيطٍ خلفيّ (compute) لا يتقدّم في زمن الاختبار الوهميّ — فكٌّ متزامن هنا
      final was = ApiClient.dio.transformer;
      ApiClient.dio.transformer = SyncTransformer();
      addTearDown(() => ApiClient.dio.transformer = was);
      await pumpVisual(t, d,
          home: (_) => const SettlementsScreen(),
          wrap: textScale == null
              ? null
              : (child) => Builder(
                    builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(textScale)), child: child),
                  ));
      await settle(t, seconds: 3);
    }

    Future<void> tapKey(WidgetTester t, Finder f) async {
      await t.ensureVisible(f);
      await t.pump();
      await t.tap(f);
      await settle(t, seconds: 2);
    }

    Finder inBar(String bar, String label) => find.descendant(of: find.byKey(ValueKey(bar)), matching: find.text(label));

    testWidgets('«حركات الفترة»: PDF يجلب الحركات كلّها (١٢٤٥ بثلاث صفحات) لا المعروض — وExcel وواتساب بالملفّ نفسه', (t) async {
      await open(t, extra: 1200);
      expect(find.byKey(const ValueKey('settle-export')), findsOneWidget);
      expect(find.text('الحركات كاملةً بملفّ — كالتقارير'), findsOneWidget);
      final before = List.of(server.moves);
      expect(before.every((q) => q.offset == 0 && q.limit == 100), isTrue, reason: 'طلب الشاشة كما كان حرفاً');
      await tapKey(t, inBar('settle-export', 'PDF'));
      expect(got.length, 1);
      final r = got.single;
      expect(r.how, 'pdf');
      expect(r.title, 'حركات الحساب الحاليّ');
      expect(r.subtitle, matches(RegExp(r'^من 2026-.+ حتى الآن$')));
      expect(r.columns, SettleMovesExport.columns);
      expect(r.columnWeights, SettleMovesExport.weights);
      expect(r.rows.length, 1245);
      expect(server.moves.skip(before.length).map((q) => '${q.scope}:${q.offset}:${q.limit}').toList(),
          ['current:0:500', 'current:500:500', 'current:1000:500']);
      expect(r.details, contains('عدد الحركات: 1,245'));
      expect(r.details.any((x) => x.startsWith('ناقص')), isFalse);
      expect(r.details.first, 'الشركة: مهدي العبيدي', reason: 'اسم الصفحة المفتوحة');
      expect(r.summary.first.label, 'في الصندوق الآن');
      // بالتسلسل (١٠ ديسمبر — المالك: «مفروض يبدي بالتسلسل»): أوّل سطرٍ أقدم حركة وآخره أحدثها، بالاسم العربيّ ثمّ اليوزر
      expect(r.rows.last.take(3).toList(), ['علي كاظم', 'ali.k', '35000']);
      expect(r.rows.first.take(3).toList(), ['user1199', 'user1199', '2199']);
      await tapKey(t, inBar('settle-export', 'Excel'));
      await tapKey(t, inBar('settle-export', 'واتساب'));
      expect(got.map((x) => x.how).toList(), ['pdf', 'csv', 'share']);
      expect(got.map((x) => x.rows.length).toSet(), {1245});
      expect(got[1].columnWeights, isNull, reason: 'Excel بلا أوزان PDF');
      expect(t.takeException(), isNull);
    });

    testWidgets('صفحةٌ تعذّرت ⇒ لا ملفّ ورسالةٌ تقول ذلك، والأزرار تعود', (t) async {
      await open(t, extra: 1200, failAt: 500);
      await tapKey(t, inBar('settle-export', 'PDF'));
      expect(got, isEmpty, reason: 'لا ملفّ ناقصٌ بصمت');
      expect(find.textContaining('تعذّر جلب كلّ الحركات — لم يُصدَّر الملفّ'), findsOneWidget);
      expect(find.byKey(const ValueKey('settle-export-busy')), findsNothing);
      server.failAt = null;
      await settle(t, seconds: 4);
      await tapKey(t, inBar('settle-export', 'PDF'));
      expect(got.single.rows.length, 1245);
      expect(t.takeException(), isNull);
    });

    testWidgets('سند التسوية: الأزرار تحت «حركات هذه التسوية» بلا فتحها، والملفّ كلّ حركات السند برأسه وبطاقاته', (t) async {
      await open(t);
      await _openVoucher(t, 6);
      expect(find.byKey(const ValueKey('settle-dexport')), findsOneWidget);
      expect(server.moves.where((q) => q.scope == '12'), isEmpty, reason: 'القائمة مطويّة — لا طلب قبل الضغط');
      await tapKey(t, inBar('settle-dexport', 'PDF'));
      final r = got.single;
      expect(r.title, 'حركات التسوية #6');
      expect(r.rows.length, 4);
      expect(r.details, containsAll(['الشركة: مهدي العبيدي', 'عدد الحركات: 4']));
      expect(r.summary.map((x) => x.label).toList().sublist(r.summary.length - 3),
          ['المتوقّع في الصندوق', 'المستلَم فعلاً', 'المُرحَّل للفترة التالية']);
      expect(server.moves.where((q) => q.scope == '12').map((q) => '${q.offset}:${q.limit}').toList(), ['0:500']);
      // بالتسلسل: من الأقدم إلى الأحدث (الخادم يرسلها الأحدث أوّلاً)
      expect(r.rows.map((x) => x[2]).toList(), ['35000', '-15000', '35000', '20000']);
      expect(t.takeException(), isNull);
    });

    testWidgets('أضيق هاتف ٣٢٠ بخطٍّ ×1.2: الأزرار والتسمية وسطر التقدّم بلا فيض', (t) async {
      await open(t, d: const VisualDevice('', Size(320, 2400), 1), textScale: 1.2, extra: 1200);
      expect(find.byKey(const ValueKey('settle-export')), findsOneWidget);
      server.delay = const Duration(milliseconds: 600);
      await t.ensureVisible(inBar('settle-export', 'PDF'));
      await t.pump();
      await t.tap(inBar('settle-export', 'PDF'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('settle-export-busy')), findsOneWidget, reason: 'سطر التقدّم أثناء الجلب');
      await settle(t, seconds: 3);
      expect(got.single.rows.length, 1245);
      await _openVoucher(t, 6);
      expect(find.byKey(const ValueKey('settle-dexport')), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  // ── لقطاتٌ للعين: الشاشة والسند فاتحاً وداكناً، والملفّان PDF ─────────────────────────────────────────────────────────────
  group('لقطات', () {
    late List<ReportExportRequest> got;
    setUp(() {
      got = [];
      ReportExportActions.debugSink = (r) async => got.add(r);
    });
    tearDown(() async {
      ReportExportActions.debugSink = null;
      await visualTearDown();
    });

    Future<void> shot(WidgetTester t, String name) async {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
      final png = await t.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 3);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        return data!.buffer.asUint8List();
      });
      final f = File('${visualOutDir()}/settle_moves_$name.png');
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(png!, flush: true);
      expect(t.takeException(), isNull, reason: name);
    }

    Future<void> pdf(WidgetTester t, ReportExportRequest r, String name) async {
      final bytes = await t.runAsync(() async {
        final doc = await ReportPdf.build(
          title: r.title,
          subtitle: r.subtitle,
          details: r.details,
          columns: r.columns,
          rows: r.rows,
          columnWeights: r.columnWeights,
          summary: r.summary,
          printedAt: DateTime(2026, 12, 6, 10, 30),
        );
        return doc.save();
      });
      final f = File('${visualOutDir()}/settle_moves_$name.pdf');
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(bytes!, flush: true);
    }

    for (final dark in [false, true]) {
      final tag = dark ? 'dark' : 'light';
      testWidgets('لقطات $tag', (t) async {
        debugDisableShadows = false;
        final inner = await visualSetUp(s1bSasOwner);
        ApiClient.dio.httpClientAdapter = _Server(c, inner);
        final was = ApiClient.dio.transformer;
        ApiClient.dio.transformer = SyncTransformer();
        addTearDown(() => ApiClient.dio.transformer = was);
        final d = VisualDevice('', const Size(430, 932), 3, dark: dark);
        await pumpVisual(t, d, home: (_) => const SettlementsScreen());
        await settle(t, seconds: 3);
        await t.ensureVisible(find.byKey(const ValueKey('settle-export')));
        await t.pump();
        // عنوان «حركات الفترة» فوق الأزرار ظاهرٌ معها
        await Scrollable.ensureVisible(t.element(find.byKey(const ValueKey('settle-export'))), alignment: 0.35);
        await settle(t, seconds: 1);
        await shot(t, '1_current_$tag');
        if (!dark) {
          await t.tap(find.descendant(of: find.byKey(const ValueKey('settle-export')), matching: find.text('PDF')));
          await settle(t, seconds: 2);
          await pdf(t, got.last, 'current');
        }
        await _openVoucher(t, 6);
        await t.ensureVisible(find.byKey(const ValueKey('settle-dexport')));
        await settle(t, seconds: 1);
        await shot(t, '2_voucher_$tag');
        if (!dark) {
          await t.tap(find.descendant(of: find.byKey(const ValueKey('settle-dexport')), matching: find.text('PDF')));
          await settle(t, seconds: 2);
          await pdf(t, got.last, 'voucher');
        }
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 6));
        debugDisableShadows = true;
      });
    }
  });
}

const _tall = VisualDevice('', Size(430, 2400), 1);

/// يفتح سند التسوية رقم [number] من «سجلّ التسويات» (مطويٌّ أوّل مرّة؛ القائمة كسولة ⇒ تمريرٌ إليه أوّلاً).
Future<void> _openVoucher(WidgetTester t, int number) async {
  final history = find.byKey(const ValueKey('settle-history'));
  final list = find.ancestor(of: find.byKey(const ValueKey('settle-moves')), matching: find.byType(Scrollable)).first;
  await t.scrollUntilVisible(history, 400, scrollable: list);
  await t.pump();
  final tile = find.descendant(of: history, matching: find.text('تسوية #$number'));
  if (tile.evaluate().isEmpty) {
    await t.tap(find.descendant(of: history, matching: find.text('سجلّ التسويات')).first);
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }
  await t.scrollUntilVisible(tile.first, 300, scrollable: list);
  await t.pump();
  await t.tap(tile.first);
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

BoxMovement _m(Map<String, Object?> j) => BoxMovement.fromJson({'created_at': '2026-11-28T07:00:00.000Z', ...j})!;

/// كلّ نوعٍ يصل من الخادم بشكله (أسماء الحقول من listMovements وسطر الاسم من settlementNames).
List<BoxMovement> _kinds() => [
      _m({'source': 'activity', 'id': 1, 'kind': 'cash_activation', 'direction': 'in', 'amount': 35000, 'subscriber': 'ali.k', 'subscriber_name': 'علي كاظم', 'package_name': 'Light--1'}),
      _m({'source': 'activity', 'id': 2, 'kind': 'debt_payment', 'direction': 'in', 'amount': 20000, 'subscriber': 'ali77', 'employee_id': 7, 'employee_username': 'acc.ahmed', 'employee_name': 'أحمد المحاسب', 'payment_activity_id': 2}),
      _m({'source': 'expense', 'id': 3, 'kind': 'expense', 'direction': 'out', 'amount': 15000, 'description': 'وقود المولّدة', 'expense_date': '2026-11-20 09:00:00', 'backdated': true, 'employee_id': 7, 'employee_name': 'أحمد المحاسب'}),
      _m({'source': 'sale', 'id': 4, 'kind': 'sale', 'direction': 'in', 'amount': 45000, 'subscriber': 'مكتب الإسراء', 'description': 'بيع: راوتر TP-Link ×1'}),
      _m({'source': 'sale', 'id': 5, 'kind': 'sale', 'direction': 'in', 'amount': 45000, 'subscriber': null, 'description': 'بيع: راوتر TP-Link ×1'}),
      _m({'source': 'sale', 'id': 11, 'kind': 'sale', 'direction': 'in', 'amount': 25000, 'subscriber': 'zahra@x', 'subscriber_name': 'زهراء محمد', 'description': 'بيع: سلك ×20'}),
      _m({'source': 'manager', 'id': 6, 'kind': 'manager_deposit', 'direction': 'in', 'amount': 100000, 'manager': 'مدير حي الجامعة', 'description': 'شحن رصيد نقدي'}),
      _m({'source': 'activity', 'id': 7, 'kind': 'debt_payment_void', 'direction': 'out', 'amount': 20000, 'subscriber': 'hussein77', 'subscriber_name': 'حسين علي', 'employee_id': 7, 'employee_name': 'أحمد المحاسب'}),
      _m({'source': 'employee', 'id': 8, 'kind': 'emp_advance', 'direction': 'out', 'amount': 50000, 'description': 'سلفة: أحمد المحاسب — سلفة الشهر'}),
      _m({'source': 'transfer', 'id': 9, 'kind': 'transfer_withdraw', 'direction': 'in', 'amount': 80000, 'description': 'سحب من زين كاش للصندوق — حوالة اليوم'}),
      _m({'source': 'purchase', 'id': 10, 'kind': 'purchase', 'direction': 'out', 'amount': 300000, 'description': 'شراء مواد: راوتر TP-Link ×10'}),
    ];

Map<String, dynamic> _record(Map<String, dynamic> c, int id, {bool voided = false, String? actor}) {
  final r = ((c['list'] as Map)['data']['items'] as List).cast<Map<String, dynamic>>().firstWhere((x) => x['id'] == id);
  const zero = {'sum': 0, 'count': 0};
  return {
    ...r,
    'status': voided ? 'voided' : r['status'],
    'opening_balance': 5000, 'cash_activations': {'sum': 70000, 'count': 2}, 'debt_payments': {'sum': 20000, 'count': 1}, 'sales_cash': zero,
    'cash_in': 90000, 'expenses': {'sum': 15000, 'count': 1}, 'goods_purchases': zero, 'employee_moves': zero, 'transfer_withdrawals': zero,
    'manager_moves': zero, 'new_debts': zero, 'expected_amount': 80000, 'received_amount': 75000, 'carried_amount': 5000,
    'note': null, 'admin_username': 'admin@test', 'acting_employee_id': actor == null ? null : 7, 'acting_employee_username': actor,
    'voided_at': voided ? r['cut_at'] : null, 'voided_by': voided ? 'admin@test' : null, 'void_reason': voided ? 'خطأ بالمبلغ' : null,
    'created_at': r['cut_at'], 'collectors': [],
  };
}

Map<String, dynamic> _current(Map<String, dynamic> c) {
  final head = ((c['list'] as Map)['data']['items'] as List).first as Map<String, dynamic>;
  const zero = {'sum': 0, 'count': 0};
  return {
    'started': true,
    'head': _record(c, head['id'] as int),
    'period': {'start_at': head['cut_at'], 'until_at': '2026-11-28T09:00:00.000Z'},
    'cut': {'head_id': head['id'], 'activity_id': 999, 'expense_id': 99, 'sale_id': 0, 'sale_cash_id': 0},
    'totals': {
      'opening_balance': 0, 'cash_activations': {'sum': 70000, 'count': 2}, 'debt_payments': {'sum': 800000, 'count': 40},
      'sales_cash': {'sum': 45000, 'count': 1}, 'cash_in': 1015000, 'expenses': {'sum': 15000, 'count': 1}, 'goods_purchases': zero,
      'employee_moves': zero, 'transfer_withdrawals': zero, 'manager_moves': {'sum': 100000, 'count': 1}, 'new_debts': zero,
      'expected_amount': 1000000,
    },
    'collectors': [],
    'can_settle': true,
    'can_void': true,
  };
}

/// خادمٌ وهميّ: الحساب والسجلّ والسند من عالم العقد، والحركات **صفحاتٍ** بـ offset/limit (سقف ٥٠٠ كالخادم) — وما سواها للخادم
/// المرئيّ ([VisualServer]: بقيّة الشاشة).
class _Server implements HttpClientAdapter {
  _Server(this.c, this.inner, {int extra = 0}) {
    // الاسم العربيّ كما يضيفه مسار /movements (settlementNames) لبعض السطور
    const names = {'ali.k': 'علي كاظم', 'hussein77': 'حسين علي', 'zahra@x': 'زهراء محمد'};
    List<Map<String, dynamic>> named(List raw) => [
          for (final m in raw.cast<Map<String, dynamic>>())
            {...m, if (names[m['subscriber']] != null) 'subscriber_name': names[m['subscriber']]},
        ];
    for (final e in (c['movements'] as Map).entries) {
      all[e.key as String] = named(e.value as List);
    }
    // حركاتٌ أقدم إضافيّة في الحساب الحاليّ — تتجاوز الصفحة الواحدة
    final cur = all['current']!;
    for (var i = 0; i < extra; i++) {
      cur.add({
        'source': 'activity', 'id': 50000 + i, 'kind': i.isEven ? 'debt_payment' : 'cash_activation', 'direction': 'in', 'amount': 1000 + i,
        'created_at': DateTime.utc(2026, 11, 20).subtract(Duration(minutes: i)).toIso8601String(), 'subscriber': 'user$i',
        'employee_id': null, 'employee_username': null, 'employee_name': null,
      });
    }
  }

  final Map<String, dynamic> c;
  final HttpClientAdapter inner;
  final all = <String, List<Map<String, dynamic>>>{};
  final moves = <({String scope, int offset, int limit})>[];
  int? failAt;
  Duration? delay;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    Object? body;
    var status = 200;
    final qp = o.queryParameters;
    final one = RegExp(r'^/api/v2/settlements/(\d+)$').firstMatch(o.path);
    if (o.path == '/api/v2/settlements/current') {
      body = {'success': true, 'data': _current(c)};
    } else if (o.path == '/api/v2/settlements/movements') {
      final s = '${qp['settlement'] ?? 'current'}';
      final off = int.tryParse('${qp['offset'] ?? 0}') ?? 0;
      final lim = ((int.tryParse('${qp['limit'] ?? 100}') ?? 100).clamp(1, 500)).toInt();
      moves.add((scope: s, offset: off, limit: lim));
      if (delay != null) await Future<void>.delayed(delay!);
      if (failAt != null && off >= failAt!) {
        status = 409;
        body = {'success': false, 'message': 'تعذّر جلب حركات الصندوق'};
      } else {
        final rows = all[s] ?? const [];
        final end = (off + lim).clamp(0, rows.length);
        body = {
          'success': true,
          'data': {'items': off >= rows.length ? const [] : rows.sublist(off, end), 'has_more': end < rows.length, 'limit': lim, 'offset': off},
        };
      }
    } else if (o.path == '/api/v2/settlements') {
      body = {'success': true, 'data': {...((c['list'] as Map)['data'] as Map), 'can_settle': true, 'can_void': true}};
    } else if (one != null) {
      final id = int.parse(one.group(1)!);
      final hit = ((c['list'] as Map)['data']['items'] as List).cast<Map<String, dynamic>>().any((x) => x['id'] == id);
      body = hit ? {'success': true, 'data': _record(c, id)} : null;
      if (!hit) status = 404;
    } else {
      return inner.fetch(o, requestStream, cancelFuture);
    }
    return ResponseBody.fromString(jsonEncode(body ?? {'success': false, 'message': 'غير موجود'}), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}
