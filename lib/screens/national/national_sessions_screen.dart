import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/national_more_api.dart';
import '../../core/util/list_orders.dart';
import '../../core/util/order_rules.dart';
import '../reports/v2/report_kit.dart';
import '../../api/national_portal_api.dart';
import '../../core/util/bidi.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../desktop/desk_widgets.dart';
import 'national_more_widgets.dart';
import 'national_widgets.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الجلسات» — المشروع الوطنيّ (١ نوفمبر، قسم البوّابة نفسه): المتّصلون الآن وغير المتّصلين، ببحثٍ باسم الجهاز (بالبوّابة) أو باسم
/// المشترك (داخل الصفحة المعروضة وحدها — يُقال ذلك) وفلتر الزون، صفحاتٌ من ٢٥. البطاقة مختصرة (الاسم والجهاز، الزون والمدّة
/// والاستهلاك)، والنقر يفتح تفاصيل الجلسة (الآيبي والماك والبداية والباقة). قراءةٌ وحدها — لا «قطع الاتصال» من هنا. الخادم
/// `/api/v2/ftth/sessions` (العقد §4)؛ بلا صلاحيّة البوّابة ⇒ قفلٌ هادئ بسببه.
class NationalSessionsScreen extends StatefulWidget {
  const NationalSessionsScreen({super.key, this.initialOnline = true});

  /// true = «متّصل الآن» أوّلاً.
  final bool initialOnline;

  @override
  State<NationalSessionsScreen> createState() => _NationalSessionsScreenState();
}

class _NationalSessionsScreenState extends State<NationalSessionsScreen> {
  late bool _online = widget.initialOnline;
  String _q = '';
  String _zone = '';
  NationalLookups? _lk;

  /// قفل القسم (البوّابة لا تعطيه لمستخدمك، أو تجريبيٌّ لم يُفتح للحساب) — بدل «تعذّر».
  NationalMoreResult<Object?>? _locked;
  final _p = NationalPaged<NationalSession>();

  /// «رتّب حسب» (٢٤ نوفمبر): اليوزر أو الزون — البوّابة ترتّب، ويُحفظ كالموقع.
  OrderValue _sort = portalSortInitial['sessions']!;

  @override
  void initState() {
    super.initState();
    _reload();
    unawaited(OrderPrefs.load(OrderPrefs.listKey('ftth-sessions'), ftthSessionSort, portalSortInitial['sessions']!).then((v) {
      if (mounted && v != _sort) {
        _sort = v;
        _reload();
      }
    }));
    // الزونات لورقة الفلاتر من الآن (كاش ستّ ساعات بالخادم) — لا «جارٍ تحميل الخيارات» عند فتحها
    _loadLookups();
  }

  void _loadLookups() {
    NationalPortalApi.lookups().then((v) {
      if (mounted && v != null) setState(() => _lk = v);
    });
  }

  @override
  void dispose() {
    _p.dispose();
    super.dispose();
  }

  void _reload() {
    _p.reset();
    _locked = null;
    setState(() {});
    _next();
  }

  void _next() {
    final online = _online;
    final so = portalSortArgs(_sort, portalSortInitial['sessions']!);
    _p.next(
      (page) async {
        final r = await NationalMoreApi.sessions(online: online, page: page, q: _q, zone: _zone, sort: so.sort, sortDir: so.dir);
        if (r.locked && mounted && online == _online) _locked = r;
        return r.toResult();
      },
      onChange: () {
        if (mounted) setState(() {});
      },
      alive: () => mounted,
    );
  }

  Future<void> _openFilters() async {
    if (_lk == null) _loadLookups();
    final v = await showNationalFilters(context, sections: [
      NationalFilterSection(
        key: 'zone',
        title: tl('الزون'),
        value: _zone,
        options: _lk?.zones?.map((x) => NationalChoice(x.id, x.name.isEmpty ? x.id : x.name)).toList(),
        allLabel: tl('كلّ الزونات'),
      ),
    ]);
    if (v == null || !mounted) return;
    setState(() => _zone = v['zone'] ?? '');
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    final inPage = _p.raw['filtered_in_page'] == true && _q.isNotEmpty;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(tl('الجلسات'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
          iconTheme: IconThemeData(color: AppColors.textHi),
        ),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async => _reload(),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
            children: [
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: true, label: Text(tl('متّصل الآن')), icon: Icon(LucideIcons.wifi300, size: 16)),
                  ButtonSegment(value: false, label: Text(tl('غير متّصل')), icon: Icon(LucideIcons.wifiOff300, size: 16)),
                ],
                selected: {_online},
                showSelectedIcon: false,
                onSelectionChanged: (s) {
                  setState(() => _online = s.first);
                  _reload();
                },
              ),
              const SizedBox(height: Sp.md),
              Row(
                children: [
                  Expanded(
                    child: NationalSearchField(
                      hint: tl('اسم الجهاز أو المشترك'),
                      initial: _q,
                      onChanged: (v) {
                        _q = v;
                        _reload();
                      },
                    ),
                  ),
                  const SizedBox(width: Sp.sm),
                  NationalFilterButton(active: _zone.isEmpty ? 0 : 1, onTap: _openFilters),
                ],
              ),
              if (inPage) ...[
                const SizedBox(height: Sp.sm),
                Text(tl('البحث بالاسم داخل الصفحة المعروضة وحدها — ابحث باسم الجهاز لكلّ النتائج'),
                    style: AppType.micro(color: AppColors.textMid)),
              ] else if (_p.total != null && _p.rows.isNotEmpty) ...[
                const SizedBox(height: Sp.sm),
                Text(
                  _online ? tl('متّصل الآن: {0}', [nationalCount(_p.total)]) : tl('غير متّصل: {0}', [nationalCount(_p.total)]),
                  style: AppType.micro(color: AppColors.textMid),
                ),
              ],
              const SizedBox(height: Sp.md),
              if (_locked == null) ...[
                RpSortChips(
                  key: const ValueKey('nat-sessions-sort'),
                  fields: ftthSessionSort,
                  value: _sort,
                  onPick: (k) {
                    setState(() => _sort = pickOrder('ftth-sessions', _sort, ftthSessionSort, k));
                    _reload();
                  },
                ),
                const SizedBox(height: Sp.sm),
              ],
              ..._body(),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _body() {
    if (_p.rows.isEmpty) {
      final l = _locked;
      if (l != null) return [NationalLockedBox(title: l.lockTitle, text: l.error ?? '')];
      if (_p.error != null) return [NationalStateBox.error(text: _p.error!, onRetry: _reload)];
      if (_p.pending) return const [NationalStateBox.pending()];
      if (_p.loading || _p.page == 0) return const [NationalStateBox.loading()];
      final filtered = _q.isNotEmpty || _zone.isNotEmpty;
      return [
        NationalStateBox.empty(
          text: filtered ? tl('لا جلسات تطابق البحث') : (_online ? 'لا أحد متّصلٌ الآن' : 'لا يوجد غير متّصلين'),
          icon: _online ? LucideIcons.wifi300 : LucideIcons.wifiOff300,
        ),
      ];
    }
    return [
      for (final s in _p.rows) ...[
        _SessionCard(s: s, onlineTab: _online, onTap: () => _openSession(s)),
        const SizedBox(height: Sp.sm),
      ],
      if (_p.hasMore)
        NationalLoadMore(loading: _p.loading, onTap: _next, shown: _p.rows.length, total: _p.total, unit: tl('جلسة')),
    ];
  }

  void _openSession(NationalSession s) => showAppSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        barrierColor: AppColors.scrim,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _SessionSheet(s: s, onlineTab: _online),
      );
}

/// الحالة: «منتهي» للاشتراك المنتهي، وإلّا متّصل/غير متّصل.
Widget _statusChip(NationalSession s, bool online) => s.expired == true
    ? ToneChip(label: tl('منتهي'), tone: AppTone.warning, dense: true)
    : online
        ? ToneChip(label: tl('متّصل'), tone: AppTone.success, icon: LucideIcons.wifi300, dense: true)
        : ToneChip(label: tl('غير متّصل'), tone: AppTone.neutral, dense: true);

class _SessionCard extends StatelessWidget {
  const _SessionCard({required this.s, required this.onlineTab, required this.onTap});
  final NationalSession s;
  final bool onlineTab;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    final online = s.online ?? onlineTab;
    final name = s.customer?.name.isNotEmpty == true ? s.customer!.name : null;
    return NationalCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name ?? (s.username.isEmpty ? '—' : s.username),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: name == null ? TextDirection.ltr : null,
                      style: AppType.listName(color: AppColors.textHi),
                    ),
                    if (name != null && s.username.isNotEmpty) ...[
                      const SizedBox(height: 2), // نقطتا «ي» في آخر الاسم لا تلمسان اليوزر
                      Text(s.username, textDirection: TextDirection.ltr, style: AppType.micro(color: AppColors.textMid)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: Sp.sm),
              _statusChip(s, online),
            ],
          ),
          const SizedBox(height: Sp.sm),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              if (s.zone != null) nationalMeta(LucideIcons.mapPin300, s.zone!, ltr: true),
              if (online && s.durationSec != null) nationalMeta(LucideIcons.clock300, nationalDuration(s.durationSec)),
              // التحميل وحده بالبطاقة (سطرٌ واحد بعرض ٣٢٠)؛ الرفع والآيبي والماك في التفاصيل
              if (online && s.download != null) nationalMeta(LucideIcons.arrowDown300, nationalBytes(s.download), ltr: true),
              if (!online && s.plan != null) nationalMeta(LucideIcons.package300, s.plan!, ltr: true),
            ],
          ),
        ],
      ),
    );
  }
}

/// تفاصيل الجلسة كاملةً — ما لا يعطيه الصفّ «—».
class _SessionSheet extends StatelessWidget {
  const _SessionSheet({required this.s, required this.onlineTab});
  final NationalSession s;
  final bool onlineTab;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    final online = s.online ?? onlineTab;
    String v(String? x) => x == null || x.isEmpty ? '—' : x;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: online ? LucideIcons.wifi300 : LucideIcons.wifiOff300,
        title: s.customer?.name.isNotEmpty == true ? s.customer!.name : tl('تفاصيل الجلسة'),
        subtitle: online ? tl('متّصل الآن') : tl('غير متّصل'),
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(alignment: AlignmentDirectional.centerStart, child: _statusChip(s, online)),
          const SizedBox(height: Sp.md),
          NationalInfoGroup(children: [
            NationalInfoRow(icon: LucideIcons.router300, label: tl('اسم الجهاز'), value: v(s.username), ltr: true),
            NationalInfoRow(icon: LucideIcons.mapPin300, label: tl('الزون'), value: v(s.zone), ltr: true),
            NationalInfoRow(icon: LucideIcons.package300, label: tl('الاشتراك'), value: v(s.plan), ltr: true),
            NationalInfoRow(icon: LucideIcons.calendarClock300, label: tl('بداية الجلسة'), value: s.startedAt == null ? '—' : iso(nationalTime(s.startedAt))),
            NationalInfoRow(icon: LucideIcons.clock300, label: tl('مدّة الجلسة'), value: nationalDuration(s.durationSec)),
            NationalInfoRow(icon: LucideIcons.network300, label: 'IP', value: v(s.ip), ltr: true),
            NationalInfoRow(icon: LucideIcons.cpu300, label: 'MAC', value: v(s.mac), ltr: true),
            NationalInfoRow(icon: LucideIcons.arrowDown300, label: tl('التحميل'), value: nationalBytes(s.download), ltr: true),
            NationalInfoRow(icon: LucideIcons.arrowUp300, label: tl('الرفع'), value: nationalBytes(s.upload), ltr: true),
          ]),
          if (!online) ...[
            const SizedBox(height: Sp.sm),
            Text(tl('البوّابة لا تعطي عنوان IP ولا المدّة لغير المتّصل'), style: AppType.micro(color: AppColors.textMid)),
          ],
        ],
      ),
    );
  }
}
