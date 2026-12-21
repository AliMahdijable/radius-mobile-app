import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/company_route.dart';
import '../api/subscribers_api.dart';
import '../api/whatsapp_api.dart';
import '../core/util/bidi.dart';
import '../core/util/format.dart';
import '../core/util/phone.dart';
import '../core/widgets/sheet_scaffold.dart';
import '../models/subscriber.dart';
import '../widgets/manual_wa_chip.dart';
import 'merged_mode.dart';
import 'msg_format_store.dart';
import 'wa_targets.dart';
import '../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// 2026-08-26: يفتح واتساب المدير الشخصي مع رسالة جاهزة عبر deep-link
/// `wa.me/{phone}?text={message}`. المدير يضغط "إرسال" بيده فتصير
/// الرسالة organic تماماً — بلا بصمة automation على جلسة السيرفر.
///
/// Fallback: لو تعذّر فتح تطبيق واتساب (غير مثبَّت / رفضته الـsystem)،
/// يفتح `https://wa.me/...` في المتصفّح → web.whatsapp.com. حسب اختيار
/// المستخدم في السؤال، هذا الـfallback الافتراضي.
///
/// [phone] أيّ صيغة: `07…` و`7…` و`00964…` و`+964 …` وأرقامٌ عربيّة ⇒ دوليّة بـ[waPhone] (٢١ نوفمبر — كان يُمرَّر كما هو،
/// فرقمٌ بلا مفتاح الدولة يفتح واتساب على «Couldn't look up phone number … missing a country code»).
/// [message] نصّ خام — نُشفّره URL-safe داخلياً.
///
/// يرجع true لو النظام قبل الـintent (لا يعني بالضرورة أن المدير أرسل).
///
/// «شكل المبالغ والتاريخ» (١٣ ديسمبر): النصّ بصيغتَي رسائل الوكيل قبل فتح واتسابه — ما يخرج من واتسابه لا يمرّ بالخادم الذي
/// يصوغ ما يرسله هو. [companyKey] شركة المشترك في «كل الشركات» (بلا مفتاح ⇒ المفتوحة). لم يختر ⇒ النصّ كما هو.
Future<bool> openManualWa({
  required String phone,
  required String message,
  BuildContext? context,
  String? companyKey,
}) async {
  final digits = waPhone(phone);
  if (digits.isEmpty) {
    _snack(context, tl('رقم هاتف غير صالح'));
    return false;
  }
  // الرقم وعملته بمسافةٍ لاصقة آخر شيء (بعد صيغة الوكيل) — لا تنزل «IQD» وحدها بسطرٍ جديد (٢١ ديسمبر، كالخادم).
  final encoded = Uri.encodeComponent(glueCurrency(await MsgFormatStore.format(message, companyKey)));
  // نجرّب whatsapp://send أوّلاً — يفتح التطبيق مباشرة إذا مثبَّت،
  // وإلا يفشل ونجرّب wa.me التي تفتح المتصفّح كـfallback.
  final appUri = Uri.parse('whatsapp://send?phone=$digits&text=$encoded');
  final webUri = Uri.parse('https://wa.me/$digits?text=$encoded');
  try {
    if (await canLaunchUrl(appUri)) {
      final ok = await launchUrl(appUri, mode: LaunchMode.externalApplication);
      if (ok) return true;
    }
  } catch (_) {
    // ننزل للـweb fallback
  }
  try {
    return await launchUrl(webUri, mode: LaunchMode.externalApplication);
  } catch (_) {
    if (context != null && context.mounted) {
      _snack(context, tl('تعذّر فتح واتساب'));
    }
    return false;
  }
}

/// «الرقمين معاً» باليدويّ (المالك ٣٠ نوفمبر): واتسابك يفتح محادثةً واحدة بالمرّة ⇒ الأوّل الآن، ولكلّ رقمٍ بعده نافذةٌ صغيرة تنتظر
/// رجوعك من واتسابك: «افتح واتسابي» عليه أو «إغلاق». يرجع true إن فُتح الأوّل (النظام قبله — لا يعني أنّه أُرسل).
Future<bool> openManualWaEach({
  required BuildContext context,
  required List<String> phones,
  required String message,
  List<String> labels = const [],
  String? companyKey,
}) async {
  if (phones.isEmpty) return false;
  final ok = await openManualWa(
      phone: phones.first, message: message, context: context.mounted ? context : null, companyKey: companyKey);
  if (!ok) return false;
  for (var i = 1; i < phones.length; i++) {
    if (!context.mounted) break;
    final label = i < labels.length && labels[i].isNotEmpty ? labels[i] : tl('الرقم الثاني');
    final prev = i - 1 < labels.length && labels[i - 1].isNotEmpty ? labels[i - 1] : tl('الرقم الأوّل');
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('wa-next-number'),
        title: Text(label),
        content: Text(tl('بعد إرسالها لـ{0} من واتسابك، افتحه الآن على {1}: {2}', [prev, label, iso(localPhone(phones[i]))])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tl('إغلاق'))),
          FilledButton(
            key: const ValueKey('wa-next-open'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tl('افتح واتسابي')),
          ),
        ],
      ),
    );
    if (go != true) break;
    final again = await openManualWa(
        phone: phones[i], message: message, context: context.mounted ? context : null, companyKey: companyKey);
    if (!again) break;
  }
  return ok;
}

void _snack(BuildContext? ctx, String msg) {
  if (ctx == null || !ctx.mounted) return;
  ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
    content: Text(msg, style: TextStyle(fontFamily: AppType.family)),
    behavior: SnackBarBehavior.floating,
  ));
}

/// 2026-08-26 (manual WA phase 2): يُستدعى من sheets العمليّات (تسديد/
/// تفعيل/تمديد) بعد نجاح العمليّة على backend مع wa_preview مليان.
/// يعرض modal بمحتوى الرسالة + chip auto/manual + زرّ إرسال ذكيّ:
///   - manual → openManualWa (whatsapp:// أو web.whatsapp.com)
///   - auto → WhatsAppApi.sendMessage (السيرفر يرسل)
///
/// [opTitle] يظهر في header الـsheet ("تأكيد التسديد" / "تأكيد التفعيل" / ...)
/// [sub] المشترك: رقمه يمرَّر لـsendMessage حتى channelRouter يعرف يوجّه لـTG لو مربوط، وشركته تحكم «إرسال تلقائي» —
/// الإرسال يخرج من واتساب الشركة المفتوحة وتلغرامها، فلمشترك شركةٍ أخرى في «كل الشركات» لا إرسال تلقائيّ (كان يُرسل رسالته
/// من رقم المفتوحة، أو لمشتركها الذي بالرقم نفسه على تلغرام — التحقّق الثاني من 179): «افتح واتسابي» وحده وسببه.
/// يُرجع true = المدير أرسل (بأيّ وضع). false = ألغى أو فشل.
///
/// «على أيّ رقمٍ يُرسل» (المالك ٣٠ نوفمبر): للمشترك «واتسابٌ ثانٍ» ⇒ يختار بينه وبين رقمه، والورقة تبدأ على ما اختاره الخادم
/// ([WaTargets.forPreview] — الثاني حين رقمه غائبٌ أو ليس على واتساب). النصّ نفسه للرقمين كما عاينه.
Future<bool> handleWaPreviewAfterOp({
  required BuildContext context,
  required WaPreview preview,
  required String opTitle,
  required Subscriber sub,
}) async {
  final blocked = await autoWaBlockedFor(sub);
  final targets = await WaTargets.forPreview(sub, preview.phone);
  // «شكل المبالغ والتاريخ» (١٣ ديسمبر): المعاينة بصيغتَي شركة المشترك — ما يُرى هو ما يصل (اليدويّ من واتساب الوكيل، والتلقائيّ
  // يصوغه الخادم بالصيغتين نفسيهما فلا يتغيّر ثانيةً)
  final message = await MsgFormatStore.format(preview.message, sub.companyKey);
  if (!context.mounted) return false;
  final choice = await showManualWaPreviewSheet(
    context,
    title: opTitle,
    phone: preview.phone,
    messagePreview: message,
    autoBlockedReason: blocked,
    targets: targets,
  );
  if (choice == null || !choice.confirmed) return false;
  if (!choice.manualMode && blocked != null) {
    // حارسٌ ثانٍ: لا يُرسل من واتساب المفتوحة لمشترك غيرها ولو وصل الاختيار تلقائيّاً
    if (context.mounted) showSheetSnack(context, blocked, isError: true);
    return false;
  }
  // المختارون (رقمه و/أو الثاني — «الاثنين معاً» من البداية)، والنصّ كما عدّله الوكيل باليدويّ
  final phones = choice.sendTo(preview.phone);
  final labels = WaTargets.labelsOf(targets, phones);

  if (choice.manualMode) {
    if (!context.mounted) return false;
    final ok = await openManualWaEach(
      context: context,
      phones: phones,
      message: choice.message ?? message,
      labels: labels,
      companyKey: sub.companyKey,
    );
    if (!ok && context.mounted) {
      showSheetSnack(context, tl('تعذّر فتح واتساب'), isError: true);
    }
    return ok;
  }

  // auto — نرسل من السيرفر بعد اختيار المدير (الجلسة المفتوحة صراحةً: صفّها وحده يصل هنا)؛ رقمان ⇒ لكلٍّ بلا سلسلة الخادم
  final r = await sendToEachTarget(
    phones,
    (to, chain) => CompanyRoute.runOpen(() => WhatsAppApi.sendMessage(
          to: to,
          message: message,
          intent: preview.intent,
          sas4Idx: sub.idx,
          contactsChain: chain,
        )),
    labels: labels,
  );
  if (!r.ok && context.mounted) {
    showSheetSnack(
      context,
      r.message ?? tl('فشل إرسال الواتساب'),
      isError: true,
    );
  }
  return r.ok;
}

/// «إرسال تلقائي» بعد عمليّةٍ على [sub] غير متاح؟ — السبب، أو null (متاح). يخرج من واتساب الشركة المفتوحة وتلغرامها، فلا يُرسل
/// لمشترك شركةٍ أخرى من «كل الشركات» (مفتاح صفّها ليس المفتوحة — ولو خرج المدير من الوضع والشيت مفتوح، أو لم تُعرف شركته).
Future<String?> autoWaBlockedFor(Subscriber sub) async {
  final key = sub.companyKey;
  if (key == null || await MergedMode.isOpenKey(key)) return null;
  final name = MergedMode.companyOf(key)?.name ?? '';
  final who = name.isEmpty ? '' : ' «$name»';
  return MergedMode.employeeSession
      ? tl('الإرسال التلقائيّ يخرج من واتساب صفحتك الحاليّة — لمشترك{0} افتح واتسابك، أو أرسله من صفحته', [who])
      : tl('الإرسال التلقائيّ يخرج من واتساب الشركة المفتوحة — لمشترك{0} افتح واتسابك، أو أرسله من شركته', [who]);
}
