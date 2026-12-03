import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/ai_api.dart' show ExplainRequest;
import '../../api/section_help_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/permission_locked.dart';
import '../../services/ai_assistant_state.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../assistant/assistant_sheet.dart';
import 'help_video_screen.dart';
import 'setup_guide.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

export '../../api/section_help_api.dart' show HelpQa, HelpEntry, HelpVideo;

/// «شرح الأقسام» (٢٩ نوفمبر — المالك: «نسوي fq بالتطبيق بي الاقسام وشرح فديو عن كل قسم»، ثمّ «كمل كلشي ع ماكملك الاصوات»).
///
/// علامة «؟» صغيرة جنب اسم القسم (لا مربّع رأسٍ جديد) تفتح ورقة القسم: فيديو دقيقة، ثمّ الأسئلة الشائعة تنفتح بالنقر، ثمّ «اسأل
/// المساعد». نقطة «جديد» على العلامة حتى أوّل فتح (محفوظةٌ بالجهاز). والكلّ مجموعٌ في «الإعدادات» ⇒ «جهّز حسابك وشرح الأقسام»
/// (والرئيسيّة بلا عنوان قسمٍ فشرحها من هناك).
///
/// المحتوى من الخادم ([SectionHelpApi] — يعدّله المالك من لوحته بلا تحديثٍ للتطبيق)، والافتراضيّ هنا ([kHelpSections]) نسخةُ ما
/// بالخادم يُعرض إن غاب قسمٌ من ردّه. المفتاح مطفأ للصفحة ⇒ لا علامة ولا سطر بالإعدادات.
enum HelpSection { home, subscribers, devices, comms, reports, employees, settings }

/// شكل القسم (أيقونته ولونه) ومحتواه الافتراضيّ.
@immutable
class HelpSectionInfo {
  const HelpSectionInfo({
    required this.title,
    required this.icon,
    required this.tone,
    required this.video,
    required this.faq,
    this.aiScreen,
  });
  final String title;
  final IconData icon;
  final AppTone tone;

  /// عنوان الفيديو الافتراضيّ.
  final String video;
  final List<HelpQa> faq;

  /// شاشة المساعد لسؤال «اسأل المساعد» من هذا القسم ([ExplainRequest.aiScreens]).
  final String? aiScreen;

  HelpEntry get entry => HelpEntry(title: title, videoTitle: video, faq: faq);
}

final Map<HelpSection, HelpSectionInfo> kHelpSections = {
  HelpSection.home: HelpSectionInfo(
    title: tl('الرئيسية'),
    icon: LucideIcons.house300,
    tone: AppTone.brand,
    video: tl('الرئيسية بدقيقة: شنو يعني كل رقم ووين تدوس'),
    aiScreen: 'dashboard',
    faq: [
      HelpQa(tl('شنو تعني الأرقام اللي بالدائرة؟'),
          tl('مشتركينك حسب حالتهم: نشط، متصل الآن، غير متصل، منتهي، قربوا الانتهاء، بدون نت. دوس على أي رقم وتنفتح قائمتهم.')),
      HelpQa(tl('وين أشوف رصيدي وديون مشتركيني؟'), tl('كارت «الرصيد» يبيّن رصيد صفحتك، وكارت «المدينون» مجموع ديون مشتركينك وعددهم.')),
      HelpQa(tl('شنو «الإيرادات»؟'), tl('مجموع اللي دخل من التفعيلات والتسديدات. بدّل بين «يومي» و«أسبوعي» و«شهري».')),
      HelpQa(tl('وين ألقى آخر العمليات؟'), tl('«آخر النشاطات» بأسفل الرئيسية، و«عرض الكل» يفتح السجل كامل.')),
      HelpQa(tl('شنو حبّة «واتساب متصل» فوق؟'), tl('حالة واتساب صفحتك. إذا صارت «واتساب منقطع» دوس عليها وأعد الربط، حتى ترجع رسائل المشتركين.')),
      HelpQa(tl('عندي أكثر من صفحة، شلون أبدّل؟'), tl('دوس على سطر الشركة تحت اسمك (السهم ⌄) واختار الصفحة.')),
    ],
  ),
  HelpSection.subscribers: HelpSectionInfo(
    title: tl('المشتركون'),
    icon: LucideIcons.users300,
    tone: AppTone.info,
    video: tl('التجديد والتسديد والتذكير — من صفحة المشترك'),
    aiScreen: 'subscribers',
    faq: [
      HelpQa(tl('شلون أجدّد أو أمدّد لمشترك؟'), tl('افتح المشترك، ودوس «تجديد الاشتراك» أو «تمديد». اختار الباقة وطريقة الدفع: نقدي أو دين أو جزئي، وأكّد.')),
      HelpQa(tl('شلون أسجّل دين أو تسديد؟'), tl('من صفحة المشترك: «إضافة دين» أو «تسديد» ببطاقة الدين، ويوصله إشعار إذا قناة الرسائل مربوطة.')),
      HelpQa(tl('شلون ألقى المنتهين أو اللي قربوا ينتهون؟'),
          tl('من الفلاتر فوق القائمة: «منتهي»، «قارب»، «مدين»… وتكدر تبحث بالاسم أو اليوزر أو رقم الهاتف.')),
      HelpQa(tl('شلون أذكّر مشترك بدينه؟'), tl('من صفحة المشترك دوس «تذكير» ببطاقة الدين، وتوصله رسالة الدين بقناته: واتساب أو تلغرام أو التطبيق.')),
      HelpQa(tl('شلون أغيّر باقة مشترك؟'), tl('من «تعديل» بصفحة المشترك: «حالاً» تبدأ هسه، أو «عند انتهاء الاشتراك» تبدأ ويّا التجديد الجاي.')),
      HelpQa(tl('شنو «معلومات الجهاز»؟'), tl('تقرا جهاز المشترك (النانو أو الراوتر الضوئي): الإشارة والكيبل… لمّا تطبيقك على الشبكة أو بـ«وضع VPN».')),
    ],
  ),
  HelpSection.devices: HelpSectionInfo(
    title: tl('الأجهزة'),
    icon: LucideIcons.router300,
    tone: AppTone.brand,
    video: tl('أضف أجهزتك وخلّي الإشعار يوصلك إذا انقطع جهاز'),
    faq: [
      HelpQa(tl('شلون أضيف جهاز؟'), tl('من «الأجهزة» دوس «+» ثمّ «إضافة جهاز»: اختار نوعه (مايكروتك، يوبيكويتي، أولت…) واكتب عنوانه وبيانات دخوله.')),
      HelpQa(tl('ليش جهازي يطلع «لا يستجيب»؟'), tl('التطبيق يقرأ الأجهزة من شبكتك. إذا انت برّا الشبكة شغّل «وضع VPN»، وإذا بعده ما يستجيب فالجهاز منقطع فعلاً.')),
      HelpQa(tl('شلون يوصلني إشعار إذا انقطع جهاز؟'),
          tl('«تنبيهات أجهزتي» (الصفّارة بقسم الأجهزة): يوصلك «انقطع» و«رجع»، وتنبيه الحرارة والمعالج والفولتية والإشارة.')),
      HelpQa(tl('شنو «وضع VPN»؟'), tl('تقرا أجهزتك وانت برّا الشبكة، عن طريق VPN صفحتك.')),
      HelpQa(tl('أكدر أرتّب الأجهزة؟'), tl('نعم، بالمناطق، وتبدّل العرض بين «قائمة» و«بطاقات كبيرة» و«جدول».')),
      HelpQa(tl('شنو «الفحص الشامل»؟'), tl('يفحص كل أجهزتك مرّة وحدة، ويطلّعلك اللي بيها مشكلة: إشارة ضعيفة أو حرارة أو انقطاع.')),
    ],
  ),
  HelpSection.comms: HelpSectionInfo(
    title: tl('واتساب وتلغرام'),
    icon: LucideIcons.messagesSquare300,
    tone: AppTone.success,
    video: tl('اربط قناتك وفعّل الرسائل التلقائية بدقيقة'),
    faq: [
      HelpQa(tl('شلون أربط واتساب؟'), tl('«قوائم أخرى» ثمّ «واتساب وتلغرام» ثمّ «واتساب»، وامسح الرمز من تلفونك: واتساب ثمّ «الأجهزة المرتبطة» ثمّ «ربط جهاز».')),
      HelpQa(tl('ما أريد واتساب، أكدر أستعمل تلغرام بس؟'), tl('نعم. اربط تلغرام (بوتك أو «حسابي»)، والمشتركين يربطون من رابطك، ورسائلهم تروح تلغرام.')),
      HelpQa(tl('شنو «الرسائل التلقائية»؟'), tl('رسائل تطلع وحدها كل يوم بالوقت اللي تختاره، من «جدولة تبليغات الواتساب»: قرب الانتهاء، انتهى الاشتراك، تذكير الدين…')),
      HelpQa(tl('شلون أرسل تبليغ لكل المشتركين؟'), tl('«التبليغات»: اختار لمن (الكل، المنتهين، المدينين…) والقناة: «تلقائي» أو واتساب أو تلغرام أو التطبيق.')),
      HelpQa(tl('شلون أعدّل نص الرسالة؟'), tl('«قوالب الواتساب»: عدّل النص، وتكدر تضيف اسم المشترك وتاريخ انتهائه ودينه.')),
      HelpQa(tl('مشترك ما يريد رسائل؟'), tl('ضيفه بـ«المستثنون من الرسائل»، وما توصله التذكيرات ولا التبليغات.')),
    ],
  ),
  HelpSection.reports: HelpSectionInfo(
    title: tl('التقارير'),
    icon: LucideIcons.chartColumn300,
    tone: AppTone.warning,
    video: tl('اعرف ربحك الحقيقي من التقارير المالية'),
    faq: [
      HelpQa(tl('شنو أول تقرير أشوفه؟'), tl('«التقرير المالي»: المبيعات والمحصّل والديون الجديدة والمسدّدة وصافي الربح، لأي فترة تختارها.')),
      HelpQa(tl('ليش صافي الربح مو مضبوط؟'), tl('حدّد أسعار البيع من «تسعير الباقات»، وسجّل مصاريفك من «المصاريف».')),
      HelpQa(tl('أكدر أشوف عمليات موظّف وحده؟'), tl('نعم، من «الفلاتر» فوق التقرير اختار الموظّف أو أكثر من موظّف.')),
      HelpQa(tl('شنو «تقارير الأرصدة»؟'), tl('تسجّل كل شحن لرصيدك، وتشوف شكد رجع منه (المحصَّل) وشكد باقي (المتبقّي) وربحك.')),
      HelpQa(tl('شلون أطلّع التقرير PDF أو Excel؟'), tl('من أزرار PDF وExcel بأسفل التقرير، ويطلع كامل حسب الفلاتر اللي اخترتها.')),
      HelpQa(tl('وين أشوف سجل كل العمليات؟'), tl('«سجل النشاط» بالتقارير: كل تفعيل وتسديد ودين، منو سوّاه ومتى.')),
    ],
  ),
  HelpSection.employees: HelpSectionInfo(
    title: tl('الموظفون'),
    icon: LucideIcons.userCog300,
    tone: AppTone.info,
    video: tl('أضف موظّفك وحدّد شنو يشوف ويسوّي'),
    faq: [
      HelpQa(tl('شلون أضيف موظّف؟'), tl('«قوائم أخرى» ثمّ «الموظفون» ثمّ «موظف جديد»: اسم مستخدم وكلمة مرور، ويدخل بنفس التطبيق.')),
      HelpQa(tl('شلون أحدّد شنو يشوف ويسوّي؟'), tl('من تبويب «الصلاحيات» بالموظّف: فعّل الأقسام اللي يحتاجها. اللي ما فعّلته يبيّن عنده مقفل.')),
      HelpQa(tl('أكدر أحدّد سقف لفلوس الموظّف؟'), tl('نعم، «حدود الموظّف»: سقف للنقد والديون، وبعدها «تسوية مع الموظّف».')),
      HelpQa(tl('وين أشوف شنو سوّى الموظّف؟'), tl('بالتقارير اختار الموظّف من «الفلاتر»، وشارة «متّصل» بقسم الموظفين تبيّن منو داخل هسه.')),
      HelpQa(tl('وين أسجّل سلفة أو راتب الموظّف؟'), tl('«حركة موظف» بقسم الموظفين: سلفة، قرض، مكافأة، خصم، والراتب وكشفه.')),
      HelpQa(tl('الموظّف يدخل من تلفونه؟'), tl('نعم، بنفس تطبيق MyServices Pro، باسم مستخدمه وكلمة مروره.')),
    ],
  ),
  HelpSection.settings: HelpSectionInfo(
    title: tl('الإعدادات'),
    icon: LucideIcons.settings300,
    tone: AppTone.neutral,
    video: tl('الطباعة والمظهر وبيانات أجهزة المشتركين'),
    faq: [
      HelpQa(tl('وين أغيّر شكل التطبيق أو حجم الكتابة؟'), tl('«المظهر» (فاتح أو داكن) و«حجم العرض».')),
      HelpQa(tl('شلون أطبع الوصل؟'), tl('«طابعة الوصولات» (حراري أو A4)، و«قوالب الطباعة» لشكل الوصل.')),
      HelpQa(tl('شنو «بيانات دخول ONU / Ubiquiti / TP-Link»؟'), tl('اسم المستخدم وكلمة المرور لأجهزة مشتركينك، حتى تنقرا «معلومات الجهاز».')),
      HelpQa(tl('خفيت «جهّز حسابك»، وين ألقاه؟'), tl('هنا بـ«الإعدادات» ثمّ «جهّز حسابك وشرح الأقسام».')),
      HelpQa(tl('شلون أغيّر اللغة؟'), tl('«اللغة»: العربية أو English.')),
      HelpQa(tl('وين أتواصل ويّا الدعم؟'), tl('«المساعدة والدعم».')),
    ],
  ),
};

/// «N أسئلة» بعددها العربيّ.
String helpQuestionsText(int n) => n == 1
    ? tl('سؤال واحد')
    : n == 2
        ? tl('سؤالان')
        : n <= 10
            ? tl('{0} أسئلة', [n])
            : tl('{0} سؤالاً', [n]);

/// سطر القسم: «فيديو 1:04 · 6 أسئلة» (بلا فيديو ⇒ الأسئلة وحدها).
String helpSummaryText(HelpEntry e) {
  final d = e.video?.duration ?? '';
  return [if (e.video != null) d.isEmpty ? tl('فيديو') : tl('فيديو {0}', [d]), helpQuestionsText(e.faq.length)].join(' · ');
}

/// حال «شرح الأقسام» للجلسة: مفتوحٌ للصفحة؟ ومحتوى كلّ قسمٍ من الخادم، وما شوهد (نقطة «جديد»).
class SectionHelpState {
  SectionHelpState._();
  static final enabled = ValueNotifier<bool>(false);
  static final content = ValueNotifier<Map<HelpSection, HelpEntry>>(const {});
  static final seen = ValueNotifier<Set<HelpSection>>(<HelpSection>{});

  static const seenKey = 'section_help_seen_v1';
  static const ttl = Duration(minutes: 10);
  static int _epoch = 0;
  static DateTime? _at;
  static Future<void>? _inflight;
  static bool _seenLoaded = false;

  /// محتوى القسم: من الخادم، وإلّا الافتراضيّ.
  static HelpEntry entry(HelpSection s) => content.value[s] ?? kHelpSections[s]!.entry;

  static void apply(SectionHelpReply? r) {
    if (r == null || !r.enabled) {
      enabled.value = false;
      content.value = const {};
      return;
    }
    content.value = Map.unmodifiable({
      for (final s in HelpSection.values)
        if (r.sections[s.name] != null) s: r.sections[s.name]!,
    });
    enabled.value = true;
  }

  /// من الخادم (مرّةً لكلّ عشر دقائق، وطلبٌ واحدٌ جارٍ). تعذّر ⇒ يبقى ما كان (لا وميض).
  static Future<void> load({bool force = false}) {
    final running = _inflight;
    if (running != null) return running;
    final at = _at;
    if (!force && at != null && DateTime.now().difference(at) < ttl) return Future.value();
    final epoch = _epoch;
    final f = () async {
      // ما شوهد من ذاكرة الجهاز يجري بجانب الطلب (لا ينتظره الجلب)
      unawaited(restoreSeen());
      final r = await SectionHelpApi.fetch();
      if (epoch != _epoch || r == null) return; // تبدّلت الصفحة أثناء الطلب، أو تعذّر
      apply(r);
      _at = DateTime.now();
    }();
    final done = f.whenComplete(() => _inflight = null);
    _inflight = done;
    return done;
  }

  /// ما شوهد بهذا الجهاز (مرّةً للعمليّة).
  static Future<void> restoreSeen() async {
    if (_seenLoaded) return;
    _seenLoaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      final names = (p.getStringList(seenKey) ?? const <String>[]).toSet();
      seen.value = {...seen.value, ...HelpSection.values.where((s) => names.contains(s.name))};
    } catch (_) {/* بلا ذاكرة ⇒ النقطة تظهر ثانيةً، لا ضرر */}
  }

  static Future<void> markSeen(HelpSection s) async {
    if (seen.value.contains(s)) return;
    seen.value = {...seen.value, s};
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(seenKey, [for (final x in seen.value) x.name]);
    } catch (_) {/* تبقى بالذاكرة للجلسة */}
  }

  /// تبديل الصفحة/الخروج: لا «؟» صفحةٍ سابقة ولو لحظة (المفتاح لكلّ صفحة).
  static void clear() {
    _epoch++;
    _at = null;
    _inflight = null;
    enabled.value = false;
    content.value = const {};
  }

  @visibleForTesting
  static void reset() {
    clear();
    seen.value = <HelpSection>{};
    _seenLoaded = false;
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
            final mark = Semantics(
              button: true,
              label: tl('شرح قسم {0}', [SectionHelpState.entry(section).title]),
              child: InkResponse(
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
                        child: Icon(LucideIcons.circleQuestionMark300, size: 16, color: AppColors.brand),
                      ),
                      if (fresh)
                        PositionedDirectional(
                          top: 0,
                          end: 0,
                          child: Container(
                            key: ValueKey('help-new-${section.name}'),
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: AppColors.error,
                              shape: BoxShape.circle,
                              border: Border.all(color: AppColors.bgSolid, width: 1.5),
                            ),
                          ),
                        ),
                    ],
                  ),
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

/// عنوان شريط الشاشة مع «؟» جنبه (لا شيء جنبه ما لم تُفتح الميزة للصفحة).
class HelpTitle extends StatelessWidget {
  const HelpTitle(this.text, {super.key, required this.section, this.style});
  final String text;
  final HelpSection section;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(text, style: style)),
        SectionHelpButton(section: section),
      ],
    );
  }
}

Future<void> showSectionHelpSheet(BuildContext context, HelpSection section, {int? openIndex = 0}) {
  unawaited(SectionHelpState.markSeen(section));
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
    final style = kHelpSections[widget.section]!;
    return ValueListenableBuilder<Map<HelpSection, HelpEntry>>(
      valueListenable: SectionHelpState.content,
      builder: (context, _, __) {
        final e = SectionHelpState.entry(widget.section);
        return DesignSheet(
          header: SheetHeaderBar(
            icon: style.icon,
            // العنوان اسم القسم وحده (٣٢٠: «شرح قسم «واتساب وتلغ…» يُقصّ)، والشرح بالسطر تحته
            title: e.title,
            subtitle: tl('شرح القسم · {0}', [helpSummaryText(e)]),
            onClose: () => Navigator.of(context).pop(),
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (e.video != null) ...[
                _VideoCard(entry: e, icon: style.icon),
                const SizedBox(height: Sp.lg),
              ],
              Text(tl('أسئلة شائعة'), style: AppType.labelBold(color: AppColors.textHi)),
              const SizedBox(height: Sp.sm),
              for (var i = 0; i < e.faq.length; i++) ...[
                _FaqItem(
                  key: ValueKey('help-q-$i'),
                  qa: e.faq[i],
                  open: _open == i,
                  onTap: () => setState(() => _open = _open == i ? null : i),
                ),
                const SizedBox(height: Sp.sm),
              ],
              ValueListenableBuilder(
                valueListenable: AiAssistantState.gate,
                builder: (context, _, __) => AiAssistantState.visible
                    ? Padding(
                        padding: const EdgeInsets.only(top: Sp.xs),
                        child: _AskBox(screen: style.aiScreen),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// صورة الفيديو: صورته من الخادم (أو لون البراند وأيقونة القسم)، زرّ التشغيل، والعنوان والمدّة.
class _VideoCard extends StatelessWidget {
  const _VideoCard({required this.entry, required this.icon});
  final HelpEntry entry;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final v = entry.video!;
    final poster = v.posterUri;
    final fallback = Stack(
      children: [
        const Positioned.fill(child: ColoredBox(color: AppColors.brandSurface)),
        PositionedDirectional(
          end: -18,
          bottom: -22,
          child: Icon(icon, size: 130, color: AppColors.onBrand.withValues(alpha: 0.08)),
        ),
      ],
    );
    return Material(
      key: const ValueKey('help-video'),
      color: AppColors.brandSurface,
      borderRadius: BorderRadius.circular(R.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openHelpVideo(context, entry),
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: Stack(
            children: [
              Positioned.fill(
                child: poster == null
                    ? fallback
                    : Image.network(
                        poster.toString(),
                        fit: BoxFit.cover,
                        alignment: Alignment.topCenter,
                        errorBuilder: (_, __, ___) => fallback,
                      ),
              ),
              // ظلٌّ خفيف أسفل الصورة كي يُقرأ العنوان فوق أيّ لقطة
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [AppColors.scrim.withValues(alpha: 0), AppColors.scrim.withValues(alpha: 0.72)],
                      stops: const [0.35, 1],
                    ),
                  ),
                ),
              ),
              Center(
                child: Container(
                  width: 58,
                  height: 58,
                  decoration: const BoxDecoration(color: AppColors.onBrand, shape: BoxShape.circle),
                  child: const Icon(LucideIcons.play300, size: 26, color: AppColors.brandSurface),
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
                      child: Text(entry.videoTitle.isEmpty ? entry.title : entry.videoTitle,
                          maxLines: 2, style: AppType.bodyBold(color: AppColors.onBrand)),
                    ),
                    if (v.duration.isNotEmpty) ...[
                      const SizedBox(width: Sp.sm),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.onBrand.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(R.pill),
                        ),
                        child: Text(v.duration, textDirection: TextDirection.ltr, style: AppType.microBold(color: AppColors.onBrand)),
                      ),
                    ],
                  ],
                ),
              ),
              PositionedDirectional(
                start: Sp.md,
                top: Sp.md,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.scrim.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(R.pill),
                  ),
                  child: Text(tl('شاهد الشرح'), style: AppType.microBold(color: AppColors.onBrand)),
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
                  Icon(open ? LucideIcons.chevronUp300 : LucideIcons.chevronDown300, size: 18, color: AppColors.textLow),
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

/// «ما لقيت جوابك؟ اسأل المساعد» — حين يظهر المساعد لهذا الحساب، ومقفلٌ لموظّفٍ بلا صلاحيّته (لا مخفيّ).
class _AskBox extends StatelessWidget {
  const _AskBox({this.screen});
  final String? screen;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final locked = AiAssistantState.askLocked;
    final s = screen != null && ExplainRequest.aiScreens.contains(screen) ? screen : null;
    Widget btn = Material(
      color: locked ? AppColors.surfaceInput : AppColors.brand,
      borderRadius: BorderRadius.circular(R.md),
      child: InkWell(
        key: const ValueKey('help-ask-button'),
        borderRadius: BorderRadius.circular(R.md),
        onTap: () => locked ? showNoPermission(context) : AssistantSheet.showAsk(context, screen: s),
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: Sp.md),
          alignment: Alignment.center,
          child: Text(tl('اسأل المساعد'), style: AppType.labelBold(color: locked ? AppColors.textLow : AppColors.onBrand)),
        ),
      ),
    );
    if (locked) btn = PermLockBadge(child: btn);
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
          Icon(LucideIcons.sparkles300, size: 20, color: AppColors.brand),
          const SizedBox(width: Sp.md),
          Expanded(child: Text(tl('ما لقيت جوابك؟'), maxLines: 2, style: AppType.bodyBold(color: AppColors.textHi))),
          const SizedBox(width: Sp.sm),
          btn,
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
        icon: LucideIcons.lifeBuoy300,
        title: tl('جهّز حسابك وشرح الأقسام'),
        subtitle: tl('خطوات الإعداد، وفيديو وأسئلة لكل قسم'),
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
          Text(tl('شرح الأقسام'), style: AppType.labelBold(color: AppColors.textHi)),
          const SizedBox(height: Sp.sm),
          ValueListenableBuilder<Map<HelpSection, HelpEntry>>(
            valueListenable: SectionHelpState.content,
            builder: (context, _, __) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final s in HelpSection.values) ...[
                  _SectionRow(section: s),
                  const SizedBox(height: Sp.sm),
                ],
              ],
            ),
          ),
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
    final style = kHelpSections[section]!;
    final e = SectionHelpState.entry(section);
    return Look.shadowed(radius: R.md, child: Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Look.radius(R.md)),
      child: InkWell(
        key: ValueKey('help-center-${section.name}'),
        borderRadius: BorderRadius.circular(Look.radius(R.md)),
        onTap: () => showSectionHelpSheet(context, section),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(Look.radius(R.md)), border: Border.all(color: AppColors.border)),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: style.tone.softBg,
                  borderRadius: BorderRadius.circular(Look.radius(R.md)),
                  border: Border.all(color: style.tone.softBorder),
                ),
                child: Icon(style.icon, size: 18, color: style.tone.fill),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(e.title, style: AppType.bodyBold(color: AppColors.textHi)),
                    Text(helpSummaryText(e), style: AppType.micro(color: AppColors.textMid)),
                  ],
                ),
              ),
              Icon(tlChevronFwd, size: 18, color: AppColors.textLow),
            ],
          ),
        ),
      ),
    ));
  }
}
