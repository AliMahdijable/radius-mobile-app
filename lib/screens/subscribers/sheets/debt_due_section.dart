import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/debt_cutoff_api.dart' show DcResult;
import '../../../api/debt_cutoff_manual_api.dart';
import '../../../api/debt_due_api.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/sheet_scaffold.dart' show showSheetSnack;
import '../../../services/op_wa_notice.dart' show OpFollowUp;
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arDays, arTimes;

typedef DueFetch = Future<DcResult<DueInfo>> Function();

/// نتيجة الضبط بعد التجديد: [saved] ضُبط ([date] 'YYYY-MM-DD' و[mode] للوصل)، و[follow] سطر متابعةٍ حين تعذّر.
typedef DueCommit = ({bool saved, String? date, DcmMode mode, OpFollowUp? follow});
typedef DueSend = Future<DcResult<DcManual>> Function({
  String? idx,
  required String username,
  required String dueDate,
  required DcmMode mode,
  String? name,
});

/// «موعد التسديد» بنافذة التجديد (١٤ ديسمبر ٢٠٢٦ — المالك على الصور: «تمام ابدي باقتراحك»): حين يبقى عليه دين بعد التجديد («دين» أو
/// «جزئي») — موعدٌ (٣ أيّام · أسبوع · أسبوعين · تاريخ…) و«إن لم يسدّد بالموعد»: «يُوقَف» | «تذكير فقط». يُقرأ مرّةً حين يُختار دفعٌ
/// يبقي ديناً ([ensureLoaded])، ويُضبط بعد نجاح التجديد ([commit]) — فشله لا يمسّ التجديد: سطر متابعةٍ يقول ذلك.
/// **اختياريّ** (١٤ ديسمبر مساءً — المالك: «مفترض ان تكون اختياري مو اجبار يحدد موعد التسديد»): الافتراضيّ «بلا موعد» ⇒ لا يُضبط
/// شيء؛ الموعد ونوعه حين يختار الوكيل زرّاً أو تاريخاً بنفسه (أو قاعدة «التفعيل التلقائي» القائمة بموعدها).
/// صفّ شركةٍ أخرى في «كل الشركات» ([enabled] false): لا قسم (مسارات «إيقاف المدينين» للصفحة المفتوحة وحدها).
class DebtDueController extends ChangeNotifier {
  DebtDueController({
    required this.idx,
    required this.username,
    this.enabled = true,
    DueFetch? fetch,
    DueSend? send,
    this.initialDays,
    this.initialMode,
  })  : _fetch = fetch,
        _send = send;

  final String? idx;
  final String username;
  final bool enabled;
  final DueFetch? _fetch;
  final DueSend? _send;

  /// قاعدة «التفعيل التلقائي» القائمة (١٤ ديسمبر): أيّامها ونوعها بدل اقتراح الخادم — null ⇒ الاقتراح.
  final int? initialDays;
  final DcmMode? initialMode;

  DueInfo info = DueInfo.off;
  bool _started = false;
  bool _disposed = false;
  bool loaded = false;

  /// المدّة المختارة من الأزرار السريعة، أو null حين اختير تاريخٌ بعينه ([custom]) أو «بلا موعد» (الافتراضيّ).
  int? preset;
  String? custom;
  DcmMode mode = DcmMode.disable;

  /// اختار الوكيل موعداً (زرّاً سريعاً أو تاريخاً) — لا ⇒ «بلا موعد»: لا يُضبط شيء ولا يظهر قسم «إن لم يسدّد بالموعد».
  bool get hasDue => custom != null || preset != null;

  /// القسم يظهر: الميزة متاحةٌ لصفحته وهو يقدر يضبطها.
  bool get usable => enabled && info.supported && info.canSet;
  String get today => info.today ?? dueTodayLocal();
  String get dueDate => custom ?? dueAdd(today, preset ?? info.days);
  int get daysAhead => dueDaysBetween(today, dueDate);

  /// موعدٌ نسبيّ (قاعدة «التفعيل التلقائي»): بعد كم يوم من التفعيل — لا تاريخ بعينه هناك.
  int get ruleDays => preset ?? info.days;

  /// ما يُحفظ بقاعدة «التفعيل التلقائي»: أيّامه حين اختار موعداً، وإلّا null (بلا موعد).
  int? get ruleDaysOrNull => usable && hasDue ? ruleDays : null;

  /// الأزرار السريعة، ومعها أيّام قاعدةٍ قائمة خارجها (لا تختفي قيمتها المحفوظة).
  List<int> get chipDays => [...info.presets, if (preset != null && !info.presets.contains(preset)) preset!]..sort();

  /// «يُوقَف» مقفل: بقائمة «لا يُوقَف»، أو موظّفٌ بلا صلاحيّة «إيقاف الحساب» — مقفلٌ بمكانه لا مخفيّ.
  bool get disableLocked => !info.canDisable;
  String get lockReason => info.exempt
      ? tl('هذا المشترك في قائمة «لا يُوقَف» — التذكير وحده')
      : tl('«يُوقَف» يحتاج صلاحيّة إيقاف الحساب');

  void ensureLoaded() {
    if (!enabled || _started) return;
    _started = true;
    _load();
  }

  Future<void> _load() async {
    final r = await (_fetch ?? () => DebtDueApi.forSub(idx: idx, username: username))();
    if (_disposed) return;
    if (r.ok) {
      info = r.data!;
      final d0 = initialDays;
      // «بلا موعد» افتراضيّاً — اقتراح الخادم (info.days) لا يُختار عن الوكيل
      preset = d0 != null && d0 >= 1 && d0 <= info.maxDays ? d0 : null;
      custom = null;
      final m0 = initialMode ?? info.mode;
      mode = info.canDisable ? m0 : DcmMode.remind;
    }
    loaded = true;
    notifyListeners();
  }

  void pickPreset(int days) {
    preset = days;
    custom = null;
    notifyListeners();
  }

  /// «بلا موعد».
  void pickNone() {
    preset = null;
    custom = null;
    notifyListeners();
  }

  void pickDate(String ymd) {
    custom = ymd;
    preset = null;
    notifyListeners();
  }

  void pickMode(DcmMode m) {
    if (m == DcmMode.disable && disableLocked) return;
    mode = m;
    notifyListeners();
  }

  /// بعد تجديدٍ ناجح: [hasDebt] (بقي عليه دين بحساب النافذة) ⇒ يضبط الموعد. ⇒ سطر متابعةٍ حين تعذّر (null: ضُبط، أو لا قسم، أو لا دين).
  /// لا دين عند الخادم (سدّد كلّه بالجزئيّ) ⇒ لا شيء ولا تنبيه. ضُبط ⇒ تاريخه ونوعه للوصل.
  Future<DueCommit> commit({required bool hasDebt, String? name}) async {
    final m = mode;
    final date = dueDate;
    if (!usable || !hasDebt || !hasDue) return (saved: false, date: null, mode: m, follow: null);
    final send = _send ?? DebtDueApi.set;
    final r = await send(idx: idx, username: username, dueDate: date, mode: m, name: name)
        .timeout(const Duration(seconds: 12), onTimeout: () => DcResult<DcManual>(message: tl('لم يصل ردّ الخادم')));
    if (r.ok) {
      DcManualMarks.load(force: true);
      return (saved: true, date: date, mode: m, follow: null);
    }
    if (r.code == 'DUE_NO_DEBT') return (saved: false, date: null, mode: m, follow: null);
    return (
      saved: false,
      date: null,
      mode: m,
      follow: (
        text: tl('تجدّد الاشتراك، ولم يُحفظ موعد التسديد: {0} — حدّده من «إيقاف بتاريخ» بصفحته', [r.message ?? tl('تعذّر الحفظ')]),
        duration: const Duration(seconds: 10),
      ),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// القسمان: «موعد التسديد» ثمّ «إن لم يسدّد بالموعد» مع سطر ما يحدث بالضبط.
class DebtDueSection extends StatelessWidget {
  const DebtDueSection({super.key, required this.controller, this.enabled = true, this.relative = false});
  final DebtDueController controller;
  final bool enabled;

  /// «التفعيل التلقائي» (١٤ ديسمبر): موعدٌ بعد التفعيل بأيّام (٣ أيّام · أسبوع · أسبوعين) — بلا «تاريخ…» ولا يومٍ بعينه.
  final bool relative;

  Future<void> _pickDate(BuildContext context) async {
    final c = controller;
    final t = dueParse(c.today) ?? DateTime.now().toUtc();
    DateTime local(DateTime d) => DateTime(d.year, d.month, d.day);
    final first = local(t.add(const Duration(days: 1)));
    final last = local(t.add(Duration(days: c.info.maxDays)));
    final cur = dueParse(c.dueDate);
    var init = cur == null ? local(t.add(const Duration(days: 7))) : local(cur);
    if (init.isBefore(first)) init = first;
    if (init.isAfter(last)) init = last;
    final picked = await showDatePicker(
      context: context,
      initialDate: init,
      firstDate: first,
      lastDate: last,
      helpText: tl('موعد التسديد'),
      cancelText: tl('إلغاء'),
      confirmText: tl('تأكيد'),
    );
    if (picked == null) return;
    c.pickDate(dueYmd(DateTime.utc(picked.year, picked.month, picked.day)));
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        if (!c.usable) return const SizedBox.shrink();
        final date = c.dueDate;
        final remind = c.mode == DcmMode.remind;
        final pending = c.info.item;
        return Column(
          key: const ValueKey('debt-due'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetSection(
              label: relative ? tl('موعد التسديد بعد التفعيل') : tl('موعد التسديد'),
              gap: Sp.sm,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
                    // اختياريّ: «بلا موعد» أوّلاً ومختارٌ افتراضيّاً
                    SheetQuickChip(
                      key: const ValueKey('debt-due-none'),
                      label: tl('بلا موعد'),
                      selected: !c.hasDue,
                      enabled: enabled,
                      onTap: c.pickNone,
                    ),
                    for (final d in relative ? c.chipDays : c.info.presets)
                      SheetQuickChip(
                        key: ValueKey('debt-due-preset-$d'),
                        label: duePresetLabel(d),
                        selected: c.custom == null && c.preset == d,
                        enabled: enabled,
                        onTap: () => c.pickPreset(d),
                      ),
                    if (!relative)
                      SheetQuickChip(
                        key: const ValueKey('debt-due-date'),
                        label: tl('تاريخ…'),
                        icon: LucideIcons.calendarDays300,
                        selected: c.custom != null,
                        enabled: enabled,
                        onTap: () => _pickDate(context),
                      ),
                  ]),
                  if (!relative && c.hasDue) ...[
                  const SizedBox(height: Sp.sm),
                  SheetBox(
                    icon: LucideIcons.calendarClock300,
                    // Wrap لا Row: حين يضيق السطر (320 × 1.2) ينزل «بعد أسبوع» تحت التاريخ — لا يُسحق التاريخ ولا يُقصّ
                    child: SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: Sp.sm,
                        runSpacing: 2,
                        children: [
                          Text(dueDayLabel(date), key: const ValueKey('debt-due-day'), style: AppType.bodyBold(color: AppColors.textHi)),
                          Text(dueAfterLabel(c.daysAhead), style: AppType.muted(color: AppColors.textMid)),
                        ],
                      ),
                    ),
                  ),
                  ],
                ],
              ),
            ),
            if (c.hasDue) ...[
            const SizedBox(height: Sp.lg),
            SheetSection(
              label: tl('إن لم يسدّد بالموعد'),
              gap: Sp.sm,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SheetChoiceTiles(
                    key: const ValueKey('debt-due-mode'),
                    compact: true,
                    labels: [tl('يُوقَف'), tl('تذكير فقط')],
                    icons: [c.disableLocked ? LucideIcons.lock300 : LucideIcons.powerOff300, LucideIcons.bellRing300],
                    selectedIndex: remind ? 1 : 0,
                    enabled: enabled,
                    onSelect: (i) {
                      if (i == 0 && c.disableLocked) {
                        showSheetSnack(context, c.lockReason, isError: true);
                        return;
                      }
                      c.pickMode(i == 1 ? DcmMode.remind : DcmMode.disable);
                    },
                  ),
                  const SizedBox(height: Sp.sm),
                  _DueNote(
                    key: const ValueKey('debt-due-note'),
                    icon: remind ? LucideIcons.bellRing300 : LucideIcons.info300,
                    fg: remind ? AppColors.success : AppColors.info,
                    bg: remind ? AppColors.successSoftBg : AppColors.infoSoftBg,
                    text: relative
                        ? (remind
                            ? tl('لا يُوقَف — يصله تذكيرٌ بالتسديد {0} من التفعيل ثمّ كلّ {1} ({2})',
                                [dueRelLabel(c.ruleDays), arDays(c.info.remindGapDays), arTimes(c.info.remindTimes)])
                            : tl('يُوقَف {0} من التفعيل إن لم يسدّد — يصله تنبيهٌ قبلها بيوم، ويرجع وحده عند السداد', [dueRelLabel(c.ruleDays)]))
                        : remind
                            ? tl('لا يُوقَف — يصله تذكيرٌ بالتسديد يوم {0} ثمّ كلّ {1} ({2})',
                                [dueSlash(date), arDays(c.info.remindGapDays), arTimes(c.info.remindTimes)])
                            : tl('يُوقَف يوم {0} إن لم يسدّد — يصله تنبيهٌ قبلها بيوم، ويرجع وحده عند السداد', [dueSlash(date)]),
                  ),
                  if (c.disableLocked) ...[
                    const SizedBox(height: Sp.xs),
                    Text(c.lockReason, key: const ValueKey('debt-due-lock'), style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
                  ],
                  if (!relative && pending != null) ...[
                    const SizedBox(height: Sp.xs),
                    Text(
                      tl('له موعدٌ قائم ({0}) — يُستبدل بهذا', [dcmTimerLine(pending)]),
                      key: const ValueKey('debt-due-pending'),
                      style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.4),
                    ),
                  ],
                ],
              ),
            ),
            ],
          ],
        );
      },
    );
  }
}

class _DueNote extends StatelessWidget {
  const _DueNote({super.key, required this.icon, required this.text, required this.fg, required this.bg});
  final IconData icon;
  final String text;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(R.md)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 16, color: fg)),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(text, style: AppType.label(color: fg).copyWith(height: 1.5, fontWeight: FontWeight.w500)),
          ),
        ]),
      );
}
