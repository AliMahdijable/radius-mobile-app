import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/wa_send_settings_api.dart';
import '../../core/i18n/tl.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../services/permissions_service.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';

/// «إعدادات الإرسال» (١٥ ديسمبر — المالك: «نخلي الشيء اختياري للوكيل وننطيه تنبيهات وتحذيرات … احنا نخلي السقف الآمن»، ثمّ
/// «لاتخلي هو يوافق»). لرسائل الأرقام الجديدة وحدها: «تلقائي» (الإرسال الذكي كما هو — الموصى به) أو «مخصّص» ضمن حدود الخادم:
/// سقفه حتى حدّه الآمن (لا فوقه أبداً)، الفاصل (هادئ/عاديّ/أسرع)، الدفعة بالساعة، وساعات الإرسال. كلّ تغييرٍ يعرض المؤشّر من
/// الخادم (معاينةٌ بلا حفظ)، والحفظ بزرّه. الموظّف بلا «ربط الواتساب» يراها مقفلةً (لا يحفظ).
class WaSendSettingsSheet extends StatefulWidget {
  const WaSendSettingsSheet({super.key, required this.initial});

  final WaSendSettings initial;

  static const previewDebounce = Duration(milliseconds: 400);

  @override
  State<WaSendSettingsSheet> createState() => _WaSendSettingsSheetState();
}

String waSendHourLabel(int h) {
  if (h == 12) return tl('12 ظهراً');
  if (h == 24 || h == 0) return tl('منتصف الليل');
  return h < 12 ? tl('{0} صباحاً', ['$h']) : tl('{0} مساءً', ['${h - 12}']);
}

class _WaSendSettingsSheetState extends State<WaSendSettingsSheet> {
  late WaSendSettings _s = widget.initial;
  late bool _custom = widget.initial.custom;
  late int _cap = widget.initial.prefs.cap ?? widget.initial.cap.$2;
  late String _gap = widget.initial.prefs.gap;
  late int _meal = widget.initial.prefs.meal ?? widget.initial.autoMeal;
  late int _start = widget.initial.prefs.startHour ?? widget.initial.autoStart;
  late int _stop = widget.initial.prefs.stopHour ?? widget.initial.autoStop;
  /// ما اختاره الوكيل صراحةً (من قبل أو الآن) — يُحفظ؛ والباقي تلقائيّ.
  late final Set<String> _touched = {
    if (widget.initial.prefs.cap != null) 'cap',
    if (widget.initial.prefs.meal != null) 'meal',
    if (widget.initial.prefs.startHour != null) 'start',
    if (widget.initial.prefs.stopHour != null) 'stop',
  };
  bool _saving = false;
  Timer? _debounce;
  int _seq = 0;

  bool get _locked => Perms.isEmployee && !Perms.has('whatsapp.connect');

  /// المسودّة: ما لم يلمسه يبقى تلقائيّاً؛ والسقف عند حدّه الأعلى = «يتبع حدّك الآمن» (يصعد معه).
  WaSendPrefs get _draft => !_custom
      ? const WaSendPrefs()
      : WaSendPrefs(
          cap: _touched.contains('cap') && _cap < _s.cap.$2 ? _cap : null,
          gap: _gap,
          meal: _touched.contains('meal') ? _meal : null,
          startHour: _touched.contains('start') ? _start : null,
          stopHour: _touched.contains('stop') ? _stop : null,
        );

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _changed(String field, VoidCallback apply) {
    if (_locked) return;
    setState(() {
      apply();
      if (field.isNotEmpty) _touched.add(field);
    });
    _debounce?.cancel();
    _debounce = Timer(WaSendSettingsSheet.previewDebounce, _preview);
  }

  Future<void> _preview() async {
    final seq = ++_seq;
    final r = await WaSendSettingsApi.preview(_draft);
    if (!mounted || seq != _seq || r.data == null) return;
    setState(() => _s = r.data!);
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_locked) {
      showSheetSnack(context, tl('لا صلاحيّة لتعديل إعدادات الإرسال'), isError: true);
      return;
    }
    _debounce?.cancel();
    setState(() => _saving = true);
    final r = await WaSendSettingsApi.save(_draft);
    if (!mounted) return;
    setState(() => _saving = false);
    if (r.data != null) {
      Navigator.of(context).pop(r.data);
      return;
    }
    if (r.code == 'SEND_CAP_ABOVE_SAFE' && r.safeCap != null) setState(() => _cap = r.safeCap!);
    showSheetSnack(context, r.error ?? tl('تعذّر الحفظ'), isError: true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.gauge300,
        title: tl('إعدادات الإرسال'),
        subtitle: tl('لرسائل الأرقام الجديدة — من لم يراسلك قبل'),
        subtitleMaxLines: 2,
        onClose: () => Navigator.of(context).maybePop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _statusBox(),
          const SizedBox(height: Sp.lg),
          Opacity(
            opacity: _locked ? 0.55 : 1,
            child: SheetSegmented(
              key: const ValueKey('wa-send-mode'),
              labels: [tl('تلقائي (موصى به)'), tl('مخصّص')],
              selectedIndex: _custom ? 1 : 0,
              onSelect: (i) => _changed('', () => _custom = i == 1),
            ),
          ),
          const SizedBox(height: Sp.md),
          if (!_custom)
            Text(
              tl('حدّك يرتفع تلقائيّاً كلّ يومٍ يمرّ بلا مشكلة، والرسائل تُرسل على دفعاتٍ بالساعة من {0} إلى {1}، ويتوقّف الإرسال للأرقام الجديدة إذا نبّه واتساب رقمك.',
                  [waSendHourLabel(_s.autoStart), waSendHourLabel(_s.autoStop)]),
              key: const ValueKey('wa-send-auto-text'),
              style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.6),
            ),
          if (_custom) ..._customControls(),
          const SizedBox(height: Sp.md),
          _riskBox(),
        ],
      ),
      footer: SheetFooterBar(
        key: const ValueKey('wa-send-save'),
        label: _locked ? tl('لا صلاحيّة للتعديل') : tl('حفظ'),
        icon: _locked ? LucideIcons.lock300 : LucideIcons.check300,
        busy: _saving,
        enabled: !_locked,
        onPressed: _save,
      ),
    );
  }

  List<Widget> _customControls() {
    final capMin = _s.cap.$1.toDouble();
    final capMax = _s.cap.$2.toDouble();
    final capFollows = !_touched.contains('cap') || _cap >= _s.cap.$2;
    return [
      SheetSection(
        label: tl('سقفك اليوميّ'),
        hint: capFollows ? tl('يتبع حدّك الآمن ({0})', ['${_s.cap.$2}']) : tl('{0} رقماً جديداً', ['$_cap']),
        footnote: tl('لا يتجاوز حدّك الآمن، وحدّك يرتفع تلقائيّاً كلّ يومٍ يمرّ بلا مشكلة'),
        child: Slider(
          key: const ValueKey('wa-send-cap'),
          value: _cap.clamp(_s.cap.$1, _s.cap.$2).toDouble(),
          min: capMin,
          max: capMax > capMin ? capMax : capMin + 1,
          divisions: capMax > capMin ? (capMax - capMin).round() : 1,
          activeColor: AppColors.brand,
          inactiveColor: AppColors.border,
          onChanged: _locked || capMax <= capMin ? null : (v) => _changed('cap', () => _cap = v.round()),
        ),
      ),
      SheetSection(
        label: tl('الفاصل بين رسالتين'),
        footnote: _gapNote(),
        child: Opacity(
          opacity: _locked ? 0.55 : 1,
          child: SheetSegmented(
            key: const ValueKey('wa-send-gap'),
            labels: [for (final g in WaSendPrefs.gaps) _gapLabel(g)],
            selectedIndex: WaSendPrefs.gaps.indexOf(_gap).clamp(0, 2),
            onSelect: (i) => _changed('', () => _gap = WaSendPrefs.gaps[i]),
          ),
        ),
      ),
      SheetSection(
        label: tl('الدفعة بالساعة'),
        hint: tl('{0} رقماً جديداً', ['$_meal']),
        child: Slider(
          key: const ValueKey('wa-send-meal'),
          value: _meal.clamp(_s.meal.$1, _s.meal.$2).toDouble(),
          min: _s.meal.$1.toDouble(),
          max: _s.meal.$2.toDouble(),
          divisions: (_s.meal.$2 - _s.meal.$1).clamp(1, 100),
          activeColor: AppColors.brand,
          inactiveColor: AppColors.border,
          onChanged: _locked ? null : (v) => _changed('meal', () => _meal = v.round()),
        ),
      ),
      SheetSection(
        label: tl('ساعات الإرسال'),
        footnote: tl('لا تُرسل رسائل للأرقام الجديدة بين 11 ليلاً و7 صباحاً'),
        child: Row(children: [
          Expanded(child: _hourPicker(const ValueKey('wa-send-start'), tl('من'), _start, _s.start, (h) => _changed('start', () => _start = h))),
          const SizedBox(width: Sp.sm),
          Expanded(child: _hourPicker(const ValueKey('wa-send-stop'), tl('إلى'), _stop, _s.stop, (h) => _changed('stop', () => _stop = h))),
        ]),
      ),
      Text(
        tl('باليوم: حتى {0} رقماً جديداً على {1} دفعات، من {2} إلى {3}',
            ['${_s.effCap}', '${_s.effMealsPerDay}', waSendHourLabel(_s.effStart), waSendHourLabel(_s.effStop)]),
        key: const ValueKey('wa-send-summary'),
        style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.6),
      ),
    ];
  }

  String _gapLabel(String g) {
    final s = _s.gapSeconds[g] ?? const (30, 60);
    final name = g == 'calm' ? tl('هادئ') : (g == 'fast' ? tl('أسرع') : tl('عاديّ'));
    return '$name ${s.$1}–${s.$2}${tl('ث')}';
  }

  String _gapNote() {
    if (_gap == 'fast') return tl('الأسرع أقرب إلى نمط البرامج ويرفع خطر التقييد');
    if (_gap == 'calm') return tl('الهادئ أبطأ وأكثر أماناً لرقمك');
    return tl('بالثواني بين رسالةٍ وأخرى لرقمٍ جديد');
  }

  Widget _hourPicker(Key key, String label, int value, (int, int) range, ValueChanged<int> onPick) {
    final items = [for (var h = range.$1; h <= range.$2; h++) h];
    return Opacity(
      opacity: _locked ? 0.55 : 1,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.md),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: AppColors.border),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<int>(
            key: key,
            isExpanded: true,
            value: items.contains(value) ? value : items.first,
            items: [
              for (final h in items)
                DropdownMenuItem(
                  value: h,
                  child: Text('$label ${waSendHourLabel(h)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textHi)),
                ),
            ],
            onChanged: _locked ? null : (h) => h == null ? null : onPick(h),
          ),
        ),
      ),
    );
  }

  Widget _statusBox() {
    final whyNote = switch (_s.why) {
      'lift' => tl('رفعٌ مؤقّت من الإدارة'),
      'cool' => tl('رقمك رُبط حديثاً — حدٌّ أقلّ لمدّة 48 ساعة'),
      'ladder' => tl('يرتفع تلقائيّاً كلّ يومٍ يمرّ بلا مشكلة'),
      _ => '',
    };
    return Container(
      key: const ValueKey('wa-send-status'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: _s.braked ? AppColors.dangerSoftBg : AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.md),
        border: _s.braked ? Border.all(color: AppColors.dangerSoftBorder) : null,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          tl('حدّك الآمن اليوم: {0} رقماً جديداً', ['${_s.safeCap}']),
          style: AppType.label(color: _s.braked ? AppColors.dangerOnSoft : AppColors.textHi),
        ),
        if (whyNote.isNotEmpty) ...[
          const SizedBox(height: Sp.xxs),
          Text(whyNote, style: AppType.micro(color: AppColors.textMid)),
        ],
        const SizedBox(height: Sp.xs),
        Text(
          tl('أُرسل اليوم {0} — الباقي {1}', ['${_s.used}', '${_s.left}']),
          key: const ValueKey('wa-send-used'),
          style: AppType.micro(color: AppColors.textMid),
        ),
        if (_s.braked) ...[
          const SizedBox(height: Sp.xs),
          Text(
            tl('أوقفنا الرسائل للأرقام الجديدة حتى {0} لأنّ واتساب نبّه رقمك — رسائل الأرقام القديمة تُرسل كالعادة',
                [TimeOfDay.fromDateTime(_s.brakeUntil!).format(context)]),
            key: const ValueKey('wa-send-brake'),
            style: AppType.micro(color: AppColors.dangerOnSoft).copyWith(height: 1.5),
          ),
        ],
      ]),
    );
  }

  Widget _riskBox() {
    final (bg, border, fg, title, icon) = switch (_s.riskLevel) {
      'red' => (AppColors.dangerSoftBg, AppColors.dangerSoftBorder, AppColors.dangerOnSoft, tl('متوقّف الآن'), LucideIcons.octagonAlert300),
      'yellow' => (AppColors.warningSoftBg, AppColors.warningSoftBorder, AppColors.warningOnSoft, tl('انتبه'), LucideIcons.triangleAlert300),
      _ => (AppColors.successSoftBg, AppColors.successSoftBorder, AppColors.success, tl('آمن'), LucideIcons.shieldCheck300),
    };
    return Container(
      key: ValueKey('wa-send-risk-${_s.riskLevel}'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(R.md), border: Border.all(color: border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: Sp.x6),
          Expanded(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.label(color: fg))),
        ]),
        for (final r in _s.riskReasons) ...[
          const SizedBox(height: Sp.xs),
          Text('• $r', style: AppType.micro(color: fg).copyWith(height: 1.5)),
        ],
      ]),
    );
  }
}

/// تفتح الورقة ⇒ الإعدادات بعد الحفظ، أو null حين تُغلق بلا حفظ.
Future<WaSendSettings?> showWaSendSettingsSheet(BuildContext context, WaSendSettings initial) {
  return showModalBottomSheet<WaSendSettings>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => WaSendSettingsSheet(initial: initial),
  );
}
