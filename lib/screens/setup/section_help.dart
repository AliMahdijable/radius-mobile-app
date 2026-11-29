import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'setup_guide.dart';

/// «شرح الأقسام» (٢٩ نوفمبر — المالك: «نسوي fq بالتطبيق بي الاقسام وشرح فديو عن كل قسم»، ثمّ «كملي كل النماذج مع الشرح»).
///
/// علامة «؟» صغيرة جنب اسم القسم (لا مربّع رأسٍ جديد) تفتح ورقة القسم: فيديو قصير، ثمّ ٦ أسئلةٍ شائعة تنفتح بالنقر، ثمّ «اسأل
/// المساعد». نقطة «جديد» على العلامة حتى أوّل فتح. والكلّ مجموعٌ في «الإعدادات» ⇒ «جهّز حسابك وشرح الأقسام».
///
/// ⚠️ نموذجٌ للموافقة: المحتوى هنا افتراضيّ — بعد الموافقة يأتي من لوحة المالك (يعدّله بلا تحديث للتطبيق)، والفيديو رابطٌ منها.
enum HelpSection { home, subscribers, devices, comms, reports, employees, settings }

@immutable
class HelpQa {
  const HelpQa(this.q, this.a);
  final String q;
  final String a;
}

@immutable
class HelpSectionInfo {
  const HelpSectionInfo({
    required this.title,
    required this.icon,
    required this.tone,
    required this.video,
    required this.duration,
    required this.faq,
  });
  final String title;
  final IconData icon;
  final AppTone tone;

  /// عنوان الفيديو على صورته.
  final String video;
  final String duration;
  final List<HelpQa> faq;
}

const Map<HelpSection, HelpSectionInfo> kHelpSections = {
  HelpSection.home: HelpSectionInfo(
    title: 'الرئيسية',
    icon: LucideIcons.house,
    tone: AppTone.brand,
    video: 'الرئيسية بدقيقة: شنو يعني كل رقم ووين تدوس',
    duration: '1:10',
    faq: [
      HelpQa('شنو تعني الأرقام اللي بالدائرة؟',
          'مشتركينك حسب حالتهم: نشط، متصل الآن، غير متصل، منتهي، قربوا الانتهاء، بدون نت. دوس على أي رقم وتنفتح قائمتهم.'),
      HelpQa('وين أشوف رصيدي وديون مشتركيني؟', 'كارت «الرصيد» يبيّن رصيد صفحتك، وكارت «المدينون» مجموع ديون مشتركينك وعددهم.'),
      HelpQa('شنو «الإيرادات»؟', 'مجموع اللي دخل من التفعيلات والتسديدات. بدّل بين «يومي» و«أسبوعي» و«شهري».'),
      HelpQa('وين ألقى آخر العمليات؟', '«آخر النشاطات» بأسفل الرئيسية، و«عرض الكل» يفتح السجل كامل.'),
      HelpQa('شنو حبّة «واتساب متصل» فوق؟', 'حالة واتساب صفحتك. إذا صارت «منفصل» دوس عليها وأعد الربط، حتى ترجع رسائل المشتركين.'),
      HelpQa('عندي أكثر من صفحة، شلون أبدّل؟', 'دوس على سطر الشركة تحت اسمك (السهم ⌄) واختار الصفحة.'),
    ],
  ),
  HelpSection.subscribers: HelpSectionInfo(
    title: 'المشتركون',
    icon: LucideIcons.users,
    tone: AppTone.info,
    video: 'التفعيل والتسديد والتذكير — من صفحة المشترك',
    duration: '1:20',
    faq: [
      HelpQa('شلون أفعّل أو أمدّد لمشترك؟', 'افتح المشترك، ودوس «تفعيل» أو «تمديد». اختار الباقة وطريقة الدفع: نقد أو دين أو جزئي، وأكّد.'),
      HelpQa('شلون أسجّل دين أو تسديد؟', 'من صفحة المشترك: «إضافة دين» أو «تسديد». يطلع الوصل، ويوصله إشعار إذا قناة الرسائل مربوطة.'),
      HelpQa('شلون ألقى المنتهين أو اللي قربوا ينتهون؟', 'من الفلاتر فوق القائمة: «منتهي»، «قربوا الانتهاء»، «المدينون»… وتكدر تبحث بالاسم أو اليوزر.'),
      HelpQa('شلون أذكّر مشترك بدينه؟', 'من صفحة المشترك دوس «تذكير»، وتوصله رسالة الدين بقناته: واتساب أو تلغرام أو التطبيق.'),
      HelpQa('شلون أغيّر باقة مشترك؟', '«تغيير الباقة»: «حالاً» تبدأ هسه، أو «عند الانتهاء» تبدأ ويّا التجديد الجاي.'),
      HelpQa('شنو «معلومات الجهاز»؟', 'تقرا جهاز المشترك (النانو أو الراوتر الضوئي): الإشارة والكيبل… لمّا تطبيقك على الشبكة أو بـ«وضع VPN».'),
    ],
  ),
  HelpSection.devices: HelpSectionInfo(
    title: 'الأجهزة',
    icon: LucideIcons.router,
    tone: AppTone.brand,
    video: 'أضف أجهزتك وخلّي الإشعار يوصلك إذا انقطع جهاز',
    duration: '1:30',
    faq: [
      HelpQa('شلون أضيف جهاز؟', 'من «الأجهزة» دوس «+»، اختار نوعه (مايكروتك، يوبيكويتي، أولت…) واكتب عنوانه وبيانات دخوله.'),
      HelpQa('ليش جهازي يطلع «لا يستجيب»؟', 'التطبيق يقرأ الأجهزة من شبكتك. إذا انت برّا الشبكة شغّل «وضع VPN»، وإذا بعده ما يستجيب فالجهاز منقطع فعلاً.'),
      HelpQa('شلون يوصلني إشعار إذا انقطع جهاز؟',
          '«تنبيهات أجهزتي» (الصفّارة بقسم الأجهزة): يوصلك «انقطع» و«رجع»، وتنبيه الحرارة والمعالج والفولتية والإشارة.'),
      HelpQa('شنو «وضع VPN»؟', 'تقرا أجهزتك وانت برّا الشبكة، عن طريق VPN صفحتك.'),
      HelpQa('أكدر أرتّب الأجهزة؟', 'نعم، بالمناطق، وتبدّل العرض بين «قائمة» و«بطاقات كبيرة» و«جدول».'),
      HelpQa('شنو «الفحص الشامل»؟', 'يفحص كل أجهزتك مرّة وحدة، ويطلّعلك اللي بيها مشكلة: إشارة ضعيفة أو حرارة أو انقطاع.'),
    ],
  ),
  HelpSection.comms: HelpSectionInfo(
    title: 'واتساب وتلغرام',
    icon: LucideIcons.messagesSquare,
    tone: AppTone.success,
    video: 'اربط قناتك وفعّل الرسائل التلقائية بدقيقة',
    duration: '1:40',
    faq: [
      HelpQa('شلون أربط واتساب؟', '«قوائم أخرى» ثمّ «واتساب وتلغرام» ثمّ «ربط واتساب»، وامسح الرمز من تلفونك: واتساب ثمّ «الأجهزة المرتبطة».'),
      HelpQa('ما أريد واتساب، أكدر أستعمل تلغرام بس؟', 'نعم. اربط تلغرام (بوتك أو «حسابي»)، والمشتركين يربطون من رابطك، ورسائلهم تروح تلغرام.'),
      HelpQa('شنو «الرسائل التلقائية»؟', 'رسائل تطلع وحدها كل يوم بالوقت اللي تختاره: قرب الانتهاء، انتهى الاشتراك، تذكير الدين…'),
      HelpQa('شلون أرسل تبليغ لكل المشتركين؟', '«التبليغات»: اختار لمن (الكل، المنتهين، المدينين…) والقناة: «تلقائي» أو واتساب أو تلغرام أو التطبيق.'),
      HelpQa('شلون أعدّل نص الرسالة؟', '«القوالب»: عدّل النص، وتكدر تضيف اسم المشترك وتاريخ انتهائه ودينه.'),
      HelpQa('مشترك ما يريد رسائل؟', 'ضيفه بـ«المستثنون من الرسائل»، وما توصله التذكيرات ولا التبليغات.'),
    ],
  ),
  HelpSection.reports: HelpSectionInfo(
    title: 'التقارير',
    icon: LucideIcons.chartColumn,
    tone: AppTone.warning,
    video: 'اعرف ربحك الحقيقي من التقارير المالية',
    duration: '1:30',
    faq: [
      HelpQa('شنو أول تقرير أشوفه؟', '«التقارير المالية»: المبيعات والمحصّل والديون الجديدة والمسدّدة وصافي الربح، لأي فترة تختارها.'),
      HelpQa('ليش صافي الربح مو مضبوط؟', 'حدّد أسعار البيع من «تسعير الباقات»، وسجّل مصاريفك من «المصاريف».'),
      HelpQa('أكدر أشوف عمليات موظّف وحده؟', 'نعم، اختار الموظّف (أو أكثر من موظّف) من الفلاتر فوق التقرير.'),
      HelpQa('شنو «تقارير الأرصدة»؟', 'تسجّل كل شحن لرصيدك، وتشوف شكد رجع منه (المحصَّل) وشكد باقي (المتبقّي) وربحك.'),
      HelpQa('شلون أطلّع التقرير PDF أو Excel؟', 'من زر التصدير فوق التقرير، ويطلع كامل حسب الفلاتر اللي اخترتها.'),
      HelpQa('وين أشوف سجل كل العمليات؟', '«سجل النشاط» بالتقارير: كل تفعيل وتسديد ودين، منو سوّاه ومتى.'),
    ],
  ),
  HelpSection.employees: HelpSectionInfo(
    title: 'الموظفون',
    icon: LucideIcons.userCog,
    tone: AppTone.info,
    video: 'أضف موظّفك وحدّد شنو يشوف ويسوّي',
    duration: '1:20',
    faq: [
      HelpQa('شلون أضيف موظّف؟', '«قوائم أخرى» ثمّ «الموظفون» ثمّ إضافة موظّف: اسم مستخدم وكلمة مرور، ويدخل بنفس التطبيق.'),
      HelpQa('شلون أحدّد شنو يشوف ويسوّي؟', 'من صلاحياته: فعّل الأقسام اللي يحتاجها. اللي ما فعّلته يبيّن عنده مقفل.'),
      HelpQa('أكدر أحدّد سقف لفلوس الموظّف؟', 'نعم، «حدود الموظّف»: سقف للنقد والديون، وبعدها «تسوية مع الموظّف».'),
      HelpQa('وين أشوف شنو سوّى الموظّف؟', 'بالتقارير اختار الموظّف من الفلاتر، و«المتّصل الآن» يبيّن منو داخل هسه.'),
      HelpQa('وين أسجّل سلفة أو راتب الموظّف؟', '«حركات الموظّف»: سلفة، قرض، مكافأة، خصم، والراتب وكشفه.'),
      HelpQa('الموظّف يدخل من تلفونه؟', 'نعم، بنفس تطبيق MyServices Pro، باسم مستخدمه وكلمة مروره.'),
    ],
  ),
  HelpSection.settings: HelpSectionInfo(
    title: 'الإعدادات',
    icon: LucideIcons.settings,
    tone: AppTone.neutral,
    video: 'الطباعة والمظهر وبيانات أجهزة المشتركين',
    duration: '1:00',
    faq: [
      HelpQa('وين أغيّر شكل التطبيق أو حجم الكتابة؟', '«المظهر» (فاتح أو داكن) و«حجم العرض».'),
      HelpQa('شلون أطبع الوصل؟', '«طابعة الوصولات» (حراري أو A4)، و«قوالب الطباعة» لشكل الوصل.'),
      HelpQa('شنو «بيانات دخول ONU / Ubiquiti / TP-Link»؟', 'اسم المستخدم وكلمة المرور لأجهزة مشتركينك، حتى تنقرا «معلومات الجهاز».'),
      HelpQa('خفيت «جهّز حسابك»، وين ألقاه؟', 'هنا بـ«الإعدادات» ثمّ «جهّز حسابك وشرح الأقسام».'),
      HelpQa('شلون أغيّر اللغة؟', '«اللغة»: العربية أو English.'),
      HelpQa('وين أتواصل ويّا الدعم؟', '«المساعدة والدعم».'),
    ],
  ),
};

/// شُوهدت ورقة القسم؟ (نقطة «جديد» حتى أوّل فتح) — والعلامة نفسها تظهر حين تُفتح الميزة.
class SectionHelpState {
  SectionHelpState._();
  static final enabled = ValueNotifier<bool>(false);
  static final seen = ValueNotifier<Set<HelpSection>>(<HelpSection>{});

  @visibleForTesting
  static void reset() {
    enabled.value = false;
    seen.value = <HelpSection>{};
  }
}

/// علامة «؟» جنب اسم القسم.
class SectionHelpButton extends StatelessWidget {
  const SectionHelpButton({super.key, required this.section});
  final HelpSection section;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: SectionHelpState.enabled,
      builder: (context, on, _) {
        if (!on) return const SizedBox.shrink();
        return ValueListenableBuilder<Set<HelpSection>>(
          valueListenable: SectionHelpState.seen,
          builder: (context, seen, _) {
            Theme.of(context); // theme-dep (dark-mode)
            final fresh = !seen.contains(section);
            final mark = InkResponse(
              key: ValueKey('help-${section.name}'),
              radius: 22,
              onTap: () => showSectionHelpSheet(context, section),
              child: SizedBox(
                width: 30,
                height: 30,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: AppColors.brandSoftBg,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.brandSoftBorder),
                      ),
                      child: Icon(LucideIcons.circleQuestionMark, size: 16, color: AppColors.brand),
                    ),
                    if (fresh)
                      PositionedDirectional(
                        top: 0,
                        end: 0,
                        child: Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: AppColors.error,
                            shape: BoxShape.circle,
                            border: Border.all(color: AppColors.bg, width: 1.5),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
            return Padding(padding: const EdgeInsetsDirectional.only(start: Sp.x6), child: mark);
          },
        );
      },
    );
  }
}

Future<void> showSectionHelpSheet(BuildContext context, HelpSection section, {int? openIndex = 0}) {
  SectionHelpState.seen.value = {...SectionHelpState.seen.value, section};
  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => SectionHelpSheet(section: section, openIndex: openIndex),
  );
}

class SectionHelpSheet extends StatefulWidget {
  const SectionHelpSheet({super.key, required this.section, this.openIndex = 0});
  final HelpSection section;
  final int? openIndex;

  @override
  State<SectionHelpSheet> createState() => _SectionHelpSheetState();
}

class _SectionHelpSheetState extends State<SectionHelpSheet> {
  late int? _open = widget.openIndex;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final info = kHelpSections[widget.section]!;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: info.icon,
        // العنوان اسم القسم وحده (٣٢٠: «شرح قسم «واتساب وتلغ…» يُقصّ)، والشرح بالسطر تحته
        title: info.title,
        subtitle: 'شرح القسم · فيديو ${info.duration} · ${info.faq.length} أسئلة',
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _VideoCard(info: info),
          const SizedBox(height: Sp.lg),
          Text('أسئلة شائعة', style: AppType.labelBold(color: AppColors.textHi)),
          const SizedBox(height: Sp.sm),
          for (var i = 0; i < info.faq.length; i++) ...[
            _FaqItem(
              key: ValueKey('help-q-$i'),
              qa: info.faq[i],
              open: _open == i,
              onTap: () => setState(() => _open = _open == i ? null : i),
            ),
            const SizedBox(height: Sp.sm),
          ],
          const SizedBox(height: Sp.xs),
          const _AskBox(),
        ],
      ),
    );
  }
}

/// صورة الفيديو: لون البراند، أيقونة القسم الكبيرة خافتة، زرّ التشغيل، والعنوان والمدّة.
class _VideoCard extends StatelessWidget {
  const _VideoCard({required this.info});
  final HelpSectionInfo info;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Material(
      key: const ValueKey('help-video'),
      color: AppColors.brandSurface,
      borderRadius: BorderRadius.circular(R.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {},
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: Stack(
            children: [
              PositionedDirectional(
                end: -18,
                bottom: -22,
                child: Icon(info.icon, size: 130, color: AppColors.onBrand.withValues(alpha: 0.08)),
              ),
              Center(
                child: Container(
                  width: 58,
                  height: 58,
                  decoration: const BoxDecoration(color: AppColors.onBrand, shape: BoxShape.circle),
                  child: const Icon(LucideIcons.play, size: 26, color: AppColors.brandSurface),
                ),
              ),
              PositionedDirectional(
                start: Sp.md,
                end: Sp.md,
                bottom: Sp.md,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Text(info.video, maxLines: 2, style: AppType.bodyBold(color: AppColors.onBrand)),
                    ),
                    const SizedBox(width: Sp.sm),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.onBrand.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(R.pill),
                      ),
                      child: Text(info.duration, textDirection: TextDirection.ltr, style: AppType.microBold(color: AppColors.onBrand)),
                    ),
                  ],
                ),
              ),
              PositionedDirectional(
                start: Sp.md,
                top: Sp.md,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.onBrand.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(R.pill),
                  ),
                  child: Text('شاهد الشرح', style: AppType.microBold(color: AppColors.onBrand)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FaqItem extends StatelessWidget {
  const _FaqItem({super.key, required this.qa, required this.open, required this.onTap});
  final HelpQa qa;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Material(
      color: open ? AppColors.surface : AppColors.surfaceInput,
      borderRadius: BorderRadius.circular(R.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.md),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, Sp.md),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: open ? AppColors.brandSoftBorder : AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Text(qa.q, style: AppType.bodyBold(color: AppColors.textHi))),
                  const SizedBox(width: Sp.sm),
                  Icon(open ? LucideIcons.chevronUp : LucideIcons.chevronDown, size: 18, color: AppColors.textLow),
                ],
              ),
              if (open) ...[
                const SizedBox(height: Sp.x6),
                Text(qa.a, style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.6)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AskBox extends StatelessWidget {
  const _AskBox();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      key: const ValueKey('help-ask'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.brandSoftBg,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.brandSoftBorder),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.sparkles, size: 20, color: AppColors.brand),
          const SizedBox(width: Sp.md),
          Expanded(child: Text('ما لقيت جوابك؟', maxLines: 2, style: AppType.bodyBold(color: AppColors.textHi))),
          const SizedBox(width: Sp.sm),
          Material(
            color: AppColors.brand,
            borderRadius: BorderRadius.circular(R.md),
            child: InkWell(
              borderRadius: BorderRadius.circular(R.md),
              onTap: () {},
              child: Container(
                constraints: const BoxConstraints(minHeight: 36),
                padding: const EdgeInsets.symmetric(horizontal: Sp.md),
                alignment: Alignment.center,
                child: Text('اسأل المساعد', style: AppType.labelBold(color: AppColors.onBrand)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════ «جهّز حسابك وشرح الأقسام» (من الإعدادات) ═══════════════════════

Future<void> showHelpCenterSheet(BuildContext context) {
  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => const HelpCenterSheet(),
  );
}

class HelpCenterSheet extends StatelessWidget {
  const HelpCenterSheet({super.key});

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.lifeBuoy,
        title: 'جهّز حسابك وشرح الأقسام',
        subtitle: 'خطوات الإعداد، وفيديو وأسئلة لكل قسم',
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // «جهّز حسابك» حين يكون مفتوحاً لهذه الصفحة
          ValueListenableBuilder<SetupGuideData?>(
            valueListenable: SetupGuideState.data,
            builder: (context, d, _) => d == null
                ? const SizedBox.shrink()
                : const Padding(padding: EdgeInsets.only(bottom: Sp.lg), child: SetupGuideSummary()),
          ),
          Text('شرح الأقسام', style: AppType.labelBold(color: AppColors.textHi)),
          const SizedBox(height: Sp.sm),
          for (final s in HelpSection.values) ...[
            _SectionRow(section: s),
            const SizedBox(height: Sp.sm),
          ],
        ],
      ),
    );
  }
}

class _SectionRow extends StatelessWidget {
  const _SectionRow({required this.section});
  final HelpSection section;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final info = kHelpSections[section]!;
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(R.md),
      child: InkWell(
        key: ValueKey('help-center-${section.name}'),
        borderRadius: BorderRadius.circular(R.md),
        onTap: () => showSectionHelpSheet(context, section),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(R.md), border: Border.all(color: AppColors.border)),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: info.tone.softBg,
                  borderRadius: BorderRadius.circular(R.md),
                  border: Border.all(color: info.tone.softBorder),
                ),
                child: Icon(info.icon, size: 18, color: info.tone.fill),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(info.title, style: AppType.bodyBold(color: AppColors.textHi)),
                    Text('فيديو ${info.duration} · ${info.faq.length} أسئلة', style: AppType.micro(color: AppColors.textMid)),
                  ],
                ),
              ),
              Icon(LucideIcons.chevronLeft, size: 18, color: AppColors.textLow),
            ],
          ),
        ),
      ),
    );
  }
}
