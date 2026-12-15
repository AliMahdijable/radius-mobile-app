import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/message_style_api.dart';
import '../../../core/util/msg_format.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «شكل المبالغ والتاريخ» (١٣ ديسمبر — المالك: «فورمات السعر … IQD او دينار عراقي، وتنسيق الوقت 3 صيغ … كل وكيل اعدادات
/// مستقلة»): المبلغ IQD أو «دينار عراقي»، والتاريخ بثلاث صيغ بمثال كلٍّ منها، ومعاينةٌ من الخادم نفسه؛ كلّ ضغطةٍ تحفظ حقلها وحده.
/// «د.ع» خيارٌ ثالث (١٥ ديسمبر — المالك: «خلي يضيفون صنف ثالث د . ع كترميز للسعر»): «45,000 د.ع»، والوصل يبقى «د.ع» كما هو.
/// لم يختر ⇒ تُعرض «IQD» و«السنة أوّلاً» (الشكل الحاليّ) ولا يُحفظ شيءٌ حتى يختار. الموظّف بلا «قوالب الواتساب» يراها مقفلةً
/// بمكانها. خادمٌ أقدم (بلا الخيارات) أو بلا صلاحيّة ⇒ لا بطاقة.
class MessageFormatCard extends StatefulWidget {
  const MessageFormatCard({super.key});

  @override
  State<MessageFormatCard> createState() => _MessageFormatCardState();
}

class _MessageFormatCardState extends State<MessageFormatCard> {
  MessageStyle? _style;
  String? _pickedCurrency;
  String? _pickedDate;
  bool _saving = false;

  static const _currencyLabels = {'iqd': 'IQD', 'dinar': 'دينار عراقي', 'da': kDa};
  static const _dateLabels = {'ymd': 'السنة أوّلاً', 'dmy': 'اليوم أوّلاً', 'words': 'بالكلمات'};

  @override
  void initState() {
    super.initState();
    MessageStyleApi.load().then((s) {
      if (mounted && s != null && s.formats) setState(() => _style = s);
    });
  }

  bool get _locked => Perms.isEmployee && !Perms.has('whatsapp.templates');
  String get _currency => _pickedCurrency ?? _style?.currency ?? 'iqd';
  String get _date => _pickedDate ?? _style?.date ?? 'ymd';

  Future<void> _save({String? currency, String? date}) async {
    final s = _style;
    if (s == null || _saving) return;
    if ((currency != null && currency == _currency) || (date != null && date == _date)) return;
    if (_locked) {
      showSheetSnack(context, tl('لا صلاحيّة لتعديل قوالب الرسائل'), isError: true);
      return;
    }
    setState(() {
      _pickedCurrency = currency;
      _pickedDate = date;
      _saving = true;
    });
    final r = await MessageStyleApi.saveFormat(currency: currency, date: date);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (r.ok) {
        final f = r.format ?? MsgFormat(currency: currency ?? s.currency, date: date ?? s.date);
        _style = s.copyWith(currency: f.currency, date: f.date, clearCurrency: f.currency == null, clearDate: f.date == null);
      }
      _pickedCurrency = null;
      _pickedDate = null;
    });
    final done = currency != null
        ? (currency == 'dinar'
            ? tl('المبالغ في رسائلك «دينار عراقي»')
            : currency == 'da'
                ? tl('المبالغ في رسائلك «د.ع»')
                : tl('المبالغ في رسائلك بـ IQD'))
        : (date == 'words'
            ? tl('التاريخ في رسائلك بالكلمات')
            : date == 'dmy'
                ? tl('التاريخ في رسائلك باليوم أوّلاً')
                : tl('التاريخ في رسائلك بالسنة أوّلاً'));
    showSheetSnack(context, r.ok ? done : (r.error ?? tl('تعذّر الحفظ')), isError: !r.ok);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = _style;
    if (s == null) return const SizedBox.shrink();
    final datePv = s.formatPreviews['date'] ?? const <String, String>{};
    final sample = s.formatPreviews['sample']?['$_currency:$_date'] ?? '';
    final base = AppType.body(color: AppColors.textBody).copyWith(height: 1.6);
    return Container(
      key: const ValueKey('msg-format-card'),
      margin: const EdgeInsets.only(bottom: Sp.md),
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(_locked ? LucideIcons.lock300 : LucideIcons.calendarDays300, size: 18, color: _locked ? AppColors.textLow : AppColors.channelWhatsApp),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(tl('شكل المبالغ والتاريخ'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textHi))),
          if (_saving) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        const SizedBox(height: Sp.xs),
        Text(tl('في رسائلك للمشترك — واتساب وتلغرام وتطبيق المشترك. «نسخ كلّ المعلومات» يتبعه، والوصل يكتب «دينار عراقي» حين تختاره.'),
            style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.5)),
        const SizedBox(height: Sp.sm),
        Text(tl('المبلغ'), style: AppType.micro(color: AppColors.textMid)),
        const SizedBox(height: Sp.xs),
        Opacity(
          opacity: _locked ? 0.55 : 1,
          child: SheetSegmented(
            key: const ValueKey('msg-format-currency'),
            // «د.ع» كما تُكتب بالرسالة بلا tl: ترجمتها بالواجهة الإنجليزيّة «IQD» فتلتبس بالخيار الأوّل
            labels: [for (final c in MsgFormat.currencies) c == 'da' ? kDa : tl(_currencyLabels[c]!)],
            selectedIndex: MsgFormat.currencies.indexOf(_currency).clamp(0, MsgFormat.currencies.length - 1),
            onSelect: (i) => _save(currency: MsgFormat.currencies[i]),
          ),
        ),
        const SizedBox(height: Sp.sm),
        Text(tl('التاريخ'), style: AppType.micro(color: AppColors.textMid)),
        const SizedBox(height: Sp.xs),
        for (final f in MsgFormat.dates) _dateRow(f, datePv[f]),
        const SizedBox(height: Sp.xs),
        Container(
          key: const ValueKey('msg-format-sample'),
          padding: const EdgeInsets.all(Sp.md),
          decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
          child: Semantics(liveRegion: true, child: Text(sample, style: base)),
        ),
      ]),
    );
  }

  Widget _dateRow(String f, String? example) {
    final on = f == _date;
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.xs),
      child: Opacity(
        opacity: _locked ? 0.55 : 1,
        child: Material(
          color: on ? AppColors.brandSoftBg : AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(R.md),
            side: BorderSide(color: on ? AppColors.brandSoftBorder : AppColors.border),
          ),
          child: InkWell(
            key: ValueKey('msg-format-date-$f'),
            borderRadius: BorderRadius.circular(R.md),
            onTap: () => _save(date: f),
            child: Semantics(
              selected: on,
              button: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: Sp.md,
                  runSpacing: 2,
                  children: [
                    Text(tl(_dateLabels[f]!),
                        style: AppType.body(color: on ? AppColors.brandOnSoft : AppColors.textMid)
                            .copyWith(fontWeight: on ? FontWeight.w600 : FontWeight.w400)),
                    if (example != null && example.isNotEmpty) Text(example, style: AppType.micro(color: AppColors.textMid)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
