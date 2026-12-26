import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/device_caps.dart';
import '../../../api/device_changes_api.dart';
import '../../../api/mikrotik_ports.dart';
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
import '../radio_edit/radio_edit_text.dart' show radioCountdownText, radioUndoText;
import '../spectrum/spectrum_widgets.dart';

/// «منافذ الراوتر» (٢٦ ديسمبر — السطر ٧ من جدول تعديل الأجهزة؛ المالك: «لا كلها ب ٢٢٢»): تعطيل منفذٍ **تجربةً ترجع وحدها**، تشغيل
/// منفذٍ معطَّل، وإعادة تشغيل تغذية الـPoE عن منفذ (جهازٌ معلَّق على البرج يُعاد تشغيله بلا صعود).
///
/// التعطيل كتعديل الراديو: يُسلَّح رجوع المنفذ على الراوتر نفسه ثمّ يُعطَّل، والشاشة تعدّ ما بقي حتى يختار الوكيل «ثبّت التعطيل» أو
/// «شغّله الآن» — أُغلقت الشاشة أو انقطع الاتّصال (المنفذ كان طريقه إلى الراوتر) ⇒ يعود المنفذ وحده.
/// كلّ عمليّةٍ تفتح سطر السجلّ قبل لمس الجهاز ([DeviceChangesApi.startOp]). القدرتان [capPort] و[capPoe] مغلقتان بالخادم حتى تنجح
/// تجربة كلٍّ على جهازٍ حقيقيّ — وما لم يُفتح منهما لا يظهر زرّه.
class RouterPortsScreen extends StatefulWidget {
  const RouterPortsScreen({super.key, required this.device});

  final NetworkDevice device;

  static const permission = 'devices.configure';
  static const capPort = 'port:routeros';
  static const capPoe = 'poe:routeros';
  static const engine = 'routeros';

  /// ميكروتك ببيانات دخول — الـAPI يُجرَّب عند الفتح (ولو سُجّل الجهاز بـSSH).
  static bool supports(NetworkDevice d) =>
      d.brand.toLowerCase() == 'mikrotik' && d.hasCredentials && d.protocol != 'snmp' && d.protocol != 'telnet';

  /// هل يُعرض مدخلها لهذا الجهاز؟ جهازٌ يُدعم **و**قدرةٌ من قدرتيها فتحها الخادم لهذا الحساب.
  static bool available(NetworkDevice d) => supports(d) && (DeviceCaps.has(capPort) || DeviceCaps.has(capPoe));

  /// وصف المدخل بصفحة الجهاز: ما فتحه الخادم وحده — لا وعد بزرٍّ لن يظهر.
  static String tileDetail() {
    final port = DeviceCaps.has(capPort), poe = DeviceCaps.has(capPoe);
    if (port && poe) return tl('تعطيل منفذٍ تجربةً ترجع وحدها، وتشغيله، وإعادة تشغيل تغذية الـPoE عنه.');
    if (poe) return tl('إعادة تشغيل تغذية الـPoE عن منفذ — الجهاز المعلَّق عليه يُعاد تشغيله.');
    return tl('تعطيل منفذٍ تجربةً ترجع وحدها، وتشغيل منفذٍ معطَّل.');
  }

  @visibleForTesting
  static Future<RouterPortsSession> Function(NetworkDevice d) opener = _open;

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

  static Future<RouterPortsSession> _open(NetworkDevice d) async {
    final creds = await NetworkDevicesApi.getCredentials(d.id);
    return MikrotikPorts.open(ip: d.ip, protocol: d.protocol, apiPort: d.apiPort, creds: creds);
  }

  @override
  State<RouterPortsScreen> createState() => _RouterPortsScreenState();
}

class _RouterPortsScreenState extends State<RouterPortsScreen> {
  RouterPortsSession? _session;
  RosPortsState? _state;
  String? _loadError;
  String? _error;
  ({String text, AppTone tone})? _result;
  bool _loading = true;

  /// اسم المنفذ الجاري عليه أمر (أو 'confirm'/'revert').
  String? _busy;

  // التجربة القائمة
  RosPortPending? _pending;
  int? _journal;
  bool _linkDown = false;
  bool _probing = false;

  /// «ثبّت» أُرسل ولم يصل ردّه (انقطع الاتّصال): مآله يُقرأ من الراوتر — مهمّةٌ اختفت والمنفذ معطَّل = ثُبّت.
  bool _confirmTried = false;
  Future<RouterPortsSession>? _opening;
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
    // أُغلقت الشاشة والتعطيل لم يُحسم: المنفذ يعود وحده — والسجلّ يقول ذلك
    final j = _journal;
    if (j != null && _pending != null) unawaited(DeviceChangesApi.finish(j, DeviceChangesApi.left));
    final s = _session;
    if (s != null) unawaited(s.close());
    super.dispose();
  }

  static String _text(Object e, String fallback) => e is RadioEditException
      ? e.message
      : e is DeviceChangeRefused
          ? e.message
          : humanError(e, fallback: fallback);

  void _drop() {
    final s = _session;
    _session = null;
    if (s != null) unawaited(s.close());
  }

  /// الطريق إلى الراوتر — يُفتح من جديد إن أُسقط (قراءةٌ تعذّرت أو اتّصالٌ انقطع)، وطلبان معاً يفتحان طريقاً واحداً لا اثنين
  /// (الثاني كان يبقى مفتوحاً على الراوتر بلا مَن يغلقه).
  Future<RouterPortsSession> _link() {
    final s = _session;
    if (s != null) return Future.value(s);
    return _opening ??= () async {
      try {
        final x = await RouterPortsScreen.opener(widget.device);
        if (!mounted) {
          unawaited(x.close());
          throw StateError('closed');
        }
        return _session = x;
      } finally {
        _opening = null;
      }
    }();
  }

  Future<void> _load({bool reopen = false}) async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      if (reopen) _drop();
      final s = await _link();
      final st = await s.read();
      if (!mounted) return;
      setState(() {
        _state = st;
        _loading = false;
        _linkDown = false;
      });
      // تعطيلٌ معلّق وُجد على الراوتر (من هذه الشاشة قبل أن تُغلق، أو من هاتفٍ آخر): يُعرض ليُحسم
      if (st.pending != null && _pending == null) _enterArmed(st.pending!);
    } catch (e) {
      _drop();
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
    if (Perms.has(RouterPortsScreen.permission)) return true;
    _snack(tl('تعديل إعدادات الأجهزة يحتاج صلاحيّة «تعديل الأجهزة»'));
    return false;
  }

  // ─────────────────────────── التعطيل تجربةً ───────────────────────────

  void _enterArmed(RosPortPending p, {bool linkDown = false}) {
    _confirmTried = false;
    setState(() {
      _pending = p;
      _linkDown = linkDown;
    });
    _tick?.cancel();
    _poll?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _pending != null) setState(() {});
    });
    _poll = Timer.periodic(RouterPortsScreen.pollEvery, (_) => _probe());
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

  /// نبضة المتابعة: هل ما زال الرجوع مسلَّحاً؟ اختفى بلا «ثبّت» منّا ⇒ عاد المنفذ وحده. تعذّرت القراءة ⇒ طريقٌ جديد في النبضة التالية.
  Future<void> _probe() async {
    final p = _pending;
    if (_probing || p == null || _busy != null) return;
    _probing = true;
    try {
      final s = await _link();
      final st = await s.read();
      if (!mounted || _pending == null) return;
      if (st.pending == null) {
        final port = st.byName(p.port);
        setState(() => _state = st);
        if (port != null && port.disabled && _confirmTried) {
          // «ثبّت» وصل الراوتر وضاع ردّه: المهمّة حُذفت والمنفذ معطَّل — هذا ما طُلب
          _finish(DeviceChangesApi.confirmed, (text: tl('ثُبّت تعطيل المنفذ {0}.', [iso(p.port)]), tone: AppTone.success), note: 'confirm reply lost, read back');
        } else if (port != null && port.disabled) {
          _finish(DeviceChangesApi.lost, (text: tl('مهمّة الرجوع اختفت من الراوتر والمنفذ {0} ما زال معطَّلاً — راجعه.', [iso(p.port)]), tone: AppTone.danger),
              note: 'undo task gone, port still disabled');
        } else {
          _finish(DeviceChangesApi.autoReverted, (text: tl('انتهت المهلة قبل التثبيت — عاد المنفذ {0} للعمل وحده.', [iso(p.port)]), tone: AppTone.warning));
        }
        return;
      }
      setState(() {
        _state = st;
        _linkDown = false;
        // موعد الراوتر يُتبَع حين يختلف عمّا حُسب عند التسليح
        final theirs = st.pending!.deadline, ours = p.deadline;
        if (theirs != null && (ours == null || theirs.difference(ours).inSeconds.abs() > 3)) {
          _pending = RosPortPending(token: st.pending!.token, port: p.port.isEmpty ? st.pending!.port : p.port, deadline: theirs);
        }
      });
    } catch (_) {
      _drop();
      if (!mounted || _pending == null) return;
      final d = _pending!.deadline;
      if (d != null && RouterPortsScreen.clock().isAfter(d.add(RouterPortsScreen.graceAfterDeadline))) {
        _finish(DeviceChangesApi.lost, (text: tl('لم يعد الاتّصال بالراوتر بعد انتهاء المهلة — لم يُعرف هل عاد المنفذ {0}.', [iso(_pending!.port)]), tone: AppTone.danger),
            note: 'unreachable after the deadline');
      } else {
        setState(() => _linkDown = true);
      }
    } finally {
      _probing = false;
    }
  }

  Future<void> _disable(RosPort p) async {
    if (_busy != null || _pending != null || !_allowed()) return;
    final ok = await showConfirmSheet(
      context,
      title: tl('تعطيل المنفذ'),
      subtitle: widget.device.name,
      message: [
        tl('يُعطَّل المنفذ {0} تجربةً: إن لم تثبّته خلال {1} يعود للعمل وحده.', [iso(p.name), radioUndoText(MikrotikPorts.undoAfter)]),
        '',
        if (p.running) tl('عليه وصلةٌ قائمة الآن — كلّ ما يمرّ منه ينقطع.') else tl('كلّ ما يمرّ منه ينقطع.'),
        tl('إن كان اتّصالك بالراوتر يمرّ من هذا المنفذ فسينقطع، ويعود مع عودة المنفذ عند انتهاء المهلة.'),
      ].join('\n'),
      confirmLabel: tl('عطّل'),
      icon: LucideIcons.powerOff300,
      tone: AppTone.warning,
    );
    // والتأكيد مفتوح قد يكون وُجد تعطيلٌ معلّق (قراءةٌ وصلت) — لا تعطيل فوقه
    if (ok != true || !mounted || _busy != null || _pending != null) return;
    setState(() {
      _busy = p.name;
      _error = null;
      _result = null;
    });
    final RouterPortsSession s;
    try {
      s = await _link();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = null;
          _error = _text(e, tl('تعذّر الاتّصال بالراوتر — لم يُغيَّر شيء'));
        });
      }
      return;
    }
    final int journal;
    try {
      journal = await DeviceChangesApi.startOp(
        widget.device.id,
        kind: 'port',
        engine: RouterPortsScreen.engine,
        iface: p.name,
        lines: const [(what: 'port_state', from: 'enabled', to: 'disabled')],
        before: const {'disabled': 'false'},
        after: const {'disabled': 'true'},
        undoSeconds: MikrotikPorts.undoAfter.inSeconds,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = null;
          _error = _text(e, tl('تعذّر تسجيل العمليّة — لم يُغيَّر شيء على الراوتر'));
        });
      }
      return;
    }
    _journal = journal;
    try {
      final pending = await s.disable(p);
      if (!mounted) return;
      setState(() => _busy = null);
      _enterArmed(pending);
      unawaited(_probe());
    } on PortLinkLost catch (e) {
      _drop();
      if (!mounted) return;
      setState(() => _busy = null);
      _enterArmed(e.pending, linkDown: true);
    } catch (e) {
      unawaited(DeviceChangesApi.finish(journal, DeviceChangesApi.failed, note: _text(e, '$e')));
      _journal = null;
      if (!mounted) return;
      setState(() {
        _busy = null;
        _error = _text(e, tl('تعذّر تعطيل المنفذ'));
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
      final s = await _link();
      sent = true;
      await s.confirm(p);
      _finish(DeviceChangesApi.confirmed, (text: tl('ثُبّت تعطيل المنفذ {0}.', [iso(p.port)]), tone: AppTone.success));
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

  /// «ثبّت» لم يتمّ: [unknown] = أُرسل وانقطع الاتّصال قبل ردّه — لا يُقال «ثُبّت» ولا «لم يُثبَّت»؛ النبضة التالية تقرأ المآل من الراوتر.
  void _confirmFailed(String text, {required bool unknown}) {
    if (unknown) {
      _confirmTried = true;
      _drop();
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
      final s = await _link();
      await s.revert(p);
      _finish(DeviceChangesApi.reverted, (text: tl('شُغّل المنفذ {0} من جديد.', [iso(p.port)]), tone: AppTone.info));
      unawaited(_load());
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = null;
          _error = _text(e, tl('تعذّر التشغيل الآن — المنفذ يعود وحده عند انتهاء المهلة'));
        });
      }
    }
  }

  // ─────────────────────────── ما يتمّ مرّةً: تشغيل منفذ، وإعادة تشغيل تغذيته ───────────────────────────

  Future<void> _once({
    required RosPort p,
    required String kind,
    required ({String what, String from, String to}) line,
    required Future<void> Function(RouterPortsSession s) act,
    required String doneText,
    required String failText,
  }) async {
    if (_busy != null || _pending != null) return;
    setState(() {
      _busy = p.name;
      _error = null;
      _result = null;
    });
    int? journal;
    var reopen = false;
    try {
      final s = await _link();
      journal = await DeviceChangesApi.startOp(widget.device.id, kind: kind, engine: RouterPortsScreen.engine, iface: p.name, lines: [line]);
      await act(s);
      unawaited(DeviceChangesApi.finish(journal, DeviceChangesApi.done));
      if (mounted) setState(() => _result = (text: doneText, tone: AppTone.success));
    } catch (e) {
      final lost = e is RadioEditException && e.code == 'net';
      reopen = lost;
      if (journal != null) unawaited(DeviceChangesApi.finish(journal, lost ? DeviceChangesApi.lost : DeviceChangesApi.failed, note: _text(e, '$e')));
      if (mounted) setState(() => _error = _text(e, failText));
    }
    if (!mounted) return;
    setState(() => _busy = null);
    await _load(reopen: reopen);
  }

  Future<void> _enable(RosPort p) async {
    if (_pending != null || !_allowed()) return;
    await _once(
      p: p,
      kind: 'port',
      line: (what: 'port_state', from: 'disabled', to: 'enabled'),
      act: (s) => s.enable(p),
      doneText: tl('شُغّل المنفذ {0}.', [iso(p.name)]),
      failText: tl('تعذّر تشغيل المنفذ'),
    );
  }

  Future<void> _poe(RosPort p) async {
    if (_busy != null || _pending != null || !_allowed()) return;
    final ok = await showConfirmSheet(
      context,
      title: tl('إعادة تشغيل التغذية'),
      subtitle: widget.device.name,
      message: tl('تُقطع تغذية الـPoE عن المنفذ {0} خمس ثوانٍ ثمّ يعيدها الراوتر وحده — الجهاز المغذّى منه يُعاد تشغيله.', [iso(p.name)]),
      confirmLabel: tl('أعد التشغيل'),
      icon: LucideIcons.zap300,
      tone: AppTone.warning,
    );
    if (ok != true || !mounted || _busy != null || _pending != null) return;
    await _once(
      p: p,
      kind: 'poe',
      line: (what: 'port_poe', from: 'on', to: 'restart'),
      act: (s) => s.poeCycle(p),
      doneText: tl('أُعيد تشغيل تغذية المنفذ {0} — الجهاز عليه يقوم خلال نحو دقيقة.', [iso(p.name)]),
      failText: tl('تعذّرت إعادة تشغيل التغذية'),
    );
  }

  // ─────────────────────────── العرض ───────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: FitTitle(tl('منافذ الراوتر')),
        backgroundColor: AppColors.appBar,
        foregroundColor: AppColors.textHi,
        actions: [
          IconButton(
            key: const ValueKey('ports-history'),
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
        icon: LucideIcons.network300,
        title: widget.device.name,
        detail: _loadError!,
        action: OutlinedButton.icon(
          key: const ValueKey('ports-retry'),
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
          Text(tl('يقرأ منافذ الراوتر…'), key: const ValueKey('ports-loading'), style: AppType.body(color: AppColors.textMid)),
        ]),
      );
    }
    return LayoutBuilder(builder: (context, box) {
      final side = math.max(Sp.md, (box.maxWidth - kSpectrumMaxWidth) / 2);
      return ListView(
        padding: EdgeInsets.fromLTRB(side, Sp.md, side, Inset.route(context)),
        children: [
          if (_pending != null) ...[_armedCard(), const SizedBox(height: Sp.md)],
          if (_result != null && _pending == null) ...[_note(_result!.text, _result!.tone, key: const ValueKey('ports-result')), const SizedBox(height: Sp.md)],
          if (_error != null) ...[_note(_error!, AppTone.danger, key: const ValueKey('ports-error')), const SizedBox(height: Sp.md)],
          // تحديثٌ تعذّر والقائمة معروضة: يُقال أنّها آخر ما قُرئ — لا قائمةٌ قديمة تُعرض كأنّها الحال الآن
          if (_loadError != null) ...[
            _note(tl('تعذّر تحديث المنافذ — المعروض آخر ما قُرئ. {0}', [_loadError!]), AppTone.warning, key: const ValueKey('ports-stale')),
            const SizedBox(height: Sp.md),
          ],
          _portsCard(st),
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

  Widget _armedCard() {
    final p = _pending!;
    final left = p.remaining(RouterPortsScreen.clock());
    final name = p.port.isEmpty ? tl('منفذ') : iso(p.port);
    final String line;
    if (left == null) {
      line = tl('المنفذ {0} معطَّل تجربةً — يعود للعمل وحده ما لم تثبّته.', [name]);
    } else if (left == Duration.zero) {
      line = tl('انتهت المهلة — المنفذ {0} يعود للعمل الآن.', [name]);
    } else {
      line = tl('المنفذ {0} معطَّل تجربةً — يعود للعمل وحده بعد {1} ما لم تثبّته.', [name, radioCountdownText(left)]);
    }
    final on = _busy == null && !_linkDown;
    return SpectrumCard(
      key: const ValueKey('ports-armed'),
      title: tl('تعطيلٌ تحت التجربة'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(line, key: const ValueKey('ports-armed-line'), style: AppType.body(color: AppColors.textHi)),
        if (_linkDown) ...[
          const SizedBox(height: Sp.sm),
          _note(tl('انقطع الاتّصال بالراوتر — إن كان هذا المنفذ طريقك إليه فسيعود مع عودته عند انتهاء المهلة.'), AppTone.warning, key: const ValueKey('ports-link-down')),
        ],
        const SizedBox(height: Sp.md),
        FilledButton.icon(
          key: const ValueKey('ports-confirm'),
          onPressed: on ? _confirm : null,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: _busy == 'confirm'
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.onBrand))
              : const Icon(LucideIcons.check300, size: 18),
          label: Text(tl('ثبّت التعطيل')),
        ),
        const SizedBox(height: Sp.sm),
        OutlinedButton.icon(
          key: const ValueKey('ports-revert'),
          onPressed: on ? _revert : null,
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
          icon: _busy == 'revert'
              ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.brand))
              : const Icon(LucideIcons.power300, size: 18),
          label: Text(tl('شغّله الآن')),
        ),
        const SizedBox(height: Sp.sm),
        Text(tl('أبقِ الشاشة مفتوحة؛ إن أُغلقت أو انقطع الاتّصال يعود المنفذ للعمل وحده.'), style: AppType.micro(color: AppColors.textMid)),
      ]),
    );
  }

  Widget _portsCard(RosPortsState st) {
    return SpectrumCard(
      key: const ValueKey('ports-card'),
      title: tl('المنافذ'),
      trailing: IconButton(
        key: const ValueKey('ports-refresh'),
        tooltip: tl('تحديث'),
        visualDensity: VisualDensity.compact,
        onPressed: _loading || _busy != null ? null : _load,
        icon: const Icon(LucideIcons.refreshCw300, size: 18),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (st.ports.isEmpty)
          Text(tl('لم يُقرأ على الراوتر منفذٌ يُدار من هنا.'), key: const ValueKey('ports-empty'), style: AppType.body(color: AppColors.textMid))
        else
          for (final p in st.ports) _portRow(p),
      ]),
    );
  }

  Widget _chip(String text, AppTone tone) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
        decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.pill), border: Border.all(color: tone.softBorder)),
        child: Text(text, maxLines: 1, softWrap: false, style: AppType.micro(color: tone.onSoft)),
      );

  Widget _portRow(RosPort p) {
    final canPort = DeviceCaps.has(RouterPortsScreen.capPort);
    final canPoe = DeviceCaps.has(RouterPortsScreen.capPoe);
    final idle = _busy == null && _pending == null && !_loading;
    final working = _busy == p.name;
    return Padding(
      key: ValueKey('port-${p.name}'),
      padding: const EdgeInsets.only(bottom: Sp.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Icon(p.isEthernet ? LucideIcons.ethernetPort300 : LucideIcons.radioTower300, size: 18, color: p.disabled ? AppColors.textLow : AppColors.brand),
          const SizedBox(width: Sp.sm),
          Expanded(
            // اسم المنفذ لاتينيّ: يصغر ليبقى كاملاً في سطره ولا يُقصّ
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(p.name, textDirection: TextDirection.ltr, maxLines: 1, style: AppType.bodyBold()),
            ),
          ),
          if (working) ...[
            const SizedBox(width: Sp.sm),
            SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brand)),
          ],
        ]),
        const SizedBox(height: Sp.x6),
        Wrap(spacing: Sp.x6, runSpacing: Sp.x6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (p.disabled) _chip(tl('معطَّل'), AppTone.danger) else if (p.running) _chip(tl('يعمل'), AppTone.success) else _chip(tl('بلا وصلة'), AppTone.info),
          if (p.poeOut != null) _chip(p.poeOut == 'off' ? tl('PoE مطفأة') : tl('يغذّي PoE'), p.poeOut == 'off' ? AppTone.info : AppTone.brand),
          if (p.comment.isNotEmpty) Text(iso(p.comment), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
        ]),
        if (canPort || (canPoe && p.feedsPoe)) ...[
          const SizedBox(height: Sp.x6),
          Wrap(spacing: Sp.sm, runSpacing: Sp.x6, children: [
            if (canPort && p.disabled)
              OutlinedButton.icon(
                key: ValueKey('port-enable-${p.name}'),
                onPressed: idle ? () => _enable(p) : null,
                icon: const Icon(LucideIcons.power300, size: 16),
                label: Text(tl('شغّل')),
              ),
            if (canPort && !p.disabled)
              OutlinedButton.icon(
                key: ValueKey('port-disable-${p.name}'),
                onPressed: idle ? () => _disable(p) : null,
                icon: const Icon(LucideIcons.powerOff300, size: 16),
                label: Text(tl('عطّل')),
              ),
            if (canPoe && p.feedsPoe && !p.disabled)
              OutlinedButton.icon(
                key: ValueKey('port-poe-${p.name}'),
                onPressed: idle ? () => _poe(p) : null,
                icon: const Icon(LucideIcons.zap300, size: 16),
                label: Text(tl('أعد تشغيل التغذية')),
              ),
          ]),
        ],
      ]),
    );
  }
}
