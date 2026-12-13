import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/conn_refresh_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../reports/debt_cutoff_screen.dart' show DcDayChip;
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// ما انتهت به الورقة: القاعدة بعد الحفظ، أو removed (أُوقف الجدول)، أو null (أُغلقت بلا تغيير في الجدول). runs = آخر التنفيذات كما
/// انتهت بالورقة (لتحديث سطر الزرّ بعد «جرّب الآن»).
typedef CrSheetResult = ({CrRule? rule, bool removed, List<CrRun> runs});

/// بدائل للاختبار.
typedef CrSaveFn = Future<CrResult<CrRule>> Function(String idx, {required String time, required int everyDays, bool enabled, String? action});
typedef CrRemoveFn = Future<CrResult<bool>> Function(String idx);
typedef CrRunNowFn = Future<CrResult<String>> Function(String idx, {String? action});
typedef CrRunFn = Future<CrResult<CrRun>> Function(String id);

/// مدّة السؤال عن نتيجة «جرّب الآن»: الخادم ينتظر رجوعه حتى ستّ دقائق.
const Duration kCrPollEvery = Duration(seconds: 3);
const Duration kCrPollMax = Duration(minutes: 8);

/// إعادة تشغيل الجهاز: الخادم ينتظر رجوعه حتى عشر دقائق.
const Duration kCrPollMaxReboot = Duration(minutes: 13);

/// «تحديث الاتصال المجدول» لمشترك (١٢ ديسمبر ٢٠٢٦): الوقت وكلّ كم يوم ⇒ [ConnRefreshApi.save]؛ «جرّب الآن» بنتيجته هنا؛ وآخر
/// التنفيذات. الخادم يفصل الجلسة من الشركة ويتأكّد أنّه رجع — لا يحتاج من جهاز المشترك شيئاً.
Future<CrSheetResult?> showConnRefreshSheet(
  BuildContext context, {
  required String idx,
  required String title,
  required CrState state,
  CrSaveFn? save,
  CrRemoveFn? remove,
  CrRunNowFn? runNow,
  CrRunFn? run,
}) {
  return showAppSheet<CrSheetResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => ConnRefreshSheet(idx: idx, title: title, state: state, save: save, remove: remove, runNow: runNow, run: run),
  );
}

/// «اليوم 5:00 صباحاً» · «غداً …» · «12/15 …».
String crWhen(DateTime? d, {DateTime? now}) {
  if (d == null) return '—';
  final n = now ?? DateTime.now();
  final day = DateTime(d.year, d.month, d.day);
  final today = DateTime(n.year, n.month, n.day);
  final t = crTimeLabel('${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}');
  final diff = day.difference(today).inDays;
  if (diff == 0) return tl('اليوم {0}', [t]);
  if (diff == 1) return tl('غداً {0}', [t]);
  if (diff == -1) return tl('أمس {0}', [t]);
  return '${d.month}/${d.day} $t';
}

class ConnRefreshSheet extends StatefulWidget {
  const ConnRefreshSheet({super.key, required this.idx, required this.title, required this.state, this.save, this.remove, this.runNow, this.run});
  final String idx;
  final String title;
  final CrState state;
  final CrSaveFn? save;
  final CrRemoveFn? remove;
  final CrRunNowFn? runNow;
  final CrRunFn? run;

  @override
  State<ConnRefreshSheet> createState() => _ConnRefreshSheetState();
}

class _ConnRefreshSheetState extends State<ConnRefreshSheet> {
  late String _time = widget.state.rule?.time ?? kCrDefaultTime;
  late int _every = widget.state.rule?.everyDays ?? 1;

  /// ما يُفعل بالموعد — يُختار حين «إعادة تشغيل الجهاز» مفتوحةٌ للصفحة ([CrReboot.on]).
  late String _action = widget.state.rule?.action ?? kCrActSession;
  late List<CrRun> _runs = List.of(widget.state.runs);
  bool _busy = false;
  String? _err;

  /// «جرّب الآن»: التنفيذ الجاري (أو آخر ما انتهى به).
  CrRun? _trial;
  bool _trying = false;
  Timer? _poll;
  DateTime? _trialAt;

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  bool get _frozen => widget.state.frozen;
  bool get _serverRunning => widget.state.running && _trial == null;

  CrReboot get _rb => widget.state.reboot;
  bool get _rebootLocked => _rb.on && !_rb.allowed;

  /// الإجراء المرسل مع الحفظ: null ⇒ الخادم يُبقي المحفوظ (الخيار غير ظاهر، أو موظّفٌ بلا «إدارة الأجهزة» أبقى إعادة التشغيل كما هي).
  String? get _saveAction {
    if (!_rb.on) return null;
    if (_action == kCrActReboot && !_rb.allowed) return null;
    return _action;
  }

  /// الإجراء المرسل مع «جرّب الآن»: كالحفظ؛ والخيار غير ظاهر وقاعدته إعادة تشغيل ⇒ «فصل الجلسة» صراحةً (ما تقوله الورقة، والخادم يرفض
  /// الإعادة حين لم تعد مفتوحة).
  String? get _runAction {
    if (!_rb.on) return widget.state.rule?.reboots == true ? kCrActSession : null;
    return _saveAction;
  }

  /// ما سيجري فعلاً بـ«جرّب الآن» (للنصوص): الخيار الظاهر، وإلّا «فصل الجلسة».
  bool get _rebootNow => _rb.on && _action == kCrActReboot;

  /// موظّفٌ بلا «إدارة الأجهزة» وقاعدته إعادة تشغيل ⇒ «جرّب الآن» بها ممنوعة (يختار «فصل الجلسة» أوّلاً).
  bool get _tryBlocked => _rebootNow && !_rb.allowed;

  Future<void> _pickTime() async {
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(_time);
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: m == null ? 5 : int.parse(m.group(1)!), minute: m == null ? 0 : int.parse(m.group(2)!)),
      helpText: tl('وقت التحديث'),
      cancelText: tl('إلغاء'),
      confirmText: tl('تأكيد'),
    );
    if (t == null || !mounted) return;
    setState(() {
      _time = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
      _err = null;
    });
  }

  void _pop({CrRule? rule, bool removed = false}) {
    if (!mounted) return;
    Navigator.of(context).pop<CrSheetResult>((rule: rule ?? (removed ? null : widget.state.rule), removed: removed, runs: _runs));
  }

  Future<void> _save() async {
    if (_busy || _frozen || _trying) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final r = await (widget.save ?? ConnRefreshApi.save)(widget.idx, time: _time, everyDays: _every, enabled: true, action: _saveAction);
    if (!mounted) return;
    if (r.ok && r.data != null) {
      _pop(rule: r.data);
      return;
    }
    setState(() {
      _busy = false;
      _err = r.message ?? tl('تعذّر الحفظ — أعد المحاولة');
    });
  }

  Future<void> _stop() async {
    if (_busy || _trying) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final r = await (widget.remove ?? ConnRefreshApi.remove)(widget.idx);
    if (!mounted) return;
    if (r.ok) {
      _pop(removed: true);
      return;
    }
    setState(() {
      _busy = false;
      _err = r.message ?? tl('تعذّر — أعد المحاولة');
    });
  }

  Future<void> _tryNow() async {
    if (_busy || _trying || _frozen || _tryBlocked) return;
    final reboot = _rebootNow;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dc) => AlertDialog(
        title: Text(reboot ? tl('إعادة تشغيل جهازه الآن؟') : tl('تحديث اتّصاله الآن؟'),
            style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 16, fontWeight: FontWeight.w700)),
        content: Text(
          reboot
              ? tl('سيُعاد تشغيل جهازه الآن ثمّ نتأكّد أنّه رجع متّصلاً — ينقطع عنه الإنترنت دقيقةً أو دقيقتين. وإن تعذّرت الإعادة تُفصل جلسته بدلها.')
              : tl('ستُفصل جلسته من الشركة الآن ثمّ نتأكّد أنّه رجع متّصلاً — ينقطع عنه الإنترنت ثوانيَ معدودة.'),
          style: AppType.subtitle(color: AppColors.textMid),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dc).pop(false), child: Text(tl('إلغاء'))),
          FilledButton(
            key: const ValueKey('cr-try-confirm'),
            onPressed: () => Navigator.of(dc).pop(true),
            child: Text(reboot ? tl('أعد التشغيل الآن') : tl('حدّث الآن')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _trying = true;
      _err = null;
      _trial = CrRun(id: '', kind: 'manual', outcome: 'running', action: reboot ? kCrActReboot : kCrActSession);
      _trialAt = DateTime.now();
    });
    final r = await (widget.runNow ?? ConnRefreshApi.runNow)(widget.idx, action: _runAction);
    if (!mounted) return;
    if (!r.ok || r.data == null) {
      setState(() {
        _trying = false;
        _trial = null;
        _err = r.message ?? tl('تعذّر التنفيذ الآن — أعد المحاولة');
      });
      return;
    }
    final id = r.data!;
    _poll?.cancel();
    _poll = Timer.periodic(kCrPollEvery, (_) => unawaited(_check(id)));
  }

  Future<void> _check(String id) async {
    final r = await (widget.run ?? ConnRefreshApi.run)(id);
    if (!mounted || !_trying) return;
    final max = _trial?.action == kCrActReboot ? kCrPollMaxReboot : kCrPollMax;
    final overdue = _trialAt != null && DateTime.now().difference(_trialAt!) > max;
    if (r.ok && r.data != null && r.data!.done) {
      _poll?.cancel();
      setState(() {
        _trying = false;
        _trial = r.data;
        _runs = [r.data!, ..._runs.where((x) => x.id != r.data!.id)].take(8).toList();
      });
      return;
    }
    if (overdue) {
      _poll?.cancel();
      setState(() {
        _trying = false;
        _trial = null;
        _err = tl('لم تصل النتيجة بعد — ستظهر بآخر التنفيذات حين تنتهي');
      });
    }
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: Sp.x6),
        child: Text(t, style: AppType.label(color: AppColors.textMid).copyWith(fontWeight: FontWeight.w700)),
      );

  Color _toneOf(String? o) => crOutcomeGood(o) ? AppColors.success : (crOutcomeNeutral(o) ? AppColors.textMid : AppColors.warning);

  /// لون سطر تنفيذ: طُلبت الإعادة فتعذّرت (فُصلت الجلسة بدلها) ⇒ تنبيهٌ ولو رجع متّصلاً — ليعرف الوكيل أنّ جهازه لم يُعَد تشغيله.
  Color _runTone(CrRun x) => x.action == 'session_fb' && x.done ? AppColors.warning : _toneOf(x.outcome);

  /// «آخر مرّة»: آخر تنفيذٍ انتهى حين هو نتيجة القاعدة نفسها (يعرف ما فُعل فعلاً — أُعيد التشغيل أم فُصلت الجلسة بدلها)، وإلّا null.
  CrRun? _lastRun(CrRule cur) {
    for (final x in _runs) {
      if (!x.done) continue;
      return x.outcome == cur.lastOutcome ? x : null;
    }
    return null;
  }

  /// سطرٌ تحت الاختيار: لماذا «إعادة تشغيل الجهاز» مقفلةٌ أو غير متاحة الآن.
  Widget? _rebootNote() {
    if (!_rb.on) return null;
    if (!_rb.allowed) {
      return Text(tl('إعادة تشغيل الجهاز تحتاج صلاحيّة «إدارة الأجهزة»'),
          key: const ValueKey('cr-reboot-locked'), style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45));
    }
    if (_rb.available) return null;
    final why = crRebootWhyText(_rb.why);
    final picked = _action == kCrActReboot;
    return Text(
      picked ? tl('{0} — وحتى يصله تُفصل جلسته بدلها', [why]) : why,
      key: const ValueKey('cr-reboot-why'),
      style: AppType.muted(color: picked ? AppColors.warning : AppColors.textMid).copyWith(height: 1.45),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final cur = widget.state.rule;
    final muted = AppType.muted(color: AppColors.textMid);
    final canSave = !_busy && !_trying && !_frozen;
    final trial = _trial;
    return DesignSheet(
      key: const ValueKey('cr-sheet'),
      header: SheetHeaderBar(
        icon: LucideIcons.refreshCw300,
        title: tl('تحديث الاتصال المجدول'),
        subtitle: widget.title,
        subtitleMaxLines: 2,
        tint: AppColors.brand,
        tintBg: AppColors.brand.withValues(alpha: 0.12),
        onClose: () {
          if (!_busy) _pop();
        },
      ),
      footer: SheetFooterBar(
        key: const ValueKey('cr-save'),
        label: _busy ? tl('جارٍ الحفظ...') : (cur == null ? tl('تشغيل الجدول') : tl('حفظ التعديل')),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: canSave,
        onPressed: _save,
        above: Wrap(
          alignment: WrapAlignment.center,
          spacing: Sp.sm,
          children: [
            TextButton.icon(
              key: const ValueKey('cr-try'),
              onPressed: _busy || _trying || _frozen || _serverRunning || _tryBlocked ? null : _tryNow,
              icon: const Icon(LucideIcons.play300, size: 16),
              label: Text(tl('جرّب الآن')),
            ),
            if (cur != null)
              TextButton.icon(
                key: const ValueKey('cr-stop'),
                onPressed: _busy || _trying ? null : _stop,
                icon: const Icon(LucideIcons.trash2300, size: 16),
                label: Text(tl('إيقاف الجدول')),
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
              ),
          ],
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (cur != null) ...[
            Container(
              key: const ValueKey('cr-current'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                color: (cur.enabled ? AppColors.brand : AppColors.textMid).withValues(alpha: 0.08),
                border: Border.all(color: (cur.enabled ? AppColors.brand : AppColors.controlBorder).withValues(alpha: 0.5)),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    !cur.enabled
                        ? tl('الجدول موقوف')
                        : (cur.reboots && _rb.on
                            ? tl('{0} {1} بإعادة تشغيل جهازه — القادم {2}', [crEveryLabel(cur.everyDays), crTimeLabel(cur.time), crWhen(cur.nextAt)])
                            : tl('{0} {1} — القادم {2}', [crEveryLabel(cur.everyDays), crTimeLabel(cur.time), crWhen(cur.nextAt)])),
                    style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700, height: 1.45),
                  ),
                  if (cur.lastOutcome != null) ...[
                    const SizedBox(height: Sp.xxs),
                    Builder(builder: (_) {
                      final lr = _lastRun(cur);
                      return Text(
                        tl('آخر مرّة ({0}): {1}', [
                          crWhen(cur.lastAt),
                          lr?.text ?? crOutcomeText(cur.lastOutcome, backS: cur.lastBackS, action: cur.action),
                        ]),
                        key: const ValueKey('cr-last'),
                        style: AppType.muted(color: lr != null ? _runTone(lr) : _toneOf(cur.lastOutcome)).copyWith(height: 1.4),
                      );
                    }),
                  ],
                ],
              ),
            ),
            const SizedBox(height: Sp.md),
          ],
          if (_rb.on) ...[
            _label(tl('ماذا يُفعل بالموعد')),
            _CrActionChoice(
              action: _action,
              enabled: !_busy && !_trying,
              rebootLocked: _rebootLocked,
              rebootOff: !_rb.available,
              onSelect: (a) => setState(() {
                _action = a;
                _err = null;
              }),
            ),
            if (_rebootNote() case final note?) ...[const SizedBox(height: Sp.x6), note],
            const SizedBox(height: Sp.sm),
          ],
          Text(
            _rebootNow
                ? tl(
                    'يُعاد تشغيل جهازه عبر الـVPN بالوقت الذي تختاره ثمّ يتأكّد أنّه رجع متّصلاً — وإن تعذّرت الإعادة تُفصل جلسته بدلها. وإن كان يحمّل وقتها يُؤجَّل نصف ساعة.')
                : tl('يفصل جلسته من الشركة بالوقت الذي تختاره ثمّ يتأكّد أنّه رجع متّصلاً — لا يحتاج من جهازه شيئاً. وإن كان يحمّل وقتها يُؤجَّل نصف ساعة.'),
            key: const ValueKey('cr-explain'),
            style: muted.copyWith(height: 1.5),
          ),
          const SizedBox(height: Sp.md),
          if (_frozen) ...[
            Text(tl('تحديث الاتصال المجدول موقوفٌ مؤقّتاً.'), style: AppType.muted(color: AppColors.warning)),
            const SizedBox(height: Sp.md),
          ],
          _label(tl('الوقت')),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('cr-time'),
              onPressed: _busy || _trying ? null : _pickTime,
              icon: const Icon(LucideIcons.clock300, size: 16),
              label: Text(crTimeLabel(_time)),
            ),
          ),
          const SizedBox(height: Sp.md),
          _label(tl('التكرار')),
          Wrap(
            spacing: Sp.xs,
            runSpacing: Sp.xs,
            children: [
              for (final d in kCrEveryChoices)
                DcDayChip(
                  key: ValueKey('cr-every-$d'),
                  label: crEveryLabel(d),
                  selected: _every == d,
                  onTap: () => setState(() {
                    _every = d;
                    _err = null;
                  }),
                ),
            ],
          ),
          if (_serverRunning) ...[
            const SizedBox(height: Sp.md),
            Text(tl('يجري تحديث اتّصاله الآن — تظهر النتيجة بآخر التنفيذات.'), key: const ValueKey('cr-server-running'), style: muted),
          ],
          if (trial != null) ...[
            const SizedBox(height: Sp.md),
            Row(
              key: const ValueKey('cr-trial'),
              children: [
                if (_trying)
                  const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  Icon(crOutcomeGood(trial.outcome) && trial.action != 'session_fb' ? LucideIcons.circleCheck300 : LucideIcons.circleAlert300,
                      size: 18, color: _runTone(trial)),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: Text(
                    _trying
                        ? (trial.action == kCrActReboot ? tl('جارٍ — أُرسل أمر إعادة التشغيل وننتظر رجوعه…') : tl('جارٍ — فُصلت جلسته وننتظر رجوعه…'))
                        : trial.text,
                    key: const ValueKey('cr-trial-text'),
                    maxLines: 3,
                    style: AppType.label(color: _trying ? AppColors.textHi : _runTone(trial)).copyWith(height: 1.45),
                  ),
                ),
              ],
            ),
          ],
          if (_runs.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            _label(tl('آخر التنفيذات')),
            for (final x in _runs.take(5))
              Padding(
                key: ValueKey('cr-run-${x.id}'),
                padding: const EdgeInsets.only(bottom: Sp.x6),
                child: Text(
                  tl('{0} · {1} — {2}', [crWhen(x.startedAt), x.kind == 'manual' ? tl('يدويّ') : tl('مجدول'), x.text]),
                  maxLines: 3,
                  style: AppType.muted(color: _runTone(x)).copyWith(height: 1.4),
                ),
              ),
          ],
          if (_err != null) ...[
            const SizedBox(height: Sp.md),
            Text(_err!, key: const ValueKey('cr-error'), style: AppType.muted(color: AppColors.error).copyWith(height: 1.45)),
          ],
        ],
      ),
    );
  }
}

/// «فصل الجلسة» · «إعادة تشغيل الجهاز» — بلاطتان صغيرتان بطراز [SheetChoiceTiles] (المختارة مملوءة بالبراند)؛ الثانية مقفلةٌ (🔒) بلا
/// صلاحيّة «إدارة الأجهزة»، ومعطّلةٌ حين لا يصل الخادم جهازه — والسطر تحتها يقول لماذا.
class _CrActionChoice extends StatelessWidget {
  const _CrActionChoice({
    required this.action,
    required this.enabled,
    required this.rebootLocked,
    required this.rebootOff,
    required this.onSelect,
  });
  final String action;
  final bool enabled;
  final bool rebootLocked;
  final bool rebootOff;
  final ValueChanged<String> onSelect;

  Widget _tile(String act, String label, IconData icon, {bool disabled = false, bool locked = false}) {
    final on = action == act;
    final fg = on ? AppColors.onBrand : (disabled ? AppColors.textMid : AppColors.textBody);
    // غير المتاحة (لا المقفلة 🔒 ولا المختارة) باهتةٌ بوضوح — والسطر تحتها يقول لماذا
    final faded = disabled && !locked && !on;
    return Expanded(
      child: Opacity(
        opacity: faded ? 0.5 : 1,
        child: Material(
          color: on ? AppColors.brand : AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          child: InkWell(
            key: ValueKey('cr-act-$act'),
            onTap: enabled && !disabled && !on ? () => onSelect(act) : null,
            borderRadius: BorderRadius.circular(R.lg),
            child: Ink(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(R.lg),
                border: Border.all(color: on ? AppColors.brand : AppColors.controlBorder, width: on ? BW.selected : BW.normal),
              ),
              padding: const EdgeInsets.symmetric(vertical: 9, horizontal: Sp.x6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(locked ? LucideIcons.lock300 : icon, size: 16, color: fg),
                  const SizedBox(width: Sp.x6),
                  // تسميةٌ لا تتّسع بجانب أيقونتها تنزل سطراً ثانياً لا تُقصّ (٣٢٠ × ١٫٢)
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      style: AppType.body(color: fg).copyWith(fontWeight: on ? FontWeight.w600 : FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return IntrinsicHeight(
      key: const ValueKey('cr-action'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _tile(kCrActSession, tl('فصل الجلسة'), LucideIcons.unplug300),
          const SizedBox(width: Sp.sm),
          _tile(kCrActReboot, tl('إعادة تشغيل الجهاز'), LucideIcons.power300, disabled: rebootLocked || rebootOff, locked: rebootLocked),
        ],
      ),
    );
  }
}
