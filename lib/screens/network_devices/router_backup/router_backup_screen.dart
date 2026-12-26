import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/device_caps.dart';
import '../../../api/device_changes_api.dart';
import '../../../api/mikrotik_backup.dart';
import '../../../api/network_devices_api.dart';
import '../../../core/i18n/tl.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/bytes_format.dart';
import '../../../core/util/error_text.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/fit_line.dart';
import '../../../models/network_device.dart';
import '../../../models/radio_edit.dart' show RadioEditException;
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../radio_edit/device_changes_screen.dart';
import '../spectrum/spectrum_widgets.dart';

/// «نسخة احتياطيّة على الراوتر» (٢٦ ديسمبر — السطر ٨ من جدول تعديل الأجهزة؛ المالك: «لا كلها ب ٢٢٢»): الوكيل ينشئ نسخةً من إعداد
/// راوتره تُحفظ **على الراوتر نفسه** (لا تخرج منه — فيها أسراره) قبل أن يعدّل شيئاً، ويحذف نسخ التطبيق القديمة. الاسترجاع ليس هنا:
/// يعيد تشغيل الراوتر ويستبدل إعداده كلّه — من WinBox.
///
/// كلّ إنشاءٍ وحذف يفتح سطراً في سجلّ التعديلات **قبل** لمس الجهاز ([DeviceChangesApi.startOp])؛ رفض الخادم (صلاحيّة «تعديل
/// الأجهزة»، أو القدرة لم تُفتح للحساب) يوقف العمليّة. القدرة [cap] مغلقةٌ بالخادم حتى تنجح تجربتها على جهازٍ حقيقيّ — وبدونها لا
/// يظهر مدخل هذه الشاشة أصلاً.
class RouterBackupScreen extends StatefulWidget {
  const RouterBackupScreen({super.key, required this.device});

  final NetworkDevice device;

  static const permission = 'devices.configure';
  static const cap = DeviceCaps.backupRouterOs;
  static const engine = 'routeros';

  /// ميكروتك ببيانات دخولٍ وطريق كتابة (الـAPI أو SSH).
  static bool supports(NetworkDevice d) =>
      d.brand.toLowerCase() == 'mikrotik' && d.hasCredentials && d.protocol != 'snmp' && d.protocol != 'telnet';

  /// هل يُعرض مدخلها لهذا الجهاز؟ جهازٌ يُدعم **و**قدرةٌ فتحها الخادم لهذا الحساب.
  static bool available(NetworkDevice d) => supports(d) && DeviceCaps.has(cap);

  @visibleForTesting
  static Future<RouterBackupSession> Function(NetworkDevice d) opener = _open;

  @visibleForTesting
  static void resetForTest() => opener = _open;

  static Future<RouterBackupSession> _open(NetworkDevice d) async {
    final creds = await NetworkDevicesApi.getCredentials(d.id);
    return MikrotikBackup.open(ip: d.ip, protocol: d.protocol, apiPort: d.apiPort, creds: creds);
  }

  @override
  State<RouterBackupScreen> createState() => _RouterBackupScreenState();
}

class _RouterBackupScreenState extends State<RouterBackupScreen> {
  RouterBackupSession? _session;
  RosBackupState? _state;
  String? _loadError;
  String? _error;
  String? _done;
  bool _loading = true;

  /// 'create' أو اسم الملفّ الجاري حذفه.
  String? _busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    final s = _session;
    if (s != null) unawaited(s.close());
    super.dispose();
  }

  static String _text(Object e, String fallback) => e is RadioEditException
      ? e.message
      : e is DeviceChangeRefused
          ? e.message
          : humanError(e, fallback: fallback);

  /// يقرأ الحال — ويفتح الطريق إن لم يكن مفتوحاً (أو انكسر).
  Future<void> _load({bool reopen = false}) async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      if (reopen && _session != null) {
        await _session!.close();
        _session = null;
      }
      final s = _session ??= await RouterBackupScreen.opener(widget.device);
      final st = await s.read();
      if (!mounted) return;
      setState(() {
        _state = st;
        _loading = false;
      });
    } catch (e) {
      // طريقٌ انكسر لا يُعاد استعماله
      final s = _session;
      _session = null;
      if (s != null) unawaited(s.close());
      if (!mounted) return;
      setState(() {
        _loadError = _text(e, tl('تعذّرت قراءة الراوتر'));
        _loading = false;
      });
    }
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));

  bool _allowed() {
    if (Perms.has(RouterBackupScreen.permission)) return true;
    _snack(tl('تعديل إعدادات الأجهزة يحتاج صلاحيّة «تعديل الأجهزة»'));
    return false;
  }

  /// عمليّةٌ واحدة بسجلّها: السطر قبل الجهاز، ومآله بعده. [note] حين انقطع الاتّصال = مآلٌ مجهول لا فشل.
  Future<void> _run({
    required String busy,
    required ({String what, String from, String to}) Function() line,
    required Future<void> Function(RouterBackupSession s) act,
    required String doneText,
  }) async {
    final s = _session;
    if (s == null || _busy != null) return;
    setState(() {
      _busy = busy;
      _error = null;
      _done = null;
    });
    int? journal;
    var reopen = false;
    try {
      journal = await DeviceChangesApi.startOp(widget.device.id, kind: 'backup', engine: RouterBackupScreen.engine, lines: [line()]);
      await act(s);
      unawaited(DeviceChangesApi.finish(journal, DeviceChangesApi.done));
      if (mounted) setState(() => _done = doneText);
    } catch (e) {
      final lost = e is RadioEditException && e.code == 'net';
      reopen = lost;
      if (journal != null) {
        unawaited(DeviceChangesApi.finish(journal, lost ? DeviceChangesApi.lost : DeviceChangesApi.failed, note: _text(e, '$e')));
      }
      if (mounted) setState(() => _error = _text(e, tl('تعذّرت العمليّة')));
    }
    if (!mounted) return;
    setState(() => _busy = null);
    await _load(reopen: reopen);
  }

  Future<void> _create() async {
    final s = _session;
    if (s == null || _busy != null || !_allowed()) return;
    // الاسم يُقرأ من الجهاز (ما يمنع التكرار ويفحص المساحة) قبل فتح السطر — قراءةٌ وحدها
    final String name;
    setState(() {
      _error = null;
      _done = null;
    });
    try {
      name = await s.nextName();
    } catch (e) {
      if (mounted) setState(() => _error = _text(e, tl('تعذّرت قراءة الراوتر')));
      return;
    }
    if (!mounted) return;
    await _run(
      busy: 'create',
      line: () => (what: 'backup', from: '', to: name),
      act: (s) async => s.create(name),
      doneText: tl('أُنشئت النسخة {0} على الراوتر.', [iso(name)]),
    );
  }

  Future<void> _remove(RosBackupFile f) async {
    if (_busy != null || !_allowed()) return;
    final ok = await showConfirmSheet(
      context,
      title: tl('حذف النسخة'),
      subtitle: widget.device.name,
      message: tl('تُحذف النسخة {0} من الراوتر نهائيّاً.', [iso(f.name)]),
      confirmLabel: tl('احذف'),
      icon: LucideIcons.trash2300,
      tone: AppTone.danger,
    );
    if (ok != true || !mounted) return;
    await _run(
      busy: f.name,
      line: () => (what: 'backup_delete', from: f.name, to: ''),
      act: (s) => s.remove(f),
      doneText: tl('حُذفت النسخة {0}.', [iso(f.name)]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: FitTitle(tl('نسخة احتياطيّة على الراوتر')),
        backgroundColor: AppColors.appBar,
        foregroundColor: AppColors.textHi,
        actions: [
          IconButton(
            key: const ValueKey('backup-history'),
            tooltip: tl('سجلّ التعديلات'),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DeviceChangesScreen(device: widget.device))),
            icon: const Icon(LucideIcons.history300, size: 20),
          ),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    final st = _state;
    if (_loadError != null && st == null) {
      return SpectrumEmpty(
        icon: LucideIcons.hardDriveDownload300,
        title: widget.device.name,
        detail: _loadError!,
        action: OutlinedButton.icon(
          key: const ValueKey('backup-retry'),
          onPressed: () => _load(reopen: true),
          icon: const Icon(LucideIcons.refreshCw300, size: 18),
          label: Text(tl('أعد المحاولة')),
        ),
      );
    }
    if (st == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.brand)),
          const SizedBox(height: Sp.md),
          Text(tl('يقرأ ملفّات الراوتر…'), key: const ValueKey('backup-loading'), style: AppType.body(color: AppColors.textMid)),
        ]),
      );
    }
    return LayoutBuilder(builder: (context, box) {
      final side = math.max(Sp.md, (box.maxWidth - kSpectrumMaxWidth) / 2);
      return ListView(
        padding: EdgeInsets.fromLTRB(side, Sp.md, side, Inset.route(context)),
        children: [
          _createCard(st),
          const SizedBox(height: Sp.md),
          _filesCard(st),
        ],
      );
    });
  }

  Widget _note(String text, AppTone tone, {Key? key}) => Container(
        key: key,
        width: double.infinity,
        padding: const EdgeInsets.all(Sp.sm),
        decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.sm), border: Border.all(color: tone.softBorder)),
        child: Text(text, style: AppType.body(color: tone.onSoft)),
      );

  Widget _createCard(RosBackupState st) {
    final can = Perms.has(RouterBackupScreen.permission);
    final free = st.freeBytes;
    return SpectrumCard(
      key: const ValueKey('backup-create-card'),
      title: tl('نسخةٌ جديدة'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(
          tl('تُحفظ النسخة على الراوتر نفسه ولا تخرج منه — نقطة رجوعٍ قبل أيّ تعديل. الاسترجاع من WinBox: Files ثمّ Restore.'),
          style: AppType.body(color: AppColors.textMid),
        ),
        if (free != null) ...[
          const SizedBox(height: Sp.x6),
          Text(tl('المساحة الحرّة على الراوتر: {0}', [iso(formatBytes(free))]), key: const ValueKey('backup-free'), style: AppType.micro(color: AppColors.textLow)),
        ],
        if (_error != null) ...[const SizedBox(height: Sp.sm), _note(_error!, AppTone.danger, key: const ValueKey('backup-error'))],
        if (_done != null) ...[const SizedBox(height: Sp.sm), _note(_done!, AppTone.success, key: const ValueKey('backup-done'))],
        const SizedBox(height: Sp.md),
        FilledButton.icon(
          key: const ValueKey('backup-create'),
          onPressed: _busy != null || _loading ? null : _create,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: _busy == 'create'
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.onBrand))
              : Icon(can ? LucideIcons.hardDriveDownload300 : LucideIcons.lock300, size: 18),
          label: Text(_busy == 'create' ? tl('يُنشئ النسخة…') : tl('أنشئ نسخةً الآن')),
        ),
      ]),
    );
  }

  Widget _filesCard(RosBackupState st) {
    final ours = st.files.where((f) => f.ours).length;
    return SpectrumCard(
      key: const ValueKey('backup-files-card'),
      title: tl('النسخ على الراوتر'),
      trailing: IconButton(
        key: const ValueKey('backup-refresh'),
        tooltip: tl('تحديث'),
        visualDensity: VisualDensity.compact,
        onPressed: _loading || _busy != null ? null : _load,
        icon: const Icon(LucideIcons.refreshCw300, size: 18),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (st.files.isEmpty)
          Text(tl('لا نسخ احتياطيّة على الراوتر بعد.'), key: const ValueKey('backup-empty'), style: AppType.body(color: AppColors.textMid))
        else
          for (final f in st.files) _fileRow(f),
        if (ours > MikrotikBackup.keepHint) ...[
          const SizedBox(height: Sp.sm),
          Text(
            // لكلّ صيغة عددٍ جملتها: المفتاح المطبَّع (بلا تشكيل) لا يفرّق «نسخ» الجمع عن «نسخ» الفعل — وهذا السطر لأربعٍ فأكثر
            ours % 100 >= 3 && ours % 100 <= 10
                ? tl('على الراوتر {0} نسخ من التطبيق — احذف القديم منها لتبقى مساحته.', ['$ours'])
                : tl('على الراوتر {0} نسخة من التطبيق — احذف القديم منها لتبقى مساحته.', ['$ours']),
            key: const ValueKey('backup-keep-hint'),
            style: AppType.micro(color: AppColors.textMid),
          ),
        ],
      ]),
    );
  }

  Widget _fileRow(RosBackupFile f) {
    // كلّ قطعةٍ نصٌّ لا ينكسر: إن ضاق السطر نزلت القطعة كاملةً (الحجم · التاريخ بوقته) لا «dec/» في سطرٍ وبقيّته في آخر
    // نسخة التطبيق تُؤرَّخ من اسمها (ساعة الهاتف) لا من ساعة الراوتر — قد تكون خاطئةً بسنوات؛ وغيرها بما سجّله الراوتر
    String two(int n) => n.toString().padLeft(2, '0');
    final at = f.takenAt;
    final meta = [
      if (f.sizeBytes != null) iso(formatBytes(f.sizeBytes!)),
      if (at != null) iso('${at.year}-${two(at.month)}-${two(at.day)} ${two(at.hour)}:${two(at.minute)}') else if (f.created.isNotEmpty) iso(f.created),
      if (!f.ours) tl('ليست من التطبيق'),
    ];
    return Padding(
      key: ValueKey('backup-file-${f.name}'),
      padding: const EdgeInsets.only(bottom: Sp.sm),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Icon(LucideIcons.fileArchive300, size: 18, color: f.ours ? AppColors.brand : AppColors.textLow),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            // اسم الملفّ لاتينيّ: يصغر ليبقى كاملاً في سطره ولا يُقصّ
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(f.name, textDirection: TextDirection.ltr, maxLines: 1, style: AppType.bodyBold()),
            ),
            if (meta.isNotEmpty)
              Wrap(spacing: Sp.sm, runSpacing: 2, children: [
                for (final m in meta) Text(m, maxLines: 1, softWrap: false, style: AppType.micro(color: AppColors.textMid)),
              ]),
          ]),
        ),
        if (f.ours)
          _busy == f.name
              ? Padding(
                  padding: const EdgeInsets.all(Sp.sm),
                  child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.brand)),
                )
              : IconButton(
                  key: ValueKey('backup-del-${f.name}'),
                  tooltip: tl('احذف'),
                  onPressed: _busy != null || _loading ? null : () => _remove(f),
                  icon: Icon(LucideIcons.trash2300, size: 18, color: AppColors.textLow),
                ),
      ]),
    );
  }
}
