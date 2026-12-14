
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/widgets/permission_locked.dart';
import '../theme/colors.dart';
import '../theme/look.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'app_modules.dart';
import 'comms/comms_screen.dart' show buildCommsEntries, kCommsCardTitle;
import 'reports/reports_hub_screen.dart' show reportSearchModules;
import 'top_actions.dart';
import '../widgets/list_kit.dart';
import '../widgets/merged_company_strip.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «قوائم أخرى» — مطلب 2026-06-10: الـtab السفلي السابق "الضبط" انتقل لاسم "قوائم أخرى" ويعرض المديولات الإضافية؛ والإعدادات
/// بزرّ الترس في [TabHeader].
///
/// ٣ ديسمبر («التصميم الاحترافي» — المالك بعد ثلاثة مقترحات ونماذج المكتبات: «رجعنا ع تصميمنا الاحترافي اخر حصيله» ثمّ «بس الايقونات
/// كون تميزه بالوان حلوه»): بحثٌ عن قسم أوّلاً، ثمّ «بانتظارك» (ما ينتظر صاحبه بعددٍ أحمر واضح الاسم)، ثمّ المجموعات بالوظيفة
/// ([moreSections]) لوحاتٍ بصفوف — أيقونة كلّ قسمٍ بلونه الهادئ (مربّعٌ فاتح ورمزٌ بلونه، بالسماكة الأرفع)، والسطر الثاني حاله الحيّ
/// وحده (الوصف الثابت يجده البحث).
///
/// بلاغ 2026-10-14: الأقسام **لا تختفي** بالصلاحيّة — تبقى بمكانها مقفلةً (خافتة + قفل مكان السهم، والنقر يقول «اطلبها من مديرك»).
/// ويبقى مخفيّاً ما ليس صلاحيّة ([permShown]، المزوّد، لصاحب الحساب وحده).
class MoreModulesScreen extends StatefulWidget {
  const MoreModulesScreen({super.key});

  @override
  State<MoreModulesScreen> createState() => _MoreModulesScreenState();
}

class _MoreModulesScreenState extends State<MoreModulesScreen> {
  final _search = TextEditingController();
  String _q = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ListenableBuilder(
      // الأقسام نفسها في القائمة الجانبيّة على الحاسبة — مصدرها واحد (app_modules.dart).
      listenable: appModulesListenable(),
      builder: (context, _) {
        final modules = buildAppModules();
        final q = _q.trim();
        final shown = q.isEmpty ? modules : [for (final m in modules) if (moduleMatches(m, q)) m];
        final attention = q.isEmpty ? [for (final m in modules) if (!m.isLocked && modulePending(m) > 0) m] : const <AppModule>[];
        // البحث يصل الأقسام الفرعيّة أيضاً (٣ ديسمبر): بنود «واتساب وتلغرام» و«التقارير» — كلٌّ يُفتح مباشرةً، واسم قسمه تحت اسمه.
        final subs = q.isEmpty
            ? const <(AppModule, String)>[]
            : [
                for (final e in buildCommsEntries()) if (moduleMatches(e.module, q)) (e.module, kCommsCardTitle),
                for (final m in reportSearchModules()) if (moduleMatches(m, q)) (m, 'reports.title'.tr()),
              ];
        void open(AppModule m) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => m.page()));
        return Scaffold(
          backgroundColor: AppColors.bg,
          body: SafeArea(
            child: ListView(
              // ‎8 تحت الشقّ: أزرار الأعلى في موضعها من الرئيسيّة نفسه.
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.huge),
              children: [
                TabHeader(title: 'more.title'.tr()),
                // «كل الشركات» (٨ نوفمبر): كلّ قسمٍ يختار شركته من الشريط داخله — والمفتوحة تُسمّى
                const MergedOpenCompanyNote(padding: EdgeInsets.only(top: Sp.md)),
                if (modules.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: Sp.huge),
                    child: Center(
                      child: Column(
                        children: [
                          Icon(LucideIcons.lock300, size: 36, color: AppColors.textLow),
                          const SizedBox(height: 10),
                          Text('more.empty_perms'.tr(), style: AppType.label(color: AppColors.textMid)),
                          const SizedBox(height: 4),
                          Text('more.empty_perms_hint'.tr(), style: AppType.muted().copyWith(fontSize: 12.5)),
                        ],
                      ),
                    ),
                  )
                else ...[
                  const SizedBox(height: Sp.md),
                  ListSearchField(
                    key: const ValueKey('more-search'),
                    controller: _search,
                    hint: 'more.search_hint'.tr(),
                    onChanged: (v) => setState(() => _q = v),
                  ),
                  if (attention.isNotEmpty) ...[
                    ModuleGroupLabel('more.attention'.tr(), key: const ValueKey('more-group-attention')),
                    MorePanel(rows: [
                      for (final m in attention) MoreRow(key: ValueKey('more-attn-${m.id}'), module: m, attention: true, onTap: () => open(m)),
                    ]),
                  ],
                  for (final s in moreSections(shown)) ...[
                    ModuleGroupLabel(s.title, key: ValueKey('more-group-${s.key}')),
                    MorePanel(rows: [
                      for (final m in s.modules) MoreRow(key: ValueKey('more-${m.id}'), module: m, onTap: () => open(m)),
                    ]),
                  ],
                  if (subs.isNotEmpty) ...[
                    ModuleGroupLabel('more.group_sub'.tr(), key: const ValueKey('more-group-sub')),
                    MorePanel(rows: [
                      for (final (m, parent) in subs)
                        MoreRow(key: ValueKey('more-sub-${m.id}'), module: m, subtitle: parent, onTap: () => open(m)),
                    ]),
                  ],
                  if (shown.isEmpty && subs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: Sp.xl),
                      child: Center(child: Text('more.no_results'.tr(), style: AppType.label(color: AppColors.textMid))),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// المجموعات بالوظيفة (٣ ديسمبر) — كلّ قسمٍ بمعرّفه؛ ما لا يُعرف ⇒ «أخرى» (قسمٌ جديد لم يُصنَّف لا يضيع).
const _moreGroups = <(String, String, List<String>)>[
  ('money', 'more.group_money', ['reports', 'expenses', 'settlements', 'receipts', 'sales', 'topup', 'company_account', 'jtpay', 'balance_request']),
  ('subs', 'more.group_subs', ['renew_requests', 'cards', 'free_users', 'field_team', 'debts_import']),
  ('prices', 'more.group_prices', ['packages', 'discounts', 'subscriber_prices']),
  ('team', 'more.group_team', ['managers', 'employees']),
  ('comms', 'more.group_comms', ['comms', 'tickets', 'portal']),
  ('national', 'more.group_national', [
    'sas_ftth', 'national_work', 'national_map', 'national_tickets', 'national_sessions', 'national_team', 'national_wallet',
    'national_money', 'national_reports', 'national_notes',
  ]),
  ('earthlink', 'desktop.group_earthlink', ['el_transfer', 'el_required_cards']),
];

/// الأقسام الظاهرة بمجموعاتها، كلٌّ بترتيبه داخل مجموعته؛ مجموعةٌ فارغة لا تُعرض.
List<({String key, String title, List<AppModule> modules})> moreSections(List<AppModule> modules) {
  final used = <AppModule>{};
  final out = <({String key, String title, List<AppModule> modules})>[];
  for (final (key, titleKey, ids) in _moreGroups) {
    final ms = [for (final id in ids) ...modules.where((m) => m.id == id)];
    used.addAll(ms);
    if (ms.isNotEmpty) out.add((key: key, title: titleKey.tr(), modules: ms));
  }
  final rest = [for (final m in modules) if (!used.contains(m)) m];
  if (rest.isNotEmpty) out.add((key: 'other', title: 'more.group_other'.tr(), modules: rest));
  return out;
}

/// سطر الحال من الشرح: الجزء الذي فيه رقم («12 تذكرة بانتظارك»، «باقي 340 كارت») — والوصف الثابت لا يُعرض بالصفّ.
String? moduleLiveLine(String subtitle) {
  for (final part in subtitle.split(RegExp(r' — | · '))) {
    if (RegExp(r'[0-9٠-٩]').hasMatch(part)) return part.trim();
  }
  return null;
}

/// عدد ما ينتظر صاحبه: الشارة، وإلّا أوّل رقمٍ في سطر حالٍ فيه «بانتظار».
int modulePending(AppModule m) {
  if ((m.badge ?? 0) > 0) return m.badge!;
  final live = moduleLiveLine(m.subtitle);
  if (live == null || !live.contains('بانتظار')) return 0;
  return int.tryParse(RegExp(r'[0-9]+').firstMatch(live)?.group(0) ?? '') ?? 0;
}

/// ما ينتظر بكلماته بلا الرقم («تذكرة بانتظارك»، «بانتظار إسنادك») — الرقم بالشارة الحمراء بجانبه.
String modulePendingWords(AppModule m) {
  final live = moduleLiveLine(m.subtitle);
  if (live == null || !live.contains('بانتظار')) return 'more.attention'.tr();
  final rest = live.replaceFirst(RegExp(r'^[0-9٠-٩]+\s*'), '').trim();
  return rest.isEmpty ? 'more.attention'.tr() : rest;
}

/// البحث بالاسم أو الشرح، بلا فرقٍ بين أ/إ/آ/ا ولا ة/ه ولا ى/ي.
bool moduleMatches(AppModule m, String q) {
  String n(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[أإآ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي')
      .replaceAll(RegExp(r'[ً-ْـ]'), '');
  final k = n(q);
  return n(m.title).contains(k) || n(m.subtitle).contains(k);
}

/// لوحة صفوف: كرتٌ واحد (حدّه وظلّه بالنمط كبطاقة القسم)، والفاصل يبدأ عند النصّ لا عند الأيقونة.
class MorePanel extends StatelessWidget {
  const MorePanel({super.key, required this.rows});
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Look.shadowed(
      radius: R.lg,
      child: Material(
        color: Look.materialFill(AppColors.card),
        borderRadius: BorderRadius.circular(Look.radius(R.lg)),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: Look.decor(BoxDecoration(
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.border),
          ), shadow: false, inner: true),
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) Divider(height: 1, thickness: 1, indent: Sp.md + 34 + Sp.md, endIndent: 0, color: AppColors.border),
                rows[i],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// صفّ قسمٍ: أيقونته بلونه الهادئ، اسمه، وحاله الحيّ تحته؛ بـ«بانتظارك» عدده شارةٌ حمراء ([attention]). المقفل بمكانه خافتاً بقفل.
class MoreRow extends StatelessWidget {
  const MoreRow({
    super.key,
    required this.module,
    required this.onTap,
    this.attention = false,
    this.subtitle,
    this.subtitleColor,
    this.trailing,
  });
  final AppModule module;
  final VoidCallback onTap;
  final bool attention;

  /// سطرٌ ثانٍ بدل الحال المحسوب (حال القناة بـ«التواصل»).
  final String? subtitle;
  final Color? subtitleColor;

  /// رقمٌ محايد بطرف الصفّ (عدد المستثنين) — لا تنبيه.
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final m = module;
    final locked = m.isLocked;
    final n = locked ? 0 : modulePending(m);
    final live = m.status ?? moduleLiveLine(m.subtitle);
    final sub = locked
        ? m.unavailable
        : subtitle ?? (attention ? modulePendingWords(m) : live ?? (n > 0 ? 'more.pending_count'.tr(args: ['$n']) : null));
    final row = InkWell(
      onTap: locked
          ? () => showNoPermission(context, message: m.unavailable)
          : () {
              HapticFeedback.selectionClick();
              onTap();
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: locked ? LockedStyle.box : (m.brandGlyph == null ? m.tone.softBg : AppColors.surfaceSunken),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Icon(m.icon, size: 18, color: locked ? LockedStyle.glyph : m.brandGlyph ?? m.tone.fill),
            ),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    m.title,
                    style: AppType.label(color: locked ? LockedStyle.title : AppColors.textHi)
                        .copyWith(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  if (sub != null) ...[
                    const SizedBox(height: 1),
                    Text(
                      sub,
                      style: AppType.muted(color: locked ? LockedStyle.subtitle : subtitleColor ?? AppColors.textMid)
                          .copyWith(fontSize: 12.5),
                    ),
                  ],
                ],
              ),
            ),
            if (attention && n > 0) ...[
              const SizedBox(width: Sp.sm),
              Container(
                key: const ValueKey('module-badge'),
                constraints: const BoxConstraints(minWidth: 24, minHeight: 22),
                padding: const EdgeInsets.symmetric(horizontal: 7),
                decoration: BoxDecoration(color: AppColors.errorFill, borderRadius: BorderRadius.circular(R.pill)),
                alignment: Alignment.center,
                child: Text(
                  n > 99 ? '99+' : '$n',
                  style: AppType.muted(color: AppColors.onBrand).copyWith(fontSize: 12.5, height: 1, fontWeight: FontWeight.w700),
                ),
              ),
            ],
            if (!locked && trailing != null) ...[
              const SizedBox(width: Sp.sm),
              Text(
                trailing!,
                key: const ValueKey('module-trailing'),
                style: AppType.label(color: AppColors.textMid).copyWith(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(width: Sp.xs),
            if (locked) const PermLockIcon() else Icon(tlChevronFwd, size: 18, color: AppColors.textLow),
          ],
        ),
      ),
    );
    if (!locked) return row;
    return Semantics(button: true, label: 'locked.a11y'.tr(args: [m.title]), excludeSemantics: true, child: row);
  }
}

/// اسم المجموعة كما في القائمة الجانبيّة على الحاسبة.
String moduleGroupTitle(AppModuleGroup g) => switch (g) {
      AppModuleGroup.manage => 'desktop.group_manage'.tr(),
      AppModuleGroup.finance => 'desktop.group_finance'.tr(),
      AppModuleGroup.comms => 'desktop.group_comms'.tr(),
      AppModuleGroup.customize => 'desktop.group_customize'.tr(),
      AppModuleGroup.earthlink => 'desktop.group_earthlink'.tr(),
    };

/// عنوانٌ صغير فوق مجموعة بطاقات — «المزيد» و«التواصل».
class ModuleGroupLabel extends StatelessWidget {
  const ModuleGroupLabel(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xs, Sp.lg, Sp.xs, Sp.sm),
      child: Text(
        label,
        style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.3),
      ),
    );
  }
}

/// بطاقة قسم — «المزيد» و«التواصل».
class ModuleCard extends StatelessWidget {
  const ModuleCard({
    super.key,
    this.locked = false,
    this.unavailable,
    required this.icon,
    required this.tone,
    this.brandGlyph,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.badge,
    this.trailing,
  });
  final IconData icon;

  /// قيمةٌ محايدة قبل السهم (عدد المستثنين…) — لا تنبيه؛ المقفل بلاها.
  final String? trailing;

  /// عددٌ ينتظر صاحبه (غير المقروءة) — رقمٌ صغير قبل السهم؛ المقفل بلا رقم.
  final int? badge;

  /// نغمة دلاليّة لا لون: الخلفيّة والأيقونة تأتيان من اللوحة معاً،
  /// فلا اشتقاق بشفافيّة لا يعرف الوضع الليلي.
  final AppTone tone;

  /// لون علامة طرف ثالث للأيقونة وحدها (أخضر واتساب · أزرق تلغرام).
  /// المربّع خلفه يبقى محايداً — هويّة القناة في الرمز لا في السطح،
  /// وصبغ السطح بلون خارجي يكسر اللوحة ولا يعرف الوضع الليلي.
  final Color? brandGlyph;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  /// بلا صلاحيّة: المقاس والمكان نفسهما، الألوان خافتة ([LockedStyle])
  /// والقفل مكان السهم، والنقر رسالةٌ لا تنقّل ([showNoPermission]).
  final bool locked;

  /// ميزةٌ لا تملكها الشركة بعد (لا صلاحيّةٌ ناقصة): الشكل المقفل نفسه،
  /// والسبب مكان الوصف وفي رسالة النقر بدل «اطلبها من مديرك». يتقدّم على
  /// [locked] — فلا صلاحيّة تفتح ما لا وجود له.
  final String? unavailable;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final locked = this.locked || unavailable != null;
    final card = LookPress(child: Look.shadowed(radius: R.lg, child: Material(
      color: Look.materialFill(AppColors.card),
      borderRadius: BorderRadius.circular(Look.radius(R.lg)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: locked
            ? () => showNoPermission(context, message: unavailable)
            : () {
                HapticFeedback.selectionClick();
                onTap();
              },
        borderRadius: BorderRadius.circular(Look.radius(R.lg)),
        child: Container(
          padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, Sp.md),
          decoration: Look.decor(BoxDecoration(
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.border),
          ), shadow: false, inner: true),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: locked
                      ? LockedStyle.box
                      : brandGlyph == null
                          ? tone.softBg
                          : AppColors.surfaceSunken,
                  borderRadius: BorderRadius.circular(R.icon),
                ),
                child: Icon(
                  icon,
                  color: locked ? LockedStyle.glyph : brandGlyph ?? tone.fill,
                  size: 22,
                ),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: AppType.label(
                        color: locked ? LockedStyle.title : AppColors.textHi,
                      ).copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      unavailable ?? subtitle,
                      style: AppType.muted(
                        color:
                            locked ? LockedStyle.subtitle : AppColors.textMid,
                      ).copyWith(fontSize: 11.5, height: 1.4),
                    ),
                  ],
                ),
              ),
              if (!locked && (badge ?? 0) > 0) ...[
                Container(
                  key: const ValueKey('module-badge'),
                  constraints: const BoxConstraints(minWidth: 22),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.warningSoftBg,
                    borderRadius: BorderRadius.circular(R.pill),
                  ),
                  child: Text(
                    badge! > 99 ? '99+' : '$badge',
                    textAlign: TextAlign.center,
                    style: AppType.microBold(color: AppColors.warningOnSoft),
                  ),
                ),
                const SizedBox(width: Sp.xs),
              ],
              if (!locked && trailing != null) ...[
                Text(
                  trailing!,
                  key: const ValueKey('module-trailing'),
                  style: AppType.label(color: AppColors.textMid).copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: Sp.xs),
              ],
              if (locked)
                const PermLockIcon()
              else
                Icon(tlChevronFwd,
                    color: AppColors.textLow, size: 18),
            ],
          ),
        ),
      ),
    )));
    if (!locked) return card;
    return Semantics(
      button: true,
      label: unavailable == null
          ? 'locked.a11y'.tr(args: [title])
          : '$title — $unavailable',
      excludeSemantics: true,
      child: card,
    );
  }
}
