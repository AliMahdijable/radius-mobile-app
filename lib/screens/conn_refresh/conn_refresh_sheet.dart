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
typedef CrSaveFn = Future<CrResult<CrRule>> Function(String idx, {required String time, required int everyDays, bool enabled});
typedef CrRemoveFn = Future<CrResult<bool>> Function(String idx);
typedef CrRunNowFn = Future<CrResult<String>> Function(String idx);
typedef CrRunFn = Future<CrResult<CrRun>> Function(String id);

/// مدّة السؤال عن نتيجة «جرّب الآن»: الخادم ينتظر رجوعه حتى ستّ دقائق.
const Duration kCrPollEvery = Duration(seconds: 3);
const Duration kCrPollMax = Duration(minutes: 8);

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
    final r = await (widget.save ?? ConnRefreshApi.save)(widget.idx, time: _time, everyDays: _every, enabled: true);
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
    if (_busy || _trying || _frozen) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dc) => AlertDialog(
        title: Text(tl('تحديث اتّصاله الآن؟'), style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 16, fontWeight: FontWeight.w700)),
        content: Text(
          tl('ستُفصل جلسته من الشركة الآن ثمّ نتأكّد أنّه رجع متّصلاً — ينقطع عنه الإنترنت ثوانيَ معدودة.'),
          style: AppType.subtitle(color: AppColors.textMid),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dc).pop(false), child: Text(tl('إلغاء'))),
          FilledButton(
            key: const ValueKey('cr-try-confirm'),
            onPressed: () => Navigator.of(dc).pop(true),
            child: Text(tl('حدّث الآن')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _trying = true;
      _err = null;
      _trial = const CrRun(id: '', kind: 'manual', outcome: 'running');
      _trialAt = DateTime.now();
    });
    final r = await (widget.runNow ?? ConnRefreshApi.runNow)(widget.idx);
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
    final overdue = _trialAt != null && DateTime.now().difference(_trialAt!) > kCrPollMax;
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
              onPressed: _busy || _trying || _frozen || _serverRunning ? null : _tryNow,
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
                    cur.enabled
                        ? tl('{0} {1} — القادم {2}', [crEveryLabel(cur.everyDays), crTimeLabel(cur.time), crWhen(cur.nextAt)])
                        : tl('الجدول موقوف'),
                    style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700, height: 1.45),
                  ),
                  if (cur.lastOutcome != null) ...[
                    const SizedBox(height: Sp.xxs),
                    Text(
                      tl('آخر مرّة ({0}): {1}', [crWhen(cur.lastAt), crOutcomeText(cur.lastOutcome, backS: cur.lastBackS)]),
                      key: const ValueKey('cr-last'),
                      style: AppType.muted(color: _toneOf(cur.lastOutcome)).copyWith(height: 1.4),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: Sp.md),
          ],
          Text(
            tl('يفصل جلسته من الشركة بالوقت الذي تختاره ثمّ يتأكّد أنّه رجع متّصلاً — لا يحتاج من جهازه شيئاً. وإن كان يحمّل وقتها يُؤجَّل نصف ساعة.'),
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
                  Icon(crOutcomeGood(trial.outcome) ? LucideIcons.circleCheck300 : LucideIcons.circleAlert300, size: 18, color: _toneOf(trial.outcome)),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: Text(
                    _trying ? tl('جارٍ — فُصلت جلسته وننتظر رجوعه…') : trial.text,
                    key: const ValueKey('cr-trial-text'),
                    maxLines: 3,
                    style: AppType.label(color: _trying ? AppColors.textHi : _toneOf(trial.outcome)).copyWith(height: 1.45),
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
                  style: AppType.muted(color: _toneOf(x.outcome)).copyWith(height: 1.4),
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
