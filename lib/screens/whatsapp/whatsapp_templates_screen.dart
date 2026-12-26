import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/whatsapp_api.dart';
import '../../core/util/bidi.dart';
import '../../core/widgets/design_sheet.dart';
import '../../services/connection_alerts.dart';
import 'template_agent_blocks.dart';
import 'template_defaults.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../core/widgets/app_sheet.dart';
import '../desktop/desk_widgets.dart';
import 'widgets/message_format_card.dart';
import 'widgets/message_weight_card.dart';
import 'widgets/template_preview_card.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/delivery_channels.dart';
import 'widgets/wa_follow_notice.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Label عربي لكل متغير قالب — يظهر بـtooltip + كـsubtitle داخل
/// الـchip في الـEditTemplateSheet. مطابق v1
/// mobile-app/lib/models/template_model.dart:90-117.
Map<String, String> get _kVariableLabels => _kVariableLabelsTl.value;
final _kVariableLabelsTl = TlMemo<Map<String, String>>(() => {
  // Subscriber
  '{firstname}': tl('الاسم الأول'),
  '{subscriber_name}': tl('اسم المشترك'),
  '{username}': tl('اسم المستخدم'),
  // وسيط البوّابة §10: الخادم يملؤه برمز وكيل المُرسِل في كلّ قالب — يدخل به
  // المشترك تطبيق MyServices مع يوزره (يُعرض في «بوابة المشترك»).
  '{agent_code}': tl('رمز الوكيل'),
  // «بواسطة» (١٨ ديسمبر — الخادم server/sentBy.js): اسم مَن نفّذ العمليّة (الموظف أو المدير) كما في «أصدره» بالوصل، يُقرأ
  // لحظة الإرسال؛ بلا اسمٍ (مديرٌ لم يختر اسماً في «أصدره») يُحذف سطره من الرسالة.
  '{sent_by}': tl('بواسطة (الموظف أو المدير)'),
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
  // «تسديد بخصم» (٧ ديسمبر): خصم هذه العمليّة والدين قبلها — بلا خصمٍ يُحذف سطره من الرسالة (الخادم)
  '{pay_discount}': tl('خصم التسديد'),
  '{debt_before}': tl('الدين السابق (قبل التسديد أو التفعيل)'),
  // «تفعيلٌ بدفعٍ جزئيّ» (١٤ ديسمبر — الخادم: من تغيّر الرصيد كما قُيِّد): ما بقي من سعر الاشتراك بعد المدفوع — صفرٌ يُحذف سطره
  '{unpaid_amount}': tl('الباقي من سعر الاشتراك'),
  // «الخصم الثابت» على الباقة — غير «خصم التسديد» أعلاه
  '{discount_amount}': tl('الخصم الثابت على الباقة'),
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
  // «معلومات الوكيل» (٧ ديسمبر، الخادم e60f0fa3): يملؤها الخادم لحظة الإرسال من «بوابة المشترك» — فارغٌ ⇒ يُحذف سطره.
  '{portal_info}': tl('بوّابة المشترك'),
  '{pay_methods}': tl('طرق الدفع'),
  '{contact}': tl('معلومات التواصل'),
  '{portal_link}': tl('رابط البوّابة'),
  '{pay_zaincash}': tl('رقم زين كاش'),
  '{pay_master}': tl('رقم الماستر'),
  '{support_phone}': tl('هاتف التواصل'),
  '{whatsapp_number}': tl('واتساب التواصل'),
  '{telegram}': tl('تلغرام التواصل'),
});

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
    '{sent_by}',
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
    '{pay_discount}',
    '{debt_before}',
    '{unpaid_amount}',
    '{discount_amount}',
    '{discounted_price}',
    // «معلومات الوكيل» (٧ ديسمبر) — بترتيب الموقع: الكتل الثلاث ثمّ أجزاؤها
    '{portal_info}',
    '{pay_methods}',
    '{contact}',
    '{portal_link}',
    '{pay_zaincash}',
    '{pay_master}',
    '{support_phone}',
    '{whatsapp_number}',
    '{telegram}',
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

  static List<_TemplateDef> get _knownTypes => _knownTypesTl.value;
  static final _knownTypesTl = TlMemo(() => <_TemplateDef>[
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
  ]);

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

  /// اسم القالب بالعربيّة من نوعه (لسطر «تُضاف لـ: …» وبطاقات المعاينة).
  String? _labelOf(String type) {
    for (final d in _knownTypes) {
      if (d.type == type) return d.label;
    }
    return null;
  }

  /// يُنشئ كلّ قالبٍ ناقصٍ بنصّه الجاهز.
  ///
  /// ⚠️ **لا يمسّ القوالب القائمة إطلاقاً** — لا تحديث ولا استبدال.
  /// فمن أمضى وقتاً في صياغة قالبه لا يجوز أن تمحوه ضغطةٌ واحدة،
  /// والاستبدال متاحٌ فرديّاً داخل المحرّر بتأكيدٍ صريح.
  ///
  /// «إنشاء القوالب» (٧ ديسمبر — المالك: «النظام يسال هل مفعل بوابه المشترك وطرق الدفع والتواصل ان وجد اي شي منها يضمنها ضمن
  /// القوالب»): بدل سؤال «توليد N؟» نافذةٌ تعرض ما عند الحساب ويختار الوكيل ما يُضاف لآخر القوالب الجديدة — متغيّراتٌ يملؤها الخادم
  /// لحظة الإرسال ([TemplateAgentBlocks]). خادمٌ أقدم/تعذّر ⇒ تُنشأ بنصوصها الجاهزة وحدها كما كانت.
  Future<void> _generateMissing(List<_TemplateDef> all) async {
    final missing = _missingTypes(all);
    if (missing.isEmpty) return;
    final include = await showAppSheet<Map<String, bool>>(
      barrierColor: AppColors.scrim,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _AgentInfoSheet(
        seedLabels: [for (final d in missing) d.label],
        labelOf: _labelOf,
      ),
    );
    if (include == null || !mounted) return;
    final withInfo = include.values.any((v) => v);
    setState(() => _bulkBusy = true);
    var done = 0;
    final failed = <String>[];
    for (final d in missing) {
      final body = TemplateDefaults.forType(d.type);
      if (body == null) continue;
      final r = await WhatsAppApi.saveTemplate(
        templateType: d.type,
        templateName: d.label,
        messageContent: TemplateAgentBlocks.withBlocks(d.type, body, include),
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
          ? (withInfo ? tl('تم توليد {0} قالباً بمعلوماتك', [done]) : tl('تم توليد {0} قالباً', [done]))
          : tl('تم {0} · تعذّر: {1}', [done, failed.join(tl('، '))])),
      backgroundColor: failed.isEmpty ? AppColors.brand : AppColors.error,
      behavior: SnackBarBehavior.floating,
    ));
  }

  /// «أضف معلوماتي للقوالب» (٧ ديسمبر — المالك: «وضمنه الزر الاضافي»): للقوالب الموجودة — الخادم يُلحق المتغيّرات المختارة بعد
  /// معاينة كلّ رسالة؛ حفظٌ ⇒ القائمة من جديد.
  Future<void> _openAddInfo() async {
    final saved = await showAppSheet<bool>(
      barrierColor: AppColors.scrim,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _AgentInfoSheet(labelOf: _labelOf, present: _presentBlocks),
    );
    if (saved == true) _load();
  }

  /// كم قالب مشتركٍ يحمل كلّ كتلة (متغيّرها أو أخواته) — مفتاحها في «معلوماتي في القوالب» يبدأ شغّالاً، وإطفاؤه يحذفها (٢٠ ديسمبر).
  Map<String, int> get _presentBlocks => {
        for (final k in TemplateAgentBlocks.order)
          k: _templates
              .where((t) =>
                  TemplateAgentBlocks.subscriberTypes.contains(t.templateType) &&
                  TemplateAgentBlocks.related[k]!.any((tok) => t.messageContent.contains(tok)))
              .length,
      };

  /// قالب مشتركٍ واحدٌ على الأقلّ ⇒ لزرّ الإضافة ما يعمل عليه.
  bool get _hasSubscriberTemplates =>
      _templates.any((t) => TemplateAgentBlocks.subscriberTypes.contains(t.templateType));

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
            tl('قوالب الرسائل'),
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
              // «التابعة تتبع الرئيسيّة» (١٩ ديسمبر): القوالب وشكل الرسائل من الصفحة الرئيسيّة — يُقال قبل التعديل
              const WaFollowNotice(),
              // «سُمك خطّ الرسائل» (٢ نوفمبر): العريض في واتساب وتلغرام بدرجة الحساب — تختفي مع خادمٍ أقدم
              const MessageWeightCard(),
              // «شكل المبالغ والتاريخ» (١٣ ديسمبر): IQD أو «دينار عراقي» والتاريخ بثلاث صيغ — لكلّ وكيلٍ اختياره
              const MessageFormatCard(),
              // «أضف معلوماتي للقوالب» (٧ ديسمبر): البوّابة وطرق الدفع والتواصل بآخر القوالب الموجودة
              if (!_loading && _hasSubscriberTemplates) ...[
                _AddInfoTile(onTap: _openAddInfo),
                const SizedBox(height: 8),
              ],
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
          // ٢٠ ديسمبر: «هكذا تصل» — فقاعة الرسالة كما ستُرسل، تتحدّث مع الكتابة
          const SizedBox(height: Sp.md),
          TemplatePreviewCard(type: widget.def.type, controller: _bodyCtrl),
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

/// زرّ «أضف معلوماتي للقوالب» بأعلى القائمة (٧ ديسمبر) — بشكل بطاقات القوالب نفسها.
class _AddInfoTile extends StatelessWidget {
  const _AddInfoTile({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    const accent = AppColors.channelWhatsApp;
    return Look.shadowed(radius: R.lg, child: Material(
      key: const ValueKey('tpl-add-info'),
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
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(R.md),
                ),
                alignment: Alignment.center,
                child: const Icon(LucideIcons.listPlus300, size: 16, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tl('معلوماتي في القوالب'),
                      style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 13),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      tl('البوّابة وطرق الدفع والتواصل بآخر رسائلك — تُضاف أو تُحذف، وتتحدّث وحدها لو غيّرتها'),
                      style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11, height: 1.4),
                    ),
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
}

/// نافذة «معلومات الوكيل» بوضعيها (٧ ديسمبر):
///  • [seedLabels] غير null ⇒ «إنشاء القوالب»: ما عند الحساب بمفتاحٍ لكلّ كتلة (المتاح مختارٌ افتراضاً) ⇒ تُرجع الاختيار (∧ المتاح)
///    والشاشة تولّد به. تعذّر قراءة المعلومات ⇒ تُرجع لا شيء مختاراً (التوليد كما كان).
///  • null ⇒ «أضف معلوماتي للقوالب»: الاختيار ⇒ «معاينة» (الخادم) ⇒ «أضفها لـN قالب» ⇒ true بعد الحفظ.
/// «قالبٍ واحد» · «قالبين» · «3 قوالب» · «12 قالباً» — العدد بتمييزه بعد حرف جرّ («طبّق على …»، «حُفظ التغيير في …»).
String _tplCount(int n) => switch (n) {
      1 => tl('قالبٍ واحد'),
      2 => tl('قالبين'),
      final m when m % 100 >= 3 && m % 100 <= 10 => tl('{0} قوالب', [m]),
      _ => tl('{0} قالباً', [n]),
    };

class _AgentInfoSheet extends StatefulWidget {
  const _AgentInfoSheet({this.seedLabels, required this.labelOf, this.present = const {}});
  final List<String>? seedLabels;
  final String? Function(String type) labelOf;

  /// ٢٠ ديسمبر (المالك: «تنضاف بس بالعكس مايكدر يمسحهن»): كم قالباً يحمل كلّ كتلة الآن — الحاضرة مفتاحها شغّال، وإطفاؤه يحذفها.
  final Map<String, int> present;

  @override
  State<_AgentInfoSheet> createState() => _AgentInfoSheetState();
}

class _AgentInfoSheetState extends State<_AgentInfoSheet> {
  TemplateAgentInfo? _info;
  bool _loading = true;
  Map<String, bool>? _picked;
  List<TemplateInfoChange>? _changes;
  bool _busy = false;

  bool get _seed => widget.seedLabels != null;

  @override
  void initState() {
    super.initState();
    _loadInfo();
  }

  Future<void> _loadInfo() async {
    final info = await WhatsAppApi.templateAgentInfo();
    if (!mounted) return;
    setState(() {
      _info = info;
      _loading = false;
    });
  }

  int _presentOf(String k) => _seed ? 0 : (widget.present[k] ?? 0);

  /// المفتاح: ما اختاره الوكيل، وإلّا شغّالٌ للحاضرة في قوالبه أو للمتاحة (تُضاف) افتراضاً.
  bool _on(String k) => _picked?[k] ?? (_presentOf(k) > 0 || (_info?.has(k) ?? false));

  /// الاختيار الفعليّ للإضافة: المفتاح ∧ المتاح.
  Map<String, bool> get _include => {
        for (final k in TemplateAgentInfo.keys) k: (_info?.has(k) ?? false) && _on(k),
      };

  /// ٢٠ ديسمبر: الحاضرة في القوالب ومفتاحها مطفأ ⇒ تُحذف.
  Map<String, bool> get _remove => {
        for (final k in TemplateAgentInfo.keys) k: _presentOf(k) > 0 && !_on(k),
      };

  bool get _removing => _remove.values.any((v) => v);

  bool get _anyPicked => _include.values.any((v) => v) || _removing;

  /// ما بقي من المحذوف داخل نصٍّ كتبه الوكيل (من ردّ المعاينة)
  List<TemplateInfoKept> _kept = const [];

  void _toggle(String key, bool on) =>
      setState(() => _picked = {for (final k in TemplateAgentInfo.keys) k: _on(k), key: on});

  Future<void> _preview() async {
    if (_busy) return;
    setState(() => _busy = true);
    final r = await WhatsAppApi.templatesAddInfo(include: _include, remove: _remove);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r.ok) {
        _changes = r.changes;
        _kept = r.kept;
      }
    });
    if (!r.ok) _snack(r.message ?? tl('تعذّرت المعاينة'), ok: false);
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    final r = await WhatsAppApi.templatesAddInfo(include: _include, remove: _remove, apply: true);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      _snack(r.message ?? tl('تعذّر الحفظ'), ok: false);
      return;
    }
    _snack(
        r.saved <= 0
            ? tl('قوالبك فيها هذه المعلومات من قبل')
            : _removing
                ? tl('حُفظ التغيير في {0}', [_tplCount(r.saved)])
                : tl('أُضيفت معلوماتك لـ{0} قالب', [r.saved]),
        ok: true);
    Navigator.of(context).pop(true);
  }

  void _snack(String text, {required bool ok}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(text),
      backgroundColor: ok ? AppColors.brand : AppColors.error,
      behavior: SnackBarBehavior.floating,
    ));
  }

  static const _rows = <({String key, IconData icon})>[
    (key: 'portal', icon: LucideIcons.smartphone300),
    (key: 'pay', icon: LucideIcons.creditCard300),
    (key: 'contact', icon: LucideIcons.phone300),
  ];

  String _rowTitle(String key) => switch (key) {
        'portal' => tl('بوّابة المشترك'),
        'pay' => tl('طرق الدفع'),
        _ => tl('التواصل'),
      };

  /// سبب غياب الكتلة ومكان ضبطها (أسماء الصفحة والتبويب كما بالتطبيق).
  String _rowEmpty(String key) => switch (key) {
        'portal' => tl('البوّابة مطفأة أو ليس لديك رمزٌ بعد — تُفعَّل من «بوابة المشترك» ← «رمز الوكيل»'),
        'pay' => tl('رقم زين كاش أو ماستر غير مضبوط — من «بوابة المشترك» ← «طلب التجديد من التطبيق»'),
        _ => tl('ما مضبوطة معلومات تواصل — من «بوابة المشترك» ← «معلومات الشركة»'),
      };

  String _targets(String key) =>
      TemplateAgentBlocks.targetsOf(key).map((t) => widget.labelOf(t) ?? t).join(tl('، '));

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final n = widget.seedLabels?.length ?? 0;
    final changes = _changes;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: _seed ? LucideIcons.sparkles300 : LucideIcons.listPlus300,
        title: _seed ? tl('إنشاء القوالب') : tl('معلوماتي في القوالب'),
        subtitle: _seed
            ? tl('{0} قالب ناقص — الموجودة لن تتغيّر', [n])
            : tl('تُضاف بآخر قوالبك الحاليّة أو تُحذف منها — وتتحدّث تلقائيّاً إن غيّرتها لاحقاً'),
        subtitleMaxLines: 2,
        tint: AppColors.channelWhatsApp,
        tintBg: AppColors.channelWhatsAppSoftBg,
        onClose: _busy ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: _footer(n, changes),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: changes != null ? _changesBody(changes) : _pickBody(),
      ),
    );
  }

  Widget _footer(int n, List<TemplateInfoChange>? changes) {
    final back = SheetFooterIconButton(
      key: const ValueKey('tpl-info-back'),
      icon: AppLang.code == 'en' ? LucideIcons.arrowLeft300 : LucideIcons.arrowRight300,
      color: AppColors.textMid,
      onTap: _busy ? null : () => setState(() => _changes = null),
    );
    if (_seed) {
      return SheetFooterBar(
        key: const ValueKey('tpl-info-seed'),
        label: _anyPicked ? tl('توليد {0} قالباً بمعلوماتك', [n]) : tl('توليد {0} قالباً', [n]),
        icon: LucideIcons.sparkles300,
        enabled: !_loading,
        onPressed: () => Navigator.of(context).pop(_include),
      );
    }
    if (changes == null) {
      return SheetFooterBar(
        key: const ValueKey('tpl-info-preview'),
        label: tl('معاينة'),
        icon: LucideIcons.eye300,
        busy: _busy,
        enabled: !_loading && _anyPicked,
        onPressed: _preview,
      );
    }
    if (changes.isEmpty) {
      return SheetFooterBar(
        key: const ValueKey('tpl-info-done'),
        label: tl('حسناً'),
        icon: LucideIcons.check300,
        leading: back,
        onPressed: () => Navigator.of(context).pop(false),
      );
    }
    return SheetFooterBar(
      key: const ValueKey('tpl-info-save'),
      label: _removing ? tl('طبّق على {0}', [_tplCount(changes.length)]) : tl('أضفها لـ{0} قالب', [changes.length]),
      icon: LucideIcons.listPlus300,
      busy: _busy,
      leading: back,
      onPressed: _save,
    );
  }

  List<Widget> _pickBody() {
    final info = _info;
    final intro = _seed
        ? (info?.any ?? false)
            ? tl('وجدنا لديك هذه المعلومات — نضيفها إلى القوالب الجديدة؟ نصّها يتحدّث تلقائيّاً إن غيّرتها لاحقاً.')
            : null
        : widget.present.values.any((n) => n > 0)
            ? tl('شغّل ما تريده في قوالبك وأطفئ ما لا تريده، ثمّ «معاينة» لترى كلّ رسالةٍ قبل الحفظ.')
            : tl('اختر ما يُضاف بآخر قوالبك، ثمّ «معاينة» لترى كلّ رسالة قبل الحفظ.');
    return [
      if (intro != null) ...[
        Text(intro, style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5, height: 1.5)),
        const SizedBox(height: Sp.md),
      ],
      if (_loading)
        for (var i = 0; i < 3; i++) ...[
          const SkeletonBox(height: 64, borderRadius: R.md),
          const SizedBox(height: 8),
        ]
      else if (info == null)
        Text(
          _seed
              ? tl('تعذّرت قراءة معلوماتك — تُنشأ القوالب بنصوصها الجاهزة وحدها.')
              : tl('تعذّرت قراءة معلوماتك — جرّب بعد قليل.'),
          key: const ValueKey('tpl-info-failed'),
          style: AppType.muted(color: _seed ? AppColors.textMid : AppColors.error).copyWith(fontSize: 11.5),
        )
      else
        for (final r in _rows) ...[
          _InfoBlockCard(
            key: ValueKey('tpl-info-${r.key}'),
            icon: r.icon,
            title: _rowTitle(r.key),
            available: info.has(r.key),
            present: _presentOf(r.key),
            on: _on(r.key),
            text: info.textOf(r.key),
            targets: _targets(r.key),
            empty: _rowEmpty(r.key),
            onChanged: _busy ? null : (v) => _toggle(r.key, v),
          ),
          const SizedBox(height: 8),
        ],
      if (_seed && widget.seedLabels!.isNotEmpty) ...[
        const SizedBox(height: Sp.xs),
        Text(
          tl('ستُنشأ: {0}', [widget.seedLabels!.join(tl('، '))]),
          style: AppType.muted().copyWith(fontSize: 11, height: 1.5),
        ),
      ],
    ];
  }

  List<Widget> _changesBody(List<TemplateInfoChange> changes) {
    if (changes.isEmpty) {
      return [
        Container(
          key: const ValueKey('tpl-info-nochange'),
          padding: const EdgeInsets.all(Sp.md),
          decoration: Look.decor(BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: AppColors.border, width: 0.5),
          )),
          child: Text(
            _removing ? tl('لا شيء يتغيّر في قوالبك.') : tl('قوالبك فيها هذه المعلومات من قبل — لا شيء يُضاف.'),
            style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5),
          ),
        ),
        ..._keptNotes(),
      ];
    }
    return [
      Text(
        _removing
            ? tl('هكذا تصل رسائلك بعد التغيير (بمشتركٍ تجريبيّ):')
            : tl('هكذا تصل رسائلك بعد الإضافة (بمشتركٍ تجريبيّ):'),
        style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5),
      ),
      const SizedBox(height: Sp.sm),
      ..._keptNotes(),
      for (final c in changes) ...[
        _ChangeCard(
          key: ValueKey('tpl-info-change-${c.type}'),
          title: widget.labelOf(c.type) ?? c.name,
          active: c.active,
          preview: c.preview,
        ),
        const SizedBox(height: 8),
      ],
    ];
  }

  /// قالبٌ بقي فيه ما طُلب حذفه داخل نصٍّ كتبه الوكيل — لا يُمسّ، ويُقال له أين.
  List<Widget> _keptNotes() => [
        for (final k in _kept) ...[
          const SizedBox(height: 8),
          Container(
            key: ValueKey('tpl-info-kept-${k.type}'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(color: AppColors.warningSoftBg, borderRadius: BorderRadius.circular(R.sm)),
            child: Text(
              tl('في «{0}» ما زال {1} داخل نصٍّ كتبته — احذفه بيدك من القالب', [
                widget.labelOf(k.type) ?? k.name,
                isoJoin(k.tokens, tl('، ')),
              ]),
              style: AppType.muted(color: AppColors.warningOnSoft).copyWith(fontSize: 11.5, height: 1.5),
            ),
          ),
        ],
        if (_kept.isNotEmpty) const SizedBox(height: 8),
      ];
}

/// كتلةٌ واحدة في النافذة: أيقونة + اسم + مفتاح، ونصّها كما يصل وأين يُضاف — أو سبب غيابها ومكان ضبطها.
class _InfoBlockCard extends StatelessWidget {
  const _InfoBlockCard({
    super.key,
    required this.icon,
    required this.title,
    required this.available,
    this.present = 0,
    required this.on,
    required this.text,
    required this.targets,
    required this.empty,
    required this.onChanged,
  });
  final IconData icon;
  final String title;
  final bool available;

  /// كم قالباً يحملها الآن (٢٠ ديسمبر): الحاضرة تُطفأ لتُحذف ولو لم تعد معلوماتها مضبوطة.
  final int present;
  final bool on;
  final String text;
  final String targets;
  final String empty;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final tint = available ? AppColors.channelWhatsApp : AppColors.textLow;
    final usable = available || present > 0;
    // حال الكتلة في القوالب بسطر: فيها الآن / تُحذف / أين تُضاف
    final Widget? status = present > 0
        ? Text(
            on ? tl('في {0} من قوالبك', [present]) : tl('تُحذف من قوالبك عند الحفظ'),
            key: const ValueKey('tpl-info-status'),
            style: AppType.muted(color: on ? AppColors.textMid : AppColors.warningOnSoft)
                .copyWith(fontSize: 10.5, height: 1.5, fontWeight: on ? null : FontWeight.w700),
          )
        : null;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border, width: 0.5),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(R.md),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 16, color: tint),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.title(color: available ? AppColors.textHi : AppColors.textMid).copyWith(fontSize: 13),
                ),
              ),
              Switch.adaptive(
                value: usable && on,
                onChanged: usable ? onChanged : null,
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (available) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.surfaceInput,
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Text(
                text,
                style: AppType.muted(color: AppColors.textBody).copyWith(fontSize: 11.5, height: 1.55),
              ),
            ),
            const SizedBox(height: 6),
            status ??
                Text(
                  tl('تُضاف لـ: {0}', [targets]),
                  style: AppType.muted().copyWith(fontSize: 10.5, height: 1.5),
                ),
          ] else ...[
            Text(
              empty,
              style: AppType.muted().copyWith(fontSize: 11, height: 1.5),
            ),
            if (status != null) ...[const SizedBox(height: 4), status],
          ],
        ],
      ),
    );
  }
}

/// قالبٌ بعد الإضافة (المعاينة): اسمه، «معطّل» إن كان مطفأً، ونصّه كما سيصل.
class _ChangeCard extends StatelessWidget {
  const _ChangeCard({super.key, required this.title, required this.active, required this.preview});
  final String title;
  final bool active;
  final String preview;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border, width: 0.5),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 13)),
              if (!active)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(R.sm),
                    border: Border.all(color: AppColors.warning.withValues(alpha: 0.3)),
                  ),
                  child: Text(tl('معطّل'), style: AppType.daysWordBold(color: AppColors.warning)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.surfaceInput,
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child: Text(
              preview,
              style: AppType.muted(color: AppColors.textBody).copyWith(fontSize: 12.5, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }
}
