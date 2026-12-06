import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/settlements_api.dart' show BoxMovement;
import '../../api/transfer_pay_api.dart';
import '../../core/util/format.dart';
import '../../services/employee_visibility.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'transfer_list_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «لمن السحب» (٢٩ نوفمبر — المالك على سطر «ماستر — سحب من الحوالات» بالتسوية: «لا بالتقارير ولا بالتسويه يكول ولا الفتره الزمنيه
/// مال منو… مايعرف هاي الي سحبهن للصندوق مال اي يوزر»): سطرٌ تحت السحب — «حوالة قصي صادق · 27/11» أو «3 حوالات · من 25/11 إلى
/// 28/11» — يفتح قائمة الحوالات التي غطّاها: الاسم العربيّ ثمّ اليوزر، العمليّة ووقتها، وما سُحب منها (وجزءٌ من حوالةٍ بمبلغها).
/// كالموقع (components/transfers/TwCoverLine.tsx): السطر ([TwCoverToggle]) بعمود النصّ، والقائمة ([TwCoverList]) تحت الصفّ كلّه
/// بعرضه ([TwCoverHost]) — في عمودٍ ضيّق تنكسر الأسماء كلمةً كلمة على ٣٢٠.
class TwCoverToggle extends StatelessWidget {
  const TwCoverToggle({super.key, required this.cover, required this.open, required this.onToggle});

  final TwCover cover;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // «ما يراه الموظّف»: اليوزر مخفيّ ⇒ الاسم العربيّ وحده (أو «بلا اسم»)
    final p = cover.partsFor(usernames: Sees.usernames);
    if (p.lead.isEmpty) return const SizedBox.shrink();
    final canOpen = cover.items.isNotEmpty;
    final color = canOpen ? AppColors.info : AppColors.textMid;
    // المدى «من 25/11 إلى 28/11» لا ينكسر (مسافاتٌ غير فاصلة)
    final text = [p.lead, p.when.replaceAll(' ', '\u00A0'), p.tail].where((x) => x.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: Sp.xxs),
      child: InkWell(
        key: const ValueKey('tw-cover-toggle'),
        onTap: canOpen ? onToggle : null,
        borderRadius: BorderRadius.circular(R.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(LucideIcons.users300, size: 13, color: color),
            ),
            const SizedBox(width: Sp.xs),
            Flexible(
              child: Text(text, key: const ValueKey('tw-cover-summary'), style: AppType.micro(color: color).copyWith(fontWeight: FontWeight.w600)),
            ),
            if (canOpen) ...[
              const SizedBox(width: Sp.xxs),
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(open ? LucideIcons.chevronUp300 : LucideIcons.chevronDown300, size: 14, color: color),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

/// قائمة الحوالات التي غطّاها السحب — تحت الصفّ كلّه بعرضه. [wid] رقم السحب ⇒ «عرض الكلّ وتصديرها» (٦ ديسمبر — «حوالات الطريقة»):
/// نافذة الحوالات التي غطّاها كلّها (لا أوّل ١٠٠) بـPDF · Excel · واتساب.
class TwCoverList extends StatelessWidget {
  const TwCoverList({super.key, required this.cover, this.wid});

  final TwCover cover;
  final int? wid;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final c = cover;
    if (c.items.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('tw-cover-list'),
      margin: const EdgeInsets.only(top: Sp.x6),
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xxs),
      decoration: BoxDecoration(color: AppColors.infoSoftBg, borderRadius: BorderRadius.circular(R.sm)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < c.items.length; i++) ...[
          if (i > 0) Divider(height: 1, thickness: 0.5, color: AppColors.divider),
          _ItemRow(it: c.items[i]),
        ],
        if (c.more > 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.x6),
            // «و3 حوالات غيرها» · «وحوالتان غيرها» · «و11 حوالة غيرها» — العدد بصيغته (لا «و3 حوالة»)
            child: Text(tl('و{0} غيرها', [twCountText(c.more)]), key: const ValueKey('tw-cover-more'), style: AppType.micro(color: AppColors.textMid)),
          ),
        if (wid != null)
          InkWell(
            key: const ValueKey('tw-cover-export'),
            onTap: () => showTransferListSheet(context, TwWithdrawalScope(wid!)),
            borderRadius: BorderRadius.circular(R.sm),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Sp.x6),
              child: Row(children: [
                Icon(LucideIcons.arrowDownToLine300, size: 13, color: AppColors.info),
                const SizedBox(width: Sp.xs),
                Flexible(
                  child: Text(tl('عرض الكلّ وتصديرها — PDF · Excel · واتساب'),
                      style: AppType.micro(color: AppColors.info).copyWith(fontWeight: FontWeight.w600)),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}

/// يحمل حال الفتح: [builder] يبني الصفّ ويضع السطر ([TwCoverToggle]) بعمود نصّه، والقائمة تحته بعرضه.
class TwCoverHost extends StatefulWidget {
  const TwCoverHost({super.key, required this.cover, required this.builder, this.wid});

  final TwCover cover;

  /// رقم السحب ⇒ «عرض الكلّ وتصديرها» تحت القائمة.
  final int? wid;
  final Widget Function(Widget? coverToggle) builder;

  @override
  State<TwCoverHost> createState() => _TwCoverHostState();
}

class _TwCoverHostState extends State<TwCoverHost> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final toggle = TwCoverToggle(cover: widget.cover, open: _open, onToggle: () => setState(() => _open = !_open));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      widget.builder(widget.cover.parts.lead.isEmpty ? null : toggle),
      if (_open) TwCoverList(cover: widget.cover, wid: widget.wid),
    ]);
  }
}

/// السطر وقائمته معاً — حيث عمود النصّ بعرض الصفّ (سحوبات الفترة بالتقرير الماليّ).
class TwCoverLine extends StatelessWidget {
  const TwCoverLine({super.key, required this.cover, this.wid});

  final TwCover cover;
  final int? wid;

  @override
  Widget build(BuildContext context) => TwCoverHost(cover: cover, wid: wid, builder: (t) => t ?? const SizedBox.shrink());
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.it});
  final TwCoverItem it;

  @override
  Widget build(BuildContext context) {
    // الاسم العربيّ ثمّ اليوزر (المالك ٢٣ نوفمبر: «العربي ومن ثم اليوزر») — اليوزر معزولٌ فلا يقلبه خلط الاتّجاه؛
    // «ما يراه الموظّف»: يوزر المشترك مخفيّ ⇒ اسمه وحده أو «بلا اسم» (المدير الفرعيّ والبيع كما هما)
    final hideUser = !Sees.usernames && it.isSubscriberOp;
    final head = hideUser
        ? Text(it.whoText(usernames: false), style: AppType.micro(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w600))
        : it.name != null
        ? Text.rich(TextSpan(children: [
            TextSpan(text: it.name, style: AppType.micro(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w600)),
            if (it.who != null) TextSpan(text: ' · \u2066${it.who}\u2069', style: AppType.micro(color: AppColors.textMid)),
          ]))
            : Text(it.who != null ? '\u2066${it.who}\u2069' : twCoverOpLabel(it.op),
                style: AppType.micro(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w600));
    final part = it.partial ? tl(' · جزءٌ\u00A0من\u00A0{0}', [formatIQD(it.amount.round())]) : '';
    return Padding(
      key: ValueKey('tw-cover-item-${it.id ?? 's${it.saleId}'}'),
      padding: const EdgeInsets.symmetric(vertical: Sp.x6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            head,
            Text('${twCoverOpLabel(it.op)} · \u2066${twDayTime(it.atMs)}\u2069$part', style: AppType.micro(color: AppColors.textMid)),
          ]),
        ),
        const SizedBox(width: Sp.sm),
        Text(formatIQD(it.x.round()), style: AppType.micro(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700), maxLines: 1),
      ]),
    );
  }
}

/// «لمن السحب»: رقم السحب لسطر «سحب من الحوالات» بالصندوق (لا إلغاؤه ولا غيره) — null لغيره.
int? twWithdrawIdOf(BoxMovement m) => m.source == 'transfer' && m.kind == 'transfer_withdraw' && m.id > 0 ? m.id : null;

/// غطاء سحوبات [moves] — قراءةٌ للشركة المفتوحة وحدها ([openCompany])؛ قسمٌ لشركةٍ موجَّهة («كل الشركات») أو بلا سحوبات ⇒ لا نداء.
/// تعذّر ⇒ {} (لا سطر).
Future<Map<int, TwCover>> loadTwCovers(List<BoxMovement> moves, {required bool openCompany}) async {
  if (!openCompany) return const {};
  final ids = [
    for (final m in moves)
      if (twWithdrawIdOf(m) case final id?) id,
  ];
  if (ids.isEmpty) return const {};
  return await TransferPayApi.covers(ids) ?? const {};
}

/// غطاء سطرٍ من [covers] — null لغير «سحب من الحوالات».
TwCover? twCoverFor(Map<int, TwCover> covers, BoxMovement m) {
  final id = twWithdrawIdOf(m);
  return id == null ? null : covers[id];
}
