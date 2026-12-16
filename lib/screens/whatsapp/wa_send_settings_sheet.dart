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
///
/// «تحكّمٌ كامل» (١٦ ديسمبر — المالك: «وين عدد الدفعات وين تقسيم الدفعات بالوقت وين بين كل رساله ورساله … مو المفروض تحكم كامل»):
/// الفاصل بالثواني للأرقام الجديدة وللقديمة (بدل هادئ/عاديّ/أسرع)، والدفعات «كلّ ساعة» (كما كانت) أو «بالعدد» (موزّعةٌ بالتساوي)
/// أو «بالأوقات» (يختار ساعاتها)، مع أوقاتها وحجمها من الخادم. خادمٌ أقدم ([WaSendSettings.fullControl] false) ⇒ كما كانت حرفاً.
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

/// وقت دفعةٍ «HH:MM» ⇒ «9 صباحاً» أو «11:24 صباحاً» أو «12:30 ظهراً».
String waSendClockLabel(String hhmm) {
  final parts = hhmm.split(':');
  final h = int.tryParse(parts.first) ?? 0;
  final m = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
  if (m == 0) return waSendHourLabel(h);
  final mm = m.toString().padLeft(2, '0');
  if (h == 12) return tl('{0} ظهراً', ['12:$mm']);
  return h < 12 ? tl('{0} صباحاً', ['$h:$mm']) : tl('{0} مساءً', ['${h - 12}:$mm']);
}

/// «ثانيةٌ واحدة» · «ثانيتان» · «5 ثوانٍ» · «45 ثانيةً» · «100 ثانية» (العدد بتمييزه).
String waSendSecondsLabel(int n) {
  final r = n % 100;
  if (n == 1) return tl('ثانيةٌ واحدة');
  if (n == 2) return tl('ثانيتان');
  if (r >= 3 && r <= 10) return tl('{0} ثوانٍ', ['$n']);
  if (r <= 2) return tl('{0} ثانية', ['$n']);
  return tl('{0} ثانيةً', ['$n']);
}

/// «دفعةٌ واحدة» · «دفعتان» · «4 دفعات» · «12 دفعة»؛ [after]: بعد حرف جرّ («على دفعتين»).
String waSendBatchesLabel(int n, {bool after = false}) {
  if (n == 1) return after ? tl('دفعةٍ واحدة') : tl('دفعةٌ واحدة');
  if (n == 2) return after ? tl('دفعتين') : tl('دفعتان');
  final r = n % 100;
  if (r >= 3 && r <= 10) return tl('{0} دفعات', ['$n']);
  return tl('{0} دفعة', ['$n']);
}

/// «رقمٌ جديدٌ واحد» · «رقمان جديدان» · «5 أرقامٍ جديدة» · «40 رقماً جديداً» · «100 رقمٍ جديد» (العدد بتمييزه).
String waSendNumbersLabel(int n) {
  final r = n % 100;
  if (n == 1) return tl('رقمٌ جديدٌ واحد');
  if (n == 2) return tl('رقمان جديدان');
  if (r >= 3 && r <= 10) return tl('{0} أرقامٍ جديدة', ['$n']);
  if (r <= 2) return tl('{0} رقمٍ جديد', ['$n']);
  return tl('{0} رقماً جديداً', ['$n']);
}

class _WaSendSettingsSheetState extends State<WaSendSettingsSheet> {
  late WaSendSettings _s = widget.initial;
  late bool _custom = widget.initial.custom;
  late int _cap = widget.initial.prefs.cap ?? widget.initial.cap.$2;
  late String _gap = widget.initial.prefs.gap;
  late int _meal = widget.initial.prefs.meal ?? widget.initial.autoMeal;
  late int _start = widget.initial.prefs.startHour ?? widget.initial.autoStart;
  late int _stop = widget.initial.prefs.stopHour ?? widget.initial.autoStop;
  // «تحكّمٌ كامل» (١٦ ديسمبر)
  late final bool _full = widget.initial.fullControl;
  late int _gapCold = widget.initial.prefs.gapColdS ?? widget.initial.effGapSeconds.$1;
  late int _gapWarm = widget.initial.prefs.gapWarmS ?? widget.initial.effWarmSeconds.$1;
  late String _batches =
      (widget.initial.prefs.mealHours ?? const []).isNotEmpty ? 'pick' : (widget.initial.prefs.mealsPerDay != null ? 'count' : 'hourly');
  late int _count = (widget.initial.prefs.mealsPerDay ?? widget.initial.effMealsPerDay).clamp(1, 12);
  late List<int> _picked = [...(widget.initial.prefs.mealHours ?? const <int>[])];

  /// ما اختاره الوكيل صراحةً (من قبل أو الآن) — يُحفظ؛ والباقي تلقائيّ.
  late final Set<String> _touched = {
    if (widget.initial.prefs.cap != null) 'cap',
    if (widget.initial.prefs.meal != null) 'meal',
    if (widget.initial.prefs.startHour != null) 'start',
    if (widget.initial.prefs.stopHour != null) 'stop',
    if (widget.initial.prefs.gapColdS != null) 'gapCold',
    if (widget.initial.prefs.gapWarmS != null) 'gapWarm',
  };
  bool _saving = false;
  Timer? _debounce;
  int _seq = 0;

  bool get _locked => Perms.isEmployee && !Perms.has('whatsapp.connect');

  /// المسودّة: ما لم يلمسه يبقى تلقائيّاً؛ والسقف عند حدّه الأعلى = «يتبع حدّك الآمن» (يصعد معه).
  WaSendPrefs get _draft {
    if (!_custom) return const WaSendPrefs();
    final inHours = [
      for (final h in _picked)
        if (h >= _start && h < _stop) h
    ];
    return WaSendPrefs(
      cap: _touched.contains('cap') && _cap < _s.cap.$2 ? _cap : null,
      gap: _gap,
      meal: (!_full || _batches == 'hourly') && _touched.contains('meal') ? _meal : null,
      startHour: _touched.contains('start') ? _start : null,
      stopHour: _touched.contains('stop') ? _stop : null,
      mealsPerDay: _full && _batches == 'count' ? _count : null,
      mealHours: _full && _batches == 'pick' && inHours.isNotEmpty ? inHours : null,
      gapColdS: _full && _touched.contains('gapCold') ? _gapCold : null,
      gapWarmS: _full && _touched.contains('gapWarm') ? _gapWarm : null,
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  /// ساعات الإرسال تتغيّر ⇒ الأوقات المختارة تبقى داخلها (وإن خرجت كلّها: كلّ ثلاث ساعاتٍ من الجديدة).
  void _hours({int? start, int? stop}) {
    _start = start ?? _start;
    _stop = stop ?? _stop;
    _picked = [
      for (final h in _picked)
        if (h >= _start && h < _stop) h
    ];
    if (_picked.isEmpty && _batches == 'pick') _picked = [for (var h = _start; h < _stop; h += 3) h];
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
    final r = await WaSendSettingsApi.preview(_draft, full: _full);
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
    final r = await WaSendSettingsApi.save(_draft, full: _full);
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
        subtitle: _full ? tl('السقف والدفعات للأرقام الجديدة، والفاصل لكلّ الرسائل') : tl('لرسائل الأرقام الجديدة — من لم يراسلك قبل'),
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
    final sections = <Widget>[
      SheetSection(
        label: tl('سقفك اليوميّ'),
        hint: capFollows ? tl('يتبع حدّك الآمن ({0})', ['${_s.cap.$2}']) : waSendNumbersLabel(_cap),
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
      if (_full)
        ..._gapSecondsControls()
      else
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
      if (_full) _batchesControls(),
      if (!_full || _batches == 'hourly')
        SheetSection(
          label: tl('الدفعة بالساعة'),
          hint: waSendNumbersLabel(_meal),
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
          Expanded(
              child: _hourPicker(
                  const ValueKey('wa-send-start'), tl('من'), _start, _s.start, (h) => _changed('start', () => _hours(start: h)))),
          const SizedBox(width: Sp.sm),
          Expanded(
              child:
                  _hourPicker(const ValueKey('wa-send-stop'), tl('إلى'), _stop, _s.stop, (h) => _changed('stop', () => _hours(stop: h)))),
        ]),
      ),
    ];
    final summary = Text(
      _s.effBatchMode == 'batches'
          ? tl('باليوم: حتى {0} على {1} ({2} بكلّ دفعة)، بين {3} و{4}', [
              waSendNumbersLabel(_s.effCap),
              waSendBatchesLabel(_s.effMealsPerDay, after: true),
              waSendNumbersLabel(_s.effBatchSize),
              waSendHourLabel(_s.effStart),
              waSendHourLabel(_s.effStop),
            ])
          : tl('باليوم: حتى {0} على {1}، من {2} إلى {3}', [
              waSendNumbersLabel(_s.effCap),
              waSendBatchesLabel(_s.effMealsPerDay, after: true),
              waSendHourLabel(_s.effStart),
              waSendHourLabel(_s.effStop),
            ]),
      key: const ValueKey('wa-send-summary'),
      style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.6),
    );
    // مسافةٌ بين الأقسام — تسمية القسم لا تلتصق بحاشية ما قبله
    return [
      for (var i = 0; i < sections.length; i++) ...[if (i > 0) const SizedBox(height: Sp.lg), sections[i]],
      const SizedBox(height: Sp.sm),
      summary,
    ];
  }

  /// الفاصل بالثواني للأرقام الجديدة وللقديمة (١٦ ديسمبر).
  List<Widget> _gapSecondsControls() {
    Widget row(String field, Key key, String label, int value, (int, int) range, int step, ValueChanged<int> set) {
      final v = value.clamp(range.$1, range.$2);
      final divisions = ((range.$2 - range.$1) / step).round().clamp(1, 1000);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid))),
          const SizedBox(width: Sp.sm),
          Text(
            // غير الملموس على «عاديّ» = تلقائيّ؛ وعلى هادئ/أسرع (اختيارٌ سابق) = قيمته كما هي
            _touched.contains(field) || _gap != 'normal' ? waSendSecondsLabel(v) : tl('تلقائي ({0})', [waSendSecondsLabel(v)]),
            key: ValueKey('${(key as ValueKey).value}-value'),
            style: AppType.label(color: AppColors.textHi),
          ),
        ]),
        Slider(
          key: key,
          value: v.toDouble(),
          min: range.$1.toDouble(),
          max: range.$2.toDouble(),
          divisions: divisions,
          activeColor: AppColors.brand,
          inactiveColor: AppColors.border,
          onChanged: _locked ? null : (x) => _changed(field, () => set(x.round())),
        ),
      ]);
    }

    return [
      SheetSection(
        label: tl('الفاصل بين رسالتين'),
        footnote: tl(
            'يُرسل بعد كلّ رسالةٍ بين القيمة ومرّةٍ ونصف منها — الأطول أكثر أماناً لرقمك، وأقلّ من 30 ثانيةً للأرقام الجديدة يرفع خطر التقييد'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          row('gapCold', const ValueKey('wa-send-gap-cold'), tl('للأرقام الجديدة'), _gapCold, _s.gapColdRange, 5, (x) => _gapCold = x),
          row('gapWarm', const ValueKey('wa-send-gap-warm'), tl('للأرقام القديمة (من راسلك قبل)'), _gapWarm, _s.gapWarmRange, 1,
              (x) => _gapWarm = x),
        ]),
      ),
    ];
  }

  /// الدفعات: كلّ ساعة · بالعدد · بالأوقات (١٦ ديسمبر).
  Widget _batchesControls() {
    const modes = ['hourly', 'count', 'pick'];
    final pickable = [for (var h = _start; h < _stop; h++) h];
    final maxPick = _s.mealsPerDayRange.$2;
    void choose(int i) {
      final m = modes[i];
      _changed('', () {
        if (m == 'pick' && _picked.isEmpty) {
          final seed = [
            for (final t in _s.effBatchTimes)
              if ((int.tryParse(t.split(':').first) ?? -1) >= _start && (int.tryParse(t.split(':').first) ?? 99) < _stop)
                int.parse(t.split(':').first),
          ];
          _picked = seed.isNotEmpty ? seed.toSet().toList() : [for (var i = 0; i < pickable.length; i += 3) pickable[i]];
        }
        _batches = m;
      });
    }

    return SheetSection(
      label: tl('الدفعات'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Opacity(
          opacity: _locked ? 0.55 : 1,
          child: SheetSegmented(
            key: const ValueKey('wa-send-batches'),
            labels: [tl('كلّ ساعة'), tl('بالعدد'), tl('بالأوقات')],
            selectedIndex: modes.indexOf(_batches).clamp(0, 2),
            onSelect: choose,
          ),
        ),
        if (_batches == 'count') ...[
          const SizedBox(height: Sp.sm),
          Row(children: [
            Expanded(
              child: Text(tl('عدد الدفعات باليوم — موزّعةٌ بالتساوي'),
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
            ),
            const SizedBox(width: Sp.sm),
            Text(waSendBatchesLabel(_count), key: const ValueKey('wa-send-count-value'), style: AppType.label(color: AppColors.textHi)),
          ]),
          Slider(
            key: const ValueKey('wa-send-count'),
            value: _count.clamp(_s.mealsPerDayRange.$1, _s.mealsPerDayRange.$2).toDouble(),
            min: _s.mealsPerDayRange.$1.toDouble(),
            max: _s.mealsPerDayRange.$2.toDouble(),
            divisions: (_s.mealsPerDayRange.$2 - _s.mealsPerDayRange.$1).clamp(1, 100),
            activeColor: AppColors.brand,
            inactiveColor: AppColors.border,
            onChanged: _locked ? null : (x) => _changed('', () => _count = x.round()),
          ),
        ],
        if (_batches == 'pick') ...[
          const SizedBox(height: Sp.sm),
          Text(tl('اختر ساعات الدفعات (داخل ساعات الإرسال، حتى {0})', ['$maxPick']), style: AppType.micro(color: AppColors.textMid)),
          const SizedBox(height: Sp.xs),
          Wrap(
            key: const ValueKey('wa-send-hours'),
            spacing: Sp.x6,
            runSpacing: Sp.x6,
            children: [
              for (final h in pickable)
                _hourChip(h, _picked.contains(h), () {
                  final on = _picked.contains(h);
                  if (!on && _picked.length >= maxPick) return;
                  if (on && _picked.length <= 1) return; // وقتٌ واحدٌ على الأقلّ — لإلغاء الأوقات «كلّ ساعة»
                  _changed('', () => _picked = on ? (_picked..remove(h)) : ([..._picked, h]..sort()));
                }),
            ],
          ),
        ],
        if (_batches != 'hourly' && _s.effBatchTimes.isNotEmpty) ...[
          const SizedBox(height: Sp.sm),
          Container(
            key: const ValueKey('wa-send-batch-times'),
            padding: const EdgeInsets.all(Sp.sm),
            decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(
                tl('{0} — {1} بكلّ دفعة', [waSendBatchesLabel(_s.effBatchTimes.length), waSendNumbersLabel(_s.effBatchSize)]),
                style: AppType.label(color: AppColors.textHi),
              ),
              const SizedBox(height: Sp.xxs),
              Text(
                [for (final t in _s.effBatchTimes) waSendClockLabel(t)].join(' · '),
                style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.5),
              ),
            ]),
          ),
        ],
      ]),
    );
  }

  Widget _hourChip(int h, bool on, VoidCallback onTap) {
    final label = h < 12 ? tl('{0} ص', ['$h']) : (h == 12 ? tl('12 م') : tl('{0} م', ['${h - 12}']));
    return Semantics(
      selected: on,
      button: true,
      child: InkWell(
        key: ValueKey('wa-send-hour-$h'),
        borderRadius: BorderRadius.circular(R.pill),
        onTap: _locked ? null : onTap,
        child: Container(
          constraints: const BoxConstraints(minWidth: 52, minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.xxs),
          decoration: BoxDecoration(
            color: on ? AppColors.brandSoftBg : AppColors.surface,
            borderRadius: BorderRadius.circular(R.pill),
            border: Border.all(color: on ? AppColors.brand : AppColors.border, width: on ? BW.selected : BW.normal),
          ),
          // Align بعامل ١ لا Container.alignment — هذا يمدّ الشريحة على سطر الـWrap كلّه
          child: Align(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(label,
                style: AppType.label(color: on ? AppColors.brand : AppColors.textBody)
                    .copyWith(fontWeight: on ? FontWeight.w700 : FontWeight.w500)),
          ),
        ),
      ),
    );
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
                  child: Text('$label ${waSendHourLabel(h)}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textHi)),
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
          tl('حدّك الآمن اليوم: {0}', [waSendNumbersLabel(_s.safeCap)]),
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
      'yellow' => (
          AppColors.warningSoftBg,
          AppColors.warningSoftBorder,
          AppColors.warningOnSoft,
          tl('انتبه'),
          LucideIcons.triangleAlert300
        ),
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
