import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../api/device_probe_api.dart';
import '../../api/portal_settings_api.dart';
import '../../api/whatsapp_api.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../models/device_health.dart';
import '../../models/subscriber.dart';
import '../../services/connection_alerts.dart';
import '../../services/manual_wa_sender.dart';
import '../../services/merged_mode.dart';
import '../../services/wa_targets.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/manual_wa_chip.dart';
import '../../services/msg_format_store.dart';
import 'widgets/device_chip_micro.dart';

/// «تنبيه المشترك» اليدويّ — من شريط القائمة ومن بلاطة «تنبيه» في كارت
/// المشترك. كلاهما يظهر عند المشكلة وحدها.
///
/// ١. لقطة الجهاز: من الكاش إن كانت طازجة (الخمس دقائق)، وإلّا فحصٌ لهذا
///    المشترك وحده. لا نرسل على قراءةٍ قديمة: مشتركٌ أصلح كيبله قبل
///    ساعة لا يجوز أن يُطلب منه إصلاحه.
/// ٢. الكشف بحدود المدير (`ConnectionAlerts.detect`).
/// ٣. الرسالة من قوالب المدير، والناقص بالافتراضيّ.
/// ٤. المعاينة نفسها التي تستعملها أزرار القوالب الأخرى: فيها حارس الحظر
///    ومفتاح الوضع اليدويّ/التلقائيّ، فلا نسخة ثانية منهما.
/// ٥. الإرسال عبر `/api/whatsapp/send-message` بالواتساب دائماً (المالك ٤ نوفمبر:
///    «والمشتركين واتساب لازم يكون») — والخادم يفرضه للنسخ الأقدم أيضاً.
Future<void> showConnectionAlertFlow(
    BuildContext context, Subscriber sub) async {
  // «كل الشركات» (٢١ نوفمبر — المالك: «ابدي حبي الي تنصحه يبقى ع شركه بقي»): لمشترك شركةٍ أخرى حدود **شركته** وقوالبها
  // وواتسابها — قراءاتٌ موجَّهة لها، والإرسال بمرجع نافذته (send-message موجَّه بالخادم 1af5be0). صفحة موظّفٍ كتابتها مقفلةٌ
  // من هنا ⇒ سببها ولا شيء.
  final key = sub.companyKey;
  final lock = MergedOps.writeLock(sub);
  if (lock != null) {
    showSheetSnack(context, lock, isError: true);
    return;
  }
  final phone = sub.displayPhone;
  // «على أيّ رقمٍ يُرسل» (المالك ٣٠ نوفمبر): رقمه و«الواتساب الثاني» — يُجلب بجانب فحص الجهاز؛ بلا رقمٍ بالشركة وله ثانٍ ⇒ إليه
  final targetsF = WaTargets.of(sub, phone);
  if (phone.isEmpty && (await targetsF).isEmpty) {
    if (context.mounted) showSheetSnack(context, 'conn_alerts.no_phone'.tr(), isError: true);
    return;
  }
  if (!context.mounted) return;

  // ── ١. لقطة طازجة ─────────────────────────────────────────────
  final ip = sub.ipAddress?.trim() ?? '';
  // مخبأ شركة الصفّ (كالكارت والشريط) — بلا مفتاح كما كان
  final hit = DeviceProbeApi.peek(username: sub.username, ip: ip, company: key);
  DeviceHealthSnapshot? snap = (hit != null && !hit.stale) ? hit.snap : null;
  if (snap == null) {
    snap = await _probeWithProgress(context, sub);
    if (!context.mounted) return;
  }
  if (snap == null) {
    showSheetSnack(context, 'conn_alerts.unreachable'.tr(), isError: true);
    return;
  }

  // ── ٢. الكشف ─────────────────────────────────────────────────
  // حدود شركة المشترك ([ConnectionAlertSettings.loadCompany]) — تعذّرها ⇒ لا تنبيه (لا حدود شركةٍ أخرى بدلها).
  final thresholds = key == null
      ? await ConnectionAlertSettings.ensureLoaded()
      : await ConnectionAlertSettings.loadCompany(key);
  if (!context.mounted) return;
  if (thresholds == null) {
    showSheetSnack(context, MergedOps.withCompany('conn_alerts.company_thresholds_failed'.tr(), key), isError: true);
    return;
  }
  // الزرّ والشريط لا يظهران أصلاً والميزة متوقّفة — هذا حارسٌ لمن ضغط
  // قبل أن يُطفئها مديرٌ آخر على الحساب نفسه.
  if (!thresholds.enabled) {
    showSheetSnack(context, MergedOps.withCompany('conn_alerts.disabled'.tr(), key), isError: true);
    return;
  }
  final problems = ConnectionAlerts.detect(snap, thresholds);
  if (problems.isEmpty) {
    showSheetSnack(context, 'conn_alerts.no_problem'.tr());
    return;
  }

  // ── ٣. الرسالة ───────────────────────────────────────────────
  // قوالب شركة المشترك (بلا مفتاح ⇒ المفتوحة صراحةً) — لا قوالب المفتوحة لمشترك غيرها
  // القالب من الخادم الآن: ما حفظه الوكيل هو ما يُرسل (٣٠ نوفمبر — [WhatsAppApi.loadTemplates])
  final templates = await MergedOps.run(sub, () => WhatsAppApi.loadTemplates(refresh: true));
  if (!context.mounted) return;
  WhatsTemplate? own(String type) {
    for (final t in templates ?? const <WhatsTemplate>[]) {
      if (t.templateType == type) return t;
    }
    return null;
  }

  // التفعيل في حدود المدير (`enabled`) لا في `is_active` القالب — فلا
  // نقرأ هذا هنا كي لا يحكم الميزةَ مفتاحان.
  final envelopeTpl = own(ConnectionAlertTemplates.envelopeType);
  final envelope = (envelopeTpl?.messageContent.trim().isNotEmpty ?? false)
      ? envelopeTpl!.messageContent
      : ConnectionAlertTemplates.defaultFor(
          ConnectionAlertTemplates.envelopeType);
  final lines = <String, String>{
    for (final type in ConnectionAlertTemplates.lineTypes)
      if (own(type) != null) type: own(type)!.messageContent,
  };
  final body = ConnectionAlerts.compose(
    envelope: envelope,
    lines: lines,
    problems: problems,
  );
  // {agent_code} يُملأ هنا: اليدويّ لا يمرّ بالخادم الذي يملؤه (وسيط البوّابة §10).
  // {package_name}: اسمها في «بوابة المشترك» إن كُتب، وإلّا اسم الساس (كرسائل الخادم).
  // {subscriber_name}: الاسم بالعربي أو اليوزر — اختيار الوكيل كالإرسال التلقائيّ (٥ نوفمبر)؛ كان اليوزر دائماً هنا والاسم هناك
  final named = body.replaceAll('{subscriber_name}',
      thresholds.subscriberName(name: sub.fullName, username: sub.username));
  // رمز وكيل شركة المشترك صراحةً (بلا مفتاح ⇒ المفتوحة) — لا رمز قسم «بوابة المشترك» الظاهر لشركةٍ أخرى (مراجعة 179)
  // «شكل المبالغ والتاريخ» (١٣ ديسمبر): بصيغتَي شركة المشترك قبل كلمة السرّ — المعاينة = ما يصل (والخادم لا يغيّره ثانيةً)
  final base = await MergedOps.run(
      sub,
      () async => MsgFormatStore.format(
          await PortalSettingsApi.fillAgentCode(
              WhatsAppApi.renderForSubscriber(named, sub, names: await WhatsAppApi.packageNamesFor(sub))),
          sub.companyKey));
  // {password}: المعاينة واليدويّ بالكلمة نفسها (بصلاحيّة المدير)؛ والتلقائيّ يرسل المتغيّر فيقرؤها الخادم لحظة الإرسال ولا تُخزَّن
  final message = await WhatsAppApi.fillPassword(base, sub);
  if (!context.mounted) return;

  // ── ٤. المعاينة ──────────────────────────────────────────────
  // العنوان يحمل السبب الدقيق («LAN غير مربوط» لا «خلل الكيبل») —
  // المشترك يقرأ سطراً عامّاً، والمدير يعرف ما وراءه. والعنوان بلغة
  // الواجهة، أمّا نصّ الرسالة تحته فعربيّ: يذهب للمشترك.
  final targets = await targetsF;
  if (!context.mounted) return;
  final choice = await showManualWaPreviewSheet(
    context,
    title: [
      'conn_alerts.alert_subscriber'.tr(),
      ...problems.map((p) => p.label),
    ].join(' · '),
    phone: targets.first.phone,
    messagePreview: message,
    targets: targets,
  );
  if (choice == null || !choice.confirmed || !context.mounted) return;
  // المختارون (رقمه و/أو الثاني — «الاثنين معاً» من البداية) بترتيب الورقة
  final phones = choice.sendTo(targets.first.phone);
  final labels = WaTargets.labelsOf(targets, phones);

  // ── ٥. الإرسال ───────────────────────────────────────────────
  if (choice.manualMode) {
    // النصّ كما عدّله الوكيل باليدويّ، وإلّا كما عاينه
    final ok = await openManualWaEach(
      context: context,
      phones: phones,
      message: choice.message ?? message,
      labels: labels,
      companyKey: sub.companyKey,
    );
    if (!context.mounted) return;
    showSheetSnack(
      context,
      ok ? 'conn_alerts.manual_open'.tr() : 'conn_alerts.manual_failed'.tr(),
      isError: !ok,
    );
    return;
  }
  // واتساب شركة المشترك بمرجع نافذته ([MergedOps.write]) — الوضع العاديّ كما كان؛ رقمان ⇒ لكلٍّ بلا سلسلة الخادم
  final result = await sendToEachTarget(
    phones,
    (to, chain) => MergedOps.write(
      sub,
      () => WhatsAppApi.sendMessage(
        to: to,
        message: base,
        intent: 'connection_alert',
        sas4Idx: sub.idx,
        forceChannel: 'whatsapp',
        contactsChain: chain,
      ),
    ),
    labels: labels,
  );
  if (!context.mounted) return;
  // اسم القناة من مفتاحه لا من `channelArabic`: تلك عربيّةٌ دائماً،
  // فتصير «Alert sent · via تلغرام» في الواجهة الإنجليزيّة.
  final sentMsg = switch (result.channel) {
    'telegram' => 'conn_alerts.sent_via_telegram'.tr(),
    'whatsapp' => 'conn_alerts.sent_via_whatsapp'.tr(),
    _ => 'conn_alerts.sent'.tr(),
  };
  showSheetSnack(
    context,
    result.ok
        // رقمان ⇒ نصّ النتيجة لكليهما («أُرسلت للرقمين» أو لمن تعذّرت)
        ? (phones.length > 1 ? (result.message ?? sentMsg) : sentMsg)
        : (result.message ?? 'conn_alerts.send_failed'.tr()),
    isError: !result.ok,
  );
}

/// فحصٌ لهذا المشترك وحده خلف نافذة انتظار لا تُغلق باليد: إغلاقها في
/// منتصف الفحص ثمّ `pop` بعده كان سيُغلق الشاشة التي تحتها.
Future<DeviceHealthSnapshot?> _probeWithProgress(
    BuildContext context, Subscriber sub) async {
  final nav = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    barrierColor: AppColors.scrim,
    builder: (_) => const _ProbingDialog(),
  );
  DeviceHealthSnapshot? snap;
  try {
    snap = await DeviceProbeApi.probe(
      fallbackIp: sub.ipAddress ?? '',
      subscriberUsername: sub.username,
      // «كل الشركات»: إعداد جهاز المشترك واعتماداته من شركته، ومخبؤها — بلا مفتاح كما كان
      company: sub.companyKey,
    );
    // القائمة والكارت يقرآن الكاش نفسه — نوقظهما على القراءة الجديدة.
    DeviceProbeBus.bump();
  } finally {
    nav.pop();
  }
  return snap;
}

class _ProbingDialog extends StatelessWidget {
  const _ProbingDialog();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: AppColors.surfaceSheet,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(R.xl),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: Sp.xl, vertical: Sp.xl),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.brand,
                ),
              ),
              const SizedBox(width: Sp.md),
              Flexible(
                child: Text(
                  'conn_alerts.probing'.tr(),
                  style: AppType.body(color: AppColors.textHi),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
