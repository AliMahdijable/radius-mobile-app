import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/field_team_api.dart' show FieldOpenTask, FieldOpenTasks, FieldTeamCompanies, FieldTeamState;
import '../../core/util/bidi.dart';
import '../../core/util/clipboard_helper.dart';
import '../../core/util/format.dart';
import '../../core/util/server_time.dart';
import '../../models/merged_company.dart';
import '../../models/subscriber.dart';
import '../../services/connection_alerts.dart';
import '../../services/merged_mode.dart';
import '../../services/subscribers_check.dart';
import '../../services/agent_net_presence.dart';
import '../../services/vpn_now.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/company_tag.dart';
import 'subscriber_detail_screen.dart';
import '../field_team/field_check_send.dart';
import '../field_team/field_row_gate.dart';
import '../field_team/field_task_screen.dart' show FieldTaskScreen;
import '../field_team/field_team_widgets.dart' show fieldLockedTap;
import 'widgets/subs_metric_strip.dart';
import 'widgets/device_chip_micro.dart';
import '../../services/merged_text.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الفحص العامّ» للمشتركين (٨ نوفمبر — المالك: «أ» و«تره فحص المشتركين ثكيل كلش… مو مثل مايعرضون الاشارات وسرعته بكارت
/// المشتركين»، ثمّ مع صورة الصفحة: «يحتاجلها ترتيب اكثر واظهار معلومات ال ccq كذلك وتصميم افضل»): تقريرٌ فوريّ من قراءات
/// الكارتات نفسها، والموجة تعيد القديم وحده في الخلفيّة (التقرير يتحدّث معها)؛ عبر الـVPN من فحص الخادم الأخير (يُعاد إن قدُم).
///
/// الترتيب: بطاقة ملخّص — شريط الفحص نفسه (١٠ نوفمبر — المالك: «شنو علاقة العداد بالعدد مفروض العداد يمثل الفحص»): جارٍ
/// «يفحص… 12 من 30» ثمّ «انتهى الفحص — 113 مشترك» بوقته، لا «قُرئ 58 من 113» عالقاً — ثمّ أقسامٌ تُفتح بالضغط: «بمشكلة»
/// (مجموعاتٍ بنوعها، الأسوأ أوّلاً) · «سليم» (الأقرب للحدّ أوّلاً) · «جهازه ما ردّ» (متّصلٌ بلا قراءة، وسببه)، وتحتها حبّاتٌ
/// رماديّة لمن لا يُقرأ أصلاً: «غير متّصل الآن» (ليس عطلاً) · «بلا مقاييس» · «لم يُفحص (بعد)» ([SubsCheckCat]). وكلّ مشتركٍ
/// بمقاييسه كلّها كالكارت: الإشارة وCCQ والكيبل (أو ضوء الفايبر وحرارته) — المشكلة حمراء، والقريب من الحدّ برتقاليّ. المشكلة
/// بحدود «تنبيه المشترك» ([SubscribersCheck]). الضغط على مشترك يفتح نافذته؛ و«نسخ التقرير» بالأقسام نفسها.
class SubscribersCheckScreen extends StatefulWidget {
  const SubscribersCheckScreen({
    super.key,
    required this.subscribers,
    required this.viaVpn,
    this.wave,
    this.onRefreshStale,
    this.onForceAll,
    this.big = false,
    this.companies,
    this.openCompany,
    this.vpnAllowed = true,
  });

  /// «كل الشركات» (٨ نوفمبر — المالك: «مايعرض مثل الاجهزه مشتركين كل شركه ونتيجه فحوصاتهم… ايرث لنك رابطلها vpn والسوبرنت
  /// تشتغل لوكل»): شركات القائمة بترتيبها — كلٌّ بطريقها كـ«الفحص الشامل»: المفتوحة [openCompany] من شبكتك (ما لم يكن [viaVpn])،
  /// وغيرها بفحص الخادم عبر VPN شركتها، وبلا طريقٍ تُسمّى. null خارج الوضع.
  final List<MergedCompany>? companies;
  final String? openCompany;

  /// الفحص عبر VPN مفعّلٌ للموظّف (صاحب الحساب دائماً).
  final bool vpnAllowed;

  /// القائمة الحيّة (المحمّلة) من شاشة المشتركين.
  final List<Subscriber> Function() subscribers;
  final bool viaVpn;

  /// موجة الهاتف (على الشبكة): جاريةٌ أم انتهت، وكم فُحص من كم، ومن تشمل — شريط الفحص يعدّها هي.
  final ValueListenable<SubsWave>? wave;

  /// على الشبكة: الموجة للقديم وحده (خفيفة) — تُنادى عند الفتح وبـ«تحديث».
  final VoidCallback? onRefreshStale;

  /// على الشبكة: إعادة فحص الكلّ (ثقيلة، بطلبٍ صريح).
  final VoidCallback? onForceAll;

  /// حسابٌ كبير: الصفوف المحمّلة وحدها.
  final bool big;

  @override
  State<SubscribersCheckScreen> createState() => _SubscribersCheckScreenState();
}

/// سطر شركةٍ في بطاقة «الشركات» — والتقرير المنسوخ بكلماته؛ [at] وقت ما يقوله (عمر قراءاتها — المراجعة F15)،
/// و[phone] كم من متّصليها قُرئ من الهاتف (المراجعة R3).
typedef _CompanyLine = ({MergedCompany co, int bad, IconData icon, AppTone tone, String text, DateTime? at, int phone});

/// رأس مجموعةٍ في قسم «بمشكلة».
class _Group {
  const _Group(this.kind, this.count);
  final ConnectionProblemKind kind;
  final int count;
}

class _SubscribersCheckScreenState extends State<SubscribersCheckScreen> {
  SubsCheckCat _seg = SubsCheckCat.problems;
  ConnectionProblemKind? _kind;

  /// «منذ دقيقتين» يبقى صادقاً والشاشة مفتوحة.
  Timer? _clock;

  /// «كل الشركات»: شركةٌ مختارة من بطاقة «الشركات» ⇒ مشتركوها وحدهم (والضغط ثانيةً يعيد الكلّ).
  String? _company;

  /// الفحوص المتروكة عند الفتح ([VpnNowJob.stops]) — «توقّف الفحص» لما تُرك والشاشة مفتوحة وحده (المراجعة R2).
  late final int _stopsAtOpen;

  /// «مهامّ الفحص» (٩ ديسمبر): مهامّ الصيانة المفتوحة بمفتاح المشترك — شارة «بالصيانة» بصفّ المشكلة، وإلّا «أرسل للصيانة».
  Map<String, FieldOpenTask>? _fieldOpen;

  bool get _merged => (widget.companies ?? const []).isNotEmpty;

  /// الشركة المفتوحة تُقرأ من شبكتك (الموجة) ما لم يكن الفحص عبر الـVPN.
  bool _isLocal(String key) => !widget.viaVpn && key == widget.openCompany;

  /// شركاتٌ تُفحص عبر VPN شركتها (بطلبٍ موجَّه بمفتاحها) — وآخرها المفتوحة نفسها تكملةً لموجة الهاتف: مشتركو الفايبر (ONU بلا
  /// عنوانٍ يصله الموبايل) ضوؤهم من الأولت يقرؤه الخادم عبر نفق الشركة (صورة المالك ٨ نوفمبر: «قُرئ 0 من 80» وأولته «ONU 80/101»).
  /// فشل تكملتها لا يُسمّى (طريقها شبكتك).
  List<VpnMergedCompany> get _vpnCompanies {
    final cs = widget.companies ?? const <MergedCompany>[];
    return [
      for (final c in cs)
        if (!_isLocal(c.key)) (key: c.key, name: c.name),
      for (final c in cs)
        if (_isLocal(c.key)) (key: c.key, name: c.name),
    ];
  }

  /// (النوع، اسم الشريحة، عنوان المجموعة، الأيقونة)
  static List<(ConnectionProblemKind, String, String, IconData)> get _kinds => _kindsTl.value;
  static final _kindsTl = TlMemo(() => [
    (ConnectionProblemKind.cable, tl('الكيبل'), tl('الكيبل مفصول أو 10 ميغا'), LucideIcons.cable300),
    (ConnectionProblemKind.signal, tl('الإشارة'), tl('إشارة ضعيفة'), LucideIcons.signal300),
    (ConnectionProblemKind.ccq, 'CCQ', tl('CCQ منخفض'), LucideIcons.activity300),
    (ConnectionProblemKind.fiberRx, tl('ضوء الفايبر'), tl('ضوء الفايبر ضعيف'), LucideIcons.sun300),
    (ConnectionProblemKind.fiberTemp, tl('حرارة الفايبر'), tl('حرارة الفايبر عالية'), LucideIcons.thermometer300),
  ]);

  static ({ConnectionProblemKind kind, String chip, String group, IconData icon}) _kindOf(ConnectionProblemKind k) {
    final x = _kinds.firstWhere((e) => e.$1 == k);
    return (kind: x.$1, chip: x.$2, group: x.$3, icon: x.$4);
  }

  @override
  void initState() {
    super.initState();
    _stopsAtOpen = VpnNow.subscribers.stops;
    DeviceProbeBus.tick.addListener(_changed);
    VpnNow.subscribers.addListener(_changed);
    ConnectionAlertSettings.current.addListener(_changed);
    widget.wave?.addListener(_changed);
    ConnectionAlertSettings.ensureLoaded();
    _clock = Timer.periodic(const Duration(seconds: 30), (_) => _changed());
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh(initial: true));
    // «مهامّ الفحص»: حال القسم (الإضافة تجلبه إن قدُم) ثمّ المهامّ المفتوحة. «كل الشركات» (١١ ديسمبر): حال القسم في كلّ شركةٍ
    // بملخّصها الموجَّه، ومهامّها المفتوحة بقائمتها هي
    FieldTeamState.gate.addListener(_onFieldGate);
    FieldTeamCompanies.tick.addListener(_onFieldGate);
    for (final c in widget.companies ?? const <MergedCompany>[]) {
      unawaited(FieldTeamCompanies.ensure(c.key));
    }
    unawaited(_loadFieldOpen());
  }

  @override
  void dispose() {
    FieldTeamState.gate.removeListener(_onFieldGate);
    FieldTeamCompanies.tick.removeListener(_onFieldGate);
    DeviceProbeBus.tick.removeListener(_changed);
    VpnNow.subscribers.removeListener(_changed);
    ConnectionAlertSettings.current.removeListener(_changed);
    widget.wave?.removeListener(_changed);
    _clock?.cancel();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  // ─────────────────── «مهامّ الفحص» (٩ ديسمبر) ───────────────────

  /// القسم مفعّلٌ للصفحة، والقائمة قائمة الصفحة المفتوحة. «كل الشركات» (١١ ديسمبر): كلّ صفٍّ بحال القسم في **شركته**
  /// ([FieldRowGate]) — يُرسل لفريقها صفّاً صفّاً؛ والدفعة للشركة المفتوحة وحدها (الخادم لا يوجّهها).
  bool get _fieldOn => FieldTeamState.visible && !_merged;

  void _onFieldGate() {
    if (!mounted) return;
    setState(() {});
    if (_merged) {
      unawaited(_loadFieldOpen());
    } else if (_fieldOpen == null) {
      unawaited(_loadFieldOpen());
    }
  }

  /// شركاتٌ يدير المستخدم قسمها (من ملخّصاتها المقروءة) — تُقرأ مهامّها المفتوحة.
  Iterable<String> get _fieldCompanies sync* {
    for (final c in widget.companies ?? const <MergedCompany>[]) {
      final g = FieldRowGate.of(c.key);
      if (g.visible && g.canManage) yield c.key;
    }
  }

  Future<void> _loadFieldOpen({bool force = false, String? only}) async {
    if (_merged) {
      // «كل الشركات»: قائمة كلّ شركةٍ بطلبها الموجَّه (ذاكرة دقيقة لكلٍّ) — [only] بعد إرسالٍ أو رجوعٍ من مهمّتها
      final keys = [for (final k in _fieldCompanies) if (only == null || k == only) k];
      if (keys.isEmpty) return;
      await Future.wait([for (final k in keys) FieldOpenTasks.loadFor(k, force: force)]);
      if (mounted) setState(() {});
      return;
    }
    if (!FieldTeamState.canManage) return;
    final m = await FieldOpenTasks.load(force: force);
    if (mounted && m != null) setState(() => _fieldOpen = m);
  }

  Future<void> _openFieldTask(int id, {String? companyKey}) async {
    await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => FieldTaskScreen(taskId: id, companyKey: companyKey)));
    if (mounted) unawaited(_loadFieldOpen(force: true, only: companyKey));
  }

  FieldCheckItem _fieldItem(SubsCheckRow row) => (
        subscriber: fieldSubscriberOf(row.sub),
        problems: fieldCheckProblems(row.problems.map((p) => p.kind), row.reading),
      );

  /// مهمّة الصفّ المفتوحة: صفّ شركةٍ بمفتاحها من قائمة شركته، وإلّا من قائمة المفتوحة.
  FieldOpenTask? _openOf(SubsCheckRow row) => FieldOpenTasks.of(
        row.sub.companyKey == null ? _fieldOpen : FieldOpenTasks.peekFor(row.sub.companyKey),
        idx: row.sub.idx,
        username: row.sub.username,
      );

  Future<void> _sendRows(List<SubsCheckRow> rows) async {
    // صفٌّ واحد بشركته (مفتاح صفّه)؛ والدفعة صفوفٌ بلا مفتاح (المفتوحة) وحدها
    final key = rows.length == 1 ? rows.first.sub.companyKey : null;
    final sent = await showFieldCheckSendSheet(
      context,
      [for (final r in rows) _fieldItem(r)],
      open: rows.length == 1 ? _openOf(rows.first) : null,
      openCount: rows.length == 1 ? 0 : rows.where((r) => _openOf(r) != null).length,
      companyKey: key,
    );
    if (sent && mounted) unawaited(_loadFieldOpen(force: true, only: key));
  }

  /// «أرسل للصيانة» دفعةً: من بالقائمة الظاهرة (كلّها أو نوع الشريحة).
  Widget _bulkMaint(SubsCheckReport r) {
    final rows = [
      for (final row in _kind == null ? r.rows : r.of(_kind!))
        if (row.sub.companyKey == null && row.problems.isNotEmpty) row,
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    final can = FieldTeamState.canManage;
    final kindLabel = _kind == null ? null : _kindOf(_kind!).chip;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton(
        key: const ValueKey('subs-check-maint-bulk'),
        onPressed: can
            ? () => unawaited(_sendRows(rows))
            : () => fieldLockedTap(context, tl('إرسال المشتركين للصيانة يحتاج صلاحيّة «الصيانة والمبيعات» من مديرك')),
        style: OutlinedButton.styleFrom(
          foregroundColor: can ? AppColors.brand : AppColors.textMid,
          side: BorderSide(color: AppColors.border),
          minimumSize: const Size(0, 38),
          padding: const EdgeInsets.symmetric(horizontal: Sp.md),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(can ? LucideIcons.hardHat300 : LucideIcons.lock300, size: 16),
          const SizedBox(width: Sp.x6),
          Flexible(
            child: Text(
              kindLabel == null
                  ? tl('أرسل {0} للصيانة', [formatIQD(rows.length)])
                  : tl('أرسل {0} للصيانة — {1}', [formatIQD(rows.length), kindLabel]),
              maxLines: 2,
              style: AppType.label(color: can ? AppColors.brand : AppColors.textMid).copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ]),
      ),
    );
  }

  /// سطر الصيانة بصفّ المشكلة: شارة المهمّة المفتوحة، وإلّا «أرسل للصيانة» (لمن يدير القسم).
  Widget? _maintLine(SubsCheckRow row) {
    final s = row.sub;
    if (row.problems.isEmpty) return null;
    // صفّ شركةٍ بمفتاحها («كل الشركات»): حال القسم في شركته؛ وإلّا القسم للصفحة المفتوحة كما كان
    final FieldRowGate? co = s.companyKey == null ? null : FieldRowGate.of(s.companyKey);
    if (co == null ? !_fieldOn : !co.visible) return null;
    final open = _openOf(row);
    if (open != null) {
      return FieldOpenTaskBadge(
        key: ValueKey('subs-check-field-open-${s.username}'),
        task: open,
        onTap: () => unawaited(_openFieldTask(open.id, companyKey: s.companyKey)),
      );
    }
    if (co == null ? !FieldTeamState.canManage : !co.canSend) return null;
    return TextButton(
      key: ValueKey('subs-check-maint-${s.username}'),
      onPressed: () => unawaited(_sendRows([row])),
      style: TextButton.styleFrom(
        foregroundColor: AppColors.brand,
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(LucideIcons.hardHat300, size: 15, color: AppColors.brand),
        const SizedBox(width: 4),
        Text(tl('أرسل للصيانة'), style: AppType.label(color: AppColors.brand).copyWith(fontSize: 12.5, fontWeight: FontWeight.w700)),
      ]),
    );
  }

  /// الفتح والتحديث: على الشبكة الموجة للقديم وحده؛ عبر الـVPN فحص الخادم إن قدُمت قراءته (أو بالتحديث صراحةً).
  /// «كل الشركات»: الموجة للمفتوحة، وفحص الخادم لغيرها — عند الفتح لمن قدُمت قراءاته (١٠ د) أو لم تُفحص، وبالتحديث للكلّ.
  void _refresh({bool initial = false}) {
    if (_merged) {
      if (!widget.viaVpn && widget.openCompany != null) widget.onRefreshStale?.call();
      if (!widget.vpnAllowed || VpnNow.subscribers.busy) return;
      final now = DateTime.now();
      final todo = [
        for (final c in _vpnCompanies)
          if (!initial ||
              VpnNow.readingsAtFor(c.key) == null ||
              now.difference(VpnNow.readingsAtFor(c.key)!) > const Duration(minutes: 10))
            c,
      ];
      if (todo.isNotEmpty) VpnNow.subscribers.run(only: todo);
      return;
    }
    if (!widget.viaVpn) {
      widget.onRefreshStale?.call();
      return;
    }
    if (VpnNow.subscribers.busy) return;
    final at = VpnNow.readingsAtFor(null);
    if (!initial || at == null || DateTime.now().difference(at) > const Duration(minutes: 10)) {
      VpnNow.subscribers.run();
    }
  }

  ConnectionAlertThresholds _limits(String? company) =>
      (company == null ? null : VpnNow.limitsOf(company)) ?? ConnectionAlertSettings.current.value;

  /// موجة الهاتف جزءٌ من هذا الفحص (على الشبكة، أو المفتوحة في «كل الشركات») — وعبر الـVPN وحده لا.
  SubsWave? get _wave => widget.viaVpn ? null : widget.wave?.value;

  bool get _waveRunning => _wave?.running ?? false;

  bool get _busy => _merged
      ? (_waveRunning || VpnNow.subscribers.busy)
      : (widget.viaVpn ? VpnNow.subscribers.busy : _waveRunning);

  SubsCheckReport _report(List<Subscriber> subs) {
    if (_merged) {
      // فشل الهاتف «ما ردّ من شبكتك» لشركةٍ تُقرأ من شبكتك وهو عليها وحده — غيرها طريقه VPN شركتها (١٠ نوفمبر)
      final onNet = !VpnNow.mode.value && !AgentNetPresence.isOff;
      return SubscribersCheck.mixed(subs, _limits,
          companyNote: _companyNote, wave: _wave, localFailsFor: (c) => onNet && c != null && _isLocal(c));
    }
    return widget.viaVpn ? SubscribersCheck.vpn(subs, _limits) : SubscribersCheck.local(subs, _limits, wave: _wave);
  }

  /// شريط الفحص: موجة الهاتف أو فحص الخادم أو الاثنان («كل الشركات») — كلٌّ وانتهاؤه بوقته. بلا موجةٍ معروفة
  /// الانتهاء: آخر سؤالٍ لأجهزة [subs] من الهاتف ([SubscribersCheck.lastAsked]) لا «لم يُفحص بعد» (المراجعة F6).
  SubsCheckProgress _progress(SubsCheckReport r, List<Subscriber> subs, List<_CompanyLine>? lines) {
    DateTime? asked() => _waveRunning ? null : SubscribersCheck.lastAsked(subs);
    final job = VpnNow.subscribers;
    if (_merged) {
      final cur = job.current;
      final name = cur == null ? null : widget.companies!.where((c) => c.key == cur).firstOrNull?.name;
      final vpn = widget.vpnAllowed ? _vpnRun(job) : null;
      // شركةٌ مختارة: وقت سطرها في بطاقة «الشركات» — لا وقت أحدث الطرق على قراءاتها الأقدم (المراجعة F15)
      final picked = _company == null ? null : lines?.where((l) => l.co.key == _company).firstOrNull;
      if (picked != null && !_isLocal(picked.co.key) && picked.at == null && picked.phone == 0) {
        // ...وطريقها VPN شركتها وسطرها بلا وقت (لم تُفحص عبره أو تعذّر) ولم يُقرأ منها شيء: سؤال الهاتف ليس فحصها — لا
        // «انتهى الفحص» بوقته (المراجعة R2): سببها كسطرها، أو «لم يُفحص بعد». وما قُرئ منها من الهاتف يُبقي
        // «انتهى الفحص» بوقت الهاتف كما في الأسفل (المراجعة R3: كان «لم يُفحص بعد» وسطرها «من شبكتك · قُرئ 1 من 2»)
        final p = SubscribersCheck.progress(subs: r.total, wave: _wave, vpn: vpn, merged: true, vpnCompany: name);
        if (p.running) return p;
        final note = _companyNote(picked.co.key);
        if (note != null) return SubsCheckProgress(SubsRunState.failed, note);
        return p.state == SubsRunState.stopped ? p : SubsCheckProgress(SubsRunState.idle, tl('لم يُفحص بعد'));
      }
      DateTime? at = _wave?.endedAt;
      for (final c in _vpnCompanies) {
        final t = VpnNow.readingsAtFor(c.key);
        if (t != null && (at == null || t.isAfter(at))) at = t;
      }
      if (picked != null) at = picked.at;
      return SubscribersCheck.progress(
        subs: r.total,
        wave: _wave,
        vpn: vpn,
        merged: true,
        vpnCompany: name,
        at: at ?? (widget.viaVpn ? r.newest : asked()),
      );
    }
    if (widget.viaVpn) return SubscribersCheck.progress(subs: r.total, vpn: _vpnRun(job), at: VpnNow.readingsAt);
    return SubscribersCheck.progress(subs: r.total, wave: _wave ?? SubsWave.idle, at: _wave?.endedAt ?? asked());
  }

  /// فحص الخادم كما يقرؤه الشريط — و«توقّف الفحص» لفحصٍ تُرك والشاشة مفتوحة وحده: سببٌ باقٍ من فحصٍ تُرك قبل فتحها ليس
  /// فحصها، فيُعرض آخر فحصٍ اكتمل بعمره (المراجعة R2: كان «توقّف الفحص — رجعت لشبكتك» بلا وقتٍ على فتحٍ جديد).
  SubsVpnRun _vpnRun(VpnNowJob job) {
    final v = SubscribersCheck.vpnRunOf(job);
    if (v.stopped == null || job.stops != _stopsAtOpen) return v;
    return (busy: v.busy, failed: v.failed, line: v.line, done: v.done, total: v.total, value: v.value, stopped: null);
  }

  /// مصدر الفحص — وعبر الـVPN عمر المعروض ما لم يقله الشريط (فحصٌ يُعاد أو تعذّر): قراءات الخادم تبقى ٣٠ دقيقة فلا
  /// تُقدَّم طازجة (المراجعة F5؛ في 179 «عبر VPN · منذ ١٥ دقيقة» دائماً). الشاشة والتقرير المنسوخ بالسطر نفسه.
  String _sourceOf(SubsCheckProgress p) {
    if (_merged) return mergedWord(tl('كل الشركات — كلّ شركةٍ بطريقها'), tl('كل الصفحات — كلّ صفحةٍ بطريقها'));
    if (!widget.viaVpn) return tl('من هاتفك على الشبكة');
    final at = VpnNow.readingsAt;
    if (at == null || p.state == SubsRunState.finished) return tl('عبر VPN');
    return tl('عبر VPN · {0}', [_readingsAge(at)]);
  }

  /// عمر قراءات الخادم المعروضة ما لم يقله الشريط: «قراءات منذ 15 دقيقة» — قصيرةٌ تُقرأ كاملةً على ٣٢٠.
  static String _readingsAge(DateTime at) {
    final age = timeAgoAr(at);
    return tl('قراءات {0}', [age == 'الآن' ? tl('قبل لحظات') : age]);
  }

  Future<void> _copy(SubsCheckReport r, SubsCheckProgress p, List<_CompanyLine>? lines) async {
    final names = {for (final c in widget.companies ?? const <MergedCompany>[]) c.key: c.name};
    final all = MergedMode.active.value && MergedMode.focused == null;
    await copyToClipboard(
      context,
      SubscribersCheck.reportText(r,
          progress: p,
          source: _sourceOf(p),
          companyOf: all && names.isNotEmpty ? (s) => s.companyKey == null ? null : names[s.companyKey!] : null,
          companies: [
            for (final l in lines ?? const <_CompanyLine>[])
              if (_company == null || l.co.key == _company) (name: l.co.name, text: l.text),
          ]),
      label: tl('تقرير الفحص'),
    );
  }

  /// سبب شركةٍ لم تُفحص عبر الـVPN (لمن لم يُقرأ من مشتركيها) — والموظّف بلا مفتاحه يُقال له.
  String? _companyNote(String? key) {
    if (key == null || _isLocal(key)) return null;
    if (!widget.vpnAllowed) return tl('الفحص عبر VPN غير مفعّل لك');
    return VpnNow.noteOf(key);
  }

  void _open(Subscriber s) => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => SubscriberDetailScreen(sub: s),
      ));

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final all = widget.subscribers();
    final full = _merged ? _report(all) : null;
    final lines = full == null ? null : _companyLines(all, full);
    final subs = _company == null
        ? all
        : [
            for (final x in all)
              if (x.companyKey == _company) x
          ];
    final r = _company == null && full != null ? full : _report(subs);
    final p = _progress(r, subs, lines);
    final mergedAll = MergedMode.active.value && MergedMode.focused == null;
    final items = _items(r);
    final caption = _captionOf(_seg);
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.appBar,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(tl('الفحص العامّ للمشتركين'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        iconTheme: IconThemeData(color: AppColors.textHi),
        actions: [
          if (!widget.viaVpn && widget.onForceAll != null)
            IconButton(
              key: const ValueKey('subs-check-force'),
              tooltip: tl('إعادة فحص الكلّ (أبطأ)'),
              onPressed: _busy ? null : widget.onForceAll,
              icon: Icon(LucideIcons.radar300, size: 20, color: AppColors.textMid),
            ),
          IconButton(
            key: const ValueKey('subs-check-refresh'),
            tooltip: tl('تحديث'),
            onPressed: _busy ? null : () => _refresh(),
            icon: _busy
                ? SizedBox(
                    width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brand))
                : Icon(LucideIcons.refreshCw300, size: 19, color: AppColors.textMid),
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
            sliver: SliverToBoxAdapter(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _summary(r, p, lines),
                const SizedBox(height: Sp.md),
                if (lines != null) ...[
                  _companiesCard(lines),
                  const SizedBox(height: Sp.md),
                ],
                if (_seg == SubsCheckCat.problems && r.rows.isNotEmpty) ...[
                  _kindChips(r),
                  const SizedBox(height: Sp.xs),
                  // «مهامّ الفحص»: من بالقائمة الظاهرة دفعةً للصيانة
                  if (_fieldOn) ...[
                    const SizedBox(height: Sp.x6),
                    _bulkMaint(r),
                    const SizedBox(height: Sp.xs),
                  ],
                ],
                if (caption != null && items.isNotEmpty) _caption(caption.$1, caption.$2),
              ]),
            ),
          ),
          if (items.isEmpty)
            SliverToBoxAdapter(child: _empty(r, p))
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate((_, i) => _item(items[i], mergedAll), childCount: items.length),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.xs, Sp.lg, Sp.huge),
            sliver: SliverToBoxAdapter(child: _footer(mergedAll)),
          ),
        ],
      ),
    );
  }

  /// سطرٌ فوق القائمة يقول ما القسم ولماذا.
  (IconData, String)? _captionOf(SubsCheckCat c) => switch (c) {
        SubsCheckCat.problems => null,
        SubsCheckCat.healthy => (LucideIcons.arrowDownWideNarrow300, tl('الأقرب إلى حدّ المشكلة أوّلاً')),
        // «مشترك بجهازين» (١٤ نوفمبر): النانو يحكم، والراوتر معلومة
        SubsCheckCat.atSubscriber => (LucideIcons.router300, tl('نانوهم سليم وراوترهم لا يردّ — عند المشترك، ليس عطل شبكة')),
        SubsCheckCat.noReply => (LucideIcons.info300, tl('متّصلون لم تُقرأ أجهزتهم — السبب بجانب كلّ مشترك')),
        SubsCheckCat.offline => (LucideIcons.info300, tl('غير متّصلين الآن — ليس عطلاً بأجهزتهم')),
        SubsCheckCat.noMetrics => (LucideIcons.info300, tl('أجهزتهم تردّ بلا مقاييس — ليست نانو ولا وحدةً ضوئيّة')),
        SubsCheckCat.unchecked => (
            _busy ? LucideIcons.hourglass300 : LucideIcons.info300,
            _busy ? tl('لم يبلغهم الفحص بعد — يكمل الآن') : tl('لم يصلهم الفحص — السبب بجانب كلّ مشترك')
          ),
      };

  /// صفوف القسم المفتوح: «بمشكلة» مجموعاتٍ بأسوأ نوع (أو نوعٌ واحد بالشريحة)، «سليم»، أو من لم يُقرأ في قسمه.
  List<Object> _items(SubsCheckReport r) {
    switch (_seg) {
      case SubsCheckCat.problems:
        if (_kind != null) return r.of(_kind!);
        final counts = <ConnectionProblemKind, int>{};
        for (final row in r.rows) {
          counts[row.worst!] = (counts[row.worst!] ?? 0) + 1;
        }
        final out = <Object>[];
        ConnectionProblemKind? last;
        for (final row in r.rows) {
          if (row.worst != last) {
            last = row.worst;
            out.add(_Group(last!, counts[last]!));
          }
          out.add(row);
        }
        return out;
      case SubsCheckCat.healthy:
        return r.healthy;
      case SubsCheckCat.atSubscriber:
        return r.atSub;
      default:
        return r.missingIn(_seg);
    }
  }

  Widget _item(Object it, bool mergedAll) {
    if (it is _Group) return _groupHeader(it);
    if (it is SubsCheckRow) return _row(it, mergedAll);
    return _missRow(it as SubsMissing, mergedAll);
  }

  // ─────────────────── الملخّص ───────────────────

  /// الأقسام الثانويّة — رماديّة: من لا يُقرأ جهازه أصلاً، وليس عطلاً يُتابَع.
  List<(SubsCheckCat, AppTone, IconData)> get _minor => [
        // «عند المشترك» (١٤ نوفمبر): راوتر المشترك مطفي ونانوه سليم — ليس عطل شبكة
        (SubsCheckCat.atSubscriber, AppTone.neutral, LucideIcons.router300),
        (SubsCheckCat.offline, AppTone.neutral, LucideIcons.wifiOff300),
        (SubsCheckCat.noMetrics, AppTone.neutral, LucideIcons.gauge300),
        (
          SubsCheckCat.unchecked,
          _busy ? AppTone.brand : AppTone.neutral,
          _busy ? LucideIcons.hourglass300 : LucideIcons.circleDashed300
        ),
      ];

  Widget _summary(SubsCheckReport r, SubsCheckProgress p, List<_CompanyLine>? lines) {
    final bad = r.rows.length;
    final none = r.read == 0;
    final tone = none ? AppTone.neutral : (bad == 0 ? AppTone.success : AppTone.danger);
    // «بعد» ما دام يُنتظر شيء — فحصٌ انتهى أو تعذّر بلا قراءات «لا قراءات» (المراجعة F6)
    final title = none
        ? (_awaits(r, p) ? tl('لا قراءات بعد') : tl('لا قراءات'))
        : (bad == 0 ? tl('لا مشاكل') : tl('{0} بمشكلة', [formatIQD(bad)]));
    final minor = [
      for (final (c, t, icon) in _minor)
        if (r.count(c) > 0 || _seg == c) _minorPill(c, r.count(c), t, icon),
    ];
    return Container(
      key: const ValueKey('subs-check-summary'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.md)),
            child: Icon(
              none
                  ? (_busy ? LucideIcons.radar300 : LucideIcons.info300)
                  : (bad == 0 ? LucideIcons.shieldCheck300 : LucideIcons.triangleAlert300),
              size: 22,
              color: tone.fill,
            ),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(title,
                  style: AppType.title(color: none ? AppColors.textHi : tone.fill)
                      .copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(_sourceOf(p),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
            ]),
          ),
          // داخل البطاقة لا بالرأس (المالك ٧ نوفمبر: «ميزةٌ جديدة لا تضيف مربّعاً للرأس»)
          IconButton(
            key: const ValueKey('subs-check-copy'),
            tooltip: tl('نسخ التقرير'),
            visualDensity: VisualDensity.compact,
            onPressed: r.total == 0 ? null : () => _copy(r, p, lines),
            icon: Icon(LucideIcons.copy300, size: 18, color: AppColors.textMid),
          ),
        ]),
        const SizedBox(height: Sp.md),
        _progressRow(p),
        const SizedBox(height: Sp.md),
        Row(children: [
          Expanded(child: _segTile(SubsCheckCat.problems, bad, AppTone.danger, LucideIcons.triangleAlert300)),
          const SizedBox(width: Sp.sm),
          Expanded(child: _segTile(SubsCheckCat.healthy, r.healthy.length, AppTone.success, LucideIcons.circleCheck300)),
          const SizedBox(width: Sp.sm),
          Expanded(
              child: _segTile(SubsCheckCat.noReply, r.count(SubsCheckCat.noReply), AppTone.warning, LucideIcons.serverOff300)),
        ]),
        if (minor.isNotEmpty) ...[
          const SizedBox(height: Sp.sm),
          Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: minor),
        ],
      ]),
    );
  }

  /// سطر الفحص وشريطه: جارٍ بعدّه ونسبته، ثمّ «انتهى الفحص» ممتلئاً بوقته — لا يبقى نصفاً بعد الانتهاء.
  Widget _progressRow(SubsCheckProgress p) {
    final (AppTone tone, IconData? icon) = switch (p.state) {
      SubsRunState.running => (AppTone.brand, null),
      SubsRunState.finished => (AppTone.success, LucideIcons.circleCheck300),
      SubsRunState.failed => (AppTone.warning, LucideIcons.triangleAlert300),
      SubsRunState.stopped => (AppTone.warning, LucideIcons.circlePause300),
      SubsRunState.idle => (AppTone.neutral, LucideIcons.circleDashed300),
    };
    final halted = p.state == SubsRunState.failed || p.state == SubsRunState.stopped;
    final v = p.value;
    final side = p.running ? (v == null ? null : '${(v * 100).round()}%') : (p.at == null ? null : timeAgoAr(p.at));
    final done = p.state == SubsRunState.finished;
    return Column(
      key: const ValueKey('subs-check-progress'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: icon == null
                ? SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: tone.fill))
                : Icon(icon, size: 15, color: tone.fill),
          ),
          const SizedBox(width: Sp.x6),
          Expanded(
            child: Text(p.text,
                key: const ValueKey('subs-check-progress-text'),
                maxLines: halted ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.label(
                        color: done
                            ? AppColors.textHi
                            : (halted ? tone.onSoft : AppColors.textMid))
                    .copyWith(fontSize: 12.5, fontWeight: done ? FontWeight.w700 : FontWeight.w600)),
          ),
          if (side != null) ...[
            const SizedBox(width: Sp.sm),
            Text(side,
                key: const ValueKey('subs-check-progress-side'),
                textDirection: p.running ? TextDirection.ltr : null,
                style: AppType.label(color: p.running ? AppColors.textHi : AppColors.textMid)
                    .copyWith(fontSize: 12.5, fontWeight: p.running ? FontWeight.w700 : FontWeight.w500)),
          ],
        ]),
        if (p.running || done) ...[
          const SizedBox(height: Sp.x6),
          ClipRRect(
            borderRadius: BorderRadius.circular(R.pill),
            child: LinearProgressIndicator(
              key: const ValueKey('subs-check-progress-bar'),
              value: p.running ? v : 1,
              minHeight: 6,
              backgroundColor: AppColors.surfaceSunken,
              color: done ? AppColors.success : AppColors.brand,
            ),
          ),
        ],
      ],
    );
  }

  void _select(SubsCheckCat c) => setState(() {
        _seg = c;
        _kind = null;
      });

  Widget _segTile(SubsCheckCat seg, int n, AppTone tone, IconData icon) {
    final on = _seg == seg;
    return Material(
      color: on ? tone.softBg : AppColors.surfaceSunken,
      borderRadius: BorderRadius.circular(R.md),
      child: InkWell(
        key: ValueKey('subs-check-seg-${seg.name}'),
        borderRadius: BorderRadius.circular(R.md),
        onTap: () => _select(seg),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: Sp.sm, horizontal: Sp.xs),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: on ? tone.softBorder : Colors.transparent, width: BW.selected),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(formatIQD(n),
                style: AppType.title(color: n == 0 ? AppColors.textLow : tone.fill)
                    .copyWith(fontSize: 19, fontWeight: FontWeight.w700, height: 1.2)),
            const SizedBox(height: 2),
            Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 13, color: on ? tone.fill : AppColors.textLow),
              const SizedBox(width: Sp.xs),
              Flexible(
                child: Text(seg.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.label(color: on ? AppColors.textHi : AppColors.textMid)
                        .copyWith(fontSize: 12.5, fontWeight: on ? FontWeight.w700 : FontWeight.w600)),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  /// حبّةٌ رماديّة لقسمٍ ثانويّ — تُضغط كالبلاطة.
  Widget _minorPill(SubsCheckCat c, int n, AppTone tone, IconData icon) {
    final on = _seg == c;
    return Material(
      color: on ? (tone == AppTone.neutral ? AppColors.surface : tone.softBg) : AppColors.surfaceSunken,
      borderRadius: BorderRadius.circular(R.pill),
      child: InkWell(
        key: ValueKey('subs-check-seg-${c.name}'),
        borderRadius: BorderRadius.circular(R.pill),
        onTap: () => _select(c),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md - 2, vertical: Sp.x6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.pill),
            border: Border.all(
              color: on ? (tone == AppTone.neutral ? AppColors.textLow : tone.softBorder) : Colors.transparent,
              width: BW.selected,
            ),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 13, color: on ? tone.fill : AppColors.textLow),
            const SizedBox(width: Sp.xs),
            Text(c.labelFor(running: _busy),
                style: AppType.label(color: on ? AppColors.textHi : AppColors.textMid)
                    .copyWith(fontSize: 11.5, fontWeight: on ? FontWeight.w700 : FontWeight.w600)),
            const SizedBox(width: Sp.x6),
            Text(formatIQD(n),
                style: AppType.label(color: on ? AppColors.textHi : AppColors.textBody)
                    .copyWith(fontSize: 11.5, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }

  // ─────────────────── «كل الشركات»: الشركات ───────────────────

  /// سطرٌ لكلّ شركة كـ«الفحص الشامل»: طريقها (من شبكتك / عبر VPN الشركة / لماذا لم تُفحص) وكم قُرئ من متّصلي مشتركيها وكم
  /// بمشكلة — والضغط يعرض مشتركيها وحدهم. ١٠ نوفمبر: غير المتّصل خارج العدد (لا يُقرأ أصلاً — «قُرئ» لا يكتمل معه)،
  /// و«قُرئ» من المتّصلين وحدهم — قراءةٌ سابقة لغير المتّصل لا تُعدّ متّصلاً (المراجعة R2: كان «قُرئ 3 من 3 متّصل»
  /// والمتّصلون 2). والتقرير المنسوخ بالأسطر نفسها (المراجعة F15).
  List<_CompanyLine> _companyLines(List<Subscriber> all, SubsCheckReport full) {
    final total = <String, int>{};
    final online = <String, int>{};
    for (final x in all) {
      final k = x.companyKey;
      if (k == null) continue;
      total[k] = (total[k] ?? 0) + 1;
      if (x.isOnline) online[k] = (online[k] ?? 0) + 1;
    }
    final read = <String, int>{};
    final viaVpn = <String, int>{};
    final bad = <String, int>{};
    for (final row in [...full.healthy, ...full.rows]) {
      final k = row.sub.companyKey;
      if (k == null || !row.sub.isOnline) continue;
      read[k] = (read[k] ?? 0) + 1;
      if (row.reading?.vpn ?? false) viaVpn[k] = (viaVpn[k] ?? 0) + 1;
    }
    for (final row in full.rows) {
      final k = row.sub.companyKey;
      if (k != null) bad[k] = (bad[k] ?? 0) + 1;
    }
    return [
      for (final c in widget.companies!)
        if ((total[c.key] ?? 0) > 0)
          _companyLine(c,
              total: total[c.key] ?? 0,
              online: online[c.key] ?? 0,
              read: read[c.key] ?? 0,
              viaVpn: viaVpn[c.key] ?? 0,
              bad: bad[c.key] ?? 0),
    ];
  }

  Widget _companiesCard(List<_CompanyLine> lines) {
    final picked = _company == null ? null : lines.where((l) => l.co.key == _company).firstOrNull?.co;
    final hint = picked != null
        ? tl('«{0}» وحدها — اضغطها ثانيةً لعرض الكلّ', [picked.name])
        : (lines.length > 1 ? mergedWord(tl('اضغط شركةً لعرض مشتركيها وحدهم'), tl('اضغط صفحةً لعرض مشتركيها وحدهم')) : null);
    return Container(
      key: const ValueKey('subs-check-companies'),
      padding: const EdgeInsets.all(Sp.sm),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final l in lines) _companyRow(l),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.sm, Sp.xs, Sp.sm, 2),
            child: Row(children: [
              Icon(picked != null ? LucideIcons.filter300 : LucideIcons.mousePointerClick300,
                  size: 13, color: AppColors.textLow),
              const SizedBox(width: Sp.x6),
              Expanded(
                child: Text(hint,
                    key: const ValueKey('subs-check-companies-hint'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5)),
              ),
            ]),
          ),
      ]),
    );
  }

  _CompanyLine _companyLine(MergedCompany c,
      {required int total, required int online, required int read, required int viaVpn, required int bad}) {
    final counts = online >= total
        ? tl('قُرئ {0} من {1}', [formatIQD(read), formatIQD(total)])
        : online > 0
            ? tl('قُرئ {0} من {1} متّصل', [formatIQD(read), formatIQD(online)])
            : tl('{0} غير متّصل الآن', [formatIQD(total)]);
    final job = VpnNow.subscribers;
    final local = _isLocal(c.key);
    final note = _companyNote(c.key);
    final at = VpnNow.readingsAtFor(c.key);
    final probing = _waveRunning;
    final here = job.busy && job.current == c.key;
    // يُعاد فحصها أو بانتظار دورها: المعروض من فحصها السابق ⇒ بعمره (المراجعة R2: «قُرئ 2 من 2» بلا عمرٍ في أيّ مكان) —
    // إلّا أن يكون كلّ مقروئها من شبكتك (صفوفه بأعمارها)
    final prior = at != null && (viaVpn > 0 || read == 0) ? ' · ${_readingsAge(at)}' : '';
    // المفتوحة: من الهاتف أوّلاً، وما قُرئ عبر VPN شركتها (ضوء الأولت) يُقال — وبعمره كغيرها (المراجعة F15): انتهاء
    // موجة الهاتف لما قُرئ من شبكتك، ووقت فحص VPN شركتها لما قُرئ عبره
    final localWay = viaVpn == 0 ? tl('من شبكتك') : (viaVpn == read ? tl('عبر VPN الشركة') : tl('من شبكتك وعبر VPN الشركة'));
    final localAt = viaVpn == 0 ? _wave?.endedAt : at;
    final (IconData icon, AppTone tone, String text) = local
        ? (probing
            ? (LucideIcons.loader300, AppTone.brand, tl('يُقرأ من شبكتك… · {0}', [counts]))
            : here
                ? (LucideIcons.loader300, AppTone.brand, tl('يُكمَّل عبر VPN الشركة… · {0}', [counts]))
                : (
                    LucideIcons.circleCheck300,
                    AppTone.success,
                    '$localWay${localAt == null ? '' : ' · ${timeAgoAr(localAt)}'} · $counts'
                  ))
        : here
            ? (LucideIcons.loader300, AppTone.brand, tl('يُفحص عبر VPN الشركة…{0} · {1}', [prior, counts]))
            // ما قبل الحاليّة فُحص في هذا الفحص نفسه — لا «بانتظار دورها»
            : job.waits(c.key)
                ? (LucideIcons.hourglass300, AppTone.neutral, tl('بانتظار دورها عبر VPN{0} · {1}', [prior, counts]))
                // شركةٌ غير المفتوحة قُرئ بعض مشتركيها من شبكتك (أجهزتهم يصلها موبايلك) — يُقال ذلك قبل حال الـVPN
                : read > viaVpn && (note != null || at == null)
                    ? (
                        LucideIcons.circleCheck300,
                        AppTone.success,
                        '${viaVpn > 0 ? 'من شبكتك وعبر VPN الشركة' : 'من شبكتك'} · $counts'
                            '${note != null ? ' · ${note.contains('تحتاج VPN') ? 'بلا VPN للباقي' : 'تعذّر VPN للباقي'}' : ''}'
                      )
                    : note != null
                        ? (
                            note.contains('تحتاج VPN') ? LucideIcons.shieldOff300 : LucideIcons.triangleAlert300,
                            AppTone.warning,
                            note
                          )
                        : at != null
                            ? (
                                LucideIcons.circleCheck300,
                                AppTone.success,
                                '${read > viaVpn ? 'من شبكتك وعبر VPN الشركة' : 'عبر VPN الشركة'} · ${timeAgoAr(at)} · $counts'
                              )
                            : (LucideIcons.circleDashed300, AppTone.neutral, tl('لم تُفحص بعد عبر VPN · {0}', [counts]));
    // وقت ما يقوله السطر — يُختم به الشريط حين تُختار الشركة (المراجعة F15)
    final lineAt = local ? (probing || here ? null : localAt) : (here || job.waits(c.key) || note != null ? null : at);
    return (co: c, bad: bad, icon: icon, tone: tone, text: text, at: lineAt, phone: read - viaVpn);
  }

  Widget _companyRow(_CompanyLine l) {
    final c = l.co;
    final on = _company == c.key;
    final (icon, tone, text, bad) = (l.icon, l.tone, l.text, l.bad);
    final waiting = tone == AppTone.neutral;
    return Material(
      key: ValueKey('subs-check-company-${c.key}'),
      color: on ? AppTone.brand.softBg : Colors.transparent,
      borderRadius: BorderRadius.circular(R.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.md),
        onTap: () => setState(() {
          _company = on ? null : c.key;
          _kind = null;
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.sm),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: on ? AppTone.brand.softBorder : Colors.transparent),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: AppColors.company(c.colorIndex), shape: BoxShape.circle),
              ),
            ),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(c.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        AppType.label(color: AppColors.textHi).copyWith(fontSize: 13.5, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                // ثلاثة أسطر على ٣٢٠ مع شارة «بمشكلة» (عمر قراءاتها، أو أعدادٌ كبيرة) — لا تُقصّ الأعداد ولا العمر
                Text(text,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.muted(color: tone == AppTone.warning ? tone.onSoft : AppColors.textMid)
                        .copyWith(fontSize: 11.5)),
              ]),
            ),
            const SizedBox(width: Sp.x6),
            if (on) ...[
              _pillSmall(tl('معروضة'), AppTone.brand),
              const SizedBox(width: Sp.x6),
            ] else if (bad > 0) ...[
              _pillSmall(tl('{0} بمشكلة', [formatIQD(bad)]), AppTone.danger),
              const SizedBox(width: Sp.x6),
            ],
            Icon(icon, size: 18, color: waiting ? AppColors.textLow : tone.fill),
          ]),
        ),
      ),
    );
  }

  Widget _pillSmall(String text, AppTone tone) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
        decoration: BoxDecoration(
          color: tone.softBg,
          borderRadius: BorderRadius.circular(R.pill),
          border: Border.all(color: tone.softBorder),
        ),
        child: Text(text, style: AppType.label(color: tone.onSoft).copyWith(fontSize: 11, fontWeight: FontWeight.w700)),
      );

  // ─────────────────── شرائح الأنواع ───────────────────

  Widget _kindChips(SubsCheckReport r) {
    Widget chip(String label, IconData? icon, int n, bool on, VoidCallback tap, Key key) => Material(
          color: on ? AppTone.danger.softBg : AppColors.surface,
          borderRadius: BorderRadius.circular(R.pill),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(R.pill),
            onTap: tap,
            child: Container(
              height: H.chipSm,
              padding: const EdgeInsets.symmetric(horizontal: Sp.md),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(R.pill),
                border: Border.all(color: on ? AppTone.danger.softBorder : AppColors.border),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[
                  Icon(icon, size: 14, color: on ? AppTone.danger.fill : AppColors.textMid),
                  const SizedBox(width: Sp.xs),
                ],
                Text(label,
                    style: AppType.label(color: on ? AppTone.danger.onSoft : AppColors.textHi)
                        .copyWith(fontSize: 12.5, fontWeight: FontWeight.w600)),
                const SizedBox(width: Sp.x6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: Sp.x6, vertical: 1),
                  decoration: BoxDecoration(
                    color: on ? AppTone.danger.fill : AppColors.surfaceSunken,
                    borderRadius: BorderRadius.circular(R.pill),
                  ),
                  child: Text(formatIQD(n),
                      style: AppType.label(color: on ? AppColors.onBrand : AppColors.textMid)
                          .copyWith(fontSize: 11, fontWeight: FontWeight.w700)),
                ),
              ]),
            ),
          ),
        );
    // سطرٌ ثانٍ لا تمريرٌ جانبيّ — كلّ الأنواع ظاهرة
    return Wrap(
      spacing: Sp.x6,
      runSpacing: Sp.x6,
      children: [
        chip(tl('الكل'), null, r.rows.length, _kind == null, () => setState(() => _kind = null),
            const ValueKey('subs-check-kind-all')),
        for (final (k, label, _, icon) in _kinds)
          if (r.of(k).isNotEmpty)
            chip(label, icon, r.of(k).length, _kind == k, () => setState(() => _kind = k),
                ValueKey('subs-check-kind-${k.name}')),
      ],
    );
  }

  Widget _groupHeader(_Group g) {
    final k = _kindOf(g.kind);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, Sp.sm, 2, Sp.sm),
      child: Row(children: [
        Icon(k.icon, size: 15, color: AppTone.danger.fill),
        const SizedBox(width: Sp.x6),
        Text(k.group,
            style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 13, fontWeight: FontWeight.w700)),
        const SizedBox(width: Sp.x6),
        Text('(${formatIQD(g.count)})', style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
        const SizedBox(width: Sp.sm),
        Expanded(child: Container(height: 1, color: AppColors.border)),
      ]),
    );
  }

  Widget _caption(IconData icon, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 0, 2, Sp.sm),
        child: Row(children: [
          Icon(icon, size: 14, color: AppColors.textLow),
          const SizedBox(width: Sp.x6),
          Expanded(child: Text(text, style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5))),
        ]),
      );

  // ─────────────────── صفّ مشترك ───────────────────

  String _nameOf(Subscriber s) => s.fullName.trim().isEmpty ? s.username : s.fullName.trim();

  Widget _row(SubsCheckRow row, bool mergedAll) {
    final s = row.sub;
    final x = row.reading;
    final bad = {for (final p in row.problems) p.kind};
    final problem = bad.isNotEmpty;
    final maint = _maintLine(row);
    final meta = <String>[
      iso(s.username),
      if (x?.device != null) iso(x!.device!),
      if (x?.via != null) tl('من {0}', [x!.via]),
      // عبر الـVPN عمر قراءة الخادم بالشريط وسطر شركتها — وقراءة الهاتف («كل الشركات») بعمرها هنا: قد تكون من ساعات
      // (المراجعة R3)
      if (x != null && x.at != null && (!widget.viaVpn || !x.vpn)) timeAgoAr(x.at),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.sm),
      child: Look.shadowed(radius: R.md, child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(Look.radius(R.md)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('subs-check-row-${s.companyKey ?? ''}|${s.username}'),
          onTap: () => _open(s),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Look.radius(R.md)),
              border: Border.all(color: problem ? AppTone.danger.softBorder : AppColors.border),
            ),
            child: Stack(children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(Sp.md + 2, Sp.md, Sp.sm, Sp.md),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                      child: Text(_nameOf(s),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.label(color: AppColors.textHi)
                              .copyWith(fontSize: 13.5, fontWeight: FontWeight.w700)),
                    ),
                    if (mergedAll && s.companyKey != null) ...[
                      const SizedBox(width: Sp.x6),
                      CompanyTag(companyKey: s.companyKey!, fontSize: 11),
                    ],
                    const SizedBox(width: Sp.xs),
                    Icon(tlChevronFwd, size: 17, color: AppColors.textLow),
                  ]),
                  const SizedBox(height: 2),
                  Text(meta.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5)),
                  // «عند المشترك» (١٤ نوفمبر): «راوتر المشترك مطفي» — سطرٌ يقول ما عنده، لا مشكلة شبكة
                  if (row.note != null) ...[
                    const SizedBox(height: Sp.xs),
                    Row(children: [
                      Icon(LucideIcons.router300, size: 14, color: AppColors.textMid),
                      const SizedBox(width: Sp.x6),
                      Flexible(
                        child: Text(row.note!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.body(color: AppColors.textHi).copyWith(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      ),
                    ]),
                  ],
                  if (x != null) ...[
                    const SizedBox(height: Sp.sm),
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: Sp.xs),
                      child: SubsMetricStrip(reading: x, bad: bad, limits: _limits(s.companyKey)),
                    ),
                  ],
                  if (maint != null) ...[
                    const SizedBox(height: Sp.x6),
                    Align(alignment: AlignmentDirectional.centerStart, child: maint),
                  ],
                ]),
              ),
              PositionedDirectional(
                start: 0,
                top: 0,
                bottom: 0,
                child: Container(width: 3, color: problem ? AppTone.danger.fill : row.note != null ? AppColors.textHint : AppColors.success),
              ),
            ]),
          ),
        ),
      )),
    );
  }

  // ─────────────────── من لم يُقرأ ───────────────────

  /// سببه بجانب اسمه — النصّ من [SubscribersCheck.missText] (هو نفسه في التقرير المنسوخ وجواب الأمر الصوتيّ).
  Widget _missRow(SubsMissing m, bool mergedAll) {
    final s = m.sub;
    final text = SubscribersCheck.missText(m, running: _busy);
    final tone = switch (m.why) {
      SubsMissWhy.dead => AppTone.danger,
      // ٩ نوفمبر: يردّ عبر الـVPN ولم تُقرأ مقاييسه — كان يُعدّ «سليم»
      SubsMissWhy.unmeasured || SubsMissWhy.noReply || SubsMissWhy.company => AppTone.warning,
      // لم يبلغه الفحص الجاري بعد — لا «ما ردّ» (لا أرقام كاذبة)
      SubsMissWhy.unchecked => m.note == null && _busy ? AppTone.brand : AppTone.neutral,
      SubsMissWhy.offline || SubsMissWhy.noMetrics => AppTone.neutral,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.sm),
      child: Look.shadowed(radius: R.md, child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(Look.radius(R.md)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('subs-check-miss-${s.companyKey ?? ''}|${s.username}'),
          onTap: () => _open(s),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm + 2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Look.radius(R.md)),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(_nameOf(s),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          AppType.label(color: AppColors.textHi).copyWith(fontSize: 13.5, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(iso(s.username),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5)),
                ]),
              ),
              if (mergedAll && s.companyKey != null) ...[
                CompanyTag(companyKey: s.companyKey!, fontSize: 11),
                const SizedBox(width: Sp.x6),
              ],
              Container(
                padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 3),
                decoration: BoxDecoration(
                  color: tone.softBg,
                  borderRadius: BorderRadius.circular(R.pill),
                  border: Border.all(color: tone.softBorder),
                ),
                child: Text(text,
                    style: AppType.label(color: tone.onSoft).copyWith(fontSize: 11.5, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        ),
      )),
    );
  }

  // ─────────────────── الفراغ والتذييل ───────────────────

  /// لا قراءات بعد وشيءٌ يُنتظر: فحصٌ جارٍ، أو لم يُفحص أحدٌ قطّ ولم يُسأل جهاز.
  bool _awaits(SubsCheckReport r, SubsCheckProgress p) =>
      _busy || (p.state == SubsRunState.idle && r.count(SubsCheckCat.noReply) + r.count(SubsCheckCat.noMetrics) == 0);

  Widget _empty(SubsCheckReport r, SubsCheckProgress p) {
    if (r.read == 0 && (_seg == SubsCheckCat.problems || _seg == SubsCheckCat.healthy)) {
      if (_busy) {
        return _notice(LucideIcons.radar300,
            widget.viaVpn ? tl('يفحص الخادم المشتركين عبر الـVPN…') : tl('يُقرأ المشتركون الآن من هاتفك…'));
      }
      if (_awaits(r, p)) {
        return _notice(LucideIcons.info300,
            widget.viaVpn ? tl('لا قراءات عبر الـVPN بعد — اضغط «تحديث» ليفحص الخادم') : tl('لم يُفحص بعد — اضغط «تحديث»'));
      }
      // انتهى (أو تعذّر) بلا قراءة — لا «يُفحص الآن» (المراجعة F6: «قُرئ 0 من 80» والشريط «انتهى الفحص»): ما حدث
      // بأعداد أقسامه
      const why = [SubsCheckCat.noReply, SubsCheckCat.noMetrics, SubsCheckCat.unchecked, SubsCheckCat.offline];
      final parts = [
        for (final c in why)
          if (r.count(c) > 0) '${c.label} ${formatIQD(r.count(c))}',
      ];
      final head = switch (p.state) {
        SubsRunState.finished => tl('انتهى الفحص بلا قراءات'),
        SubsRunState.failed || SubsRunState.stopped => tl('لم يكتمل الفحص'),
        _ => tl('لا قراءات'),
      };
      return _notice(LucideIcons.info300, parts.isEmpty ? head : '$head\n${parts.join(' · ')}');
    }
    return switch (_seg) {
      SubsCheckCat.problems =>
        _notice(LucideIcons.circleCheck300, tl('لا مشاكل ✓ — كلّ المقروئين ضمن حدود «تنبيه المشترك»'), good: true),
      SubsCheckCat.healthy => _notice(LucideIcons.triangleAlert300, tl('لا أحد سليم — كلّ المقروئين بمشكلة')),
      SubsCheckCat.atSubscriber => _notice(LucideIcons.circleCheck300, tl('لا يوجد راوتر مطفأ ✓'), good: true),
      SubsCheckCat.noReply =>
        _busy ? _notice(LucideIcons.radar300, tl('لا أحد حتى الآن — الفحص يكمل')) : _noReplyEmpty(r),
      SubsCheckCat.offline => _offlineEmpty(r),
      SubsCheckCat.noMetrics => _notice(LucideIcons.circleCheck300, tl('لا جهاز بلا مقاييس ✓'), good: true),
      SubsCheckCat.unchecked => _notice(LucideIcons.circleCheck300, tl('وصل الفحص الجميع ✓'), good: true),
    };
  }

  /// «جهازه ما ردّ» فارغاً والفحص منتهٍ: ما يعنيه وحده (المراجعة F4/F13 — كان «كلّ المتّصلين قُرئت أجهزتهم ✓» وفحص
  /// الـVPN تعذّر فلم يُقرأ أحد): متّصلون بلا قراءة يُعدّون بأقسامهم، و✓ حين قُرئ كلّ متّصلٍ فعلاً.
  Widget _noReplyEmpty(SubsCheckReport r) {
    final unread = [
      for (final c in const [SubsCheckCat.unchecked, SubsCheckCat.noMetrics])
        if (r.count(c) > 0) '«${c.label}» ${formatIQD(r.count(c))}',
    ];
    if (unread.isNotEmpty) {
      return _notice(LucideIcons.info300, tl('لا أحد لم يُقرأ جهازه\nمتّصلون بلا قراءة: {0}', [unread.join(' · ')]));
    }
    return [...r.rows, ...r.healthy].any((x) => x.sub.isOnline)
        ? _notice(LucideIcons.circleCheck300, tl('كلّ المتّصلين قُرئت أجهزتهم ✓'), good: true)
        : _notice(LucideIcons.info300, tl('لا أحد لم يُقرأ جهازه'));
  }

  /// «غير متّصل الآن» فارغاً: «الكلّ متّصل» حين لا غير متّصلٍ في المعروض أصلاً — من له قراءةٌ سابقة يُعدّ بقسمها
  /// (المراجعة F13).
  Widget _offlineEmpty(SubsCheckReport r) {
    final read = [...r.rows, ...r.healthy].where((x) => !x.sub.isOnline).length;
    if (read == 0) return _notice(LucideIcons.circleCheck300, tl('الكلّ متّصل الآن ✓'), good: true);
    final where = tl('«{0}» أو «{1}»', [SubsCheckCat.healthy.label, SubsCheckCat.problems.label]);
    return _notice(LucideIcons.info300, tl('لا أحد هنا — {0} غير متّصل الآن بقراءةٍ سابقة في {1}', [formatIQD(read), where]));
  }

  static String _num(double v) => v == v.roundToDouble() ? '${v.round()}' : '$v';

  Widget _footer(bool mergedAll) {
    final t = _limits(null);
    final lines = <String>[
      // «كل الشركات»: الحدود لكلّ شركةٍ وحدها — لا سطرٌ واحد يصدق على الكلّ
      if (!mergedAll)
        tl('حدّ المشكلة من «تنبيه المشترك»: الإشارة أضعف من {0} · CCQ {1} أو أقلّ'
            ' · الضوء أضعف من {2} · الحرارة فوق {3}', [iso('${t.signalDbm} dBm'), iso('${t.ccqPct}%'), iso('${_num(t.fiberRxDbm)} dBm'), iso('${t.fiberTempC}°C')]),
      if (widget.big) tl('الحساب كبير — الفحص للصفوف المحمّلة في القائمة'),
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final l in lines)
        Padding(
          padding: const EdgeInsets.only(top: Sp.xs),
          child: Text(l, style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5, height: 1.5)),
        ),
    ]);
  }

  Widget _notice(IconData icon, String text, {bool good = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Sp.huge, horizontal: Sp.lg),
        child: Column(children: [
          Icon(icon, size: 34, color: good ? AppColors.success : AppColors.textLow),
          const SizedBox(height: 10),
          Text(text, textAlign: TextAlign.center, style: AppType.label(color: AppColors.textMid).copyWith(height: 1.6)),
        ]),
      );
}
