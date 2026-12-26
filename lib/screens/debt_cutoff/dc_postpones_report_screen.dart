import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/debt_cutoff_api.dart' show DcResult, dcDay;
import '../../api/debt_cutoff_schedule_api.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/skeleton.dart';
import '../desktop/desk_widgets.dart';
import '../reports/debt_cutoff_screen.dart' show DcDayChip;
import 'dc_texts.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «تقرير التأجيلات» (١٦ ديسمبر ٢٠٢٦ — المالك: «لازم بالتقارير مثلا نشوف هذا اليوزر كم عملية تأجيل صارت إليه»): بفترةٍ يختارها الوكيل —
/// كم تأجيلاً لكلّ مشترك (الأكثر أوّلاً) ومجموع أيّامه وآخر سببٍ ومن فعله، ومن أجّل، والأسباب. الموظّف الذي جعله مديره يرى حركاته وحده
/// يرى ما أجّله هو وحده (الخادم يفرضه).
class DcPostponesReportScreen extends StatefulWidget {
  const DcPostponesReportScreen({super.key, this.load, this.now});

  /// بديل الخادم للاختبار.
  final Future<DcResult<DcPostponeReport>> Function({String? from, String? to, String? reason})? load;
  final DateTime? now;

  static String get title => tl('تقرير التأجيلات');

  @override
  State<DcPostponesReportScreen> createState() => _DcPostponesReportScreenState();
}

const List<int> _periods = [7, 30, 90];

class _DcPostponesReportScreenState extends State<DcPostponesReportScreen> {
  DcResult<DcPostponeReport>? _res;
  bool _loading = true;
  int _days = 30;
  String? _reason;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  static String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    final gen = ++_gen;
    setState(() => _loading = true);
    // يوم بغداد: «آخر ٣٠ يوماً» = من بداية اليوم قبل ٢٩ يوماً حتى نهاية اليوم
    final today = (widget.now ?? DateTime.now()).toUtc().add(const Duration(hours: 3));
    final to = _ymd(today);
    final from = _ymd(today.subtract(Duration(days: _days - 1)));
    final r = await (widget.load ?? ({String? from, String? to, String? reason}) => DebtCutoffScheduleApi.report(from: from, to: to, reason: reason))(
        from: from, to: to, reason: _reason);
    if (!mounted || gen != _gen) return;
    setState(() {
      _res = r;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          iconTheme: IconThemeData(color: AppColors.textHi),
          title: Text(DcPostponesReportScreen.title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        ),
        title: DcPostponesReportScreen.title,
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge), children: _body()),
      ),
    );
  }

  List<Widget> _body() {
    final r = _res;
    final rep = r?.data;
    return [
      Wrap(
        key: const ValueKey('dcr-periods'),
        spacing: Sp.xs,
        runSpacing: Sp.xs,
        children: [
          for (final d in _periods)
            DcDayChip(
              key: ValueKey('dcr-period-$d'),
              label: d == 7 ? tl('آخر أسبوع') : d == 30 ? tl('آخر 30 يوماً') : tl('آخر 90 يوماً'),
              selected: _days == d,
              onTap: () {
                if (_days == d) return;
                setState(() => _days = d);
                unawaited(_load());
              },
            ),
        ],
      ),
      const SizedBox(height: Sp.xs),
      Wrap(
        key: const ValueKey('dcr-reasons'),
        spacing: Sp.xs,
        runSpacing: Sp.xs,
        children: [
          for (final code in <String?>[null, ...kDcReasons.map((x) => x.code), 'none'])
            DcDayChip(
              key: ValueKey('dcr-reason-${code ?? 'all'}'),
              label: code == null ? tl('كلّ الأسباب') : code == 'none' ? tl('بلا سبب') : dcReasonText(code),
              selected: _reason == code,
              onTap: () {
                if (_reason == code) return;
                setState(() => _reason = code);
                unawaited(_load());
              },
            ),
        ],
      ),
      const SizedBox(height: Sp.md),
      if (_loading && rep == null)
        const LookLoading(child: Padding(padding: EdgeInsets.all(Sp.xl), child: Center(child: CircularProgressIndicator())))
      else if (r == null || rep == null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Sp.xl),
          child: Text(r?.message ?? tl('تعذّرت قراءة تقرير التأجيلات'), textAlign: TextAlign.center, style: AppType.body(color: AppColors.error)),
        )
      else ...[
        Row(children: [
          Expanded(child: _stat(LucideIcons.calendarPlus300, '${rep.postpones}', tl('تأجيلاً'), AppColors.warning, 'dcr-total')),
          const SizedBox(width: Sp.sm),
          Expanded(child: _stat(LucideIcons.users300, '${rep.subsCount}', tl('مشتركاً'), AppColors.brand, 'dcr-subs')),
          const SizedBox(width: Sp.sm),
          Expanded(child: _stat(LucideIcons.repeat300, '${rep.repeaters}', tl('أُجّلوا 3 مرّاتٍ فأكثر'), AppColors.error, 'dcr-repeaters')),
        ]),
        const SizedBox(height: Sp.md),
        if (rep.postpones == 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.xl),
            child: Text(tl('لا تأجيلات في هذه الفترة'), textAlign: TextAlign.center, style: AppType.bodyBold().copyWith(color: AppColors.textMid)),
          )
        else ...[
          _section(tl('الأكثر تأجيلاً')),
          for (final s in rep.subs) _subRow(s),
          if (rep.truncated) Text(tl('تُعرض الأكثر تأجيلاً وحدها'), style: AppType.muted(color: AppColors.textMid)),
          const SizedBox(height: Sp.md),
          _section(tl('من أجّل')),
          for (final e in rep.employees)
            _line(
              e.employeeId == null ? tl('المدير') : (e.by ?? tl('موظّف')),
              tl('{0} — {1}', [dcTimesText(e.count), dcSubsText(e.subs)]),
              'dcr-emp-${e.employeeId ?? 'manager'}',
            ),
          const SizedBox(height: Sp.md),
          _section(tl('الأسباب')),
          for (final x in rep.reasons) _line(dcReasonText(x.reason, x.label), dcTimesText(x.count), 'dcr-why-${x.reason ?? 'none'}'),
        ],
      ],
    ];
  }

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.only(bottom: Sp.xs),
        child: Text(t, style: AppType.label(color: AppColors.textMid).copyWith(fontWeight: FontWeight.w700)),
      );

  Widget _stat(IconData icon, String value, String label, Color tone, String key) => Container(
        key: ValueKey(key),
        padding: const EdgeInsets.all(Sp.md),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: AppColors.border, width: 0.5),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: tone),
          const SizedBox(height: Sp.xs),
          Text(value, style: AppType.title(color: AppColors.textHi)),
          Text(label, maxLines: 2, style: AppType.muted(color: AppColors.textMid)),
        ]),
      );

  Widget _subRow(DcReportSub s) {
    final last = s.last;
    return Container(
      key: ValueKey('dcr-sub-${s.sub}'),
      margin: const EdgeInsets.only(bottom: Sp.sm),
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: s.count >= 3 ? AppColors.warning : AppColors.border, width: 0.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: Sp.sm, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(s.display, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.bodyBold().copyWith(color: AppColors.textHi)),
          Text(tl('أُجّل {0}', [dcTimesText(s.count)]), style: AppType.label(color: s.count >= 3 ? AppColors.warning : AppColors.textMid).copyWith(fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: Sp.xxs),
        Text(
          last == null
              ? tl('مجموع التأجيل: {0}', [dcDaysText(s.days)])
              : tl('مجموع التأجيل: {0} — آخرها {1}: {2} ({3})', [dcDaysText(s.days), dcDay(last.atMs), dcWhyText(last), dcByText(last)]),
          maxLines: 3,
          style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.4),
        ),
      ]),
    );
  }

  Widget _line(String a, String b, String key) => Padding(
        key: ValueKey(key),
        padding: const EdgeInsets.only(bottom: Sp.xs),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(a, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textHi))),
          const SizedBox(width: Sp.sm),
          Flexible(child: Text(b, maxLines: 2, textAlign: TextAlign.end, style: AppType.label(color: AppColors.textMid))),
        ]),
      );
}
