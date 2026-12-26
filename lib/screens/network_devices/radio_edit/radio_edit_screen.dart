import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/device_changes_api.dart';
import '../../../api/radio_edit_session.dart';
import '../../../core/i18n/tl.dart';
import '../../../core/util/arabic_text.dart' show latinDigits;
import '../../../core/util/bidi.dart';
import '../../../core/util/error_text.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/fit_line.dart';
import '../../../models/network_device.dart';
import '../../../models/radio_edit.dart';
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../device_vitals.dart';
import '../spectrum/spectrum_widgets.dart';
import 'device_changes_screen.dart';
import 'radio_edit_text.dart';

/// «إعدادات الراديو» — المرحلة الثالثة من «تشابك التردّدات» (٢٥ ديسمبر؛ المالك: «تبدي بالمرحلة الثالثة وتتوسع اكثر شنو متاحه
/// لتعديل الاجهزه»): تغيير التردّد وعرض القناة وقدرة الإرسال واسم الشبكة وقائمة المسح، و«انقل للقناة» من اقتراح التردّدات
/// وفحص الجوّ ([suggestFreq]).
///
/// كلّ تغييرٍ **تجربة**: يُسلَّح تراجع الجهاز نفسه ثمّ يُطبَّق، والشاشة تعرض ما حدث فعلاً (هل انتقل الراديو، كم عاد من
/// المتّصلين، وكم بقي قبل أن يعود وحده) حتى يختار الوكيل «ثبّت» أو «أرجِع». أُغلقت الشاشة أو انقطع الاتّصال ⇒ يعود الجهاز وحده.
/// «المالك يُنبَّه ولا يُمنع»: القطع يُقال بأرقامه قبل التطبيق ولا يمنعه.
///
/// السجلّ: سطرٌ بالخادم قبل لمس الجهاز ([DeviceChangesApi]) — رفضه (صلاحيّة «تعديل الأجهزة»، أو الميزة موقوفة) يوقف العمليّة.
class RadioEditScreen extends StatefulWidget {
  const RadioEditScreen({super.key, required this.device, this.iface, this.suggestFreq});

  final NetworkDevice device;

  /// الراديو المطلوب (ميكروتك بأكثر من واجهة) — وإلّا أوّل راديو بثّ.
  final String? iface;

  /// تردّدٌ مقترح يُملأ في الحقل («انقل للقناة»).
  final int? suggestFreq;

  /// صلاحيّة الموظّف لتعديل إعدادات الأجهزة — مقفلةٌ بسببها لا مخفيّة.
  static const permission = 'devices.configure';

  static bool supports(NetworkDevice d, {String? firmware}) => RadioEditSessions.supports(d, firmware: firmware);

  /// بين نبضةٍ وأخرى أثناء نافذة التجربة، وهامشٌ بعد المهلة قبل اعتبار المآل مجهولاً (soft restart يوبيكويتي ~نصف دقيقة).
  @visibleForTesting
  static Duration pollEvery = const Duration(seconds: 3);
  @visibleForTesting
  static Duration graceAfterDeadline = const Duration(seconds: 75);

  /// هامش الجهاز الذي يرجع **بإعادة تشغيل نفسه** (يوبيكويتي airOS — قيس حيّاً ٢٥ ديسمبر: PowerBeam M5 غاب ٤٥ ثانية بعد انتهاء
  /// عدّه، وعدّه يبدأ بعد أن يطبّق لا لحظة أرسلنا): لا يُعدّ المآل مجهولاً قبل أن يقوم الجهاز ويُقرأ.
  @visibleForTesting
  static Duration graceAfterRestart = const Duration(seconds: 150);
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @visibleForTesting
  static void resetForTest() {
    pollEvery = const Duration(seconds: 3);
    graceAfterDeadline = const Duration(seconds: 75);
    graceAfterRestart = const Duration(seconds: 150);
    clock = DateTime.now;
  }

  @override
  State<RadioEditScreen> createState() => _RadioEditScreenState();
}

enum _Phase { loading, form, applying, armed, settling, done }

typedef _Outcome = ({String title, String detail, AppTone tone});

class _RadioEditScreenState extends State<RadioEditScreen> {
  RadioEditSession? _session;
  RadioEditState? _state;
  String? _loadError;
  _Phase _phase = _Phase.loading;

  final _freq = TextEditingController();
  final _power = TextEditingController();
  final _ssid = TextEditingController();
  final _scan = TextEditingController();
  int? _width;
  int? _below;
  bool _widthTouched = false;
  bool _more = false;
  String? _error;

  // نافذة التجربة
  RadioPending? _pending;
  RadioPlan? _plan;
  RadioEditState? _before;
  RadioEditState? _live;
  bool _linkDown = false;
  bool _probing = false;
  int? _journal;
  Timer? _poll;
  Timer? _tick;
  String? _settling;
  _Outcome? _outcome;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tick?.cancel();
    // أُغلقت الشاشة والتراجع مسلَّح: الجهاز يعود وحده — يُقال ذلك في السجلّ
    final j = _journal;
    if (j != null && _pending != null && _outcome == null) unawaited(DeviceChangesApi.finish(j, DeviceChangesApi.left));
    unawaited(_session?.close());
    _freq.dispose();
    _power.dispose();
    _ssid.dispose();
    _scan.dispose();
    super.dispose();
  }

  String _errorText(Object e, String fallback) {
    if (e is RadioEditException) return e.message;
    if (e is DeviceChangeRefused) return e.message;
    return humanError(e, fallback: fallback);
  }

  Future<void> _load() async {
    _poll?.cancel();
    _tick?.cancel();
    final skip = DeviceVitals.skipReason(widget.device);
    setState(() {
      _phase = _Phase.loading;
      _loadError = skip;
      _error = null;
      _outcome = null;
      _pending = null;
      _plan = null;
      _live = null;
      _linkDown = false;
    });
    if (skip != null) return;
    try {
      await _session?.close();
      _session = null;
      final session = await RadioEditSessions.open(widget.device, iface: widget.iface);
      _session = session;
      final st = await session.read();
      if (!mounted) return;
      _fill(st);
      if (st.pending != null) {
        // تغييرٌ لم يُحسم (محاولةٌ سابقة، أو تجربةٌ من صفحة الجهاز): يُعرض ليُثبَّت أو يُرجَع
        _enterArmed(st.pending!, null, null, live: st);
      } else {
        setState(() => _phase = _Phase.form);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadError = _errorText(e, tl('تعذّرت قراءة إعداد الراديو')));
    }
  }

  void _fill(RadioEditState st) {
    _state = st;
    final want = widget.suggestFreq;
    _freq.text = '${st.isAp && want != null && want != st.freqMhz ? want : (st.freqMhz ?? '')}';
    _power.text = st.txPower?.toString() ?? '';
    _ssid.text = st.ssid;
    _scan.text = st.scanList;
    _width = st.widthMhz;
    _below = (st.widthMhz ?? 0) > 20 ? st.blocksBelow : 0;
    _widthTouched = false;
  }

  RadioTarget _target(RadioEditState s) {
    int? n(TextEditingController c) => int.tryParse(latinDigits(c.text.trim()));
    final f = _freq.text.trim(), p = _power.text.trim();
    return RadioTarget(
      // نصٌّ ليس رقماً ⇒ قيمةٌ يرفضها المخطِّط برسالته (لا «كما هو» بصمت)
      freqMhz: f.isEmpty ? null : (n(_freq) ?? -1),
      widthMhz: _widthTouched ? _width : null,
      blocksBelow: _widthTouched ? _below : null,
      txPower: p.isEmpty ? null : (n(_power) ?? 999),
      ssid: _ssid.text == s.ssid ? null : _ssid.text,
      scanList: _scan.text.trim() == s.scanList.trim() ? null : _scan.text.trim(),
    );
  }

  ({RadioPlan? plan, String? error}) _compute(RadioEditState s) {
    try {
      return (plan: RadioEditPlanner.plan(s, _target(s)), error: null);
    } on RadioEditException catch (e) {
      return (plan: null, error: e.message);
    }
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));

  Future<void> _apply() async {
    final s = _state, session = _session;
    if (s == null || session == null || _phase != _Phase.form) return;
    if (!Perms.has(RadioEditScreen.permission)) {
      _snack(tl('تعديل إعدادات الأجهزة يحتاج صلاحيّة «تعديل الأجهزة»'));
      return;
    }
    final plan = _compute(s).plan;
    if (plan == null || plan.isEmpty) return;
    final target = _target(s);
    final undo = session.undoAfter(s, plan);
    final ok = await showConfirmSheet(
      context,
      title: tl('تطبيق التغيير'),
      subtitle: widget.device.name,
      message: radioConfirmText(s, target, plan, undo),
      confirmLabel: tl('طبّق'),
      icon: LucideIcons.slidersHorizontal300,
      tone: plan.dropsClients && (!s.isAp || (s.clients ?? 1) > 0) ? AppTone.warning : AppTone.brand,
    );
    if (ok != true || !mounted) return;
    setState(() {
      _phase = _Phase.applying;
      _error = null;
    });
    final int journal;
    try {
      journal = await DeviceChangesApi.start(widget.device.id, plan: plan, undoSeconds: undo.inSeconds);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.form;
        _error = _errorText(e, tl('تعذّر تسجيل العمليّة — لم يُغيَّر شيء على الجهاز'));
      });
      return;
    }
    _journal = journal;
    try {
      final p = await session.apply(plan, s);
      if (!mounted) return;
      _enterArmed(p, plan, s);
    } on RadioLinkLost catch (e) {
      if (!mounted) return;
      _enterArmed(e.pending, plan, s, linkDown: true);
    } on RadioEditException catch (e) {
      unawaited(DeviceChangesApi.finish(journal, DeviceChangesApi.failed, note: e.message));
      _journal = null;
      if (!mounted) return;
      setState(() {
        _phase = _Phase.form;
        _error = e.message;
      });
    } catch (e) {
      // غير متوقَّع: لا يُعرف هل سُلِّح — الجهاز يُقرأ من جديد (تغييرٌ معلّق يظهر بحاله)
      unawaited(DeviceChangesApi.finish(journal, DeviceChangesApi.lost, note: '$e'));
      _journal = null;
      if (mounted) unawaited(_load());
    }
  }

  void _enterArmed(RadioPending p, RadioPlan? plan, RadioEditState? before, {RadioEditState? live, bool linkDown = false}) {
    setState(() {
      _phase = _Phase.armed;
      _pending = p;
      _plan = plan;
      _before = before;
      _live = live;
      _linkDown = linkDown;
      _settling = null;
      _armedAt = plan == null ? null : RadioEditScreen.clock();
    });
    _poll?.cancel();
    _tick?.cancel();
    _poll = Timer.periodic(RadioEditScreen.pollEvery, (_) => _probe());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _phase == _Phase.armed) setState(() {});
    });
  }

  Duration? get _left => _pending?.remaining(RadioEditScreen.clock());

  /// متى طُبّق التغيير في هذه الشاشة (null لتغييرٍ وُجد معلّقاً عند الفتح).
  DateTime? _armedAt;

  /// يوبيكويتي يطبّق العرض والباور بإعادة تشغيل خدماته (قيس حيّاً ٢٥ ديسمبر: SSH يغيب ~٣٠ ثانية ثمّ يعود والعدّ قائم) — انقطاعٌ
  /// في الدقيقة الأولى بعد التطبيق يُسمّى باسمه، لا «انقطع الاتّصال».
  bool get _restartingServices {
    final at = _armedAt, kind = _session?.kind;
    return at != null && kind != null && radioAutoBackRestarts(kind) && RadioEditScreen.clock().difference(at) < const Duration(seconds: 60);
  }

  Future<void> _probe() async {
    final session = _session, p = _pending;
    if (session == null || p == null || _probing || _phase != _Phase.armed) return;
    _probing = true;
    try {
      final st = await session.read(full: false);
      if (!mounted || _phase != _Phase.armed) return;
      if (st.pending == null) {
        // لا تراجع مسلَّح على الجهاز ولم نثبّت نحن: انتهت المهلة وعاد وحده
        _finish(DeviceChangesApi.autoReverted, (
          title: tl('انتهت المهلة — عاد الجهاز لإعداده السابق'),
          detail: radioTimedOutDetail(session.kind),
          tone: AppTone.warning,
        ), state: st);
        return;
      }
      setState(() {
        _live = st;
        _linkDown = false;
        // الموعد كما يقوله الجهاز الآن (يوبيكويتي يعدّ بنفسه ويبدأ عدّه بعد أن يطبّق لا لحظة أرسلنا) — يُعتمد حين يبتعد عن
        // عدّنا أكثر من ثلاث ثوانٍ (دون ذلك تقريب ثواني الساعة، ولا يُقفَّز العدّ المعروض لأجله)
        final theirs = st.pending?.deadline, ours = _pending?.deadline;
        if (theirs != null && (ours == null || theirs.difference(ours).inSeconds.abs() > 3)) {
          _pending = RadioPending(token: p.token, deadline: theirs, undo: p.undo);
        }
      });
    } catch (_) {
      if (!mounted || _phase != _Phase.armed) return;
      setState(() => _linkDown = true);
      final left = _left;
      final grace = radioAutoBackRestarts(session.kind) ? RadioEditScreen.graceAfterRestart : RadioEditScreen.graceAfterDeadline;
      if (left != null && left == Duration.zero && p.deadline != null && RadioEditScreen.clock().difference(p.deadline!) > grace) {
        _finish(DeviceChangesApi.lost, (
          title: tl('انقطع الاتّصال بالجهاز ولم يُعرف مآل التغيير'),
          detail: tl('مهلة التجربة انتهت: الجهاز يعود وحده لإعداده السابق. افتح الشاشة من جديد حين يعود الاتّصال به.'),
          tone: AppTone.danger,
        ));
        return;
      }
      try {
        await session.reconnect();
      } catch (_) {/* تُعاد في النبضة التالية */}
    } finally {
      _probing = false;
    }
  }

  void _finish(String outcome, _Outcome shown, {RadioEditState? state, String? note}) {
    _poll?.cancel();
    _tick?.cancel();
    final j = _journal;
    if (j != null) unawaited(DeviceChangesApi.finish(j, outcome, note: note));
    _journal = null;
    if (!mounted) return;
    setState(() {
      _phase = _Phase.done;
      _outcome = shown;
      _pending = null;
      // الحال بعد الحسم: ما قُرئ الآن؛ وحين لم يُقرأ يبقى آخر ما رأيناه (لا يُدّعى غيره)
      if (state != null) {
        _state = state;
        _live = null;
      }
    });
  }

  Future<void> _confirm() async {
    final session = _session, p = _pending;
    if (session == null || p == null || _phase != _Phase.armed) return;
    setState(() {
      _phase = _Phase.settling;
      _settling = tl('يثبّت التغيير…');
    });
    try {
      await session.confirm(p);
      bool? saved;
      for (var i = 0; i < 8 && saved == null; i++) {
        saved = await session.saved();
        if (saved == null) await Future<void>.delayed(const Duration(seconds: 2));
      }
      RadioEditState? st;
      try {
        st = await session.read(full: false);
      } catch (_) {/* الحال يُقرأ عند العودة */}
      _finish(
          DeviceChangesApi.confirmed,
          (
            title: tl('تمّ تثبيت التغيير'),
            detail: saved == true ? tl('الإعداد الجديد محفوظٌ على الجهاز.') : tl('أُلغي التراجع؛ حفظ الجهاز لإعداده لم يتأكّد بعد — افتح الشاشة بعد قليل للتحقّق.'),
            tone: saved == true ? AppTone.success : AppTone.warning,
          ),
          state: st,
          note: saved == true ? null : 'save unverified');
    } on RadioEditException catch (e) {
      if (e.code == 'expired') {
        _finish(DeviceChangesApi.autoReverted, (title: tl('انتهت المهلة قبل التثبيت'), detail: e.message, tone: AppTone.warning));
        return;
      }
      if (!mounted) return;
      setState(() {
        _phase = _Phase.armed;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.armed;
        _error = _errorText(e, tl('تعذّر التثبيت — أعد المحاولة'));
      });
    }
  }

  Future<void> _revert() async {
    final session = _session, p = _pending;
    if (session == null || p == null || _phase != _Phase.armed) return;
    setState(() {
      _phase = _Phase.settling;
      _settling = tl('يعيد الإعداد السابق…');
    });
    try {
      await session.revert(p);
      // الجهاز يطبّق القديم (ويوبيكويتي يعيد تشغيل خدماته): يُقرأ حتى يظهر بلا تراجعٍ مسلَّح
      RadioEditState? st;
      for (var i = 0; i < 10; i++) {
        try {
          final r = await session.read(full: false);
          if (r.pending == null) {
            st = r;
            break;
          }
        } catch (_) {
          try {
            await session.reconnect();
          } catch (_) {}
        }
        await Future<void>.delayed(const Duration(seconds: 3));
      }
      _finish(DeviceChangesApi.reverted, (
        title: tl('أُعيد الإعداد السابق'),
        detail: st == null ? tl('أُرسل أمر الرجوع؛ حال الجهاز لم يُقرأ بعد — افتح الشاشة بعد قليل للتحقّق.') : tl('الجهاز على إعداده قبل التغيير.'),
        tone: st == null ? AppTone.warning : AppTone.success,
      ), state: st);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.armed;
        _error = _errorText(e, tl('تعذّر الرجوع الآن — الجهاز يعود وحده عند انتهاء المهلة'));
      });
    }
  }

  Future<bool> _mayLeave() async {
    if (_phase != _Phase.armed && _phase != _Phase.settling) return true;
    final ok = await showConfirmSheet(
      context,
      title: tl('التغيير لم يُثبَّت'),
      message: radioLeaveText(_session?.kind ?? RadioEditKind.routerOs),
      confirmLabel: tl('اخرج'),
      cancelLabel: tl('ابقَ'),
      icon: LucideIcons.timer300,
      tone: AppTone.warning,
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final busy = _phase == _Phase.armed || _phase == _Phase.settling;
    return PopScope(
      canPop: !busy,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        if (await _mayLeave() && mounted) nav.pop();
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(
          title: FitTitle(tl('إعدادات الراديو')),
          backgroundColor: AppColors.appBar,
          foregroundColor: AppColors.textHi,
          actions: [
            IconButton(
              key: const ValueKey('radio-history'),
              tooltip: tl('سجلّ التعديلات'),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DeviceChangesScreen(device: widget.device))),
              icon: const Icon(LucideIcons.history300, size: 20),
            ),
          ],
        ),
        body: _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loadError != null) {
      return SpectrumEmpty(
        icon: LucideIcons.slidersHorizontal300,
        title: widget.device.name,
        detail: _loadError!,
        action: OutlinedButton.icon(
          key: const ValueKey('radio-retry'),
          onPressed: _load,
          icon: const Icon(LucideIcons.refreshCw300, size: 18),
          label: Text(tl('أعد المحاولة')),
        ),
      );
    }
    final s = _state;
    if (_phase == _Phase.loading || s == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.brand)),
          const SizedBox(height: Sp.md),
          Text(tl('يقرأ إعداد الراديو…'), key: const ValueKey('radio-loading'), style: AppType.body(color: AppColors.textMid)),
        ]),
      );
    }
    return LayoutBuilder(builder: (context, box) {
      final side = math.max(Sp.md, (box.maxWidth - kSpectrumMaxWidth) / 2);
      return ListView(
        padding: EdgeInsets.fromLTRB(side, Sp.md, side, Inset.route(context)),
        children: [
          if (_outcome != null) ...[_OutcomeCard(outcome: _outcome!, onAgain: _load), const SizedBox(height: Sp.md)],
          if (_phase == _Phase.armed || _phase == _Phase.settling) ...[_armedCard(), const SizedBox(height: Sp.md)],
          _NowCard(device: widget.device, state: _live ?? s),
          if (_phase == _Phase.form || _phase == _Phase.applying) ...[
            const SizedBox(height: Sp.md),
            _formCard(s),
            const SizedBox(height: Sp.md),
            _changesCard(s),
          ],
        ],
      );
    });
  }

  // ─────────────────────────── النموذج ───────────────────────────

  InputDecoration _dec(String label, {String? hint, String? helper}) => InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helper,
        helperMaxLines: 3,
        isDense: true,
        filled: true,
        fillColor: AppColors.surfaceInput,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(R.sm), borderSide: BorderSide(color: AppColors.border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.sm), borderSide: BorderSide(color: AppColors.border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.sm), borderSide: BorderSide(color: AppColors.brand, width: 1.5)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      );

  List<({int width, int? below})> _widthChoices(RadioEditState s) {
    final ros = s.kind == RadioEditKind.routerOs;
    final band = (s.raw['band'] ?? '').toLowerCase();
    final all = s.widths.isEmpty ? const [5, 10, 20, 40] : s.widths;
    final out = <({int width, int? below})>[];
    for (final w in all) {
      if (w < 40) {
        out.add((width: w, below: 0));
      } else if (w == 40) {
        if (s.isAp || ros) {
          out
            ..add((width: 40, below: 0))
            ..add((width: 40, below: 1));
        } else {
          out.add((width: 40, below: null));
        }
      } else if (w == 80 && ros && band.contains('ac')) {
        for (var i = 0; i < 4; i++) {
          out.add((width: 80, below: i));
        }
      }
    }
    return out;
  }

  Widget _formCard(RadioEditState s) {
    final on = _phase == _Phase.form;
    final ltr = [FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩\-]'))];
    final scanFor = s.kind == RadioEditKind.routerOs || !s.isAp;
    return SpectrumCard(
      key: const ValueKey('radio-form'),
      title: tl('التعديل'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (s.isAp) ...[
          TextField(
            key: const ValueKey('radio-freq'),
            controller: _freq,
            enabled: on,
            keyboardType: TextInputType.number,
            inputFormatters: ltr,
            textDirection: TextDirection.ltr,
            decoration: _dec(tl('التردّد (MHz)'),
                helper: widget.suggestFreq != null && widget.suggestFreq != s.freqMhz ? tl('مُلئ بالتردّد المقترح — عدّله إن شئت.') : null),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: Sp.md),
        ] else ...[
          Text(tl('هذا الراديو محطّة: تردّده يتبع نقطة الوصول — يُغيَّر من جهاز البثّ.'),
              key: const ValueKey('radio-station'), style: AppType.body(color: AppColors.textMid)),
          const SizedBox(height: Sp.md),
        ],
        Text(tl('عرض القناة'), style: AppType.label(color: AppColors.textMid)),
        const SizedBox(height: Sp.x6),
        Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: [
          for (final c in _widthChoices(s))
            ChoiceChip(
              key: ValueKey('radio-width-${c.width}-${c.below ?? 'x'}'),
              label: Text(radioWidthLabel(c.width, c.below, s.kind)),
              selected: _width == c.width && (c.width <= 20 || _below == c.below),
              onSelected: !on
                  ? null
                  : (_) => setState(() {
                        _width = c.width;
                        _below = c.below;
                        _widthTouched = true;
                      }),
            ),
        ]),
        const SizedBox(height: Sp.md),
        TextField(
          key: const ValueKey('radio-power'),
          controller: _power,
          enabled: on,
          keyboardType: const TextInputType.numberWithOptions(signed: true),
          inputFormatters: ltr,
          textDirection: TextDirection.ltr,
          decoration: _dec(tl('قدرة الإرسال (dBm)'),
              hint: s.txPower == null ? radioPowerText(s) : null,
              helper: s.txMin != null && s.txMax != null ? tl('من {0} إلى {1}', [iso('${s.txMin}'), iso('${s.txMax}')]) : null),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: Sp.sm),
        InkWell(
          key: const ValueKey('radio-more'),
          onTap: () => setState(() => _more = !_more),
          borderRadius: BorderRadius.circular(R.sm),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.x6),
            child: Row(children: [
              Expanded(child: Text(scanFor ? tl('اسم الشبكة وقائمة المسح') : tl('اسم الشبكة'), style: AppType.labelBold(color: AppColors.textMid))),
              Icon(_more ? LucideIcons.chevronUp300 : LucideIcons.chevronDown300, size: 18, color: AppColors.textLow),
            ]),
          ),
        ),
        if (_more) ...[
          const SizedBox(height: Sp.x6),
          TextField(
            key: const ValueKey('radio-ssid'),
            controller: _ssid,
            enabled: on,
            textDirection: TextDirection.ltr,
            maxLength: 32,
            decoration: _dec(tl('اسم الشبكة'),
                helper: s.isAp ? tl('كلّ متّصلٍ مضبوطٍ على الاسم الحاليّ ينقطع حتى يُغيَّر عنده.') : tl('يجب أن يطابق اسم نقطة الوصول.')),
            onChanged: (_) => setState(() {}),
          ),
          if (scanFor) ...[
            const SizedBox(height: Sp.sm),
            TextField(
              key: const ValueKey('radio-scan'),
              controller: _scan,
              enabled: on,
              textDirection: TextDirection.ltr,
              decoration: _dec(tl('قائمة المسح'),
                  helper: s.kind == RadioEditKind.routerOs
                      ? tl('ما يبحث فيه الراديو ويفحصه: «default» أو مدىً مثل {0}.', [iso('5180-5825')])
                      : tl('تردّدات يبحث فيها عن نقطة الوصول، بفواصل — وفارغةٌ لكلّ التردّدات.')),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ],
      ]),
    );
  }

  Widget _changesCard(RadioEditState s) {
    final c = _compute(s);
    final plan = c.plan;
    final can = Perms.has(RadioEditScreen.permission);
    final ready = _phase == _Phase.form && plan != null && !plan.isEmpty;
    final lines = plan == null ? const <({String label, String from, String to})>[] : radioChangeLines(s, _target(s), plan);
    return SpectrumCard(
      key: const ValueKey('radio-changes'),
      title: tl('ما سيتغيّر'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (c.error != null)
          Text(c.error!, key: const ValueKey('radio-plan-error'), style: AppType.body(color: AppTone.danger.onSoft))
        else if (lines.isEmpty)
          Text(tl('لا تغيير بعد — عدّل حقلاً أعلاه.'), key: const ValueKey('radio-no-change'), style: AppType.body(color: AppColors.textMid))
        else
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(tl('{0}: {1} ← {2}', [l.label, l.from, l.to]),
                  key: ValueKey('radio-line-${l.label}'), style: AppType.bodyStrong(color: AppColors.textHi)),
            ),
        if (_error != null) ...[
          const SizedBox(height: Sp.sm),
          Text(_error!, key: const ValueKey('radio-error'), style: AppType.body(color: AppTone.danger.onSoft)),
        ],
        const SizedBox(height: Sp.md),
        if (_phase == _Phase.applying)
          Row(children: [
            SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.brand)),
            const SizedBox(width: Sp.sm),
            Expanded(child: Text(tl('يسلّح تراجع الجهاز ثمّ يطبّق…'), key: const ValueKey('radio-applying'), style: AppType.body(color: AppColors.textMid))),
          ])
        else ...[
          FilledButton.icon(
            key: const ValueKey('radio-apply'),
            onPressed: ready ? _apply : null,
            icon: Icon(can ? LucideIcons.slidersHorizontal300 : LucideIcons.lock300, size: 18),
            label: Text(tl('طبّق تجربةً')),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          ),
          const SizedBox(height: Sp.xs),
          Text(
            can ? radioTrialHint(s.kind) : tl('تعديل إعدادات الأجهزة يحتاج صلاحيّة «تعديل الأجهزة»'),
            key: ValueKey(can ? 'radio-apply-hint' : 'radio-locked'),
            style: AppType.micro(color: AppColors.textMid),
          ),
        ],
      ]),
    );
  }

  // ─────────────────────────── نافذة التجربة ───────────────────────────

  Widget _armedCard() {
    final p = _pending!;
    final left = _left;
    final live = _live;
    final settling = _phase == _Phase.settling;
    final band = _plan == null ? null : radioOnBandText(_plan!.after, live?.liveBand);
    final back = radioReturnedText(_before?.clients, live?.clients);
    Widget line(String text, bool ok, String key) => Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(ok ? LucideIcons.circleCheck300 : LucideIcons.circleAlert300, size: 16, color: (ok ? AppTone.success : AppTone.warning).onSoft),
            ),
            const SizedBox(width: Sp.x6),
            Expanded(child: Text(text, key: ValueKey(key), style: AppType.body(color: AppColors.textHi))),
          ]),
        );
    return SpectrumCard(
      key: const ValueKey('radio-armed'),
      title: _plan == null ? tl('تغييرٌ لم يُثبَّت على هذا الجهاز') : tl('التغيير مطبَّق — لم يُثبَّت'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(
          radioArmedLine(_session?.kind ?? RadioEditKind.routerOs, left),
          key: const ValueKey('radio-countdown'),
          style: AppType.bodyStrong(color: AppTone.warning.onSoft).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
        ),
        const SizedBox(height: Sp.sm),
        if (_linkDown)
          line(_restartingServices ? tl('الجهاز يطبّق الإعداد ويعيد تشغيل خدماته — يعود خلال نحو نصف دقيقة…') : tl('انقطع الاتّصال بالجهاز — يُعاد الاتّصال…'), false,
              'radio-link-down')
        else if (live == null)
          line(tl('ينتظر عودة الراديو…'), false, 'radio-waiting')
        else ...[
          if (band != null) line(band.text, band.ok, 'radio-band'),
          if (back != null) line(back.text, back.ok, 'radio-returned'),
        ],
        if (_error != null) ...[
          const SizedBox(height: Sp.x6),
          Text(_error!, key: const ValueKey('radio-error'), style: AppType.body(color: AppTone.danger.onSoft)),
        ],
        const SizedBox(height: Sp.md),
        if (settling)
          Row(children: [
            SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.brand)),
            const SizedBox(width: Sp.sm),
            Expanded(child: Text(_settling ?? '', key: const ValueKey('radio-settling'), style: AppType.body(color: AppColors.textMid))),
          ])
        else ...[
          FilledButton.icon(
            key: const ValueKey('radio-confirm'),
            onPressed: _linkDown || live == null ? null : _confirm,
            icon: const Icon(LucideIcons.check300, size: 18),
            label: Text(tl('ثبّت التغيير')),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          ),
          const SizedBox(height: Sp.sm),
          OutlinedButton.icon(
            key: const ValueKey('radio-revert'),
            onPressed: _linkDown || (p.undo.isEmpty && _session?.kind == RadioEditKind.routerOs) ? null : _revert,
            icon: const Icon(LucideIcons.undo2300, size: 18),
            label: Text(tl('أرجِع الإعداد السابق الآن')),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
          ),
          const SizedBox(height: Sp.xs),
          Text(radioKeepOpenText(_session?.kind ?? RadioEditKind.routerOs), style: AppType.micro(color: AppColors.textLow)),
        ],
      ]),
    );
  }
}

class _NowCard extends StatelessWidget {
  const _NowCard({required this.device, required this.state});
  final NetworkDevice device;
  final RadioEditState state;

  @override
  Widget build(BuildContext context) {
    final s = state;
    // التسمية والقيمة قطعتان: قيمةٌ طويلة (قائمة مسح، اسم شبكة) تنزل كاملةً لسطرٍ تالٍ ولا تسحق تسميتها
    Widget row(String label, String value, String key) => Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: Sp.sm, runSpacing: 2, children: [
            Text(label, style: AppType.body(color: AppColors.textMid)),
            Text(value, key: ValueKey(key), style: AppType.body(color: AppColors.textHi)),
          ]),
        );
    return SpectrumCard(
      key: const ValueKey('radio-now'),
      title: device.name,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(radioNowLine(s),
            key: const ValueKey('radio-now-band'),
            style: AppType.rowValue(color: AppColors.textHi).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        if (s.isAp) ...[
          const SizedBox(height: 3),
          Text(radioClientsText(s.clients),
              key: const ValueKey('radio-now-clients'), style: AppType.body(color: (s.clients ?? 0) > 0 ? AppTone.warning.onSoft : AppColors.textMid)),
        ],
        row(tl('قدرة الإرسال'), radioPowerText(s), 'radio-now-power'),
        if (s.ssid.isNotEmpty) row(tl('اسم الشبكة'), iso(s.ssid), 'radio-now-ssid'),
        if (s.scanList.isNotEmpty) row(tl('قائمة المسح'), iso(s.scanList), 'radio-now-scan'),
      ]),
    );
  }
}

class _OutcomeCard extends StatelessWidget {
  const _OutcomeCard({required this.outcome, required this.onAgain});
  final _Outcome outcome;
  final VoidCallback onAgain;

  @override
  Widget build(BuildContext context) => SpectrumCard(
        key: const ValueKey('radio-outcome'),
        title: tl('النتيجة'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(outcome.title, key: const ValueKey('radio-outcome-title'), style: AppType.bodyStrong(color: outcome.tone.onSoft)),
          const SizedBox(height: 3),
          Text(outcome.detail, key: const ValueKey('radio-outcome-detail'), style: AppType.body(color: AppColors.textMid)),
          const SizedBox(height: Sp.md),
          OutlinedButton.icon(
            key: const ValueKey('radio-again'),
            onPressed: onAgain,
            icon: const Icon(LucideIcons.refreshCw300, size: 18),
            label: Text(tl('اقرأ الجهاز من جديد')),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
          ),
        ]),
      );
}
