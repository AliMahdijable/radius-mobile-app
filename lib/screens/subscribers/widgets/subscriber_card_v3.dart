import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../core/util/server_time.dart';

import '../../../api/device_config_api.dart';
import '../../../api/device_probe_api.dart';
import '../../../core/util/format.dart';
import '../../../models/device_health.dart';
import '../../../models/subscriber.dart';
import '../../../services/active_company.dart';
import '../../../services/connection_alerts.dart';
import '../../../services/provider_service.dart';
import '../../../services/subscriber_usage_store.dart';
import '../../../services/subscriber_address_index.dart';
import '../../../services/subscriber_contacts_index.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../widgets/app_status.dart';
import '../../../widgets/company_tag.dart';
import 'debt_age.dart';
import 'dc_timer_pill.dart';
import 'subscriber_sched_marks.dart';
import '../../../services/subscriber_marks.dart';
import '../../../api/debt_cutoff_manual_api.dart';
import 'device_chip_micro.dart' show DeviceProbeBus;
import 'split_fit_row.dart';
import 'subscriber_card_mode.dart';
import 'usage_on_demand.dart';
import '../../../services/vpn_now.dart';
import '../../../services/employee_visibility.dart';
import '../../../widgets/vpn_now_bar.dart' show VpnTag;
import '../../../core/widgets/fit_line.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// فعل شريط «آخر حركة ماليّة» الأخضر — ما قبل «قبل 5 د».
///
/// ايرث لنك: الحركة قد تكون **تفعيلاً نقديّاً** لا تسديداً. الخادم يُرجع في
/// `last-financial-movements` تفعيلاتها النقديّة والجزئيّة (الدفعة ① ١٨ أكتوبر)
/// ويسم كلّ صفٍّ `movement_label`: «تفعيل نقدي» · «تفعيل نقدي جزئي» · «تسديد
/// دين». فكان مشتركٌ فُعِّل نقداً قبل دقيقة يقرأ «تسديد دين قبل 1 د».
///
/// الساس كما كان («تسديد دين» دائماً): الوسم نفسه يصله والعطل نفسه قديمٌ فيه،
/// وتوحيده قرارٌ خارج الدفعة التي لا تغيّر سلوك الساس.
@visibleForTesting
String lastMovementVerb(Map<String, dynamic> p, {required bool earthlink}) {
  final debtPay = tl('تسديد دين');
  if (!earthlink) return debtPay;
  final label = p['movement_label']?.toString().trim() ?? '';
  if (label.isNotEmpty) return label;
  // خادمٌ أقدم بلا وسم: من نوع الحركة نفسه.
  if (p['action_type']?.toString() == 'SUBSCRIBER_ACTIVATE') {
    final partial = (p['payment_type']?.toString() ?? '').contains('جزئي');
    return partial ? tl('تفعيل نقدي جزئي') : tl('تفعيل نقدي');
  }
  return debtPay;
}

/// كارت المشترك — الشريحة 2 من إعادة التصميم (مخطّط HTML، 2026-08-29).
///
/// أربعة صفوف داخل كارت `r20` بحدّ 1px وبلا ظلّ:
///   1. مربّع حالة 40×40 + [الاسم · الحالة · المعرّف] + بلاطة الأيّام
///   2. الباقة · السعر ← الإشارة · LAN     (يفصلها خطّ شعري علوي)
///   3. ينتهي {تاريخ} ← نصّ الجلسة
///   4. شريط الدين (أحمر بزرَّين) أو شريط آخر تسديد (أخضر إخباري)
///
/// ── ما نُقل حرفيّاً من المخطّط ─────────────────────────────────────
/// كلّ القياسات والألوان: 40×40/r14 لمربّع الحالة · بلاطة الأيّام
/// `min-width 62 · padding 7×9 · r14` بالرقم 19/w700/lh1.1 والكلمة
/// 9.5/w600/opacity .8 · فاصل الصفّ 2 بـ`border-top #F0F1EE` وحشو
/// علوي 10 · `margin-top:-3` على الصفّ 3 · شريطا الدين وآخر تسديد
/// بنفس المقاسات (r14، padding 9×12) وبألوان متعاكسة.
///
/// ── ما قرّرناه لأنّ المخطّط لا يغطّيه ──────────────────────────────
/// • **الأرقام لاتينيّة**. المخطّط يخلط عربيّة-هنديّة (٣٤٠) ولاتينيّة
///   (135,000) بلا قاعدة، بينما `format.dart` يوثّق قراراً صريحاً
///   للمستخدم: «٥٤٠٬٠٠٠ أصعب من 540,000». اتّبعنا الكود.
/// • **حالة رابعة «معطّل»** — المخطّط يعرّف ثلاثاً فقط (متصل/غير
///   متصل/منتهي) لكنّ شرائح رأسه فيها «معطل». أضفناها رماديّة
///   بأيقونة `block`، وتطغى على كلّ ما عداها.
/// • **حالة التحديد** (تحديد متعدّد بالضغط المطوّل) غير موجودة في
///   المخطّط أصلاً — أبقيناها بحدّ براند 1.5 + تعبئة ناعمة.
/// • **عتبات الأيّام**: `late ≤ 1` · `soon ≤ 7` · `safe` بعدها —
///   استُنتجت من بيانات المخطّط الوهميّة (٦→soon، ٩→safe، ١→late).
///
/// ── فخّ محفوظ ──────────────────────────────────────────────────────
/// الأيّام تُحسب من `parsedExpiration` لا من `remainingDays`: SAS4
/// يقرّب لأعلى فيعطي 31 يوماً لباقة 30. (إصلاح 2026-08-18)
class SubscriberCardV3 extends StatelessWidget {
  const SubscriberCardV3({
    super.key,
    required this.sub,
    required this.selected,
    this.lastPayment,
    required this.onTap,
    required this.onLongPress,
    this.onSendDebtReminder,
    this.onPayDebt,
    this.onActivate,
    this.onOpenLocation,
    this.onAlertConnection,
    this.hasTelegram = false,
    this.messagesMuted = false,
    this.showUsage = false,
    this.mode = SubscriberCardMode.card,
    this.free = false,
  });

  /// «الفري بكل النظام» (١٥ ديسمبر): المشترك على يوزرٍ بقسم الفري — شارة «فري» بجنب الاسم، وأيّامه من «مدفوع حتى» (القائمة تمرّر
  /// نسخة العرض FreeUsersState.displayOf).
  final bool free;

  /// «عرض المشتركين» (مقترح ١٥ ديسمبر): الكارت (اليوم) · متوسط · مختصر.
  final SubscriberCardMode mode;

  final Subscriber sub;
  final bool selected;
  final Map<String, dynamic>? lastPayment;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// المشترك مربوط ببوت تلغرام الأدمن ⇒ رسائله تذهب عبر تلغرام
  /// (توجيه تلقائي في الـbackend). المخطّط لا يعرّف الشارة، لكنّها
  /// موجودة منذ 2026-08-26 ولا يصحّ إسقاطها بإعادة التصميم.
  final bool hasTelegram;

  /// «المستثنون من الرسائل» (١٤ نوفمبر): أوقف الوكيل رسائل النظام عنه (كلّها أو أنواعاً) ⇒ جرسٌ مشطوب صغير بجنب الاسم —
  /// بمقاس شارة تلغرام فلا يكبر الكرت.
  final bool messagesMuted;

  /// زرّ «تذكير دين» في شريط الدين. null = الزرّ يختفي (صلاحيّات).
  final VoidCallback? onSendDebtReminder;

  /// زرّ «تسديد» في شريط الدين. null = الزرّ يختفي (صلاحيّات).
  final VoidCallback? onPayDebt;

  /// «نقرة شارة الأيّام» (المالك ١٩ ديسمبر: «شاره الايام اي خلي النقر يفتح تفعيل»): بلاطة الأيّام (الكارت والمتوسط) وشارتها
  /// (المختصر) تفتح شيت التفعيل نفسه الذي يفتحه «تجديد الاشتراك» بصفحة المشترك — بلا تغييرٍ في شكلهما ولا مقاسهما.
  /// null (لا صلاحيّة · وضع التحديد · قفل شركة الصفّ) ⇒ نقرتها نقرة الكارت كما كانت (تفتح المشترك، أو تحدّده في وضع التحديد).
  final VoidCallback? onActivate;

  /// فتح موقع المشترك في خرائط جوجل أو Waze. يُمرَّر فقط لمن له موقع
  /// محفوظ — والزرّ لا يُبنى بدونه، فلا يشغل مكاناً في السطر.
  final VoidCallback? onOpenLocation;

  /// «تنبيه المشترك» بمشكلة الاتصال. null = الشريط لا يُبنى أصلاً
  /// (صلاحيّات · وضع التحديد · لا رقم هاتف). والشريط نفسه يظهر **فقط**
  /// حين يكشف آخر فحصٍ مشكلة — قرار المستخدم ٢٠٢٦-١٠-٠١.
  final VoidCallback? onAlertConnection;

  /// «عرض الاستهلاك» مفعّل (شيت الترتيب) — سطر «اليوم · الشهر» تحت الانتهاء،
  /// يُجلب حين يُبنى الكارت (الصفوف الظاهرة وحدها).
  final bool showUsage;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final st = _status();
    // «ما يراه الموظّف»: الخادم يخفي الدين أصلاً — وهنا حارسٌ ثانٍ فلا يُرسم شريط «دين» من بقايا كاش
    final debt = sub.hasDebt && Sees.debts ? sub.debtAbs : 0.0;
    // «الدين والرصيد بكلّ الأوضاع» (مقترح ١٩ ديسمبر): الرصيد المدفوع مقدّماً («رصيد للمشترك») بحارس الدين نفسه.
    final credit = sub.hasCredit && Sees.debts ? sub.balanceAmount : 0.0;
    if (mode == SubscriberCardMode.compact) return _compact(context, st, debt, credit);
    if (mode == SubscriberCardMode.medium) return _medium(context, st, debt, credit);

    return LookPress(child: Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(R.card),
        child: Opacity(
          opacity: sub.isDisabled ? 0.62 : 1,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
            decoration: Look.decor(BoxDecoration(
              color: selected ? AppColors.brandSoftBg : AppColors.card,
              borderRadius: BorderRadius.circular(R.card),
              border: Border.all(
                color: selected ? AppColors.brand : AppColors.controlBorder,
                width: selected ? BW.selected : BW.normal,
              ),
            )),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _identityRow(st),
                const SizedBox(height: 11),
                _planRow(context),
                // المخطّط يسحب الصفّ الثالث 3px للأعلى فيصير الفراغ 8
                // بدل 11 — تفصيلة تشدّ الصفّين معاً بصريّاً.
                const SizedBox(height: 8),
                _expiryRow(),
                if (_shownMac != null) ...[
                  const SizedBox(height: 6),
                  _lastMacRow(_shownMac!),
                ],
                if (showUsage && sub.idx != null) ...[
                  const SizedBox(height: 7),
                  _UsageRow(idx: sub.idx.toString(), company: sub.companyKey),
                ],
                if (debt > 0) ...[
                  const SizedBox(height: 11),
                  // يُعاد رسمه حين يتغيّر موعد إيقافٍ (ضبطٌ أو إلغاء من صفحة المشترك)
                  ListenableBuilder(
                    listenable: DcManualMarks.changes,
                    builder: (context, child) => _debtBar(debt),
                  ),
                ] else if (credit > 0) ...[
                  const SizedBox(height: 11),
                  _creditBar(credit),
                ] else if (_lastPayText() != null) ...[
                  const SizedBox(height: 11),
                  _lastPayBar(),
                ],
                if (onAlertConnection != null)
                  _ConnectionIssueBar(sub: sub, onAlert: onAlertConnection!),
              ],
            ),
          ),
        ),
      ),
    ));
  }

  // ─────────────────── الصفّ 1 ───────────────────

  Widget _identityRow(SubscriberStatusVisual st) {
    final days = _daysVisual();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Builder(builder: (context) {
          final tile = Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: st.bg,
              borderRadius: BorderRadius.circular(R.icon),
            ),
            child: Icon(st.icon, size: 21, color: st.color),
          );
          // «حالة تطبيق المشترك» (١١ ديسمبر — بدل الشريط فوق القائمة): شارةٌ بلون الحال على زاوية المربّع لمن عنده التطبيق وحده
          // «كل الشركات» (٢١ ديسمبر): صفّ شركةٍ بلقطة شركته — كان للمفتوحة وحدها
          return AppStatusTileBadge(idx: sub.idx, companyKey: sub.companyKey, child: tile);
        }),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    // سطران (١ ديسمبر): الاسم الطويل بشاشة ٣٢٠ بخطٍّ مكبَّر كان يُبتر («علي حسن الموس…») — يلتفّ بين كلماته؛ وما يتّسع
                    // سطراً يُرسم كما كان حرفاً.
                    child: Text(
                      Sees.nameOf(normalizeDigits(sub.fullName), sub.username),
                      style: AppType.listName(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (free) ...[
                    const SizedBox(width: 6),
                    const SubscriberFreeMark(),
                  ],
                  if (hasTelegram) ...[
                    const SizedBox(width: 6),
                    Icon(Icons.send_rounded,
                        size: 13, color: AppColors.brandAccent),
                  ],
                  if (messagesMuted) ...[
                    const SizedBox(width: 6),
                    Icon(LucideIcons.bellOff300,
                        key: const ValueKey('mx-muted'),
                        size: 13,
                        color: AppColors.textLabel,
                        semanticLabel: tl('مستثنى من الرسائل')),
                  ],
                  // «رقم الإرسال» الثاني (١٠ ديسمبر — المالك: «يميز المشترك بفد ايقونه»): أيقونةٌ رفيعة بجانب الاسم بلا سطرٍ جديد
                  ValueListenableBuilder<int>(
                    valueListenable: SubscriberContactsIndex.version,
                    builder: (context, _, __) => SubscriberContactsIndex.primaryOf(sub)
                        ? Padding(
                            padding: const EdgeInsetsDirectional.only(start: 6),
                            child: Tooltip(
                              message: tl('الرسائل للرقم الثاني'),
                              child: Icon(LucideIcons.phoneForwarded300,
                                  key: const ValueKey('sub-send-second'),
                                  size: 13,
                                  color: AppColors.textLabel,
                                  semanticLabel: tl('الرسائل للرقم الثاني')),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  // علامات الجدولة والتلقائيّ (١٧ ديسمبر) — نقرتها تشرحها؛ تُرسم حين تصل مصادرها
                  ListenableBuilder(
                    listenable: SubscriberMarks.changes,
                    builder: (context, _) => SubMarksRow(sub: sub, marks: SubscriberMarks.of(sub), onOpen: onTap),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              // «ما يراه الموظّف»: اليوزر مخفيّ عنه ⇒ الحالة وحدها
              if (!Sees.usernames)
                Row(children: [Text(st.label, style: _statusStyle(st))])
              else
                // ١ ديسمبر — المالك: «صلّحهن بالأنماط الثلاثة»: كان اليوزر يُبتر بجانب الحالة («munt…» بشاشة ٣٢٠ بخطٍّ مكبَّر).
                // يتّسع ⇒ الصفّ كما كان حرفاً؛ وإلّا اليوزر سطرٌ تحت الحالة، ويصغر إن لزم — هو اسم الدخول، يُنسخ ويُبحث به.
                LayoutBuilder(builder: (context, c) {
                  final user = Text(
                    sub.username,
                    textDirection: TextDirection.ltr,
                    style: _userStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  );
                  if (!c.hasBoundedWidth || _userFitsBeside(context, st, c.maxWidth)) {
                    return Row(
                      children: [
                        Text(st.label, style: _statusStyle(st)),
                        const SizedBox(width: 7),
                        Container(
                          width: 3,
                          height: 3,
                          decoration: BoxDecoration(
                            color: AppColors.borderStrong,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Flexible(child: user),
                      ],
                    );
                  }
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(st.label, style: _statusStyle(st)),
                      const SizedBox(height: 2),
                      // يصغر حتى ٠٫٦ ولا أصغر (FitLine): يوزرٌ طويلٌ جدّاً («abdulrahman.abdulkareem…@…») يُختصر بـ«…» على سطره
                      // الكامل بدل نصٍّ لا يُقرأ.
                      FitLine(
                        child: Text(
                          sub.username,
                          textDirection: TextDirection.ltr,
                          style: _userStyle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  );
                }),
              // «الموقع المكتوب» (٢٦ ديسمبر — المالك: «… ويظهر بورقة المشترك بكارد المشترك»): سطرٌ برمز الدبّوس حين يُكتب — يلتفّ ولا
              // يُقصّ (٨٠ حرفاً على الأكثر من الخادم)
              ValueListenableBuilder<int>(
                valueListenable: SubscriberAddressIndex.version,
                builder: (context, _, __) {
                  final a = SubscriberAddressIndex.addressOf(sub);
                  if (a == null) return const SizedBox.shrink();
                  return Padding(
                    key: const ValueKey('sub-card-address'),
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(LucideIcons.mapPin300, size: 12, color: AppColors.textLabel),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(a, style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5, height: 1.4)),
                        ),
                      ],
                    ),
                  );
                },
              ),
              // «كل الشركات»: شركة الصفّ (منها يُنفَّذ كلّ ما يخصّه)
              if (sub.companyKey != null) ...[
                const SizedBox(height: 4),
                CompanyTag(companyKey: sub.companyKey!),
              ],
            ],
          ),
        ),
        const SizedBox(width: 11),
        // نقرة البلاطة ⇒ «تفعيل» حين يُسمح ([onActivate])؛ وإلّا نقرة الكارت كما كانت
        _daysTap(
          radius: BorderRadius.circular(R.icon),
          child: Container(
            // ⚠️ سقفٌ **وأرضيّة**: كان `minWidth` وحده.
            //
            // 🐛 والبلاطة ابنٌ غير مرنٍ في الصفّ، فتُقاس بعرضٍ غير محدود
            // وتنمو إلى ما تشاء. و«منتهي الاشتراك» (السطر ٥٦٦) يوسّعها إلى
            // نحو ٩٧ نقطةً بدل ٦٢ — والفارق يُقتطع من `Expanded` الاسم
            // بجانبها. سرقةٌ لا قصّ: البلاطة سليمةٌ والاسم هو من يُقصّ.
            key: const ValueKey('sub-days-tile'),
            constraints: const BoxConstraints(minWidth: 62, maxWidth: 92),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            decoration: BoxDecoration(
              color: days.bg,
              borderRadius: BorderRadius.circular(R.icon),
              border: Border.all(color: days.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(days.big, style: AppType.daysNumber(color: days.color).copyWith(fontSize: Look.num(19))),
                const SizedBox(height: 1),
                Text(
                  days.small,
                  style: AppType.daysWord(
                    color: days.color.withValues(alpha: 0.8),
                  ),
                  maxLines: 1,
                  // ⚠️ `maxLines` بلا `overflow` تعني `clip` — بترٌ من
                  // منتصف الحرف بلا «…»، فتبدو الكلمة تامّةً وهي مبتورة.
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// شارة الأيّام قابلةٌ للنقر ⇒ «تفعيل» (المالك ١٩ ديسمبر). لا تغيّر مقاساً ولا شكلاً: [InkWell] بلا حشوة فوق الشارة نفسها، والنقرة
  /// تُحسم للأعمق فلا تصل نقرة الكارت (فتح المشترك)؛ والضغط المطوّل يبقى للكارت (وضع التحديد). بلا [onActivate] ⇒ الشارة كما كانت.
  Widget _daysTap({required Widget child, required BorderRadius radius}) {
    final activate = onActivate;
    if (activate == null) return child;
    return Semantics(
      button: true,
      label: tl('تفعيل'),
      child: InkWell(
        key: const ValueKey('sub-days-activate'),
        onTap: activate,
        borderRadius: radius,
        child: child,
      ),
    );
  }

  // ─────────────────── الصفّ 2 ───────────────────

  /// صفّ الباقة والسعر ←→ الموقع وقياسات الجهاز.
  ///
  /// 🐛 ١٤ نوفمبر (المالك: «بوضع المعلومات الهواي جاي الكتابه تطلع من الكارتات»): كان `Row` والقياسات فيه ابنٌ غير مرن —
  /// فإذا كثرت («وضع VPN»: إشارة + CCQ + الكيبل + شارة VPN) أو كبُر خطّ الهاتف أو ضاقت شاشته خرج النصّ من الكرت (٦٠ حالة
  /// بالفحص، منها شاشة ٤٨٠). الآن [SplitFitRow]: سطرٌ واحد كما كان ما اتّسع (اسم الباقة يُقصّ أوّلاً حتى بضعة أحرف)،
  /// وإلّا تنزل القياسات لسطرٍ تحته وتلتفّ فيه — والسعر لا يُدفع خارج الكرت أبداً.
  Widget _planRow(BuildContext context) {
    // «ما يراه الموظّف» (٣٠ نوفمبر): السعر مخفيّ ⇒ اسم الباقة وحده (كالسعر المجهول)
    final price = Sees.prices ? sub.price : null;
    final hasPrice = price != null && price > 0;
    final lead = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.inventory_2_rounded, size: 15, color: AppColors.textHint),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            sub.profileName ?? '—',
            style: AppType.body().copyWith(fontSize: 12.5),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
    final tail = !hasPrice
        ? const SizedBox.shrink()
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: 8),
              Container(
                width: 3,
                height: 3,
                decoration: BoxDecoration(
                  color: AppColors.grabber,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              // مرنٌ صمّامَ أمانٍ فقط (سعرٌ أعرض من الكرت كلّه) — في كلّ عرضٍ واقعيّ يأخذ مقاسه كاملاً.
              Flexible(
                child: Text(
                  '$kCurrencyCode ${formatIQD(price)}',
                  style: AppType.body(
                          color: sub.isFixedPrice
                              ? AppColors.brandAccent
                              : AppColors.textMid)
                      .copyWith(fontSize: 12.5),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // «أسعار المشتركين»: قفلٌ = سعرٌ ثابت لهذا المشترك، وتنبيهٌ
              // = باقته تغيّرت منذ التسعير (اختياريّ، لا يمنع شيئاً).
              if (sub.isFixedPrice) ...[
                const SizedBox(width: 3),
                Icon(Icons.lock_outline_rounded,
                    size: 12, color: AppColors.brandAccent),
              ] else if (sub.needsRepricing) ...[
                const SizedBox(width: 3),
                Icon(Icons.error_outline,
                    size: 12, color: AppColors.warning),
              ],
            ],
          );
    final end = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // زرّ الموقع: للوصول السريع من القائمة بلا فتح الكارت ثمّ
        // «إجراءات أخرى». يظهر فقط حين يوجد موقع محفوظ.
        if (onOpenLocation != null && sub.hasLocation) ...[
          InkResponse(
            radius: 18,
            onTap: onOpenLocation,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Icon(Icons.location_on_rounded,
                  size: 17, color: AppColors.info),
            ),
          ),
          const SizedBox(width: 4),
        ],
        Flexible(child: SubscriberNetworkMetrics(sub: sub, flow: true)),
      ],
    );
    return Container(
      padding: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.divider)),
      ),
      child: SplitFitRow(
        // الأيقونة وفاصلها (20) + ما يكفي بضعة أحرف من اسم الباقة بحجم خطّ الهاتف.
        minLead: 20 + MediaQuery.textScalerOf(context).scale(24),
        lead: lead,
        tail: tail,
        end: end,
      ),
    );
  }

  // ─────────────────── الصفّ 3 ───────────────────

  /// صفّ الانتهاء ونصّ الجلسة.
  ///
  /// ⚠️ انحدار 2026-08-29: كان الطرفان `Flexible` بنفس الوزن على سطر
  /// واحد، فيقتسمان العرض ويُقصّ «متصل منذ …» على الشاشات الضيّقة.
  /// الآن: تحت 340dp ينزل نصّ الجلسة إلى سطر ثانٍ بعرض كامل بدل أن
  /// يُقصّ. المعلومتان زمنيّتان ومستقلّتان — لا داعي لحشرهما معاً.
  Widget _expiryRow() {
    final session = _sessionVisual();
    // «مشترك بجهازين» (١٤ نوفمبر): شريحة الراوتر تقرأ ذاكرة الفحص ⇒ السطر يستمع للموجة كبقيّة قراءات الأجهزة بالكرت.
    return ListenableBuilder(
      listenable: DeviceProbeBus.tick,
      builder: (context, _) => _expiryRowFor(session),
    );
  }

  /// «مشترك بجهازين» (١٤ نوفمبر — مقترحٌ قبله المالك: «الاولية تكون للنانو وبالنسبة لوضع الراوتر فيكفي اظهار عدد المتصلين
  /// والايثر شكد يقره»): للمشترك جهازٌ ثانٍ (راوتر خلف النانو) ⇒ شريحةٌ صغيرة بنهاية سطر «متصل منذ»: المتّصلون بالراوتر · سرعة
  /// منفذه (إن قرأها)، أو «مطفي» حين لا يردّ والنانو يردّ (عند المشترك). لا جهاز ثانٍ، أو النانو لا يردّ، أو لم يُفحص بعد ⇒ لا شريحة.
  ({int? clients, String? port, bool off})? _routerChip() {
    final cfg = DeviceConfigApi.peekConfig(sub.username, company: sub.companyKey);
    if (cfg == null || !cfg.hasSecond) return null;
    final ip = sub.ipAddress?.trim();
    final r = DeviceProbeApi.peek(username: sub.username, ip: ip, company: sub.companyKey, slot: 2)?.snap?.ubnt;
    if (r != null) {
      if (!r.isRouter) return null;
      final port = (r.wanLinkMbps ?? 0) > 0 ? '${r.wanLinkMbps}M' : null;
      if (r.peerCount == null && port == null) return null;
      return (clients: r.peerCount, port: port, off: false);
    }
    if (DeviceProbeApi.peek(username: sub.username, ip: ip, company: sub.companyKey)?.snap == null) return null;
    final why = DeviceProbeApi.issueFor(username: sub.username, ip: ip ?? '', company: sub.companyKey, slot: 2);
    return why?.issue == ProbeIssue.unreachable ? (clients: null, port: null, off: true) : null;
  }

  Widget _expiryRowFor(SubscriberSessionVisual? session) {
    final router = session == null ? null : _routerChip();
    return LayoutBuilder(
      builder: (context, c) {
        final labelStyle = AppType.body(color: AppColors.textLabel).copyWith(fontSize: 12.5);
        final dateStyle = AppType.body().copyWith(fontSize: 12.5, fontWeight: FontWeight.w600);
        final dateText = _formatExpiry(sub.parsedExpiration);
        var stacked = session != null && c.maxWidth < 340;
        // عرض منطقة نصّ الجلسة على السطر المشترك: حصّتها المعتادة (٤ من ٩)، أو أوسع بقدر حاجتها حين يتّسع السطر للاثنين.
        var sessionRegion = (c.maxWidth - 8) * 4 / 9;
        if (session != null && !stacked) {
          // 🐛 ١٤ نوفمبر (المالك: «بوضع المعلومات الهواي جاي الكتابه تطلع من الكارتات»): العتبة وحدها لا ترى حجم خطّ
          // الهاتف ولا طول النصّ — على 412/430 بخطٍّ كبير، وعلى أيّ عرضٍ بمدّة اتّصالٍ طويلة، كان التاريخ و«متصل منذ…»
          // يُقصّان بـ«…». الآن بالقياس: كلٌّ في حصّته ⇒ كما كان؛ يتّسعان معاً ⇒ سطرٌ واحد ومنطقة الجلسة بقدر حاجتها؛
          // وإلّا ينزل نصّ الجلسة لسطره (كما الهواتف الضيّقة).
          final wE = 15 + 6 + _textWidth(context, tl('ينتهي'), labelStyle) + 6 + _textWidth(context, dateText, dateStyle);
          // شريحة الراوتر جزءٌ من «مجموعة الجلسة» في القياس نفسه (لا يُقصّ لها نصّ، ولا يكبر بها الكرت — ارتفاعها سطر الجلسة)
          final wChip = router == null ? 0.0 : 6 + routerChipWidth(context, router);
          final wS = 14 + 5 + _textWidth(context, session.text, AppType.muted(color: session.color).copyWith(fontSize: 11.5)) + wChip;
          if (wE + 8 + wS + 1 > c.maxWidth) {
            stacked = true;
          } else if (wS + 1 > sessionRegion) {
            sessionRegion = wS + 1; // الجلسة أطول من حصّتها ⇒ تأخذ حاجتها (والتاريخ يتّسع فيما بقي — المجموع يتّسع)
          } else if (wE + 1 > c.maxWidth - 8 - sessionRegion) {
            final left = c.maxWidth - 8 - wE - 1; // التاريخ أطول من حصّته ⇒ تضيق منطقة الجلسة إلى ما بقي
            sessionRegion = left > wS + 1 ? left : wS + 1;
          }
        }
        final expiry = Row(
          children: [
            Icon(Icons.event_rounded, size: 15, color: AppColors.textHint),
            const SizedBox(width: 6),
            Text(tl('ينتهي'), style: labelStyle),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                dateText,
                textDirection: TextDirection.ltr,
                style: dateStyle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );
        if (session == null) return expiry;
        final sessionText = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(session.icon, size: 14, color: session.color),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                session.text,
                style: AppType.muted(color: session.color)
                    .copyWith(fontSize: 11.5),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );
        final sessionRow = router == null
            ? sessionText
            : Row(
                children: [
                  Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: sessionText)),
                  const SizedBox(width: 6),
                  RouterChip(router),
                ],
              );
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              expiry,
              const SizedBox(height: 5),
              sessionRow,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: expiry),
            const SizedBox(width: 8),
            SizedBox(
              width: sessionRegion,
              child: Align(alignment: AlignmentDirectional.centerStart, child: sessionRow),
            ),
          ],
        );
      },
    );
  }

  /// آخر MAC للمشترك **غير المتّصل** — آخر جهازٍ اتّصل به (كشارة الويب)،
  /// من صفّ القائمة ([Subscriber.lastMac]). المتّصل لا يُعرض له: جلسته الحيّة
  /// تقول جهازه.
  String? get _shownMac {
    if (sub.isOnline) return null;
    final m = sub.lastMac?.trim() ?? '';
    return m.isEmpty ? null : m;
  }

  /// «آخر جهاز  68:FF:7B:8A:CD:11» — بنبرة صفّ الانتهاء فوقه.
  Widget _lastMacRow(String mac) {
    return Row(
      children: [
        Icon(Icons.memory_rounded, size: 15, color: AppColors.textHint),
        const SizedBox(width: 6),
        Text(
          tl('آخر جهاز'),
          style: AppType.body(color: AppColors.textLabel)
              .copyWith(fontSize: 12.5),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            mac,
            textDirection: TextDirection.ltr,
            style: AppType.body(color: AppColors.textMid)
                .copyWith(fontSize: 12.5, fontWeight: FontWeight.w600),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  // ─────────────────── الصفّ 4 ───────────────────

  Widget _debtBar(double debt) {
    // ⚠️ انحدار 2026-08-29: كان `Spacer()` بين المبلغ والزرّين، وكلاهما
    // مرن بنفس الوزن — فيقتسمان الفراغ ويُقصّ المبلغ («دين …»). الآن
    // المجموعة النصّيّة `Expanded` وحدها، والزرّان بمقاسهما الطبيعي:
    // في الـRow تأخذ العناصر غير المرنة مقاسها أوّلاً ثمّ يذهب الباقي
    // للمرنة — فيحصل النصّ على كلّ ما تبقّى بالضبط.
    //
    // وعلى الشاشات الضيّقة يسقط نصّ الزرّين وتبقى الأيقونة وحدها بدل
    // أن يُقصّ المبلغ — المبلغ معلومة والزرّ إجراء معروف بأيقونته.
    final age = DebtAge.of(sub);
    // «إيقاف بتاريخ» (١٠ ديسمبر): موعده المعلّق ⇒ «⏱ ينطفي 12/15» بجانب المبلغ كشارة أيّام الدين — وصفّ «كل الشركات» بمواعيد شركته (٢١ ديسمبر)
    final timer = DcManualMarks.ofFor(sub.companyKey, idx: sub.idx?.toString(), username: sub.username);
    return LayoutBuilder(
      builder: (context, c) {
        final labelStyle = AppType.body(color: AppColors.dangerOnSoft);
        final amountText = '$kCurrencyCode ${formatIQD(debt)}';
        final amountStyle = AppType.bodyStrong(color: AppColors.error).copyWith(fontWeight: FontWeight.w700);
        final amountNeed = _textWidth(context, tl('دين'), labelStyle) + 7 + _textWidth(context, amountText, amountStyle);
        // ما يبقى للمبلغ (وشارة عمره) بعد الأيقونة والزرّين — بنصّيهما أو بأيقونتيهما وحدهما.
        double freeFor(bool iconsOnly) {
          var free = c.maxWidth - 2 - 24 - 16 - 7 - 7;
          if (onSendDebtReminder != null) free -= _MiniButton.widthOf(context, iconsOnly ? '' : tl('تذكير دين'), filled: false) + 7;
          if (onPayDebt != null) free -= _MiniButton.widthOf(context, iconsOnly ? '' : tl('تسديد'), filled: true);
          return free;
        }

        // 🐛 ١٤ نوفمبر: العتبة وحدها (330) لا ترى حجم خطّ الهاتف ولا طول المبلغ — «1,250,000 د.ع» كان يُقصّ على 412/430
        // بخطٍّ كبير والزرّان بنصّيهما. المبلغ أوّلاً: لا يتّسع كاملاً ⇒ يسقط نصّ الزرّين كما على الشاشات الضيّقة.
        final tight = c.maxWidth < 330 || amountNeed + 2 > freeFor(false);
        // «أيّام الدين» (المالك ٣٠ أكتوبر: «ياخذ من الوجدت مساحه»): بجانب المبلغ حين يتّسعان **كاملين** — المساحة
        // مقيسةٌ لا مفترضة (عرض الشريط ناقص الأيقونة والزرّين بنصّيهما)، فرقمٌ كبير بجانب شارةٍ طويلة لا يُقصّ أبداً؛
        // وإلّا سطرٌ رفيع تحته داخل الشريط نفسه بحشوةٍ أقلّ — لا شريط جديد، والكرت يطول بضع نقاطٍ فقط.
        final pills = <Widget>[
          if (age != null) DebtAgePill(age: age, dense: true),
          if (timer != null) DcmTimerPill(item: timer, dense: true),
        ];
        var ageInline = false;
        if (pills.isNotEmpty) {
          var need = amountNeed;
          if (age != null) need += 8 + DebtAgePill.widthOf(context, age, dense: true);
          if (timer != null) need += 8 + DcmTimerPill.widthOf(context, timer, dense: true);
          ageInline = need + 2 <= freeFor(tight);
        }
        final ageStacked = pills.isNotEmpty && !ageInline;
        final amountRow = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tl('دين'), style: labelStyle),
            const SizedBox(width: 7),
            // مبلغ مالٍ لا يُقصّ بـ«…» أبداً (يُقرأ رقماً آخر): إن ضاق عنه السطر حتى بعد إسقاط نصّ الزرّين يصغر قليلاً كاملاً.
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(amountText, style: amountStyle, maxLines: 1),
              ),
            ),
          ],
        );
        return Container(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: ageStacked ? 5 : 9),
          decoration: BoxDecoration(
            color: AppColors.dangerSoftBg,
            borderRadius: BorderRadius.circular(R.icon),
            border: Border.all(color: AppColors.dangerSoftBorder),
          ),
          child: Row(
            children: [
              Icon(Icons.credit_card_rounded,
                  size: 16, color: AppColors.dangerOnSoft),
              const SizedBox(width: 7),
              Expanded(
                child: pills.isEmpty
                    ? amountRow
                    : ageInline
                        ? Row(
                            children: [
                              Flexible(child: amountRow),
                              for (final p in pills) ...[const SizedBox(width: 8), p],
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              amountRow,
                              const SizedBox(height: 2),
                              Wrap(spacing: 6, runSpacing: 2, children: pills),
                            ],
                          ),
              ),
              const SizedBox(width: 7),
              if (onSendDebtReminder != null) ...[
                _MiniButton(
                  label: tight ? '' : tl('تذكير دين'),
                  icon: Icons.notifications_active_rounded,
                  filled: false,
                  color: AppColors.warning,
                  borderColor: AppColors.warningSoftBorder,
                  onTap: onSendDebtReminder!,
                ),
                const SizedBox(width: 7),
              ],
              if (onPayDebt != null)
                _MiniButton(
                  label: tight ? '' : tl('تسديد'),
                  icon: Icons.payments_rounded,
                  filled: true,
                  color: AppColors.errorFill,
                  onTap: onPayDebt!,
                ),
            ],
          ),
        );
      },
    );
  }

  /// «رصيد للمشترك» (مقترح ١٩ ديسمبر): شريطٌ أخضر بمكان شريط الدين — المبلغ كاملاً لا يُقصّ (يصغر قليلاً إن ضاق).
  Widget _creditBar(double credit) {
    return Container(
      key: const ValueKey('sub-credit-bar'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.successSoftBg,
        borderRadius: BorderRadius.circular(R.icon),
        border: Border.all(color: AppColors.successSoftBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.account_balance_wallet_rounded, size: 16, color: AppColors.success),
          const SizedBox(width: 8),
          Text(tl('رصيد للمشترك'), style: AppType.body(), maxLines: 1),
          const SizedBox(width: 8),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('$kCurrencyCode ${formatIQD(credit)}',
                    maxLines: 1,
                    style: AppType.bodyStrong(color: AppColors.success).copyWith(fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _lastPayBar() {
    final amount = _lastPayAmount();
    // 🐛 انحدار ٢٠٢٦-٠٩-٠٤ (لقطة المستخدم): «تسديد دين قبل 22…» مقصوصاً
    // عند الرقم، وإلى جانبه فراغٌ واسع ثمّ المبلغ.
    //
    // السبب `Spacer()` كان هنا. و`Spacer` **هو** `Expanded(flex: 1)`،
    // فيقتسم الفراغ الحرّ مع `Flexible(flex: 1)` بالتساوي: قِيس عند
    // ٣٦٠px فنال النصّ ٥٩٫٨ نقطة وهو يحتاج ٢٢٥٫٥.
    //
    // ⚠️ وهذا **العطل نفسه** الذي أُصلح في `_debtBar` أعلاه يوم
    // ٢٠٢٦-٠٨-٢٩ — بقي في توأمه أسفله. فحين يُصلَح نمطٌ في دالّة،
    // تُفتّش أخواتها في الملفّ نفسه قبل إغلاق الأمر.
    //
    // والعلاج: `Expanded` وحده مرناً. في الـ`Row` تأخذ العناصر غير
    // المرنة مقاسها الطبيعيّ أوّلاً، ثمّ يذهب **كلّ** الباقي للمرن —
    // فالمبلغ كاملٌ دائماً والنصّ يأخذ ما تبقّى بالضبط، بلا فراغٍ ميّت.
    //
    // الحارس: `test/text_truncation_test.dart` (يسقط على النسخة القديمة).
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.successSoftBg,
        borderRadius: BorderRadius.circular(R.icon),
        border: Border.all(color: AppColors.successSoftBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.task_alt_rounded, size: 16, color: AppColors.success),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _lastPayText()!,
              style: AppType.body(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (amount != null) ...[
            const SizedBox(width: 8),
            Text(
              '$kCurrencyCode ${formatIQD(amount)}',
              style: AppType.bodyStrong(color: AppColors.success)
                  .copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ],
      ),
    );
  }

  // ─────────────────── منطق العرض ───────────────────

  /// حالة الصفّ — **سبع تركيبات** كما في v1، لا أربع.
  ///
  /// ⚠️ انحدار 2026-08-29 (بلاغ المستخدم): إعادة التصميم اختصرت الحالة
  /// إلى أربع فضاعت ثلاث معلومات كان المدير يقرؤها من اللون وحده. الرمز
  /// يحمل **بعدين مستقلّين** لا بعداً واحداً:
  ///   • **الأيقونة** = الاتصال اللحظي (wifi / wifiOff / block).
  ///   • **اللون** = حالة الاشتراك (فعّال / قارب الانتهاء / منتهي)،
  ///     ويتغيّر معناه حسب الاتصال.
  ///
  /// الجدول الأصلي (subscriber_card.dart:498-511 قبل حذفه):
  /// | الحالة | اللون |
  /// |---|---|
  /// | معطّل | رمادي |
  /// | متصل + فعّال | **أزرق** (`info`) |
  /// | متصل + قارب الانتهاء | كهرماني |
  /// | متصل + منتهي | **بنفسجي** (`anomaly`) — تناقض يستحقّ لوناً خاصّاً |
  /// | غير متصل + فعّال | **أخضر** (`success`) |
  /// | غير متصل + قارب الانتهاء | كهرماني |
  /// | غير متصل + منتهي | أحمر |
  ///
  /// لماذا الأزرق للمتصل والأخضر لغير المتصل (وهو ما يبدو مقلوباً):
  /// الأخضر هنا يعني «اشتراكه سليم» لا «متصل الآن»، والأزرق يعني «متصل
  /// الآن». مشترك سليم غير متصل حالة طبيعيّة تماماً، ومشترك منتهٍ لكنّه
  /// متصل حالة شاذّة — ولذلك لها لونها الخاصّ.
  SubscriberStatusVisual _status() => statusOf(sub);

  TextStyle _statusStyle(SubscriberStatusVisual st) =>
      AppType.body(color: st.color).copyWith(fontSize: 12.5, fontWeight: FontWeight.w600);

  TextStyle get _userStyle => AppType.body(color: AppColors.textLabel).copyWith(fontSize: 12.5);

  /// الحالة + «•» + اليوزر بعرضيهما الكاملين (خطّ التطبيق المختار وتكبير خطّ الهاتف) — هل تتّسع في [width] سطراً واحداً؟
  bool _userFitsBeside(BuildContext context, SubscriberStatusVisual st, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    // كما يرسمه Text: النمط فوق نمط النصّ المحيط (تباعد حروف الثيم) — بدونه نقص القياس ~٢٫٥ بكسل فبُتر ما «اتّسع».
    final base = DefaultTextStyle.of(context).style;
    double w(String t, TextStyle style, TextDirection dir) {
      final tp = TextPainter(text: TextSpan(text: t, style: base.merge(style)), textDirection: dir, textScaler: scaler, maxLines: 1)
        ..layout();
      final out = tp.width;
      tp.dispose();
      return out;
    }

    // وهامش بكسل: على الحافّة ينزل سطراً أسلم.
    return w(st.label, _statusStyle(st), Directionality.of(context)) + 7 + 3 + 7 + w(sub.username, _userStyle, TextDirection.ltr) <=
        width - 1;
  }

  /// كلمة «المعطّل»: «موقوف» لمشترك المشروع الوطنيّ (معلّقٌ في بوّابته — ١ نوفمبر)، وإلّا «معطّل». صفّ «كل الشركات» من شركةٍ
  /// أخرى بكلمته العامّة.
  static String disabledWord(Subscriber sub) =>
      sub.companyKey == null && ProviderService.togglesAsSuspend ? tl('موقوف') : tl('معطّل');

  /// حالة المشترك (اللون والأيقونة والتسمية) — يستعملها صفّ جدول الحاسبة أيضاً.
  static SubscriberStatusVisual statusOf(Subscriber sub) {
    if (sub.isDisabled) {
      return SubscriberStatusVisual(disabledWord(sub), Icons.block_rounded, AppColors.textLabel,
          AppColors.surfaceDisabled);
    }
    if (sub.isOnline) {
      if (sub.isExpired) {
        return SubscriberStatusVisual(tl('منتهي · متصل'), Icons.wifi_rounded,
            AppColors.anomaly, AppColors.anomalySoftBg);
      }
      if (sub.isNearExpiry) {
        // `warning` لا `warningFill`: الثاني ثابت #97650B فلا يُرى على
        // سطح داكن (2.16:1)، والأوّل يفتح ليلاً إلى #E0B457.
        return SubscriberStatusVisual(tl('متصل'), Icons.wifi_rounded, AppColors.warning,
            AppColors.warningSoftBg);
      }
      // خلفيّة زرقاء لا خضراء: كانت `brandSoftBg` تحت أيقونة زرقاء
      // فبدا المربّع «غير ملوّن» بينما نظائره ملوّنة (بلاغ 2026-08-30).
      return SubscriberStatusVisual(
          tl('متصل'), Icons.wifi_rounded, AppColors.info, AppColors.infoSoftBg);
    }
    if (sub.isExpired) {
      return SubscriberStatusVisual(tl('منتهي'), Icons.wifi_off_rounded, AppColors.error,
          AppColors.dangerSoftBg);
    }
    if (sub.isNearExpiry) {
      return SubscriberStatusVisual(tl('غير متصل'), Icons.wifi_off_rounded,
          AppColors.warning, AppColors.warningSoftBg);
    }
    return SubscriberStatusVisual(tl('غير متصل'), Icons.wifi_off_rounded, AppColors.success,
        AppColors.successSoftBg);
  }

  /// بلاطة الأيّام. تُحسب من `parsedExpiration` — لا من `remainingDays`
  /// (SAS4 يقرّب لأعلى: 31 يوماً لباقة 30).
  SubscriberDaysVisual _daysVisual() => daysOf(sub);

  /// بلاطة الأيّام — يستعملها صفّ جدول الحاسبة أيضاً.
  static SubscriberDaysVisual daysOf(Subscriber sub) {
    if (sub.isDisabled) {
      return SubscriberDaysVisual('—', disabledWord(sub), AppColors.textLabel,
          AppColors.surfaceDisabled, AppColors.border);
    }
    final exp = sub.parsedExpiration;
    if (exp == null) {
      return SubscriberDaysVisual('—', '', AppColors.textLabel,
          AppColors.surfaceDisabled, AppColors.border);
    }
    final now = DateTime.now();
    final diff = exp.difference(now);
    if (diff.isNegative) {
      // «منتهي» لا «منتهي الاشتراك»: البلاطة مصمَّمةٌ لكلمةٍ تحت رقم،
      // والطويلة توسّعها فتأكل من اسم المشترك. وهي الكلمة نفسها
      // المستعملة في شارة الحالة في شاشة التفاصيل — فاتّسق الاثنان.
      return SubscriberDaysVisual('0', tl('منتهي'), AppColors.error,
          AppColors.dangerSoftBg, AppColors.dangerSoftBorder);
    }
    final days = diff.inDays;
    if (days == 0) {
      // آخر يوم: الساعات أنفع من «0 يوم» — المدير يريد أن يعرف
      // إن بقيت 5 ساعات أو 30 دقيقة.
      final h = diff.inHours;
      return SubscriberDaysVisual(
        h > 0 ? '$h' : '${diff.inMinutes}',
        h > 0 ? tl('ساعة متبقية') : tl('دقيقة متبقية'),
        AppColors.error,
        AppColors.dangerSoftBg,
        AppColors.dangerSoftBorder,
      );
    }
    final word = days == 1 ? tl('يوم متبقي') : tl('أيام متبقية');
    if (days <= 1) {
      return SubscriberDaysVisual('$days', word, AppColors.error, AppColors.dangerSoftBg,
          AppColors.dangerSoftBorder);
    }
    if (days <= 7) {
      return SubscriberDaysVisual('$days', word, AppColors.warning,
          AppColors.warningSoftBg, AppColors.warningSoftBorder);
    }
    return SubscriberDaysVisual('$days', word, AppColors.success, AppColors.brandSoftBg,
        AppColors.brandSoftBorder);
  }

  /// نصّ الجلسة. متّصل ⇒ «متصل منذ …» أخضر بأيقونة ساعة؛ غير متّصل ⇒
  /// «آخر اتصال قبل …» رمادي بأيقونة سجلّ.
  SubscriberSessionVisual? _sessionVisual() => sessionOf(sub);

  /// نصّ الجلسة (متصل منذ / آخر اتصال) — يستعمله صفّ جدول الحاسبة أيضاً.
  static SubscriberSessionVisual? sessionOf(Subscriber sub) {
    if (sub.isOnline) {
      final secs = sub.sessionTime;
      if (secs == null || secs <= 0) return null;
      return SubscriberSessionVisual(
        tl('متصل منذ {0}', [_humanDuration(secs)]),
        Icons.schedule_rounded,
        AppColors.success,
      );
    }
    final last = sub.lastOnline;
    if (last == null || last.trim().isEmpty) return null;
    // ⚠️ **لا `parseServerUtc` هنا** — خلافاً لـ`_lastPayText` أسفله.
    //
    // `last_online` يأتي من ردّ SAS4 كما هو (server.js:10804 يوسمه
    // صراحةً `SAS4: data.last_online`)، وتوقيتُ الساس بغداد لا UTC.
    // فوسمُه Z يُقدّمه ثلاث ساعات ويجعل متّصلاً الآن يبدو متّصلاً منذ
    // ثلاث. حقلان في ملفٍّ واحد ومصدران مختلفان.
    final t = parseSasLocal(last);
    if (t == null) return null;
    final mins = DateTime.now().difference(t).inMinutes;
    if (mins < 0) return null;
    return SubscriberSessionVisual(
      tl('آخر اتصال {0}', [humanMinutesAgo(mins)]),
      Icons.history_rounded,
      AppColors.textLabel,
    );
  }

  String? _lastPayText() {
    final p = lastPayment;
    if (p == null) return null;
    final el = ProviderService.isEarthlink ||
        ActiveCompany.current?.sasCode == 'earthlink';
    final verb = lastMovementVerb(p, earthlink: el);
    // بلا وقتٍ يُقرأ: الساس «آخر تسديد» كما كان، وايرث لنك فعلُ حركته وحده.
    final undated = el ? verb : tl('آخر تسديد');
    final raw = (p['date'] ?? p['created_at'] ?? p['payment_date'])?.toString();
    if (raw == null || raw.isEmpty) return undated;
    // 🐛 هذا بالضبط ما بلّغ عنه المستخدم ٢٠٢٦-٠٩-٠٤: «تسديد دين منذ:
    // يقرأ ٣ ساعات حتّى لو هسّة سدّدته».
    //
    // تُتبّع الحقل كاملاً: `/api/subscribers/last-payments/:adminId`
    // → `db.getLastSubscriberFinancialMovements` → `activity_logs.created_at`
    // — جدولُنا، وقيمُه UTC. فقراءتُه محلّيّاً تُقدّم العدّاد ثلاث ساعات.
    final t = parseServerUtc(raw);
    if (t == null) return undated;
    final mins = DateTime.now().difference(t).inMinutes;
    if (mins < 0) return undated;
    return '$verb ${humanMinutesAgo(mins)}';
  }

  double? _lastPayAmount() {
    final p = lastPayment;
    if (p == null) return null;
    final v = p['amount'] ?? p['value'] ?? p['paid'];
    if (v == null) return null;
    final d = v is num ? v.toDouble() : double.tryParse(v.toString());
    if (d == null || d == 0) return null;
    return d.abs();
  }

  // ─────────────── «عرض المشتركين»: متوسط ومختصر (١٥ ديسمبر) ───────────────

  /// متوسط: صفّ الهويّة كما بالكارت حرفاً (الحالة · الاسم · الحالة واليوزر · بلاطة الأيّام) + سطر الدين للمدين وحده (المبلغ وعمره
  /// وموعد الإيقاف). الباقة والانتهاء والجلسة وزرّا الدين في صفحة المشترك — نقرةٌ عليه. شريط «تنبيه المشترك» و«عرض الاستهلاك» كما
  /// بالكارت (لا يظهران إلّا حين يلزمان).
  Widget _medium(BuildContext context, SubscriberStatusVisual st, double debt, double credit) {
    return LookPress(child: Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(R.card),
        child: Opacity(
          opacity: sub.isDisabled ? 0.62 : 1,
          child: Container(
            padding: const EdgeInsets.fromLTRB(15, 12, 15, 12),
            decoration: Look.decor(BoxDecoration(
              color: selected ? AppColors.brandSoftBg : AppColors.card,
              borderRadius: BorderRadius.circular(R.card),
              border: Border.all(
                color: selected ? AppColors.brand : AppColors.controlBorder,
                width: selected ? BW.selected : BW.normal,
              ),
            )),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _identityRow(st),
                if (debt > 0) ...[
                  const SizedBox(height: 10),
                  Padding(
                    // تحت عمود الاسم: مربّع الحالة (٤٠) وفاصله (١١)
                    padding: const EdgeInsetsDirectional.only(start: 51),
                    child: ListenableBuilder(
                      listenable: DcManualMarks.changes,
                      builder: (context, child) => _mediumDebtLine(context, debt),
                    ),
                  ),
                ] else if (credit > 0) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 51),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: _CreditPill(amount: credit, dense: false),
                    ),
                  ),
                ],
                if (showUsage && sub.idx != null) ...[
                  const SizedBox(height: 8),
                  _UsageRow(idx: sub.idx.toString(), company: sub.companyKey),
                ],
                if (onAlertConnection != null) _ConnectionIssueBar(sub: sub, onAlert: onAlertConnection!),
              ],
            ),
          ),
        ),
      ),
    ));
  }

  /// متوسط: شارات الدين ثمّ «تذكير» و«تسديد» بنهاية السطر نفسه (المالك ١٩ ديسمبر: «العمليات المهمة»… «حتى لو تصغر المحتوى»).
  /// أربع درجاتٍ بالقياس — السطر لا يطول ما أمكن، ولا شيء يُقصّ: (١) الشارات كاملة + الزرّان بنصّيهما ⇒ (٢) الزرّان أيقونتين ⇒
  /// (٣) شارة المبلغ مختصرة (بلا IQD كالمختصر) ⇒ (٤) الزرّان بسطرٍ تحت الشارات (320 × خطٌّ كبير). بلا صلاحيّتهما ⇒ الشارات وحدها كما كانت.
  Widget _mediumDebtLine(BuildContext context, double debt) {
    Widget pills({required bool dense}) => Wrap(
          spacing: 6,
          runSpacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: _debtPills(debt, dense: dense),
        );
    if (onSendDebtReminder == null && onPayDebt == null) return pills(dense: false);
    return LayoutBuilder(builder: (context, c) {
      double buttons(bool iconsOnly) {
        var w = 0.0;
        if (onSendDebtReminder != null) w += _MiniButton.widthOf(context, iconsOnly ? '' : tl('تذكير'), filled: false);
        if (onSendDebtReminder != null && onPayDebt != null) w += 6;
        if (onPayDebt != null) w += _MiniButton.widthOf(context, iconsOnly ? '' : tl('تسديد'), filled: true);
        return w;
      }

      final age = DebtAge.of(sub);
      final timer = DcManualMarks.ofFor(sub.companyKey, idx: sub.idx?.toString(), username: sub.username);
      double pillsW(bool dense) =>
          _DebtPill.widthOf(context, debt, dense: dense) +
          (age != null ? 6 + DebtAgePill.widthOf(context, age, dense: true) : 0) +
          (timer != null ? 6 + DcmTimerPill.widthOf(context, timer, dense: true) : 0);
      // بلا هامشٍ زائد (القياس يطابق الرسم): تقديرٌ أقصر قليلاً من الحقيقة يلفّ الشارات سطراً ولا يفيض — الزرّان بمقاسهما.
      final room = c.maxWidth;
      const gap = 6.0;
      final (inline, dense, iconsOnly) = pillsW(false) + gap + buttons(false) <= room
          ? (true, false, false)
          : pillsW(false) + gap + buttons(true) <= room
              ? (true, false, true)
              : pillsW(true) + gap + buttons(true) <= room
                  ? (true, true, true)
                  : (false, false, buttons(false) > room);
      final row = <Widget>[
        if (onSendDebtReminder != null) ...[
          _MiniButton(
            label: iconsOnly ? '' : tl('تذكير'),
            icon: Icons.notifications_active_rounded,
            filled: false,
            color: AppColors.warning,
            borderColor: AppColors.warningSoftBorder,
            onTap: onSendDebtReminder!,
          ),
          if (onPayDebt != null) const SizedBox(width: 6),
        ],
        if (onPayDebt != null)
          _MiniButton(
            label: iconsOnly ? '' : tl('تسديد'),
            icon: Icons.payments_rounded,
            filled: true,
            color: AppColors.errorFill,
            onTap: onPayDebt!,
          ),
      ];
      if (inline) {
        return Row(children: [Expanded(child: pills(dense: dense)), const SizedBox(width: gap), ...row]);
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [pills(dense: false), const SizedBox(height: 6), Row(mainAxisAlignment: MainAxisAlignment.end, children: row)],
      );
    });
  }

  /// شارة الدين وأخواتها بالمتوسط والمختصر: المبلغ (أحمر، لا يُقصّ أبداً) ثمّ عمر الدين وموعد الإيقاف كشريط الكارت.
  List<Widget> _debtPills(double debt, {required bool dense}) {
    final age = DebtAge.of(sub);
    final timer = DcManualMarks.ofFor(sub.companyKey, idx: sub.idx?.toString(), username: sub.username);
    return [
      _DebtPill(amount: debt, dense: dense),
      if (age != null) DebtAgePill(age: age, dense: true),
      if (timer != null) DcmTimerPill(item: timer, dense: true),
    ];
  }

  /// مختصر: سطرٌ واحد بلا صندوق — [الحالة] الاسم … الدين · الأيّام، داخل لوحةٍ واحدة ترسمها القائمة بخطوطٍ شعريّة.
  /// الاسم الطويل يلتفّ لسطرٍ ثانٍ (لا يُقصّ)، والدين ينزل تحت الاسم حين لا يتّسع بجانبه (شاشةٌ ضيّقة أو خطٌّ كبير)، والأيّام
  /// عمودٌ واحد بنهاية كلّ سطر (حافّةٌ واحدة تُقرأ نزولاً).
  Widget _compact(BuildContext context, SubscriberStatusVisual st, double debt, double credit) {
    final days = _compactDays();
    final name = Sees.nameOf(normalizeDigits(sub.fullName), sub.username);
    Widget tile = Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(color: st.bg, borderRadius: BorderRadius.circular(R.sm)),
      child: Icon(st.icon, size: 17, color: st.color),
    );
    // «حالة تطبيق المشترك» على زاوية المربّع كالكارت
    tile = AppStatusTileBadge(idx: sub.idx, companyKey: sub.companyKey, child: tile);
    return LookPress(child: Material(
      color: selected ? AppColors.brandSoftBg : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Opacity(
          opacity: sub.isDisabled ? 0.62 : 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    tile,
                    const SizedBox(width: 11),
                    Expanded(
                      // «رقم الإرسال» الثاني يُعرف بعد تحميل الفهرس ⇒ يُعاد الرسم معه كالكارت
                      child: ListenableBuilder(
                        listenable: Listenable.merge([SubscriberContactsIndex.version, SubscriberMarks.changes]),
                        builder: (context, _) => LayoutBuilder(
                          builder: (context, c) => _compactBody(context, c.maxWidth, name, debt, credit),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    // نقرتها ⇒ «تفعيل» كبلاطة الكارت؛ وشارة الدين بجانب الاسم ⇒ «تسديد» — هدفان منفصلان لا يتداخلان
                    _daysTap(
                      radius: BorderRadius.circular(R.sm),
                      child: _DaysPill(text: days.text, visual: days.visual),
                    ),
                  ],
                ),
                if (showUsage && sub.idx != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 43, top: 6),
                    child: _UsageRow(idx: sub.idx.toString(), company: sub.companyKey),
                  ),
                if (onAlertConnection != null) _ConnectionIssueBar(sub: sub, onAlert: onAlertConnection!),
              ],
            ),
          ),
        ),
      ),
    ));
  }

  /// الاسم وشاراته الصغيرة، والدين بجانبه أو تحته، وشركة الصفّ تحته في «كل الشركات». المختصر يكتفي بالمبلغ — عمر الدين وموعد
  /// الإيقاف في الكارت والمتوسط وصفحة المشترك.
  Widget _compactBody(BuildContext context, double maxWidth, String name, double debt, double credit) {
    final nameStyle = AppType.listName();
    final marks = <Widget>[
      if (free) const SubscriberFreeMark(),
      if (hasTelegram) Icon(Icons.send_rounded, size: 13, color: AppColors.brandAccent),
      if (messagesMuted)
        Icon(LucideIcons.bellOff300,
            key: const ValueKey('mx-muted'), size: 13, color: AppColors.textLabel, semanticLabel: tl('مستثنى من الرسائل')),
      if (SubscriberContactsIndex.primaryOf(sub))
        Icon(LucideIcons.phoneForwarded300,
            key: const ValueKey('sub-send-second'),
            size: 13,
            color: AppColors.textLabel,
            semanticLabel: tl('الرسائل للرقم الثاني')),
    ];
    final sched = SubscriberMarks.of(sub);
    final nameRow = Row(
      children: [
        Flexible(child: Text(name, style: nameStyle, maxLines: 2, overflow: TextOverflow.ellipsis)),
        for (final m in marks) ...[const SizedBox(width: 5), m],
        if (sched.isNotEmpty) SubMarksRow(sub: sub, marks: sched, onOpen: onTap, gap: 5),
      ],
    );
    final company = sub.companyKey == null ? null : CompanyTag(companyKey: sub.companyKey!);
    Widget withCompany(Widget w) => company == null
        ? w
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [w, const SizedBox(height: 3), company],
          );
    if (debt <= 0 && credit <= 0) return withCompany(nameRow);
    // الدين (نقرةٌ ⇒ «تسديد» حين يُسمح) أو «رصيد للمشترك» بالأخضر — مقترح ١٩ ديسمبر
    final Widget pill = debt > 0
        ? (onPayDebt == null
            ? _DebtPill(amount: debt, dense: true)
            : Semantics(
                button: true,
                label: tl('تسديد'),
                child: InkWell(
                  onTap: onPayDebt,
                  borderRadius: BorderRadius.circular(R.pill),
                  child: _DebtPill(amount: debt, dense: true),
                ),
              ))
        : _CreditPill(amount: credit, dense: true);
    final pillW = debt > 0 ? _DebtPill.widthOf(context, debt, dense: true) : _CreditPill.widthOf(context, credit, dense: true);
    // بجانب الاسم ما اتّسع الاسم كاملاً سطراً واحداً والشارة كاملةً؛ وإلّا تحته
    final need = _textWidth(context, name, nameStyle) + marks.length * 18 + SubMarksRow.widthOf(sched.length, gap: 5) + 8 + pillW;
    if (need <= maxWidth - 1) {
      return withCompany(Row(children: [Expanded(child: nameRow), const SizedBox(width: 8), pill]));
    }
    return withCompany(Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [nameRow, const SizedBox(height: 4), pill],
    ));
  }

  /// الأيّام للمختصر بسطرٍ واحد وبألوان بلاطة الكارت: «40 يوماً»، «يومين»، «5 ساعات»، «منتهي»، أو «معطّل».
  ({String text, SubscriberDaysVisual visual}) _compactDays() {
    final v = daysOf(sub);
    if (sub.isDisabled) return (text: disabledWord(sub), visual: v);
    final exp = sub.parsedExpiration;
    if (exp == null) return (text: '—', visual: v);
    final diff = exp.difference(DateTime.now());
    if (diff.isNegative) return (text: tl('منتهي'), visual: v);
    if (diff.inDays == 0) {
      final h = diff.inHours;
      return (text: h > 0 ? arHours(h) : arMinutes(diff.inMinutes), visual: v);
    }
    final d = diff.inDays;
    return (text: d == 1 ? tl('يوم واحد') : arDays(d), visual: v);
  }

  /// `2026/09/03 · 15:35` — نفس تنسيق المخطّط حرفيّاً.
  static String _formatExpiry(DateTime? t) {
    if (t == null) return '—';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}/${two(t.month)}/${two(t.day)} · '
        '${two(t.hour)}:${two(t.minute)}';
  }

  /// `11 يوم 6س 28د` — يُحذف جزء الأيّام إن كان صفراً.
  ///
  /// النسخة السابقة في `subscriber_card.dart` كانت تعرض الساعات فقط،
  /// فجلسة 11 يوماً تظهر «270س».
  static String _humanDuration(int seconds) {
    final d = seconds ~/ 86400;
    final h = (seconds % 86400) ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    if (d > 0) return tl('{0} {1}س {2}د', [arDays(d), h, m]);
    if (h > 0) return tl('{0}س {1}د', [h, m]);
    return tl('{0}د', [m]);
  }
}

/// شارة الدين بالمتوسط والمختصر — بألوان شريط الدين: «دين» ثمّ المبلغ أحمر غامقاً، كاملاً لا يُقصّ أبداً (يُقرأ رقماً آخر).
class _DebtPill extends StatelessWidget {
  const _DebtPill({required this.amount, required this.dense});

  final double amount;

  /// المختصر: بلا رمز العملة (الكلمة «دين» تكفي، والسطر ضيّق).
  final bool dense;

  static TextStyle _label() => AppType.body(color: AppColors.dangerOnSoft).copyWith(fontSize: 11.5);
  static TextStyle _value(bool dense) =>
      AppType.bodyStrong(color: AppColors.error).copyWith(fontSize: dense ? 12.5 : 13, fontWeight: FontWeight.w700);
  static String _amount(double v, bool dense) => dense ? formatIQD(v) : '$kCurrencyCode ${formatIQD(v)}';

  /// عرض الشارة كما تُرسم (للقرار: بجانب الاسم أم تحته).
  static double widthOf(BuildContext context, double amount, {required bool dense}) =>
      (dense ? 16 : 20) +
      (dense ? 0 : 13 + 5) +
      _textWidth(context, tl('دين'), _label()) +
      5 +
      _textWidth(context, _amount(amount, dense), _value(dense)) +
      2;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      key: const ValueKey('sub-debt-pill'),
      padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 10, vertical: dense ? 3 : 4),
      decoration: BoxDecoration(
        color: AppColors.dangerSoftBg,
        borderRadius: BorderRadius.circular(R.pill),
        border: Border.all(color: AppColors.dangerSoftBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!dense) ...[
            Icon(Icons.credit_card_rounded, size: 13, color: AppColors.dangerOnSoft),
            const SizedBox(width: 5),
          ],
          Text(tl('دين'), style: _label(), maxLines: 1),
          const SizedBox(width: 5),
          Text(_amount(amount, dense), style: _value(dense), maxLines: 1),
        ],
      ),
    );
  }
}

/// شارة «رصيد للمشترك» بالمتوسط والمختصر (مقترح ١٩ ديسمبر) — أخت [_DebtPill] بالأخضر: «رصيد» ثمّ المبلغ كاملاً لا يُقصّ.
class _CreditPill extends StatelessWidget {
  const _CreditPill({required this.amount, required this.dense});

  final double amount;
  final bool dense;

  static TextStyle _label() => AppType.body(color: AppColors.brandOnSoft).copyWith(fontSize: 11.5);
  static TextStyle _value(bool dense) =>
      AppType.bodyStrong(color: AppColors.success).copyWith(fontSize: dense ? 12.5 : 13, fontWeight: FontWeight.w700);
  static String _amount(double v, bool dense) => dense ? formatIQD(v) : '$kCurrencyCode ${formatIQD(v)}';

  static double widthOf(BuildContext context, double amount, {required bool dense}) =>
      (dense ? 16 : 20) +
      (dense ? 0 : 13 + 5) +
      _textWidth(context, tl('رصيد'), _label()) +
      5 +
      _textWidth(context, _amount(amount, dense), _value(dense)) +
      2;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      key: const ValueKey('sub-credit-pill'),
      padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 10, vertical: dense ? 3 : 4),
      decoration: BoxDecoration(
        color: AppColors.successSoftBg,
        borderRadius: BorderRadius.circular(R.pill),
        border: Border.all(color: AppColors.successSoftBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!dense) ...[
            Icon(Icons.account_balance_wallet_rounded, size: 13, color: AppColors.success),
            const SizedBox(width: 5),
          ],
          Text(tl('رصيد'), style: _label(), maxLines: 1),
          const SizedBox(width: 5),
          Text(_amount(amount, dense), style: _value(dense), maxLines: 1),
        ],
      ),
    );
  }
}

/// الأيّام بالمختصر: شارةٌ بلون بلاطة الكارت (أخضر · كهرمانيّ · أحمر · رماديّ) وعرضٍ أدنى واحد — عمودٌ يُقرأ نزولاً.
/// شارة «فري» الصغيرة بجنب الاسم (١٥ ديسمبر) — بمقاس شارات الاسم فلا يكبر الكرت.
class SubscriberFreeMark extends StatelessWidget {
  const SubscriberFreeMark({super.key});

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return Container(
      key: const ValueKey('sub-free-mark'),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(color: AppColors.brandSoftBg, borderRadius: BorderRadius.circular(R.pill)),
      child: Text(tl('فري'), style: AppType.microBold(color: AppColors.brand)),
    );
  }
}

class _DaysPill extends StatelessWidget {
  const _DaysPill({required this.text, required this.visual});

  final String text;
  final SubscriberDaysVisual visual;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      key: const ValueKey('sub-days-pill'),
      constraints: const BoxConstraints(minWidth: 64),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: visual.bg,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: visual.border),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        maxLines: 1,
        style: AppType.body(color: visual.color).copyWith(fontSize: 12.5, fontWeight: FontWeight.w700),
      ),
    );
  }
}

// ─────────────────── قياسات الشبكة (الإشارة + LAN) ───────────────────

/// يقرأ من كاش `DeviceProbeApi` فقط ولا يبدأ فحصاً — موجة القائمة هي
/// من تملك الفحص، وهذا الصفّ يستمع لـ`DeviceProbeBus` فيتحدّث معها.
class SubscriberNetworkMetrics extends StatelessWidget {
  const SubscriberNetworkMetrics({super.key, required this.sub, this.wrap = false, this.flow = false});
  final Subscriber sub;

  /// كرت القائمة: سطرٌ واحد بفواصله المعتادة ما اتّسع، ويلتفّ لسطرٍ ثانٍ بدل أن يخرج من الكرت (هاتف ضيّق، خطّ كبير، «وضع
  /// VPN» بقراءاته الكثيرة). يُحاذى لنهاية السطر كما القياسات في الكرت.
  final bool flow;

  /// جدول الحاسبة: خليّةٌ ضيّقة ⇒ تلتفّ القياسات بدل أن تفيض (الهاتف صفٌّ واحد كما كان).
  final bool wrap;

  /// لقطة جهاز المشترك من الكاش وحده (لا فحص) — باليوزر أوّلاً ثمّ بـIP الجلسة: آخر نتيجة فحصٍ مهما قدُمت حتى يحلّ
  /// محلّها فحصٌ أحدث. 🐛 ٢٩ أكتوبر: كانت تُعامَل منتهيةً بعد خمس دقائق فتختفي القراءة من البطاقة والجدول — والموجة
  /// تعيد ما قدُم ([DeviceProbeApi.needsProbe]).
  static DeviceHealthSnapshot? snapshotOf(Subscriber sub) =>
      DeviceProbeApi.peek(username: sub.username, ip: sub.ipAddress?.trim(), company: sub.companyKey)?.snap;

  /// اسم جهاز المشترك: اسم النانو (hostname) أو طراز الـONU من الفحص، وإلّا مصنّع الراوتر من الساس (oui).
  static String? deviceNameOf(Subscriber sub, DeviceHealthSnapshot? snap) {
    if (snap != null) {
      if (snap.kind == DeviceKind.ubiquiti) {
        final h = snap.ubnt?.hostname.trim() ?? '';
        if (h.isNotEmpty) return h;
        // الراوتر الكلاسيكيّ بلا hostname — طرازه («TL-WR741ND v4»). وجهاز الوصفة («الكاشف») طرازه ثمّ شركته.
        final m = snap.ubnt?.model.trim() ?? '';
        final recipe = snap.ubnt?.isRecipe ?? false;
        if ((recipe || (snap.ubnt?.isRouter ?? false)) && m.isNotEmpty) return m;
        if (recipe && snap.ubnt!.brand.isNotEmpty) return snap.ubnt!.brand;
      } else if (snap.kind == DeviceKind.ont) {
        final m = snap.ont?.model.trim() ?? '';
        if (m.isNotEmpty) return m;
        final v = snap.ont?.vendor ?? '';
        if (v == 'zte') return 'ZTE';
        if (v == 'huawei') return 'Huawei';
      }
    }
    final oui = sub.deviceVendor?.trim() ?? '';
    return oui.isEmpty ? null : oui;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([DeviceProbeBus.tick, VpnNow.version, VpnNow.mode]),
      builder: (_, __) {
        // «وضع VPN»: قراءة الـVPN أوّلاً (قراءة الموبايل المخبّأة أقدم — خارج شبكتك لا تتجدّد)
        // «كل الشركات»: قراءة صفٍّ من فحص شركته وحدها (اليوزر نفسه قد يكون في شركتين)
        if (VpnNow.mode.value) {
          final vr = VpnNow.readingFor(sub.username, company: sub.companyKey);
          if (vr != null) return _vpn(vr);
        }
        final snap = snapshotOf(sub);
        // ٥ نوفمبر: لا قراءة من موبايلك (خارج شبكتك) ⇒ آخر «فحص الآن» عبر الـVPN (٣٠ دقيقة) بعلامة VPN
        if (snap == null) return _vpn(VpnNow.readingFor(sub.username, company: sub.companyKey));

        final items = <Widget>[];
        if (snap.kind == DeviceKind.ubiquiti && snap.ubnt != null) {
          final u = snap.ubnt!;
          if (u.signalDbm != null) {
            items.add(_metric(Icons.network_wifi_rounded, '${u.signalDbm} dBm',
                _health(u.signalHealth)));
          }
          if (u.lanSpeedShort != null) {
            items.add(_metric(
                Icons.lan_rounded, u.lanSpeedShort!, _health(u.lanHealth)));
          }
          // الراوتر (١١ نوفمبر): لا إشارة ولا منافذ — أجهزة الوايرلس المتّصلة الآن بدلهما (لا لونٌ صحّيّ: عددٌ لا حكم).
          if (u.isRouter && u.peerCount != null) {
            items.add(_metric(Icons.devices_rounded, '${u.peerCount}', AppColors.textMid));
          }
        } else if (snap.kind == DeviceKind.ont && snap.ont != null) {
          final o = snap.ont!;
          items.add(_metric(
            Icons.network_wifi_rounded,
            '${o.rxPower} dBm',
            o.rxOk ? AppColors.success : AppColors.error,
          ));
          items.add(_metric(
            Icons.device_thermostat_rounded,
            '${o.temperature}°C',
            o.tempOk ? AppColors.success : AppColors.warning,
          ));
        }
        if (items.isEmpty) return const SizedBox.shrink();
        if (wrap) return Wrap(spacing: 8, runSpacing: 2, children: items);
        if (flow) {
          return Wrap(
            spacing: 11,
            runSpacing: 4,
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: items,
          );
        }

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(width: 11),
              items[i],
            ],
          ],
        );
      },
    );
  }

  Widget _vpn(VpnSubReading? r) {
    if (r == null) return const SizedBox.shrink();
    final items = <Widget>[];
    if (r.src == 'cpe' || r.src == 'sector') {
      final sig = r.sig;
      if (sig != null) {
        items.add(_metric(Icons.network_wifi_rounded, '$sig dBm',
            sig >= -65 ? AppColors.success : sig >= -75 ? AppColors.warning : AppColors.error));
      }
      final ccq = r.ccq;
      if (ccq != null) {
        items.add(_metric(Icons.speed_rounded, 'CCQ $ccq%', ccq >= 75 ? AppColors.success : ccq >= 50 ? AppColors.warning : AppColors.error));
      }
      if (r.lan == 'unplugged') items.add(_metric(Icons.lan_rounded, tl('الكيبل مفصول'), AppColors.error));
      if (r.lan == '10') items.add(_metric(Icons.lan_rounded, '10M', AppColors.warning));
    } else if (r.src == 'olt') {
      final rx = r.rx;
      if (rx != null) {
        items.add(_metric(Icons.network_wifi_rounded, '${rx.toStringAsFixed(1)} dBm', rx >= -27 ? AppColors.success : AppColors.error));
      }
      final t = r.temp;
      if (t != null) items.add(_metric(Icons.device_thermostat_rounded, '${t.round()}°C', t < 70 ? AppColors.success : AppColors.warning));
    } else if (r.src == 'ping') {
      items.add(_metric(Icons.check_circle_outline_rounded, r.ms != null ? tl('يستجيب · {0} ms', [r.ms]) : tl('يستجيب'), AppColors.success));
    } else if (r.dead) {
      items.add(_metric(Icons.portable_wifi_off_rounded, tl('لا يستجيب'), AppColors.error));
    }
    if (items.isEmpty) return const SizedBox.shrink();
    items.add(const VpnTag());
    if (wrap) return Wrap(spacing: 8, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: items);
    if (flow) {
      return Wrap(
        spacing: 9,
        runSpacing: 4,
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: items,
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: 9),
          Flexible(child: items[i]),
        ],
      ],
    );
  }

  static Color _health(String? h) {
    switch (h) {
      case 'bad':
        return AppColors.error;
      case 'warn':
        return AppColors.warning;
      default:
        return AppColors.success;
    }
  }

  Widget _metric(IconData icon, String value, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 3),
        Text(
          value,
          textDirection: TextDirection.ltr,
          style: AppType.muted(color: color).copyWith(fontSize: 11.5),
        ),
      ],
    );
  }
}

// ─────────────────── شريط مشكلة الاتصال ───────────────────

/// يظهر حين يكشف آخر فحصٍ لجهاز المشترك مشكلةً بحدود المدير، وإلّا لا
/// يشغل شيئاً — ولا حتّى الفراغ فوقه (الحشو داخله لا خارجه).
///
/// يقرأ الكاش نفسه الذي يقرؤه `_NetworkMetrics`، فيستمع لـ`DeviceProbeBus`
/// ويتحدّث مع موجة الفحص، ولـ`ConnectionAlertSettings.current` فيُعاد
/// حين تصل حدود المدير. ولا يبدأ فحصاً بنفسه.
class _ConnectionIssueBar extends StatelessWidget {
  const _ConnectionIssueBar({required this.sub, required this.onAlert});
  final Subscriber sub;
  final VoidCallback onAlert;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return AnimatedBuilder(
      animation: Listenable.merge([
        DeviceProbeBus.tick,
        ConnectionAlertSettings.current,
        ConnectionAlertSettings.companyTick,
      ]),
      builder: (context, _) {
        // «كل الشركات» (٢١ نوفمبر): حدود شركة الصفّ — لم تصل بعد ⇒ لا شريط حتى تصل ([ConnectionAlertSettings.forRow]).
        final settings = ConnectionAlertSettings.forRow(sub.companyKey);
        // متوقّفة حتّى يفعّلها المدير.
        if (settings == null || !settings.enabled) return const SizedBox.shrink();
        final ip = sub.ipAddress?.trim() ?? '';
        final snap = DeviceProbeApi.cachedForUser(sub.username,
                company: sub.companyKey) ??
            (ip.isEmpty
                ? null
                : DeviceProbeApi.cached(ip, company: sub.companyKey));
        if (snap == null) return const SizedBox.shrink();
        final problems = ConnectionAlerts.detect(snap, settings);
        if (problems.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 11),
          child: LayoutBuilder(
            builder: (context, c) {
              // نفس قاعدة شريط الدين: على الضيّق يسقط نصّ الزرّ وتبقى
              // أيقونته، فلا يُقصّ وصف المشكلة.
              final tight = c.maxWidth < 330;
              return Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: AppColors.warningSoftBg,
                  borderRadius: BorderRadius.circular(R.icon),
                  border: Border.all(color: AppColors.warningSoftBorder),
                ),
                child: Row(
                  children: [
                    Icon(Icons.wifi_off_rounded,
                        size: 16, color: AppColors.warningOnSoft),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        problems.map((p) => p.label).join(' · '),
                        style: AppType.body(color: AppColors.warningOnSoft),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 7),
                    _MiniButton(
                      // الكارت نفسه لم يُدوَّل بعد («دين»، «تذكير دين»…)،
                      // لكنّ ما يخصّ «تنبيه المشترك» مدوَّلٌ كلّه.
                      label: tight ? '' : 'conn_alerts.alert_subscriber'.tr(),
                      icon: Icons.notifications_active_rounded,
                      filled: true,
                      color: AppColors.warningFill,
                      onTap: onAlert,
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

// ─────────────────── زرّ صغير داخل شريط الدين ───────────────────

/// الحشو الرأسي 4 للشبحي و5 للمملوء — لأنّ الشبحي يحمل حدّاً 1px،
/// فالارتفاع النهائي يتساوى. (تفصيلة من المخطّط.)
/// عرض نصٍّ بسطرٍ واحد بخطّ التطبيق ومقياس النصّ الحاليّ — لقرار «بجانب المبلغ أم تحته» في شريط الدين.
///
/// 🐛 ١٤ نوفمبر: كان يقيس بالنمط المجرّد، و`Text` يرسم بنمط السياق مدموجاً معه (تباعد حروف الثيم) ⇒ القياس أنقص ببضع نقاط
/// (٥ على «متصل منذ 7 يوم 1س 18د»)، فيُحكَم «يتّسع» لما لا يتّسع ويُقصّ المبلغ أو التاريخ. الآن بالنمط الفعليّ نفسه —
/// و[context] سياقٌ داخل الكرت (تحت `Material` الذي يضع نمط النصّ الافتراضيّ).
double _textWidth(BuildContext context, String text, TextStyle style) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
    textDirection: TextDirection.rtl,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final w = tp.width;
  tp.dispose();
  return w;
}

class _MiniButton extends StatelessWidget {
  /// عرض الزرّ كما يُرسم (للقياس قبل البناء): الحشوة + الحدّ + الأيقونة + الفاصل + النصّ.
  static double widthOf(BuildContext context, String label, {required bool filled}) {
    final text = label.isEmpty ? 0.0 : 4 + _textWidth(context, label, _labelStyle(AppColors.textBody));
    return (filled ? 24 : 22) + 15 + text;
  }

  static TextStyle _labelStyle(Color c) =>
      AppType.body(color: c).copyWith(fontSize: 12.5, fontWeight: FontWeight.w600);

  const _MiniButton({
    required this.label,
    required this.filled,
    required this.color,
    required this.onTap,
    this.icon,
    this.borderColor,
  });

  final String label;
  final bool filled;
  final Color color;
  final VoidCallback onTap;
  final IconData? icon;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: filled ? color : AppColors.card,
      borderRadius: BorderRadius.circular(R.sm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(R.sm),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: filled ? 12 : 10,
            vertical: filled ? 5 : 4,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.sm),
            border: filled
                ? null
                : Border.all(color: borderColor ?? AppColors.border),
          ),
          // تسمية فارغة ⇒ زرّ أيقونة فقط (الشاشات الضيّقة). الأيقونة
          // وحدها تكفي لإجراء معروف، والمساحة المحرَّرة تذهب للمبلغ.
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null)
                Icon(icon, size: 15, color: filled ? AppColors.onBrand : color),
              if (icon != null && label.isNotEmpty) const SizedBox(width: 4),
              if (label.isNotEmpty)
                Text(
                  label,
                  style: _labelStyle(filled ? AppColors.onBrand : color),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────── حزم القيم ───────────────────

class SubscriberStatusVisual {
  const SubscriberStatusVisual(this.label, this.icon, this.color, this.bg);
  final String label;
  final IconData icon;
  final Color color;
  final Color bg;
}

class SubscriberDaysVisual {
  const SubscriberDaysVisual(this.big, this.small, this.color, this.bg, this.border);
  final String big;
  final String small;
  final Color color;
  final Color bg;
  final Color border;
}

class SubscriberSessionVisual {
  const SubscriberSessionVisual(this.text, this.icon, this.color);
  final String text;
  final IconData icon;
  final Color color;
}

/// «اليوم 5.6 GB · الشهر 248 GB» — من [SubscriberUsageStore] (دفعاتٌ للصفوف
/// المبنيّة على الشاشة).
class _UsageRow extends StatefulWidget {
  const _UsageRow({required this.idx, this.company});
  final String idx;

  /// «كل الشركات»: شركة الصفّ — استهلاكه يُسأل منها لا من الشركة المفتوحة.
  final String? company;

  @override
  State<_UsageRow> createState() => _UsageRowState();
}

class _UsageRowState extends State<_UsageRow> {
  @override
  void initState() {
    super.initState();
    SubscriberUsageStore.want(widget.idx, company: widget.company);
  }

  @override
  void didUpdateWidget(covariant _UsageRow old) {
    super.didUpdateWidget(old);
    if (old.idx != widget.idx || old.company != widget.company) {
      SubscriberUsageStore.want(widget.idx, company: widget.company);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: SubscriberUsageStore.version,
      builder: (context, _, __) {
        // ⑯ الوطنيّ: «عرض الاستهلاك» بلمسةٍ لكلّ مشترك (طلبٌ منفصل) لا دفعة
        if (SubscriberUsageStore.isOnDemand(widget.company)) {
          return UsageOnDemand(idx: widget.idx, company: widget.company);
        }
        final e = SubscriberUsageStore.get(widget.idx, company: widget.company);
        // لم يصل بعد (أو فُرّغ بتبديل الحساب) — يُطلب؛ الطلب مؤجَّلٌ لا يبني شيئاً الآن.
        if (e == null) SubscriberUsageStore.want(widget.idx, company: widget.company);
        final label = AppType.body(color: AppColors.textLabel)
            .copyWith(fontSize: 12.5);
        final value = AppType.body()
            .copyWith(fontSize: 12.5, fontWeight: FontWeight.w600);
        return Row(
          children: [
            Icon(Icons.data_usage_rounded, size: 15, color: AppColors.textHint),
            const SizedBox(width: 6),
            if (e == null)
              Container(
                width: 132,
                height: 10,
                decoration: BoxDecoration(
                  color: AppColors.surfaceInput,
                  borderRadius: BorderRadius.circular(R.sm),
                ),
              )
            else if (e.v == null)
              Text(tl('الاستهلاك —'), style: label)
            else
              Flexible(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: tl('اليوم '), style: label),
                    TextSpan(
                        text: '\u2066${formatUsageBytes(e.v!.today)}\u2069',
                        style: value),
                    TextSpan(text: '  ·  ', style: label),
                    TextSpan(text: tl('الشهر '), style: label),
                    TextSpan(
                        text: '\u2066${formatUsageBytes(e.v!.month)}\u2069',
                        style: value),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        );
      },
    );
  }
}


// «مشترك بجهازين» (١٤ نوفمبر — مقترحٌ قبله المالك، الشكل الذي رآه بالصور): شريحة راوتر المشترك بنهاية سطر «متصل منذ» — أيقونة
// الراوتر ثمّ «المتّصلون · سرعة منفذه»، أو «مطفي» رماديّاً. ارتفاعٌ ثابت = سطر الجلسة ⇒ الكرت بطوله نفسه معها وبلاها (مقيس 480 و390).
TextStyle _routerChipStyle(Color c) => AppType.muted(color: c).copyWith(fontSize: 11, fontWeight: FontWeight.w600, height: 1.0);

List<String> _routerChipParts(({int? clients, String? port, bool off}) r) =>
    r.off ? [tl('مطفأ')] : [if (r.clients != null) '${r.clients}', if (r.port != null) r.port!];

/// عرض الشريحة كما تُرسم (بنمط السياق) — لقرار «سطرٌ واحد أم سطران» في صفّ الانتهاء.
double routerChipWidth(BuildContext context, ({int? clients, String? port, bool off}) r) {
  final parts = _routerChipParts(r);
  var w = 6.0 * 2 + 2 + 12.5 + 4;
  for (var i = 0; i < parts.length; i++) {
    if (i > 0) w += 4 + 3 + 4;
    w += _textWidth(context, parts[i], _routerChipStyle(AppColors.textMid));
  }
  return w;
}

class RouterChip extends StatelessWidget {
  const RouterChip(this.r, {super.key});
  final ({int? clients, String? port, bool off}) r;

  @override
  Widget build(BuildContext context) {
    final c = r.off ? AppColors.textHint : AppColors.textMid;
    final parts = _routerChipParts(r);
    return Semantics(
      label: r.off ? tl('راوتر المشترك مطفأ') : tl('راوتر المشترك: {0}', [parts.join(' · ')]),
      child: Container(
        key: const ValueKey('router-chip'),
        height: 16,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: AppColors.surfaceSunken,
          borderRadius: BorderRadius.circular(R.pill),
          border: Border.all(color: AppColors.borderSoft),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(LucideIcons.router300, size: 12.5, color: c),
          const SizedBox(width: 4),
          for (var i = 0; i < parts.length; i++) ...[
            if (i > 0) ...[
              const SizedBox(width: 4),
              Container(width: 3, height: 3, decoration: BoxDecoration(color: AppColors.grabber, shape: BoxShape.circle)),
              const SizedBox(width: 4),
            ],
            Text(parts[i], textDirection: r.off ? TextDirection.rtl : TextDirection.ltr, style: _routerChipStyle(c)),
          ],
        ]),
      ),
    );
  }
}
