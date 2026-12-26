import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../services/receipt_layout.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'controls.dart';
import 'designer_controller.dart';
import 'var_picker_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الورق والخطّ» (spec §4.4): القوالب، و«حجم الوصل»، والورق (٥٨ / ٨٠ / مخصّص / A4)، والهوامش، وحجم الخطّ العامّ، والشعار
/// ورمز QR، والعملة، و«أسود فقط»، وفاصل الصفوف، وخطّ عناوين الأقسام، والطباعة التلقائيّة. نوع الخطّ وارتفاع السطر
/// والألوان والرموز لا يرسمها التطبيق في المرحلة ١ — فلا تُعرض هنا (الموقع يعدّلها).
class PaperTab extends StatelessWidget {
  const PaperTab({super.key, required this.controller, required this.qrAvailable});

  final ReceiptDesignController controller;
  final bool qrAvailable;

  ReceiptDesignController get c => controller;

  num _v1(String k) {
    final v = c.design[k];
    return v is num ? v : receiptV1AllDefaults[k]! as num;
  }

  String _s1(String k) {
    final v = c.design[k];
    return v is String ? v : receiptV1AllDefaults[k]! as String;
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final draft = c.draft;
    final a4 = c.paperSize == 'a4';
    final width = _v1('paper_width_mm');
    final paper = a4 ? 'a4' : (width == 58 ? '58' : (width == 80 ? '80' : 'custom'));
    final pinned = c.pinnedCount;
    final l = c.layout ?? const <String, dynamic>{};
    final margins = ['margin_top_mm', 'margin_right_mm', 'margin_bottom_mm', 'margin_left_mm'].map(_v1).toSet();
    return ListView(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.huge),
      children: [
        DesignerCard(
          title: tl('قوالب جاهزة'),
          icon: LucideIcons.layoutTemplate300,
          children: [
            DesignerField(
              label: tl('تغيّر الورق والحجم والكثافة وحدها — الحقول والنصوص كما هي'),
              child: Wrap(
                spacing: Sp.x6,
                runSpacing: Sp.x6,
                children: [
                  for (final id in receiptTemplateIds)
                    DesignerChip(
                      label: receiptTemplates[id]!.label,
                      selected: false,
                      onTap: () => c.applyTemplate(id),
                    ),
                ],
              ),
            ),
            if (pinned > 0)
              DesignerField(
                label: tl('{0} — لا تتغيّر بالقوالب ولا بحجم الخطّ', [_pinnedPhrase(pinned)]),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DesignerChip(label: tl('إرجاعها للتلقائي'), selected: false, onTap: c.unpinAll),
                ),
              ),
          ],
        ),
        DesignerCard(
          title: tl('الورق والحجم'),
          icon: LucideIcons.scroll300,
          children: [
            DesignerField(
              label: tl('حجم الوصل'),
              hint: draft.preset == null ? tl('مخصّص — لا يطابق واحداً من الثلاثة') : null,
              child: DesignerChoice<String>(
                values: receiptDensities,
                labels: {for (final e in receiptPresets.entries) e.key: e.value.label},
                value: draft.preset,
                onChanged: (v) {
                  if (v != null) c.applyPreset(v);
                },
              ),
            ),
            DesignerField(
              label: tl('الورق'),
              hint: tl('الطابعة تطبع بإعداد «الطابعة الافتراضية» في الجهاز'),
              child: DesignerChoice<String>(
                values: const ['58', '80', 'custom', 'a4'],
                labels: {'58': tl('58 ملم'), '80': tl('80 ملم'), 'custom': tl('مخصّص'), 'a4': 'A4'},
                value: paper,
                onChanged: (v) => switch (v) {
                  '58' => c.setPaper('pos', widthMm: 58),
                  '80' => c.setPaper('pos', widthMm: 80),
                  'a4' => c.setPaper('a4'),
                  _ => c.setPaper('pos', widthMm: width == 58 || width == 80 ? 72 : width),
                },
              ),
            ),
            if (paper == 'custom')
              DesignerField(
                label: tl('عرض الورق'),
                child: MmStepper(
                  value: width,
                  min: 50,
                  max: 120,
                  step: 1,
                  onChanged: (v) => c.setPaper('pos', widthMm: v),
                ),
              ),
            if (!a4)
              DesignerField(
                label: tl('الهوامش'),
                hint: margins.length > 1 ? tl('الهوامش الأربع غير متساوية — التعديل يوحّدها') : null,
                child: MmStepper(
                  value: _v1('margin_top_mm'),
                  min: 0,
                  max: 30,
                  step: 1,
                  onChanged: c.setMargins,
                ),
              ),
            DesignerField(
              label: tl('حجم الخطّ العامّ'),
              hint: tl('العناصر المثبّتة بالنقطة لا تتغيّر'),
              child: DesignerStepper(
                text: tl('{0}٪', [c.fontPct]),
                onMinus: c.fontPct <= 80 ? null : () => c.setFontPct(c.fontPct - 5),
                onPlus: c.fontPct >= 130 ? null : () => c.setFontPct(c.fontPct + 5),
              ),
            ),
          ],
        ),
        DesignerCard(
          title: qrAvailable ? tl('الشعار ورمز QR') : tl('الشعار'),
          icon: LucideIcons.image300,
          children: [
            Row(
              children: [
                Expanded(
                  child: DesignerField(
                    label: tl('ارتفاع الشعار'),
                    child: MmStepper(
                      value: _v1('logo_size_mm'),
                      min: 8,
                      max: 50,
                      step: 1,
                      onChanged: (v) => c.setV1('logo_size_mm', v),
                    ),
                  ),
                ),
              ],
            ),
            DesignerField(
              label: tl('محاذاة الشعار'),
              child: DesignerChoice<String>(
                values: receiptHAligns,
                labels: designerAlignLabels,
                value: _s1('logo_align'),
                onChanged: (v) => c.setV1('logo_align', v ?? 'center'),
              ),
            ),
            if (qrAvailable) ...[
              DesignerField(
                label: tl('حجم رمز QR'),
                child: MmStepper(
                  value: _v1('qr_size_mm'),
                  min: 15,
                  max: 60,
                  step: 1,
                  onChanged: (v) => c.setV1('qr_size_mm', v),
                ),
              ),
              DesignerField(
                label: tl('محاذاة رمز QR'),
                child: DesignerChoice<String>(
                  values: receiptHAligns,
                  labels: designerAlignLabels,
                  value: _s1('qr_align'),
                  onChanged: (v) => c.setV1('qr_align', v ?? 'center'),
                ),
              ),
            ] else
              Padding(
                padding: const EdgeInsets.only(bottom: Sp.md),
                child: Text(tl('رمز QR غير متاح لهذه الشركة — لا يُطبع على وصلها'), style: AppType.muted()),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.md),
              child: Text(tl('الشعار يُرفع من الموقع («قوالب الطباعة»).'), style: AppType.muted()),
            ),
          ],
        ),
        DesignerCard(
          title: tl('الشكل'),
          icon: LucideIcons.paintbrush300,
          children: [
            DesignerField(label: tl('العملة'), child: _CurrencyPicker(controller: c)),
            DesignerSwitchRow(
              label: tl('أسود فقط (توفير الحبر)'),
              hint: tl('لوصل A4 — الوصل الحراريّ يُطبع بالأسود دائماً'),
              value: l['mono'] == true,
              onChanged: (v) => c.setLayoutKey('mono', v ? true : null),
            ),
            const SizedBox(height: Sp.sm),
            DesignerField(
              label: tl('فاصل الصفوف'),
              child: DesignerChoice<String>(
                values: receiptSeps,
                labels: designerSepLabels,
                value: _s1('row_separator'),
                onChanged: (v) => c.setV1('row_separator', v ?? 'dotted'),
              ),
            ),
            DesignerSwitchRow(
              label: tl('خطّ تحت عناوين الأقسام'),
              value: c.design['section_title_underline'] != false,
              onChanged: (v) => c.setV1('section_title_underline', v),
            ),
            const SizedBox(height: Sp.sm),
          ],
        ),
        DesignerCard(
          title: tl('الطباعة'),
          icon: LucideIcons.printer300,
          children: [
            DesignerSwitchRow(
              label: tl('طباعة الوصل تلقائياً'),
              hint: tl('خانة «طباعة وصل» تأتي معلَّمة بعد التفعيل والتمديد والتسديد'),
              value: c.autoPrint,
              onChanged: (v) => c.setColumn('auto_print', v),
            ),
            const SizedBox(height: Sp.sm),
          ],
        ),
        Text(
          tl('الخطّ والطول قد يختلفان قليلاً عن الموقع. نوع الخطّ وارتفاع السطر والألوان من الموقع.'),
          style: AppType.muted(color: AppColors.textLow),
        ),
      ],
    );
  }
}

/// «العملة»: د.ع / دينار / IQD / بلا / مخصّص (≤ ٨ أحرف) — `layout.currency` ('' = بلا وحدة، «د.ع» = الافتراضيّ فلا يُحفظ).
class _CurrencyPicker extends StatefulWidget {
  const _CurrencyPicker({required this.controller});
  final ReceiptDesignController controller;

  @override
  State<_CurrencyPicker> createState() => _CurrencyPickerState();
}

class _CurrencyPickerState extends State<_CurrencyPicker> {
  /// تُطبع على الوصل كما هي ⇒ قيمةٌ لا نصّ واجهة: لا تُترجَم. (🐛 كانت القيم `tl('د.ع')`: بالإنجليزيّ شريحتا «IQD»، ولا شريحةَ
  /// مختارةٌ للافتراضيّ ولا رجوعَ إليه، و«دينار» يُحفظ ويُطبع «dinars».)
  static const _printed = ['د.ع', 'دينار', 'IQD'];
  static Map<String, String> get _presets => {for (final c in _printed) c: c, '': tl('بلا')};
  bool _custom = false;

  String get _currency {
    final cur = widget.controller.layout?['currency'];
    return cur is String ? cur.trim() : receiptDefaultCurrency;
  }

  @override
  void initState() {
    super.initState();
    _custom = !_presets.containsKey(_currency);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cur = _currency;
    final custom = _custom || !_presets.containsKey(cur);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DesignerChoice<String>(
          values: const [..._printed, '', 'custom'],
          labels: {..._presets, 'custom': tl('مخصّص')},
          value: custom ? 'custom' : cur,
          onChanged: (v) {
            if (v == null) return;
            if (v == 'custom') {
              setState(() => _custom = true);
              return;
            }
            setState(() => _custom = false);
            c.setLayoutKey('currency', v == receiptDefaultCurrency ? null : v);
          },
        ),
        if (custom) ...[
          const SizedBox(height: Sp.x6),
          TemplatedInput(
            value: _presets.containsKey(cur) ? '' : cur,
            hint: tl('مثل: \$ أو ألف'),
            maxLength: receiptLimits3['currency']!.toInt(),
            vars: false,
            kind: 'activation',
            sampleVars: const {},
            onChanged: (v) => c.setLayoutKey('currency', v.trim(), typing: true),
          ),
        ],
      ],
    );
  }
}

/// «عنصرٌ واحد / عنصران / 3 عناصر / 11 عنصراً بحجمٍ مثبّت».
String _pinnedPhrase(int n) => switch (n) {
      1 => tl('عنصرٌ واحد بحجمٍ مثبّت'),
      2 => tl('عنصران بحجمٍ مثبّت'),
      <= 10 => tl('{0} عناصر بحجمٍ مثبّت', [n]),
      _ => tl('{0} عنصراً بحجمٍ مثبّت', [n]),
    };
