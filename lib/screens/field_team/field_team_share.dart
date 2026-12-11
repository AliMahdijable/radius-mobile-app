import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../../api/field_team_api.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'field_team_widgets.dart';

/// «فريق واحد لكلّ صفحاتك» (١١ ديسمبر — المالك: «المدير من عنده شركتين فريق الصيانه يقيده بصفحه وحده»، الموقع TeamShareCard):
/// صفحةٌ تستخدم فريق صفحةٍ أخرى للمدير نفسه — مهامّها تُسند لأشخاصه، وأنواع المهامّ وإعدادات الفحص من صفحته.
///  • لها صفحاتٌ أخرى بفريق ⇒ اختيار إحداها (الوحيدة مختارةٌ سلفاً) ثمّ تأكيدٌ بشروطه.
///  • تستخدم فريق غيرها ⇒ اسمه و«إيقاف المشاركة» (للمدير؛ الموظّف يراه مقفلاً بمكانه).
///  • يُستخدم فريقها ⇒ أسماء من يستخدمه.
///  • صفحةٌ واحدة بلا مشاركة ⇒ لا شيء (ولا فراغ).
class FieldTeamShareCard extends StatefulWidget {
  const FieldTeamShareCard({super.key, required this.tick, required this.ownCount, required this.onChanged});

  /// يتغيّر مع كلّ تحديثٍ للقسم ⇒ قراءةٌ جديدة.
  final int tick;

  /// عدد أشخاص فريق هذه الصفحة نفسها (٠ إن كانت تستخدم فريق غيرها) — لسطر التأكيد.
  final int ownCount;

  /// بعد تغيير المشاركة: الملخّص والفريق والأنواع كلّها تتبدّل.
  final VoidCallback onChanged;

  @override
  State<FieldTeamShareCard> createState() => _FieldTeamShareCardState();
}

class _FieldTeamShareCardState extends State<FieldTeamShareCard> {
  FieldTeamShare? _share;
  String? _pick;
  bool _busy = false;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant FieldTeamShareCard old) {
    super.didUpdateWidget(old);
    if (old.tick != widget.tick) unawaited(_load());
  }

  Future<void> _load() async {
    final seq = ++_seq;
    final r = await FieldTeamApi.teamShare();
    if (!mounted || seq != _seq) return;
    // تعذّرت القراءة ⇒ ما عُرض يبقى (لا تختفي البطاقة بانقطاعٍ عابر)
    if (r != null) setState(() => _share = r);
  }

  FieldTeamRef? _chosen(FieldTeamShare s) {
    for (final c in s.candidates) {
      if (c.page == _pick) return c;
    }
    // صفحةٌ أخرى واحدة (الأغلب: مديرٌ بصفحتين) ⇒ مختارةٌ سلفاً، والتأكيد بعدها يحمي من الضغطة الخاطئة
    return s.candidates.length == 1 ? s.candidates.first : null;
  }

  Future<void> _use(FieldTeamRef team) async {
    if (_busy) return;
    final name = fieldTeamName(team);
    final ok = await showConfirmSheet(
      context,
      // العنوان قصير (سطران على الأكثر في رأس الورقة) والاسم — وقد يطول — في النصّ الذي يلتفّ بلا قصّ
      title: tl('استخدام فريق صفحةٍ أخرى؟'),
      message: [
        tl('ستستخدم هذه الصفحة فريق «{0}»: مهامّها الجديدة تُسند لأشخاصه، وأنواع المهامّ وربط التذاكر وإعدادات الفحص تُؤخذ من صفحته.', [name]),
        if (widget.ownCount > 0)
          tl('• فريق هذه الصفحة الحاليّ ({0}) يبقى محفوظاً، ولا تُسند له مهامّها حتى توقف المشاركة.', [fieldPeopleText(widget.ownCount)]),
        tl('• أنواع هذه الصفحة وإعداداتها الحاليّة تبقى محفوظةً وترجع عند إيقاف المشاركة.'),
        tl('• يُشترط ألّا تكون لهذه الصفحة مهامّ جارية عند فريقها الحاليّ.'),
      ].join('\n'),
      confirmLabel: tl('استخدم الفريق'),
      icon: LucideIcons.link2300,
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final r = await FieldTeamApi.setTeamShare(team.page);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.share == null) {
      showSheetSnack(context, r.error ?? tl('تعذّر الحفظ'), isError: true);
      return;
    }
    setState(() {
      _share = r.share;
      _pick = null;
    });
    showSheetSnack(context, tl('هذه الصفحة تستخدم الآن فريق «{0}»', [name]));
    widget.onChanged();
  }

  Future<void> _stop(FieldTeamRef team) async {
    if (_busy) return;
    final ok = await showConfirmSheet(
      context,
      title: tl('إيقاف المشاركة؟'),
      message: [
        tl('ترجع هذه الصفحة إلى فريقها وأنواعها وإعداداتها الخاصّة، ولا تُسند مهامّها بعد ذلك لأشخاص «{0}».', [fieldTeamName(team)]),
        tl('يُشترط ألّا تكون لهذه الصفحة مهامّ جارية عند ذلك الفريق: أنهِها أو أعِدها «بانتظار الإسناد» أوّلاً.'),
      ].join('\n'),
      confirmLabel: tl('إيقاف المشاركة'),
      icon: LucideIcons.unlink2300,
      tone: AppTone.warning,
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final r = await FieldTeamApi.stopTeamShare();
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.share == null) {
      showSheetSnack(context, r.error ?? tl('تعذّر الحفظ'), isError: true);
      return;
    }
    setState(() {
      _share = r.share;
      _pick = null;
    });
    showSheetSnack(context, tl('رجعت هذه الصفحة إلى فريقها'));
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = _share;
    if (s == null || s.isEmpty) return const SizedBox.shrink();
    final Widget card;
    final team = s.team;
    if (team != null) {
      card = FieldCard(
        key: const ValueKey('field-share-using'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FieldSectionHead(
            icon: LucideIcons.link2300,
            title: tl('فريقٌ مشترك'),
            desc: tl('هذه الصفحة تستخدم فريق «{0}»: مهامّها تُسند لأشخاصه، والأشخاص وأنواع المهامّ وإعدادات الفحص تُدار من صفحته.', [fieldTeamName(team)]),
          ),
          const SizedBox(height: Sp.md),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: s.canEdit
                ? FieldOutlineButton(
                    key: const ValueKey('field-share-stop'),
                    icon: LucideIcons.unlink2300,
                    label: tl('إيقاف المشاركة'),
                    busy: _busy,
                    onTap: () => unawaited(_stop(team)),
                  )
                : FieldOutlineButton(
                    key: const ValueKey('field-share-stop-locked'),
                    icon: LucideIcons.lock300,
                    label: tl('إيقاف المشاركة'),
                    onTap: () => fieldLockedTap(context, kFieldNeedAdmin),
                  ),
          ),
        ]),
      );
    } else if (s.lendsTo.isNotEmpty) {
      card = FieldCard(
        key: const ValueKey('field-share-lending'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FieldSectionHead(
            icon: LucideIcons.link2300,
            tone: AppTone.info,
            title: tl('فريقٌ مشترك'),
            desc: tl('فريق هذه الصفحة يخدم أيضاً صفحاتك التالية: مهامّها تُسند لأشخاصه، وإيقاف المشاركة من الصفحة نفسها.'),
          ),
          const SizedBox(height: Sp.md),
          for (var i = 0; i < s.lendsTo.length; i++) ...[
            if (i > 0) const SizedBox(height: Sp.x6),
            Container(
              key: ValueKey('field-share-lend-${s.lendsTo[i].page}'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(LucideIcons.users300, size: 16, color: AppColors.textMid),
                ),
                const SizedBox(width: Sp.sm),
                Expanded(child: Text(fieldTeamName(s.lendsTo[i]), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700))),
              ]),
            ),
          ],
        ]),
      );
    } else {
      final chosen = _chosen(s);
      card = FieldCard(
        key: const ValueKey('field-share-offer'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FieldSectionHead(
            icon: LucideIcons.link2300,
            tone: AppTone.info,
            title: tl('فريقٌ واحد لكلّ صفحاتك'),
            desc: tl('لك صفحةٌ أخرى لها فريق؟ استخدم فريقها هنا: مهامّ هذه الصفحة تُسند لأشخاصه أنفسهم، بلا إضافتهم مرّتين.'),
          ),
          const SizedBox(height: Sp.md),
          for (final c in s.candidates) ...[
            _TeamPickCard(
              key: ValueKey('field-share-pick-${c.page}'),
              team: c,
              on: chosen?.page == c.page,
              onTap: _busy ? null : () => setState(() => _pick = c.page),
            ),
            const SizedBox(height: Sp.sm),
          ],
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FieldFilledButton(
              key: const ValueKey('field-share-use'),
              icon: LucideIcons.link2300,
              label: tl('استخدم هذا الفريق'),
              busy: _busy,
              onTap: chosen == null ? null : () => unawaited(_use(chosen)),
            ),
          ),
        ]),
      );
    }
    return Padding(padding: const EdgeInsets.only(bottom: Sp.md), child: card);
  }
}

/// صفحةٌ يصحّ استخدام فريقها: اسمها (يلتفّ ولا يُقصّ) وعدد أشخاص فريقها — تُختار كبطاقة الإسناد.
class _TeamPickCard extends StatelessWidget {
  const _TeamPickCard({super.key, required this.team, required this.on, required this.onTap});
  final FieldTeamRef team;
  final bool on;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Semantics(
      selected: on,
      button: true,
      child: Material(
        color: on ? AppColors.brandSoftBg : AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        child: InkWell(
          borderRadius: BorderRadius.circular(R.lg),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(Sp.md),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: on ? AppColors.brand : AppColors.controlBorder, width: on ? BW.selected : BW.normal),
            ),
            child: Row(children: [
              const FieldIconBox(icon: LucideIcons.users300, tone: AppTone.info, size: 36),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(fieldTeamName(team), style: AppType.bodyStrong(color: AppColors.textHi)),
                  Text(tl('فريقها: {0}', [fieldPeopleText(team.staffCount)]), style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.5)),
                ]),
              ),
              const SizedBox(width: Sp.sm),
              Icon(on ? LucideIcons.circleCheck300 : LucideIcons.circle300, size: 20, color: on ? AppColors.brand : AppColors.textLow),
            ]),
          ),
        ),
      ),
    );
  }
}
