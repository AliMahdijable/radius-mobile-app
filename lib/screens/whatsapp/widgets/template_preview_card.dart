import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/whatsapp_api.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/wa_format.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// الطلب (يُحقن في الاختبار): نوع القالب ومسودّته ⇒ المعاينة أو رسالة التعذّر.
typedef TemplatePreviewFetch = Future<({TemplatePreview? preview, String? message})> Function(String type, String content);

/// «هكذا تصل» تحت نصّ القالب (٢٠ ديسمبر ٢٠٢٦ — المالك: «طريقة أضيف معاينة للقوالب حتى الوكيل يشوف شكل القالب شلون راح يرسل
/// بالرسائل» ثمّ «اي ابدي بالخمسة»).
///
/// فقاعة رسالةٍ تتحدّث وهو يكتب (بعد توقّفه [debounce]): المتغيّرات مملوءةٌ ببيانات مشتركٍ نموذجيّ وبمعلومات حسابه ورمزه، وبصيغتَي
/// المبلغ والتاريخ وسُمك الخطّ كما يمرّ بها كلّ إرسال — الخادم يملؤها بالطبقة نفسها (`/api/v2/whatsapp/template/preview`)، والعريض
/// والمائل والمشطوب كما يرسمها واتساب ([waSpans]). متغيّرٌ لا يعرفه الخادم يُقال بسطرٍ تحتها. ردٌّ قديم (نصٌّ تغيّر بعده) لا يُرسم،
/// والتعذّر سطرٌ بزرّ إعادة ولا يمنع الحفظ.
class TemplatePreviewCard extends StatefulWidget {
  const TemplatePreviewCard({
    super.key,
    required this.type,
    required this.controller,
    this.fetch,
    this.debounce = const Duration(milliseconds: 700),
  });

  final String type;
  final TextEditingController controller;
  final TemplatePreviewFetch? fetch;
  final Duration debounce;

  @override
  State<TemplatePreviewCard> createState() => _TemplatePreviewCardState();
}

class _TemplatePreviewCardState extends State<TemplatePreviewCard> {
  Timer? _timer;
  int _seq = 0;
  bool _loading = false;
  TemplatePreview? _shown;
  String? _error;

  /// آخر نصٍّ طُلبت معاينته — تغيّر المؤشّر وحده لا يطلب من جديد
  String? _asked;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onText);
    // أوّل معاينةٍ بعد أوّل رسمٍ مباشرةً (لا انتظار للكتابة)
    WidgetsBinding.instance.addPostFrameCallback((_) => _request(widget.controller.text));
  }

  @override
  void didUpdateWidget(covariant TemplatePreviewCard old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onText);
      widget.controller.addListener(_onText);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.controller.removeListener(_onText);
    super.dispose();
  }

  void _onText() {
    final text = widget.controller.text;
    if (text == _asked) return;
    _timer?.cancel();
    _timer = Timer(widget.debounce, () => _request(text));
  }

  Future<void> _request(String text) async {
    if (!mounted) return;
    _asked = text;
    final seq = ++_seq;
    if (text.trim().isEmpty) {
      setState(() {
        _shown = null;
        _error = null;
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    final fetch = widget.fetch ?? (String type, String content) => WhatsAppApi.templatePreview(type: type, content: content);
    final r = await fetch(widget.type, text);
    if (!mounted || seq != _seq) return; // كُتب نصٌّ أحدث منذ الطلب
    setState(() {
      _loading = false;
      if (r.preview != null) {
        _shown = r.preview;
        _error = null;
      } else {
        _error = r.message ?? tl('تعذّرت المعاينة الآن');
      }
    });
  }

  void _retry() {
    _timer?.cancel();
    _request(widget.controller.text);
  }

  @override
  Widget build(BuildContext context) {
    final empty = widget.controller.text.trim().isEmpty;
    final p = empty ? null : _shown;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Icon(LucideIcons.eye300, size: 13, color: AppColors.textMid),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              tl('هكذا تصل'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ),
          if (_loading && !empty)
            SizedBox(
              key: const ValueKey('tpl-preview-busy'),
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.5, color: AppColors.textLow),
            ),
        ]),
        const SizedBox(height: 4),
        Container(
          key: const ValueKey('tpl-preview'),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: AppColors.surfaceInput, borderRadius: BorderRadius.circular(R.sm)),
          child: empty
              ? Text(tl('اكتب نصّ الرسالة لترى كيف تصل'), style: AppType.micro(color: AppColors.textLow))
              : p != null
                  ? _bubble(p)
                  : _error != null
                      ? _errorLine(_error!)
                      : Text(tl('جارٍ تجهيز المعاينة…'), style: AppType.micro(color: AppColors.textLow)),
        ),
        if (p != null && p.unknown.isNotEmpty) ...[
          const SizedBox(height: 6),
          Container(
            key: const ValueKey('tpl-preview-unknown'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: AppColors.warningSoftBg, borderRadius: BorderRadius.circular(R.sm)),
            child: Text(
              tl('متغيّرٌ غير معروف: {0} — يصل كما كُتب', [isoJoin(p.unknown, '، ')]),
              style: AppType.micro(color: AppColors.warningOnSoft),
            ),
          ),
        ],
        // معاينةٌ سابقة معروضة وتعذّرت الأحدث: يُقال تحتها (لا تُحسب الحاليّة)
        if (p != null && _error != null) ...[
          const SizedBox(height: 4),
          _errorLine(_error!),
        ],
        const SizedBox(height: 4),
        Text(
          tl('بيانات مشتركٍ نموذجيّ، ومعلوماتك ورمزك وشكل المبالغ والتاريخ كما تُرسل'),
          style: AppType.micro(color: AppColors.textLow),
        ),
      ],
    );
  }

  Widget _bubble(TemplatePreview p) {
    final base = AppType.body(color: AppColors.textHi);
    return LayoutBuilder(builder: (context, c) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: c.maxWidth * 0.94),
          child: Container(
            key: const ValueKey('tpl-preview-bubble'),
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 5),
            decoration: BoxDecoration(
              color: AppColors.channelWhatsAppSoftBg,
              borderRadius: const BorderRadiusDirectional.only(
                topStart: Radius.circular(3),
                topEnd: Radius.circular(12),
                bottomStart: Radius.circular(12),
                bottomEnd: Radius.circular(12),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text.rich(
                  TextSpan(children: waSpans(p.wa, base)),
                  key: const ValueKey('tpl-preview-text'),
                ),
                const SizedBox(height: 2),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(tl('الآن'), style: AppType.micro(color: AppColors.textLow)),
                    const SizedBox(width: 3),
                    const Icon(LucideIcons.checkCheck, size: 13, color: AppColors.channelWhatsApp),
                  ]),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget _errorLine(String message) => Wrap(
        key: const ValueKey('tpl-preview-error'),
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        children: [
          Text(message, style: AppType.micro(color: AppColors.textMid)),
          TextButton(
            onPressed: _retry,
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            child: Text(tl('أعد المحاولة')),
          ),
        ],
      );
}
