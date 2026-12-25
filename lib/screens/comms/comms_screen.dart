import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';

import '../../api/broadcast_api.dart';
import '../../api/company_route.dart';
import '../../api/message_exclusions_api.dart';
import '../../api/whatsapp_api.dart';
import '../../core/widgets/permission_locked.dart';
import '../../services/merged_mode.dart';
import '../../services/permissions_service.dart';
import '../../services/provider_service.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/delivery_channels.dart';
import '../../widgets/merged_section.dart';
import '../app_modules.dart';
import '../broadcast/broadcast_screen.dart';
import '../desktop/desk_widgets.dart';
import '../message_logs/message_logs_screen.dart';
import '../more_modules_screen.dart' show ModuleGroupLabel, MorePanel, MoreRow;
import '../telegram/telegram_screen.dart';
import '../whatsapp/connection_alerts_screen.dart';
import '../whatsapp/message_exclusions_screen.dart';
import '../whatsapp/schedules_v2.dart';
import '../whatsapp/whatsapp_status_screen.dart';
import '../whatsapp/whatsapp_templates_screen.dart';
import '../setup/section_help.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// عناوين «التواصل» بترتيبها.
enum CommsSection {
  send('الإرسال'),
  templates('القوالب'),
  follow('المتابعة'),
  channels('القنوات'),
  settings('الضبط');

  const CommsSection(this.label);
  final String label;
}

/// بندٌ من «التواصل»: القسم نفسه بقفله وسببه كما كان بمدخله القديم (المزيد أو الإعدادات) — ومكانه تحت أيّ عنوان.
@immutable
class CommsEntry {
  const CommsEntry(this.section, this.module, {this.trailing});
  final CommsSection section;
  final AppModule module;

  /// رقمٌ محايد بطرف البطاقة (عدد المستثنين).
  final String? trailing;
}

/// عنوان «التواصل» وبطاقته بـ«المزيد» والإعدادات.
String get kCommsTitle => tl('التواصل');
String get kCommsCardTitle => tl('واتساب وتلغرام');
String get kCommsCardHint => tl('التبليغات والتذكيرات والقوالب وحالة الرسائل');

/// بنود «التواصل» (٢٠ نوفمبر — المالك: «القوائم صايره هوسه بالمزيد… اي شي يخص قوالب اعدادات واتساب حالات الارسال الجدولة
/// ننقلاه بقسم واحد… التواصل»). الشروط والأقفال والأغلفة نفسها التي كانت لكلٍّ منها: التبليغات وحالة الرسائل وتلغرام من «المزيد»،
/// وحالة الواتساب وقوالبه وجدولته و«تنبيه المشترك» و«المستثنون من الرسائل» من «الإعدادات».
List<CommsEntry> buildCommsEntries() {
  const tgKeys = ['whatsapp.broadcast', 'whatsapp.send', 'settings.edit'];
  // موظّف ايرث لنك: تلغرام لصاحب الحساب ما لم يوجد مفتاحٌ صريح — كالويب (`/telegram` ownerOnly).
  final tgGate = ProviderService.isEarthlink && Perms.isEmployee ? const ['whatsapp.broadcast', 'settings.edit'] : tgKeys;
  const logKeys = ['whatsapp.broadcast', 'whatsapp.send'];
  // قسم الواتساب بالإعدادات كان يظهر بمفتاحيه — ويختفي كلّه إن لم يكونا ممّا يُمنح لهذا الدور (موظّف ايرث لنك).
  final waShown = permShown(const ['whatsapp.connect', 'whatsapp.templates']);
  final mx = MessageExclusionsState.viewFor(MergedMode.active.value ? [for (final c in MergedMode.usable) c.key] : null);
  final mxOn = waShown && mx.any((v) => v.snap.enabled);
  final mxCount = mx.fold<int>(0, (n, v) => n + (v.snap.enabled ? v.snap.count : 0));
  return [
    if (permShown(const ['whatsapp.broadcast']))
      CommsEntry(
        CommsSection.send,
        AppModule(
          id: 'broadcast',
          group: AppModuleGroup.comms,
          locked: !Perms.has('whatsapp.broadcast'),
          icon: LucideIcons.megaphone300,
          tone: AppTone.brand,
          title: 'more.broadcast'.tr(),
          subtitle: tl('رسالة لكل المشتركين أو لفئة منهم — واتساب وتلغرام والتطبيق'),
          page: () => MergedSection(
              readOnly: true,
              prefixes: const ['/api/whatsapp/broadcast', '/api/whatsapp/broadcasts', '/api/whatsapp/send-scope', '/api/v2/whatsapp'],
              perms: const ['whatsapp.broadcast'],
              lockTitle: 'more.broadcast'.tr(),
              child: const BroadcastScreen()),
        ),
      ),
    if (waShown)
      CommsEntry(
        CommsSection.send,
        AppModule(
          id: 'wa_schedules',
          group: AppModuleGroup.comms,
          locked: !Perms.has('whatsapp.templates'),
          icon: LucideIcons.calendarClock300,
          tone: AppTone.brand,
          title: 'settings.whatsapp_schedules'.tr(),
          subtitle: tl('تذكير الانتهاء والديون تلقائياً بالأيام والساعات التي تحدّدها'),
          // «الرسائل المجدولة» (١٣ ديسمبر): الحالة والقادم وآخر تنفيذ والإيقاف المؤقّت — والضبط القائم من رمز الإعدادات بها؛
          // و«كل الشركات» ⇒ جدولات الشركات كلّها كالرمز بالرئيسيّة (لا المفتوحة وحدها)
          page: () => SchedulesV2Screen(merged: MergedMode.active.value),
        ),
      ),
    if (waShown)
      CommsEntry(
        CommsSection.templates,
        AppModule(
          id: 'wa_templates',
          group: AppModuleGroup.comms,
          locked: !Perms.has('whatsapp.templates'),
          icon: LucideIcons.messageSquareText300,
          tone: AppTone.brand,
          title: 'settings.whatsapp_templates'.tr(),
          subtitle: tl('نصوص التفعيل والتسديد والتذكير والانتهاء'),
          page: () => const WhatsAppTemplatesScreen(),
        ),
      ),
    if (permShown(logKeys))
      CommsEntry(
        CommsSection.follow,
        AppModule(
          id: 'message_logs',
          group: AppModuleGroup.comms,
          locked: !Perms.hasAny(logKeys),
          icon: LucideIcons.history300,
          tone: AppTone.brand,
          title: 'more.message_logs'.tr(),
          subtitle: tl('كل رسالة: وصلت، تنتظر، أو فشلت — مع إعادة المحاولة'),
          page: MessageLogsScreen.mergedPage,
        ),
      ),
    if (waShown)
      CommsEntry(
        CommsSection.channels,
        AppModule(
          id: 'wa_status',
          group: AppModuleGroup.comms,
          locked: !Perms.has('whatsapp.connect'),
          icon: ChannelIcons.whatsapp,
          tone: AppTone.whatsapp,
          brandGlyph: AppColors.channelWhatsApp,
          title: tl('واتساب'),
          subtitle: tl('ربط رقمك وحالة الاتصال'),
          page: () => const WhatsAppStatusScreen(),
        ),
      ),
    if (permShown(tgGate))
      CommsEntry(
        CommsSection.channels,
        AppModule(
          id: 'telegram',
          group: AppModuleGroup.comms,
          locked: !Perms.hasAny(tgGate),
          icon: ChannelIcons.telegram,
          tone: AppTone.telegram,
          brandGlyph: AppColors.channelTelegram,
          title: tl('تلغرام'),
          subtitle: tl('ربط البوت أو حسابك، وربط المشتركين'),
          page: () => MergedSection(
              readOnly: true, prefixes: const ['/api/telegram'], perms: tgGate, lockTitle: tl('تلغرام'), child: const TelegramScreen()),
        ),
      ),
    if (mxOn)
      CommsEntry(
        CommsSection.settings,
        AppModule(
          id: 'msg_exclusions',
          group: AppModuleGroup.comms,
          locked: !mx.any((v) => v.snap.enabled && v.snap.canManage),
          icon: LucideIcons.bellOff300,
          tone: AppTone.neutral,
          title: tl('المستثنون من الرسائل'),
          subtitle: tl('مشتركون لا تصلهم رسائل النظام'),
          page: () => const MessageExclusionsScreen(),
        ),
        trailing: mxCount > 0 ? '$mxCount' : null,
      ),
    if (waShown)
      CommsEntry(
        CommsSection.settings,
        AppModule(
          id: 'conn_alerts',
          group: AppModuleGroup.comms,
          locked: !Perms.has('whatsapp.templates'),
          icon: LucideIcons.bellRing300,
          tone: AppTone.neutral,
          title: 'conn_alerts.title'.tr(),
          subtitle: tl('رسالة للمشترك لمّا جهازه يضعف أو ينقطع'),
          page: () => const ConnectionAlertsScreen(),
        ),
      ),
  ];
}

/// ما تتغيّر به بنود «التواصل».
Listenable commsListenable() => Listenable.merge([appModulesListenable(), MessageExclusionsState.changes, MergedMode.active, MergedMode.data]);

/// «التواصل»: كلّ ما يخصّ رسائل المشتركين بمكانٍ واحد — بطاقةٌ واحدة في «المزيد» وصفٌّ في «الإعدادات».
class CommsScreen extends StatefulWidget {
  const CommsScreen({super.key});

  @override
  State<CommsScreen> createState() => _CommsScreenState();
}

class _CommsScreenState extends State<CommsScreen> {
  WhatsConnectionStatus? _wa;
  BroadcastChannelsInfo? _channels;

  @override
  void initState() {
    super.initState();
    // «المستثنون من الرسائل»: هل الميزة مفتوحةٌ للحساب وكم مستثنى — كما كانت بالإعدادات
    unawaited(MessageExclusionsState.ensureFresh());
    if (MergedMode.active.value) {
      unawaited(MessageExclusionsState.ensureCompanies([for (final c in MergedMode.usable) c.key]));
    }
    // سطر الحال تحت «واتساب» و«تلغرام» — قراءتان خفيفتان؛ تعذّرهما ⇒ الوصف الثابت
    if (Perms.has('whatsapp.connect')) {
      unawaited(WhatsAppApi.connectionStatus().then((s) {
        if (mounted && s != null) setState(() => _wa = s);
      }));
    }
    // للمفتوحة صراحةً: «التواصل» ليس قسماً موجَّهاً، وقسم التبليغات المفتوح فوقه (بشريطه) لا يغيّر شركة هذا السطر.
    if (Perms.has('whatsapp.broadcast')) {
      unawaited(CompanyRoute.runOpen(BroadcastApi.channelsInfo).then((c) {
        if (mounted && c != null) setState(() => _channels = c);
      }));
    }
  }

  /// حال القناة الحيّ وحده (null ⇒ لا سطر ثانٍ؛ الوصف الثابت لصفحتها).
  String? _liveOf(AppModule m) {
    final s = _subtitleOf(m);
    return s == m.subtitle ? null : s;
  }

  /// لون حال الواتساب: متّصل أخضر، غير مربوط أحمر؛ غيرها رماديّ.
  Color? _liveColorOf(AppModule m) {
    final wa = _wa;
    if (m.id != 'wa_status' || wa == null) return null;
    return wa.connected ? AppColors.success : AppColors.error;
  }

  /// الوصف الحيّ لبطاقات القنوات — أو الوصف الثابت.
  String _subtitleOf(AppModule m) {
    final wa = _wa;
    if (m.id == 'wa_status' && wa != null) {
      final phone = (wa.phone ?? '').trim();
      if (wa.connected) return phone.isEmpty ? tl('متّصل') : tl('متّصل · {0}', [phone]);
      return tl('غير مربوط — اضغط حتى تربط رقمك');
    }
    if (m.id == 'telegram' && _channels != null) {
      final n = _channels!.reach[DeliveryChannel.telegram];
      if (n != null) return n == 0 ? tl('لا يوجد مشترك مربوط بعد — اربطهم من هنا') : tl('{0} مشترك مربوط', [n]);
    }
    return m.subtitle;
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.bg,
          elevation: 0,
          scrolledUnderElevation: 0,
          // «؟» جنب اسم القسم — «شرح الأقسام» (٢٩ نوفمبر)
          title: HelpTitle(kCommsTitle,
              section: HelpSection.comms, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
          iconTheme: IconThemeData(color: AppColors.textHi),
        ),
        title: kCommsTitle,
        subtitle: kCommsCardHint,
      ),
      body: ListenableBuilder(
        listenable: commsListenable(),
        builder: (context, _) {
          final entries = buildCommsEntries();
          // ٣ ديسمبر («التصميم الاحترافي»): خمسة عناوين لثماني بطاقات ⇒ لوحتان بصفوف كـ«قوائم أخرى» — «الرسائل» (الإرسال والقوالب
          // والمتابعة) و«القنوات والضبط»؛ حال القناة الحيّ تحت اسمها (متّصل/غير مربوط بلونه)، والوصف الثابت يبقى لصفحتها.
          bool msgs(CommsSection s) => s == CommsSection.send || s == CommsSection.templates || s == CommsSection.follow;
          final panels = <(String, String, List<CommsEntry>)>[
            ('messages', tl('الرسائل'), [for (final e in entries) if (msgs(e.section)) e]),
            ('channels', tl('القنوات والضبط'), [for (final e in entries) if (!msgs(e.section)) e]),
          ];
          final children = <Widget>[];
          for (final (key, title, list) in panels) {
            if (list.isEmpty) continue;
            children.add(ModuleGroupLabel(title, key: ValueKey('comms-section-$key')));
            children.add(MorePanel(rows: [
              for (final e in list)
                MoreRow(
                  key: ValueKey('comms-${e.module.id}'),
                  module: e.module,
                  subtitle: _liveOf(e.module),
                  subtitleColor: _liveColorOf(e.module),
                  trailing: e.trailing,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => e.module.page())),
                ),
            ]));
          }
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.huge),
                children: children,
              ),
            ),
          );
        },
      ),
    );
  }
}
