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

Map<HelpSection, HelpSectionInfo> get kHelpSections => _kHelpSectionsTl.value;
final _kHelpSectionsTl = TlMemo<Map<HelpSection, HelpSectionInfo>>(() => {
  HelpSection.home: HelpSectionInfo(
    title: tl('الرئيسية'),
    icon: LucideIcons.house300,
    tone: AppTone.brand,
    video: tl('الرئيسية في دقيقة: ماذا يعني كلّ رقم وأين تضغط'),
    aiScreen: 'dashboard',
    faq: [
      HelpQa(tl('ماذا تعني الأرقام التي في الدائرة؟'),
          tl('مشتركوك حسب حالتهم: فعّال، متّصل الآن، غير متّصل، منتهٍ، قارب الانتهاء، بلا إنترنت. اضغط أيّ رقمٍ لتُفتح قائمتهم.')),
      HelpQa(tl('أين أرى رصيدي وديون مشتركيّ؟'), tl('بطاقة «الرصيد» تبيّن رصيد صفحتك، وبطاقة «المدينون» مجموع ديون مشتركيك وعددهم.')),
      HelpQa(tl('ما «الإيرادات»؟'), tl('مجموع ما دخل من التفعيلات والتسديدات. بدّل بين «يومي» و«أسبوعي» و«شهري».')),
      HelpQa(tl('أين أجد آخر العمليات؟'), tl('«آخر النشاطات» أسفل الرئيسية، و«عرض الكل» يفتح السجلّ كاملاً.')),
      HelpQa(tl('ما شارة «واتساب متصل» في الأعلى؟'), tl('حالة واتساب صفحتك. إذا أصبحت «واتساب منقطع» فاضغط عليها وأعد الربط لتعود رسائل المشتركين.')),
      HelpQa(tl('لديّ أكثر من صفحة، كيف أبدّل بينها؟'), tl('اضغط سطر الشركة تحت اسمك (السهم ⌄) واختر الصفحة.')),
    ],
  ),
  HelpSection.subscribers: HelpSectionInfo(
    title: tl('المشتركون'),
    icon: LucideIcons.users300,
    tone: AppTone.info,
    video: tl('التجديد والتسديد والتذكير — من صفحة المشترك'),
    aiScreen: 'subscribers',
    faq: [
      HelpQa(tl('كيف أجدّد اشتراك مشترك أو أمدّده؟'), tl('افتح المشترك، واضغط «تجديد الاشتراك» أو «تمديد». اختر الباقة وطريقة الدفع: نقدي أو دين أو جزئي، ثمّ أكّد.')),
      HelpQa(tl('كيف أسجّل ديناً أو تسديداً؟'), tl('من صفحة المشترك: «إضافة دين» أو «تسديد» ببطاقة الدين، ويصله إشعار إن كانت قناة الرسائل مربوطة.')),
      HelpQa(tl('كيف أجد المنتهين أو من قاربوا الانتهاء؟'),
          tl('من الفلاتر فوق القائمة: «منتهي»، «قارب»، «مدين»… ويمكنك البحث بالاسم أو اليوزر أو رقم الهاتف.')),
      HelpQa(tl('كيف أذكّر مشتركاً بدينه؟'), tl('من صفحة المشترك اضغط «تذكير» في بطاقة الدين، فتصله رسالة الدين عبر قناته: واتساب أو تلغرام أو التطبيق.')),
      HelpQa(tl('كيف أغيّر باقة مشترك؟'), tl('من «تعديل» بصفحة المشترك: «حالاً» تبدأ الآن، أو «عند انتهاء الاشتراك» تبدأ مع التجديد القادم.')),
      HelpQa(tl('ما «معلومات الجهاز»؟'), tl('تقرأ جهاز المشترك (النانو أو الراوتر الضوئي): الإشارة والكيبل… حين يكون تطبيقك على الشبكة أو في «وضع VPN».')),
    ],
  ),
  HelpSection.devices: HelpSectionInfo(
    title: tl('الأجهزة'),
    icon: LucideIcons.router300,
    tone: AppTone.brand,
    video: tl('أضف أجهزتك ليصلك إشعارٌ إذا انقطع جهاز'),
    faq: [
      HelpQa(tl('كيف أضيف جهازاً؟'), tl('من «الأجهزة» اضغط «+» ثمّ «إضافة جهاز»: اختر نوعه (مايكروتك، يوبيكويتي، أولت…) واكتب عنوانه وبيانات دخوله.')),
      HelpQa(tl('لماذا يظهر جهازي «لا يستجيب»؟'), tl('التطبيق يقرأ الأجهزة من شبكتك. إن كنت خارج الشبكة فشغّل «وضع VPN»، وإن بقي لا يستجيب فالجهاز منقطع فعلاً.')),
      HelpQa(tl('كيف يصلني إشعار إذا انقطع جهاز؟'),
          tl('«تنبيهات أجهزتي» (الصفّارة في قسم الأجهزة): يصلك «انقطع» و«رجع»، وتنبيه الحرارة والمعالج والفولتية والإشارة.')),
      HelpQa(tl('ما «وضع VPN»؟'), tl('تقرأ أجهزتك وأنت خارج الشبكة، عن طريق VPN صفحتك.')),
      HelpQa(tl('هل يمكنني ترتيب الأجهزة؟'), tl('نعم، بالمناطق، ويمكنك تبديل العرض بين «قائمة» و«بطاقات كبيرة» و«جدول».')),
      HelpQa(tl('ما «الفحص الشامل»؟'), tl('يفحص كلّ أجهزتك مرّةً واحدة، ويُظهر لك ما فيه مشكلة: إشارة ضعيفة أو حرارة أو انقطاع.')),
    ],
  ),
  HelpSection.comms: HelpSectionInfo(
    title: tl('واتساب وتلغرام'),
    icon: LucideIcons.messagesSquare300,
    tone: AppTone.success,
    video: tl('اربط قناتك وفعّل الرسائل التلقائية بدقيقة'),
    faq: [
      HelpQa(tl('كيف أربط واتساب؟'), tl('«قوائم أخرى» ثمّ «واتساب وتلغرام» ثمّ «واتساب»، وامسح الرمز من هاتفك: واتساب ثمّ «الأجهزة المرتبطة» ثمّ «ربط جهاز».')),
      HelpQa(tl('لا أريد واتساب، هل يمكنني استعمال تلغرام فقط؟'), tl('نعم. اربط تلغرام (بوتك أو «حسابي»)، والمشتركون يربطون من رابطك، فتذهب رسائلهم إلى تلغرام.')),
      HelpQa(tl('ما «الرسائل التلقائية»؟'), tl('رسائل تُرسَل تلقائيّاً كلّ يوم في الوقت الذي تختاره، من «جدولات الإرسال»: قرب الانتهاء، انتهى الاشتراك، تذكير الدين…')),
      HelpQa(tl('كيف أرسل تبليغاً لكلّ المشتركين؟'), tl('«التبليغات»: اختر لمن (الكلّ، المنتهين، المدينين…) والقناة: «تلقائي» أو واتساب أو تلغرام أو التطبيق.')),
      HelpQa(tl('كيف أعدّل نصّ الرسالة؟'), tl('«قوالب الرسائل»: عدّل النصّ، ويمكنك إضافة اسم المشترك وتاريخ انتهائه ودينه.')),
      HelpQa(tl('مشتركٌ لا يريد رسائل؟'), tl('أضفه إلى «المستثنون من الرسائل»، فلا تصله التذكيرات ولا التبليغات.')),
    ],
  ),
  HelpSection.reports: HelpSectionInfo(
    title: tl('التقارير'),
    icon: LucideIcons.chartColumn300,
    tone: AppTone.warning,
    video: tl('اعرف ربحك الحقيقي من التقارير المالية'),
    faq: [
      HelpQa(tl('ما أوّل تقرير أطّلع عليه؟'), tl('«التقرير المالي»: المبيعات والمحصّل والديون الجديدة والمسدّدة وصافي الربح، لأي فترة تختارها.')),
      HelpQa(tl('لماذا صافي الربح غير مضبوط؟'), tl('حدّد أسعار البيع من «تسعير الباقات»، وسجّل مصاريفك من «المصاريف».')),
      HelpQa(tl('هل يمكنني رؤية عمليات موظّفٍ وحده؟'), tl('نعم، من «الفلاتر» فوق التقرير اختر الموظّف أو أكثر من موظّف.')),
      HelpQa(tl('ما «تقارير الأرصدة»؟'), tl('تسجّل كلّ شحنٍ لرصيدك، وترى كم عاد منه (المحصَّل) وكم بقي (المتبقّي) وربحك.')),
      HelpQa(tl('كيف أستخرج التقرير PDF أو Excel؟'), tl('من زرّي PDF وExcel أسفل التقرير، ويخرج كاملاً حسب الفلاتر التي اخترتها.')),
      HelpQa(tl('أين أرى سجلّ كلّ العمليات؟'), tl('«سجل النشاط» في التقارير: كلّ تفعيلٍ وتسديدٍ ودين، ومن أجراه ومتى.')),
    ],
  ),
  HelpSection.employees: HelpSectionInfo(
    title: tl('الموظفون'),
    icon: LucideIcons.userCog300,
    tone: AppTone.info,
    video: tl('أضف موظّفك وحدّد ما يراه وما يفعله'),
    faq: [
      HelpQa(tl('كيف أضيف موظّفاً؟'), tl('«قوائم أخرى» ثمّ «الموظفون» ثمّ «موظف جديد»: اسم مستخدم وكلمة مرور، ويدخل من التطبيق نفسه.')),
      HelpQa(tl('كيف أحدّد ما يراه وما يفعله؟'), tl('من تبويب «الصلاحيات» في الموظّف: فعّل الأقسام التي يحتاجها. وما لم تفعّله يظهر عنده مقفلاً.')),
      HelpQa(tl('هل يمكنني تحديد سقفٍ لأموال الموظّف؟'), tl('نعم، «حدود الموظّف»: سقف للنقد والديون، وبعدها «تسوية مع الموظّف».')),
      HelpQa(tl('أين أرى ما فعله الموظّف؟'), tl('في التقارير اختر الموظّف من «الفلاتر»، وشارة «متّصل» في قسم الموظّفين تبيّن من هو داخلٌ الآن.')),
      HelpQa(tl('أين أسجّل سلفة الموظّف أو راتبه؟'), tl('«حركة موظف» في قسم الموظّفين: سلفة، قرض، مكافأة، خصم، والراتب وكشفه.')),
      HelpQa(tl('هل يدخل الموظّف من هاتفه؟'), tl('نعم، من تطبيق MyServices Pro نفسه، باسم مستخدمه وكلمة مروره.')),
    ],
  ),
  HelpSection.settings: HelpSectionInfo(
    title: tl('الإعدادات'),
    icon: LucideIcons.settings300,
    tone: AppTone.neutral,
    video: tl('الطباعة والمظهر وبيانات أجهزة المشتركين'),
    faq: [
      HelpQa(tl('أين أغيّر شكل التطبيق أو حجم الكتابة؟'), tl('«المظهر» (فاتح أو داكن) و«حجم العرض».')),
      HelpQa(tl('كيف أطبع الوصل؟'), tl('«طابعة الوصولات» (حراري أو A4)، و«قوالب الطباعة» لشكل الوصل.')),
      HelpQa(tl('ما «بيانات دخول ONU / Ubiquiti / TP-Link»؟'), tl('اسم المستخدم وكلمة المرور لأجهزة مشتركيك، لتُقرأ «معلومات الجهاز».')),
      HelpQa(tl('أخفيتُ «جهّز حسابك»، أين أجده؟'), tl('هنا في «الإعدادات» ثمّ «جهّز حسابك وشرح الأقسام».')),
      HelpQa(tl('كيف أغيّر اللغة؟'), tl('«اللغة»: العربية أو English.')),
      HelpQa(tl('أين أتواصل مع الدعم؟'), tl('«المساعدة والدعم».')),
    ],
  ),
});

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

/// «لم تجد جوابك؟ اسأل المساعد» — حين يظهر المساعد لهذا الحساب، ومقفلٌ لموظّفٍ بلا صلاحيّته (لا مخفيّ).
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
          Expanded(child: Text(tl('لم تجد جوابك؟'), maxLines: 2, style: AppType.bodyBold(color: AppColors.textHi))),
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
