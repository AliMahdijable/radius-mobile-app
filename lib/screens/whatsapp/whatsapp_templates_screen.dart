import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/whatsapp_api.dart';
import '../../core/widgets/design_sheet.dart';
import '../../services/connection_alerts.dart';
import 'template_defaults.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../core/widgets/app_sheet.dart';
import '../desktop/desk_widgets.dart';
import 'widgets/message_weight_card.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/delivery_channels.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Label عربي لكل متغير قالب — يظهر بـtooltip + كـsubtitle داخل
/// الـchip في الـEditTemplateSheet. مطابق v1
/// mobile-app/lib/models/template_model.dart:90-117.
final Map<String, String> _kVariableLabels = {
  // Subscriber
  '{firstname}': tl('الاسم الأول'),
  '{subscriber_name}': tl('اسم المشترك'),
  '{username}': tl('اسم المستخدم'),
  // وسيط البوّابة §10: الخادم يملؤه برمز وكيل المُرسِل في كلّ قالب — يدخل به
  // المشترك تطبيق MyServices مع يوزره (يُعرض في «بوابة المشترك»).
  '{agent_code}': tl('رمز الوكيل'),
  // «كلمة سر المشترك» (١٠ نوفمبر): الخادم يقرؤها من الشركة لحظة الإرسال وتصل رقم المشترك وحده (لا تُخزَّن)؛
  // شركةٌ تمنع قراءتها ⇒ يُحذف سطرها من الرسالة. مع {username} و{agent_code} = بيانات دخوله لتطبيق MyServices.
  '{password}': tl('كلمة مرور المشترك'),
  '{phone}': tl('رقم الهاتف'),
  // اسمها في «بوابة المشترك» إن كتبه الحساب، وإلّا اسم الساس (الخادم: server/packageNames.js)؛ والأصل بـ{sas_package_name}
  '{package_name}': tl('اسم الباقة'),
  '{sas_package_name}': tl('اسم الباقة في الساس'),
  '{package_price}': tl('سعر الباقة'),
  '{days_remaining}': tl('الأيام المتبقية'),
  '{expiry_date}': tl('تاريخ الانتهاء'),
  '{debt_amount}': tl('مبلغ الدين'),
  '{credit_amount}': tl('الرصيد'),
  '{paid_amount}': tl('المبلغ المدفوع'),
  '{payment_date}': tl('تاريخ التسديد'),
  '{discount_amount}': tl('قيمة الخصم'),
  '{discounted_price}': tl('السعر بعد الخصم'),
  // Manager
  '{manager_name}': tl('اسم المدير'),
  '{manager_username}': tl('معرّف المدير'),
  '{amount}': tl('المبلغ'),
  '{action_type}': tl('نوع الحركة'),
  '{previous_credit}': tl('الرصيد السابق'),
  '{current_credit}': tl('الرصيد الحالي'),
  '{sas_debts}': tl('ديون الساس'),
  '{other_debts}': tl('ديون أخرى'),
  '{total_debts}': tl('مجموع الديون'),
  '{movement_description}': tl('وصف الحركة'),
};

/// قائمة قوالب الواتساب القابلة للتحرير. كل قالب له:
///   • templateType (مفتاح ثابت — welcome_message, activation_notice, …)
///   • isActive — لو معطّل، الـbackend ما يستخدم القالب حتى لو
///     الـfeature toggle مفعّل.
///   • messageContent — نص فيه placeholders ({name}, {amount}, ...)
class WhatsAppTemplatesScreen extends StatefulWidget {
  const WhatsAppTemplatesScreen({super.key});

  @override
  State<WhatsAppTemplatesScreen> createState() =>
      _WhatsAppTemplatesScreenState();
}

class _WhatsAppTemplatesScreenState extends State<WhatsAppTemplatesScreen> {
  List<WhatsTemplate> _templates = const [];
  bool _loading = true;

  /// الـ7 أنواع المعروفة + الـlabel العربي + الـplaceholders. لو
  /// الـbackend رجّع قالب بنوع غير معروف، نضيفه ديناميكياً للقائمة.
  /// مطلب 2026-06-12 (مطابق v1 mobile-app/lib/models/template_model.dart:73-117):
  /// متغيرات المشترك المعتمدة من template helper الـbackend. كل
  /// متغير له label عربي يظهر بـtooltip عند الضغط.
  static const _subscriberVariables = <String>[
    '{firstname}',
    '{subscriber_name}',
    '{username}',
    '{password}',
    '{agent_code}',
    '{phone}',
    '{package_name}',
    '{sas_package_name}',
    '{package_price}',
    '{days_remaining}',
    '{expiry_date}',
    '{debt_amount}',
    '{credit_amount}',
    '{paid_amount}',
    '{payment_date}',
    '{discount_amount}',
    '{discounted_price}',
  ];

  /// متغيرات قالب المدير الفرعي (manager_agent).
  static const _managerVariables = <String>[
    '{manager_name}',
    '{manager_username}',
    '{amount}',
    '{action_type}',
    '{previous_credit}',
    '{current_credit}',
    '{sas_debts}',
    '{other_debts}',
    '{total_debts}',
    '{movement_description}',
  ];

  static final _knownTypes = <_TemplateDef>[
    _TemplateDef(
      type: 'welcome_message',
      label: tl('رسالة الترحيب'),
      icon: LucideIcons.handshake300,
      placeholders: _subscriberVariables,
    ),
    _TemplateDef(
      type: 'activation_notice',
      label: tl('إشعار التفعيل'),
      icon: LucideIcons.zap300,
      placeholders: _subscriberVariables,
    ),
    _TemplateDef(
      type: 'renewal',
      label: tl('إشعار التمديد'),
      icon: LucideIcons.calendarPlus300,
      placeholders: _subscriberVariables,
    ),
    _TemplateDef(
      type: 'payment_confirmation',
      label: tl('تأكيد التسديد'),
      icon: LucideIcons.banknote300,
      placeholders: _subscriberVariables,
    ),
    _TemplateDef(
      type: 'debt_reminder',
      label: tl('تذكير الدين'),
      icon: LucideIcons.alertCircle300,
      placeholders: _subscriberVariables,
    ),
    _TemplateDef(
      type: 'expiry_warning',
      label: tl('تذكير قرب الانتهاء'),
      icon: LucideIcons.clock300,
      placeholders: _subscriberVariables,
    ),
    _TemplateDef(
      type: 'service_end',
      label: tl('إشعار الانتهاء'),
      icon: LucideIcons.timerOff300,
      placeholders: _subscriberVariables,
    ),
    _TemplateDef(
      type: 'subscriber_info',
      label: tl('معلومات المشترك'),
      icon: LucideIcons.info300,
      placeholders: _subscriberVariables,
    ),
    _TemplateDef(
      type: 'manager_agent',
      label: tl('إشعار مدير فرعي'),
      icon: LucideIcons.shield300,
      placeholders: _managerVariables,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final list = await WhatsAppApi.loadTemplates(refresh: true);
    if (!mounted) return;
    setState(() {
      _templates = list ?? const [];
      _loading = false;
    });
  }

  WhatsTemplate? _templateOf(String type) {
    for (final t in _templates) {
      if (t.templateType == type) return t;
    }
    return null;
  }

  bool _bulkBusy = false;

  /// الأنواع التي **لا قالب لها ولها نصٌّ افتراضيّ**.
  /// ⚠️ لا نعدّ الأنواع الغريبة التي ردّها الخادم ولا نعرف لها نصّاً —
  /// «توليد ٣» يجب أن يعني ثلاثة تُولَّد فعلاً.
  List<_TemplateDef> _missingTypes(List<_TemplateDef> all) => all
      .where((d) => _templateOf(d.type) == null && TemplateDefaults.has(d.type))
      .toList();

  /// يُنشئ كلّ قالبٍ ناقصٍ بنصّه الجاهز.
  ///
  /// ⚠️ **لا يمسّ القوالب القائمة إطلاقاً** — لا تحديث ولا استبدال.
  /// فمن أمضى وقتاً في صياغة قالبه لا يجوز أن تمحوه ضغطةٌ واحدة،
  /// والاستبدال متاحٌ فرديّاً داخل المحرّر بتأكيدٍ صريح.
  Future<void> _generateMissing(List<_TemplateDef> all) async {
    final missing = _missingTypes(all);
    if (missing.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tl('توليد {0} قالباً؟', [missing.length])),
        content: Text(
          tl('ستُنشأ القوالب الناقصة بنصوصٍ جاهزة صالحة للإرسال:\n\n'
          '{0}\n\n'
          'القوالب الموجودة لن تتغيّر.', [missing.map((d) => '• ${d.label}').join('\n')]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(c).pop(false),
              child: Text(tl('إلغاء'))),
          TextButton(
              onPressed: () => Navigator.of(c).pop(true),
              child: Text(tl('توليد'))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _bulkBusy = true);
    var done = 0;
    final failed = <String>[];
    for (final d in missing) {
      final body = TemplateDefaults.forType(d.type);
      if (body == null) continue;
      final r = await WhatsAppApi.saveTemplate(
        templateType: d.type,
        templateName: d.label,
        messageContent: body,
        isActive: true,
      );
      // ⚠️ نُحصي الفشل بالاسم لا بالعدد: «فشل ٢» لا يقول أيّهما
      // يحتاج إعادة محاولة.
      if (r.ok) { done++; } else { failed.add(d.label); }
    }
    if (!mounted) return;
    setState(() => _bulkBusy = false);
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failed.isEmpty
          ? tl('تم توليد {0} قالباً', [done])
          : tl('تم {0} · تعذّر: {1}', [done, failed.join(tl('، '))])),
      backgroundColor: failed.isEmpty ? AppColors.brand : AppColors.error,
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _openEdit(_TemplateDef def) async {
    final existing = _templateOf(def.type);
    final result = await showAppSheet<bool>(
      barrierColor: AppColors.scrim,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _EditTemplateSheet(def: def, existing: existing),
    );
    if (result == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    const accent = AppColors.channelWhatsApp;
    // نضيف ديناميكياً أي type رجّعه الـbackend غير معروف.
    // قوالب «تنبيه المشترك» لها شاشتها وحدها (الإعدادات ← واتساب ←
    // تنبيهات الاتصال) — لا تُعرض هنا أسطراً متفرّقة بأسمائها الخام،
    // ولا بطاقةً تكرّر تلك الشاشة (طلب المستخدم ٢٠٢٦-١٠-٠١).
    final extras = _templates
        .where((t) => !_knownTypes.any((d) => d.type == t.templateType))
        .where((t) =>
            !ConnectionAlertTemplates.isConnectionType(t.templateType))
        .map((t) => _TemplateDef(
              type: t.templateType,
              label: t.templateType,
              icon: LucideIcons.messageSquare300,
              placeholders: const [],
            ))
        .toList();
    final all = [..._knownTypes, ...extras];
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            tl('قوالب الواتساب'),
            style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16),
          ),
          iconTheme: IconThemeData(color: AppColors.textHi),
          actions: [
            // ⚠️ يظهر **فقط** حين يوجد ناقص: زرٌّ لا يفعل شيئاً حين يُضغط
            // أسوأ من زرٍّ غائب.
            if (!_loading && _missingTypes(all).isNotEmpty)
              TextButton.icon(
                onPressed: _bulkBusy ? null : () => _generateMissing(all),
                icon: _bulkBusy
                    ? const SizedBox(
                        width: 14, height: 14,
                        child: CircularProgressIndicator(strokeWidth: 1.8))
                    : const Icon(LucideIcons.sparkles300, size: 16),
                label: Text(tl('توليد {0}', [_missingTypes(all).length])),
                style: TextButton.styleFrom(foregroundColor: accent),
              ),
          ],
        ),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          color: accent,
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
            children: [
              // «سُمك خطّ الرسائل» (٢ نوفمبر): العريض في واتساب وتلغرام بدرجة الحساب — تختفي مع خادمٍ أقدم
              const MessageWeightCard(),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: LookLoading(child: Center(child: CircularProgressIndicator())),
                )
              else
                Column(
                  children: [
                    for (final def in all) ...[
                      _TemplateTile(
                        def: def,
                        existing: _templateOf(def.type),
                        onTap: () => _openEdit(def),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TemplateDef {
  const _TemplateDef({
    required this.type,
    required this.label,
    required this.icon,
    required this.placeholders,
  });
  final String type;
  final String label;
  final IconData icon;
  final List<String> placeholders;
}

class _TemplateTile extends StatelessWidget {
  const _TemplateTile({
    required this.def,
    required this.existing,
    required this.onTap,
  });
  final _TemplateDef def;
  final WhatsTemplate? existing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final isActive = existing?.isActive == true;
    final hasBody = (existing?.messageContent ?? '').trim().isNotEmpty;
    final accent = isActive
        ? AppColors.channelWhatsApp
        : (hasBody ? AppColors.warning : AppColors.textLow);
    return Look.shadowed(radius: R.lg, child: Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Look.radius(R.lg)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Look.radius(R.lg)),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(R.md),
                ),
                alignment: Alignment.center,
                child: Icon(def.icon, size: 16, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // الحبّة تنزل تحت الاسم حين لا يتّسعان (أضيق شاشة بخطٍّ عريض كان الصفّ يفيض) — بالعرض المعتاد سطرٌ واحد كما كان
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          def.label,
                          style: AppType.title(color: AppColors.textHi)
                              .copyWith(fontSize: 13),
                        ),
                        _statePill(isActive, hasBody),
                      ],
                    ),
                    if (hasBody) ...[
                      const SizedBox(height: 4),
                      Text(
                        existing!.messageContent.trim(),
                        style: AppType.muted(color: AppColors.textMid)
                            .copyWith(fontSize: 11, height: 1.4),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ] else ...[
                      const SizedBox(height: 4),
                      Text(
                        tl('لم يُضبط بعد — اضغط للتحرير'),
                        style: AppType.muted().copyWith(fontSize: 11),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(tlChevronFwd, size: 16, color: AppColors.textLow),
            ],
          ),
        ),
      ),
    ));
  }

  Widget _statePill(bool isActive, bool hasBody) {
    String label;
    Color color;
    if (isActive) {
      label = tl('مفعّل');
      color = AppColors.channelWhatsApp;
    } else if (hasBody) {
      label = tl('معطّل');
      color = AppColors.warning;
    } else {
      label = tl('فارغ');
      color = AppColors.textLow;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: AppType.daysWordBold(color: color),
      ),
    );
  }
}

class _EditTemplateSheet extends StatefulWidget {
  const _EditTemplateSheet({required this.def, required this.existing});
  final _TemplateDef def;
  final WhatsTemplate? existing;

  @override
  State<_EditTemplateSheet> createState() => _EditTemplateSheetState();
}

class _EditTemplateSheetState extends State<_EditTemplateSheet> {
  late final TextEditingController _bodyCtrl;
  late bool _isActive;

  /// 2026-08-26: قناة افتراضيّة للقالب — auto/whatsapp/telegram.
  late String _defaultChannel;
  bool _saving = false;

  /// هل النصّ المعروض افتراضيٌّ مُعبّأ لا محفوظ — لنُخبر المدير
  /// صراحةً بدل أن يظنّه قالباً قائماً.
  bool _prefilled = false;

  @override
  void initState() {
    super.initState();
    // ⚠️ **لا نفتح فارغاً.** كان يفتح كذلك، فكانت الشاشة تطلب
    // تأليفاً لا تعبئة — ومن يُطالَب بتأليف رسالةٍ وتذكّر أسماء
    // متغيّراتها لا يفعل. قِيس: `manager_agent` له ١٨ قالباً بينما
    // `activation_notice` له ٣٥٢، وقالب صاحب المشروع نفسه كان
    // «تم {amount}لان{action_type}» — محاولةٌ بدأت وتوقّفت.
    //
    // فالجديد يبدأ بنصٍّ جاهزٍ صالحٍ للإرسال كما هو، والمدير يُعدّل
    // لا يُنشئ. وما كُتب سابقاً لا يُمسّ.
    final seed = widget.existing?.messageContent
        ?? TemplateDefaults.forType(widget.def.type)
        ?? '';
    _prefilled = widget.existing == null && seed.isNotEmpty;
    _bodyCtrl = TextEditingController(text: seed);
    _isActive = widget.existing?.isActive ?? true;
    _defaultChannel = widget.existing?.defaultChannel ?? 'auto';
  }

  @override
  void dispose() {
    _bodyCtrl.dispose();
    super.dispose();
  }

  /// 2026-08-26: مبدّل القناة الافتراضيّة للقالب — 3 chips.
  /// auto = يحترم binding المشترك (الافتراضي).
  /// whatsapp = يجبر WA حتى لو المشترك مربوط بـTG.
  /// telegram = يجبر TG (يفشل الإرسال لو المشترك مو مربوط).
  Widget _defaultChannelPicker() {
    final options = [
      (
        value: 'auto',
        label: tl('تلقائي'),
        // رموز القنوات (٦ ديسمبر — «ب»): «تلقائي» بترتيب الأولويّة، والشعاران الأصليّان برسمٍ رفيع
        glyph: (Color c) => Icon(LucideIcons.listOrdered300, size: 14, color: c),
        color: AppColors.brand,
        hint: tl('يحترم ربط المشترك (تلغرام لو مربوط، وإلا واتساب)'),
      ),
      (
        value: 'whatsapp',
        label: tl('واتساب فقط'),
        glyph: (Color c) => DeliveryChannel.whatsapp.glyph(size: 14, color: c),
        color: AppColors.channelWhatsApp,
        hint: tl('يجبر الواتساب حتى للمربوطين بتلغرام'),
      ),
      (
        value: 'telegram',
        label: tl('تلغرام فقط'),
        glyph: (Color c) => DeliveryChannel.telegram.glyph(size: 14, color: c),
        color: AppColors.channelTelegram,
        hint: tl('يجبر تلغرام — يفشل للمشترك غير المربوط'),
      ),
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border, width: 0.5),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tl('قناة الإرسال'), style: AppType.bodyBold()),
          const SizedBox(height: 8),
          Row(
            children: [
              for (int i = 0; i < options.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _channelChip(
                    label: options[i].label,
                    glyph: options[i].glyph,
                    color: options[i].color,
                    selected: _defaultChannel == options[i].value,
                    onTap: () =>
                        setState(() => _defaultChannel = options[i].value),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            options.firstWhere((o) => o.value == _defaultChannel).hint,
            style: TextStyle(
              fontFamily: AppType.family,
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              color: AppColors.textMid,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _channelChip({
    required String label,
    required Widget Function(Color color) glyph,
    required Color color,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(R.sm),
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color:
              selected ? color.withValues(alpha: 0.14) : AppColors.surfaceInput,
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(
            color: selected ? color : AppColors.border,
            width: selected ? 1 : 0.5,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            glyph(selected ? color : AppColors.textMid),
            const SizedBox(width: 4),
            // ⚠️ يتقلّص ولا يُقصّ: ثلاث حبّاتٍ في صفٍّ واحد لا تترك
            // للتسمية إلّا ٤٧ نقطة عند ٣٢٠، و«واتساب فقط» تحتاج ٥٧٫٣.
            // و«واتسا…» لا تعني شيئاً؛ الحجم الأصغر يُقرأ.
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label,
                    style: AppType.pillBold(
                        color: selected ? color : AppColors.textMid),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _insertPlaceholder(String ph) {
    final sel = _bodyCtrl.selection;
    final text = _bodyCtrl.text;
    final start = sel.start >= 0 ? sel.start : text.length;
    final end = sel.end >= 0 ? sel.end : text.length;
    final next = text.substring(0, start) + ph + text.substring(end);
    _bodyCtrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + ph.length),
    );
  }

  Widget _prefilledBanner() {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppTone.info.softBg,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppTone.info.softBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(LucideIcons.sparkles300, size: 15, color: AppTone.info.fill),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              tl('نصٌّ مقترح جاهز — عدّله كما تشاء، ثمّ اضغط «حفظ» ليُعتمد. '
              'لم يُحفظ بعد.'),
              style: AppType.muted(color: AppTone.info.onSoft),
            ),
          ),
        ],
      ),
    );
  }

  /// استعادة النصّ المقترح فوق ما هو مكتوب — بتأكيدٍ صريح.
  /// ⚠️ الكتابة فوق نصٍّ كتبه المدير لا تُفعل بضغطةٍ واحدة مهما كان
  /// النصّ رديئاً: قد يكون فيه رقم هاتفٍ أو صيغةٌ يريدها.
  Future<void> _restoreDefault() async {
    final def = TemplateDefaults.forType(widget.def.type);
    if (def == null) return;
    final current = _bodyCtrl.text.trim();
    if (current.isNotEmpty && current != def.trim()) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tl('استعادة النصّ المقترح؟')),
          content: Text(tl('سيُستبدل النصّ الحاليّ بالنصّ الجاهز. '
              'لن يُحفظ إلّا بعد ضغطك «حفظ».')),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(c).pop(false),
                child: Text(tl('إلغاء'))),
            TextButton(
                onPressed: () => Navigator.of(c).pop(true),
                child: Text(tl('استعادة'))),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _bodyCtrl.text = def);
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final r = await WhatsAppApi.saveTemplate(
      templateType: widget.def.type,
      templateName: widget.def.label,
      messageContent: _bodyCtrl.text,
      isActive: _isActive,
      defaultChannel: _defaultChannel,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(r.ok ? tl('تم الحفظ') : (r.message ?? tl('تعذّر الحفظ'))),
        backgroundColor: r.ok ? AppColors.brand : AppColors.error,
        behavior: SnackBarBehavior.floating,
      ),
    );
    if (r.ok) {
      _prefilled = false;
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(tl('حذف القالب')),
        content: Text(tl('حذف قالب "{0}"؟', [widget.def.label])),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: Text(tl('إلغاء'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.errorFill),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(tl('حذف')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    final r = await WhatsAppApi.deleteTemplate(widget.def.type);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(r.ok ? tl('تم الحذف') : (r.message ?? tl('تعذّر الحذف'))),
        backgroundColor: r.ok ? AppColors.brand : AppColors.error,
        behavior: SnackBarBehavior.floating,
      ),
    );
    if (r.ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    const accent = AppColors.channelWhatsApp;
    // مطلب 2026-06-12 (iPhone): على iOS ما يوجد زر "خلف" يخفي
    // الكيبورد فيستحيل على المدير يطلع من حقل التعديل. GestureDetector
    // بـHitTestBehavior.translucent يلتقط أي نقر فاضي ويخفي الكيبورد
    // (FocusScope.unfocus). الـTextField الداخلية تتلقى نقراتها أولاً
    // فما يتأثر تعديلها.
    return DesignSheet(
      header: SheetHeaderBar(
        icon: widget.def.icon,
        title: widget.def.label,
        subtitle: tl('قالب رسالة واتساب'),
        tint: AppColors.channelWhatsApp,
        tintBg: AppColors.channelWhatsAppSoftBg,
        onClose: _saving ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _saving ? tl('جارٍ الحفظ...') : tl('حفظ'),
        icon: LucideIcons.save300,
        busy: _saving,
        onPressed: _save,
        // زرّ الحذف سقط سهواً عند نقل المحرّر إلى القوقعة الموحّدة
        // (f607065): بقيت `_delete` معرّفة بلا مستدعٍ، فلم يعد بالإمكان
        // حذف قالب من الواجهة إطلاقاً. أُعيد في خانة `leading`.
        // ⚠️ الحذف **والاستعادة** معاً: من عنده قالبٌ مكسور لا يريد
        // حذفه بل استبداله بنصٍّ صالح — والحذف وحده يجعله يبدأ من
        // الصفر ثانيةً، وهي المشكلة نفسها.
        leading: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.existing != null)
              SheetFooterIconButton(
                icon: LucideIcons.trash2300,
                color: AppColors.error,
                onTap: _saving ? null : _delete,
              ),
            if (widget.existing != null &&
                TemplateDefaults.has(widget.def.type))
              const SizedBox(width: Sp.sm),
            if (TemplateDefaults.has(widget.def.type))
              SheetFooterIconButton(
                icon: LucideIcons.sparkles300,
                color: AppColors.brandAccent,
                onTap: _saving ? null : _restoreDefault,
              ),
          ],
        ),
      ),
      maxHeightFactor: 0.95,
      scrollable: false,
      bodyPadding: EdgeInsets.zero,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.lg, Sp.xl, Sp.xxl),
        children: [
          // ⚠️ شريطٌ يقول الحقيقة: النصّ معروضٌ لكنّه **غير محفوظ**.
          // بدونه يظنّه المدير قالباً قائماً فيُغلق الصفيحة بلا حفظ،
          // ويبقى بلا قالب وهو يحسب أنّ عنده واحداً.
          if (_prefilled) _prefilledBanner(),
          if (_prefilled) const SizedBox(height: Sp.md),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            activeThumbColor: accent,
            title: Text(
              tl('القالب مفعّل'),
              style: TextStyle(
                  fontSize: 13, height: 1.35, fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              _isActive
                  ? tl('الـbackend سيستعمل هذا القالب لإرسال الإشعارات')
                  : tl('الـbackend سيتجاهل القالب حتى لو الـtoggle مفعّل'),
              style: AppType.muted().copyWith(fontSize: 11),
            ),
            value: _isActive,
            onChanged: (v) => setState(() => _isActive = v),
          ),
          const SizedBox(height: Sp.sm),
          // 2026-08-26: قناة افتراضيّة للقالب — auto / whatsapp / telegram.
          _defaultChannelPicker(),
          const SizedBox(height: Sp.md),
          if (widget.def.placeholders.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 4, right: 2),
              child: Row(
                children: [
                  Text(
                    tl('إضافة متغير'),
                    style: AppType.muted(color: AppColors.textMid)
                        .copyWith(fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 6),
                  Icon(LucideIcons.arrowLeftRight300,
                      size: 11, color: AppColors.textLow),
                ],
              ),
            ),
            // مطلب 2026-06-12: scroll أفقي قابل للسحب يمين/يسار،
            // الـchips تظهر مرتّبة في صف واحد بدون انتشار عمودي.
            SizedBox(
              // 52dp يضمن استيعاب 2 سطر نص + padding بلا
              // overflow على iPhone (الـtext rendering يأخذ
              // ~1dp إضافي بسبب الـArabic glyphs).
              height: 52,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: widget.def.placeholders.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, i) => _phChip(widget.def.placeholders[i]),
              ),
            ),
            const SizedBox(height: Sp.md),
          ],
          Text(
            tl('نص الرسالة'),
            style: AppType.muted(color: AppColors.textMid)
                .copyWith(fontSize: 11, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          TextField(
            controller: _bodyCtrl,
            maxLines: 14,
            minLines: 8,
            style: AppType.input(color: AppColors.textHi),
            decoration: InputDecoration(
              hintText: tl('مثلاً: مرحباً {name}، باقتك {package}…'),
              hintStyle: AppType.input(color: AppColors.textLow),
              filled: true,
              fillColor: AppColors.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(R.sm),
                borderSide: BorderSide(color: AppColors.borderSoft),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(R.sm),
                borderSide: BorderSide(color: AppColors.borderSoft),
              ),
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            ),
          ),
        ],
      ),
    );
  }

  /// مطلب 2026-06-12 (تحديث): chip أفقي مدمج — Arabic label فوق
  /// + {variable_name} تحت. النقر يدرج بالـcursor مباشرة.
  Widget _phChip(String ph) {
    final arabicLabel = _kVariableLabels[ph];
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _insertPlaceholder(ph),
        borderRadius: BorderRadius.circular(R.sm),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: AppColors.channelWhatsApp.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(
                color: AppColors.channelWhatsApp.withValues(alpha: 0.3)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (arabicLabel != null) ...[
                Text(
                  arabicLabel,
                  style: AppType.microBold(color: AppColors.successFill),
                ),
                const SizedBox(height: 1),
              ],
              Text(
                ph,
                style: AppType.microBold(color: AppColors.channelWhatsApp),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
