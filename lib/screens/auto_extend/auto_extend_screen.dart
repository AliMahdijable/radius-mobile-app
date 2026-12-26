import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/auto_activate_api.dart' show AaResult;
import '../../api/auto_extend_api.dart';
import '../../api/company_route.dart';
import '../../core/widgets/permission_locked.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../models/merged_company.dart' show MergedProvider;
import '../../services/merged_mode.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/merged_section.dart';
import '../../widgets/skeleton.dart';
import '../desktop/desk_widgets.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «التمديد التلقائي» — مشتركو الصفحة الذين يُمدَّدون كلّ ليلة (١٤ ديسمبر ٢٠٢٦، server/autoExtend.js): مفعّل لهم، تمديدات الليلة، وحال كلٍّ
/// (التالي متى، كم مُدّد، أو لماذا توقّف) و«إيقاف» / «أعد التشغيل». الضبط لمشتركٍ جديد من نافذة التمديد. يفتحها إشعار التمديد ونتيجته.
class AutoExtendScreen extends StatefulWidget {
  const AutoExtendScreen({super.key, this.load, this.stop, this.restart});
  final Future<AaResult<AxList>> Function()? load;
  final Future<AaResult<AxRule?>> Function(String idx)? stop;
  final Future<AaResult<AxRule>> Function(AxRule r)? restart;

  static String get title => tl('التمديد التلقائي');

  /// «كل الشركات» (١٧ ديسمبر — المالك: «تمام اكمل بعد تعميم الميزات الاخرى بوضع الشركتين»): قواعد الشركة المختارة في الشريط بمكانها —
  /// القائمة موجَّهة لها، والإيقاف و«أعد التشغيل» لمشتركٍ واحد بمرجع نافذته في شركته (الخادم: auto-extend · auto-extend-*). المُضافة
  /// وفايبر اكس والوطنيّ لا تخدمها (الخادم للساس وايرث لنك) ⇒ «غير متاح». كتابتها الموجَّهة غير مُعلَنة ⇒ الزرّ مقفلٌ بسببها.
  static Widget mergedPage() => MergedSection(
      prefixes: const ['/api/v2/auto-extend'],
      perms: const [kAxPerm],
      lockTitle: title,
      serves: (c) => c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink,
      servesNote: tl('هذه الشركة لا تعطي التمديد التلقائي من هنا — للساس وايرث لنك'),
      child: const AutoExtendScreen());

  @override
  State<AutoExtendScreen> createState() => _AutoExtendScreenState();
}

class _AutoExtendScreenState extends State<AutoExtendScreen> {
  AaResult<AxList>? _res;
  bool _loading = true;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    // قراءة القسم بشركته في الشجرة («كل الشركات»)؛ خارج الوضع كما كانت
    final key = MergedSection.routeKeyOf(context);
    final r = await CompanyRoute.pin(key, () => (widget.load ?? AutoExtendApi.list)());
    if (!mounted) return;
    // حالة المفتوحة العامّة («قوائم أخرى» والإشعار) لها وحدها — شركة قسمٍ غيرها لا تُكتب فيها
    if (r.ok && r.data != null && key == null) AutoExtendState.seen(r.data!);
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

  Future<void> _toggle(AxRule r) async {
    if (_busy.contains(r.idx)) return;
    // شركة القسم تُلتقط لحظة الضغط؛ الكتابة صريحةٌ بها وبمرجع نافذة المشترك
    final key = MergedSection.routeKeyOf(context);
    final why = _routedLock(key);
    if (why != null) {
      showNoPermission(context, action: true, message: why);
      return;
    }
    setState(() => _busy.add(r.idx));
    final AaResult<Object?> out = r.enabled
        ? await MergedOps.writeAt(key, r.idx, () => (widget.stop ?? AutoExtendApi.stop)(r.idx))
        : await MergedOps.writeAt(
            key,
            r.idx,
            () => (widget.restart ??
                (x) => AutoExtendApi.save(x.idx, hour: x.hour, times: x.until == null ? (x.times ?? 3) : null, until: x.until, profileId: x.profileId))(r));
    if (!mounted) return;
    setState(() => _busy.remove(r.idx));
    if (!out.ok) {
      unawaited(showSheetSnack(context, out.message ?? tl('تعذّر — أعد المحاولة'), isError: true));
      return;
    }
    unawaited(showSheetSnack(context, r.enabled ? tl('أُوقف التمديد التلقائي لـ{0}', [r.display]) : tl('عاد التمديد التلقائي لـ{0}', [r.display])));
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
          title: Text(AutoExtendScreen.title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        ),
        title: AutoExtendScreen.title,
      ),
      body: _loading
          ? const LookLoading(child: Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge), children: _body()),
            ),
    );
  }

  List<Widget> _body() {
    final r = _res;
    final l = r?.data;
    if (r == null || !r.ok || l == null) {
      return [_center(LucideIcons.wifiOff300, r?.message ?? tl('تعذّرت قراءة التمديد التلقائي'), tl('اسحب للأسفل لإعادة المحاولة'))];
    }
    if (!l.supported) return [_center(LucideIcons.repeat300, l.reason ?? tl('غير متاحٍ لشركتك بعد'), '')];
    if (!l.enabled) {
      return [_center(LucideIcons.repeat300, l.frozen ? tl('التمديد التلقائي موقوفٌ مؤقّتاً') : tl('التمديد التلقائي غير مفتوحٍ لصفحتك بعد'), '')];
    }
    final rules = [...l.rules]..sort((a, b) {
        final c = (a.enabled ? 0 : 1) - (b.enabled ? 0 : 1);
        if (c != 0) return c;
        return (a.nextAt ?? DateTime(2100)).compareTo(b.nextAt ?? DateTime(2100));
      });
    final on = rules.where((x) => x.enabled).length;
    return [
      Row(children: [
        Expanded(child: _stat(LucideIcons.repeat300, '$on', tl('مفعّل لهم'), AppColors.brand)),
        const SizedBox(width: Sp.sm),
        Expanded(child: _stat(LucideIcons.moon300, '${l.tonight}', tl('تمديدات الليلة'), AppColors.info)),
      ]),
      const SizedBox(height: Sp.md),
      Text(tl('مشتركون يُمدَّدون 24 ساعة كلّ ليلة بساعتها إن انتهى اشتراكهم ولم يجدّدوا — بالنقاط، حتى حدّك. يتوقّف وحده إذا جدّد أو نفدت النقاط. تضبطه من نافذة «تمديد».'),
          style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5)),
      const SizedBox(height: Sp.md),
      if (rules.isEmpty)
        _center(LucideIcons.repeat300, tl('ليس لديك مشتركٌ بتمديدٍ تلقائيّ بعد'), tl('افتح «تمديد» لمشترك وشغّل «التمديد التلقائي»'))
      else
        for (final x in rules) ...[_card(x), const SizedBox(height: Sp.sm)],
    ];
  }

  Widget _stat(IconData icon, String value, String label, Color tone) => Container(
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

  Widget _card(AxRule r) {
    final head = axHeadline(r);
    final busy = _busy.contains(r.idx);
    return Material(
      key: ValueKey('ax-row-${r.idx}'),
      color: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md), side: BorderSide(color: AppColors.border, width: 0.5)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r.display, maxLines: 2, style: AppType.bodyBold().copyWith(color: AppColors.textHi)),
              if ((r.name ?? '').isNotEmpty && (r.username ?? '').isNotEmpty)
                Text(r.username!, textDirection: TextDirection.ltr, style: AppType.muted(color: AppColors.textMid)),
              const SizedBox(height: Sp.xxs),
              Row(children: [
                Icon(head.ok ? LucideIcons.clock300 : LucideIcons.circlePause300, size: 14, color: head.ok ? AppColors.info : AppColors.warning),
                const SizedBox(width: Sp.x6),
                Expanded(
                  child: Text(head.text, key: ValueKey('ax-head-${r.idx}'),
                      style: AppType.label(color: head.ok ? AppColors.info : AppColors.warning).copyWith(height: 1.4)),
                ),
              ]),
            ]),
          ),
          const SizedBox(width: Sp.sm),
          TextButton(
            key: ValueKey('ax-toggle-${r.idx}'),
            onPressed: busy ? null : () => _toggle(r),
            child: Text(r.enabled ? tl('إيقاف') : tl('أعد التشغيل'),
                style: AppType.bodyBold(color: r.enabled ? AppColors.error : AppColors.brand)),
          ),
        ]),
      ),
    );
  }

  Widget _center(IconData icon, String title, String sub) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Sp.huge),
        child: Column(children: [
          Icon(icon, size: 40, color: AppColors.textMid),
          const SizedBox(height: Sp.sm),
          Text(title, textAlign: TextAlign.center, style: AppType.bodyBold().copyWith(color: AppColors.textHi)),
          if (sub.isNotEmpty) ...[
            const SizedBox(height: Sp.xxs),
            Text(sub, textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
          ],
        ]),
      );
}

/// نقرة إشعار «التمديد التلقائي» (تمّ / توقّف / غير مؤكَّد) ⇒ هذه الشاشة.
Future<bool> openAutoExtendPush(NavigatorState nav, Map<String, dynamic> data) async {
  if (data['type'] != 'auto_extend') return false;
  await nav.push(MaterialPageRoute<void>(builder: (_) => const AutoExtendScreen()));
  return true;
}
