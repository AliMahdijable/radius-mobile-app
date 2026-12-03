import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/national_more_api.dart';
import '../../core/util/list_orders.dart';
import '../../core/util/order_rules.dart';
import '../reports/v2/report_kit.dart';
import '../../api/national_sheet_api.dart';
import '../../api/national_team_api.dart';
import '../../core/util/bidi.dart';
import '../../core/util/format.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../services/permissions_service.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../desktop/desk_widgets.dart';
import 'national_more_widgets.dart';
import 'national_team_sheet.dart';
import 'national_widgets.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «فريقي» — المشروع الوطنيّ (١ نوفمبر، تبويب البوّابة نفسه): مستخدمو حساب الشريك في البوّابة — الاسم واليوزر (آخر ٤ أرقام حين
/// يكون هاتفاً) والوظيفة وحدّ المحفظة («غير محدود» بلا حدّ، «—» للرئيسيّ وما لا يُقرأ) وآخر تسجيل دخول، وعدد الأعضاء.
/// والإضافة والتعديل والحذف (٢ نوفمبر — كالموقع) لصاحب الحساب حين تسمح البوّابة («إدارة أعضاء الفريق») ومفتاح الكتابة: «إضافة عضو»
/// أعلى الصفحة، و«تعديل»/«حذف» لكلّ عضوٍ يقول الخادم can_manage (لا الرئيسيّ ولا أنت). **لا هاتف ولا بريد أبداً** (الخادم لا
/// يرسلهما). الخادم `/api/v2/ftth/team` (العقد §5).
class NationalTeamScreen extends StatefulWidget {
  const NationalTeamScreen({super.key});

  @override
  State<NationalTeamScreen> createState() => _NationalTeamScreenState();
}

class _NationalTeamScreenState extends State<NationalTeamScreen> {
  String _q = '';
  NationalMoreResult<Object?>? _locked;
  final _p = NationalPaged<NationalTeamMember>();

  /// الإدارة مسموحةٌ لهذا الحساب؟ صاحب الحساب + مفتاح الكتابة + صلاحيّة البوّابة (المجهولة لا تقفل).
  bool _canManage = false;

  @override
  void initState() {
    super.initState();
    _reload();
    unawaited(OrderPrefs.loadTri(OrderPrefs.listKey('ftth-team'), ftthTeamSort).then((v) {
      if (mounted && v != null) setState(() => _sort = v);
    }));
    if (!Perms.isEmployee) {
      NationalSheetApi.beta().then((b) {
        if (!mounted || b == null) return;
        setState(() => _canManage = b.on && b.canWrite && b.lockOf('team_manage') == null);
      });
    }
  }

  Future<void> _addMember() async {
    final changed = await showNationalTeamSheet(context);
    if (changed == true && mounted) _reload();
  }

  Future<void> _editMember(NationalTeamMember m) async {
    final changed = await showNationalTeamSheet(context, member: m);
    if (changed == true && mounted) _reload();
  }

  Future<void> _deleteMember(NationalTeamMember m) async {
    final name = m.name.isNotEmpty ? m.name : (m.login ?? tl('العضو'));
    final go = await showConfirmSheet(
      context,
      title: tl('حذف «{0}» من فريقك؟', [name]),
      message: tl('لا يدخل بوّابة المشروع الوطني بعدها، ولا رجوع بعد الحذف.'),
      confirmLabel: tl('حذف'),
      cancelLabel: tl('تراجع'),
      icon: LucideIcons.trash2300,
      tone: AppTone.danger,
    );
    if (go != true || !mounted) return;
    final r = await NationalTeamApi.remove(m.id!);
    if (!mounted) return;
    if (r.ok) {
      showSheetSnack(context, r.outcome == 'applied' ? tl('حُذف «{0}» من فريقك', [name]) : (r.message ?? tl('قبلت البوّابة الحذف — حدّث «فريقي» لتتأكّد')),
          duration: Duration(seconds: r.outcome == 'applied' ? 3 : 8));
      _reload();
      return;
    }
    showSheetSnack(context, r.unconfirmed ? (r.message ?? tl('لم يتأكّد الحذف — حدّث «فريقي» وتحقّق')) : r.text,
        isError: !r.unconfirmed, duration: const Duration(seconds: 10), autoExplain: false);
    if (r.unconfirmed) _reload();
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

  /// «رتّب حسب» (٢٤ نوفمبر): البوّابة لا ترتّب «فريقي» ⇒ عندنا على القائمة كاملة (تُجلب بقيّتها أوّلاً حتى ٥٠٠)، والثالثة ترجعها.
  OrderValue? _sort;
  bool _loadingAll = false;

  List<NationalTeamMember> get _shown => sortOrKeep<NationalTeamMember>(
        _p.rows,
        _sort,
        ftthTeamSort,
        (m, k) => ftthTeamSortValue(k,
            name: m.name, login: m.login, role: m.role, isMain: m.main, limited: m.limited, walletLimit: m.walletLimit, lastLogin: m.lastLogin),
      );

  void _pickSort(String k) {
    setState(() => _sort = pickTri('ftth-team', _sort, ftthTeamSort, k));
    unawaited(_loadAllForSort());
  }

  Future<void> _loadAllForSort() async {
    if (_loadingAll) return;
    _loadingAll = true;
    try {
      while (mounted && _sort != null && _p.hasMore && _p.error == null && !_p.pending && _p.rows.length < 500) {
        final before = _p.rows.length;
        await _p.next(
          (page) async {
            final r = await NationalMoreApi.team(page: page, q: _q);
            if (r.locked && mounted) _locked = r;
            return r.toResult();
          },
          onChange: () {
            if (mounted) setState(() {});
          },
          alive: () => mounted,
        );
        if (_p.rows.length == before) break;
      }
    } finally {
      _loadingAll = false;
    }
  }

  void _next() {
    _p.next(
      (page) async {
        final r = await NationalMoreApi.team(page: page, q: _q);
        if (r.locked && mounted) _locked = r;
        return r.toResult();
      },
      onChange: () {
        if (mounted) setState(() {});
      },
      alive: () => mounted,
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(tl('فريقي'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
          iconTheme: IconThemeData(color: AppColors.textHi),
          actions: [
            if (_canManage)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: Sp.sm),
                child: TextButton.icon(
                  onPressed: _addMember,
                  icon: const Icon(LucideIcons.userPlus300, size: 18),
                  label: Text(tl('إضافة عضو')),
                ),
              ),
          ],
        ),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async => _reload(),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
            children: [
              if (_locked == null) ...[
                NationalSearchField(
                  hint: tl('الاسم أو اليوزر'),
                  initial: _q,
                  onChanged: (v) {
                    _q = v;
                    _reload();
                  },
                ),
                if (_p.total != null && _p.rows.isNotEmpty) ...[
                  const SizedBox(height: Sp.sm),
                  Text(tl('الأعضاء: {0}', [nationalCount(_p.total)]), style: AppType.micro(color: AppColors.textMid)),
                ],
                const SizedBox(height: Sp.md),
              ],
              if (_locked == null && (_p.rows.length > 1 || _p.hasMore)) ...[
                RpSortChips(key: const ValueKey('nat-team-sort'), fields: ftthTeamSort, value: _sort, onPick: _pickSort),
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
      return [
        NationalStateBox.empty(
          text: _q.isNotEmpty ? tl('لا يوجد عضوٌ يطابق البحث') : tl('لا يوجد أعضاء في فريقك'),
          icon: LucideIcons.usersRound300,
        ),
      ];
    }
    // بعد الترتيب تُجلب البقيّة أوّلاً: ترتيب جزءٍ كأنّه الكلّ لا يُعرض
    if (_sort != null && _p.hasMore) {
      if (!_loadingAll && !_p.loading && _p.error == null) unawaited(_loadAllForSort());
      return const [NationalStateBox.loading()];
    }
    return [
      for (final m in _shown) ...[
        _MemberCard(
          m: m,
          onEdit: _canManage && m.canManage && m.id != null ? () => _editMember(m) : null,
          onDelete: _canManage && m.canManage && m.id != null ? () => _deleteMember(m) : null,
        ),
        const SizedBox(height: Sp.sm),
      ],
      if (_p.hasMore)
        NationalLoadMore(loading: _p.loading, onTap: _next, shown: _p.rows.length, total: _p.total, unit: tl('عضو')),
    ];
  }
}

class _MemberCard extends StatelessWidget {
  const _MemberCard({required this.m, this.onEdit, this.onDelete});
  final NationalTeamMember m;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    // كالبوّابة: حدّه، أو «غير محدود» (بلا محفظةٍ محدودة)، و«—» للمستخدم الرئيسيّ وما لا يُقرأ
    final wallet = switch (m.limited) {
      true => 'حدّ المحفظة: ${m.walletLimit == null ? '—' : iso(formatIQD(m.walletLimit!))}',
      false => 'حدّ المحفظة: غير محدود',
      null => 'حدّ المحفظة: —',
    };
    final role = m.role.isNotEmpty ? m.role : (m.main ? 'مشرف' : 'عضو الفريق');
    final login = m.login;
    return NationalCard(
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
                    Text(m.name.isEmpty ? (login ?? '—') : m.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.listName(color: AppColors.textHi)),
                    if (login != null && m.name.isNotEmpty) ...[
                      const SizedBox(height: 2), // نقطتا «ي» في آخر الاسم لا تلمسان اليوزر
                      Text(login, textDirection: TextDirection.ltr, style: AppType.micro(color: AppColors.textMid)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: Sp.sm),
              Flexible(child: ToneChip(label: role, tone: m.main ? AppTone.info : AppTone.neutral, dense: true)),
              if (onEdit != null || onDelete != null)
                PopupMenuButton<String>(
                  tooltip: tl('إدارة العضو'),
                  icon: Icon(LucideIcons.ellipsisVertical300, size: 18, color: AppColors.textMid),
                  onSelected: (v) => v == 'edit' ? onEdit?.call() : onDelete?.call(),
                  itemBuilder: (_) => [
                    if (onEdit != null)
                      PopupMenuItem(value: 'edit', child: Row(children: [Icon(LucideIcons.userPen300, size: 16), SizedBox(width: 8), Text(tl('تعديل'))])),
                    if (onDelete != null)
                      PopupMenuItem(value: 'delete', child: Row(children: [Icon(LucideIcons.trash2300, size: 16), SizedBox(width: 8), Text(tl('حذف'))])),
                  ],
                ),
            ],
          ),
          const SizedBox(height: Sp.sm),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              nationalMeta(LucideIcons.wallet300, wallet),
              nationalMeta(LucideIcons.logIn300, m.lastLogin == null ? tl('آخر دخول: —') : tl('آخر دخول {0}', [iso(nationalTime(m.lastLogin))])),
            ],
          ),
        ],
      ),
    );
  }
}
