import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';

import '../../../api/payment_voids_api.dart';
import '../../../core/util/ar_date.dart';
import '../../../core/util/format.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/util/server_time.dart';
import 'action_labels.dart' show employeeMoveLabel;
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// سطر موحَّد لعرض حركة في التقارير المالية + سجل النشاط.
/// يكشف: الـaction (badge ملوّن) + الوصف + المنفِّذ (موظف لو موجود)
/// + المبلغ (سالب/موجب) + الوقت.
/// وصف الحركة كما يُعرض (١٢ ديسمبر — المالك: «كلمه تعطيل المشترك بكل البرنامج معاكسها تشغيل لان جاي تربك الوكلاء كلمة تفعيل»):
/// صفوف «تشغيل المشترك» قبله كُتبت «تفعيل حساب المشترك …» ⇒ تُعرض «تشغيل حساب المشترك …» (الصفّ المخزَّن لا يُمسّ).
String shownDescription(String actionType, String description) =>
    actionType == 'SUBSCRIBER_ENABLE' && description.startsWith('تفعيل حساب')
        ? 'تشغيل حساب${description.substring('تفعيل حساب'.length)}'
        : description;

class ReportLogTile extends StatelessWidget {
  const ReportLogTile({
    super.key,
    required this.actionType,
    required this.description,
    this.amount = 0,
    this.adminUsername,
    this.employeeFullName,
    this.employeeUsername,
    this.subscriberFullName,
    this.subscriberUsername,
    this.targetName,
    required this.createdAt,
    this.balanceAfter,
    this.costLine,
    this.costLineWarn = false,
  });

  final String actionType;
  final String description;
  final num amount;
  final String? adminUsername;
  final String? employeeFullName;
  final String? employeeUsername;

  /// اسم المشترك بالعربي (firstname+lastname) — يُعرض بارزاً فوق الوصف
  /// مع username تحته. الـbackend يرجّعهم كـuser_firstname/user_lastname في
  /// finance/activities enrichment.
  final String? subscriberFullName;
  final String? subscriberUsername;
  final String? targetName;
  final String createdAt;

  /// الدين المتبقّي **بعد** هذه الحركة — موقَّعاً: سالبٌ = دَينٌ عليه.
  ///
  /// 🐛 طلب المستخدم ٢٠٢٦-٠٩-٠٤: «مفروض يظهر المتبقّي للدين أو رصيد في
  /// جميع التقارير».
  ///
  /// ⚠️ و`null` ليس صفراً: حركةٌ لا تمسّ الرصيد، أو سجلٌّ قديم بلا
  /// القيمة. يُخفى السطر حينها بدل أن يُعرض «الدين: 0» — وهو رقمٌ يكذب.
  final num? balanceAfter;

  /// سطر كلفة الباقة — التقرير الماليّ وحده، لمالك الحساب (٢٠٢٦-١٠-١٨). نصٌّ
  /// جاهز من المستدعي؛ `null` = لا سطر، فالشاشات الأخرى كما كانت.
  /// [costLineWarn]: كلفةٌ لم تُسجَّل بعد — بلون التنبيه.
  final String? costLine;
  final bool costLineWarn;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final meta = _actionMeta(actionType, description, amount: amount);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      )),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: meta.color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child: Icon(meta.icon, color: meta.color, size: 16),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: meta.color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(R.pill),
                      ),
                      child: Text(
                        meta.label,
                        style: AppType.microBold(color: meta.color),
                      ),
                    ),
                    const Spacer(),
                    if (amount != 0)
                      Text(
                        '$kCurrencyCode ${meta.debit ? '-' : ''}${formatIQD(amount.abs())}',
                        style: TextStyle(
                          // debit → أحمر (سالب)، عكسه → أخضر (موجب)؛ والمحايد (لا نقد فيه) بلون النصّ.
                          color: meta.neutral ? AppColors.textMid : (meta.debit ? AppColors.error : _kPositive),
                          fontSize: 12.5, height: 1.4,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                  ],
                ),
                // صف المشترك — الاسم العربي بارز + username مسند إليه.
                // يُخفى تماماً لو الحركة مو مربوطة بمشترك (منفّذها مدير عام
                // مثل صرفية أو إضافة موظف).
                if ((subscriberFullName != null &&
                        subscriberFullName!.isNotEmpty) ||
                    (subscriberUsername != null &&
                        subscriberUsername!.isNotEmpty)) ...[
                  const SizedBox(height: 4),
                  Builder(builder: (_) {
                    // مطلب المستخدم 2026-07-12: الاسم العربي يميّز عن
                    // اليوزر بلون واضح في الوضعين.
                    // • Light: أخضر برند غامق #2D5F47 على خلفية بيضاء.
                    // • Dark:  أخضر برند فاتح #4A8B6E على خلفية داكنة.
                    // اليوزر يبقى بلون textLow لتباين قوي معه.
                    final nameColor = AppColors.isDark
                        ? AppColors.brandLight
                        : AppColors.brand;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Icon(LucideIcons.user300, size: 11, color: nameColor),
                        const SizedBox(width: 4),
                        // ⚠️ `Expanded` للاسم و**بلا مرونة** للمعرّف.
                        //
                        // 🐛 كانا `Flexible` كلاهما بالوزن الافتراضيّ ١،
                        // فيقتسمان الفراغ مناصفةً — والفضفاض الذي يأخذ
                        // أقلّ **لا يُعيد** الباقي لأخيه. قِيس بالخطّ
                        // الحقيقيّ عند ٣٦٠: الاسم يُحدّ بـ١٢٢٫٥ نقطة
                        // بينما «عبد الرحمن جاسم محمد الجبوري» يحتاج
                        // ١٧٢٫٥، والمعرّف يشغل ٨٨٫٥ من نصفه فيضيع
                        // الباقي فارغاً. وعند ٣٢٠ يُقصّ حتّى «مصطفى باسم
                        // محمود» (١١٣٫١ في حدٍّ قدره ١٠٢٫٥).
                        //
                        // والمعرّف غير مرنٍ عمداً: هو **هويّة** يُنسخ
                        // ويُبحث بها، وقصُّه أسوأ من قصّ الاسم. وحدّه
                        // مقيس: أطول ما في القاعدة نحو ٨٨٫٥ نقطة من
                        // ٢٠٥ متاحة عند ٣٢٠ — فيبقى للاسم ١١٦٫٥، تكفي
                        // الأسماء الشائعة كلّها.
                        //
                        // خمس شاشات تقارير تستعمل هذا المكوّن.
                        Expanded(
                          child: Text(
                            subscriberFullName?.isNotEmpty == true
                                ? subscriberFullName!
                                : (subscriberUsername ?? ''),
                            style: TextStyle(
                              color: nameColor,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              height: 1.15,
                              letterSpacing: -0.1,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (subscriberFullName?.isNotEmpty == true &&
                            subscriberUsername?.isNotEmpty == true) ...[
                          const SizedBox(width: 6),
                          Text(
                            subscriberUsername!,
                            style: AppType.muted().copyWith(
                              fontSize: 10.5,
                              height: 1.2,
                              color: AppColors.textLow,
                              fontWeight: FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    );
                  }),
                ],
                const SizedBox(height: 3),
                Text(
                  // وسم الإلغاء الداخليّ (ملاحظة دفتر ايرث لنك) لا يُعرض
                  description.isNotEmpty ? PaymentVoidsApi.cleanNote(shownDescription(actionType, description)) : (targetName ?? '—'),
                  style: AppType.muted(color: AppColors.textMid)
                      .copyWith(fontSize: 11.5, height: 1.3),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                // ── الدين المتبقّي بعد الحركة ──────────────────
                //
                // في المكوّن المشترك عمداً: خمس شاشات تقارير تستعمله
                // (كشف حساب · سجلّ نشاط · ماليّ · تفعيلات · ديون
                // المدراء). وضعُه هنا يجعله يظهر فيها جميعاً بسطرٍ
                // واحد بدل خمسة تنحرف عن بعضها.
                if (balanceAfter != null) ...[
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(
                        balanceAfter! < 0
                            ? LucideIcons.trendingDown300
                            : (balanceAfter! > 0
                                ? LucideIcons.trendingUp300
                                : LucideIcons.check300),
                        size: 10,
                        color: balanceAfter! < 0
                            ? AppColors.error
                            : (balanceAfter! > 0
                                ? AppColors.success
                                : AppColors.textMid),
                      ),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          balanceAfter == 0
                              ? tl('لا دين بعدها')
                              : (balanceAfter! < 0
                                  ? tl('الدين بعدها: '
                                      '{0} {1}', [kCurrencyCode, formatIQD(balanceAfter!.abs().round())])
                                  : tl('رصيد دائن: '
                                      '{0} {1}', [kCurrencyCode, formatIQD(balanceAfter!.round())])),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.muted().copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: balanceAfter! < 0
                                ? AppColors.error
                                : (balanceAfter! > 0
                                    ? AppColors.success
                                    : AppColors.textMid),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                // ── كلفة الباقة (للمالك، التقرير الماليّ) — نمط سطر الدين ──
                if (costLine != null) ...[
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(
                        LucideIcons.package300,
                        size: 10,
                        color:
                            costLineWarn ? AppColors.warning : AppColors.textMid,
                      ),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          costLine!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.muted().copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: costLineWarn
                                ? AppColors.warning
                                : AppColors.textMid,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 2),
                Row(
                  children: [
                    Icon(LucideIcons.clock300, size: 10, color: AppColors.textLow),
                    const SizedBox(width: 3),
                    Text(
                      _formatDate(createdAt),
                      style:
                          AppType.muted().copyWith(fontSize: 10.5, height: 1.2),
                    ),
                    if (employeeFullName != null &&
                        employeeFullName!.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Icon(LucideIcons.userCheck300,
                          size: 10, color: AppColors.brand),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          employeeFullName!,
                          style: AppType.muted().copyWith(
                              fontSize: 10.5,
                              color: AppColors.brand,
                              fontWeight: FontWeight.w700),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// تنسيق تاريخ ISO إلى "YYYY-MM-DD HH:MM" — مختصر.
  ///
  /// ⚠️ كان هنا `.add(const Duration(hours: 3))` — ترقيعٌ يدويّ يفترض
  /// أنّ القارئ في بغداد دائماً. صحيحٌ في العراق، لكنّه يكسر أيّ جهازٍ
  /// بمنطقةٍ أخرى، ويُخفي أنّ المشكلة عامّة: ٣٠ موضعاً في التطبيق يقرأ
  /// توقيتاً بلا تمييز اصطلاحَي الخادم (قاعدتنا UTC · الساس بغداد).
  ///
  /// `parseServerUtc` تسم النصّ Z ثمّ تُحوّل لتوقيت الجهاز — فتُعطي
  /// النتيجة نفسها في بغداد، والصحيحة في غيرها.
  String _formatDate(String iso) {
    try {
      final dt = parseServerUtc(iso);
      if (dt == null) return iso;
      final h = dt.hour.toString().padLeft(2, '0');
      final mi = dt.minute.toString().padLeft(2, '0');
      // «2026/10/23 · 18:05» — أرقامٌ لا اسم شهر (المالك ١٦ نوفمبر).
      return '${iqDateOf(dt)} · $h:$mi';
    } catch (_) {
      return iso;
    }
  }
}

/// خصائص العرض حسب نوع العملية. نفس الـmapping في
/// client-v2/src/pages/reports/_shared.tsx mapActionType.
class _ActionMeta {
  const _ActionMeta(this.label, this.icon, this.color, {this.debit = false, this.neutral = false});
  final String label;
  final IconData icon;
  final Color color;
  final bool debit;

  /// مبلغٌ بلا نقد (مكافأة أو خصم يدخلان كشف الراتب): يُكتب بلون النصّ لا أخضر ولا أحمر.
  final bool neutral;
}

/// ألوان اتفاقية:
///   • أخضر (0xFF14B8A6) = موجب (تفعيل نقدي، تمديد نقدي، تسديد دين)
///   • أحمر (AppColors.error) = سالب (تفعيل غير نقدي، إضافة دين، صرفية)
/// المستخدم صرّح 2026-07-10 بالقاعدة.
final Color _kPositive = AppColors.success;

/// نقدي أم غير نقدي حسب وصف الحركة.
/// وصف مثال: "تفعيل المشترك | ... | نقدي" أو "... | غير نقدي".
bool _isNonCash(String desc) => desc.contains('غير نقدي');
bool _isCash(String desc) =>
    desc.contains('نقدي') && !desc.contains('غير نقدي');

/// «إضافة رصيد» (١٧ نوفمبر — المالك: «الحركه جاي تطلع اضافة دين وليس اضافة رصيد»): سطر BALANCE_ADD بمبلغٍ سالب (أو DEBT_PAY من كشف
/// دفتر ايرث لنك) ووصفه «إضافة رصيد …» — رصيدٌ للمشترك لا دين. المقدّم نقداً موجبٌ أخضر (نقدٌ داخل)؛ التعويض وما قبل ١٧ نوفمبر
/// بلا نوع محايدان (لا نقد). null لغيره.
_ActionMeta? _creditMeta(String at, String desc) {
  if ((at != 'BALANCE_ADD' && at != 'DEBT_PAY') || !desc.trimLeft().startsWith('إضافة رصيد')) return null;
  if (desc.contains('(تعويض)')) {
    return _ActionMeta(tl('إضافة رصيد (تعويض)'), LucideIcons.coins300, AppColors.textMid, neutral: true);
  }
  if (desc.contains('(مقدّم نقداً)')) return _ActionMeta(tl('إضافة رصيد'), LucideIcons.coins300, _kPositive);
  return _ActionMeta(tl('إضافة رصيد'), LucideIcons.coins300, AppColors.textMid, neutral: true);
}

_ActionMeta _actionMeta(String at, String desc, {num amount = 0}) {
  final credit = _creditMeta(at, desc);
  if (credit != null) return credit;
  switch (at) {
    case 'SUBSCRIBER_ACTIVATE':
      // مُزامَنٌ من الساس (صفحة الساس أو تطبيقٌ آخر): لا نقد ولا دين عندنا —
      // لونٌ محايد ولابلٌ بمصدره.
      if (desc.contains('من الساس')) {
        return _ActionMeta(tl('تفعيل (من الساس)'), LucideIcons.zap300, AppColors.textMid);
      }
      // نقدي = موجب أخضر، غير نقدي = سالب أحمر، مجهول = افتراضي.
      if (_isNonCash(desc)) {
        return _ActionMeta(tl('تفعيل'), LucideIcons.zap300, AppColors.error,
            debit: true);
      }
      if (_isCash(desc)) {
        return _ActionMeta(tl('تفعيل'), LucideIcons.zap300, _kPositive);
      }
      return _ActionMeta(tl('تفعيل'), LucideIcons.zap300, _kPositive);
    case 'SUBSCRIBER_EXTEND':
      // نفس منطق التفعيل — نقدي أخضر، غير نقدي أحمر.
      if (_isNonCash(desc)) {
        return _ActionMeta(tl('تمديد'), LucideIcons.repeat300, AppColors.error,
            debit: true);
      }
      return _ActionMeta(tl('تمديد'), LucideIcons.repeat300, _kPositive);
    case 'SUBSCRIBER_ADD':
      // لو الوصف تفعيل نتعامل معه مثل SUBSCRIBER_ACTIVATE.
      if (desc.contains('تفعيل')) {
        if (_isNonCash(desc)) {
          return _ActionMeta(tl('تفعيل'), LucideIcons.zap300, AppColors.error,
              debit: true);
        }
        return _ActionMeta(tl('تفعيل'), LucideIcons.zap300, _kPositive);
      }
      return _ActionMeta(tl('إضافة مشترك'), LucideIcons.userPlus300, _kPositive);
    case 'SUBSCRIBER_EDIT':
      // 2026-08-26: تعديل موقع GPS يستعمل نفس النوع لكن الأيقونة
      // والتسمية تعكس العملية الفعليّة من الوصف.
      if (desc.contains('موقع GPS')) {
        final isClear = desc.contains('حذف موقع');
        return _ActionMeta(
          isClear ? tl('حذف موقع') : tl('إضافة موقع'),
          LucideIcons.mapPin300,
          AppColors.success,
        );
      }
      return _ActionMeta(
          tl('تعديل مشترك'), LucideIcons.pencil300, AppColors.brandAccent);
    case 'SUBSCRIBER_DELETE':
      return _ActionMeta(tl('حذف مشترك'), LucideIcons.trash2300, AppColors.error,
          debit: false);
    case 'SUBSCRIBER_ENABLE':
      return _ActionMeta(tl('تشغيل'), LucideIcons.circleCheck300, AppColors.success);
    case 'SUBSCRIBER_DISABLE':
      return _ActionMeta(tl('تعطيل'), LucideIcons.ban300, AppColors.warning);
    case 'SUBSCRIBER_DISCONNECT':
      // فصل جلسة المشترك من الشبكة — مو مالي، فحيادي رمادي.
      return _ActionMeta(tl('فصل المستخدم'), LucideIcons.power300, AppColors.textMid);
    case 'BALANCE_ADD':
      // «إلغاء إضافة دين/رصيد» (١٧ نوفمبر — server/opVoids.js): السطر المقابل باسمه — إلغاء الدين يُنقص الدين (موجبٌ أخضر)،
      // وإلغاء الرصيد يُنقص رصيده (سالبٌ أحمر).
      if (desc.startsWith('إلغاء إضافة رصيد')) {
        return _ActionMeta(tl('إلغاء إضافة رصيد'), LucideIcons.undo2300, AppColors.error, debit: true);
      }
      if (desc.startsWith('إلغاء إضافة دين')) {
        return _ActionMeta(tl('إلغاء إضافة دين'), LucideIcons.undo2300, _kPositive);
      }
      // إلغاء بيعٍ على الدين: السطر نفسه بمبلغٍ سالب يُنقص الدين — موجبٌ أخضر.
      if (desc.startsWith('إلغاء بيع')) {
        return _ActionMeta(tl('إنقاص دين (إلغاء بيع)'), LucideIcons.undo2300, _kPositive);
      }
      // «تصحيح الدفع» في كشف دفتر ايرث لنك (١٠ ديسمبر): نقد تفعيلٍ صار ديناً — «إضافة دين» بمبلغها ووصفها «تصحيح دفع تفعيل…».
      if (desc.startsWith('تصحيح دفع')) {
        return _ActionMeta(tl('تصحيح الدفع'), LucideIcons.pencilLine300, AppColors.error, debit: true);
      }
      // «إلغاء تسديد» في كشف دفتر ايرث لنك (١١ نوفمبر): حركة الإرجاع تُعرض «إضافة دين» بمبلغها ووصفها يبدأ باسمها.
      if (desc.startsWith('إلغاء تسديد')) {
        return _ActionMeta(tl('إلغاء تسديد'), LucideIcons.undo2300, AppColors.error,
            debit: true);
      }
      // «إلغاء تسديد» بالربط (١١ نوفمبر): الدين كان أُعيد يدويّاً بإضافة دين — سطر تسويته بمبلغٍ سالب يُسقط تلك الإضافة من
      // «ديون جديدة» (دين المشترك نفسه لم يتغيّر).
      if (desc.startsWith('تسوية إلغاء تسديد')) {
        return _ActionMeta(tl('تسوية إلغاء تسديد'), LucideIcons.undo2300, AppColors.textMid);
      }
      // إضافة دين = سالب أحمر (مبلغ يزيد على المشترك، خسارة للمدير).
      return _ActionMeta(tl('إضافة دين'), LucideIcons.plus300, AppColors.error,
          debit: true);
    case 'BALANCE_DEDUCT':
    case 'DEBT_PAY':
      // «إلغاء إضافة دين» من كشف دفتر ايرث لنك (حركةٌ موجبة تُنقص الدين — ١٧ نوفمبر).
      if (desc.startsWith('إلغاء إضافة دين')) {
        return _ActionMeta(tl('إلغاء إضافة دين'), LucideIcons.undo2300, _kPositive);
      }
      // «تصحيح الدفع» (١٠ ديسمبر — server/payFixes.js): تسديدٌ سالب بمسار الإلغاء ووصفه «تصحيح دفع تفعيل…» — نقد تفعيلٍ صار ديناً
      // وخرج من الصندوق. باسمه لا «إلغاء تسديد»، سالبٌ أحمر.
      if (desc.startsWith('تصحيح دفع')) {
        return _ActionMeta(tl('تصحيح الدفع'), LucideIcons.pencilLine300, AppColors.error, debit: true);
      }
      // «إلغاء تسديد» (١١ نوفمبر): تسديدٌ بمبلغٍ سالب — رجع دينه وخرج مبلغه من الصندوق. سالبٌ أحمر.
      if (amount < 0 || desc.startsWith('إلغاء تسديد')) {
        return _ActionMeta(tl('إلغاء تسديد'), LucideIcons.undo2300, AppColors.error,
            debit: true);
      }
      // BALANCE_DEDUCT + description "تسديد دين …" = تسديد دين فعلياً
      // (مطابق web _shared.tsx:520-522). لون موجب أخضر.
      return _ActionMeta(tl('تسديد دين'), LucideIcons.banknote300, _kPositive);
    case 'PAYMENT_ADD':
      return _ActionMeta(tl('دفعة'), LucideIcons.banknote300, AppColors.success);
    case 'EXPENSE_ADD':
    case 'ADMIN_EXPENSE':
      // ADMIN_EXPENSE من backend /api/reports/finance (صف صناعي).
      // EXPENSE_ADD من ExpensesApi في Activity Log. نفس المعنى، نفس التصميم.
      return _ActionMeta(tl('مصروف'), LucideIcons.receipt300, AppColors.error,
          debit: true);
    // قسم «المبيعات»: بيع موادٍّ نقداً (داخل) وإلغاؤه (إرجاع المبلغ — خارج).
    case 'SALE':
      return _ActionMeta(tl('بيع مواد'), LucideIcons.shoppingCart300, _kPositive);
    case 'SALE_VOID':
      return _ActionMeta(tl('إلغاء بيع'), LucideIcons.undo2300, AppColors.error,
          debit: true);
    // خسارة مواد (تالف، عطلان شُطب، إرجاعٌ للمورّد) تُطرح من الربح؛ وإلغاؤها (أو إرجاعٌ بأكثر من قيمته)
    // بالسالب يُرجعها — الإشارة من المبلغ نفسه.
    case 'GOODS_LOSS':
      final undo = desc.startsWith('إلغاء خسارة');
      return _ActionMeta(undo ? tl('إلغاء خسارة مواد') : tl('خسارة مواد'),
          undo ? LucideIcons.undo2300 : LucideIcons.packageX300,
          amount > 0 ? AppColors.error : _kPositive,
          debit: amount > 0);
    // «حركات الموظف» (١٣ نوفمبر — سطرٌ يحقنه الخادم بالتقرير الماليّ، ووصفه يبدأ بنوعه): سلفة/قرض/سحب نقدٌ خرج،
    // تسديدٌ دخل؛ المكافأة والخصم لا نقد فيهما (يدخلان كشف راتبه).
    case 'EMPLOYEE_MOVE':
      final label = employeeMoveLabel(desc);
      if (desc.startsWith('تسديد')) return _ActionMeta(label, LucideIcons.handCoins300, _kPositive);
      if (desc.startsWith('مكافأة') || desc.startsWith('خصم')) {
        return _ActionMeta(label, LucideIcons.handCoins300, AppColors.textMid, neutral: true);
      }
      return _ActionMeta(label, LucideIcons.handCoins300, AppColors.error, debit: true);
    case 'EXPENSE_EDIT':
      return _ActionMeta(tl('تعديل مصروف'), LucideIcons.receipt300, AppColors.error);
    case 'EXPENSE_DELETE':
      return _ActionMeta(tl('حذف مصروف'), LucideIcons.receipt300, AppColors.error);
    // 2026-10-02: «تسوية الحساب» وتدقيق عرض بيانات دخول الأجهزة.
    case 'ACCOUNT_SETTLE':
      return _ActionMeta(
          tl('تسوية حساب'), LucideIcons.handCoins300, AppColors.brandAccent);
    case 'ACCOUNT_SETTLE_VOID':
      return _ActionMeta(tl('إلغاء تسوية'), LucideIcons.rotateCcw300, AppColors.error);
    case 'ACCOUNT_OPEN':
      return _ActionMeta(tl('بداية الحساب'), LucideIcons.play300, AppColors.brandAccent);
    case 'DEVICE_CREDENTIALS_VIEW':
      return _ActionMeta(
          tl('عرض بيانات دخول جهاز'), LucideIcons.keyRound300, AppColors.textMid);
    case 'MANAGER_ADD':
      return _ActionMeta(
          tl('إضافة مدير'), LucideIcons.userPlus300, AppColors.brandAccent);
    case 'MANAGER_EDIT':
      return _ActionMeta(
          tl('تعديل مدير'), LucideIcons.pencil300, AppColors.brandAccent);
    case 'MANAGER_DELETE':
      return _ActionMeta(tl('حذف مدير'), LucideIcons.trash2300, AppColors.error);
    case 'ADMIN_ADD':
      return _ActionMeta(
          tl('إضافة موظف'), LucideIcons.userPlus300, AppColors.brandAccent);
    case 'ADMIN_EDIT':
      return _ActionMeta(
          tl('تعديل موظف'), LucideIcons.pencil300, AppColors.brandAccent);
    case 'ADMIN_DELETE':
      return _ActionMeta(tl('حذف موظف'), LucideIcons.trash2300, AppColors.error);
    case 'PACKAGE_EDIT':
      return _ActionMeta(
          tl('تعديل باقة'), LucideIcons.package300, AppColors.brandAccent);
    case 'DISCOUNT_SET':
      return _ActionMeta(tl('تطبيق خصم'), LucideIcons.tag300, AppColors.success);
    case 'DISCOUNT_REMOVE':
      return _ActionMeta(tl('إزالة خصم'), LucideIcons.tag300, AppColors.warning);
    case 'WHATSAPP_SEND_MESSAGE':
      return _ActionMeta(
          tl('إرسال واتساب'), ChannelIcons.whatsapp, AppColors.channelWhatsApp);
    case 'WHATSAPP_CONNECT':
      return _ActionMeta(
          tl('اتصال واتساب'), ChannelIcons.whatsapp, AppColors.channelWhatsApp);
    case 'WHATSAPP_DISCONNECT':
      return _ActionMeta(
          tl('فصل واتساب'), ChannelIcons.whatsapp, AppColors.warning);
    case 'WHATSAPP_TEMPLATE_SAVE':
      return _ActionMeta(
          tl('حفظ قالب WA'), LucideIcons.fileText300, AppColors.channelWhatsApp);
    case 'WHATSAPP_TEMPLATE_DELETE':
      return _ActionMeta(
          tl('حذف قالب WA'), LucideIcons.fileText300, AppColors.warning);
    case 'PRINT_RECEIPT':
      return _ActionMeta(
          tl('طباعة وصل'), LucideIcons.printer300, AppColors.brandAccent);
    case 'PRINT_TEMPLATE_SAVE':
      return _ActionMeta(
          tl('حفظ قالب طباعة'), LucideIcons.fileText300, AppColors.brandAccent);
    case 'LOGIN':
      return _ActionMeta(
          tl('تسجيل دخول'), LucideIcons.circleCheck300, AppColors.success);
    case 'LOGOUT':
      return _ActionMeta(tl('تسجيل خروج'), LucideIcons.power300, AppColors.warning);
    case 'LOGIN_FAILED':
      return _ActionMeta(tl('فشل دخول'), LucideIcons.alertCircle300, AppColors.error);
    case 'EXPIRY_NOTIFICATION':
      return _ActionMeta(
          tl('إشعار انتهاء'), LucideIcons.bellRing300, AppColors.warning);
    case 'SYSTEM_ERROR':
      return _ActionMeta(tl('خطأ'), LucideIcons.alertTriangle300, AppColors.error);
    default:
      return _ActionMeta(at, LucideIcons.activity300, AppColors.textMid);
  }
}
