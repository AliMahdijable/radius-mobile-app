import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/company_route.dart';
import '../../api/debt_cutoff_api.dart' show DcResult, dcIqd, dcAt;
import '../../api/debt_cutoff_manual_api.dart';
import '../../services/merged_mode.dart';
import '../../core/widgets/sheet_scaffold.dart' show showSheetSnack;
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'debt_cutoff_manual_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «مواعيد الإيقاف» (١٠ ديسمبر — المالك: «نضيف لهم قسم … واحد مسوي فد 10 يوزر يريد يعرف يا اللي مسويهم ايقاف ذولا»): كلّ من حدّد له
/// الوكيل «إيقاف بتاريخ» — المعلّقة بموعدها وما بقي عليها، وإلغاءٌ أو تغييرٌ بنقرة، وسجلّ ما انتهى (طُفي · سدّد قبله · ألغيته).
///
/// بطاقةٌ بصفحة «إيقاف المدينين» ([DcManualCard]: أقرب ٤ والعدد) وشاشةٌ كاملة ([DcManualScreen]).

/// صفّ موعدٍ واحد: الاسم والدين، ثمّ سطر المؤقّت أو نتيجته، و«تغيير» للمعلّق.
class DcManualRow extends StatelessWidget {
  const DcManualRow({super.key, required this.item, this.onEdit, this.now});
  final DcManual item;
  final VoidCallback? onEdit;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final pending = item.pending;
    final tone = switch (item.status) {
      DcManualStatus.pending => AppColors.warningOnSoft,
      DcManualStatus.done => AppColors.textMid,
      DcManualStatus.paid => AppColors.success,
      DcManualStatus.cancelled => AppColors.textMid,
      DcManualStatus.failed || DcManualStatus.missed => AppColors.error,
    };
    final icon = switch (item.status) {
      DcManualStatus.pending => LucideIcons.timer300,
      DcManualStatus.done => LucideIcons.powerOff300,
      DcManualStatus.paid => LucideIcons.circleCheck300,
      DcManualStatus.cancelled => LucideIcons.timerOff300,
      DcManualStatus.failed || DcManualStatus.missed => LucideIcons.triangleAlert300,
    };
    return Padding(
      key: ValueKey('dcm-row-${item.id}'),
      padding: const EdgeInsets.symmetric(vertical: Sp.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.display,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (item.debt != null && item.debt! > 0) ...[
                      const SizedBox(width: Sp.sm),
                      Text(
                        dcIqd(item.debt!),
                        textDirection: TextDirection.ltr,
                        style: AppType.label(color: pending ? AppColors.error : AppColors.textMid).copyWith(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: Sp.xxs),
                // قطعٌ لا تنكسر بمنتصفها على الشاشة الضيّقة: «ينطفي 2026/12/13 · 14:00» ثمّ «بعد 3 أيّام» (كانت «بعد» بسطرٍ و«3 أيّام» بآخر)
                Wrap(
                  spacing: 5,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(icon, size: 13, color: tone),
                    Text(
                      pending ? tl('يُوقَف {0}', [dcmWhen(item.runAtMs)]) : dcmResult(item),
                      style: AppType.muted(color: tone).copyWith(fontSize: 11.5, fontWeight: pending ? FontWeight.w600 : FontWeight.w500),
                    ),
                    Text(
                      pending ? '— ${dcmLeft(item.runAtMs, now: now)}' : '· ${dcmWhen(item.doneAtMs ?? item.runAtMs)}',
                      style: AppType.muted(color: tone).copyWith(fontSize: 11.5, fontWeight: pending ? FontWeight.w600 : FontWeight.w500),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (pending && onEdit != null) ...[
            const SizedBox(width: Sp.sm),
            TextButton(
              key: ValueKey('dcm-edit-${item.id}'),
              onPressed: onEdit,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
                foregroundColor: AppColors.brand,
              ),
              child: Text(tl('تغيير')),
            ),
          ],
        ],
      ),
    );
  }
}

/// سطر السجلّ: «أُوقف 3 · سدّد قبل موعده 1 · أُلغي 2».
String dcmHistoryLine(Map<String, int> c) => [
      if ((c['done'] ?? 0) > 0) tl('أُوقف {0}', [c['done']]),
      if ((c['paid'] ?? 0) > 0) tl('سدّد قبل موعده {0}', [c['paid']]),
      if ((c['cancelled'] ?? 0) > 0) tl('أُلغي {0}', [c['cancelled']]),
      if (((c['failed'] ?? 0) + (c['missed'] ?? 0)) > 0) tl('لم يُوقَف {0}', [(c['failed'] ?? 0) + (c['missed'] ?? 0)]),
    ].join(' · ');

/// يفتح ورقة الموعد لصفّ — للتغيير أو الإلغاء ⇒ true إن تغيّر شيء.
///
/// [routeKey] («كل الشركات»، ١٧ ديسمبر): شركة قسم «إيقاف المدينين» — الضبط بنافذة المشترك ومرجعها فيها، والإلغاء برقمه هناك، والعنوان
/// يسمّيها؛ وعلامات قائمة المفتوحة لا تُعاد لها.
Future<bool> dcmEditRow(BuildContext context, DcManual item, {DcmSend? send, DcmCancel? cancel, String? routeKey}) async {
  final key = routeKey;
  final out = await showDcManualSheet(
    context,
    idx: item.idx,
    username: item.username,
    title: MergedOps.withCompany(item.display, key),
    debt: item.debt,
    current: item,
    send: send ??
        (key == null
            ? null
            : ({idx, required username, required runAtMs, required warn}) =>
                MergedOps.writeAt(key, idx, () => DebtCutoffManualApi.schedule(idx: idx, username: username, runAtMs: runAtMs, warn: warn))),
    cancel: cancel ?? (key == null ? null : (id) => CompanyRoute.run(key, () => DebtCutoffManualApi.cancel(id))),
  );
  if (out == null || !context.mounted) return false;
  if (key == null) unawaited(DcManualMarks.load(force: true));
  showSheetSnack(context, out.cancelled ? tl('أُلغي موعد الإيقاف') : dcmTimerLine(out.saved!));
  return true;
}

/// بطاقة «مواعيد الإيقاف» بصفحة «إيقاف المدينين»: العدد، وأقرب [shown] مواعيد، وسطر السجلّ — «الكلّ» يفتح الشاشة.
class DcManualCard extends StatelessWidget {
  const DcManualCard({super.key, required this.list, required this.onChanged, this.shown = 4, this.now, this.routeKey});
  final DcManualList? list;
  final VoidCallback onChanged;
  final int shown;
  final DateTime? now;

  /// «كل الشركات» (١٧ ديسمبر): شركة قسم «إيقاف المدينين» (الشاشة وتعديل السطر لها)؛ null = المفتوحة.
  final String? routeKey;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final l = list;
    final items = l?.items ?? const <DcManual>[];
    final history = l == null ? '' : dcmHistoryLine(l.counts);
    Future<void> openAll() async {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => DcManualScreen(now: now, routeKey: routeKey)));
      onChanged();
    }

    return Container(
      key: const ValueKey('dcm-card'),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: items.isNotEmpty ? AppColors.warningSoftBorder : AppColors.border),
      ),
      padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, Sp.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(LucideIcons.timer300, size: 18, color: items.isNotEmpty ? AppColors.warning : AppColors.textMid),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Text(tl('مواعيد الإيقاف'), maxLines: 2, style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
              ),
              if (items.isNotEmpty)
                Text(
                  '${items.length}',
                  key: const ValueKey('dcm-count'),
                  style: AppType.label(color: AppColors.warningOnSoft).copyWith(fontWeight: FontWeight.w700),
                ),
              if (l != null && (items.length > shown || history.isNotEmpty))
                TextButton(
                  key: const ValueKey('dcm-all'),
                  onPressed: openAll,
                  style: TextButton.styleFrom(minimumSize: const Size(0, 32), padding: const EdgeInsets.symmetric(horizontal: Sp.sm)),
                  child: Text(tl('الكلّ')),
                ),
            ],
          ),
          const SizedBox(height: Sp.xxs),
          Text(
            items.isEmpty
                ? tl('لم تحدّد تاريخ إيقافٍ لأيّ مشترك — من صفحة المشترك: «المزيد» ثمّ «إيقاف بتاريخ».')
                : tl('يُوقَفون مرّةً واحدة في موعدهم إن بقوا مدينين — ومن يسدّد قبل موعده يُلغى موعده تلقائيّاً.'),
            style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5, height: 1.5),
          ),
          for (final (i, it) in items.take(shown).indexed) ...[
            if (i == 0) const SizedBox(height: Sp.xs) else Divider(height: 1, color: AppColors.border),
            DcManualRow(item: it, now: now, onEdit: () async {
              if (await dcmEditRow(context, it, routeKey: routeKey)) onChanged();
            }),
          ],
          if (history.isNotEmpty) ...[
            Divider(height: Sp.md, color: AppColors.border),
            Row(
              children: [
                Icon(LucideIcons.history300, size: 14, color: AppColors.textMid),
                const SizedBox(width: Sp.x6),
                Expanded(
                  child: Text(history, key: const ValueKey('dcm-history-line'), style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5)),
                ),
              ],
            ),
            const SizedBox(height: Sp.xxs),
          ],
        ],
      ),
    );
  }
}

/// الشاشة الكاملة: المعلّقة (الأقرب أوّلاً) ثمّ السجلّ (الأحدث أوّلاً).
class DcManualScreen extends StatefulWidget {
  const DcManualScreen({super.key, this.load, this.now, this.routeKey});
  final Future<DcResult<DcManualList>> Function()? load;
  final DateTime? now;

  /// «كل الشركات» (١٧ ديسمبر): شركة قسم «إيقاف المدينين»؛ null = المفتوحة.
  final String? routeKey;

  @override
  State<DcManualScreen> createState() => _DcManualScreenState();
}

class _DcManualScreenState extends State<DcManualScreen> {
  DcManualList? _list;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final r = await dcAt(widget.routeKey, widget.load ?? DebtCutoffManualApi.list);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _list = r.data ?? _list;
      _error = r.ok ? null : (r.message ?? tl('تعذّر جلب مواعيد الإيقاف'));
    });
    // علامات قائمة المشتركين للمفتوحة وحدها
    if (r.ok && widget.routeKey == null) DcManualMarks.put(r.data!.items);
  }

  Widget _section(String title, List<DcManual> items, {required bool editable}) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      ),
      padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, Sp.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
          for (final (i, it) in items.indexed) ...[
            if (i > 0) Divider(height: 1, color: AppColors.border),
            DcManualRow(
              item: it,
              now: widget.now,
              onEdit: editable
                  ? () async {
                      if (await dcmEditRow(context, it, routeKey: widget.routeKey)) unawaited(_load());
                    }
                  : null,
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final l = _list;
    return Scaffold(
      appBar: AppBar(title: Text(tl('مواعيد الإيقاف'))),
      body: _loading && l == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                key: const ValueKey('dcm-screen'),
                padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.huge),
                children: [
                  if (_error != null && l == null)
                    Text(_error!, style: AppType.body(color: AppColors.error))
                  else ...[
                    if (l!.items.isEmpty)
                      Text(tl('لم تحدّد تاريخ إيقافٍ لأيّ مشترك — من صفحة المشترك: «المزيد» ثمّ «إيقاف بتاريخ».'),
                          style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5))
                    else
                      _section(tl('المعلّقة ({0})', [l.items.length]), l.items, editable: true),
                    if (l.history.isNotEmpty) ...[
                      const SizedBox(height: Sp.md),
                      _section(tl('السجلّ'), l.history, editable: false),
                    ],
                  ],
                ],
              ),
            ),
    );
  }
}
