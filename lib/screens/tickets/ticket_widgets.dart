import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/field_team_api.dart';
import '../../api/tickets_api.dart';
import '../../core/util/bidi.dart';
import '../../core/util/format.dart';
import '../../core/util/server_time.dart';
import '../../services/merged_bell.dart';
import '../../services/permissions_service.dart';
import '../../services/provider_service.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/company_tag.dart';
import 'ticket_thread_screen.dart';
import 'tickets_screen.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «التذاكر» (المالك ٩ نوفمبر): ألوان الحالة ونصوصها، صفّ التذكرة في القائمة، ونقر إشعارها.

/// اسم القسم — بطاقته في «قوائم أخرى» وعنوان شاشته (الهاتف والحاسبة) وقفله في «كل الشركات». صفحة المشروع الوطنيّ (watani —
/// شرط بطاقة «التذاكر» لدعم بوّابة الوطنيّ نفسها `national_tickets` في buildAppModules) فيها بطاقتان؛ فهذا القسم «تذاكر المشتركين»
/// هناك — كالموقع (`/subscriber-tickets`) — المالك ٢٣ نوفمبر: «اي سمّيها تذاكر المشتركين». وغيرها «التذاكر» كما كانت.
String ticketsSectionTitle() => ProviderService.isKit && ProviderService.parentIsZone ? tl('تذاكر المشتركين') : tl('التذاكر');

({String label, Color fg, Color bg, IconData icon}) ticketStatusMeta(String status) => switch (status) {
      'open' => (label: tl('بانتظارك'), fg: AppColors.warningOnSoft, bg: AppColors.warningSoftBg, icon: LucideIcons.hourglass300),
      'answered' => (label: tl('تمّ الردّ'), fg: AppColors.info, bg: AppColors.infoSoftBg, icon: LucideIcons.messageSquareText300),
      'in_progress' => (label: tl('قيد المعالجة'), fg: AppColors.brand, bg: AppColors.brandSoftBg, icon: LucideIcons.wrench300),
      'resolved' => (label: tl('تمّ الحلّ'), fg: AppColors.success, bg: AppColors.successSoftBg, icon: LucideIcons.circleCheck300),
      'closed' => (label: tl('مغلقة'), fg: AppColors.textMid, bg: AppColors.surfaceSunken, icon: LucideIcons.archive300),
      'cancelled' => (label: tl('ألغاها المشترك'), fg: AppColors.textMid, bg: AppColors.surfaceSunken, icon: LucideIcons.x300),
      _ => (label: status, fg: AppColors.textMid, bg: AppColors.surfaceSunken, icon: LucideIcons.ticket300),
    };

/// سطر الحدث في المحادثة («قيد المعالجة» …).
String ticketEventLabel(String? event) => switch (event) {
      'in_progress' => tl('صارت قيد المعالجة'),
      'resolved' => tl('تمّ الحلّ'),
      'closed' => tl('أُغلقت التذكرة'),
      'reopened' => tl('أُعيد فتحها'),
      'cancelled' => tl('ألغاها المشترك'),
      _ => tl('تغيّرت الحالة'),
    };

/// زرّ الحالة كما يضبطه الوكيل.
String ticketActionLabel(String action) => switch (action) {
      'in_progress' => tl('قيد المعالجة'),
      'resolved' => tl('تمّ الحلّ'),
      'closed' => tl('إغلاق'),
      _ => action,
    };

String filterLabel(TicketFilter f) => switch (f) {
      TicketFilter.open => tl('بانتظارك'),
      TicketFilter.answered => tl('تمّ الردّ'),
      TicketFilter.closed => tl('المنتهية'),
      TicketFilter.all => tl('الكلّ'),
    };

String _initials(String name) {
  final w = name.trim().split(RegExp(r'\s+')).where((x) => x.isNotEmpty).take(2).map((x) => x.characters.first).join();
  return w.isEmpty ? tl('؟') : w;
}

class TicketStatusChip extends StatelessWidget {
  const TicketStatusChip({super.key, required this.status, this.moved = false});
  final String status;

  /// انتقل المشترك لوكيلٍ آخر — للقراءة وحدها.
  final bool moved;

  @override
  Widget build(BuildContext context) {
    final m = moved
        ? (label: tl('انتقل المشترك'), fg: AppColors.textMid, bg: AppColors.surfaceSunken, icon: LucideIcons.arrowRightLeft300)
        : ticketStatusMeta(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 3),
      decoration: BoxDecoration(color: m.bg, borderRadius: BorderRadius.circular(R.pill)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(m.icon, size: 12, color: m.fg),
        const SizedBox(width: 4),
        Text(m.label, style: AppType.micro(color: m.fg).copyWith(fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

/// صفٌّ مختصر في القائمة: المشترك، الحالة، النوع ومعاينة آخر رسالة، والوقت. غير المقروءة بإطارٍ ونقطة.
class TicketTile extends StatelessWidget {
  const TicketTile({super.key, required this.ticket, required this.onTap, this.compact = false, this.task, this.companyTag});
  final Ticket ticket;
  final VoidCallback onTap;

  /// «كل الشركات» بالجرس (٢٦ ديسمبر): شارة شركة التذكرة تحت سطورها — حين يجمع القسم أكثر من شركة.
  final Widget? companyTag;

  /// «حوّلها مهمّة»: مهمّة التذكرة إن كانت (شارة «مهمّة · حالتها»).
  final FieldTicketTask? task;

  /// الجرس: ثلاثة أسطر لا أربعة — المعاينة (أو النوع حين لا معاينة) ثمّ النوع مع الوقت في سطرٍ واحد.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final t = ticket;
    final m = ticketStatusMeta(t.status);
    final who = t.lastAuthor == null || t.lastAuthor == 'subscriber' ? '' : tl('أنت: ');
    final preview = '$who${t.lastPreview ?? ''}'.trim();
    final kind = isoJoin([ticketCategoryLabel(t.category), if ((t.subject ?? '').isNotEmpty) t.subject!], ' · ');
    final when = timeAgoAr(t.lastActivityAt);
    final lines = compact
        ? <Widget>[
            Text(preview.isNotEmpty ? preview : kind,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.muted(color: AppColors.textMid)),
            if (preview.isNotEmpty || when.isNotEmpty)
              Text(isoJoin([if (preview.isNotEmpty) ticketCategoryLabel(t.category), when], ' · '),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textLow)),
          ]
        : <Widget>[
            Text(kind, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
            if (preview.isNotEmpty)
              Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.muted(color: AppColors.textMid)),
            if (t.lastActivityAt != null) Text(when, style: AppType.micro(color: AppColors.textLow)),
            if (task != null)
              Padding(
                key: ValueKey('ticket-task-${t.id}'),
                padding: const EdgeInsets.only(top: 2),
                child: Row(children: [
                  Icon(LucideIcons.hardHat300, size: 12, color: AppColors.brand),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(tl('مهمّة · {0}', [task!.statusLabel]),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.microBold(color: AppColors.brand)),
                  ),
                ]),
              ),
          ];
    return Look.shadowed(radius: R.lg, child: Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Look.radius(R.lg)),
      child: InkWell(
        key: ValueKey('ticket-tile-${t.id}'),
        borderRadius: BorderRadius.circular(Look.radius(R.lg)),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm + 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Look.radius(R.lg)),
            border: Border.all(color: t.unread ? AppColors.warningSoftBorder : AppColors.border),
          ),
          child: Row(children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: m.bg, shape: BoxShape.circle),
              child: Text(_initials(t.subscriber.title), style: AppType.bodyBold(color: m.fg).copyWith(fontSize: 13)),
            ),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  if (t.unread) ...[
                    Container(
                      key: ValueKey('ticket-unread-${t.id}'),
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: AppColors.warning, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    // الاسم بسطرين بجانب حالته (أضيق شاشة بخطٍّ عريض: «إبراهيم…») — بالعرض المعتاد سطرٌ واحد
                    child: Text(t.subscriber.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.unread ? AppType.bodyBold(color: AppColors.textHi) : AppType.bodyStrong(color: AppColors.textHi)),
                  ),
                  const SizedBox(width: Sp.sm),
                  TicketStatusChip(status: t.status, moved: t.moved),
                ]),
                const SizedBox(height: 2),
                ...lines,
                if (companyTag != null) Padding(padding: const EdgeInsets.only(top: 2), child: companyTag!),
              ]),
            ),
            const SizedBox(width: Sp.xs),
            Icon(tlChevronFwd, size: 18, color: AppColors.textLow),
          ]),
        ),
      ),
    ));
  }
}

/// نقر إشعار تذكرة (FCM أو الحاسبة أو صندوق الإشعارات) ⇒ المحادثة نفسها؛ غيره false. القسم مقفلٌ/غير متاح ⇒ القائمة تقول السبب.
/// الإشعار لشركته المفتوحة (الموجِّه يبدّل لها أوّلاً — CompanyPush) ⇒ المحادثة لها صراحةً ولو كانت تحتها صفحةٌ موجَّهة لغيرها.
Future<bool> openTicketPush(NavigatorState nav, Map<String, String> data) async {
  if (data['type'] != 'portal_ticket') return false;
  final id = int.tryParse(data['ticket_id'] ?? '');
  await TicketsState.ensureForPush();
  if (!nav.mounted) return true;
  if (id != null && TicketsState.on) {
    await nav.push(MaterialPageRoute(builder: (_) => TicketThreadScreen(ticketId: id, openCompany: true)));
  } else {
    // القائمة للمفتوحة كذلك — مثبَّتةً لها، والشريط كما هو
    await nav.push(MaterialPageRoute(builder: (_) => TicketsScreen.mergedPage(openCompany: true)));
  }
  return true;
}

/// قسم «تذاكر المشتركين» في الجرس (٩ نوفمبر — المالك: «نعم» للتذاكر بالجرس مثل طلبات التفعيل؛ كجرس الويب 2e6f9a4): ما ينتظر عملاً
/// — غير المقروءة أوّلاً ثمّ «بانتظارك» — بأحدث [TicketsState.bellMax] منها (الاسم والمعاينة والوقت)، والنقر يفتح المحادثة نفسها،
/// و«الكلّ» قسم التذاكر. يظهر حين يوجد ما ينتظر وحده (كطلبات التجديد)، ولمن يرى القسم وحده ([TicketsState.inBell]: لا موظّفٌ بلا
/// «التذاكر — العرض» ولا مقيَّدٌ بمديرٍ فرعيّ). تذاكر المفتوحة لها دائماً (القراءة والمحادثة بـ[CompanyRoute.runOpen]).
///
/// «كل الشركات» (٢٦ ديسمبر — [MergedBell]): معها تذاكر بقيّة شركاتك، كلّ صفٍّ بشارة شركته — لا تُخلط: كلّ تذكرةٍ تُقرأ وتُفتح
/// بمفتاح شركتها صراحةً (الردّ منها حين يقبله خادمها موجَّهاً، وإلّا للعرض). أحدث [TicketsState.bellMax] من المجموع. خارج الوضع،
/// أو لا شركة أخرى تملك القسم: كما كان حرفاً.
class TicketInboxSection extends StatelessWidget {
  const TicketInboxSection({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([TicketsState.gate, TicketsState.bell, PermissionsService.changes, MergedBell.tick]),
      builder: (context, _) {
        Theme.of(context); // theme-dep (dark-mode)
        final own = TicketsState.inBell ? TicketsState.bell.value.items : const <Ticket>[];
        final others = MergedBell.tickets;
        // القسم يجمع أكثر من شركة ⇒ كلّ صفٍّ بشارة شركته (صفّ المفتوحة كذلك)
        final mixed = others.isNotEmpty;
        var rows = <({Ticket t, MergedBellTickets? part})>[
          for (final t in own) (t: t, part: null),
          for (final p in others)
            for (final t in p.bell.items) (t: t, part: p),
        ];
        if (rows.isEmpty) return const SizedBox.shrink();
        if (mixed) {
          rows.sort((a, b) => compareBellFirst(a.t, b.t));
          rows = rows.take(TicketsState.bellMax).toList();
        }
        final count = TicketsState.bellBadge + MergedBell.ticketsBadge;
        var waiting = TicketsState.bellWaiting;
        for (final p in others) {
          waiting += p.waiting;
        }
        final more = waiting - rows.length;
        return Column(
          key: const ValueKey('tickets-inbox'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.sm),
              child: Row(children: [
                Icon(LucideIcons.ticket300, size: 18, color: AppColors.info),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: Row(children: [
                    Flexible(
                      child: Text(tl('تذاكر المشتركين'),
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi)),
                    ),
                    if (count > 0) ...[
                      const SizedBox(width: Sp.sm),
                      Semantics(
                        label: ticketsBadgeLabel(count, TicketsState.badgeRule),
                        excludeSemantics: true,
                        child: Container(
                          key: const ValueKey('tickets-inbox-count'),
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                          decoration: BoxDecoration(color: AppColors.warningSoftBg, borderRadius: BorderRadius.circular(R.pill)),
                          child: Text('$count', style: AppType.microBold(color: AppColors.warningOnSoft)),
                        ),
                      ),
                    ],
                  ]),
                ),
                TextButton(
                  key: const ValueKey('tickets-inbox-all'),
                  onPressed: () => _openAllTickets(context, everyCompany: mixed),
                  child: Text(tl('الكلّ')),
                ),
              ]),
            ),
            for (final x in rows) ...[
              TicketTile(
                ticket: x.t,
                compact: true,
                companyTag:
                    mixed ? RowCompanyTag(key: ValueKey('ticket-tile-co-${x.t.id}'), companyKey: x.part?.company.key, fontSize: 11) : null,
                onTap: () => _openBellTicket(context, x.t, x.part),
              ),
              const SizedBox(height: Sp.sm),
            ],
            if (more > 0)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const ValueKey('tickets-inbox-more'),
                  onPressed: () => _openAllTickets(context, everyCompany: mixed),
                  child: Text(tl('و{0} غيرها…', [more])),
                ),
              ),
            const SizedBox(height: Sp.md),
          ],
        );
      },
    );
  }
}

/// قارئ الشاشة لرقم رأس القسم — بالقاعدة نفسها ([kTicketsBadgeRule]: الآن كلّ ما ينتظرك)، والعدد بتمييزه العربيّ (٣ تذاكر · ١١ تذكرة).
String ticketsBadgeLabel(int n, [TicketsBadgeRule rule = kTicketsBadgeRule]) {
  final many = arCount(n, one: tl('تذكرة'), two: tl('تذكرتان'), few: tl('تذاكر'), many: tl('تذكرة'));
  return switch (rule) {
    TicketsBadgeRule.unread => switch (n) {
        1 => tl('تذكرةٌ فيها جديدٌ لم تقرأه'),
        2 => tl('تذكرتان فيهما جديدٌ لم تقرأه'),
        _ => tl('{0} فيها جديدٌ لم تقرأه', [many]),
      },
    TicketsBadgeRule.waiting => switch (n) {
        1 => tl('تذكرةٌ بانتظارك'),
        2 => tl('تذكرتان بانتظارك'),
        _ => tl('{0} بانتظارك', [many]),
      },
  };
}

/// من الجرس: المحادثة لشركتها المفتوحة صراحةً، وبعد الرجوع يُقرأ الجرس ثانيةً (ردٌّ أو حالةٌ أخرجتها من «بانتظارك»).
/// تذكرة شركةٍ أخرى ([part]، «كل الشركات» ٢٦ ديسمبر): بمفتاح شركتها صراحةً — وللعرض حين لا يقبل خادمها كتابتها الموجَّهة
/// ([MergedBellTickets.viewOnly])؛ وبعد الرجوع يُقرأ جرس «كل الشركات».
Future<void> _openBellTicket(BuildContext context, Ticket t, [MergedBellTickets? part]) async {
  await Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => part == null
        ? TicketThreadScreen(ticketId: t.id, initial: t, openCompany: true)
        : TicketThreadScreen(ticketId: t.id, initial: t, viewOnly: part.viewOnly, companyKey: part.company.key),
  ));
  if (part == null) {
    unawaited(TicketsState.ensureFresh(force: true));
  } else {
    unawaited(MergedBell.ensureFresh(force: true));
  }
}

/// «الكلّ»: قسم التذاكر بغلافه («كل الشركات» — لا يُفتح قسمٌ خاماً) — تذاكر الشركة المفتوحة التي يعرضها الجرس، مثبَّتةً لها
/// ([MergedSection.openCompany]، ٩ نوفمبر) — لا مختارة الشريط، ولا يتبدّل الشريط.
/// [everyCompany] (٢٦ ديسمبر — الجرس يجمع تذاكر أكثر من شركة): صفحة القسم بشريطها — تُختار منه الشركة هناك.
void _openAllTickets(BuildContext context, {bool everyCompany = false}) => unawaited(
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => TicketsScreen.mergedPage(openCompany: !everyCompany))));
