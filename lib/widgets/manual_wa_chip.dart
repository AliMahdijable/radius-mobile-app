import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../services/manual_wa_prefs.dart';
import '../services/wa_targets.dart';
import '../api/wa_contact_risk.dart';
import '../api/company_route.dart';
import '../core/util/bidi.dart';
import '../core/util/phone.dart';
import '../theme/colors.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import '../core/widgets/app_sheet.dart';

/// 2026-08-26: Chip يعرض وضع إرسال الواتساب الحالي (تلقائي/يدوي).
/// النقر عليه يبدّل الوضع لهذه العمليّة فقط (override محلّي).
///
/// إذا الأدمن ما يحبّ يبدّل يدوياً، يقدر يخلّي الـglobal setting من
/// شاشة إعدادات واتساب — والـchip يعرضه ولا يحتاج لمس.
///
/// [modeOverride] لو null → يستعمل global default من ManualWaPrefs.
/// لو مُعطى → override محلّي (لسلوك هذا الـsheet فقط).
/// [onModeChanged] يستقبل الوضع الجديد بعد التبديل.
class ManualWaChip extends StatelessWidget {
  const ManualWaChip({
    super.key,
    required this.mode,
    required this.onModeChanged,
    this.compact = false,
  });

  /// true = يدوي، false = تلقائي.
  final bool mode;
  final ValueChanged<bool> onModeChanged;

  /// compact = يعرض نصّاً مختصراً بلا subtitle (للـsheets الضيّقة).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final isManual = mode;
    final color = isManual
        ? AppColors.brandAccent // بنفسجي — يدوي (وضع خاصّ)
        : AppColors.success; // تيّل — تلقائي (الطبيعيّ)
    return Material(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(R.sm),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onModeChanged(!isManual);
        },
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 12,
            vertical: compact ? 6 : 8,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(
              color: color.withValues(alpha: 0.3),
              width: 0.6,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isManual ? LucideIcons.smartphone : LucideIcons.zap,
                size: compact ? 12 : 13,
                color: color,
              ),
              const SizedBox(width: 6),
              Text(
                isManual ? 'وضع يدوي' : 'وضع تلقائي',
                style: TextStyle(
                  fontFamily: AppType.family,
                  fontSize: compact ? 11 : 11.5,
                  height: compact ? 1.25 : 1.35,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
              if (!compact) ...[
                const SizedBox(width: 6),
                Container(
                  width: 1,
                  height: 10,
                  color: color.withValues(alpha: 0.25),
                ),
                const SizedBox(width: 6),
                Icon(LucideIcons.arrowRightLeft, size: 11, color: color),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// stateful wrapper يستمع لـManualWaPrefs.enabled ويعطي الـchild القيمة
/// الحاليّة + آلية التبديل المحلّي (يبدأ من الـglobal لكن يقبل override).
class ManualWaModeBuilder extends StatefulWidget {
  const ManualWaModeBuilder({super.key, required this.builder});
  final Widget Function(
          BuildContext context, bool manualMode, ValueChanged<bool> setMode)
      builder;

  @override
  State<ManualWaModeBuilder> createState() => _ManualWaModeBuilderState();
}

class _ManualWaModeBuilderState extends State<ManualWaModeBuilder> {
  bool? _override; // null = تابع global، غير null = override للـsheet

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: ManualWaPrefs.enabled,
      builder: (context, globalManual, _) {
        final current = _override ?? globalManual;
        return widget.builder(context, current, (v) {
          setState(() => _override = v);
        });
      },
    );
  }
}

/// Sheet مصغّرة تعرض معاينة الرسالة + chip للتبديل + زر إرسال.
/// تُستعمل للأزرار المباشرة (تذكير دين/تحذير انتهاء/إرسال معلومات) بدل
/// إطلاق الإرسال فوراً — الأدمن يشوف بالضبط ماذا سيرسل قبل التأكيد.
///
/// [autoBlockedReason] («كل الشركات»، ٩ نوفمبر — التحقّق الثاني من 179): الإرسال التلقائيّ يخرج من واتساب الشركة المفتوحة، فلمشترك
/// شركةٍ أخرى لا يُعرض — «افتح واتسابي» وحده، وهذا السبب تحته.
///
/// [targets] («على أيّ رقمٍ يُرسل»، المالك ٣٠ نوفمبر — [WaTargets]): رقمان فأكثر ⇒ يختار الوكيل بينهما قبل الإرسال، والورقة تبدأ على
/// [phone]؛ والمختار يعود في [ManualWaChoice.phone]. رقمٌ واحد ⇒ «إلى:» كما كان (ومعه «الرقم الثاني» إن كان هو).
Future<ManualWaChoice?> showManualWaPreviewSheet(
  BuildContext context, {
  required String title,
  required String phone,
  required String messagePreview,
  Color accent = AppColors.channelWhatsApp,
  String? autoBlockedReason,
  List<WaTarget> targets = const [],
}) {
  return showAppSheet<ManualWaChoice>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => _WaPreviewSheet(
      title: title,
      phone: phone,
      messagePreview: messagePreview,
      accent: accent,
      autoBlockedReason: autoBlockedReason,
      targets: targets,
    ),
  );
}

class ManualWaChoice {
  const ManualWaChoice({required this.confirmed, required this.manualMode, this.phone});
  final bool confirmed;
  final bool manualMode;

  /// الرقم الذي اختاره الوكيل من [showManualWaPreviewSheet]`(targets:)` — null بلا أرقام (رقم المستدعي كما كان).
  final String? phone;
}

class _WaPreviewSheet extends StatefulWidget {
  const _WaPreviewSheet({
    required this.title,
    required this.phone,
    required this.messagePreview,
    required this.accent,
    this.autoBlockedReason,
    this.targets = const [],
  });
  final String title;
  final String phone;
  final String messagePreview;
  final Color accent;

  /// لا «إرسال تلقائي» — يدويٌّ وحده بهذا السبب ([showManualWaPreviewSheet]).
  final String? autoBlockedReason;

  /// أرقام الإرسال ([WaTargets]) — رقمان ⇒ اختيارٌ قبل الإرسال.
  final List<WaTarget> targets;

  @override
  State<_WaPreviewSheet> createState() => _WaPreviewSheetState();
}

class _WaPreviewSheetState extends State<_WaPreviewSheet> {
  /// ⚠️ يبدأ آمناً لا مجهولاً: الحارس لا يجوز أن يُعطّل الإرسال ريثما
  /// يسأل. تأخيرُ زرٍّ بانتظار استعلامٍ ثانويّ يُفسد كلّ إرسالٍ لأجل
  /// تحذيرٍ يخصّ واحداً من كلّ سبعين.
  WaContactRisk _risk = WaContactRisk.unknown;

  /// خطر كلّ رقمٍ قُرئ — التنقّل بين الرقمين لا يعيد السؤال ولا يُبقي لافتة رقمٍ على غيره.
  final _risks = <String, WaContactRisk>{};

  /// الرقم المختار من [_WaPreviewSheet.targets] — يبدأ على رقم المستدعي.
  late int _sel = () {
    final i = widget.targets.indexWhere((t) => WaTargets.same(t.phone, widget.phone));
    return i < 0 ? 0 : i;
  }();

  @override
  void initState() {
    super.initState();
    _loadRisk(phone);
  }

  Future<void> _loadRisk(String p) async {
    final hit = _risks[p];
    if (hit != null) {
      setState(() => _risk = hit);
      return;
    }
    _risk = WaContactRisk.unknown;
    // الإرسال اليدويّ يخرج من واتساب الشركة المفتوحة — خطر الرقم لها صراحةً (لا لقسمٍ ظاهرٍ لشركةٍ أخرى ببادئته)
    final r = await CompanyRoute.runOpen(() => WaContactRiskApi.one(p));
    if (!mounted) return;
    _risks[p] = r;
    // ردٌّ وصل بعد التنقّل لرقمٍ آخر لا يُعرض عليه
    if (p == phone) setState(() => _risk = r);
  }

  void _pick(int i) {
    if (i == _sel) return;
    HapticFeedback.selectionClick();
    setState(() => _sel = i);
    _loadRisk(phone);
  }

  String get title => widget.title;
  String get phone => widget.targets.isEmpty ? widget.phone : widget.targets[_sel].phone;
  String get messagePreview => widget.messagePreview;
  Color get accent => widget.accent;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom + 12,
          left: 16,
          right: 16,
          top: 12,
        ),
        child: Container(
          decoration: BoxDecoration(
            // نفس سطح ونصف قطر `reveal_password_sheet` — الشيتان
            // عائمان بالشكل ذاته وقد يتتابعان في الجلسة الواحدة.
            color: AppColors.surfaceSheet,
            borderRadius: BorderRadius.circular(R.xl),
          ),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: H.grabber,
                  decoration: BoxDecoration(
                    color: AppColors.grabber,
                    borderRadius: BorderRadius.circular(R.pill),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(R.chip),
                    ),
                    alignment: Alignment.center,
                    child: Icon(LucideIcons.messageCircle,
                        color: accent, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: AppType.buttonBold()),
                        // رقمان ⇒ الاختيار تحت الرأس يقول «إلى»
                        if (widget.targets.length < 2) ...[
                          const SizedBox(height: 2),
                          Text(
                            // الرقم بصيغته المحلّيّة ومعزولاً (لا يتفكّك بين العربيّ)، و«إلى الرقم الثاني:» إن كان هو وحده
                            widget.targets.length == 1 && widget.targets.first.second
                                ? 'إلى ${widget.targets.first.label}: ${iso(localPhone(phone))}'
                                : 'إلى: ${iso(localPhone(phone))}',
                            key: const ValueKey('wa-preview-to'),
                            style: TextStyle(
                              fontFamily: AppType.family,
                              fontSize: 11, height: 1.25,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textMid,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    icon:
                        Icon(LucideIcons.x, size: 20, color: AppColors.textMid),
                    onPressed: () => Navigator.of(context).pop(),
                    splashRadius: 20,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (widget.targets.length >= 2) ...[
                _TargetPicker(targets: widget.targets, selected: _sel, accent: accent, onPick: _pick),
                const SizedBox(height: 12),
              ],
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceInput,
                  borderRadius: BorderRadius.circular(R.sm),
                  border: Border.all(color: AppColors.border, width: 0.5),
                ),
                child: Text(
                  messagePreview,
                  style: TextStyle(
                    fontFamily: AppType.family,
                    fontSize: 12.5,
                    color: AppColors.textHi,
                    height: 1.6,
                  ),
                  maxLines: 8,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 12),
              // حارس الحظر — راجع [_RiskBanner].
              _RiskBanner(risk: _risk),
              ManualWaModeBuilder(
                // الإرسال التلقائيّ ممنوعٌ هنا ([autoBlockedReason]) ⇒ يدويٌّ وحده، والسبب مكان المبدِّل
                builder: (ctx, chosenManual, setMode) {
                  final blocked = widget.autoBlockedReason;
                  final manualMode = blocked != null || chosenManual;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (blocked != null)
                        Row(
                          key: const ValueKey('wa-auto-blocked'),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Icon(LucideIcons.info, size: 14, color: AppColors.textMid),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                blocked,
                                style: TextStyle(
                                  fontFamily: AppType.family,
                                  fontSize: 11.5,
                                  height: 1.5,
                                  color: AppColors.textMid,
                                ),
                              ),
                            ),
                          ],
                        )
                      else
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: ManualWaChip(
                            mode: manualMode,
                            onModeChanged: setMode,
                          ),
                        ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: FilledButton.icon(
                          onPressed: () => Navigator.of(ctx).pop(
                            ManualWaChoice(
                              confirmed: true,
                              manualMode: manualMode,
                              phone: widget.targets.isEmpty ? null : phone,
                            ),
                          ),
                          icon: Icon(
                            manualMode
                                ? LucideIcons.smartphone
                                : LucideIcons.send,
                            size: 15,
                          ),
                          label: Text(
                            manualMode ? 'افتح واتسابي' : 'إرسال تلقائي',
                            style: const TextStyle(
                              fontFamily: AppType.family,
                              fontSize: 13.5, height: 1.35,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: FilledButton.styleFrom(
                            // ⚠️ في درجة التأكيد يفقد الزرّ بريقه: يبقى
                            // متاحاً (المنع يُسكت ٦٠٪ من النظام) لكنّه لا
                            // يعود الخيار الذي تقع عليه الإصبع بلا تفكير.
                            backgroundColor: _risk.tier == WaRiskTier.confirm
                                ? AppColors.textMid
                                : (manualMode ? AppColors.brandAccent : accent),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(R.md)),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// «أرسل إلى»: رقم المشترك و«الواتساب الثاني» — صفٌّ لكلٍّ بعرض الورقة (لا رقم يُقصّ على ٣٢٠ × ١٫٢)، والمختار بلون الورقة.
class _TargetPicker extends StatelessWidget {
  const _TargetPicker({required this.targets, required this.selected, required this.accent, required this.onPick});
  final List<WaTarget> targets;
  final int selected;
  final Color accent;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('أرسل إلى', style: AppType.label(color: AppColors.textMid)),
        const SizedBox(height: 6),
        for (var i = 0; i < targets.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          _TargetRow(
            key: ValueKey('wa-target-$i'),
            target: targets[i],
            selected: i == selected,
            accent: accent,
            onTap: () => onPick(i),
          ),
        ],
      ],
    );
  }
}

class _TargetRow extends StatelessWidget {
  const _TargetRow({super.key, required this.target, required this.selected, required this.accent, required this.onTap});
  final WaTarget target;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? accent : AppColors.textMid;
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: selected ? accent.withValues(alpha: 0.08) : AppColors.surfaceInput,
        borderRadius: BorderRadius.circular(R.sm),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(color: selected ? accent : AppColors.border, width: selected ? 1.2 : 0.6),
            ),
            child: Row(
              children: [
                Icon(selected ? LucideIcons.circleDot : LucideIcons.circle, size: 16, color: fg),
                const SizedBox(width: 8),
                // الاسم بسطره كاملاً، والرقم يأخذ ما بقي: يصغر ولا يُقصّ (الأجنبيّ الطويل على ٣٢٠ × ١٫٢)
                Text(
                  target.label,
                  maxLines: 1,
                  softWrap: false,
                  style: selected ? AppType.bodyBold(color: AppColors.textHi) : AppType.body(color: AppColors.textHi),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        localPhone(target.phone),
                        textDirection: TextDirection.ltr,
                        maxLines: 1,
                        style: AppType.rowValue(color: selected ? AppColors.textHi : AppColors.textMid),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// لافتة الحارس — ثلاث درجات، وما يُعرض يتناسب مع الخطر.
///
/// 🐛 طلب المستخدم ٢٠٢٦-٠٩-٠٢: تنبيهٌ قبل مراسلة من لم يسبق أن راسلك.
///
/// ── لماذا لا نافذةَ تأكيدٍ للجميع ────────────────────────────────
/// ٦٠٪ من رسائل الشهر تذهب إلى من لم يراسل — إشعارُ انتهاءٍ وتأكيدُ
/// تفعيلٍ وتذكيرُ دين. ونافذةٌ تظهر في ستّ حالاتٍ من عشر يتعلّم
/// المستخدم أن يضغط «موافق» بلا قراءة خلال يومين.
///
/// **التحذير الذي يُعتاد يصير زينة.** فيبقى صامتاً لمن بادرك، وسطراً
/// هادئاً لمن لم يراسلك، ولافتةً تُوقف لمن تجاهل ستّ رسائل — وهم
/// ١٫٥٪ من الحالات، نادرون بما يكفي ليُقرأ التحذير.
class _RiskBanner extends StatelessWidget {
  const _RiskBanner({required this.risk});
  final WaContactRisk risk;

  @override
  Widget build(BuildContext context) {
    switch (risk.tier) {
      case WaRiskTier.safe:
        return const SizedBox.shrink();

      case WaRiskTier.notice:
        // سطرٌ يُعلِم ولا يُعطّل ولا يُعتاد.
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Icon(LucideIcons.info, size: 13, color: AppColors.textMid),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'لم يسبق أن راسلك — الإرسال متاح',
                  style: AppType.muted(),
                ),
              ),
            ],
          ),
        );

      case WaRiskTier.confirm:
        final why = risk.dead
            ? 'هذا الرقم لا يستقبل رسائلك — أُثبت ذلك بمحاولاتٍ سابقة.'
            : 'أرسلتَ له ${risk.ignored} رسالة ولم يردّ مرّةً واحدة.';
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(Sp.md),
          decoration: BoxDecoration(
            color: AppColors.dangerSoftBg,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: AppColors.dangerSoftBorder),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(LucideIcons.triangleAlert,
                  size: 16, color: AppColors.error),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('إرسالٌ يعرّضك للحظر',
                        style: AppType.bodyStrong(color: AppColors.error)),
                    const SizedBox(height: 2),
                    Text(why, style: AppType.muted()),
                    const SizedBox(height: 2),
                    Text(
                      'هذا النمط — رسائل متكرّرة بلا ردّ — هو ما يُبلَّغ عنه '
                      'فتُحظر جلستك. وبلاغٌ واحد يكفي.',
                      style: AppType.muted(color: AppColors.error),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
    }
  }
}
