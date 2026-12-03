import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/renew_requests_api.dart';
import '../../core/util/list_orders.dart';
import '../../core/util/order_rules.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../desktop/desk_widgets.dart';
import '../portal_settings/portal_settings_screen.dart';
import '../reports/v2/report_kit.dart';
import 'renew_widgets.dart';
import '../../widgets/merged_section.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «طلبات التفعيل» (٤ نوفمبر — المالك): مشتركوك يطلبون التجديد من تطبيقهم مع صورة التحويل. المفتوحة (بانتظارك ثمّ المقبولة) أو
/// آخر ٣٠ يوماً، والنقر يفتح الطلب بصورته وإجراءاته. الموظّف بلا «طلبات التفعيل» يراها مقفلةً لا مخفيّة.
class RenewRequestsScreen extends StatefulWidget {
  const RenewRequestsScreen({super.key});

  /// «كل الشركات»: للمفتوحة وحدها (الطلبات تصل لصفحتها وتُفعَّل منها) — من «قوائم أخرى» والجرس وإعدادات البوّابة معاً.
  ///
  /// ٨ نوفمبر (الخادم 99e1913): القائمة والصورة والإعدادات قراءةٌ موجَّهة لكلّ شركة — غير المفتوحة للعرض (القرارات من صفحتها).
  /// [openCompany] (٩ نوفمبر — «الكلّ» في الجرس وإشعارٌ لم يعد طلبه مفتوحاً): طلبات المفتوحة التي يعرضها الجرس، مثبَّتةً لها بلا
  /// تبديل الشريط ([MergedSection.openCompany]).
  static Widget mergedPage({bool openCompany = false}) => MergedSection(
      readOnly: true,
      prefixes: const ['/api/v2/portal/renew-requests', '/api/v2/portal/renew-settings'],
      perms: const ['renew_requests.use'],
      lockTitle: tl('طلبات التفعيل'),
      openCompany: openCompany,
      child: const RenewRequestsScreen());

  @override
  State<RenewRequestsScreen> createState() => _RenewRequestsScreenState();
}

class _RenewRequestsScreenState extends State<RenewRequestsScreen> {
  RenewAccess? _access;
  List<RenewRequest> _items = const [];
  int _pending = 0, _accepted = 0;
  bool _all = false;
  bool _loading = true;
  bool _failed = false;

  /// «الترتيب بالنقر» (المرحلة ٤ — كالموقع): الأنفع ثمّ يقلب ثمّ ترتيب الصفحة («بانتظارك» أوّلاً ثمّ المقبولة، الأحدث في كلٍّ).
  OrderValue? _sort;

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(OrderPrefs.loadTri(OrderPrefs.listKey('renew'), renewSort).then((v) {
      if (mounted && v != null) setState(() => _sort = v);
    }));
  }

  Future<void> _load() async {
    final a = await RenewRequestsApi.access();
    ({List<RenewRequest> items, int pending, int accepted})? l;
    if (a != null && a.available && a.canUse) l = await RenewRequestsApi.list(all: _all);
    if (!mounted) return;
    setState(() {
      _access = a;
      _failed = a == null || (a.available && a.canUse && l == null);
      if (l != null) {
        _items = _all ? l.items : sortOpenFirst(l.items);
        _pending = l.pending;
        _accepted = l.accepted;
      }
      _loading = false;
    });
    // الجرس يتبع ما رأيته هنا — للمفتوحة وحدها (شركةٌ أخرى معروضة هنا لا تكتب عدّادها فوق جرس المفتوحة)
    if (l != null && !_all && !(MergedSection.of(context)?.routed ?? false)) {
      await RenewRequestsState.ensureFresh(force: true);
    }
  }

  void _setView(bool all) {
    if (all == _all) return;
    setState(() {
      _all = all;
      _loading = true;
    });
    _load();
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
          title: Text(tl('طلبات التفعيل'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        ),
        title: tl('طلبات التفعيل'),
      ),
      body: MergedSectionBody(child: _loading
          ? const LookLoading(child: Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
                children: _body(),
              ),
            )),
    );
  }

  List<Widget> _body() {
    final a = _access;
    if (a == null) return [_center(LucideIcons.wifiOff300, tl('تعذّر جلب الطلبات الآن'), tl('اسحب للأسفل لإعادة المحاولة'))];
    if (!a.available) return [_center(LucideIcons.inbox300, tl('«طلبات التفعيل» غير مفعّلة لحسابك بعد'), '')];
    if (!a.canUse) {
      return [
        _center(LucideIcons.lock300, tl('لا صلاحيّة'),
            a.scoped ? tl('القسم يشمل كلّ مشتركي الحساب — لا يُفتح لموظّفٍ مقيَّد بمديرٍ فرعيّ') : tl('يفتحها لك المدير من صلاحيّاتك: «طلبات التفعيل من تطبيق المشترك — القسم»')),
      ];
    }
    return [
      if (!a.enabled) ...[
        Container(
          padding: const EdgeInsets.all(Sp.md),
          decoration: BoxDecoration(
            color: AppColors.warningSoftBg,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.warningSoftBorder),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tl('مشتركوك لا يرون «طلب التجديد» بتطبيقهم بعد — فعّله من «بوابة المشترك» واكتب رقم زين كاش أو الماستر.'),
                style: AppType.label(color: AppColors.warningOnSoft).copyWith(height: 1.5)),
            if (a.canEdit) ...[
              const SizedBox(height: Sp.sm),
              OutlinedButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PortalSettingsScreen.mergedPage())),
                child: Text(tl('فتح الإعداد')),
              ),
            ],
          ]),
        ),
        const SizedBox(height: Sp.md),
      ],
      Row(children: [
        Expanded(child: _stat(LucideIcons.hourglass300, tl('بانتظارك'), _pending, AppColors.warningOnSoft, AppColors.warningSoftBg)),
        const SizedBox(width: Sp.sm),
        Expanded(child: _stat(LucideIcons.clock300, tl('مقبول'), _accepted, AppColors.info, AppColors.infoSoftBg)),
      ]),
      const SizedBox(height: Sp.md),
      SegmentedButton<bool>(
        segments: [
          ButtonSegment(value: false, label: Text(tl('المفتوحة{0}', [_pending + _accepted > 0 ? ' (${_pending + _accepted})' : '']))),
          ButtonSegment(value: true, label: Text(tl('آخر ٣٠ يوماً'))),
        ],
        selected: {_all},
        showSelectedIcon: false,
        onSelectionChanged: (s) => _setView(s.first),
      ),
      const SizedBox(height: Sp.md),
      if (_failed)
        _center(LucideIcons.wifiOff300, tl('تعذّر جلب الطلبات الآن'), tl('اسحب للأسفل لإعادة المحاولة'))
      else if (_items.isEmpty)
        _center(LucideIcons.inbox300, _all ? tl('لا طلبات خلال ٣٠ يوماً') : tl('لا طلبات مفتوحة الآن'),
            tl('حين يطلب مشترك تجديد اشتراكه من تطبيقه يظهر هنا مع صورة التحويل'))
      else ...[
        if (_items.length > 1) ...[
          RpSortChips(
            key: const ValueKey('renew-sort'),
            fields: renewSort,
            value: _sort,
            onPick: (k) => setState(() => _sort = pickTri('renew', _sort, renewSort, k)),
          ),
          const SizedBox(height: Sp.sm),
        ],
        for (final r in sortOrKeep<RenewRequest>(_items, _sort, renewSort,
            (r, k) => renewSortValue(k, createdAt: r.createdAt, name: r.name, username: r.username, amount: r.amount))) ...[
          RenewRequestTile(
            request: r,
            onTap: () async {
              final info = MergedSection.of(context);
              await showRenewRequestSheet(context, r, readOnlyCompany: (info?.routed ?? false) ? info!.company!.name : null);
              if (mounted) await _load();
            },
          ),
          const SizedBox(height: Sp.sm),
        ],
      ],
    ];
  }

  Widget _stat(IconData icon, String label, int n, Color fg, Color bg) => Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        )),
        child: Row(children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(R.sm)),
            child: Icon(icon, size: 18, color: fg),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textMid))),
          Text('$n', style: AppType.statValue(color: fg)),
        ]),
      );

  Widget _center(IconData icon, String title, String sub) => Padding(
        padding: const EdgeInsets.only(top: Sp.mega),
        child: Column(children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(color: AppColors.brandSoftBg, shape: BoxShape.circle),
            child: Icon(icon, size: 30, color: AppColors.brand),
          ),
          const SizedBox(height: Sp.md),
          Text(title, textAlign: TextAlign.center, style: AppType.bodyStrong(color: AppColors.textHi)),
          if (sub.isNotEmpty) ...[
            const SizedBox(height: Sp.xs),
            Text(sub, textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
          ],
        ]),
      );
}
