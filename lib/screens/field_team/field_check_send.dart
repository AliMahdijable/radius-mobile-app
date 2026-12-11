import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/field_team_api.dart';
import '../../core/util/bidi.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../models/subscriber.dart';
import '../../services/connection_alerts.dart';
import '../../services/merged_mode.dart';
import '../../services/subscribers_check.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'field_task_screen.dart';
import 'field_team_widgets.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

// «مهامّ الفحص» (٩ ديسمبر — المالك: «المدير يحدد موظف من ضمن الموظفين … بحيث ان النظام يسند هاي التذكرة تلقائيا اليه، او هو
// يسندها يدوي من يسوي فحص» ثمّ «ابدي»): من نتيجة الفحص — صفحة المشترك، و«الفحص العامّ» صفّاً صفّاً أو دفعةً — مهمّة صيانةٍ
// بمشاكلها. للمشترك مهمّةٌ مفتوحة واحدة من النوع: الخادم يمنع الثانية (قيدٌ في القاعدة) ويضيف القراءة الجديدة لسجلّ المفتوحة.

/// مشتركٌ ومشاكل فحصه كما تُرسل.
typedef FieldCheckItem = ({FieldSubscriber subscriber, List<FieldCheckProblem> problems});

/// مفتاح الخادم لنوع المشكلة (server/fieldTeam/checks.js CHECK_KINDS — أنواع «تنبيه المشترك» نفسها).
String fieldCheckKey(ConnectionProblemKind k) => switch (k) {
      ConnectionProblemKind.cable => 'cable',
      ConnectionProblemKind.signal => 'signal',
      ConnectionProblemKind.ccq => 'ccq',
      ConnectionProblemKind.fiberRx => 'fiber_rx',
      ConnectionProblemKind.fiberTemp => 'fiber_temp',
    };

/// اسم المشكلة بلغة الواجهة.
String fieldCheckKindText(String key) => switch (key) {
      'cable' => tl('كيبل LAN'),
      'signal' => tl('الإشارة'),
      'ccq' => tl('جودة الربط CCQ'),
      'fiber_rx' => tl('الإشارة الضوئيّة'),
      'fiber_temp' => tl('حرارة جهاز الفايبر'),
      _ => key,
    };

String _num(double v) {
  if (v == v.roundToDouble()) return v.toStringAsFixed(0);
  var s = v.toStringAsFixed(2);
  if (s.endsWith('0')) s = s.substring(0, s.length - 1);
  return s;
}

/// مشاكل الفحص كما يرسلها التطبيق: النوع وقيمته الخامّ (رقمٌ، و`unplugged`/`10` للكيبل — قيم رافع القراءات نفسها) ونصٌّ قصير
/// يقرؤه الفنّي في مهمّته (عربيٌّ بأيّ لغة واجهة: الخادم يكتب منه عنوانها وتفاصيلها، والفريق يقرؤها بالعربيّ). قيمةٌ لم تُقرأ ⇒
/// المشكلة بلا قيمة. الترتيب الأسوأ أوّلاً ([SubscribersCheck.order]).
List<FieldCheckProblem> fieldCheckProblems(Iterable<ConnectionProblemKind> kinds, SubsReading? r) {
  final list = {...kinds}.toList()
    ..sort((a, b) => SubscribersCheck.order.indexOf(a).compareTo(SubscribersCheck.order.indexOf(b)));
  return [
    for (final k in list)
      switch (k) {
        ConnectionProblemKind.cable => switch (r?.lan) {
            'unplugged' => FieldCheckProblem('cable', value: 'unplugged', text: 'غير مربوط'),
            '10' => FieldCheckProblem('cable', value: '10', text: 'يقرأ 10 ميغا'),
            _ => const FieldCheckProblem('cable'),
          },
        ConnectionProblemKind.signal =>
          FieldCheckProblem('signal', value: r?.sig, text: r?.sig == null ? null : iso('${r!.sig} dBm')),
        ConnectionProblemKind.ccq => FieldCheckProblem('ccq', value: r?.ccq, text: r?.ccq == null ? null : iso('${r!.ccq}%')),
        ConnectionProblemKind.fiberRx =>
          FieldCheckProblem('fiber_rx', value: r?.rx, text: r?.rx == null ? null : iso('${_num(r!.rx!)} dBm')),
        ConnectionProblemKind.fiberTemp =>
          FieldCheckProblem('fiber_temp', value: r?.temp, text: r?.temp == null ? null : iso('${_num(r!.temp!)}°C')),
      },
  ];
}

/// «عاجلة» افتراضاً — قاعدة الخادم (checks.urgentOf): كيبلٌ غير مربوط، أو ضوءٌ أضعف من ‎-30 (شبه مقطوع).
bool fieldCheckUrgent(Iterable<FieldCheckProblem> ps) => ps.any((p) =>
    (p.kind == 'cable' && p.value == 'unplugged') || (p.kind == 'fiber_rx' && p.value is num && (p.value as num) <= -30));

/// المشترك كما يُرسل للمهمّة (رقمه عند شركته لقراءة كلمة مروره وللمهمّة المفتوحة الواحدة).
FieldSubscriber fieldSubscriberOf(Subscriber s) {
  final phone = s.displayPhone.trim();
  final name = s.fullName.trim();
  return FieldSubscriber(
    name: name.isEmpty || name == s.username ? null : name,
    username: s.username,
    phone: phone.isEmpty ? null : phone,
    idx: (s.idx ?? '').trim().isEmpty ? null : s.idx!.trim(),
  );
}

/// سطر المشكلة للعرض: «كيبل LAN غير مربوط» · «الإشارة ‎-78 dBm».
String fieldCheckProblemText(FieldCheckProblem p) {
  final v = (p.text ?? '').trim();
  final label = fieldCheckKindText(p.kind);
  if (v.isEmpty) return label;
  return '$label ${p.kind == 'cable' ? tl(v) : v}';
}

/// يفتح «أرسل للصيانة» ويُرجع true إن أُرسل شيء.
///
/// [companyKey] (١١ ديسمبر — «كل الشركات»): شركة صفّ المشترك، تؤخذ لحظة الفتح ولا تتبدّل بعدها — أنواعها وفريقها ومهمّتها عندها
/// هي. null ⇒ المفتوحة كما كان. الدفعة للمفتوحة وحدها (الخادم لا يوجّهها): شركةٌ بمفتاحها ⇒ مشتركٌ واحد، وإلّا لا يُفتح شيء.
Future<bool> showFieldCheckSendSheet(
  BuildContext context,
  List<FieldCheckItem> items, {
  FieldOpenTask? open,
  int openCount = 0,
  String? companyKey,
}) async {
  if (items.isEmpty) return false;
  if (companyKey != null && items.length != 1) return false;
  final r = await showFieldSheet<bool>(
      context, FieldCheckSendSheet(items: items, open: open, openCount: openCount, companyKey: companyKey));
  return r == true;
}

/// «أرسل للصيانة»: مشتركٌ واحد ([items] واحد — ومعه مهمّته المفتوحة إن كانت، [open]) أو دفعةٌ من «الفحص العامّ».
///   • النوع: «حسب المشكلة» افتراضاً — أوّل نوعٍ فعّال يربط مشاكله (من «الأنواع»)، وإلّا أوّل نوع صيانة؛ أو نوعٌ يختاره.
///   • الإسناد: «حسب النوع» افتراضاً — النوع التلقائيّ لشخصه أو للأقلّ شغلاً من الفنّيّين، واليدويّ «بانتظار إسنادك»؛ أو شخصٌ يختاره.
///   • «عاجلة» (للواحد): كيبلٌ مفصول أو ضوءٌ شبه مقطوع افتراضاً — تتقدّم بقائمة الفنّي.
/// تُرجع true إن أُرسل شيء (أو أُضيفت القراءة لمفتوحة).
class FieldCheckSendSheet extends StatefulWidget {
  const FieldCheckSendSheet({super.key, required this.items, this.open, this.openCount = 0, this.companyKey});
  final List<FieldCheckItem> items;

  /// شركة صفّ المشترك في «كل الشركات» (null ⇒ المفتوحة) — كلّ نداءٍ في الشيت لها.
  final String? companyKey;

  /// مهمّة المشترك المفتوحة (للواحد).
  final FieldOpenTask? open;

  /// للدفعة: كم منهم عنده مهمّةٌ مفتوحة الآن.
  final int openCount;

  /// دفعةٌ واحدة إلى الخادم ١٠٠ على الأكثر (BULK_LIMIT) — والأكثر يُرسل على دفعات.
  static const chunk = 100;

  @override
  State<FieldCheckSendSheet> createState() => _FieldCheckSendSheetState();
}

class _FieldCheckSendSheetState extends State<FieldCheckSendSheet> {
  List<FieldType>? _types;
  List<FieldStaff>? _staff;
  String? _loadError;

  /// اختيار المدير — null = الافتراض («حسب المشكلة» / «حسب النوع»).
  int? _typeId;
  int? _staffId;
  late bool _urgent = fieldCheckUrgent(_single?.problems ?? const []);
  final _note = TextEditingController();
  bool _busy = false;

  /// تقدّم الدفعات الكبيرة: «أُرسل 100 من 240».
  int _sent = 0;

  FieldCheckItem? get _single => widget.items.length == 1 ? widget.items.first : null;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLists());
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _loadLists() async {
    final co = widget.companyKey;
    final (types, staff) = await (FieldTeamApi.types(company: co), FieldTeamApi.staff(company: co)).wait;
    if (!mounted) return;
    setState(() {
      _types = types.items?.where((t) => t.isActive).toList();
      _staff = (staff.items ?? const <FieldStaff>[]).where((s) => s.isActive).toList();
      _loadError = types.items == null ? (types.error ?? tl('تعذّر جلب الأنواع')) : null;
    });
  }

  /// نوع المهمّة كما يختاره الخادم (typeForCheck): المختار، وإلّا أوّل نوعٍ فعّال يربط أيّاً من المشاكل، وإلّا أوّل نوعٍ يربط
  /// تذاكر «الإنترنت/الجهاز»، وإلّا أوّل نوع.
  FieldType? _routeFor(Iterable<FieldCheckProblem> ps) {
    final live = _types ?? const <FieldType>[];
    if (live.isEmpty) return null;
    final kinds = {for (final p in ps) p.kind};
    for (final t in live) {
      if (t.checkKinds.any(kinds.contains)) return t;
    }
    for (final t in live) {
      if (t.ticketCategories.any((c) => c == 'internet' || c == 'device')) return t;
    }
    return live.first;
  }

  FieldType? _typeById(int? id) {
    for (final t in _types ?? const <FieldType>[]) {
      if (t.id == id) return t;
    }
    return null;
  }

  FieldStaff? _staffById(int? id) {
    for (final s in _staff ?? const <FieldStaff>[]) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// أنواع الدفعة كما تُوجَّه (بلا اختيار): نوعٌ واحد أو أكثر.
  List<FieldType> get _routedTypes {
    final chosen = _typeById(_typeId);
    if (chosen != null) return [chosen];
    final out = <FieldType>[];
    for (final it in widget.items) {
      final t = _routeFor(it.problems);
      if (t != null && !out.any((x) => x.id == t.id)) out.add(t);
    }
    return out;
  }

  /// ما يصير إليه الإسناد حين لا يختار شخصاً — لنوعٍ واحد.
  String _autoText(FieldType? t) {
    if (t == null) return tl('حسب النوع');
    if (!t.isAuto) return tl('بانتظار إسنادك (النوع يدويّ)');
    if (t.isLeast) return tl('الأقلّ شغلاً من الفنّيّين');
    final s = _staffById(t.defaultStaffId);
    return s == null ? tl('بانتظار إسنادك (شخص النوع ليس بالفريق)') : s.fullName;
  }

  bool get _ready => !_busy && _types != null && _types!.isNotEmpty && _staff != null;

  Future<void> _pickType() async {
    final kinds = {for (final it in widget.items) ...it.problems.map((p) => p.kind)};
    final r = await showFieldPickSheet<int>(
      context,
      title: tl('النوع'),
      subtitle: tl('«حسب المشكلة»: النوع المربوط بمشاكل الفحص من «الأنواع»'),
      icon: LucideIcons.clipboardList300,
      selected: _typeId,
      options: [
        FieldPickOption<int>(value: null, label: tl('حسب المشكلة'), icon: LucideIcons.wandSparkles300),
        for (final t in _types ?? const <FieldType>[])
          FieldPickOption<int>(
            value: t.id,
            label: t.name,
            sub: t.checkKinds.any(kinds.contains) ? tl('مربوطٌ بمشاكل الفحص هذه') : null,
            icon: LucideIcons.clipboardList300,
          ),
      ],
    );
    if (r != null && mounted) setState(() => _typeId = r.value);
  }

  Future<void> _pickStaff() async {
    final routed = _routedTypes;
    final r = await showFieldPickSheet<int>(
      context,
      title: tl('إسناد إلى'),
      subtitle: tl('«حسب النوع»: تلقائيّاً كما في «الأنواع» — أو اختر شخصاً يصله إشعارها فوراً'),
      icon: LucideIcons.userCheck300,
      selected: _staffId,
      options: [
        FieldPickOption<int>(
          value: null,
          label: tl('حسب النوع'),
          sub: routed.length == 1 ? _autoText(routed.first) : tl('تلقائيّاً حسب نوع كلّ مهمّة'),
          icon: LucideIcons.zap300,
        ),
        for (final s in _staff ?? const <FieldStaff>[])
          FieldPickOption<int>(
            value: s.id,
            label: s.fullName,
            sub: s.activeTasks > 0 ? tl('{0} · عنده {1} جارية', [s.roleLabel, s.activeTasks]) : s.roleLabel,
            icon: LucideIcons.hardHat300,
          ),
      ],
    );
    if (r != null && mounted) setState(() => _staffId = r.value);
  }

  Future<void> _openTask(int id) async {
    await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => FieldTaskScreen(taskId: id, companyKey: widget.companyKey)));
  }

  Future<void> _submit() async {
    if (!_ready) return;
    final one = _single;
    setState(() {
      _busy = true;
      _sent = 0;
    });
    if (one != null) {
      // «كل الشركات»: مرجع نافذة المشترك في شركته أوّلاً (الخادم يطلبه للمهمّة الموجَّهة) — بلا مفتاح لا نداء
      await MergedOps.ensureSubjectAt(widget.companyKey, one.subscriber.idx);
      final r = await FieldTeamApi.fromCheck(
        subscriber: one.subscriber,
        problems: one.problems,
        typeId: _typeId,
        staffId: _staffId,
        urgent: _urgent,
        note: _note.text,
        company: widget.companyKey,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      final t = r.task;
      if (r.error != null || t == null) {
        showSheetSnack(context, r.error ?? tl('تعذّر الإرسال للصيانة'), isError: true);
        return;
      }
      final who = (t.assignedStaffName ?? '').trim();
      showSheetSnack(
        context,
        r.existed
            ? tl('عنده مهمّة مفتوحة #{0} — أُضيفت القراءة لسجلّها', [t.id])
            : who.isNotEmpty
                ? tl('أُرسل للصيانة — مهمّة #{0} لـ{1}', [t.id, who])
                : tl('أُرسل للصيانة — مهمّة #{0} بانتظار الإسناد', [t.id]),
      );
      Navigator.of(context).pop(true);
      return;
    }
    var created = 0;
    var existed = 0;
    var failed = 0;
    String? error;
    final all = widget.items;
    for (var i = 0; i < all.length; i += FieldCheckSendSheet.chunk) {
      final part = all.sublist(i, math.min(i + FieldCheckSendSheet.chunk, all.length));
      final r = await FieldTeamApi.fromCheckBulk(items: part, typeId: _typeId, staffId: _staffId);
      if (!mounted) return;
      if (r.error != null) {
        // دفعةٌ لم تصل ⇒ لا نكمل: ما بعدها لم يُرسل، ويُعاد الإرسال لاحقاً (المفتوح لا يتكرّر)
        error = r.error;
        failed += all.length - i;
        break;
      }
      created += r.created;
      existed += r.existed;
      failed += r.failed;
      setState(() => _sent = i + part.length);
    }
    setState(() => _busy = false);
    final parts = <String>[
      if (created > 0) tl('أُرسل للصيانة: {0}', [created]),
      if (existed > 0) tl('{0} عندهم مهمّة مفتوحة (أُضيفت القراءة)', [existed]),
      if (failed > 0) tl('تعذّر {0}', [failed]),
    ];
    final msg = [parts.join(' · '), if (error != null) error].where((x) => x.isNotEmpty).join(' — ');
    showSheetSnack(context, msg.isEmpty ? tl('تعذّر الإرسال للصيانة') : msg,
        isError: created + existed == 0, duration: const Duration(seconds: 5));
    if (created + existed > 0) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final one = _single;
    final n = widget.items.length;
    final loading = (_types == null && _loadError == null) || _staff == null;
    final routed = _routedTypes;
    final chosenType = _typeById(_typeId);
    final staff = _staffById(_staffId);
    final typeText = chosenType?.name ??
        (routed.length == 1 ? tl('حسب المشكلة: {0}', [routed.first.name]) : tl('حسب مشكلة كلّ مشترك'));
    final linked = chosenType == null &&
        routed.isNotEmpty &&
        widget.items.every((it) => (_routeFor(it.problems)?.checkKinds ?? const []).any((k) => it.problems.any((p) => p.kind == k)));
    final staffText = staff?.fullName ??
        (routed.length == 1 ? tl('حسب النوع: {0}', [_autoText(routed.first)]) : tl('حسب نوع كلّ مهمّة'));
    final busyLabel = n > FieldCheckSendSheet.chunk && _busy ? tl('أُرسل {0} من {1}', [_sent, n]) : null;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.hardHat300,
        title: one == null ? tl('أرسل {0} مشتركاً للصيانة', [n]) : tl('أرسل للصيانة'),
        // «كل الشركات»: اسم الشركة مع المشترك — المهمّة تذهب لفريق شركةٍ يراها المدير قبل الإرسال
        subtitle: one == null
            ? tl('مهمّة صيانةٍ لكلّ مشتركٍ بمشاكل فحصه — ومن عنده مهمّةٌ مفتوحة تُضاف قراءته لسجلّها')
            : MergedOps.withCompany(iso(one.subscriber.title ?? one.subscriber.username ?? ''), widget.companyKey),
        subtitleMaxLines: 3,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('field-check-send-submit'),
        label: busyLabel ?? (one == null ? tl('أرسل {0} للصيانة', [n]) : tl('أرسل للصيانة')),
        icon: LucideIcons.send300,
        busy: _busy,
        enabled: _ready,
        onPressed: _ready ? _submit : null,
      ),
      body: loading
          ? const Padding(padding: EdgeInsets.symmetric(vertical: Sp.huge), child: Center(child: CircularProgressIndicator()))
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (_loadError != null) ...[
                FieldNote(
                  key: const ValueKey('field-check-send-error'),
                  icon: LucideIcons.circleX300,
                  tone: AppTone.danger,
                  text: _loadError!,
                ),
                const SizedBox(height: Sp.md),
              ] else if ((_types ?? const []).isEmpty) ...[
                FieldNote(
                  key: const ValueKey('field-check-send-no-type'),
                  icon: LucideIcons.triangleAlert300,
                  tone: AppTone.warning,
                  title: tl('لا نوع مهمّةٍ للصيانة'),
                  text: tl('أضف نوعاً من «الصيانة والمبيعات ← الأنواع» واربطه بمشاكل الفحص، ثمّ أرسل.'),
                ),
                const SizedBox(height: Sp.md),
              ],
              if (one != null && widget.open != null) ...[
                _OpenTaskNote(task: widget.open!, onOpen: () => unawaited(_openTask(widget.open!.id))),
                const SizedBox(height: Sp.md),
              ],
              if (one == null && widget.openCount > 0) ...[
                FieldNote(
                  key: const ValueKey('field-check-send-open-count'),
                  icon: LucideIcons.info300,
                  text: tl('{0} منهم عندهم مهمّة مفتوحة — تُضاف القراءة لسجلّها ولا تُفتح ثانية', [widget.openCount]),
                ),
                const SizedBox(height: Sp.md),
              ],
              SheetSection(
                label: one == null ? tl('المشاكل') : tl('مشاكل الفحص'),
                child: _ProblemsBox(items: widget.items),
              ),
              const SizedBox(height: Sp.md),
              SheetSection(
                label: tl('النوع'),
                // بلا مشاكل (لا قراءة) ⇒ لا «مربوط/غير مربوط» — النوع أوّل نوع صيانة
                footnote: chosenType != null || widget.items.every((it) => it.problems.isEmpty)
                    ? null
                    : linked
                        ? tl('مربوطٌ بمشاكل الفحص من «الأنواع»')
                        : tl('لا نوع مربوطٌ بهذه المشاكل — اربطه من «الأنواع» فتصل لنوعها'),
                child: FieldPickerBox(
                  key: const ValueKey('field-check-send-type'),
                  icon: LucideIcons.tag300,
                  text: typeText,
                  placeholder: tl('حسب المشكلة'),
                  onTap: _busy || (_types ?? const []).isEmpty ? null : _pickType,
                ),
              ),
              const SizedBox(height: Sp.md),
              SheetSection(
                label: tl('إسناد إلى'),
                footnote: staff != null ? tl('يصله إشعارها فوراً') : null,
                child: FieldPickerBox(
                  key: const ValueKey('field-check-send-staff'),
                  icon: LucideIcons.userCheck300,
                  text: staffText,
                  placeholder: tl('حسب النوع'),
                  onTap: _busy || _staff == null ? null : _pickStaff,
                ),
              ),
              if (one != null) ...[
                const SizedBox(height: Sp.md),
                SheetSwitchRow(
                  key: const ValueKey('field-check-send-urgent'),
                  icon: LucideIcons.siren300,
                  label: tl('عاجلة'),
                  footnote: tl('تتقدّم بقائمة الفنّي — افتراضاً للكيبل المفصول والضوء شبه المقطوع'),
                  value: _urgent,
                  onChanged: (v) => setState(() => _urgent = v),
                ),
                const SizedBox(height: Sp.md),
                SheetSection(
                  label: tl('ملاحظة للفنّي (اختياريّ)'),
                  child: FieldTextBox(
                    key: const ValueKey('field-check-send-note'),
                    controller: _note,
                    icon: LucideIcons.fileText300,
                    hint: tl('ما يحتاج أن يعرفه قبل أن يصل'),
                    minLines: 2,
                    maxLines: 4,
                    maxLength: 1000,
                  ),
                ),
              ],
            ]),
    );
  }
}

/// «عنده مهمّة مفتوحة #N»: حالها ومن عندها، و«فتح المهمّة».
class _OpenTaskNote extends StatelessWidget {
  const _OpenTaskNote({required this.task, required this.onOpen});
  final FieldOpenTask task;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      key: const ValueKey('field-check-send-open'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.brandSoftBg,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.brandSoftBorder),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(LucideIcons.hardHat300, size: 18, color: AppColors.brand),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Wrap(spacing: Sp.sm, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(tl('عنده مهمّة مفتوحة #{0}', [task.id]), style: AppType.bodyBold(color: AppColors.textHi)),
              FieldStatusPill(status: task.status, label: task.statusLabel),
              if (task.urgent) FieldPill(label: tl('عاجلة'), tone: AppTone.danger, icon: LucideIcons.siren300),
            ]),
          ),
        ]),
        const SizedBox(height: Sp.x6),
        Text(
          isoJoin([
            if ((task.typeName ?? '').isNotEmpty) task.typeName!,
            (task.staffName ?? '').isNotEmpty ? task.staffName! : tl('بلا إسناد'),
          ], ' · '),
          style: AppType.micro(color: AppColors.textMid),
        ),
        const SizedBox(height: Sp.x6),
        Text(tl('الإرسال يضيف هذه القراءة لسجلّها ولا يفتح مهمّةً ثانية'),
            style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.5)),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(
            key: const ValueKey('field-check-send-open-task'),
            onPressed: onOpen,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(tl('فتح المهمّة'), style: AppType.label(color: AppColors.brand).copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(width: 2),
              Icon(tlChevronFwd, size: 15, color: AppColors.brand),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// المشاكل: للواحد سطرٌ لكلّ مشكلةٍ بقيمتها؛ للدفعة عددُ كلّ نوع.
class _ProblemsBox extends StatelessWidget {
  const _ProblemsBox({required this.items});
  final List<FieldCheckItem> items;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final pills = <Widget>[];
    if (items.length == 1) {
      for (final p in items.first.problems) {
        pills.add(FieldPill(label: fieldCheckProblemText(p), tone: AppTone.danger, dot: true));
      }
    } else {
      final counts = <String, int>{};
      for (final it in items) {
        for (final p in it.problems) {
          counts[p.kind] = (counts[p.kind] ?? 0) + 1;
        }
      }
      for (final k in kFieldCheckKindKeys) {
        final c = counts[k];
        if (c != null) pills.add(FieldPill(label: '${fieldCheckKindText(k)} · $c', tone: AppTone.danger, dot: true));
      }
    }
    return Container(
      key: const ValueKey('field-check-send-problems'),
      width: double.infinity,
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: pills.isEmpty
          ? Text(tl('لا مشكلة في آخر فحص — تُرسل بلا قراءة'), style: AppType.label(color: AppColors.textMid))
          : Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: pills),
    );
  }
}

/// شارة «بالصيانة» لمشتركٍ عنده مهمّةٌ مفتوحة: رقمها وحالها (وعاجلة) — تفتح المهمّة.
class FieldOpenTaskBadge extends StatelessWidget {
  const FieldOpenTaskBadge({super.key, required this.task, this.onTap});
  final FieldOpenTask task;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final tone = task.urgent ? AppTone.danger : fieldStatusTone(task.status);
    return Material(
      color: tone.softBg,
      borderRadius: BorderRadius.circular(R.pill),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.pill),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 28),
          padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.pill),
            border: Border.all(color: tone.softBorder),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(LucideIcons.hardHat300, size: 13, color: tone.onSoft),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                tl('بالصيانة #{0} · {1}', [task.id, task.statusLabel]),
                maxLines: 2,
                style: AppType.micro(color: tone.onSoft).copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            if (task.urgent) ...[
              const SizedBox(width: 4),
              Text(tl('عاجلة'), style: AppType.micro(color: AppColors.error).copyWith(fontWeight: FontWeight.w700)),
            ],
          ]),
        ),
      ),
    );
  }
}
