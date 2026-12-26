import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';

import '../services/manual_wa_prefs.dart';
import '../services/wa_targets.dart';
import 'send_tag.dart';
import '../api/wa_contact_risk.dart';
import '../api/company_route.dart';
import '../core/util/bidi.dart';
import '../core/util/phone.dart';
import '../theme/colors.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import '../core/widgets/app_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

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
                isManual ? LucideIcons.smartphone300 : LucideIcons.zap300,
                size: compact ? 12 : 13,
                color: color,
              ),
              const SizedBox(width: 6),
              Text(
                isManual ? tl('وضع يدوي') : tl('وضع تلقائي'),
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
                Icon(LucideIcons.arrowRightLeft300, size: 11, color: color),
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
/// [targets] («على أيّ رقمٍ يُرسل»، المالك ٣٠ نوفمبر — [WaTargets]): رقمان ⇒ «أرسل إلى» بعلامةٍ لكلٍّ (المالك ٣٠ نوفمبر عصراً: «معلم
/// عليهم اثنيناتهم او هو يختار واحد من يمهم»): الاثنان معلَّمان من البداية ويُشال أيٌّ منهما (واحدٌ على الأقلّ)، إلّا حين بدأ المستدعي على
/// «الرقم الثاني» (الخادم اختاره: رقمه غائبٌ أو ليس على واتساب) فهو وحده. المختارون بترتيب الورقة في [ManualWaChoice.phones] وأوّلهم في
/// [ManualWaChoice.phone]. رقمٌ واحد ⇒ «إلى:» كما كان (ومعه «الرقم الثاني» إن كان هو).
///
/// [editable] (المالك ٣٠ نوفمبر: «بوضع اليدوي اعطي الوكيل امكانيه يعدل بالرساله كتابه»): بالوضع اليدويّ النصّ حقلٌ يُعدَّل قبل فتح
/// واتسابه، والمعدَّل يعود في [ManualWaChoice.message]؛ التلقائيّ يرسل النصّ كما هو.
Future<ManualWaChoice?> showManualWaPreviewSheet(
  BuildContext context, {
  required String title,
  required String phone,
  required String messagePreview,
  Color accent = AppColors.channelWhatsApp,
  String? autoBlockedReason,
  List<WaTarget> targets = const [],
  bool editable = true,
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
      editable: editable,
    ),
  );
}

class ManualWaChoice {
  const ManualWaChoice({
    required this.confirmed,
    required this.manualMode,
    this.phone,
    this.phones = const [],
    this.message,
  });
  final bool confirmed;
  final bool manualMode;

  /// أوّل من اختارهم الوكيل من [showManualWaPreviewSheet]`(targets:)` — null بلا أرقام (رقم المستدعي كما كان).
  final String? phone;

  /// كلّ المختارين بترتيب الورقة (رقمه ثمّ الثاني) — فارغةٌ بلا أرقام. رقمان ⇒ الرسالة لكلٍّ منهما ([sendTo]).
  final List<String> phones;

  /// النصّ بعد تعديل الوكيل بالوضع اليدويّ — null: كما عاينه (أو الإرسال تلقائيّ).
  final String? message;

  /// أرقام الإرسال: المختارون، وإلّا [fallback] (رقم المستدعي) وحده.
  List<String> sendTo(String fallback) => phones.isNotEmpty ? phones : [phone ?? fallback];
}

class _WaPreviewSheet extends StatefulWidget {
  const _WaPreviewSheet({
    required this.title,
    required this.phone,
    required this.messagePreview,
    required this.accent,
    this.autoBlockedReason,
    this.targets = const [],
    this.editable = true,
  });
  final String title;
  final String phone;
  final String messagePreview;
  final Color accent;

  /// لا «إرسال تلقائي» — يدويٌّ وحده بهذا السبب ([showManualWaPreviewSheet]).
  final String? autoBlockedReason;

  /// أرقام الإرسال ([WaTargets]) — رقمان ⇒ علامةٌ لكلٍّ قبل الإرسال.
  final List<WaTarget> targets;

  /// النصّ يُعدَّل بالوضع اليدويّ.
  final bool editable;

  @override
  State<_WaPreviewSheet> createState() => _WaPreviewSheetState();
}

class _WaPreviewSheetState extends State<_WaPreviewSheet> {
  /// ⚠️ يبدأ آمناً لا مجهولاً: الحارس لا يجوز أن يُعطّل الإرسال ريثما
  /// يسأل. تأخيرُ زرٍّ بانتظار استعلامٍ ثانويّ يُفسد كلّ إرسالٍ لأجل
  /// تحذيرٍ يخصّ واحداً من كلّ سبعين.
  ///
  /// خطر كلّ رقمٍ قُرئ — يُسأل مرّةً لكلّ رقم، واللافتة لأخطر المختارين.
  final _risks = <String, WaContactRisk>{};

  /// المختارون من [_WaPreviewSheet.targets] (فهارسهم) — الاثنان من البداية، إلّا إن بدأ المستدعي على «الرقم الثاني»، أو كان الثاني
  /// «رقم الإرسال» (١٠ ديسمبر: يبدأ عليه وحده، والأوّل «متجاهَل» يُعلَّم صراحةً إن أراده الوكيل).
  late final Set<int> _on = () {
    final n = widget.targets.length;
    if (n < 2) return <int>{0};
    final p = widget.targets.indexWhere((t) => t.primary);
    if (p >= 0) return <int>{p};
    final i = widget.targets.indexWhere((t) => WaTargets.same(t.phone, widget.phone));
    if (i >= 0 && widget.targets[i].second) return <int>{i};
    return <int>{for (var k = 0; k < n; k++) k};
  }();

  /// النصّ المعدَّل بالوضع اليدويّ.
  late final TextEditingController _msg = TextEditingController(text: widget.messagePreview);
  final _previewScroll = ScrollController();

  bool get _edited => _msg.text != widget.messagePreview;

  @override
  void initState() {
    super.initState();
    for (final p in _phones) {
      _loadRisk(p);
    }
  }

  @override
  void dispose() {
    _msg.dispose();
    _previewScroll.dispose();
    super.dispose();
  }

  Future<void> _loadRisk(String p) async {
    if (_risks.containsKey(p)) return;
    // الإرسال يخرج من واتساب الشركة المفتوحة — خطر الرقم لها صراحةً (لا لقسمٍ ظاهرٍ لشركةٍ أخرى ببادئته)
    final r = await CompanyRoute.runOpen(() => WaContactRiskApi.one(p));
    if (!mounted) return;
    setState(() => _risks[p] = r);
  }

  void _toggle(int i) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_on.contains(i)) {
        if (_on.length > 1) _on.remove(i); // واحدٌ على الأقلّ
      } else {
        _on.add(i);
      }
    });
    for (final p in _phones) {
      _loadRisk(p);
    }
  }

  /// المختارون بترتيب الورقة — وبلا أرقام رقم المستدعي.
  List<String> get _phones => widget.targets.isEmpty
      ? [widget.phone]
      : [for (var i = 0; i < widget.targets.length; i++) if (_on.contains(i)) widget.targets[i].phone];

  /// أخطر المختارين ومن هو (حين اختير أكثر من رقم) — للّافتة والزرّ.
  ({WaContactRisk risk, String? who}) get _worst {
    final many = _phones.length > 1;
    var risk = WaContactRisk.unknown;
    String? who;
    void consider(String p, String label) {
      final r = _risks[p];
      if (r != null && _rank(r.tier) > _rank(risk.tier)) {
        risk = r;
        who = many ? label : null;
      }
    }

    if (widget.targets.isEmpty) {
      consider(widget.phone, '');
    } else {
      for (var i = 0; i < widget.targets.length; i++) {
        if (_on.contains(i)) consider(widget.targets[i].phone, widget.targets[i].label);
      }
    }
    return (risk: risk, who: who);
  }

  static int _rank(WaRiskTier t) => switch (t) {
        WaRiskTier.confirm => 2,
        WaRiskTier.notice => 1,
        _ => 0,
      };

  String get title => widget.title;
  String get phone => _phones.first;
  String get messagePreview => widget.messagePreview;
  Color get accent => widget.accent;

  @override
  Widget build(BuildContext context) {
    final worst = _worst;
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
          // النصّ المعدَّل ولوحة المفاتيح على أضيق شاشة ⇒ تمرير لا فيض
          child: SingleChildScrollView(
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
                      child: Icon(ChannelIcons.whatsapp, color: accent, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: AppType.buttonBold()),
                          // رقمان ⇒ الاختيار تحت الرأس يقول «إلى»
                          if (widget.targets.length < 2) ...[
                            const SizedBox(height: 2),
                            Text(
                              // الرقم بصيغته المحلّيّة ومعزولاً (لا يتفكّك بين العربيّ)، و«إلى الرقم الثاني:» إن كان هو وحده
                              widget.targets.length == 1 && widget.targets.first.second
                                  ? tl('إلى {0}: {1}', [widget.targets.first.label, iso(localPhone(phone))])
                                  : tl('إلى: {0}', [iso(localPhone(phone))]),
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
                      icon: Icon(LucideIcons.x300, size: 20, color: AppColors.textMid),
                      onPressed: () => Navigator.of(context).pop(),
                      splashRadius: 20,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (widget.targets.length >= 2) ...[
                  _TargetPicker(targets: widget.targets, on: _on, accent: accent, onToggle: _toggle),
                  const SizedBox(height: 12),
                ],
                ManualWaModeBuilder(
                  // الإرسال التلقائيّ ممنوعٌ هنا ([autoBlockedReason]) ⇒ يدويٌّ وحده، والسبب مكان المبدِّل
                  builder: (ctx, chosenManual, setMode) {
                    final blocked = widget.autoBlockedReason;
                    final manualMode = blocked != null || chosenManual;
                    final editing = manualMode && widget.editable;
                    final both = _phones.length > 1;
                    final empty = editing && _msg.text.trim().isEmpty;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (editing)
                          _MessageEditor(
                            controller: _msg,
                            edited: _edited,
                            onChanged: () => setState(() {}),
                            onReset: () => setState(() => _msg.text = widget.messagePreview),
                          )
                        else ...[
                          // النصّ كاملاً كما سيصل (٢٦ ديسمبر: كان ثمانية أسطر فينقصّ آخره بصمت — رابط المتجر آخر رسالة الرمز)؛
                          // والطويل يُمرَّر داخل صندوقه فيبقى زرّ الإرسال ظاهراً.
                          Container(
                            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.42),
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              color: AppColors.surfaceInput,
                              borderRadius: BorderRadius.circular(R.sm),
                              border: Border.all(color: AppColors.border, width: 0.5),
                            ),
                            child: Scrollbar(
                              controller: _previewScroll,
                              thumbVisibility: true,
                              child: SingleChildScrollView(
                                controller: _previewScroll,
                                padding: const EdgeInsets.all(12),
                                child: Text(
                                  messagePreview,
                                  key: const ValueKey('wa-preview-text'),
                                  style: TextStyle(
                                    fontFamily: AppType.family,
                                    fontSize: 12.5,
                                    color: AppColors.textHi,
                                    height: 1.6,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          // عدّله باليدويّ ثمّ بدّل للتلقائيّ ⇒ يُقال إنّ التلقائيّ يرسل الأصل
                          if (widget.editable && _edited)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                tl('التعديل للإرسال من واتسابك وحده — التلقائيّ يرسل النصّ الأصليّ'),
                                key: const ValueKey('wa-edit-auto-note'),
                                style: AppType.muted(color: AppColors.warningOnSoft),
                              ),
                            ),
                        ],
                        if (both)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              manualMode
                                  ? tl('يُفتح واتسابك على الرقم الأوّل، وحين ترجع يظهر زرّ الرقم الثاني')
                                  : tl('تُرسل الرسالة لكلّ رقمٍ من المختارين'),
                              key: const ValueKey('wa-both-note'),
                              style: AppType.muted(),
                            ),
                          ),
                        const SizedBox(height: 12),
                        // حارس الحظر — راجع [_RiskBanner].
                        _RiskBanner(risk: worst.risk, who: worst.who),
                        if (blocked != null)
                          Row(
                            key: const ValueKey('wa-auto-blocked'),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Icon(LucideIcons.info300, size: 14, color: AppColors.textMid),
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
                            onPressed: empty
                                ? null
                                : () => Navigator.of(ctx).pop(
                                      ManualWaChoice(
                                        confirmed: true,
                                        manualMode: manualMode,
                                        phone: widget.targets.isEmpty ? null : _phones.first,
                                        phones: widget.targets.isEmpty ? const [] : List.unmodifiable(_phones),
                                        message: editing && _edited ? _msg.text : null,
                                      ),
                                    ),
                            icon: Icon(
                              manualMode ? LucideIcons.smartphone300 : LucideIcons.send300,
                              size: 15,
                            ),
                            label: Text(
                              manualMode ? tl('افتح واتسابي') : tl('إرسال تلقائي'),
                              style: TextStyle(
                                fontFamily: AppType.family,
                                fontSize: 13.5, height: 1.35,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: FilledButton.styleFrom(
                              // ⚠️ في درجة التأكيد يفقد الزرّ بريقه: يبقى
                              // متاحاً (المنع يُسكت ٦٠٪ من النظام) لكنّه لا
                              // يعود الخيار الذي تقع عليه الإصبع بلا تفكير.
                              backgroundColor: worst.risk.tier == WaRiskTier.confirm
                                  ? AppColors.textMid
                                  : (manualMode ? AppColors.brandAccent : accent),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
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
      ),
    );
  }
}

/// النصّ بالوضع اليدويّ: حقلٌ يكتب فيه الوكيل قبل فتح واتسابه، و«النصّ الأصليّ» يعيده.
class _MessageEditor extends StatelessWidget {
  const _MessageEditor({required this.controller, required this.edited, required this.onChanged, required this.onReset});
  final TextEditingController controller;
  final bool edited;
  final VoidCallback onChanged;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(LucideIcons.pencilLine300, size: 13, color: AppColors.textMid),
            const SizedBox(width: 6),
            Expanded(child: Text(tl('عدّل النصّ إن شئت — لهذه الرسالة وحدها'), style: AppType.muted())),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          key: const ValueKey('wa-preview-edit'),
          controller: controller,
          onChanged: (_) => onChanged(),
          minLines: 3,
          maxLines: 10,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          style: TextStyle(fontFamily: AppType.family, fontSize: 12.5, color: AppColors.textHi, height: 1.6),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: AppColors.surfaceInput,
            contentPadding: const EdgeInsets.all(12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(R.sm),
              borderSide: BorderSide(color: AppColors.border, width: 0.5),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(R.sm),
              borderSide: BorderSide(color: AppColors.border, width: 0.5),
            ),
          ),
        ),
        // عُدِّل ⇒ «النصّ الأصليّ» تحت الحقل عند طرفه (بجانب التلميح كان يزحمه على ٣٢٠ × ١٫٢)
        if (edited)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              key: const ValueKey('wa-edit-reset'),
              onPressed: onReset,
              icon: const Icon(LucideIcons.rotateCcw300, size: 13),
              label: Text(tl('النصّ الأصليّ')),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                textStyle: TextStyle(fontFamily: AppType.family, fontSize: 11.5, height: 1.35, fontWeight: FontWeight.w700),
              ),
            ),
          ),
      ],
    );
  }
}

/// «أرسل إلى»: رقم المشترك و«الواتساب الثاني» — صفٌّ لكلٍّ بعرض الورقة (لا رقم يُقصّ على ٣٢٠ × ١٫٢) بعلامته، والمعلَّم بلون الورقة.
class _TargetPicker extends StatelessWidget {
  const _TargetPicker({required this.targets, required this.on, required this.accent, required this.onToggle});
  final List<WaTarget> targets;
  final Set<int> on;
  final Color accent;
  final ValueChanged<int> onToggle;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tl('أرسل إلى'), style: AppType.label(color: AppColors.textMid)),
        const SizedBox(height: 6),
        for (var i = 0; i < targets.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          _TargetRow(
            key: ValueKey('wa-target-$i'),
            target: targets[i],
            selected: on.contains(i),
            // «رقم الإرسال» (١٠ ديسمبر): وسم الثاني، و«متجاهَل» لرقمه بالشركة
            tag: targets[i].primary ? true : (!targets[i].second && targets.any((t) => t.primary) ? false : null),
            accent: accent,
            onTap: () => onToggle(i),
          ),
        ],
      ],
    );
  }
}

class _TargetRow extends StatelessWidget {
  const _TargetRow({super.key, required this.target, required this.selected, required this.accent, required this.onTap, this.tag});
  final WaTarget target;
  final bool selected;

  /// «رقم الإرسال» (true) أو «متجاهَل» (false) — null بلا وسم.
  final bool? tag;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? accent : AppColors.textMid;
    return Semantics(
      checked: selected,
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
                Icon(selected ? LucideIcons.squareCheck300 : LucideIcons.square300, size: 16, color: fg),
                const SizedBox(width: 8),
                // الاسم بسطره كاملاً، والرقم يأخذ ما بقي: يصغر ولا يُقصّ (الأجنبيّ الطويل على ٣٢٠ × ١٫٢)
                Text(
                  target.label,
                  maxLines: 1,
                  softWrap: false,
                  style: selected ? AppType.bodyBold(color: AppColors.textHi) : AppType.body(color: AppColors.textHi),
                ),
                if (tag != null) ...[
                  const SizedBox(width: 6),
                  SendTag(send: tag!),
                ],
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
  const _RiskBanner({required this.risk, this.who});
  final WaContactRisk risk;

  /// أيّ المختارَين («الرقم الأوّل»/«الثاني») حين أُرسل لأكثر من رقم — يتقدّم السبب.
  final String? who;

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
              Icon(LucideIcons.info300, size: 13, color: AppColors.textMid),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  who == null ? tl('لم يسبق أن راسلك — الإرسال متاح') : tl('{0}: لم يسبق أن راسلك — الإرسال متاح', [who]),
                  style: AppType.muted(),
                ),
              ),
            ],
          ),
        );

      case WaRiskTier.confirm:
        final why0 = risk.dead
            ? tl('هذا الرقم لا يستقبل رسائلك — أُثبت ذلك بمحاولاتٍ سابقة.')
            : tl('أرسلتَ له {0} رسالة ولم يردّ مرّةً واحدة.', [risk.ignored]);
        final why = who == null ? why0 : '$who: $why0';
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
              Icon(LucideIcons.triangleAlert300,
                  size: 16, color: AppColors.error),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tl('إرسالٌ يعرّضك للحظر'),
                        style: AppType.bodyStrong(color: AppColors.error)),
                    const SizedBox(height: 2),
                    Text(why, style: AppType.muted()),
                    const SizedBox(height: 2),
                    Text(
                      tl('هذا النمط — رسائل متكرّرة بلا ردّ — هو ما يُبلَّغ عنه '
                      'فتُحظر جلستك. وبلاغٌ واحد يكفي.'),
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
