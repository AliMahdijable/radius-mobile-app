import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/screens/reports/widgets/report_export.dart';
import 'package:rad_mysvcs/services/file_share.dart';
import 'package:share_plus/share_plus.dart' show XFile;

/// الحاسبة تحفظ ملفّ التصدير ولا تشاركه (١٣ ديسمبر — المالك: «بالحاسوب من اسوي شيرر ملف تصدير … يخرجه الملف بشكل مشاركه
/// وليس حفظ اريد حفظ الملف مثل حفظ الصورة مو يجبرني بمشاركه واستاب ويروح بس اسم»): نافذة «حفظ باسم» بالاسم والامتداد، والملفّ
/// نفسه بايتاً ببايت حيث اختار، و«حُفظ الملفّ: …» بعده؛ الإغلاق لا شيء؛ والهاتف كما كان (ورقة المشاركة).
void main() {
  late Directory tmp;
  final picks = <({String name, String? ext})>[];
  final shared = <List<String>>[];
  String? Function(String name)? answer;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('file_share_desk_');
    FileShare.debugTempDir = () async => tmp;
    picks.clear();
    shared.clear();
    answer = null;
    FileShare.lastSaved = null;
    FileShare.pickSavePath = (name, ext) async {
      picks.add((name: name, ext: ext));
      return answer?.call(name);
    };
  });

  tearDown(() {
    FileShare.debugDesktop = null;
    FileShare.debugSink = null;
    FileShare.debugTempDir = null;
    FileShare.lastSaved = null;
    ReportExportActions.debugSink = null;
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  void sinkShares() {
    FileShare.debugSink = (files, {subject, text, required origin}) async =>
        shared.add([for (final f in files) FileShare.baseName(f.path)]);
  }

  Future<XFile> fileOf(String name, List<int> bytes) async {
    final f = File('${tmp.path}/$name');
    await f.writeAsBytes(bytes, flush: true);
    return XFile(f.path);
  }

  const origin = Rect.fromLTWH(10, 10, 40, 40);

  group('الاسم المقترح', () {
    test('ختم الملّي ثانية ⇒ تاريخٌ ووقتٌ يُقرآن، والامتداد كما هو', () {
      final ms = DateTime(2026, 12, 13, 22, 40, 5).millisecondsSinceEpoch;
      expect(FileShare.suggestedName('/tmp/x/finance_$ms.xlsx'), 'finance_2026-12-13_2240.xlsx');
      expect(FileShare.suggestedName('/tmp/x/report_$ms.pdf'), 'report_2026-12-13_2240.pdf');
    });

    test('اسمٌ بلا ختم يبقى كما هو — وفاصل ويندوز المخلوط', () {
      expect(FileShare.suggestedName('/tmp/x/debts-2026-12-13.xlsx'), 'debts-2026-12-13.xlsx');
      expect(FileShare.suggestedName(r'C:\Users\a\AppData\Local\Temp/subscribers-2026-12-13.xlsx'), 'subscribers-2026-12-13.xlsx');
      expect(FileShare.baseName(r'C:\Users\a\Temp\r.pdf'), 'r.pdf');
    });

    test('الامتداد بحروفٍ صغيرة، وبلا امتداد null', () {
      expect(FileShare.extOf('a.XLSX'), 'xlsx');
      expect(FileShare.extOf('a.pdf'), 'pdf');
      expect(FileShare.extOf('noext'), isNull);
    });
  });

  group('الحاسبة: «حفظ باسم» بدل المشاركة', () {
    test('يُحفظ الملفّ نفسه حيث اختار، والامتداد يُضاف إن حُذف من الاسم', () async {
      FileShare.debugDesktop = true;
      sinkShares(); // لا تُلمس على الحاسبة
      final bytes = List<int>.generate(300, (i) => (i * 7) % 256);
      final x = await fileOf('report_1797190000000.xlsx', bytes);
      final dest = '${tmp.path}/out/تقرير مالي';
      Directory('${tmp.path}/out').createSync();
      answer = (_) => dest;
      final r = await FileShare.share([x], origin: origin, subject: 's');
      expect(r, FileShareResult.saved);
      expect(shared, isEmpty, reason: 'لا ورقة مشاركة على الحاسبة');
      expect(picks.single.ext, 'xlsx');
      expect(picks.single.name, matches(RegExp(r'^report_\d{4}-\d{2}-\d{2}_\d{4}\.xlsx$')));
      final saved = File('$dest.xlsx');
      expect(saved.existsSync(), isTrue);
      expect(saved.readAsBytesSync(), Uint8List.fromList(bytes));
      expect(FileShare.lastSaved, '$dest.xlsx');
      expect(FileShare.savedText(r), 'حُفظ الملفّ: تقرير مالي.xlsx');
    });

    test('اسمٌ مختارٌ بامتداده لا يُكرَّر امتداده', () async {
      FileShare.debugDesktop = true;
      final x = await fileOf('a.pdf', [1, 2, 3]);
      answer = (_) => '${tmp.path}/b.PDF';
      expect(await FileShare.share([x], origin: origin), FileShareResult.saved);
      expect(File('${tmp.path}/b.PDF').readAsBytesSync(), [1, 2, 3]);
      expect(File('${tmp.path}/b.PDF.pdf').existsSync(), isFalse);
    });

    test('إغلاق النافذة ⇒ لا شيء: لا ملفّ ولا رسالة', () async {
      FileShare.debugDesktop = true;
      final x = await fileOf('a.xlsx', [9]);
      final before = tmp.listSync(recursive: true).length;
      answer = (_) => null;
      final r = await FileShare.share([x], origin: origin);
      expect(r, FileShareResult.cancelled);
      expect(tmp.listSync(recursive: true).length, before);
      expect(FileShare.savedText(r), isNull);
    });

    test('تعذّر الكتابة يرمي (المستدعي يقول «فشل…» كما كان)', () async {
      FileShare.debugDesktop = true;
      final x = await fileOf('a.xlsx', [9]);
      answer = (_) => '${tmp.path}/لا-يوجد/b.xlsx';
      await expectLater(FileShare.share([x], origin: origin), throwsA(isA<FileSystemException>()));
    });
  });

  group('الهاتف كما كان', () {
    test('ليس حاسبة ⇒ ورقة المشاركة، ولا نافذة حفظ', () async {
      FileShare.debugDesktop = false;
      sinkShares();
      final x = await fileOf('a.xlsx', [1]);
      final r = await FileShare.share([x], origin: origin);
      expect(r, FileShareResult.shared);
      expect(shared.single, ['a.xlsx']);
      expect(picks, isEmpty);
      expect(FileShare.savedText(r), isNull);
    });

    test('اختبارات المشاركة (debugSink بلا debugDesktop) تبقى مشاركةً ولو جرت على حاسبة', () async {
      sinkShares();
      final x = await fileOf('a.xlsx', [1]);
      expect(await FileShare.share([x], origin: origin), FileShareResult.shared);
      expect(picks, isEmpty);
    });
  });

  /// كتابة الملفّ حقيقيّة (لا وقتٌ وهميّ) ⇒ ننتظرها.
  Future<void> waitFor(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 120 && !done(); i++) {
      await t.pump(const Duration(milliseconds: 50));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    await t.pump();
  }

  Widget host(Future<void> Function(BuildContext c) onTap) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (c) => TextButton(key: const ValueKey('go'), onPressed: () => onTap(c), child: const Text('تصدير')),
            ),
          ),
        ),
      );

  testWidgets('تقرير ⇒ Excel على الحاسبة: يُحفظ ملفّ xlsx حقيقيّ ويظهر «حُفظ الملفّ»', (t) async {
    FileShare.debugDesktop = true;
    final dest = '${tmp.path}/saved_report';
    answer = (_) => dest;
    await t.pumpWidget(host((c) => ReportExportActions.csv(c, title: 'تقرير', columns: const ['اليوزر', 'المبلغ'], rows: const [
          ['ali1', '15000'],
        ])));
    await t.tap(find.byKey(const ValueKey('go')));
    await waitFor(t, () => File('$dest.xlsx').existsSync() && find.textContaining('حُفظ الملفّ').evaluate().isNotEmpty);
    expect(picks.single.ext, 'xlsx');
    final bytes = await t.runAsync(() => File('$dest.xlsx').readAsBytes());
    expect(bytes!.take(2), [0x50, 0x4B], reason: 'xlsx = ملفّ zip');
    expect(find.text('حُفظ الملفّ: saved_report.xlsx'), findsOneWidget);
    expect(find.textContaining('فشل'), findsNothing);
  });

  testWidgets('تقرير ⇒ PDF على الحاسبة: يُحفظ ملفّ PDF ويظهر «حُفظ الملفّ»؛ والإغلاق بلا رسالة', (t) async {
    FileShare.debugDesktop = true;
    final dest = '${tmp.path}/saved_report.pdf';
    answer = (_) => dest;
    Future<void> go(BuildContext c) => ReportExportActions.sharePdf(c, title: 'تقرير', columns: const ['اليوزر', 'المبلغ'], rows: const [
          ['ali1', '15000'],
        ]);
    await t.pumpWidget(host(go));
    await t.tap(find.byKey(const ValueKey('go')));
    await waitFor(t, () => File(dest).existsSync() && find.textContaining('حُفظ الملفّ').evaluate().isNotEmpty);
    expect(picks.single.ext, 'pdf');
    final bytes = await t.runAsync(() => File(dest).readAsBytes());
    expect(String.fromCharCodes(bytes!.take(4)), '%PDF');
    expect(find.text('حُفظ الملفّ: saved_report.pdf'), findsOneWidget);

    // الإغلاق: لا ملفّ جديد ولا رسالة جديدة
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(host(go));
    answer = (_) => null;
    await t.tap(find.byKey(const ValueKey('go')));
    await waitFor(t, () => picks.length == 2);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('حُفظ الملفّ'), findsNothing);
    expect(find.textContaining('فشل'), findsNothing);
  });
}
