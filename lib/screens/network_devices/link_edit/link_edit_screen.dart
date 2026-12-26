import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/device_caps.dart';
import '../../../api/device_changes_api.dart';
import '../../../api/link_edit_runner.dart';
import '../../../api/network_devices_api.dart';
import '../../../api/radio_edit_session.dart';
import '../../../core/i18n/tl.dart';
import '../../../core/util/arabic_text.dart' show latinDigits;
import '../../../core/util/bidi.dart';
import '../../../core/util/error_text.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/fit_line.dart';
import '../../../models/link_edit.dart';
import '../../../models/network_device.dart';
import '../../../models/radio_edit.dart';
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../widgets/list_kit.dart' show ListSearchField;
import '../radio_edit/device_changes_screen.dart';
import '../radio_edit/radio_edit_text.dart';
import '../spectrum/spectrum_widgets.dart';
import 'link_edit_text.dart';

/// «الوصلة بطرفيها» (٢٦ ديسمبر — من خطّة المرحلة الثالثة: «اللنك بطرفيه، البعيد أوّلاً»؛ المالك: «لا كلها ب ٢٢٢»): تغييرٌ يلزمه
/// طرفا الوصلة معاً — اسم الشبكة، عرض القناة، أو تردّدٌ خارج قائمة مسح المحطّة.
///
/// الوكيل يختار الطرف الآخر من أجهزته، فيُقرأ الطرفان ويُتحقَّق أنّهما وصلةٌ واحدةٌ قائمة، ثمّ يُغيَّر **البعيد أوّلاً** (الذي يُوصَل
/// عبر الوصلة) فالقريب، وتُنتظر الوصلة بالإعداد الجديد، فيُثبَّت الطرفان ([LinkEditRunner]). كلّ طرفٍ يسلّح تراجعه على نفسه قبل أن
/// يتغيّر — فكلّ ما سوى الطريق السليم ينتهي بالطرفين على إعدادهما السابق.
///
/// السجلّ: سطرٌ لكلّ طرف قبل لمس أيٍّ منهما (نوعه «link»). القدرتان `link:routeros` و`link:airos6` مغلقتان بالخادم حتى تنجح
/// تجربتها على وصلةٍ حقيقيّة — وما لم تُفتح لا يظهر مدخل الشاشة.
class LinkEditScreen extends StatefulWidget {
  const LinkEditScreen({super.key, required this.device});

  final NetworkDevice device;

  static const permission = 'devices.configure';

  /// قدرة الوصلة لمحرّك جهاز: `link:routeros` · `link:airos6`؛ null لما لا يُعدَّل راديوه من هنا.
  static String? capOf(NetworkDevice d) => switch (d.brand.toLowerCase()) {
        'mikrotik' => 'link:routeros',
        'ubnt' => 'link:airos6',
        _ => null,
      };

  /// طرف وصلةٍ يُعدَّل من هنا: جهازٌ سُجّل «لنك»، ببيانات دخول، ويُعدَّل راديوه.
  static bool supports(NetworkDevice d) => d.type == 'link' && usable(d);

  /// جهازٌ يصلح طرفاً (الطرف الآخر قد يكون مسجَّلاً سكتراً أو غيره): يُعدَّل راديوه، وبيانات دخوله محفوظة.
  static bool usable(NetworkDevice d) => d.hasCredentials && capOf(d) != null && RadioEditSessions.supports(d);

  /// هل يُعرض مدخلها لهذا الجهاز؟ جهازٌ يُدعم **و**قدرةُ محرّكه فتحها الخادم لهذا الحساب.
  static bool available(NetworkDevice d) => supports(d) && DeviceCaps.has(capOf(d)!);

  /// أجهزة الحساب — منها يُختار الطرف الآخر. تُستبدل في الاختبار.
  @visibleForTesting
  static Future<List<NetworkDevice>> Function() devices = _devices;

  @visibleForTesting
  static void resetForTest() => devices = _devices;

  static Future<List<NetworkDevice>> _devices() => NetworkDevicesApi.recentList();

  @override
  State<LinkEditScreen> createState() => _LinkEditScreenState();
}

enum _Phase { pick, reading, form, running, done }

class _LinkEditScreenState extends State<LinkEditScreen> {
  _Phase _phase = _Phase.pick;

  // اختيار الطرف الآخر
  List<NetworkDevice>? _peers;
  String? _peersError;
  final _peerSearch = TextEditingController();
  NetworkDevice? _peer;

  // الطرفان كما قُرئا: هذا الجهاز، والطرف الآخر
  RadioEditSession? _mine, _theirs;
  RadioEditState? _mineSt, _theirsSt;
  String? _readError;

  /// بعد التنفيذ: هل انتهت قراءة الطرفين من جديد؟ (ما عُرض قبله صار قديماً — لا يُعرض حالاً)
  bool _reread = false;

  /// الطرف البعيد (يُغيَّر أوّلاً) هو الطرف الآخر؟ وإلّا فهو هذا الجهاز.
  bool _farIsPeer = true;

  // التغيير
  final _freq = TextEditingController();
  final _ssid = TextEditingController();
  int? _width;
  int? _below;
  bool _widthTouched = false;
  String? _error;

  // التنفيذ
  LinkStage? _stage;
  final _passed = <LinkStage>[];
  ({String title, String detail, AppTone tone})? _outcome;

  @override
  void initState() {
    super.initState();
    _loadPeers();
  }

  @override
  void dispose() {
    unawaited(_mine?.close());
    unawaited(_theirs?.close());
    _peerSearch.dispose();
    _freq.dispose();
    _ssid.dispose();
    super.dispose();
  }

  String _errorText(Object e, String fallback) {
    if (e is RadioEditException) return e.message;
    if (e is DeviceChangeRefused) return e.message;
    return humanError(e, fallback: fallback);
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));

  Future<void> _loadPeers() async {
    setState(() => _peersError = null);
    try {
      final all = await LinkEditScreen.devices();
      if (!mounted) return;
      // ما يصلح طرفاً آخر: جهازٌ غير هذا، يُعدَّل راديوه، وقدرة محرّكه مفتوحة. اللنكات أوّلاً ثمّ بالاسم.
      final list = [
        for (final d in all)
          if (d.id != widget.device.id && LinkEditScreen.usable(d) && DeviceCaps.has(LinkEditScreen.capOf(d)!)) d,
      ]..sort((a, b) {
          final la = a.type == 'link' ? 0 : 1, lb = b.type == 'link' ? 0 : 1;
          return la != lb ? la - lb : a.name.compareTo(b.name);
        });
      setState(() => _peers = list);
    } catch (e) {
      if (mounted) setState(() => _peersError = _errorText(e, tl('تعذّرت قراءة أجهزتك')));
    }
  }

  // ─────────────────────────── قراءة الطرفين ───────────────────────────

  Future<void> _read(NetworkDevice peer) async {
    setState(() {
      _peer = peer;
      _phase = _Phase.reading;
      _readError = null;
      _error = null;
      _outcome = null;
      _stage = null;
      _passed.clear();
    });
    try {
      await _mine?.close();
      await _theirs?.close();
      _mine = _theirs = null;
      final a = await RadioEditSessions.open(widget.device);
      _mine = a;
      final b = await RadioEditSessions.open(peer);
      _theirs = b;
      final sa = await a.read(), sb = await b.read();
      if (!mounted) return;
      final ap = sa.isAp ? sa : sb, sta = sa.isAp ? sb : sa;
      LinkEditPlanner.check(ap, sta);
      setState(() {
        _mineSt = sa;
        _theirsSt = sb;
        // الافتراض: المحطّة هي البعيدة (تُدار غالباً عبر وصلتها)
        _farIsPeer = !sb.isAp;
        _freq.text = '${ap.freqMhz ?? ''}';
        _ssid.text = ap.ssid;
        _width = ap.widthMhz;
        _below = (ap.widthMhz ?? 0) > 20 ? (ap.blocksBelow ?? 0) : 0;
        _widthTouched = false;
        _phase = _Phase.form;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _readError = _errorText(e, tl('تعذّرت قراءة طرفَي الوصلة'));
        _phase = _Phase.pick;
      });
    }
  }

  RadioEditState get _ap => _mineSt!.isAp ? _mineSt! : _theirsSt!;
  RadioEditState get _sta => _mineSt!.isAp ? _theirsSt! : _mineSt!;
  NetworkDevice get _farDevice => _farIsPeer ? _peer! : widget.device;
  NetworkDevice get _nearDevice => _farIsPeer ? widget.device : _peer!;
  RadioEditState get _farSt => _farIsPeer ? _theirsSt! : _mineSt!;
  RadioEditState get _nearSt => _farIsPeer ? _mineSt! : _theirsSt!;
  RadioEditSession get _farSession => _farIsPeer ? _theirs! : _mine!;
  RadioEditSession get _nearSession => _farIsPeer ? _mine! : _theirs!;

  LinkTarget get _target => linkTargetFrom(ap: _ap, freqText: latinDigits(_freq.text), width: _width, below: _below, widthTouched: _widthTouched, ssid: _ssid.text);

  ({LinkPlan? plan, String? error}) _compute() {
    final t = _target;
    if (t.isEmpty) return (plan: null, error: null);
    try {
      return (plan: LinkEditPlanner.plan(_ap, _sta, t), error: null);
    } on RadioEditException catch (e) {
      return (plan: null, error: e.message);
    }
  }

  // ─────────────────────────── التنفيذ ───────────────────────────

  void _onStage(LinkStage s) {
    if (!mounted) return;
    setState(() {
      if (_stage != null) _passed.add(_stage!);
      _stage = s;
    });
  }

  Future<void> _apply() async {
    if (_phase != _Phase.form) return;
    if (!Perms.has(LinkEditScreen.permission)) {
      _snack(tl('تعديل إعدادات الأجهزة يحتاج صلاحيّة «تعديل الأجهزة»'));
      return;
    }
    final plan = _compute().plan;
    if (plan == null) return;
    final farIsAp = _farSt.isAp;
    final farPlan = farIsAp ? plan.ap : plan.sta, nearPlan = farIsAp ? plan.sta : plan.ap;
    final farDev = _farDevice, nearDev = _nearDevice;
    final far = iso(farDev.name), near = iso(nearDev.name);
    final runner = LinkEditRunner(far: _farSession, near: _nearSession, farNow: _farSt, nearNow: _nearSt, farPlan: farPlan, nearPlan: nearPlan, onStage: _onStage);
    final ok = await showConfirmSheet(
      context,
      title: tl('تطبيق التغيير على الطرفين'),
      message: linkConfirmText(far: far, near: near, farPlan: farPlan, nearPlan: nearPlan, farUndo: runner.farUndoAfter),
      confirmLabel: tl('طبّق'),
      icon: LucideIcons.arrowLeftRight300,
      tone: AppTone.warning,
    );
    if (ok != true || !mounted || _phase != _Phase.form) return;
    setState(() {
      _phase = _Phase.running;
      _error = null;
      _stage = null;
      _passed.clear();
    });
    // السجلّ: سطرٌ لكلّ طرف **قبل** لمس أيٍّ منهما — رفض أحدهما يوقف العمليّة والآخر لم يُمسّ
    int? jf;
    final int jn;
    try {
      jf = await DeviceChangesApi.start(farDev.id, plan: farPlan, undoSeconds: runner.farUndoAfter.inSeconds, kind: 'link');
      jn = await DeviceChangesApi.start(nearDev.id, plan: nearPlan, undoSeconds: runner.nearUndoAfter.inSeconds, kind: 'link');
    } catch (e) {
      if (jf != null) unawaited(DeviceChangesApi.finish(jf, DeviceChangesApi.failed, note: 'the other end was not journaled — nothing was changed'));
      if (!mounted) return;
      setState(() {
        _phase = _Phase.form;
        _error = _errorText(e, tl('تعذّر تسجيل العمليّة — لم يُغيَّر شيء على الطرفين'));
      });
      return;
    }
    LinkOutcome out;
    try {
      out = await runner.run();
    } catch (e) {
      // غير متوقَّع: لا يُعرف ما تمّ — كلّ طرفٍ مسلَّح يرجع وحده
      out = LinkOutcome(LinkEnding.unknown, far: DeviceChangesApi.lost, near: DeviceChangesApi.lost, note: '$e');
    }
    unawaited(DeviceChangesApi.finish(jf, out.far, note: out.note));
    unawaited(DeviceChangesApi.finish(jn, out.near, note: out.note));
    if (!mounted) return;
    setState(() {
      _phase = _Phase.done;
      _outcome = linkOutcomeText(out, far: far, near: near);
      // ما قُرئ قبل التغيير صار قديماً: لا يُعرض حالاً للطرفين حتى يُقرآ من جديد
      _mineSt = _theirsSt = null;
      _reread = false;
    });
    unawaited(_rereadEnds());
  }

  /// حال الطرفين بعد التنفيذ، من الجهازين أنفسهما. طرفٌ لم يُقرأ يُقال أنّه لم يُقرأ.
  Future<void> _rereadEnds() async {
    Future<RadioEditState?> read(RadioEditSession? s) async {
      if (s == null) return null;
      try {
        return await s.read();
      } catch (_) {
        try {
          if (await s.reconnect()) return await s.read();
        } catch (_) {}
        return null;
      }
    }

    final a = await read(_mine), b = await read(_theirs);
    if (!mounted || _phase != _Phase.done) return;
    setState(() {
      _mineSt = a;
      _theirsSt = b;
      _reread = true;
    });
  }

  // ─────────────────────────── العرض ───────────────────────────

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _phase != _Phase.running,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _snack(tl('العمليّة جارية — انتظر انتهاءها. إن أُغلق التطبيق يرجع الطرفان وحدهما لإعدادهما السابق.'));
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(
          title: FitTitle(tl('الوصلة بطرفيها')),
          backgroundColor: AppColors.appBar,
          foregroundColor: AppColors.textHi,
          actions: [
            IconButton(
              key: const ValueKey('link-history'),
              tooltip: tl('سجلّ التعديلات'),
              onPressed: _phase == _Phase.running ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DeviceChangesScreen(device: widget.device))),
              icon: const Icon(LucideIcons.history300, size: 20),
            ),
          ],
        ),
        body: LayoutBuilder(builder: (context, box) {
          final side = math.max(Sp.md, (box.maxWidth - kSpectrumMaxWidth) / 2);
          return ListView(
            padding: EdgeInsets.fromLTRB(side, Sp.md, side, Inset.route(context)),
            children: [
              _peerCard(),
              if (_phase.index >= _Phase.form.index && _peer != null) ...[
                const SizedBox(height: Sp.md),
                _endsCard(),
                if (_phase == _Phase.form) ...[const SizedBox(height: Sp.md), _formCard()],
                if (_phase == _Phase.running) ...[const SizedBox(height: Sp.md), _runningCard()],
                if (_phase == _Phase.done && _outcome != null) ...[const SizedBox(height: Sp.md), _outcomeCard()],
              ],
            ],
          );
        }),
      ),
    );
  }

  Widget _note(String text, AppTone tone, {Key? key}) => Container(
        key: key,
        width: double.infinity,
        padding: const EdgeInsets.all(Sp.sm),
        decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.sm), border: Border.all(color: tone.softBorder)),
        child: Text(text, style: AppType.body(color: tone.onSoft)),
      );

  // ── الطرف الآخر

  Widget _peerCard() {
    final picking = _phase == _Phase.pick;
    final peer = _peer;
    return SpectrumCard(
      key: const ValueKey('link-peer-card'),
      title: tl('الطرف الآخر للوصلة'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (!picking && peer != null) ...[
          Text(iso(peer.name), key: const ValueKey('link-peer-name'), style: AppType.bodyBold()),
          if (_phase == _Phase.reading) ...[
            const SizedBox(height: Sp.sm),
            Row(children: [
              SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brand)),
              const SizedBox(width: Sp.sm),
              Expanded(child: Text(tl('يُقرأ الطرفان…'), key: const ValueKey('link-reading'), style: AppType.body(color: AppColors.textMid))),
            ]),
          ],
          if (_phase == _Phase.form || _phase == _Phase.done)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const ValueKey('link-peer-change'),
                onPressed: () => setState(() {
                  _phase = _Phase.pick;
                  _outcome = null;
                  _readError = null;
                }),
                child: Text(tl('اختر طرفاً آخر')),
              ),
            ),
        ] else ...[
          Text(tl('اختر من أجهزتك الجهاز الذي على الطرف الآخر من هذه الوصلة — يُقرأ الطرفان ويُتحقَّق أنّهما وصلةٌ واحدة قبل أيّ تغيير.'),
              style: AppType.body(color: AppColors.textMid)),
          if (_readError != null) ...[
            const SizedBox(height: Sp.sm),
            _note(_readError!, AppTone.danger, key: const ValueKey('link-read-error')),
          ],
          const SizedBox(height: Sp.sm),
          ..._peerList(),
        ],
      ]),
    );
  }

  List<Widget> _peerList() {
    final peers = _peers;
    if (_peersError != null) {
      return [
        _note(_peersError!, AppTone.danger, key: const ValueKey('link-peers-error')),
        const SizedBox(height: Sp.sm),
        OutlinedButton.icon(
          key: const ValueKey('link-peers-retry'),
          onPressed: _loadPeers,
          icon: const Icon(LucideIcons.refreshCw300, size: 18),
          label: Text(tl('أعد المحاولة')),
        ),
      ];
    }
    if (peers == null) {
      return [
        Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.brand))),
      ];
    }
    if (peers.isEmpty) {
      return [
        Text(tl('لا جهاز آخر في أجهزتك يُعدَّل راديوه من هنا — أضف الطرف الآخر ببيانات دخوله أوّلاً.'), key: const ValueKey('link-no-peers'), style: AppType.body(color: AppColors.textMid)),
      ];
    }
    final q = _peerSearch.text.trim().toLowerCase();
    final shown = [
      for (final d in peers)
        if (q.isEmpty || d.name.toLowerCase().contains(q) || d.ip.contains(q)) d,
    ];
    return [
      if (peers.length > 6) ...[
        ListSearchField(key: const ValueKey('link-peer-search'), controller: _peerSearch, hint: tl('اسم الجهاز أو عنوانه'), onChanged: (_) => setState(() {})),
        const SizedBox(height: Sp.sm),
      ],
      if (shown.isEmpty) Text(tl('لا جهاز يطابق البحث.'), style: AppType.body(color: AppColors.textMid)),
      for (final d in shown.take(40))
        InkWell(
          key: ValueKey('link-peer-${d.id}'),
          onTap: () => _read(d),
          borderRadius: BorderRadius.circular(R.sm),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.sm),
            child: Row(children: [
              Icon(d.type == 'link' ? LucideIcons.arrowLeftRight300 : LucideIcons.radioTower300, size: 18, color: AppColors.brand),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(iso(d.name), style: AppType.bodyBold()),
                  Text(d.ip, textDirection: TextDirection.ltr, style: AppType.micro(color: AppColors.textMid)),
                ]),
              ),
              Icon(LucideIcons.chevronLeft300, size: 16, color: AppColors.textLow),
            ]),
          ),
        ),
    ];
  }

  // ── الطرفان

  Widget _endLine(String label, String value) => Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Wrap(spacing: Sp.x6, children: [
          Text('$label:', style: AppType.micro(color: AppColors.textMid)),
          Text(value, style: AppType.micro(color: AppColors.textHi)),
        ]),
      );

  Widget _end(NetworkDevice d, RadioEditState? s, {required bool far}) {
    if (s == null) {
      // بعد التنفيذ: الطرف يُقرأ من جديد، أو لم يُقرأ
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(iso(d.name), style: AppType.bodyBold()),
        Text(_reread ? tl('لم يُقرأ بعد التغيير — افتح صفحته أو أعد القراءة.') : tl('يُقرأ من جديد…'), style: AppType.micro(color: _reread ? AppTone.warning.onSoft : AppColors.textMid)),
      ]);
    }
    final b = s.band;
    // خارج الاستيفاء: مفتاح الترجمة يُلتقط من النصّ الصريح وحده
    final first = tl('يُغيَّر أوّلاً');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Wrap(spacing: Sp.x6, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(iso(d.name), style: AppType.bodyBold()),
        Text(far ? '· ${linkRoleText(s.isAp)} · $first' : '· ${linkRoleText(s.isAp)}', style: AppType.micro(color: AppColors.textMid)),
      ]),
      _endLine(tl('القناة'), b == null ? tl('لم تُقرأ') : iso('${b.controlMhz} / ${b.widthMhz}')),
      _endLine(tl('اسم الشبكة'), iso(s.ssid)),
      if (!s.isAp) _endLine(tl('قائمة المسح'), s.scanList.trim().isEmpty ? tl('كلّ التردّدات') : iso(softBreakList(s.scanList))),
    ]);
  }

  Widget _farChoice({required bool peer}) {
    final d = peer ? _peer! : widget.device;
    final selected = _farIsPeer == peer;
    final on = _phase == _Phase.form;
    return InkWell(
      key: ValueKey('link-far-${peer ? 'peer' : 'mine'}'),
      onTap: on ? () => setState(() => _farIsPeer = peer) : null,
      borderRadius: BorderRadius.circular(R.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Sp.x6),
        child: Row(children: [
          Icon(selected ? LucideIcons.circleCheck300 : LucideIcons.circle300, size: 18, color: selected ? AppColors.brand : AppColors.textLow),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(iso(d.name), style: AppType.body(color: on ? AppColors.textHi : AppColors.textMid))),
        ]),
      ),
    );
  }

  Widget _endsCard() {
    final done = _phase == _Phase.done;
    return SpectrumCard(
      key: const ValueKey('link-ends'),
      // والتنفيذ جارٍ: ما يُعرض هو حال الطرفين **قبله** — يُسمّى باسمه
      title: _phase == _Phase.running ? tl('الطرفان قبل التغيير') : tl('الطرفان الآن'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        _end(widget.device, _mineSt, far: !done && !_farIsPeer),
        const SizedBox(height: Sp.sm),
        _end(_peer!, _theirsSt, far: !done && _farIsPeer),
        if (!done) ...[
          const SizedBox(height: Sp.md),
          Text(tl('الطرف الذي تصله عبر الوصلة نفسها (يُغيَّر أوّلاً)'), style: AppType.label(color: AppColors.textMid)),
          _farChoice(peer: true),
          _farChoice(peer: false),
        ],
      ]),
    );
  }

  // ── التغيير

  InputDecoration _dec(String label) => InputDecoration(
        labelText: label,
        isDense: true,
        filled: true,
        fillColor: AppColors.surfaceInput,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(R.sm), borderSide: BorderSide(color: AppColors.border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.sm), borderSide: BorderSide(color: AppColors.border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.sm), borderSide: BorderSide(color: AppColors.brand, width: 1.5)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      );

  Widget _formCard() {
    final c = _compute();
    final plan = c.plan;
    return SpectrumCard(
      key: const ValueKey('link-form'),
      title: tl('التغيير'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        TextField(
          key: const ValueKey('link-freq'),
          controller: _freq,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩]'))],
          textDirection: TextDirection.ltr,
          decoration: _dec(tl('التردّد (MHz)')),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: Sp.md),
        Text(tl('عرض القناة'), style: AppType.label(color: AppColors.textMid)),
        const SizedBox(height: Sp.x6),
        Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: [
          for (final w in linkWidthChoices(_ap))
            ChoiceChip(
              key: ValueKey('link-width-${w.width}-${w.below}'),
              label: Text(radioWidthLabel(w.width, w.below, _ap.kind)),
              selected: _width == w.width && (w.width <= 20 || _below == w.below),
              onSelected: (_) => setState(() {
                _width = w.width;
                _below = w.below;
                _widthTouched = true;
              }),
            ),
        ]),
        const SizedBox(height: Sp.md),
        TextField(
          key: const ValueKey('link-ssid'),
          controller: _ssid,
          textDirection: TextDirection.ltr,
          autocorrect: false,
          enableSuggestions: false,
          decoration: _dec(tl('اسم الشبكة')),
          onChanged: (_) => setState(() {}),
        ),
        if (c.error != null) ...[const SizedBox(height: Sp.md), _note(c.error!, AppTone.warning, key: const ValueKey('link-plan-error'))],
        if (plan != null) ...[
          const SizedBox(height: Sp.md),
          Container(
            key: const ValueKey('link-plan'),
            padding: const EdgeInsets.all(Sp.sm),
            decoration: BoxDecoration(color: AppColors.surfaceInput, borderRadius: BorderRadius.circular(R.sm)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              for (final (i, e) in [(_farDevice, _farSt.isAp ? plan.ap : plan.sta), (_nearDevice, _nearSt.isAp ? plan.ap : plan.sta)].indexed) ...[
                if (i > 0) const SizedBox(height: Sp.sm),
                Text(i == 0 ? tl('{0} (يُغيَّر أوّلاً)', [iso(e.$1.name)]) : iso(e.$1.name), style: AppType.microBold(color: AppColors.textMid)),
                for (final l in linkPlanLines(e.$2)) Text(l, style: AppType.body(color: AppColors.textHi)),
              ],
            ]),
          ),
        ],
        if (_error != null) ...[const SizedBox(height: Sp.md), _note(_error!, AppTone.danger, key: const ValueKey('link-error'))],
        const SizedBox(height: Sp.md),
        FilledButton.icon(
          key: const ValueKey('link-apply'),
          onPressed: plan == null ? null : _apply,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: const Icon(LucideIcons.arrowLeftRight300, size: 18),
          label: Text(tl('طبّق على الطرفين')),
        ),
      ]),
    );
  }

  // ── التنفيذ والمآل

  Widget _stageRow(LinkStage s, {required bool done}) => Padding(
        padding: const EdgeInsets.only(bottom: Sp.x6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 18,
            height: 18,
            child: done ? Icon(LucideIcons.check300, size: 16, color: AppColors.brand) : CircularProgressIndicator(strokeWidth: 2, color: AppColors.brand),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(linkStageText(s, far: iso(_farDevice.name), near: iso(_nearDevice.name)), style: AppType.body(color: done ? AppColors.textMid : AppColors.textHi))),
        ]),
      );

  Widget _runningCard() => SpectrumCard(
        key: const ValueKey('link-running'),
        title: tl('التنفيذ'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          for (final s in _passed) _stageRow(s, done: true),
          if (_stage != null) _stageRow(_stage!, done: false) else Text(tl('تُسجَّل العمليّة…'), style: AppType.body(color: AppColors.textMid)),
          const SizedBox(height: Sp.sm),
          Text(tl('أبقِ الشاشة مفتوحة. كلّ طرفٍ مسلَّحٌ تراجعُه على نفسه: إن انقطع شيء يرجع الطرفان وحدهما لإعدادهما السابق.'), style: AppType.micro(color: AppColors.textMid)),
        ]),
      );

  Widget _outcomeCard() {
    final o = _outcome!;
    return SpectrumCard(
      key: const ValueKey('link-outcome'),
      title: tl('النتيجة'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(o.title, key: const ValueKey('link-outcome-title'), style: AppType.bodyStrong(color: o.tone.onSoft)),
        const SizedBox(height: 3),
        Text(o.detail, key: const ValueKey('link-outcome-detail'), style: AppType.body(color: AppColors.textMid)),
        const SizedBox(height: Sp.md),
        OutlinedButton.icon(
          key: const ValueKey('link-again'),
          onPressed: () => _read(_peer!),
          icon: const Icon(LucideIcons.refreshCw300, size: 18),
          label: Text(tl('اقرأ الطرفين من جديد')),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
        ),
      ]),
    );
  }
}
