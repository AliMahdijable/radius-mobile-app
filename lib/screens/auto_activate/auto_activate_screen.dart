import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/auto_activate_api.dart';
import '../../api/company_route.dart';
import '../../api/debt_due_api.dart';
import '../../core/widgets/permission_locked.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../models/merged_company.dart' show MergedProvider;
import '../../services/merged_mode.dart';
import '../../theme/colors.dart';
import '../../widgets/skeleton.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/merged_section.dart';
import '../desktop/desk_widgets.dart';
import 'auto_activate_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «التفعيل التلقائي» — كلّ مشتركي الصفحة المجدولين (١٠ ديسمبر ٢٠٢٦، الخادم ffbaf389): متى يتفعّل كلٌّ وبأيّ دفع، آخر نتيجة،
/// و«تعديل» و«ألغِ هالمرّة» و«إيقاف». الضبط لمشتركٍ جديد من صفحة المشترك. يفتحها إشعار «تفعيل تلقائي قريب» ونتيجته.
class AutoActivateScreen extends StatefulWidget {
  const AutoActivateScreen({super.key, this.load});

  /// بديلٌ للاختبار.
  final Future<AaResult<AaList>> Function()? load;

  static String get title => tl('التفعيل التلقائي');

  /// «كل الشركات» (١٧ ديسمبر — المالك: «تمام اكمل بعد تعميم الميزات الاخرى بوضع الشركتين»): قواعد الشركة المختارة في الشريط بمكانها —
  /// القائمة موجَّهة لها، والتعديل و«ألغِ هالمرّة» والإيقاف من ورقة الصفّ بمرجع نافذة المشترك في شركته (الخادم: auto-activate ·
  /// auto-activate-*). ايرث لنك والمُضافة لا تخدمها (الخادم للساس وحده) ⇒ «غير متاح». كتابتها الموجَّهة غير مُعلَنة ⇒ الصفّ مقفلٌ بسببها.
  static Widget mergedPage() => MergedSection(
      prefixes: const ['/api/v2/auto-activate'],
      perms: const [kAaPerm],
      lockTitle: title,
      // الساس وايرث لنك (١٧ ديسمبر — الخادم b864bb7c وممرّ ايرث لنك e8bbf70e) — المُضافة وفايبر اكس لا تعطيه
      serves: (c) => c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink,
      servesNote: tl('هذه الشركة لا تعطي التفعيل التلقائي من هنا — للساس وايرث لنك'),
      child: const AutoActivateScreen());

  @override
  State<AutoActivateScreen> createState() => _AutoActivateScreenState();
}

class _AutoActivateScreenState extends State<AutoActivateScreen> {
  AaResult<AaList>? _res;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    // قراءة القسم بشركته في الشجرة («كل الشركات»)؛ خارج الوضع كما كانت
    final key = MergedSection.routeKeyOf(context);
    final r = await CompanyRoute.pin(key, () => (widget.load ?? AutoActivateApi.list)());
    if (!mounted) return;
    // حالة المفتوحة العامّة («قوائم أخرى» والإشعار) لها وحدها — شركة قسمٍ غيرها لا تُكتب فيها
    if (r.ok && r.data != null && key == null) AutoActivateState.seen(r.data!);
    setState(() {
      _res = r;
      _loading = false;
    });
  }

  /// شركة القسم وكتابتها لا تُقبل الآن ⇒ سبب القفل (القراءة باقية): «كل الصفحات» للموظّف، أو routed_writes غير مُعلَن.
  String? _routedLock(String? key) {
    if (key == null) return null;
    return MergedOps.writeLockAt(key) ?? (_res?.data?.routedWrites == true ? null : tl('من صفحتها الآن — افتحها وحدها من «شركاتي»'));
  }

  Future<void> _open(AaRule r) async {
    final l = _res?.data;
    // شركة القسم تُلتقط عند فتح الورقة؛ كتاباتها صريحةٌ بها وبمرجع نافذة المشترك (لا تأخذ شركةً من قسمٍ ظاهر بعدها)
    final key = MergedSection.routeKeyOf(context);
    final why = _routedLock(key);
    if (why != null) {
      showNoPermission(context, action: true, message: why);
      return;
    }
    final out = await showAutoActivateSheet(
      context,
      idx: r.idx,
      title: MergedOps.withCompany(r.display, key),
      username: r.username,
      current: r,
      notifyDaysMax: l?.notifyDaysMax ?? 30,
      frozen: l?.frozen ?? false,
      save: (i, {required mode, required repeat, runAt, required payment, partialAmount, required notifyDays, dueDays, dueMode, maxDebt}) =>
          MergedOps.writeAt(
              key,
              i,
              () => AutoActivateApi.save(i,
                  mode: mode,
                  repeat: repeat,
                  runAt: runAt,
                  payment: payment,
                  partialAmount: partialAmount,
                  notifyDays: notifyDays,
                  dueDays: dueDays,
                  dueMode: dueMode,
                  maxDebt: maxDebt)),
      skip: (i, on) => MergedOps.writeAt(key, i, () => AutoActivateApi.skip(i, on)),
      remove: (i) => MergedOps.writeAt(key, i, () => AutoActivateApi.remove(i)),
      // اقتراح «موعد التسديد» من شركة القسم (مساره خارج بادئة القسم)
      dueFetch: key == null ? null : () => CompanyRoute.run(key, () => DebtDueApi.forSub(idx: r.idx, username: (r.username ?? '').trim())),
    );
    if (out == null || !mounted) return;
    final saved = r.isFree ? tl('حُفظ التجديد التلقائي') : tl('حُفظ التفعيل التلقائي');
    final stopped = r.isFree ? tl('توقّف التجديد التلقائي') : tl('توقّف التفعيل التلقائي');
    unawaited(showSheetSnack(context, out.removed ? stopped : saved));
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
          title: Text(AutoActivateScreen.title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        ),
        title: AutoActivateScreen.title,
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
      return [_center(LucideIcons.wifiOff300, r?.message ?? tl('تعذّرت قراءة التفعيل التلقائي'), tl('اسحب للأسفل لإعادة المحاولة'))];
    }
    if (!l.supported) return [_center(LucideIcons.calendarClock300, l.reason ?? tl('غير متاحٍ لشركتك بعد'), '')];
    if (!l.enabled) {
      return [_center(LucideIcons.calendarClock300, l.frozen ? tl('التفعيل التلقائي موقوفٌ مؤقّتاً') : tl('التفعيل التلقائي غير مفتوحٍ لصفحتك بعد'), '')];
    }
    final rules = [...l.rules]..sort((a, b) {
        int rank(AaRule x) => !x.enabled ? 2 : (x.nextAt != null ? 0 : 1);
        final c = rank(a) - rank(b);
        if (c != 0) return c;
        return (a.nextAt ?? DateTime(2100)).compareTo(b.nextAt ?? DateTime(2100));
      });
    return [
      Text(tl('مشتركون يُفعَّلون تلقائيّاً في موعدهم بطريقة الدفع التي اخترتها، ويصلك إشعار قبله. تضبطه من صفحة المشترك ← «التفعيل التلقائي».'),
          style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5)),
      const SizedBox(height: Sp.md),
      if (rules.isEmpty)
        _center(LucideIcons.calendarClock300, tl('ليس لديك مشتركٌ بتفعيلٍ تلقائيّ بعد'), tl('افتح المشترك واضغط «التفعيل التلقائي»'))
      else
        for (final x in rules) ...[_card(x), const SizedBox(height: Sp.sm)],
    ];
  }

  Widget _card(AaRule r) {
    final head = aaHeadline(r);
    final last = aaLastText(r);
    return Material(
      key: ValueKey('aa-row-${r.idx}'),
      color: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md), side: BorderSide(color: AppColors.border, width: 0.5)),
      child: InkWell(
        customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
        onTap: () => _open(r),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.calendarClock300, size: 16, color: head.ok ? AppColors.brand : AppColors.textMid),
                  const SizedBox(width: Sp.x6),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(r.display, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: AppType.bodyBold().copyWith(color: AppColors.textHi)),
                        ),
                        // «فري» (١٥ ديسمبر): يوزرٌ من قسم الفري يُجدَّد ببيع شهر — كوسم الموقع
                        if (r.isFree) ...[
                          const SizedBox(width: Sp.x6),
                          Container(
                            key: ValueKey('aa-row-free-${r.idx}'),
                            padding: const EdgeInsets.symmetric(horizontal: Sp.x6, vertical: 1),
                            decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.pill)),
                            child: Text(tl('فري'), style: AppType.microBold(color: AppColors.textMid)),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(LucideIcons.chevronLeft300, size: 16, color: AppColors.textMid),
                ],
              ),
              if ((r.name ?? '').isNotEmpty && (r.username ?? '').isNotEmpty)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 22),
                  child: Text(r.username!, textDirection: TextDirection.ltr, style: AppType.muted(color: AppColors.textMid)),
                ),
              const SizedBox(height: Sp.xxs),
              Text(head.text, style: AppType.label(color: head.ok ? AppColors.textHi : AppColors.textMid).copyWith(height: 1.45)),
              if (last != null) ...[
                const SizedBox(height: Sp.xxs),
                Text(last, style: AppType.muted(color: r.lastStatus == 'applied' ? AppColors.success : AppColors.warning).copyWith(height: 1.4)),
              ],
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

/// نقرة إشعار «التفعيل التلقائي» (قريب أو نتيجته) ⇒ هذه الشاشة.
Future<bool> openAutoActivatePush(NavigatorState nav, Map<String, dynamic> data) async {
  if (data['type'] != 'auto_activate') return false;
  await nav.push(MaterialPageRoute<void>(builder: (_) => const AutoActivateScreen()));
  return true;
}
