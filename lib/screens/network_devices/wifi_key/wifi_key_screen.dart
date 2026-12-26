import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/device_caps.dart';
import '../../../api/device_changes_api.dart';
import '../../../api/mikrotik_wifi_key.dart';
import '../../../api/network_devices_api.dart';
import '../../../core/i18n/tl.dart';
import '../../../core/util/bidi.dart';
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
import '../radio_edit/radio_edit_text.dart' show radioClientsText, radioCountdownText, radioUndoText;
import '../radio_edit/router_link.dart';
import '../spectrum/spectrum_widgets.dart';

/// «كلمة سرّ الشبكة» (٢٦ ديسمبر — من جدول تعديل الأجهزة؛ المالك: «لا كلها ب ٢٢٢»): تغيير كلمة WPA/WPA2 لشبكةٍ **مشفَّرةٍ أصلاً** على
/// ميكروتك. شبكةٌ بلا كلمة سرّ أو بتوثيقٍ آخر تُعرض بحالها ولا تُغيَّر من هنا (تفعيل التشفير قرارٌ يلزمه إعداد كلّ جهازٍ متّصل).
///
/// التغيير تجربة: يُسلَّح رجوع الكلمة السابقة على الجهاز نفسه ثمّ تُكتب الجديدة، والشاشة تعدّ ما بقي وتعرض مَن عاد من المتّصلين حتى
/// يختار الوكيل «ثبّت الكلمة» أو «أرجِع السابقة الآن» — أُغلقت الشاشة أو انقطع الاتّصال (كنّا نصله عبر شبكته) ⇒ تعود السابقة وحدها.
///
/// ⛔ الكلمة (الجديدة والسابقة) لا تُعرض بعد كتابتها ولا تُسجَّل: سطر السجلّ «غُيّرت كلمة السرّ» بلا قيمتيها ([DeviceChangesApi.startOp]
/// والخادم يقنّع مرّةً ثانية). القدرة [cap] مغلقةٌ بالخادم حتى تنجح تجربتها — وما لم تُفتح لا يظهر مدخل الشاشة.
class WifiKeyScreen extends StatefulWidget {
  const WifiKeyScreen({super.key, required this.device});

  final NetworkDevice device;

  static const permission = 'devices.configure';
  static const cap = 'wifi_key:routeros';
  static const engine = 'routeros';

  /// ميكروتك ببيانات دخول — الـAPI يُجرَّب عند الفتح.
  static bool supports(NetworkDevice d) =>
      d.brand.toLowerCase() == 'mikrotik' && d.hasCredentials && d.protocol != 'snmp' && d.protocol != 'telnet';

  /// هل يُعرض مدخلها لهذا الجهاز؟ جهازٌ يُدعم **و**قدرةٌ فتحها الخادم لهذا الحساب.
  static bool available(NetworkDevice d) => supports(d) && DeviceCaps.has(cap);

  @visibleForTesting
  static Future<RouterWifiKeySession> Function(NetworkDevice d) opener = _open;

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// بين نبضةٍ وأخرى أثناء التجربة، وهامشٌ بعد المهلة قبل اعتبار المآل مجهولاً.
  @visibleForTesting
  static Duration pollEvery = const Duration(seconds: 3);
  @visibleForTesting
  static Duration graceAfterDeadline = const Duration(seconds: 60);

  @visibleForTesting
  static void resetForTest() {
    opener = _open;
    clock = DateTime.now;
    pollEvery = const Duration(seconds: 3);
    graceAfterDeadline = const Duration(seconds: 60);
  }

  static Future<RouterWifiKeySession> _open(NetworkDevice d) async {
    final creds = await NetworkDevicesApi.getCredentials(d.id);
    return MikrotikWifiKey.open(ip: d.ip, protocol: d.protocol, apiPort: d.apiPort, creds: creds);
  }

  /// نوع التوثيق كما يُعرض: «WPA2» · «WPA» · «WPA + WPA2».
  static String authLabel(RosSecurityProfile p) {
    final w1 = p.auth.contains('wpa-psk'), w2 = p.auth.contains('wpa2-psk');
    return w1 && w2 ? 'WPA + WPA2' : (w1 ? 'WPA' : 'WPA2');
  }

  @override
  State<WifiKeyScreen> createState() => _WifiKeyScreenState();
}

class _WifiKeyScreenState extends State<WifiKeyScreen> {
  late final _router = RouterLink<RouterWifiKeySession>(open: () => WifiKeyScreen.opener(widget.device), close: (s) => s.close(), alive: () => mounted);
  RosWifiKeyState? _state;
  String? _loadError;
  String? _error;
  ({String text, AppTone tone})? _result;
  bool _loading = true;

  /// الملفّ المفتوح نموذج كلمته، وحقلها.
  String? _editing;
  final _key = TextEditingController();
  bool _show = false;

  /// اسم الملفّ الجاري عليه أمر (أو 'confirm'/'revert').
  String? _busy;

  // التجربة القائمة
  RosWifiKeyPending? _pending;
  int? _journal;
  bool _linkDown = false;
  bool _probing = false;
  bool _confirmTried = false;
  Timer? _tick;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _poll?.cancel();
    // أُغلقت الشاشة والكلمة لم تُحسم: السابقة تعود وحدها — والسجلّ يقول ذلك
    final j = _journal;
    if (j != null && _pending != null) unawaited(DeviceChangesApi.finish(j, DeviceChangesApi.left));
    _router.drop();
    _key.dispose();
    super.dispose();
  }

  static String _text(Object e, String fallback) => e is RadioEditException
      ? e.message
      : e is DeviceChangeRefused
          ? e.message
          : humanError(e, fallback: fallback);

  Future<void> _load({bool reopen = false}) async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      if (reopen) _router.drop();
      final s = await _router.get();
      final st = await s.read();
      if (!mounted) return;
      setState(() {
        _state = st;
        _loading = false;
        _linkDown = false;
      });
      // تغييرٌ معلّق وُجد على الجهاز (من هذه الشاشة قبل أن تُغلق، أو من هاتفٍ آخر): يُعرض ليُحسم
      if (st.pending != null && _pending == null) _enterArmed(st.pending!);
    } catch (e) {
      _router.drop();
      if (!mounted) return;
      setState(() {
        _loadError = _text(e, tl('تعذّرت قراءة الجهاز'));
        _loading = false;
      });
    }
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));

  bool _allowed() {
    if (Perms.has(WifiKeyScreen.permission)) return true;
    _snack(tl('تعديل إعدادات الأجهزة يحتاج صلاحيّة «تعديل الأجهزة»'));
    return false;
  }

  // ─────────────────────────── التجربة ───────────────────────────

  void _enterArmed(RosWifiKeyPending p, {bool linkDown = false}) {
    _confirmTried = false;
    setState(() {
      _pending = p;
      _linkDown = linkDown;
      _editing = null;
    });
    _tick?.cancel();
    _poll?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _pending != null) setState(() {});
    });
    _poll = Timer.periodic(WifiKeyScreen.pollEvery, (_) => _probe());
  }

  void _finish(String outcome, ({String text, AppTone tone}) result, {String? note}) {
    _tick?.cancel();
    _poll?.cancel();
    final j = _journal;
    _journal = null;
    _confirmTried = false;
    if (j != null) unawaited(DeviceChangesApi.finish(j, outcome, note: note));
    if (!mounted) return;
    setState(() {
      _pending = null;
      _linkDown = false;
      _busy = null;
      _result = result;
    });
  }

  /// نبضة المتابعة: هل ما زال الرجوع مسلَّحاً؟ اختفى بلا «ثبّت» منّا ⇒ عادت الكلمة السابقة وحدها.
  Future<void> _probe() async {
    final p = _pending;
    if (_probing || p == null || _busy != null) return;
    _probing = true;
    try {
      final s = await _router.get();
      final st = await s.read();
      if (!mounted || _pending == null) return;
      if (st.pending == null) {
        setState(() => _state = st);
        if (_confirmTried) {
          // «ثبّت» وصل الجهاز وضاع ردّه: المهمّة حُذفت قبل موعدها — هذا ما طُلب
          _finish(DeviceChangesApi.confirmed, (text: tl('ثُبّتت كلمة السرّ الجديدة.'), tone: AppTone.success), note: 'confirm reply lost, read back');
        } else {
          _finish(DeviceChangesApi.autoReverted, (text: tl('انتهت المهلة قبل التثبيت — عادت كلمة السرّ السابقة وحدها.'), tone: AppTone.warning));
        }
        return;
      }
      setState(() {
        _state = st;
        _linkDown = false;
        final theirs = st.pending!.deadline, ours = p.deadline;
        if (theirs != null && (ours == null || theirs.difference(ours).inSeconds.abs() > 3)) {
          _pending = RosWifiKeyPending(token: st.pending!.token, profile: p.profile.isEmpty ? st.pending!.profile : p.profile, deadline: theirs, undo: p.undo.isEmpty ? st.pending!.undo : p.undo, newKey: p.newKey);
        }
      });
    } catch (_) {
      _router.drop();
      if (!mounted || _pending == null) return;
      final d = _pending!.deadline;
      if (d != null && WifiKeyScreen.clock().isAfter(d.add(WifiKeyScreen.graceAfterDeadline))) {
        _finish(DeviceChangesApi.lost, (text: tl('لم يعد الاتّصال بالجهاز بعد انتهاء المهلة — لم يُعرف هل عادت كلمة السرّ السابقة.'), tone: AppTone.danger), note: 'unreachable after the deadline');
      } else {
        setState(() => _linkDown = true);
      }
    } finally {
      _probing = false;
    }
  }

  Future<void> _change(RosSecurityProfile p) async {
    if (_busy != null || _pending != null || !_allowed()) return;
    final key = _key.text;
    final bad = MikrotikWifiKey.keyError(key);
    if (bad != null) {
      setState(() => _error = bad);
      return;
    }
    final n = p.clients;
    final ok = await showConfirmSheet(
      context,
      title: tl('تغيير كلمة سرّ الشبكة'),
      subtitle: widget.device.name,
      message: [
        tl('تُكتب الكلمة الجديدة لشبكة {0} تجربةً: إن لم تثبّتها خلال {1} تعود السابقة وحدها.', [iso(p.ifaces.join(' · ')), radioUndoText(MikrotikWifiKey.undoAfter)]),
        '',
        if (n == null || n > 0) tl('كلّ جهازٍ متّصل بهذه الشبكة ينقطع حتى تُكتب فيه الكلمة الجديدة ({0}).', [radioClientsText(n)]) else tl('لا متّصل بهذه الشبكة الآن.'),
        tl('إن كنت تصل الجهاز عبر هذه الشبكة فسينقطع اتّصالك به، ويعود مع عودة الكلمة السابقة عند انتهاء المهلة.'),
      ].join('\n'),
      confirmLabel: tl('غيّر'),
      icon: LucideIcons.keyRound300,
      tone: AppTone.warning,
    );
    if (ok != true || !mounted || _busy != null || _pending != null) return;
    setState(() {
      _busy = p.name;
      _error = null;
      _result = null;
    });
    final RouterWifiKeySession s;
    try {
      s = await _router.get();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = null;
          _error = _text(e, tl('تعذّر الاتّصال بالجهاز — لم يُغيَّر شيء'));
        });
      }
      return;
    }
    final int journal;
    try {
      // ⛔ بلا قيمتَي الكلمة: البند يُسجَّل «غُيّرت» وحده
      journal = await DeviceChangesApi.startOp(
        widget.device.id,
        kind: 'wifi_key',
        engine: WifiKeyScreen.engine,
        iface: p.ifaces.join(','),
        lines: const [(what: 'wifi_key', from: '', to: '')],
        undoSeconds: MikrotikWifiKey.undoAfter.inSeconds,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = null;
          _error = _text(e, tl('تعذّر تسجيل العمليّة — لم يُغيَّر شيء على الجهاز'));
        });
      }
      return;
    }
    _journal = journal;
    try {
      final pending = await s.change(p, key);
      _key.clear();
      if (!mounted) return;
      setState(() => _busy = null);
      _enterArmed(pending);
      unawaited(_probe());
    } on WifiKeyLinkLost catch (e) {
      _key.clear();
      _router.drop();
      if (!mounted) return;
      setState(() => _busy = null);
      _enterArmed(e.pending, linkDown: true);
    } catch (e) {
      unawaited(DeviceChangesApi.finish(journal, DeviceChangesApi.failed, note: e is RadioEditException ? (e.code ?? 'failed') : 'failed'));
      _journal = null;
      if (!mounted) return;
      setState(() {
        _busy = null;
        _error = _text(e, tl('تعذّر تغيير كلمة السرّ'));
      });
    }
  }

  Future<void> _confirm() async {
    final p = _pending;
    if (p == null || _busy != null) return;
    setState(() {
      _busy = 'confirm';
      _error = null;
    });
    var sent = false;
    try {
      final s = await _router.get();
      sent = true;
      await s.confirm(p);
      _finish(DeviceChangesApi.confirmed, (text: tl('ثُبّتت كلمة السرّ الجديدة.'), tone: AppTone.success));
      unawaited(_load());
    } on RadioEditException catch (e) {
      if (e.code == 'expired') {
        _finish(DeviceChangesApi.autoReverted, (text: e.message, tone: AppTone.warning));
        unawaited(_load());
        return;
      }
      _confirmFailed(e.message, unknown: sent && e.code == 'net');
    } catch (e) {
      _confirmFailed(_text(e, tl('تعذّر التثبيت')), unknown: sent);
    }
  }

  /// «ثبّت» لم يتمّ: [unknown] = أُرسل وانقطع الاتّصال قبل ردّه — النبضة التالية تقرأ المآل من الجهاز.
  void _confirmFailed(String text, {required bool unknown}) {
    if (unknown) {
      _confirmTried = true;
      _router.drop();
    }
    if (!mounted) return;
    setState(() {
      _busy = null;
      _error = text;
      if (unknown) _linkDown = true;
    });
  }

  Future<void> _revert() async {
    final p = _pending;
    if (p == null || _busy != null) return;
    setState(() {
      _busy = 'revert';
      _error = null;
    });
    try {
      final s = await _router.get();
      await s.revert(p);
      _finish(DeviceChangesApi.reverted, (text: tl('أُعيدت كلمة السرّ السابقة.'), tone: AppTone.info));
      unawaited(_load());
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = null;
          _error = _text(e, tl('تعذّر الرجوع الآن — الكلمة السابقة تعود وحدها عند انتهاء المهلة'));
        });
      }
    }
  }

  // ─────────────────────────── العرض ───────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: FitTitle(tl('كلمة سرّ الشبكة')),
        backgroundColor: AppColors.appBar,
        foregroundColor: AppColors.textHi,
        actions: [
          IconButton(
            key: const ValueKey('wifi-history'),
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
        icon: LucideIcons.keyRound300,
        title: widget.device.name,
        detail: _loadError!,
        action: OutlinedButton.icon(
          key: const ValueKey('wifi-retry'),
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
          Text(tl('يقرأ إعداد أمان الشبكة…'), key: const ValueKey('wifi-loading'), style: AppType.body(color: AppColors.textMid)),
        ]),
      );
    }
    final used = [for (final p in st.profiles) if (p.ifaces.isNotEmpty) p];
    return LayoutBuilder(builder: (context, box) {
      final side = math.max(Sp.md, (box.maxWidth - kSpectrumMaxWidth) / 2);
      return ListView(
        padding: EdgeInsets.fromLTRB(side, Sp.md, side, Inset.route(context)),
        children: [
          if (_pending != null) ...[_armedCard(st), const SizedBox(height: Sp.md)],
          if (_result != null && _pending == null) ...[_note(_result!.text, _result!.tone, key: const ValueKey('wifi-result')), const SizedBox(height: Sp.md)],
          if (_error != null) ...[_note(_error!, AppTone.danger, key: const ValueKey('wifi-error')), const SizedBox(height: Sp.md)],
          if (_loadError != null) ...[
            _note(tl('تعذّر تحديث الحال — المعروض آخر ما قُرئ. {0}', [_loadError!]), AppTone.warning, key: const ValueKey('wifi-stale')),
            const SizedBox(height: Sp.md),
          ],
          SpectrumCard(
            key: const ValueKey('wifi-card'),
            title: tl('شبكات هذا الجهاز'),
            trailing: IconButton(
              key: const ValueKey('wifi-refresh'),
              tooltip: tl('تحديث'),
              visualDensity: VisualDensity.compact,
              onPressed: _loading || _busy != null ? null : _load,
              icon: const Icon(LucideIcons.refreshCw300, size: 18),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              if (used.isEmpty)
                Text(tl('لا راديو مفعّلاً على هذا الجهاز.'), key: const ValueKey('wifi-empty'), style: AppType.body(color: AppColors.textMid))
              else
                for (final p in used) _profileRow(p),
            ]),
          ),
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

  Widget _chip(String text, AppTone tone) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
        decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.pill), border: Border.all(color: tone.softBorder)),
        child: Text(text, maxLines: 1, softWrap: false, style: AppType.micro(color: tone.onSoft)),
      );

  Widget _armedCard(RosWifiKeyState st) {
    final p = _pending!;
    final left = p.remaining(WifiKeyScreen.clock());
    final String line;
    if (left == null) {
      line = tl('كلمة السرّ الجديدة مطبَّقةٌ تجربةً — تعود السابقة وحدها ما لم تثبّتها.');
    } else if (left == Duration.zero) {
      line = tl('انتهت المهلة — كلمة السرّ السابقة تعود الآن.');
    } else {
      line = tl('كلمة السرّ الجديدة مطبَّقةٌ تجربةً — تعود السابقة وحدها بعد {0} ما لم تثبّتها.', [radioCountdownText(left)]);
    }
    final on = _busy == null && !_linkDown;
    final prof = p.profile.isEmpty ? null : st.byName(p.profile);
    return SpectrumCard(
      key: const ValueKey('wifi-armed'),
      title: tl('كلمةٌ تحت التجربة'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(line, key: const ValueKey('wifi-armed-line'), style: AppType.body(color: AppColors.textHi)),
        if (prof != null && !_linkDown) ...[
          const SizedBox(height: Sp.x6),
          // مَن عاد من المتّصلين بالكلمة الجديدة — به يحكم الوكيل قبل أن يثبّت
          Text(radioClientsText(prof.clients), key: const ValueKey('wifi-armed-clients'), style: AppType.micro(color: AppColors.textMid)),
        ],
        if (_linkDown) ...[
          const SizedBox(height: Sp.sm),
          _note(tl('انقطع الاتّصال بالجهاز — إن كنت تصله عبر هذه الشبكة فسيعود مع عودة الكلمة السابقة عند انتهاء المهلة.'), AppTone.warning, key: const ValueKey('wifi-link-down')),
        ],
        const SizedBox(height: Sp.md),
        FilledButton.icon(
          key: const ValueKey('wifi-confirm'),
          onPressed: on ? _confirm : null,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: _busy == 'confirm'
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.onBrand))
              : const Icon(LucideIcons.check300, size: 18),
          label: Text(tl('ثبّت الكلمة الجديدة')),
        ),
        const SizedBox(height: Sp.sm),
        OutlinedButton.icon(
          key: const ValueKey('wifi-revert'),
          onPressed: on ? _revert : null,
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
          icon: _busy == 'revert'
              ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.brand))
              : const Icon(LucideIcons.undo2300, size: 18),
          label: Text(tl('أرجِع السابقة الآن')),
        ),
        const SizedBox(height: Sp.sm),
        Text(tl('أبقِ الشاشة مفتوحة؛ إن أُغلقت أو انقطع الاتّصال تعود كلمة السرّ السابقة وحدها.'), style: AppType.micro(color: AppColors.textMid)),
      ]),
    );
  }

  Widget _profileRow(RosSecurityProfile p) {
    final idle = _busy == null && _pending == null && !_loading;
    final editing = _editing == p.name && _pending == null;
    return Padding(
      key: ValueKey('wifi-${p.name}'),
      padding: const EdgeInsets.only(bottom: Sp.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Icon(p.usesPsk ? LucideIcons.lock300 : LucideIcons.lockOpen300, size: 18, color: p.usesPsk ? AppColors.brand : AppColors.textLow),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(p.ifaces.join(' · '), textDirection: TextDirection.ltr, maxLines: 1, style: AppType.bodyBold()),
            ),
          ),
          if (_busy == p.name) ...[
            const SizedBox(width: Sp.sm),
            SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brand)),
          ],
        ]),
        const SizedBox(height: Sp.x6),
        Wrap(spacing: Sp.x6, runSpacing: Sp.x6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (p.usesPsk) _chip(WifiKeyScreen.authLabel(p), AppTone.success) else if (p.open) _chip(tl('بلا كلمة سرّ'), AppTone.warning) else _chip(tl('توثيقٌ آخر'), AppTone.info),
          Text(radioClientsText(p.clients), maxLines: 1, softWrap: false, style: AppType.micro(color: AppColors.textMid)),
        ]),
        if (!p.usesPsk) ...[
          const SizedBox(height: Sp.x6),
          Text(
            p.open ? tl('شبكةٌ بلا كلمة سرّ — تفعيل التشفير يلزمه إعداد كلّ جهازٍ متّصل، ويُضبط من صفحة الجهاز.') : tl('توثيق هذه الشبكة ليس بكلمة سرٍّ مشتركة — يُدار من صفحة الجهاز.'),
            style: AppType.micro(color: AppColors.textMid),
          ),
        ] else if (!editing) ...[
          const SizedBox(height: Sp.x6),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: ValueKey('wifi-edit-${p.name}'),
              onPressed: idle
                  ? () {
                      if (!_allowed()) return;
                      setState(() {
                        _editing = p.name;
                        _key.clear();
                        _show = false;
                        _error = null;
                      });
                    }
                  : null,
              icon: const Icon(LucideIcons.keyRound300, size: 16),
              label: Text(tl('غيّر كلمة السرّ')),
            ),
          ),
        ] else ...[
          const SizedBox(height: Sp.md),
          TextField(
            key: const ValueKey('wifi-key'),
            controller: _key,
            enabled: idle,
            obscureText: !_show,
            autocorrect: false,
            enableSuggestions: false,
            textDirection: TextDirection.ltr,
            maxLength: 63,
            decoration: InputDecoration(
              labelText: tl('كلمة السرّ الجديدة'),
              helperText: tl('8 إلى 63 حرفاً لاتينيّاً أو رقماً أو رمزاً.'),
              helperMaxLines: 2,
              counterText: '',
              isDense: true,
              filled: true,
              fillColor: AppColors.surfaceInput,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(R.sm), borderSide: BorderSide(color: AppColors.border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.sm), borderSide: BorderSide(color: AppColors.border)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.sm), borderSide: BorderSide(color: AppColors.brand, width: 1.5)),
              suffixIcon: IconButton(
                key: const ValueKey('wifi-key-show'),
                tooltip: _show ? tl('إخفاء الكلمة') : tl('إظهار الكلمة'),
                onPressed: () => setState(() => _show = !_show),
                icon: Icon(_show ? LucideIcons.eyeOff300 : LucideIcons.eye300, size: 18),
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: Sp.sm),
          Wrap(spacing: Sp.sm, runSpacing: Sp.x6, children: [
            FilledButton.icon(
              key: const ValueKey('wifi-apply'),
              onPressed: idle && MikrotikWifiKey.keyError(_key.text) == null ? () => _change(p) : null,
              icon: const Icon(LucideIcons.keyRound300, size: 16),
              label: Text(tl('طبّق الكلمة الجديدة')),
            ),
            TextButton(
              key: const ValueKey('wifi-cancel'),
              onPressed: idle
                  ? () => setState(() {
                        _editing = null;
                        _key.clear();
                        _error = null;
                      })
                  : null,
              child: Text(tl('إلغاء')),
            ),
          ]),
        ],
      ]),
    );
  }
}
