import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/field_team_api.dart';
import '../../core/util/bidi.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'field_check_send.dart' show fieldCheckKindText;
import 'field_team_widgets.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// حدود الإعدادات (server/fieldTeam/checks.js SETTINGS_LIMITS — الخادم يرفض ما خرج عنها).
abstract final class FieldCheckLimits {
  static const signalMin = -95;
  static const signalMax = -50;
  static const hourFromMax = 23;
  static const hourToMax = 24;
  static const maxOpenMax = 50;
  static const reopenMax = 30;
}

/// سطر الحال تحت «مهامّ الفحص التلقائيّة»: مطفأ، أو ما يُنشئ مهمّةً وساعات الإسناد.
String fieldCheckSettingsLine(FieldCheckSettings s) {
  if (!s.autoOn) return tl('مطفأ — تُرسل المشاكل للصيانة يدويّاً من «الفحص العامّ» وصفحة المشترك');
  final kinds = [
    for (final k in kFieldCheckKindKeys)
      if (s.kinds.contains(k)) k == 'signal' ? tl('{0} (أضعف من {1})', [fieldCheckKindText(k), iso('${s.signalDbm} dBm')]) : fieldCheckKindText(k),
  ];
  return tl('مفعّل · {0} · الإسناد {1}–{2}', [
    kinds.isEmpty ? tl('لا مشكلة مختارة') : kinds.join('، '),
    iso('${s.hourFrom}:00'),
    iso('${s.hourTo}:00'),
  ]);
}

/// تحذير «تنبيه المشترك»: التلقائيّ يحتاجه مفعّلاً بوضعٍ غير «يدويّ» (المحرّك لا يتابع الحالات فيه). null = جاهز أو لا نعرف.
String? fieldCheckAlertsWarning(FieldCheckSettingsData d) {
  if (d.alertsReady != false) return null;
  return d.alertsEnabled == false
      ? tl('«تنبيه المشترك» مطفأ — التلقائيّ يعمل حين تفعّله بوضع «بموافقتي» أو «تلقائيّ» (الإعدادات ← تنبيه المشترك).')
      : tl('«تنبيه المشترك» بوضع «يدويّ» — التلقائيّ يعمل بوضع «بموافقتي» أو «تلقائيّ» (الإعدادات ← تنبيه المشترك).');
}

/// بطاقة «مهامّ الفحص التلقائيّة» في «الأنواع»: حالها، و«الإعدادات» (مدير الصفحة وحده — الموظّف يراها مقفلة بمكانها).
class FieldCheckSettingsCard extends StatefulWidget {
  const FieldCheckSettingsCard({super.key, required this.tick, this.company, this.lockReason});

  /// يتغيّر مع تحديث القسم ⇒ تُعاد القراءة.
  final int tick;

  /// شركة القسم في «كل الشركات» (null ⇒ المفتوحة).
  final String? company;

  /// سبب قفل الحفظ لشركة القسم («كل الشركات») — null: يحكم canEdit من الخادم كما كان.
  final String? lockReason;

  @override
  State<FieldCheckSettingsCard> createState() => _FieldCheckSettingsCardState();
}

class _FieldCheckSettingsCardState extends State<FieldCheckSettingsCard> {
  FieldCheckSettingsData? _data;
  String? _error;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant FieldCheckSettingsCard old) {
    super.didUpdateWidget(old);
    if (old.tick != widget.tick) unawaited(_load());
  }

  Future<void> _load() async {
    final seq = ++_seq;
    final r = await FieldTeamApi.checkSettings(company: widget.company);
    if (!mounted || seq != _seq) return;
    setState(() {
      if (r.data != null) {
        _data = r.data;
        _error = null;
      } else if (_data == null) {
        _error = r.error;
      }
    });
  }

  Future<void> _edit() async {
    final d = _data;
    if (d == null) return;
    final lock = widget.lockReason;
    if (lock != null) {
      fieldLockedTap(context, lock);
      return;
    }
    if (!d.canEdit) {
      // الإعدادات من صفحة الفريق (الصفحة تستخدم فريق غيرها) ⇒ سببها اسم تلك الصفحة، وإلّا «للمدير وحده»
      fieldLockedTap(context, fieldAdminReason(d.team));
      return;
    }
    final saved = await showFieldSheet<FieldCheckSettingsData>(context, FieldCheckSettingsSheet(data: d, company: widget.company));
    if (saved != null && mounted) setState(() => _data = saved);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final d = _data;
    final warn = d == null ? null : fieldCheckAlertsWarning(d);
    return FieldCard(
      key: const ValueKey('field-check-settings-card'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FieldSectionHead(
          icon: LucideIcons.radar300,
          tone: d?.settings.autoOn == true ? AppTone.success : AppTone.neutral,
          title: tl('مهامّ الفحص التلقائيّة'),
          desc: d != null
              ? fieldCheckSettingsLine(d.settings)
              : _error != null
                  ? tl('تعذّرت قراءة الإعدادات — اسحب للتحديث')
                  : tl('جارٍ التحميل…'),
        ),
        if (d?.settings.autoOn == true && warn != null) ...[
          const SizedBox(height: Sp.md),
          FieldNote(key: const ValueKey('field-check-settings-warn'), icon: LucideIcons.triangleAlert300, tone: AppTone.warning, text: warn),
        ],
        const SizedBox(height: Sp.md),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FieldOutlineButton(
            key: const ValueKey('field-check-settings-edit'),
            icon: d == null || (d.canEdit && widget.lockReason == null) ? LucideIcons.settings2300 : LucideIcons.lock300,
            label: tl('الإعدادات'),
            onTap: d == null ? null : () => unawaited(_edit()),
          ),
        ),
      ]),
    );
  }
}

/// «مهامّ الفحص التلقائيّة»: بعد تأكيد المشكلة (قراءتان سيّئتان — محرّك «تنبيه المشترك») تُنشأ مهمّة صيانةٍ بنوعها وتُسند بتوزيعه،
/// والمشترك لا يُبلَّغ بها، ورسالة تنبيهه التلقائيّة تتوقّف ما دامت مفتوحة. تُرجع الإعدادات بعد الحفظ.
class FieldCheckSettingsSheet extends StatefulWidget {
  const FieldCheckSettingsSheet({super.key, required this.data, this.company});
  final FieldCheckSettingsData data;

  /// شركة القسم في «كل الشركات» (null ⇒ المفتوحة).
  final String? company;

  @override
  State<FieldCheckSettingsSheet> createState() => _FieldCheckSettingsSheetState();
}

class _FieldCheckSettingsSheetState extends State<FieldCheckSettingsSheet> {
  late FieldCheckSettings _s = widget.data.settings;
  bool _busy = false;

  bool get _hoursOk => _s.hourFrom < _s.hourTo;
  bool get _ok => !_busy && _hoursOk;

  void _set(FieldCheckSettings s) => setState(() => _s = s);

  Future<void> _save() async {
    if (!_ok) return;
    setState(() => _busy = true);
    final r = await FieldTeamApi.saveCheckSettings(_s, company: widget.company);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.data == null) {
      showSheetSnack(context, r.error ?? tl('تعذّر حفظ الإعدادات'), isError: true);
      return;
    }
    showSheetSnack(context, r.data!.settings.autoOn ? tl('حُفظت — المهامّ التلقائيّة مفعّلة') : tl('حُفظت — المهامّ التلقائيّة مطفأة'));
    Navigator.of(context).pop(r.data);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = _s;
    final warn = fieldCheckAlertsWarning(widget.data);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.radar300,
        title: tl('مهامّ الفحص التلقائيّة'),
        subtitle: tl('مشكلةٌ تأكّدت بقراءتين ⇒ مهمّة صيانةٍ بنوعها لمن يختاره توزيع النوع — والمشترك لا يُبلَّغ بها'),
        subtitleMaxLines: 3,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('field-check-settings-save'),
        label: tl('حفظ'),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: _ok,
        onPressed: _ok ? _save : null,
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SheetSwitchRow(
          key: const ValueKey('field-check-auto'),
          icon: LucideIcons.zap300,
          label: tl('أنشئ المهامّ تلقائيّاً من الفحص'),
          footnote: tl('مهمّةٌ مفتوحة واحدة للمشترك — المتكرّر يُضاف لسجلّها، ورسالة تنبيهه التلقائيّة تتوقّف حتى تُغلق'),
          value: s.autoOn,
          onChanged: (v) => _set(s.copyWith(autoOn: v)),
        ),
        if (s.autoOn && warn != null) ...[
          const SizedBox(height: Sp.md),
          FieldNote(icon: LucideIcons.triangleAlert300, tone: AppTone.warning, text: warn),
        ],
        const SizedBox(height: Sp.lg),
        SheetSection(
          label: tl('المشاكل التي تُنشئ مهمّة'),
          footnote: tl('CCQ والحرارة يتذبذبان — أرسلهما يدويّاً بـ«أرسل للصيانة»'),
          child: Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
            for (final k in kFieldCheckKindKeys)
              FieldToggleChip(
                key: ValueKey('field-check-kind-$k'),
                label: fieldCheckKindText(k),
                on: s.kinds.contains(k),
                onTap: () => _set(s.copyWith(
                  kinds: s.kinds.contains(k)
                      ? [for (final x in s.kinds) if (x != k) x]
                      : [for (final x in kFieldCheckKindKeys) if (x == k || s.kinds.contains(x)) x],
                )),
              ),
          ]),
        ),
        if (s.kinds.contains('signal')) ...[
          const SizedBox(height: Sp.md),
          FieldStepRow(
            key: const ValueKey('field-check-signal'),
            label: tl('الإشارة أضعف من'),
            footnote: tl('«ضعيفة جدّاً» وحدها — حدّ «تنبيه المشترك» منفصلٌ عنه'),
            value: s.signalDbm,
            text: iso('${s.signalDbm} dBm'),
            min: FieldCheckLimits.signalMin,
            max: FieldCheckLimits.signalMax,
            onChanged: (v) => _set(s.copyWith(signalDbm: v)),
          ),
        ],
        const SizedBox(height: Sp.lg),
        SheetSection(
          label: tl('ساعات الإسناد (بتوقيت بغداد)'),
          footnote: _hoursOk ? tl('ما يُنشأ خارجها ينتظر أوّل ساعةٍ منها') : null,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FieldStepRow(
              key: const ValueKey('field-check-hour-from'),
              label: tl('من'),
              value: s.hourFrom,
              text: iso('${s.hourFrom}:00'),
              min: 0,
              max: FieldCheckLimits.hourFromMax,
              onChanged: (v) => _set(s.copyWith(hourFrom: v)),
            ),
            const SizedBox(height: Sp.sm),
            FieldStepRow(
              key: const ValueKey('field-check-hour-to'),
              label: tl('إلى'),
              value: s.hourTo,
              text: iso('${s.hourTo}:00'),
              min: 1,
              max: FieldCheckLimits.hourToMax,
              onChanged: (v) => _set(s.copyWith(hourTo: v)),
            ),
            if (!_hoursOk) ...[
              const SizedBox(height: Sp.x6),
              Text(tl('«إلى» بعد «من»'),
                  key: const ValueKey('field-check-hours-error'), style: AppType.micro(color: AppColors.error)),
            ],
          ]),
        ),
        const SizedBox(height: Sp.lg),
        FieldStepRow(
          key: const ValueKey('field-check-max-open'),
          label: tl('سقف المهامّ الجارية للفنّي'),
          footnote: tl('من بلغه يُتخطّى للتالي، وإن بلغه الكلّ تنتظر حتى يفرغ أحد'),
          value: s.maxOpen,
          text: '${s.maxOpen}',
          min: 1,
          max: FieldCheckLimits.maxOpenMax,
          onChanged: (v) => _set(s.copyWith(maxOpen: v)),
        ),
        const SizedBox(height: Sp.md),
        FieldStepRow(
          key: const ValueKey('field-check-reopen'),
          label: tl('تكرّرت بعد إنجازها خلال (يوم)'),
          footnote: tl('تُعاد فتح المهمّة المنجزة بدل مهمّةٍ جديدة — 0: جديدةٌ دائماً'),
          value: s.reopenDays,
          text: '${s.reopenDays}',
          min: 0,
          max: FieldCheckLimits.reopenMax,
          onChanged: (v) => _set(s.copyWith(reopenDays: v)),
        ),
        const SizedBox(height: Sp.md),
        SheetSwitchRow(
          key: const ValueKey('field-check-cancel-ok'),
          icon: LucideIcons.circleCheck300,
          label: tl('تُلغى إن عاد سليماً قبل إسنادها'),
          footnote: tl('للمهامّ التلقائيّة وحدها — ما أُسند يبقى عند الفنّي ويصله أنّه عاد سليماً'),
          value: s.cancelOnOk,
          onChanged: (v) => _set(s.copyWith(cancelOnOk: v)),
        ),
      ]),
    );
  }
}

/// رقمٌ بزرّي «−» و«+» ضمن حدّه (لا كتابة: لا رقم خارج الحدود يصل الخادم).
class FieldStepRow extends StatelessWidget {
  const FieldStepRow({
    super.key,
    required this.label,
    required this.value,
    required this.text,
    required this.min,
    required this.max,
    required this.onChanged,
    this.footnote,
  });
  final String label;
  final String? footnote;
  final int value;
  final String text;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    Widget btn(IconData icon, bool enabled, int to, String k) => Material(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.md),
          child: InkWell(
            key: ValueKey('${key is ValueKey ? (key! as ValueKey).value : 'step'}-$k'),
            borderRadius: BorderRadius.circular(R.md),
            onTap: enabled ? () => onChanged(to) : null,
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(R.md),
                border: Border.all(color: AppColors.controlBorder),
              ),
              child: Icon(icon, size: 18, color: enabled ? AppColors.textHi : AppColors.textLow),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
            if ((footnote ?? '').isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(footnote!, style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.5)),
            ],
          ]),
        ),
        const SizedBox(width: Sp.sm),
        btn(LucideIcons.minus300, value > min, value - 1, 'minus'),
        Container(
          constraints: const BoxConstraints(minWidth: 64),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: Sp.x6),
          child: Text(text, maxLines: 1, style: AppType.bodyBold(color: AppColors.textHi)),
        ),
        btn(LucideIcons.plus300, value < max, value + 1, 'plus'),
      ]),
    );
  }
}

/// حبّة اختيارٍ تُشعل وتُطفأ (مشاكل الفحص) — المأخوذ بنوعٍ آخر مقفلٌ باسمه ([owner]).
class FieldToggleChip extends StatelessWidget {
  const FieldToggleChip({super.key, required this.label, required this.on, required this.onTap, this.owner});
  final String label;
  final bool on;
  final String? owner;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final taken = owner != null;
    final fg = on ? AppColors.brand : (taken ? AppColors.textLow : AppColors.textMid);
    return Material(
      color: on ? AppColors.brandSoftBg : AppColors.surface,
      borderRadius: BorderRadius.circular(R.pill),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.pill),
        onTap: taken ? null : onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.x6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.pill),
            border: Border.all(color: on ? AppColors.brand : AppColors.controlBorder, width: on ? BW.selected : BW.normal),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (on) ...[Icon(LucideIcons.check300, size: 14, color: fg), const SizedBox(width: 4)],
            if (taken) ...[Icon(LucideIcons.lock300, size: 13, color: fg), const SizedBox(width: 4)],
            Flexible(
              child: Text(
                taken ? '$label · $owner' : label,
                maxLines: 2,
                style: AppType.label(color: fg).copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
