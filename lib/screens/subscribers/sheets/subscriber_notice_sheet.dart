import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/broadcast_api.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../models/subscriber.dart';
import '../../../services/merged_mode.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../widgets/delivery_channels.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// أقصى نصّ التبليغ — كحدّ الخادم (NOTICE_MAX_LEN).
const int kNoticeMaxLength = 2000;

/// «إرسال تبليغ» لمشتركٍ واحد (٩ ديسمبر — المالك: «زر ارسال اشعار او ارسال رسالة للمشترك … يكتب كتابة ويحدد القناة اللي يريدها»):
/// نصٌّ حرّ + «قناة الإرسال» ([DeliveryChannelsPicker] نفسه: تلقائي، أو واتساب/تلغرام/التطبيق معاً أو منفردة) ⇒
/// [BroadcastApi.subscriberNotice]. الخادم يرسله بلا قفل حملات (صفٌّ يسبق التبليغات). ⇒ نصّ النجاح من الخادم (يعرضه المستدعي)، أو null
/// إن أُغلقت. الخطأ يبقى داخل الورقة بنصّ الخادم كما هو (المستثنون من الرسائل، لا قناة تصله، ضغطتان معاً).
Future<String?> showSubscriberNoticeSheet(BuildContext context, Subscriber sub) {
  return showAppSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => SubscriberNoticeSheet(sub: sub),
  );
}

class SubscriberNoticeSheet extends StatefulWidget {
  const SubscriberNoticeSheet({super.key, required this.sub, this.send});
  final Subscriber sub;

  /// للاختبار: بديل [BroadcastApi.subscriberNotice].
  final Future<({bool ok, List<String> via, String? message, String? code})> Function({
    String? idx,
    String? username,
    String? phone,
    required String text,
    required DeliveryChoice channels,
  })? send;

  @override
  State<SubscriberNoticeSheet> createState() => _SubscriberNoticeSheetState();
}

class _SubscriberNoticeSheetState extends State<SubscriberNoticeSheet> {
  final _ctrl = TextEditingController();
  DeliveryChoice _choice = const DeliveryChoice.auto();
  bool _busy = false;
  String? _err;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  bool get _canSend => !_busy && _ctrl.text.trim().isNotEmpty && _ctrl.text.trim().length <= kNoticeMaxLength;

  Future<void> _send() async {
    if (!_canSend) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final s = widget.sub;
    final text = _ctrl.text.trim();
    // بشركة صفّ المشترك (MergedOps.write) — صفّ «كل الشركات» من شركةٍ أخرى مقفلٌ قبل هنا (الخادم لا يوجّه هذا المسار بعد).
    final r = await MergedOps.write(
      widget.sub,
      () => (widget.send ?? BroadcastApi.subscriberNotice)(
        idx: s.idx,
        username: s.username,
        phone: s.phone,
        text: text,
        channels: _choice,
      ),
    );
    if (!mounted) return;
    if (r.ok) {
      Navigator.of(context).pop(r.message ?? tl('أُرسل التبليغ'));
      return;
    }
    setState(() {
      _busy = false;
      _err = r.message ?? tl('تعذّر إرسال التبليغ');
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final name = widget.sub.fullName.trim().isNotEmpty ? widget.sub.fullName.trim() : widget.sub.username;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.megaphone300,
        title: tl('إرسال تبليغ'),
        subtitle: tl('{0} — اكتب الرسالة واختر القناة', [name]),
        subtitleMaxLines: 2,
        tint: AppColors.brand,
        tintBg: AppColors.brand.withValues(alpha: 0.12),
        onClose: () {
          if (!_busy) Navigator.of(context).pop();
        },
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('notice-text'),
            controller: _ctrl,
            enabled: !_busy,
            minLines: 4,
            maxLines: 8,
            maxLength: kNoticeMaxLength,
            maxLengthEnforcement: MaxLengthEnforcement.enforced,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            style: AppType.body(color: AppColors.textHi),
            decoration: InputDecoration(
              hintText: tl('نصّ التبليغ…'),
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() => _err = null),
          ),
          const SizedBox(height: Sp.sm),
          Text(tl('قناة الإرسال'), style: AppType.label(color: AppColors.textMid)),
          const SizedBox(height: Sp.sm),
          DeliveryChannelsPicker(
            key: const ValueKey('notice-channels'),
            value: _choice,
            enabled: !_busy,
            onChanged: (v) => setState(() {
              _choice = v;
              _err = null;
            }),
          ),
          if (_err != null) ...[
            const SizedBox(height: Sp.md),
            Container(
              key: const ValueKey('notice-error'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                color: AppColors.dangerSoftBg,
                border: Border.all(color: AppColors.dangerSoftBorder),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Text(_err!, style: AppType.label(color: AppColors.dangerOnSoft)),
            ),
          ],
        ],
      ),
      footer: FilledButton(
        key: const ValueKey('notice-send'),
        onPressed: _canSend ? _send : null,
        child: _busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Text(tl('إرسال')),
      ),
    );
  }
}
