import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/disable_schedule_api.dart';
import '../../api/company_route.dart';
import '../../models/merged_company.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../theme/colors.dart';
import '../../widgets/skeleton.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/merged_section.dart';
import '../../services/merged_mode.dart';
import '../desktop/desk_widgets.dart';
import 'disable_schedule_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «التعطيل المجدول» — كلّ مشتركي الصفحة المجدولين (١٢ ديسمبر ٢٠٢٦، server/disableSchedule.js): جدول كلٍّ بنصّه وحاله الآن من
/// الخادم، والفعّالة أوّلاً (المعطّلون الآن أعلاها) ثمّ السابقة. النقر يفتح ورقته (تعديل · «شغّله الآن» · إيقاف). الضبط لمشتركٍ جديد
/// من صفحة المشترك. يفتحها إشعار «تعذّر التعطيل/التشغيل المجدول».
class DisableSchedulesScreen extends StatefulWidget {
  const DisableSchedulesScreen({super.key, this.load});

  /// بديلٌ للاختبار.
  final Future<DsResult<DsList>> Function()? load;

  static String get title => tl('التعطيل المجدول');

  /// «كل الشركات» (١٣ ديسمبر — المالك: «لازم تشتغل بوضع الشركتين»): جداول الشركة المختارة في الشريط بمكانها — القائمة موجَّهة لها،
  /// والحفظ و«شغّله الآن» والإيقاف من ورقة الصفّ بمرجع نافذة المشترك في شركته (الخادم: disable-schedules · disable-schedule-*).
  /// فايبر اكس والوطنيّ القديم لا يعطيان الإيقاف ⇒ «غير متاح».
  static Widget mergedPage() => MergedSection(
      prefixes: const ['/api/v2/disable-schedules'],
      perms: const ['subscribers.toggle', 'subscribers.view'],
      lockTitle: title,
      serves: (c) => c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink || c.provider == MergedProvider.kit,
      servesNote: tl('هذه الشركة لا تعطي إيقاف المشترك وتشغيله من هنا — الجدولة غير ممكنة لها'),
      child: const DisableSchedulesScreen());

  @override
  State<DisableSchedulesScreen> createState() => _DisableSchedulesScreenState();
}

class _DisableSchedulesScreenState extends State<DisableSchedulesScreen> {
  DsResult<DsList>? _res;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    // قراءة القسم بشركته في الشجرة («كل الشركات»)؛ خارج الوضع كما كانت
    final r = await CompanyRoute.pin(MergedSection.routeKeyOf(context), () => (widget.load ?? DisableScheduleApi.list)());
    if (!mounted) return;
    if (r.ok && r.data != null) DisableScheduleState.seen(r.data!);
    setState(() {
      _res = r;
      _loading = false;
    });
  }

  Future<void> _open(DsItem it) async {
    // شركة القسم تُلتقط عند فتح الورقة؛ كتاباتها صريحةٌ بها وبمرجع نافذة المشترك (لا تأخذ شركةً من قسمٍ ظاهر بعدها)
    final key = MergedSection.routeKeyOf(context);
    final out = await showDisableScheduleSheet(
      context,
      idx: it.idx,
      title: MergedOps.withCompany(it.display, key),
      username: it.username ?? it.idx,
      name: it.name,
      current: it,
      save: (i, b) => MergedOps.writeAt(key, i, () => DisableScheduleApi.save(i, b)),
      resume: (i) => MergedOps.writeAt(key, i, () => DisableScheduleApi.resume(i)),
      stop: (i) => MergedOps.writeAt(key, i, () => DisableScheduleApi.stop(i)),
    );
    if (out == null || !mounted) return;
    unawaited(showSheetSnack(context, out.message, isError: !out.ok));
    unawaited(_load());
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
          title: Text(DisableSchedulesScreen.title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        ),
        title: DisableSchedulesScreen.title,
      ),
      body: _loading
          ? const LookLoading(child: Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
                children: _body(),
              ),
            ),
    );
  }

  List<Widget> _body() {
    final r = _res;
    final l = r?.data;
    if (r == null || !r.ok || l == null) {
      return [_center(LucideIcons.wifiOff300, r?.message ?? tl('تعذّرت قراءة جداول التعطيل'), tl('اسحب للأسفل لإعادة المحاولة'))];
    }
    if (!l.available) return [_center(LucideIcons.calendarOff300, tl('«التعطيل المجدول» غير مفعّلٍ لحسابك بعد'), '')];
    if (!l.supported) return [_center(LucideIcons.calendarOff300, l.reason ?? tl('غير متاحٍ لشركتك'), '')];
    final live = [for (final x in l.items) if (x.isLive) x]..sort((a, b) => (b.disabledNow ? 1 : 0) - (a.disabledNow ? 1 : 0));
    final past = [for (final x in l.items) if (!x.isLive) x];
    final cut = live.where((x) => x.disabledNow).length;
    return [
      Text(tl('مشتركون يُعطَّلون في أوقاتٍ تحدّدها ويعودون للعمل تلقائيّاً بعدها. تضبطه من صفحة المشترك ← «المزيد» ← «التعطيل المجدول».'),
          style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5)),
      const SizedBox(height: Sp.md),
      if (live.isEmpty && past.isEmpty)
        _center(LucideIcons.calendarOff300, tl('لا مشترك بجدول تعطيلٍ بعد'), tl('افتح المشترك ← «المزيد» ← «التعطيل المجدول»'))
      else ...[
        _head(tl('الفعّالة'), live.length, cut > 0 ? tl('معطّلون الآن: {0}', [cut]) : null),
        if (live.isEmpty)
          Padding(padding: const EdgeInsets.symmetric(vertical: Sp.sm), child: Text(tl('لا جدول فعّال'), style: AppType.muted(color: AppColors.textMid)))
        else
          for (final x in live) ...[_card(x), const SizedBox(height: Sp.sm)],
        if (past.isNotEmpty) ...[
          const SizedBox(height: Sp.md),
          _head(tl('السابقة'), past.length, null),
          for (final x in past) ...[_card(x), const SizedBox(height: Sp.sm)],
        ],
      ],
    ];
  }

  Widget _head(String t, int n, String? side) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.x6),
      child: Wrap(
        spacing: Sp.sm,
        runSpacing: Sp.xxs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('$t ($n)', style: AppType.label(color: AppColors.textMid).copyWith(fontWeight: FontWeight.w700)),
          if (side != null)
            Container(
              key: const ValueKey('ds-cut-now'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
              decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(R.pill)),
              child: Text(side, style: AppType.muted(color: AppColors.warning).copyWith(fontWeight: FontWeight.w700)),
            ),
        ],
      ),
    );
  }

  Widget _card(DsItem it) {
    final tone = dsTone(it.state);
    final toneColor = switch (tone) { DsTone.cut => AppColors.warning, DsTone.bad => AppColors.error, DsTone.ok => AppColors.textHi, DsTone.muted => AppColors.textMid };
    return Material(
      key: ValueKey('ds-row-${it.idx}'),
      color: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md), side: BorderSide(color: AppColors.border, width: 0.5)),
      child: InkWell(
        customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
        onTap: () => _open(it),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.calendarOff300, size: 16, color: it.isLive ? (tone == DsTone.cut ? AppColors.warning : AppColors.brand) : AppColors.textMid),
                  const SizedBox(width: Sp.x6),
                  Expanded(
                    child: Text(it.display, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyBold().copyWith(color: AppColors.textHi)),
                  ),
                  Icon(LucideIcons.chevronLeft300, size: 16, color: AppColors.textMid),
                ],
              ),
              if ((it.name ?? '').isNotEmpty && (it.username ?? '').isNotEmpty)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 22),
                  child: Text(it.username!, textDirection: TextDirection.ltr, style: AppType.muted(color: AppColors.textMid)),
                ),
              const SizedBox(height: Sp.xxs),
              Text(it.summary, style: AppType.label(color: AppColors.textHi).copyWith(height: 1.45)),
              const SizedBox(height: Sp.xxs),
              Text(it.stateText, key: ValueKey('ds-row-state-${it.idx}'), style: AppType.label(color: toneColor).copyWith(fontWeight: FontWeight.w700, height: 1.45)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _center(IconData icon, String title, String sub) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.huge),
      child: Column(
        children: [
          Icon(icon, size: 40, color: AppColors.textMid),
          const SizedBox(height: Sp.sm),
          Text(title, textAlign: TextAlign.center, style: AppType.bodyBold().copyWith(color: AppColors.textHi)),
          if (sub.isNotEmpty) ...[
            const SizedBox(height: Sp.xxs),
            Text(sub, textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
          ],
        ],
      ),
    );
  }
}

/// نقرة إشعار «تعذّر التعطيل/التشغيل المجدول» ⇒ هذه الشاشة.
Future<bool> openDisableSchedulePush(NavigatorState nav, Map<String, dynamic> data) async {
  if (data['type'] != 'disable_schedule') return false;
  await nav.push(MaterialPageRoute<void>(builder: (_) => const DisableSchedulesScreen()));
  return true;
}
