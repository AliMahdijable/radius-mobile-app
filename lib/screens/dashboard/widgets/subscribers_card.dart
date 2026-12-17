import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/dashboard_design_api.dart';
import '../../../models/dashboard.dart';
import '../../../screens/subscribers/widgets/filter_chips_bar.dart';
import '../../../services/employee_visibility.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Subscribers card — direct port of v1's
/// mobile-app/lib/screens/dashboard_screen.dart layout. Same shape:
///   • 130×130 dual-arc ring (active teal + expired red) on the leading
///     side, big total + 'مشترك' label inside.
///   • 5 tappable _RingStatRow on the trailing side (الفعالين, متصل الآن,
///     غير متصل, منتهي, قريب الانتهاء).
///   • Thin gradient progress bar underneath (active teal vs expired red).
///
/// stats=null → loading skeleton. onOpen wires each tap target back to
/// MainShell so the subscribers tab opens with the matching filter.
class SubscribersCard extends StatelessWidget {
  const SubscribersCard({
    super.key,
    required this.stats,
    this.onOpen,
    this.failed = false,
    this.onRetry,
    this.statuses = defaultStatuses,
    this.shape = DashShape.subRing,
  });

  final SubscribersStats? stats;
  final ValueChanged<SubscriberFilter?>? onOpen;

  /// «تصميم الرئيسيّة» (١٧ ديسمبر): الحالات الظاهرة بترتيبها (مفاتيح [DashDesign.statusKeys]) — الافتراض ستّ اليوم.
  final List<String> statuses;
  static const defaultStatuses = ['active', 'online', 'offline', 'expired', 'near', 'nonet'];

  /// شكل الدائرة: حلقة الاشتراك (اليوم) · حلقة الاتّصال · شريط · أرقام فقط.
  final DashShape shape;

  /// تعذّر جلب القائمة ولا أرقام قبلها (١١ ديسمبر — «الداش بورد يبقى بس يحمل»): «تعذّر» وزرّ إعادة بارتفاع الهيكل نفسه، لا دوّارة
  /// إلى الأبد. [stats] حاضرة ⇒ الأرقام كما هي ولو تعذّر تحديثٌ لاحق.
  final bool failed;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (stats == null) return failed ? _Failed(onRetry: onRetry) : const _Skeleton();
    final s = stats!;
    // ⚠️ الحدّ ليس احتياطاً نظريّاً: `total` مصدره widget الـSAS4 بينما
    // `active` و`expired` محسوبان محليّاً من القائمة، فلا ضمان أنّ
    // مجموعهما ≤ الإجمالي. بلا حدّ يتجاوز مجموع الأقواس دورةً كاملة
    // فيلفّ القوس فوق نفسه ويعرض نسبةً كاذبة.
    final denom = s.total > 0 ? s.total : (s.active + s.expired);
    final rawActive = denom > 0 ? s.active / denom : 0.0;
    final rawExpired = denom > 0 ? s.expired / denom : 0.0;
    final scale =
        (rawActive + rawExpired) > 1.0 ? 1.0 / (rawActive + rawExpired) : 1.0;
    final activeRatio = rawActive * scale;
    final expiredRatio = rawExpired * scale;

    return Container(
      padding: const EdgeInsets.all(Sp.xl),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(R.card),
        // حدّ محايد لا مشتقّ من البراند: `brandSoftBg` كحدٍّ يذوب في
        // السطح ليلاً ويصبغ الكارت أخضر بلا داعٍ نهاراً.
        border: Border.all(color: AppColors.border),
      )),
      child: Column(
        children: [
          // ٣٢٠ بخطٍّ ×١٫٢ (وما قاربه): التسميات بجانب الحلقة كانت تُقصّ («مت…»، «غ…») — قاعدة المالك: لا نصّ يُقصّ. فحين لا تتّسع
          // بالقياس تنزل القائمة تحت الحلقة بعرض الكرت؛ وحيث تتّسع فالصفّ كما كان حرفاً.
          LayoutBuilder(builder: (context, c) {
            final ring = _Ring(
                total: s.total,
                activeRatio: activeRatio,
                expiredRatio: expiredRatio,
                onTap:
                    onOpen == null ? null : () => onOpen!(SubscriberFilter.all),
              );
              // ستّة صفوف في عمود واحد — التسلسل الذي طلبه المستخدم
              // بالصورة (2026-08-31): نشط · متصل الآن · غير متصل ·
              // منتهي · قربوا الانتهاء · بدون نت.
              //
              // جُرّبت رتبتان بصريّتان بينهما (ثلاثة صفوف + حبّات، ثمّ
              // درج استثناءات) وفُضِّل المسطّح عليهما. والترتيب ليس
              // اعتباطيّاً: الحالتان الأكثر قراءةً أوّلاً، ثمّ نقيضاهما،
              // ثمّ الاستثناءان.
              //
              // ⚠️ «غير مفعّل» ليست هنا — لم تكن في التسلسل المطلوب.
              // تُبلَغ من شريحة القائمة في شاشة المشتركين.
            final rows = [for (final k in statuses) if (_statOf(k, s) case final st?) st];
            final list = Column(
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0) const SizedBox(height: 7),
                  _RingStatRow(
                    tone: rows[i].tone,
                    icon: rows[i].icon,
                    label: rows[i].label,
                    value: rows[i].value,
                    onTap: onOpen == null ? null : () => onOpen!(rows[i].filter),
                  ),
                ],
              ],
            );
            if (shape == DashShape.nums) {
              return _NumsGrid(total: s.total, rows: rows, onOpen: onOpen);
            }
            if (shape == DashShape.bar) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _BarSummary(stats: s, onTap: onOpen == null ? null : () => onOpen!(SubscriberFilter.all)),
                  if (rows.isNotEmpty) ...[const SizedBox(height: 14), list],
                ],
              );
            }
            final drawn = shape == DashShape.connRing
                ? _SegRing(
                    total: s.total,
                    segs: [
                      (s.online.toDouble(), AppColors.brandAccent),
                      (s.offline.toDouble(), AppColors.textMid),
                      (s.disabled.toDouble(), AppColors.textLow),
                    ],
                    onTap: onOpen == null ? null : () => onOpen!(SubscriberFilter.all),
                  )
                : ring;
            if (rows.isEmpty) return Center(child: drawn);
            if (_RingStatRow.fitsBeside(context, c.maxWidth - 130 - 16, [for (final r in rows) (r.label, r.valueText)])) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [drawn, const SizedBox(width: 16), Expanded(child: list)],
              );
            }
            return Column(children: [drawn, const SizedBox(height: 14), list]);
          }),
          if (shape == DashShape.subRing) ...[
          const SizedBox(height: 10),
          // شريط النسبة: نشط مقابل منتهي.
          //
          // ألوان مصمتة لا تدرّجات: التدرّج كان يمزج أربع درجات لا تحمل
          // أيّ معلومة إضافيّة عن النسبة — الطول وحده يحملها.
          //
          // `flex: 1` حين لا يوجد نشط: بلا هذه الحيلة يصير الشريط أحمر
          // بالكامل فيُقرأ خطأً كأنّ الكلّ منتهٍ.
          ClipRRect(
            borderRadius: BorderRadius.circular(R.pill),
            child: SizedBox(
              height: 6,
              child: Row(
                children: [
                  Expanded(
                    flex: s.active > 0 ? s.active : 1,
                    child: ColoredBox(color: AppColors.brandAccent),
                  ),
                  if (s.expired > 0)
                    Expanded(
                      flex: s.expired,
                      child: ColoredBox(color: AppColors.errorFill),
                    ),
                ],
              ),
            ),
          ),
          ],
        ],
      ),
    );
  }
}

/// ارتفاع الهيكل المقيس (للهيكل و«تعذّر» معاً — لا قفزة بينهما ولا لحظة الوصول).
double _restingHeight(BuildContext context, BoxConstraints c) {
  final stacked = c.hasBoundedWidth && !_RingStatRow.fitsBeside(context, c.maxWidth - 2 * Sp.xl - 130 - 16, null);
  return 285 + (stacked ? 130 + 14 : 0);
}

/// تعذّر الجلب ولا أرقام: سببٌ بسطرين وزرّ إعادة، بارتفاع الهيكل.
class _Failed extends StatelessWidget {
  const _Failed({this.onRetry});
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return LayoutBuilder(builder: (context, c) {
      return Container(
        key: const ValueKey('subs-card-failed'),
        height: _restingHeight(context, c),
        padding: const EdgeInsets.all(Sp.xl),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(R.card),
          border: Border.all(color: AppColors.border),
        )),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(LucideIcons.cloudOff300, size: 26, color: AppColors.textMid),
            const SizedBox(height: Sp.sm),
            Text(
              tl('تعذّر جلب المشتركين'),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppType.bodyBold(color: AppColors.textHi),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: Sp.sm),
              TextButton.icon(
                key: const ValueKey('subs-card-retry'),
                onPressed: onRetry,
                icon: Icon(LucideIcons.refreshCw300, size: 16, color: AppColors.brand),
                label: Text(tl('إعادة المحاولة'), style: AppType.button(color: AppColors.brand)),
              ),
            ],
          ],
        ),
      );
    });
  }
}

/// Loading skeleton matching the card's resting height so the dashboard
/// doesn't jump when real data arrives.
class _Skeleton extends StatelessWidget {
  const _Skeleton();
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // كالبطاقة: حين لا تتّسع الصفوف بجانب الحلقة (٣٢٠، أو خطٌّ مكبَّر) تنزل تحتها ⇒ الهيكل أطول بالحلقة والفاصل، فلا قفزة لحظة الوصول.
    return LayoutBuilder(builder: (context, c) {
    return Container(
      height: _restingHeight(context, c), // مقيس لا مُقدَّر — يحرسه dashboard_card_height_test
      decoration: Look.decor(BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(R.card),
        // حدّ محايد لا مشتقّ من البراند: `brandSoftBg` كحدٍّ يذوب في
        // السطح ليلاً ويصبغ الكارت أخضر بلا داعٍ نهاراً.
        border: Border.all(color: AppColors.border),
      )),
      child: Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2.4,
            color: AppColors.brand,
          ),
        ),
      ),
    );
    });
  }
}

/// 130×130 dual-arc ring with the total + 'مشترك' label centered.
/// Same dimensions and behavior as v1's `Container(width:130, height:130)
/// + CustomPaint(_RingPainter)`.
class _Ring extends StatelessWidget {
  const _Ring({
    required this.total,
    required this.activeRatio,
    required this.expiredRatio,
    this.onTap,
  });

  final int total;
  final double activeRatio;
  final double expiredRatio;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 130,
        height: 130,
        child: CustomPaint(
          painter: _RingPainter(
            activeRatio: activeRatio,
            expiredRatio: expiredRatio,
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$total',
                  style: AppType.title(color: AppColors.brand).copyWith(
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                    height: 1,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'dashboard.subscriber_singular'.tr(),
                  style: AppType.muted(color: AppColors.textLow)
                      .copyWith(fontSize: 10.5, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One stat row in the trailing list. Icon-box (rounded square, 8px
/// radius) + label + value + chevron. Tappable surface highlights on
/// press; matches v1's _RingStatRow 1:1.
class _RingStatRow extends StatelessWidget {
  /// هل تتّسع الصفوف الستّة بجانب الحلقة في [width]؟ بالقياس (خطّ التطبيق المختار وتكبير خطّ الهاتف)، صفّاً صفّاً.
  /// [s] = null (الهيكل ريثما تصل الأرقام): كلّ رقمٍ بثلاث خانات — الشائع.
  static bool fitsBeside(BuildContext context, double width, List<(String, String)>? rows) {
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    final base = DefaultTextStyle.of(context).style; // كما يرسمه Text: فوق نمط النصّ المحيط (تباعد حروف الثيم)
    double w(String t, TextStyle st) {
      final tp = TextPainter(text: TextSpan(text: t, style: base.merge(st)), textDirection: dir, textScaler: scaler, maxLines: 1)
        ..layout();
      final out = tp.width;
      tp.dispose();
      return out;
    }

    final labelStyle = AppType.label(color: AppColors.textMid).copyWith(fontSize: 12.5, fontWeight: FontWeight.w600);
    final valueStyle = AppType.title().copyWith(fontSize: 16, fontWeight: FontWeight.w700, height: 1);
    // null = الهيكل ريثما تصل الأرقام: صفوف اليوم الستّة، كلّ رقمٍ بثلاث خانات.
    final pairs = rows ??
        [
          for (final k in const ['dashboard.active', 'dashboard.online', 'dashboard.offline', 'dashboard.expired', 'dashboard.near_expiry', 'dashboard.online_no_plan'])
            (k.tr(), '000'),
        ];
    // كلّ صفٍّ بحسابه هو (تسميته + رقمه) كما يُرسم: المربّع ٣٢ + ١٠ + التسمية (Expanded) + الرقم + ٤ + السهم ١٦ — فلا تنزل القائمة
    // إلّا حيث كانت تسميةٌ تُقصّ فعلاً (قِيس: ٣٢٠ كلّها، و٣٦٠ بخطٍّ ×١٫٢ «قربوا الانتهاء»؛ و٣٦٠ عاديّ و٣٧٥ فما فوق بجانبها كما كانت).
    for (final (label, value) in pairs) {
      if (w(label, labelStyle) + w(value, valueStyle) + 32 + 10 + 4 + 16 > width) return false;
    }
    return true;
  }

  const _RingStatRow({
    required this.tone,
    required this.icon,
    required this.label,
    required this.value,
    this.onTap,
  });

  /// نغمة دلاليّة لا لون مفرد — تحمل التعبئة والخلفيّة معاً من اللوحة
  /// بدل اشتقاق الخلفيّة بشفافيّة لا تعرف الوضع الليلي.
  final AppTone tone;
  final IconData icon;
  final String label;

  /// null = غير معروف ⇒ «—» لا صفرٌ كاذب.
  final int? value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: tone.softBg,
              borderRadius: BorderRadius.circular(R.icon),
            ),
            child: Icon(icon, color: tone.fill, size: 16),
          ),
          const SizedBox(width: 10),
          Expanded(
            // ⚠️ `maxLines: 1` ليس تجميلاً: بدونه يلتفّ النصّ فيتغيّر
            // ارتفاع الصفّ بتغيّر اللغة — التسميات الإنجليزيّة أطول
            // («Near expiry» مقابل «قربوا الانتهاء» في عرض 76px)، فترتفع
            // البطاقة كلّها وتنفصل عن ارتفاع هيكلها فتقفز الشاشة.
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.label(color: AppColors.textMid)
                  .copyWith(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
          Text(
            value == null ? '—' : '$value',
            style: AppType.title(color: tone.fill).copyWith(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              height: 1,
            ),
          ),
          const SizedBox(width: 4),
          Icon(
            tlChevronFwd,
            size: 16,
            color: AppColors.textLow,
          ),
        ],
      ),
    );
  }
}

/// Direct port of v1's _RingPainter. Background ring (teal100 tint),
/// then the active arc (teal sweep), then the expired arc (red sweep)
/// with a 0.04 rad gap between them so they read as separate segments.
class _RingPainter extends CustomPainter {
  _RingPainter({required this.activeRatio, required this.expiredRatio});

  /// لقطة من راية الوضع الليلي وقت الإنشاء — `shouldRepaint` تقارنها.
  final bool isDark = AppColors.isDark;

  final double activeRatio;
  final double expiredRatio;

  static const _stroke = 14.0;
  static const _startAngle = -math.pi / 2;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 10;

    final bgPaint = Paint()
      ..color = AppColors.brandSoftBg
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, bgPaint);

    // ⚠️ لا خروج مبكّر عند activeRatio == 0.
    //
    // كان `if (activeRatio <= 0) return;` هنا، أي أنّ حساباً كلّ
    // مشتركيه منتهون يعرض حلقةً رماديّة فارغة بلا القوس الأحمر —
    // أسوأ حالة ممكنة تُرسم كأنّها لا شيء. الآن يُرسم كلّ قوس بشرطه
    // وحده.
    final rect = Rect.fromCircle(center: center, radius: radius);
    final activeSweep = 2 * math.pi * activeRatio;

    // قوس مصمت: التدرّج كان يمرّ بثلاث درجات براند فيقرأ كأنّه ثلاث
    // شرائح لا قوساً واحداً، والنسبة تُقرأ من الطول لا من اللون.
    final activePaint = Paint()
      ..color = AppColors.brandAccent
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round;
    if (activeRatio > 0) {
      canvas.drawArc(rect, _startAngle, activeSweep, false, activePaint);
    }

    if (expiredRatio <= 0) return;

    // الفجوة تفصل القوسين بصريّاً — لكن لا معنى لها حين لا قوس قبلها،
    // وطرحها من قوس قصير قد يجعله سالباً فلا يُرسم إطلاقاً.
    final gap = activeRatio > 0 ? 0.04 : 0.0;
    final expiredSweep = 2 * math.pi * expiredRatio;
    final expiredPaint = Paint()
      ..color = AppColors.errorFill
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      rect,
      _startAngle + activeSweep + gap,
      math.max(expiredSweep - gap, 0.0),
      false,
      expiredPaint,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.activeRatio != activeRatio ||
      old.expiredRatio != expiredRatio ||
      // الألوان تُقرأ من `AppColors` داخل `paint`، فبلا مقارنة الوضع
      // تبقى الحلقة بلوحتها القديمة بينما تنقلب الشاشة حولها.
      old.isDark != isDark;
}


// ───────────────────────── «تصميم الرئيسيّة» (١٧ ديسمبر) ─────────────────────────

/// حالةٌ في البطاقة: نغمتها وأيقونتها وتسميتها ورقمها وفلترها.
class _Stat {
  const _Stat(this.tone, this.icon, this.label, this.value, this.filter);
  final AppTone tone;
  final IconData icon;
  final String label;
  final int? value;
  final SubscriberFilter filter;
  String get valueText => value == null ? '—' : '$value';
}

/// مفتاح الحالة ⇒ صفّها. مجهولٌ ⇒ null (يسقط). «مدينون» لمن لا يرى الديون ⇒ null.
_Stat? _statOf(String k, SubscribersStats s) => switch (k) {
      'active' => _Stat(AppTone.brand, LucideIcons.circleCheck300, 'dashboard.active'.tr(), s.active, SubscriberFilter.active),
      'online' => _Stat(AppTone.success, LucideIcons.wifi300, 'dashboard.online'.tr(), s.online, SubscriberFilter.online),
      'offline' => _Stat(AppTone.neutral, LucideIcons.wifiOff300, 'dashboard.offline'.tr(), s.offline, SubscriberFilter.offline),
      'expired' => _Stat(AppTone.danger, LucideIcons.timerOff300, 'dashboard.expired'.tr(), s.expired, SubscriberFilter.expired),
      'near' => _Stat(AppTone.warning, LucideIcons.triangleAlert300, 'dashboard.near_expiry'.tr(), s.nearExpiry, SubscriberFilter.nearExpiry),
      // «متصل بلا باقة» = نفس شذوذ «منتهي ومتصل» في القائمة، فيأخذ لونه البنفسجي؛ والأيقونة wifi: هؤلاء متصلون فعلاً.
      'nonet' => _Stat(AppTone.anomaly, LucideIcons.wifi300, 'dashboard.online_no_plan'.tr(), s.onlineNoPlan, SubscriberFilter.onlineNoPlan),
      // «معطّل» ⇒ «موقوف» للمشروع الوطنيّ كشريحته.
      'disabled' => _Stat(AppTone.neutral, LucideIcons.ban300, subscriberFilterLabel(SubscriberFilter.disabled), s.disabled, SubscriberFilter.disabled),
      'neglected' => _Stat(AppTone.neutral, LucideIcons.powerOff300, 'subscribers.filter_neglected'.tr(), s.neglected, SubscriberFilter.neglected),
      'debtors' => Sees.debts
          ? _Stat(AppTone.warning, LucideIcons.creditCard300, 'dashboard.debtors'.tr(), s.debtors, SubscriberFilter.debtors)
          : null,
      _ => null,
    };

/// «حلقة الاتّصال»: متصل · غير متصل · معطّل — أجزاءٌ تقسم الكلّ (لا حالاتٌ متداخلة تكذب نسبها).
class _SegRing extends StatelessWidget {
  const _SegRing({required this.total, required this.segs, this.onTap});
  final int total;
  final List<(double, Color)> segs;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 130,
        height: 130,
        child: CustomPaint(
          painter: _SegRingPainter(segs),
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('$total',
                  style: AppType.title(color: AppColors.brand)
                      .copyWith(fontSize: 30, fontWeight: FontWeight.w700, height: 1, letterSpacing: -0.5)),
              const SizedBox(height: 2),
              Text('dashboard.subscriber_singular'.tr(),
                  style: AppType.muted(color: AppColors.textLow).copyWith(fontSize: 10.5, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _SegRingPainter extends CustomPainter {
  _SegRingPainter(this.segs);
  final List<(double, Color)> segs;
  final bool isDark = AppColors.isDark;
  static const _stroke = 12.0;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 10;
    canvas.drawCircle(center, radius, Paint()
      ..color = AppColors.brandSoftBg
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke);
    final sum = segs.fold<double>(0, (a, e) => a + (e.$1 > 0 ? e.$1 : 0));
    if (sum <= 0) return;
    final parts = segs.where((e) => e.$1 > 0).length;
    final gap = parts > 1 ? 0.04 : 0.0;
    var start = -math.pi / 2;
    for (final (v, c) in segs) {
      if (v <= 0) continue;
      final sweep = 2 * math.pi * v / sum;
      canvas.drawArc(Rect.fromCircle(center: center, radius: radius), start + gap / 2, math.max(sweep - gap, 0.0), false, Paint()
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke
        ..strokeCap = StrokeCap.butt);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_SegRingPainter old) => !listEquals(old.segs, segs) || old.isDark != isDark;
}

/// «شريط»: العدد الكلّيّ ثمّ شريطٌ واحد (فعّال · منتهي) بنسبتيه.
class _BarSummary extends StatelessWidget {
  const _BarSummary({required this.stats, this.onTap});
  final SubscribersStats stats;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = stats;
    final sum = s.active + s.expired;
    final pct = sum > 0 ? (s.active * 100 / sum).round() : 0;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('${s.total}',
              style: AppType.title(color: AppColors.brand).copyWith(fontSize: 30, fontWeight: FontWeight.w700, height: 1, letterSpacing: -0.5)),
          const SizedBox(width: 6),
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Text('dashboard.subscriber_singular'.tr(),
                style: AppType.muted(color: AppColors.textLow).copyWith(fontSize: 12.5, fontWeight: FontWeight.w600)),
          ),
        ]),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(R.pill),
          child: SizedBox(
            height: 10,
            child: Row(children: [
              Expanded(flex: s.active > 0 ? s.active : 1, child: Container(color: AppColors.brandAccent)),
              if (s.expired > 0) ...[
                const SizedBox(width: 2),
                Expanded(flex: s.expired, child: Container(color: AppColors.errorFill)),
              ],
            ]),
          ),
        ),
        const SizedBox(height: 6),
        Row(children: [
          Text(tl('فعّال {0}٪', ['$pct']), style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
          const Spacer(),
          Text(tl('منتهي {0}٪', ['${sum > 0 ? 100 - pct : 0}']), style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
        ]),
      ]),
    );
  }
}

/// «أرقام فقط»: الكلّ ثمّ كلّ حالةٍ تسميةً فوق رقمها — بلا رسم.
class _NumsGrid extends StatelessWidget {
  const _NumsGrid({required this.total, required this.rows, this.onOpen});
  final int total;
  final List<_Stat> rows;
  final ValueChanged<SubscriberFilter?>? onOpen;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    Widget cell(String label, String value, Color color, SubscriberFilter f) => GestureDetector(
          onTap: onOpen == null ? null : () => onOpen!(f),
          behavior: HitTestBehavior.opaque,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.label(color: AppColors.textMid).copyWith(fontSize: 12.5, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(value, style: AppType.title(color: color).copyWith(fontSize: 22, fontWeight: FontWeight.w700, height: 1)),
          ]),
        );
    final cells = [
      cell('subscribers.filter_all'.tr(), '$total', AppColors.brand, SubscriberFilter.all),
      for (final r in rows) cell(r.label, r.valueText, r.tone.fill, r.filter),
    ];
    return LayoutBuilder(builder: (context, c) {
      // ثلاثة أعمدة ما اتّسعت (١٠٠ لكلٍّ فأكثر)، وإلّا عمودان — بعرضٍ متساوٍ فلا يُقصّ رقم.
      final cols = c.maxWidth >= 3 * 100 ? 3 : 2;
      final w = (c.maxWidth - (cols - 1) * Sp.md) / cols;
      return Wrap(
        spacing: Sp.md,
        runSpacing: Sp.lg,
        children: [for (final x in cells) SizedBox(width: w, child: x)],
      );
    });
  }
}

/// تسمية حالةٍ كما تُرسم في البطاقة — لشاشة «تصميم الرئيسيّة».
String dashStatusLabel(String k) => switch (k) {
      'active' => 'dashboard.active'.tr(),
      'online' => 'dashboard.online'.tr(),
      'offline' => 'dashboard.offline'.tr(),
      'expired' => 'dashboard.expired'.tr(),
      'near' => 'dashboard.near_expiry'.tr(),
      'nonet' => 'dashboard.online_no_plan'.tr(),
      'disabled' => subscriberFilterLabel(SubscriberFilter.disabled),
      'neglected' => 'subscribers.filter_neglected'.tr(),
      'debtors' => 'dashboard.debtors'.tr(),
      _ => k,
    };
