import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/debt_cutoff_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../core/util/format.dart' show kCurrencyCode;
import 'debt_cutoff_screen.dart' show DcDayChip;
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// بديل [DebtCutoffApi.exemptSet] للاختبار.
typedef DcExemptSend = Future<DcResult<({bool exempt, int? untilMs, num? maxDebt, int skipped})>> Function(
  DcExemptTarget target,
  bool on, {
  String? reason,
  int? days,
  String? until,
  int? maxDebt,
});

/// نصّ ما حُفظ بعد ورقة «لا يطفى» (القائمة وصفحة المشترك): «يطفى فوق IQD 40,000» (وحتى …) · «لا يطفى حتى …» · «صار «لا يطفى أبداً»» ·
/// «رجع ضمن الإيقاف».
String dcExemptSavedText(({bool exempt, int? untilMs, num? maxDebt, int skipped}) r) {
  if (!r.exempt) return tl('رجع ضمن الإيقاف');
  final m = r.maxDebt;
  final said = m != null && m > 0
      ? (r.untilMs != null ? tl('يُوقَف فوق {0} حتى {1}', [dcIqd(m), dcUntilDay(r.untilMs)]) : tl('يُوقَف فوق {0}', [dcIqd(m)]))
      : (r.untilMs != null ? tl('لا يُوقَف حتى {0}', [dcUntilDay(r.untilMs)]) : tl('أصبح «لا يُوقَف أبداً»'));
  // مجموعةٌ بالبحث: من لم يُعرف مفتاحه بدفتر الصفحة يُقال عدده (لا يُسكت عنه)
  return r.skipped > 0 ? tl('{0} — {1} لم يُحفظ (مشتركٌ غير معروف)', [said, r.skipped]) : said;
}

/// «لا يطفى» بسببٍ ومدّة (٩ ديسمبر — «إيقاف المدينين»، الإعدادات المتقدّمة؛ المالك: «يستثني فئة معينة … استثناء من الإطفاء» ثمّ «تمام
/// … ابدي»): المدّة (أبداً · أسبوع · شهر · 3 أشهر · حتى تاريخ) وسببٌ اختياريّ ⇒ [DebtCutoffApi.exemptSet] لمشتركٍ (سطر القائمة أو صفحته)
/// أو لمجموعة. المستثنى بمدّة تصله رسالة التحذير قبل نهايتها بيوم ثمّ يرجع ضمن الإيقاف. [current] = استثناؤه القائم (صفحة المشترك) ⇒
/// يُعرض ومعه «رجّعه ضمن الإيقاف». ⇒ true (صار مستثنىً) · false (رجع ضمن الإيقاف) · null (أُغلقت). النصّ بعد الحفظ يقوله المستدعي.
Future<({bool exempt, int? untilMs, num? maxDebt, int skipped})?> showDcExemptSheet(
  BuildContext context, {
  required DcExemptTarget target,
  required String title,
  ({int? untilMs, String? reason, num? maxDebt})? current,
  DcExemptSend? send,
}) {
  return showAppSheet<({bool exempt, int? untilMs, num? maxDebt, int skipped})>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => DcExemptSheet(target: target, title: title, current: current, send: send),
  );
}

class DcExemptSheet extends StatefulWidget {
  const DcExemptSheet({super.key, required this.target, required this.title, this.current, this.send});
  final DcExemptTarget target;
  final String title;
  final ({int? untilMs, String? reason, num? maxDebt})? current;
  final DcExemptSend? send;

  @override
  State<DcExemptSheet> createState() => _DcExemptSheetState();
}

class _DcExemptSheetState extends State<DcExemptSheet> {
  final _reason = TextEditingController();

  /// (البند ٥) «سقف دينٍ للموثوق»: بدل الاستثناء الكامل يطفى حين يتجاوز مستحقّه المبلغ.
  late bool _ceiling = (widget.current?.maxDebt ?? 0) > 0;
  late final _ceilCtl = TextEditingController(text: (widget.current?.maxDebt ?? 0) > 0 ? '${widget.current!.maxDebt!.round()}' : '');
  ({int? value, bool bad}) get _ceil => dcParseMinAmount(_ceilCtl.text);
  bool get _ceilBad => _ceiling && (_ceil.bad || _ceil.value == null || _ceil.value! < 1);

  /// المدّة: أيّامٌ من [dcExemptChoices] (null = أبداً)، أو [_date] ('YYYY-MM-DD') حين «حتى تاريخ».
  int? _days;
  String? _date;
  bool _busy = false;
  String? _err;

  @override
  void dispose() {
    _reason.dispose();
    _ceilCtl.dispose();
    super.dispose();
  }

  static String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final cur = _date == null ? null : DateTime.tryParse(_date!);
    final picked = await showDatePicker(
      context: context,
      initialDate: cur ?? today.add(const Duration(days: 7)),
      firstDate: today,
      lastDate: today.add(const Duration(days: dcExemptDaysMax)),
      helpText: tl('لا يُوقَف حتى نهاية يوم'),
      cancelText: tl('إلغاء'),
      confirmText: tl('تأكيد'),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _date = _ymd(picked);
      _err = null;
    });
  }

  Future<void> _save(bool on) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final send = widget.send ?? DebtCutoffApi.exemptSet;
    final r = await send(
      widget.target,
      on,
      reason: on ? _reason.text : null,
      days: on && _date == null ? _days : null,
      until: on ? _date : null,
      maxDebt: on && _ceiling ? _ceil.value : null,
    );
    if (!mounted) return;
    if (r.ok) {
      Navigator.of(context).pop(r.data!);
      return;
    }
    setState(() {
      _busy = false;
      _err = r.message ?? tl('تعذّر الحفظ — أعد المحاولة');
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final cur = widget.current;
    final forever = _date == null && _days == null;
    final muted = AppType.muted(color: AppColors.textMid);
    return DesignSheet(
      key: const ValueKey('dc-exempt-sheet'),
      header: SheetHeaderBar(
        icon: LucideIcons.shieldCheck300,
        title: tl('لا يُوقَف بسبب الدين'),
        subtitle: widget.title,
        subtitleMaxLines: 2,
        tint: AppColors.success,
        tintBg: AppColors.success.withValues(alpha: 0.12),
        onClose: () {
          if (!_busy) Navigator.of(context).pop();
        },
      ),
      footer: SheetFooterBar(
        key: const ValueKey('dc-exempt-save'),
        label: _busy ? tl('جارٍ الحفظ...') : tl('حفظ'),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: !_busy && !_ceilBad,
        onPressed: () => _save(true),
        above: cur != null
            ? TextButton.icon(
                key: const ValueKey('dc-exempt-remove'),
                onPressed: _busy ? null : () => _save(false),
                icon: const Icon(LucideIcons.undo2300, size: 16),
                label: Text(tl('أعِده ضمن الإيقاف')),
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
              )
            : null,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (cur != null) ...[
            Container(
              key: const ValueKey('dc-exempt-current'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                color: AppColors.success.withValues(alpha: 0.10),
                border: Border.all(color: AppColors.success.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (cur.maxDebt ?? 0) > 0
                        ? (cur.untilMs != null
                            ? tl('سقفه {0} حتى {1}', [dcIqd(cur.maxDebt!), dcUntilDay(cur.untilMs)])
                            : tl('سقفه {0}', [dcIqd(cur.maxDebt!)]))
                        : cur.untilMs != null
                            ? tl('مستثنىً حتى {0}', [dcUntilDay(cur.untilMs)])
                            : tl('مستثنىً «أبداً»'),
                    style: AppType.label(color: AppColors.success).copyWith(fontWeight: FontWeight.w700),
                  ),
                  if ((cur.reason ?? '').isNotEmpty) ...[
                    const SizedBox(height: Sp.xxs),
                    Text(tl('السبب: {0}', [cur.reason]), style: AppType.muted(color: AppColors.textHi)),
                  ],
                ],
              ),
            ),
            const SizedBox(height: Sp.md),
          ],
          Wrap(
            key: const ValueKey('dc-exempt-kind'),
            spacing: Sp.xs,
            runSpacing: Sp.xs,
            children: [
              DcDayChip(key: const ValueKey('dc-exempt-kind-full'), label: tl('لا يُوقَف'), selected: !_ceiling, onTap: () => setState(() => _ceiling = false)),
              DcDayChip(key: const ValueKey('dc-exempt-kind-ceiling'), label: tl('يُوقَف فوق مبلغ'), selected: _ceiling, onTap: () => setState(() => _ceiling = true)),
            ],
          ),
          if (_ceiling) ...[
            const SizedBox(height: Sp.x6),
            Wrap(
              spacing: Sp.sm,
              runSpacing: Sp.x6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(tl('يُوقَف حين يتجاوز مستحقّه'), style: muted),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 130,
                      child: TextField(
                        key: const ValueKey('dc-exempt-ceiling'),
                        controller: _ceilCtl,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        textDirection: TextDirection.ltr,
                        inputFormatters: [_CeilFormatter()],
                        onChanged: (_) => setState(() => _err = null),
                        style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: '50000',
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: Sp.xs, vertical: Sp.sm),
                        ),
                      ),
                    ),
                    const SizedBox(width: Sp.x6),
                    Text(kCurrencyCode, style: muted),
                  ],
                ),
              ],
            ),
          ],
          const SizedBox(height: Sp.md),
          Text(cur != null ? tl('غيّر المدّة') : tl('المدّة'), style: AppType.label(color: AppColors.textMid)),
          const SizedBox(height: Sp.x6),
          Wrap(
            spacing: Sp.xs,
            runSpacing: Sp.xs,
            children: [
              for (final d in dcExemptChoices)
                DcDayChip(
                  key: ValueKey('dc-exempt-choice-${d ?? 'never'}'),
                  label: dcExemptChoiceLabel(d),
                  selected: _date == null && _days == d,
                  onTap: () => setState(() {
                    _days = d;
                    _date = null;
                    _err = null;
                  }),
                ),
              DcDayChip(
                key: const ValueKey('dc-exempt-choice-date'),
                label: tl('حتى تاريخ'),
                selected: _date != null,
                onTap: _busy ? () {} : _pickDate,
              ),
            ],
          ),
          if (_date != null) ...[
            const SizedBox(height: Sp.x6),
            Text(tl('حتى نهاية يوم {0}', [_date!.replaceAll('-', '/')]), key: const ValueKey('dc-exempt-date-line'), style: AppType.label(color: AppColors.textHi)),
          ],
          const SizedBox(height: Sp.x6),
          Text(
            _ceiling
                ? tl('لا يُوقَف ما دام مستحقّه لا يتجاوز المبلغ — وحين يتجاوزه يُعامل كغيره.')
                : forever
                    ? tl('لا يُوقَف بسبب الدين حتى تعيده يدويّاً.')
                    : tl('لا يُوقَف حتى نهاية المدّة، وتصله رسالة التحذير قبل نهايتها بيوم، ثمّ يعود ضمن الإيقاف.'),
            style: muted.copyWith(height: 1.5),
          ),
          const SizedBox(height: Sp.md),
          TextField(
            key: const ValueKey('dc-exempt-reason'),
            controller: _reason,
            enabled: !_busy,
            maxLength: dcExemptReasonMax,
            maxLengthEnforcement: MaxLengthEnforcement.enforced,
            style: AppType.body(color: AppColors.textHi),
            decoration: InputDecoration(
              hintText: tl('السبب (اختياري) — مثلاً: مسافر، يسدّد آخر الشهر'),
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_err != null) setState(() => _err = null);
            },
          ),
          if (_err != null) ...[
            const SizedBox(height: Sp.sm),
            Container(
              key: const ValueKey('dc-exempt-error'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                color: AppColors.dangerSoftBg,
                border: Border.all(color: AppColors.dangerSoftBorder),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Text(_err!, style: AppType.label(color: AppColors.dangerOnSoft)),
            ),
          ],
        ],
      ),
    );
  }
}

/// خانة السقف: أرقامٌ لاتينيّة وحدها (العربيّة تُحوَّل)، تسع خاناتٍ على الأكثر.
class _CeilFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final t = dcMinAmountInputText(newValue.text);
    if (t == newValue.text) return newValue;
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}

/// نتيجة بحثٍ في «أضف مشتركين بالبحث».
typedef DcSubHit = ({String? idx, String username, String name});

/// بديل [DebtCutoffApi.searchSubscribers] للاختبار.
typedef DcSearch = Future<DcResult<List<DcSubHit>>> Function(String q);

/// «أضف مشتركين بالبحث» لـ«لا يطفى» (البند ١ — المالك: «تضيف أي مشترك بالبحث»؛ ٩ ديسمبر: «تحديد اكثر من شخص بنفس اللحضه يعني يضيف
/// دفعه وحده ناس»): بحث الشركة نفسه (الاسم أو اليوزر، حرفان على الأقلّ)؛ نقرةٌ تحدّد وتزيل، والمحدَّدون شرائحُ تبقى مع تغيّر البحث؛
/// «التالي» يعيدهم والمستدعي يفتح لهم ورقة «لا يطفى» ([showDcExemptSheet]) دفعةً واحدة. [exempt]: يوزرات ('#رقم' للأرقام) المستثنين الآن
/// ليوسَموا بالنتائج. null = أُغلقت.
Future<List<DcSubHit>?> showDcAddExemptSheet(BuildContext context, {DcSearch? search, Set<String> exempt = const {}}) {
  return showAppSheet<List<DcSubHit>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => DcAddExemptSheet(search: search, exempt: exempt),
  );
}

class DcAddExemptSheet extends StatefulWidget {
  const DcAddExemptSheet({super.key, this.search, this.exempt = const {}});
  final DcSearch? search;
  final Set<String> exempt;

  @override
  State<DcAddExemptSheet> createState() => _DcAddExemptSheetState();
}

class _DcAddExemptSheetState extends State<DcAddExemptSheet> {
  final _q = TextEditingController();
  Timer? _debounce;
  int _gen = 0;
  bool _loading = false;
  String? _err;
  List<DcSubHit>? _hits;

  /// المحدَّدون بترتيب تحديدهم.
  final List<DcSubHit> _picked = [];

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  static String _keyOf(DcSubHit h) => '${h.idx ?? ''}:${h.username.toLowerCase()}';
  bool _has(DcSubHit h) => _picked.any((x) => _keyOf(x) == _keyOf(h));
  bool get _full => _picked.length >= dcAddMax;
  bool _isExempt(DcSubHit h) => widget.exempt.contains(h.username.toLowerCase()) || (h.idx != null && widget.exempt.contains('#${h.idx}'));

  void _toggle(DcSubHit h) {
    setState(() {
      final i = _picked.indexWhere((x) => _keyOf(x) == _keyOf(h));
      if (i >= 0) {
        _picked.removeAt(i);
      } else if (!_full) {
        _picked.add(h);
      }
    });
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    final q = v.trim();
    if (q.length < 2) {
      setState(() {
        _gen++;
        _loading = false;
        _err = null;
        _hits = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 400), () => _run(q));
  }

  Future<void> _run(String q) async {
    final gen = ++_gen;
    setState(() {
      _loading = true;
      _err = null;
    });
    final r = await (widget.search ?? DebtCutoffApi.searchSubscribers)(q);
    if (!mounted || gen != _gen) return;
    setState(() {
      _loading = false;
      _hits = r.ok ? r.data : null;
      _err = r.ok ? null : (r.message ?? tl('تعذّر البحث — أعد المحاولة'));
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final muted = AppType.muted(color: AppColors.textMid);
    final short = _q.text.trim().length < 2;
    final hits = _hits;
    return DesignSheet(
      key: const ValueKey('dc-add-sheet'),
      header: SheetHeaderBar(
        icon: LucideIcons.search300,
        title: tl('أضف مشتركين إلى «لا يُوقَف»'),
        subtitle: tl('ابحث وحدّد واحداً أو أكثر، ثمّ اختر المدّة والسبب لهم دفعةً واحدة'),
        subtitleMaxLines: 2,
        tint: AppColors.success,
        tintBg: AppColors.success.withValues(alpha: 0.12),
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('dc-add-next'),
        label: _picked.isEmpty ? tl('حدّد مشتركاً واحداً على الأقلّ') : tl('التالي: المدّة والسبب ({0})', [_picked.length]),
        icon: LucideIcons.arrowLeft300,
        enabled: _picked.isNotEmpty,
        onPressed: () => Navigator.of(context).pop(List<DcSubHit>.of(_picked)),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('dc-add-search'),
            controller: _q,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onChanged: _onChanged,
            style: AppType.body(color: AppColors.textHi),
            decoration: InputDecoration(
              hintText: tl('ابحث بالاسم أو اليوزر'),
              prefixIcon: const Icon(LucideIcons.search300, size: 18),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
          if (_picked.isNotEmpty) ...[
            const SizedBox(height: Sp.sm),
            Wrap(
              key: const ValueKey('dc-add-picked'),
              spacing: Sp.xs,
              runSpacing: Sp.xs,
              children: [
                for (final h in _picked)
                  InputChip(
                    key: ValueKey('dc-add-chip-${h.username}'),
                    label: Text(h.name.isNotEmpty ? h.name : h.username, textDirection: h.name.isNotEmpty ? null : TextDirection.ltr),
                    onDeleted: () => _toggle(h),
                    deleteButtonTooltipMessage: tl('احذف'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ],
          if (_full) ...[
            const SizedBox(height: Sp.x6),
            Text(tl('{0} مشتركاً بالدفعة الواحدة على الأكثر', [dcAddMax]), key: const ValueKey('dc-add-full'), style: AppType.muted(color: AppColors.warning)),
          ],
          const SizedBox(height: Sp.md),
          if (short)
            Text(tl('اكتب حرفين على الأقلّ'), key: const ValueKey('dc-add-hint'), style: muted)
          else if (_loading || (hits == null && _err == null))
            const Padding(
              padding: EdgeInsets.symmetric(vertical: Sp.lg),
              child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
            )
          else if (_err != null)
            Text(_err!, key: const ValueKey('dc-add-error'), style: AppType.label(color: AppColors.error))
          else if (hits!.isEmpty)
            Text(tl('لا نتائج'), key: const ValueKey('dc-add-none'), style: muted)
          else
            Material(
              type: MaterialType.transparency,
              child: Column(
                key: const ValueKey('dc-add-results'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final h in hits)
                    InkWell(
                      key: ValueKey('dc-add-hit-${h.username}'),
                      borderRadius: BorderRadius.circular(R.sm),
                      // الممتلئة: المحدَّد يُزال، وغيره مقفل
                      onTap: _has(h) || !_full ? () => _toggle(h) : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.sm),
                        child: Row(
                          children: [
                            Icon(
                              _has(h) ? LucideIcons.squareCheck300 : LucideIcons.square300,
                              key: ValueKey('dc-add-check-${h.username}'),
                              size: 20,
                              color: _has(h) ? AppColors.brand : AppColors.textLow,
                              semanticLabel: _has(h) ? tl('محدَّد') : tl('غير محدَّد'),
                            ),
                            const SizedBox(width: Sp.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // «العربي ومن ثم اليوزر»: الاسم عنوانٌ واليوزر تحته؛ بلا اسمٍ ⇒ اليوزر عنوانٌ وحده
                                  Text(
                                    h.name.isNotEmpty ? h.name : h.username,
                                    textDirection: h.name.isNotEmpty ? null : TextDirection.ltr,
                                    style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  if (h.name.isNotEmpty)
                                    Text(h.username, textDirection: TextDirection.ltr, style: muted.copyWith(fontSize: 12.5)),
                                ],
                              ),
                            ),
                            if (_isExempt(h)) ...[
                              const SizedBox(width: Sp.sm),
                              ToneChip(key: ValueKey('dc-add-already-${h.username}'), label: tl('مستثنى الآن'), tone: AppTone.success, dense: true),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
