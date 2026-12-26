import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/big_subscribers_api.dart';
import '../../api/debts_import_api.dart';
import '../../api/deleted_debts_api.dart';
import '../../api/subscribers_api.dart';
import '../../core/util/bidi.dart';
import '../../core/util/format.dart';
import '../../core/widgets/design_sheet.dart';
import '../../models/subscriber.dart';
import '../../services/debts_import/debts_match.dart';
import '../../services/debts_import/pdf_reader.dart';
import '../../services/debts_import/xlsx_lite.dart';
import '../../services/file_share.dart';
import '../../services/provider_service.dart';
import '../../services/subscriber_events.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../reports/v2/report_kit.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «استيراد / تصدير الديون» بالتطبيق (٢٣ نوفمبر — المالك: «قسم استيراد وتصدير الديون اريد ينضاف مثل الويب للهاتف»): كالموقع
/// pages/DebtsImport.tsx — التصدير (المدينون، كلّ المشتركين، قالب) بملفّ Excel نفسه، والاستيراد من Excel/CSV بالاستبدال أو الإضافة،
/// والمطابقة باليوزر ثمّ الهاتف بقواعد الموقع حرفاً ([matchDebtRows])، ومعاينةٌ قبل التطبيق، والتطبيق دفعاتٍ (١٥) بتقدّمها، ونتيجةٌ
/// بأسباب ما لم يُطبَّق، و«غير موجود» ⇒ «ديون المحذوفين». لصاحب الحساب وحده (لا يُعرض للموظّف؛ الخادم يردّه OWNER_ONLY).
class DebtsImportScreen extends StatefulWidget {
  const DebtsImportScreen({super.key});

  static String get title => tl('استيراد / تصدير الديون');

  /// للاختبار: ملفٌّ يُختار بلا نافذة الاختيار.
  @visibleForTesting
  static Future<({String name, Uint8List bytes})?> Function()? debugPick;

  /// للاختبار: ما يُصدَّر (اسم الملفّ وبايتاته) بدل المشاركة.
  @visibleForTesting
  static Future<void> Function(String fileName, Uint8List bytes)? debugExport;

  /// للاختبار: قارئ الـPDF بلا WebView (الاختبار لا يملك متصفّحاً) — ناتج قارئ الموقع الحقيقيّ مخزّناً.
  @visibleForTesting
  static Future<PdfDebtsResult> Function(Uint8List bytes)? debugPdfReader;

  @override
  State<DebtsImportScreen> createState() => _DebtsImportScreenState();
}

/// المشترك كما يحتاجه المطابِق — بهويّته (صفّان يصلان المشترك نفسه يُعرفان بالكائن نفسه).
class _Sub implements DebtMatchSub {
  _Sub(this.s);
  final Subscriber s;
  @override
  String get username => s.username;
  @override
  String? get phone => s.phone;
  @override
  String? get firstname => s.firstname;
  @override
  String? get lastname => s.lastname;

  /// الدين كما يكتبه الخادم في القائمة (`debt`) — كالموقع `sub.debt`.
  double get debt => s.debt ?? 0;
  bool get hasDebt => s.hasDebtFlag && (s.debt ?? 0) > 0;
  String get fullName => '${s.firstname} ${s.lastname}'.trim();
}

class _Parsed {
  _Parsed(this.row, this.m);
  final DebtFileRow row;
  final DebtMatchOut<_Sub> m;
  DebtMatchKind get kind => m.kind;
  _Sub? get sub => m.sub;
}

class _Progress {
  _Progress(this.total);
  final int total;
  int done = 0;
  List<String> current = const [];
  List<String> lastApplied = const [];
  int pending = 0;
}

class _DebtsImportScreenState extends State<DebtsImportScreen> {
  static const _chunk = 15;

  int? _bigTotal;
  List<_Sub>? _subs;
  String? _subsError;
  bool _loadingSubs = true;

  String _mode = 'set';
  String _fileName = '';
  List<_Parsed> _rows = const [];
  bool _applyReview = false;
  int _shown = 100;
  bool _reading = false;

  _Progress? _progress;
  DebtImportResult? _result;

  /// قارئ الـPDF (قارئ الموقع في WebView مخفيّ) — الـWebView في الشجرة أثناء القراءة وحدها.
  final _pdf = PdfDebtsReader();

  bool _deletedEnabled = false;
  DeletedImportResult? _deletedResult;
  List<({String name, double amount, String phone, String username})> _deletedSent = const [];
  bool _deletedBusy = false;

  bool get _busy => _progress != null;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    // الحساب الكبير (≥ ٥٠٠٠): المطابقة تحتاج القائمة الكاملة دفعةً — لا تُطلب (كالموقع)
    final big = await BigSubscribersApi.probe();
    if (!mounted) return;
    if (big > 0) {
      setState(() {
        _bigTotal = big;
        _loadingSubs = false;
      });
      return;
    }
    final subs = await SubscribersApi.loadAll();
    if (!mounted) return;
    setState(() {
      _loadingSubs = false;
      _subs = subs == null ? null : [for (final s in subs) _Sub(s)];
      _subsError = subs == null ? (SubscribersApi.lastListError ?? tl('تعذّر جلب قائمة المشتركين')) : null;
    });
    final dd = await DeletedDebtsApi.list();
    if (mounted) setState(() => _deletedEnabled = dd.page?.enabled == true);
  }

  void _say(String msg, {bool error = false}) {
    if (!mounted) return;
    // الأحدث يحلّ محلّ ما قبله (٣٠ نوفمبر): نتيجة الاستيراد كانت تنتظر خلف رسالة قراءة الملفّ ثوانيَ
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: error ? AppColors.error : null,
        behavior: SnackBarBehavior.floating,
      ));
  }

  // ═══════════════ التصدير ═══════════════

  List<Object?> _sheetRow(_Sub s, Object? amount) => [
        s.s.username,
        amount,
        s.fullName,
        s.s.phone ?? '',
        s.s.profileName ?? '',
        s.s.expiration ?? '',
      ];

  /// الحالة نصّاً للملفّ (كالموقع statusText): معطَّل، منتهٍ (أيّامه سالبة أو انتهاؤه مضى)، وإلّا فعّال.
  static String _status(Subscriber s) {
    if (!s.isEnabled) return tl('معطّل');
    final d = s.remainingDays;
    if (d != null) return d < 0 ? tl('منتهٍ') : tl('فعّال');
    final t = DateTime.tryParse((s.expiration ?? '').replaceFirst(' ', 'T'));
    if (t != null) return t.isBefore(DateTime.now()) ? tl('منتهٍ') : tl('فعّال');
    return '';
  }

  String get _today {
    final n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
  }

  /// الملفّ إلى ورقة المشاركة عند [origin] (موضع الزرّ — [FileShare.originOf]): بلاه يفشل التصدير على الآيفون بـiOS 26+.
  Future<void> _share(String fileName, Uint8List bytes, Rect origin) async {
    final sink = DebtsImportScreen.debugExport;
    if (sink != null) return sink(fileName, bytes);
    final dir = await FileShare.temp();
    final f = File('${dir.path}/$fileName');
    await f.writeAsBytes(bytes, flush: true);
    final r = await FileShare.share(
      [XFile(f.path, mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', name: fileName)],
      origin: origin,
      subject: fileName,
    );
    // الحاسبة: «حُفظ الملفّ: …» (١٣ ديسمبر — الحفظ بدل المشاركة، [FileShare])
    final saved = FileShare.savedText(r);
    if (saved != null) _say(saved);
  }

  static List<String> get _sheetHeaders => _sheetHeadersTl.value;
  static final _sheetHeadersTl = TlMemo(() => ['username', 'amount', tl('الاسم'), tl('رقم الهاتف'), tl('الباقة'), tl('تاريخ النفاذ')]);

  List<_Sub> get _debtors => [
        for (final s in _subs ?? const <_Sub>[])
          if (s.hasDebt) s
      ];

  Future<void> _exportDebtors(BuildContext from) async {
    final origin = FileShare.originOf(from);
    final d = _debtors;
    if (d.isEmpty) return _say(tl('لا توجد ديون للتصدير'));
    try {
      await _share('debts-$_today.xlsx',
          writeXlsx(sheetName: 'Debts', headers: _sheetHeaders, rows: [for (final s in d) _sheetRow(s, s.debt)]), origin);
    } catch (_) {
      _say(tl('فشل تصدير ملف الديون'), error: true);
    }
  }

  Future<void> _exportAll(BuildContext from) async {
    final origin = FileShare.originOf(from);
    final all = _subs ?? const <_Sub>[];
    if (all.isEmpty) return _say(tl('لا مشتركين للتصدير'));
    try {
      // «أرقام تواصل إضافيّة» عمودان بعد «المدير» حين تكون مفتوحةً للحساب (كالموقع)
      final contacts = await DebtsImportApi.contactsAll();
      final rows = [
        for (final s in all)
          [
            ..._sheetRow(s, s.hasDebt ? s.debt : 0),
            _status(s.s),
            s.s.parentUsername ?? '',
            if (contacts != null) ...[contacts[s.s.username]?.wa2 ?? '', contacts[s.s.username]?.tg ?? ''],
          ],
      ];
      await _share(
        'subscribers-$_today.xlsx',
        writeXlsx(
            sheetName: 'Subscribers',
            headers: [
              ..._sheetHeaders,
              'الحالة',
              'المدير',
              if (contacts != null) ...[tl('واتساب ثانٍ'), tl('تلغرام')],
            ],
            rows: rows),
        origin,
      );
    } catch (_) {
      _say(tl('فشل تصدير المشتركين'), error: true);
    }
  }

  Future<void> _exportTemplate(BuildContext from) async {
    final origin = FileShare.originOf(from);
    try {
      await _share(
          'debts-import-template.xlsx',
          writeXlsx(
              sheetName: 'Debts', headers: _sheetHeaders, rows: [for (final s in (_subs ?? const <_Sub>[]).take(3)) _sheetRow(s, '')]),
          origin);
    } catch (_) {
      _say(tl('فشل تنزيل القالب'), error: true);
    }
  }

  // ═══════════════ الاستيراد ═══════════════

  Future<({String name, Uint8List bytes})?> _pickFile() async {
    final hook = DebtsImportScreen.debugPick;
    if (hook != null) return hook();
    final desktop = !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    final f = await openFile(acceptedTypeGroups: [
      if (desktop) const XTypeGroup(label: 'Excel / CSV / PDF', extensions: ['xlsx', 'csv', 'txt', 'pdf']),
    ]);
    if (f == null) return null;
    if (await f.length() > 20 * 1024 * 1024) {
      _say(tl('الملفّ أكبر من المعقول (أكثر من ٢٠ ميغا)'), error: true);
      return null;
    }
    return (name: f.name, bytes: await f.readAsBytes());
  }

  Future<void> _pick() async {
    // المطابقة بقائمةٍ لم تصل = «غير موجود» للكلّ — يُرفع الملفّ بعد وصولها
    final subs = _subs;
    if (subs == null) {
      return _say(
          _subsError != null ? tl('تعذّر جلب قائمة المشتركين — حدّث الصفحة ثمّ اختر الملفّ') : tl('انتظر تحميل قائمة المشتركين ثمّ اختر الملفّ'),
          error: true);
    }
    final f = await _pickFile();
    if (f == null || !mounted) return;
    setState(() {
      _reading = true;
      _result = null;
      _deletedResult = null;
    });
    try {
      final bytes = f.bytes;
      final lower = f.name.toLowerCase();
      final isPdf =
          lower.endsWith('.pdf') || (bytes.length > 4 && bytes[0] == 0x25 && bytes[1] == 0x50 && bytes[2] == 0x44 && bytes[3] == 0x46);
      List<DebtFileRow> extracted;
      var seqWarning = false;
      if (isPdf) {
        // تقرير PDF (من نظامٍ آخر غالباً): يُقرأ بقارئ الموقع نفسه — بمواضع الكلمات، وصفٌّ بلا يوزر يُطابَق بالهاتف كالموقع
        final hook = DebtsImportScreen.debugPdfReader;
        if (hook == null && !PdfDebtsReader.supported) {
          setState(() => _reading = false);
          return _say(tl('قراءة الـPDF على الهاتف — على الحاسبة ارفعه من الموقع، أو احفظه Excel'), error: true);
        }
        final res = hook != null
            ? await hook(bytes)
            : await _pdf.read(bytes, onChange: () {
                if (mounted) setState(() {});
              });
        if (!mounted) return;
        extracted = res.fileRows;
        if (extracted.isEmpty) {
          setState(() => _reading = false);
          return _say(tl('لم نجد جدول ديون في الـPDF — جرّب Excel'), error: true);
        }
        seqWarning = res.seqBroken;
      } else {
        extracted = _tableRows(bytes);
      }
      final matches = matchDebtRows([for (final r in extracted) r.input], subs);
      final parsed = [for (var i = 0; i < extracted.length; i++) _Parsed(extracted[i], matches[i])];
      if (!mounted) return;
      setState(() {
        _reading = false;
        _fileName = f.name;
        _rows = parsed;
        _applyReview = false;
        _shown = 100;
      });
      final c = _counts;
      _say(tl('{0} مطابق'
          '{1}، '
          '{2} للمراجعة، {3} غير موجود، {4} غير صالح'
          '{5}', [c[DebtMatchKind.username]! + c[DebtMatchKind.phone]!, c[DebtMatchKind.phone]! > 0 ? tl(' (منها {0} بالهاتف)', [c[DebtMatchKind.phone]]) : '', c[DebtMatchKind.review]! + c[DebtMatchKind.ambiguous]!, c[DebtMatchKind.notFound], c[DebtMatchKind.invalid], seqWarning ? tl(' — ترقيم الـPDF غير متّصل: قارن عدد الصفوف بالملف قبل التطبيق') : '']));
    } on _ReadStop catch (e) {
      if (mounted) setState(() => _reading = false);
      _say(e.message, error: true);
    } on PdfReadError catch (e) {
      if (mounted) setState(() => _reading = false);
      _say(e.message, error: true);
    } on XlsxReadError catch (e) {
      if (mounted) setState(() => _reading = false);
      _say(e.message, error: true);
    } catch (_) {
      if (mounted) setState(() => _reading = false);
      _say(tl('فشل قراءة الملف'), error: true);
    }
  }

  /// Excel (xlsx) أو CSV ⇒ صفوف الديون — ‎.xls/.ods القديمة برسالةٍ ([_ReadStop]).
  List<DebtFileRow> _tableRows(Uint8List bytes) {
    final kind = sheetKindOf(bytes);
    List<List<String>> table;
    switch (kind) {
      case SheetKind.xlsx:
        table = readXlsxRows(bytes);
      case SheetKind.xls:
      case SheetKind.ods:
        throw _ReadStop(tl('هذه صيغة Excel قديمة ({0}) — احفظ الملفّ xlsx أو CSV ثمّ ارفعه', [kind == SheetKind.xls ? 'xls' : 'ods']));
      case SheetKind.other:
        var text = utf8.decode(bytes, allowMalformed: true);
        if (text.startsWith('\uFEFF')) text = text.substring(1); // TextDecoder يحذف BOM كالموقع
        table = parseCsv(text);
    }
    if (table.isEmpty) throw _ReadStop(tl('الملف فارغ'));
    return debtRowsOfTable(table);
  }

  Map<DebtMatchKind, int> get _counts {
    final c = {for (final k in DebtMatchKind.values) k: 0};
    for (final r in _rows) {
      c[r.kind] = c[r.kind]! + 1;
    }
    return c;
  }

  /// صفٌّ يُطبَّق: مطابقٌ باليوزر أو بالهاتف، و«الاسم مختلف» باختيارٍ صريح وحده.
  bool _willApply(_Parsed r) =>
      r.kind == DebtMatchKind.username || r.kind == DebtMatchKind.phone || (_applyReview && r.kind == DebtMatchKind.review);

  int get _applyCount {
    final c = _counts;
    return c[DebtMatchKind.username]! + c[DebtMatchKind.phone]! + (_applyReview ? c[DebtMatchKind.review]! : 0);
  }

  Future<void> _apply() async {
    final rows = [
      for (final r in _rows)
        if (_willApply(r))
          // بالهاتف ⇒ يوزر المشترك المطابَق (الخادم يطبّق باليوزر)
          (username: r.kind == DebtMatchKind.username ? r.row.username : (r.sub?.username ?? ''), amount: r.row.amount),
    ]..removeWhere((r) => r.username.isEmpty);
    if (rows.isEmpty) return _say(tl('لا توجد صفوف صالحة للاستيراد'), error: true);
    final ok = await showConfirmSheet(
      context,
      title: tl('تأكيد {0} عملية {1}؟', [formatIQD(rows.length), _mode == 'add' ? tl('إضافة دين') : tl('استبدال دين')]),
      message: _mode == 'add'
          ? tl('يُضاف مبلغ كلّ صفٍّ فوق دين مشتركه الحالي.')
          : tl('يُمسح دين كلّ مشتركٍ في الملفّ ويُكتب مبلغ الملفّ مكانه. المشتركون غير الموجودين في الملفّ لا يتأثّرون.'),
      confirmLabel: tl('تطبيق {0}', [formatIQD(rows.length)]),
      icon: LucideIcons.wallet300,
      tone: _mode == 'add' ? AppTone.brand : AppTone.danger,
    );
    if (ok != true || !mounted) return;
    final result = DebtImportResult(total: rows.length);
    final p = _Progress(rows.length)..pending = rows.length;
    setState(() {
      _progress = p;
      _result = null;
    });
    String? stoppedMessage;
    var sent = 0;
    for (var i = 0; i < rows.length; i += _chunk) {
      final chunk = rows.sublist(i, i + _chunk > rows.length ? rows.length : i + _chunk);
      final names = [for (final r in chunk) r.username];
      setState(() {
        p.current = names;
        p.pending = rows.length - i - chunk.length;
      });
      final res = await DebtsImportApi.bulkImport(chunk, _mode);
      if (!mounted) return;
      if (res.data != null) {
        result.add(res.data!);
        sent += chunk.length;
        setState(() {
          p.done = sent;
          p.current = const [];
          final applied = [
            for (final d in (res.data!['details'] as List?) ?? const [])
              if (d is Map) '${d['username']}'
          ];
          p.lastApplied = applied.length > 5 ? applied.sublist(applied.length - 5) : applied;
        });
        if (result.stopped != null) {
          stoppedMessage = result.stopped;
          break;
        }
        continue;
      }
      if (res.unknown) {
        // انقطع الردّ: نتيجة الدفعة غير مؤكَّدة — لا تُعاد، والباقي لا يُرسل
        result.unknown.addAll(names);
        stoppedMessage = tl('انقطع الاتّصال أثناء دفعة — نتيجة صفوفها غير مؤكَّدة');
      } else {
        stoppedMessage = res.message ?? tl('لم يُطبَّق');
      }
      break;
    }
    final notSent = rows.length - sent - result.unknown.length;
    setState(() {
      _progress = null;
      _result = result
        ..stopped = stoppedMessage ?? result.stopped
        ..total = rows.length;
      _notSent = notSent < 0 ? 0 : notSent;
    });
    if (result.applied > 0) SubscriberEvents.notifyChange();
    final m = debtImportSummary(result, stopped: stoppedMessage);
    _say(m.text, error: m.error);
  }

  int _notSent = 0;

  // ═══════════════ ديون المحذوفين ═══════════════

  List<_Parsed> get _missing => [
        for (final r in _rows)
          if (r.kind == DebtMatchKind.notFound && r.row.amount > 0 && (r.row.name.isNotEmpty || r.row.username.isNotEmpty)) r,
      ];

  Future<void> _addDeleted({List<({String name, double amount, String phone, String username})>? again}) async {
    final send = again ??
        [
          for (final r in _missing)
            (name: r.row.name.isNotEmpty ? r.row.name : r.row.username, amount: r.row.amount, phone: r.row.phone, username: r.row.username),
        ];
    if (send.isEmpty) return;
    final total = send.fold<double>(0, (a, r) => a + r.amount);
    final ok = await showConfirmSheet(
      context,
      title: again == null
          ? tl('إضافة {0} ديناً لديون المحذوفين؟', [formatIQD(send.length)])
          : tl('إضافة الـ{0} المكرّرة مرّةً ثانية؟', [formatIQD(send.length)]),
      message: again == null
          ? tl('بمجموع {0} {1} — تبقى ديونهم لك وتسدّدها من «ديون المحذوفين».', [kCurrencyCode, formatIQD(total)])
          : tl('ديونٌ أخرى بنفس الاسم والمبلغ أُضيفت قبل أقلّ من ٣٠ دقيقة.'),
      confirmLabel: tl('أضفها'),
      icon: LucideIcons.userX300,
      tone: AppTone.danger,
    );
    if (ok != true || !mounted) return;
    setState(() {
      _deletedBusy = true;
      _deletedSent = send;
    });
    final r = await DebtsImportApi.importDeleted(send, confirmRepeat: again != null);
    if (!mounted) return;
    setState(() {
      _deletedBusy = false;
      if (r.result != null) _deletedResult = r.result;
    });
    final res = r.result;
    if (res == null) return _say(r.message ?? tl('تعذّرت الإضافة'), error: true);
    if (res.added > 0) {
      _say(tl('أُضيف {0} لديون المحذوفين — {1} {2}', [formatIQD(res.added), kCurrencyCode, formatIQD(res.debtAdded)]));
    } else {
      _say(tl('لم يُضف شيء — راجع التفاصيل'), error: true);
    }
  }

  // ═══════════════ الرسم ═══════════════

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return PopScope(
      // أثناء التطبيق لا يُغلق القسم (الدفعات تكمل وتُعرض نتيجتها)
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _busy) _say(tl('انتظر حتى تكتمل الدفعات'));
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(DebtsImportScreen.title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
          iconTheme: IconThemeData(color: AppColors.textHi),
        ),
        body: SafeArea(
          child: ListView(
            key: const ValueKey('dimp-list'),
            padding: EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, MediaQuery.paddingOf(context).bottom + Sp.huge),
            children: _parts(),
          ),
        ),
      ),
    );
  }

  List<Widget> _parts() {
    final out = <Widget>[];
    void add(Widget w) {
      if (out.isNotEmpty) out.add(const SizedBox(height: Sp.md));
      out.add(w);
    }

    final big = _bigTotal;
    if (big != null) {
      add(_note(
        LucideIcons.triangleAlert300,
        tl('حسابك كبير ({0} مشترك): الاستيراد والتصدير بالجملة غير متاحين بعد له — يحتاجان مطابقة كلّ المشتركين دفعةً واحدة، '
        'ومطابقةٌ ناقصة على الديون لا تُجرَّب. المدينون وإجمالي ديونهم في صفحة المشتركين (تبويب «مديون»).', [formatIQD(big)]),
        AppTone.warning,
      ));
      return out;
    }
    if (ProviderService.isEarthlink || ProviderService.isFiberx) {
      add(Text(
        tl('الديون تُحفظ في دفتر MyServices — {0} لا تحفظ ديوناً.', [ProviderService.isEarthlink ? tl('ايرث لنك') : tl('فايبر اكس')]),
        style: AppType.micro(color: AppColors.textMid),
      ));
    }
    add(_exportCard());
    add(_importCard());
    // التقدّم والنتيجة فوق المعاينة (على الهاتف كانت النتيجة تحت مئات الصفوف فلا تُرى)
    if (_progress != null) add(_progressCard(_progress!));
    if (_result != null) add(_resultCard(_result!));
    if (_rows.isNotEmpty) add(_previewCard());
    return out;
  }

  Widget _note(IconData icon, String text, AppTone tone) => Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: BoxDecoration(
          color: tone.softBg,
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: tone.fill.withValues(alpha: 0.35)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 15, color: tone.onSoft)),
            const SizedBox(width: Sp.sm),
            Expanded(child: Text(text, style: AppType.micro(color: tone.onSoft).copyWith(height: 1.5))),
          ],
        ),
      );

  /// [onTap] يأخذ سياق الزرّ نفسه — منه موضع ورقة المشاركة ([FileShare.originOf]).
  Widget _actionButton({required Key key, required IconData icon, required String label, void Function(BuildContext from)? onTap}) {
    return Builder(
      builder: (from) => OutlinedButton.icon(
        key: key,
        onPressed: onTap == null ? null : () => onTap(from),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.textHi,
          side: BorderSide(color: AppColors.border),
          minimumSize: const Size.fromHeight(42),
          alignment: AlignmentDirectional.centerStart,
          padding: const EdgeInsets.symmetric(horizontal: Sp.md),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
        ),
        icon: Icon(icon, size: 16, color: onTap == null ? AppColors.textLow : AppColors.brand),
        label: Text(label, style: AppType.bodyBold(color: onTap == null ? AppColors.textLow : AppColors.textHi)),
      ),
    );
  }

  Widget _exportCard() {
    final subs = _subs;
    final debtors = _debtors.length;
    return RpCard(
      key: const ValueKey('dimp-export'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RpTitle(icon: LucideIcons.download300, title: tl('تصدير'), tone: RpTone.brand),
          const SizedBox(height: Sp.md),
          if (_loadingSubs)
            const Padding(padding: EdgeInsets.symmetric(vertical: Sp.md), child: Center(child: CircularProgressIndicator()))
          else if (subs == null)
            Text(_subsError ?? tl('تعذّر جلب قائمة المشتركين'), style: AppType.micro(color: AppColors.error))
          else ...[
            _actionButton(
              key: const ValueKey('dimp-export-debtors'),
              icon: LucideIcons.download300,
              label: tl('المدينون الحاليون ({0})', [formatIQD(debtors)]),
              onTap: debtors == 0 ? null : _exportDebtors,
            ),
            const SizedBox(height: Sp.sm),
            _actionButton(
              key: const ValueKey('dimp-export-all'),
              icon: LucideIcons.users300,
              label: tl('كلّ المشتركين ({0})', [formatIQD(subs.length)]),
              onTap: subs.isEmpty ? null : _exportAll,
            ),
            const SizedBox(height: Sp.sm),
            _actionButton(
              key: const ValueKey('dimp-export-template'),
              icon: LucideIcons.fileSpreadsheet300,
              label: tl('قالب فارغ'),
              onTap: _exportTemplate,
            ),
          ],
          const SizedBox(height: Sp.sm),
          Text(
            tl('ملفّ التصدير والقالب بالشكل نفسه (Excel)، فيُرفع ملفّ التصدير كما هو. الأعمدة المطلوبة: username (أو رقم الهاتف) وamount.'),
            style: AppType.micro(color: AppColors.textMid),
          ),
        ],
      ),
    );
  }

  Widget _modeCard(String mode, String title, String sub) {
    final on = _mode == mode;
    return Expanded(
      child: Material(
        color: on ? AppColors.brandSoftBg : AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        child: InkWell(
          key: ValueKey('dimp-mode-$mode'),
          onTap: _busy ? null : () => setState(() => _mode = mode),
          borderRadius: BorderRadius.circular(R.md),
          child: Container(
            padding: const EdgeInsets.all(Sp.sm + 2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: on ? AppColors.brand.withValues(alpha: 0.5) : AppColors.border, width: on ? 1.5 : 1),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppType.bodyBold(color: on ? AppColors.brand : AppColors.textHi)),
                const SizedBox(height: 2),
                Text(sub, style: AppType.micro(color: AppColors.textMid)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _importCard() {
    final c = _counts;
    final missing = _missing;
    return RpCard(
      key: const ValueKey('dimp-import'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RpTitle(icon: LucideIcons.upload300, title: tl('استيراد'), tone: RpTone.brand),
          const SizedBox(height: Sp.md),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _modeCard('set', tl('استبدال (=) — الافتراضي'), tl('يمسح الدين القديم ويضع القيمة الجديدة')),
                const SizedBox(width: Sp.sm),
                _modeCard('add', tl('إضافة (+)'), tl('المبلغ يُضاف لدين المشترك الحالي')),
              ],
            ),
          ),
          const SizedBox(height: Sp.sm),
          _mode == 'set'
              ? _note(
                  LucideIcons.triangleAlert300,
                  tl('وضع الاستبدال: الدين الحالي لكلّ مشتركٍ في الملفّ سيُمسح ويُستبدَل بالقيمة الجديدة. المشتركون غير الموجودين في الملفّ لن يتأثّروا.'),
                  AppTone.danger)
              : _note(LucideIcons.info300, tl('وضع الإضافة: المبلغ في الملفّ سيُضاف فوق الدين الموجود حالياً (تراكم).'), AppTone.brand),
          const SizedBox(height: Sp.md),
          FilledButton.icon(
            key: const ValueKey('dimp-pick'),
            onPressed: _busy || _reading || _loadingSubs ? null : _pick,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.brand,
              foregroundColor: AppColors.onBrand,
              minimumSize: const Size.fromHeight(44),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
            ),
            icon: _reading
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(LucideIcons.upload300, size: 16),
            label: Text(
              _reading
                  ? tl('جارٍ قراءة الملفّ…')
                  : _fileName.isEmpty
                      ? tl('اختر ملف Excel أو CSV أو PDF')
                      : tl('الملفّ: {0}', [iso(_fileName)]),
              // سطران بأضيق شاشة بخطٍّ عريض بدل «…» — بالعرض المعتاد سطرٌ واحد كما كان
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: AppType.bodyBold(color: AppColors.onBrand),
            ),
          ),
          // قارئ الـPDF (١×١) في الشجرة أثناء القراءة وحدها
          if (_pdf.active) Align(alignment: AlignmentDirectional.centerStart, child: _pdf.view()),
          const SizedBox(height: Sp.sm),
          Text(
            tl('Excel (xlsx) أو CSV أو تقرير PDF (يُقرأ بأعمدته على جهازك) — صفٌّ بلا اسم مستخدم يُطابَق برقم الهاتف (رقمٌ لمشتركٍ واحد فقط، وما لا يُحسم لا يُطبَّق). راجع المعاينة قبل التطبيق.'),
            style: AppType.micro(color: AppColors.textMid),
          ),
          if (_rows.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            Wrap(
              key: const ValueKey('dimp-stats'),
              spacing: Sp.x6,
              runSpacing: Sp.x6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ToneChip(
                  label: tl('مطابق {0}'
                      '{1}', [c[DebtMatchKind.username]! + c[DebtMatchKind.phone]!, c[DebtMatchKind.phone]! > 0 ? tl(' (بالهاتف {0})', [c[DebtMatchKind.phone]]) : '']),
                  icon: LucideIcons.circleCheck300,
                  tone: AppTone.success,
                  dense: true,
                ),
                if (c[DebtMatchKind.review]! + c[DebtMatchKind.ambiguous]! > 0)
                  ToneChip(
                    label: tl('للمراجعة {0}', [c[DebtMatchKind.review]! + c[DebtMatchKind.ambiguous]!]),
                    icon: LucideIcons.triangleAlert300,
                    tone: AppTone.warning,
                    dense: true,
                  ),
                ToneChip(label: tl('غير موجود {0}', [c[DebtMatchKind.notFound]]), icon: LucideIcons.userX300, tone: AppTone.warning, dense: true),
                ToneChip(label: tl('غير صالح {0}', [c[DebtMatchKind.invalid]]), icon: LucideIcons.circleX300, tone: AppTone.danger, dense: true),
                InkWell(
                  key: const ValueKey('dimp-clear'),
                  onTap: _busy
                      ? null
                      : () => setState(() {
                            _rows = const [];
                            _fileName = '';
                            _result = null;
                            _deletedResult = null;
                          }),
                  borderRadius: BorderRadius.circular(R.sm),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Sp.xs, vertical: 2),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(LucideIcons.trash2300, size: 13, color: AppColors.textMid),
                      const SizedBox(width: 3),
                      Text(tl('مسح'), style: AppType.micro(color: AppColors.textMid)),
                    ]),
                  ),
                ),
              ],
            ),
          ],
          // «غير موجود» ⇒ «ديون المشتركين المحذوفين» (حين تُفتح للحساب) — كالموقع DeletedDebtsOffer
          if (_deletedEnabled && (missing.isNotEmpty || _deletedResult != null)) ...[
            const SizedBox(height: Sp.md),
            _deletedOffer(missing),
          ],
          if (c[DebtMatchKind.review]! > 0) ...[
            const SizedBox(height: Sp.md),
            Container(
              padding: const EdgeInsets.fromLTRB(Sp.md, Sp.sm, Sp.sm, Sp.sm),
              decoration: BoxDecoration(
                color: AppColors.warningSoftBg,
                borderRadius: BorderRadius.circular(R.md),
                border: Border.all(color: AppTone.warning.fill.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tl('تطبيق «الاسم مختلف» أيضاً ({0})', [c[DebtMatchKind.review]]),
                            style: AppType.bodyBold(color: AppTone.warning.onSoft)),
                        Text(
                          tl('الرقم لمشتركٍ واحد لكنّ اسمه لا يشبه اسم الملف (رقمٌ انتقل لشخصٍ آخر؟) — راجعها في المعاينة؛ لا تُطبَّق إلّا بتفعيل هذا.'),
                          style: AppType.micro(color: AppColors.textMid),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    key: const ValueKey('dimp-review'),
                    value: _applyReview,
                    activeThumbColor: AppColors.brand,
                    onChanged: _busy ? null : (v) => setState(() => _applyReview = v),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _deletedOffer(List<_Parsed> missing) {
    final total = missing.fold<double>(0, (a, r) => a + r.row.amount);
    final res = _deletedResult;
    return Container(
      key: const ValueKey('dimp-deleted'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.dangerSoftBg,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tl('{0} غير موجود بالساس — بمجموع {1}', [formatIQD(missing.length), rpMoney(total)]),
                        style: AppType.bodyBold(color: AppColors.error)),
                    Text(
                      tl('مشتركون حذفتهم الشركة؟ أضفهم لـ«ديون المشتركين المحذوفين» بالاسم والهاتف والمبلغ — تبقى ديونهم لك وتسدّدها من هناك.'),
                      style: AppType.micro(color: AppColors.textMid),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Sp.sm),
              OutlinedButton(
                key: const ValueKey('dimp-deleted-add'),
                onPressed: missing.isEmpty || _deletedBusy || _busy ? null : () => _addDeleted(),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.error,
                  side: BorderSide(color: AppColors.error.withValues(alpha: 0.5)),
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: Sp.sm + 2),
                ),
                child: _deletedBusy
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(tl('أضفها ({0})', [formatIQD(missing.length)]), style: AppType.labelBold(color: AppColors.error)),
              ),
            ],
          ),
          if (res != null) ...[
            const SizedBox(height: Sp.sm),
            Text(
              [
                tl('أُضيف {0}', [formatIQD(res.added)]),
                if (res.exists > 0) tl('موجودون بالساس (لم يُضافوا) {0}', [res.exists]),
                if (res.repeatRows.isNotEmpty) tl('أُضيفوا قبل أقلّ من ٣٠ دقيقة {0}', [res.repeatRows.length]),
                if (res.duplicate > 0) tl('مكرّر بالملفّ {0}', [res.duplicate]),
                if (res.invalid > 0) tl('غير صالح {0}', [res.invalid]),
                if (res.failed > 0) tl('لم يُطبَّق {0}', [res.failed]),
              ].join(' · '),
              style: AppType.micro(color: AppColors.textMid),
            ),
            if (res.repeatRows.isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const ValueKey('dimp-deleted-again'),
                  onPressed: _deletedBusy
                      ? null
                      : () {
                          // «أضف المكرّرة» يعيد صفوفها وحدها (رقم الصفّ من ردّ الخادم)، لا الملفّ كلّه
                          final again = [
                            for (final n in res.repeatRows)
                              if (n >= 1 && n <= _deletedSent.length) _deletedSent[n - 1],
                          ];
                          if (again.isNotEmpty) _addDeleted(again: again);
                        },
                  child: Text(tl('أضف المكرّرة أيضاً'), style: AppType.labelBold(color: AppColors.error)),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _progressCard(_Progress p) {
    final pct = p.total == 0 ? 0.0 : p.done / p.total;
    return RpCard(
      key: const ValueKey('dimp-progress'),
      tint: AppColors.brand,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: Sp.sm),
              Expanded(child: Text(tl('جارٍ تطبيق الديون…'), maxLines: 2, style: AppType.bodyBold(color: AppColors.textHi))),
              Text('${formatIQD(p.done)} / ${formatIQD(p.total)}', style: AppType.bodyStrong(color: AppColors.brand)),
            ],
          ),
          const SizedBox(height: Sp.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(R.pill),
            child: LinearProgressIndicator(value: pct, minHeight: 8, backgroundColor: AppColors.surfaceSunken, color: AppColors.brand),
          ),
          if (p.current.isNotEmpty) ...[
            const SizedBox(height: Sp.sm),
            Text(tl('قيد المعالجة الآن ({0}): {1}', [p.current.length, p.current.map(iso).join(tl('، '))]),
                maxLines: 3, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.brand)),
          ],
          if (p.lastApplied.isNotEmpty)
            Text(tl('آخر من طُبِّق: {0}', [p.lastApplied.map(iso).join(tl('، '))]),
                maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.success)),
          if (p.pending > 0) Text(tl('في الانتظار: {0} صفّ', [formatIQD(p.pending)]), style: AppType.micro(color: AppColors.textMid)),
        ],
      ),
    );
  }

  Widget _previewCard() {
    final rows = _rows;
    final shown = rows.take(_shown).toList();
    final n = _applyCount;
    return RpCard(
      key: const ValueKey('dimp-preview'),
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.lg, Sp.lg, Sp.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RpTitle(
            icon: LucideIcons.listOrdered300,
            title: tl('معاينة الصفوف'),
            tone: RpTone.neutral,
            trailing: Text(tl('{0} صفّ', [formatIQD(rows.length)]), style: AppType.pillBold(color: AppColors.textMid)),
          ),
          const SizedBox(height: Sp.md),
          FilledButton.icon(
            key: const ValueKey('dimp-apply'),
            onPressed: n == 0 || _busy ? null : _apply,
            style: FilledButton.styleFrom(
              backgroundColor: _mode == 'set' ? AppColors.errorFill : AppColors.brand,
              foregroundColor: AppColors.onBrand,
              minimumSize: const Size.fromHeight(44),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
            ),
            icon: const Icon(LucideIcons.wallet300, size: 16),
            label: Text(tl('تطبيق ({0}) — {1}', [formatIQD(n), _mode == 'set' ? tl('استبدال') : tl('إضافة')]),
                style: AppType.bodyBold(color: AppColors.onBrand)),
          ),
          const SizedBox(height: Sp.x6),
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: AppColors.divider),
            _previewRow(shown[i], i),
          ],
          if (rows.length > shown.length)
            Center(
              child: TextButton(
                key: const ValueKey('dimp-more'),
                onPressed: () => setState(() => _shown += 100),
                child: Text(tl('عرض المزيد ({0})', [formatIQD(rows.length - shown.length)]), style: AppType.bodyBold(color: AppColors.brand)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _previewRow(_Parsed r, int i) {
    final sub = r.sub;
    final applied = _willApply(r);
    final byPhone = r.kind == DebtMatchKind.phone || r.kind == DebtMatchKind.review;
    final current = sub?.debt ?? 0;
    final next = applied ? (_mode == 'add' ? current + r.row.amount : r.row.amount) : null;
    final user = r.kind == DebtMatchKind.username ? r.row.username : (sub?.username ?? r.row.username);
    final (icon, tone) = applied
        ? (LucideIcons.circleCheck300, RpTone.money)
        : r.kind == DebtMatchKind.invalid
            ? (LucideIcons.circleX300, RpTone.loss)
            : (LucideIcons.triangleAlert300, RpTone.debt);
    final name = sub?.fullName ?? '';
    final amountOk = r.row.amount.isFinite && r.row.amount > 0;
    return Padding(
      key: ValueKey('dimp-row-$i'),
      padding: const EdgeInsets.symmetric(vertical: Sp.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RpIconBox(icon: icon, tone: tone, size: 32),
          const SizedBox(width: Sp.sm + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: Sp.x6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(user.isEmpty ? '—' : user, textDirection: TextDirection.ltr, style: AppType.bodyBold(color: AppColors.textHi)),
                    if (byPhone && sub != null) ToneChip(label: tl('بالهاتف'), tone: AppTone.brand, dense: true),
                  ],
                ),
                if (name.isNotEmpty || r.kind == DebtMatchKind.notFound)
                  Text(name.isNotEmpty ? name : tl('غير موجود'), style: AppType.micro(color: AppColors.textMid)),
                if (r.row.name.isNotEmpty && r.kind != DebtMatchKind.username)
                  Text(tl('في الملف: {0}', [r.row.name]), style: AppType.micro(color: AppColors.textLow)),
                if (r.m.note != null)
                  Text(r.m.note!, style: AppType.micro(color: r.kind == DebtMatchKind.invalid ? AppColors.error : AppColors.warning)),
              ],
            ),
          ),
          const SizedBox(width: Sp.sm),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(amountOk ? formatIQD(r.row.amount) : '—',
                  textDirection: TextDirection.ltr, style: AppType.bodyStrong(color: AppColors.textHi)),
              if (sub != null) Text(tl('الحالي {0}', [formatIQD(current)]), style: AppType.micro(color: AppColors.textLow)),
              if (next != null) Text(tl('بعده {0}', [formatIQD(next)]), style: AppType.microBold(color: AppColors.error)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _resultCard(DebtImportResult r) {
    Widget stat(String label, int v, Color color, String id) => Expanded(
          child: Container(
            key: ValueKey('dimp-res-$id'),
            padding: const EdgeInsets.all(Sp.sm),
            decoration: BoxDecoration(
              color: AppColors.surfaceSunken,
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AppType.micro(color: AppColors.textMid)),
                RpFitText(formatIQD(v), style: AppType.statValue(color: color)),
              ],
            ),
          ),
        );
    return RpCard(
      key: const ValueKey('dimp-result'),
      tint: r.stopped != null ? AppColors.error : AppColors.brand,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RpTitle(icon: LucideIcons.info300, title: tl('نتيجة الاستيراد'), tone: RpTone.brand),
          const SizedBox(height: Sp.md),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              stat(tl('الإجمالي'), r.total, AppColors.textHi, 'total'),
              const SizedBox(width: Sp.x6),
              stat(tl('مُطبَّق'), r.applied, AppColors.success, 'applied'),
            ]),
          ),
          const SizedBox(height: Sp.x6),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              stat(tl('غير موجود'), r.notFound.length, AppColors.warning, 'notfound'),
              const SizedBox(width: Sp.x6),
              stat(tl('لم يُطبَّق'), r.failed.length, AppColors.error, 'failed'),
            ]),
          ),
          if (r.failed.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            // السبب ظاهرٌ هنا لا مطويٌّ وحده تحت (٣٠ نوفمبر: «تم تطبيق 0 دين» والسبب مطويّ ⇒ وكيلٌ أعاد الملفّ مرّاتٍ و«إضافة»)
            KeyedSubtree(
              key: const ValueKey('dimp-res-reasons'),
              child: _note(LucideIcons.circleAlert300, debtImportReasonsText(r), r.applied == 0 ? AppTone.danger : AppTone.warning),
            ),
          ],
          if (r.stopped != null) ...[
            const SizedBox(height: Sp.md),
            _note(LucideIcons.octagonAlert300, tl('توقّف: {0}', [r.stopped]), AppTone.danger),
          ],
          if (r.unknown.isNotEmpty) ...[
            const SizedBox(height: Sp.sm),
            _note(
              LucideIcons.circleHelp300,
              tl('غير مؤكَّد ({0}): {1} — قد يكون بعضها طُبِّق. راجع ديونهم قبل أن تعيد رفعها '
              '(ما طُبِّق خلال ٣٠ دقيقة لا يُطبَّق ثانيةً).', [formatIQD(r.unknown.length), r.unknown.map(iso).join(tl('، '))]),
              AppTone.warning,
            ),
          ],
          if (_notSent > 0) ...[
            const SizedBox(height: Sp.sm),
            Text(tl('لم يُرسل {0} صفّاً بعد التوقّف — أعد رفع الملفّ لها.', [formatIQD(_notSent)]), style: AppType.micro(color: AppColors.error)),
          ],
          if (r.notFound.isNotEmpty)
            _expand(tl('مشتركون غير موجودين ({0})', [formatIQD(r.notFound.length)]),
                [Text(r.notFound.map(iso).join(tl('، ')), style: AppType.micro(color: AppColors.textMid))]),
          if (r.failed.isNotEmpty)
            _expand(tl('صفوفٌ لم تُطبَّق ({0})', [formatIQD(r.failed.length)]), [
              for (final f in r.failed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text('${iso(f.username)} — ${f.error}', style: AppType.micro(color: AppColors.textMid)),
                ),
            ]),
        ],
      ),
    );
  }

  Widget _expand(String title, List<Widget> children) => Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        // طبقة Material خاصّة: داخل بطاقةٍ ملوّنة يختفي حبر اللمس (وتنبيه Flutter عن ListTile)
        child: Material(
          type: MaterialType.transparency,
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: Sp.sm),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            title: Text(title, style: AppType.bodyBold(color: AppColors.textHi)),
            children: children,
          ),
        ),
      );
}

/// سببٌ يوقف قراءة الملفّ برسالته (صيغةٌ قديمة، ملفٌّ فارغ).
class _ReadStop implements Exception {
  const _ReadStop(this.message);
  final String message;
}
