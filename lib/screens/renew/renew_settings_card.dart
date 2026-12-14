import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/renew_requests_api.dart';
import '../../core/util/amount_input.dart';
import '../../core/util/bidi.dart' show iso;
import '../../core/util/format.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/merged_section.dart';
import '../../services/pay_qr.dart' show PayQrPicker;
import 'pay_qr_field.dart';
import 'renew_requests_screen.dart';
import 'renew_widgets.dart' show renewMonthsLabel, renewDueLabel;
import '../../services/merged_text.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «طلب التجديد من التطبيق» في «بوابة المشترك» (٤ نوفمبر): مفتاح الوكيل (مشتركوه يرون زرّ الطلب) + أين يحوّلون (زين كاش/الماستر)
/// + ملاحظة لهم. يظهر حين يُفتح المفتاح العامّ لحسابه وحده؛ والحفظ بـ«تعديل إعدادات النظام» (بدونها للقراءة بقفل).
/// «باركود الدفع» (٢٥ نوفمبر): صورة باركود لكلّ طريقة + «مع الرقم / الباركود وحده» — حين يقول الخادم qr_available وحده.
class RenewSettingsCard extends StatefulWidget {
  const RenewSettingsCard({super.key, this.qrPicker});

  /// للاختبار: اختيار صورة الباركود بلا معرض.
  final PayQrPicker? qrPicker;

  @override
  State<RenewSettingsCard> createState() => _RenewSettingsCardState();
}

class _RenewSettingsCardState extends State<RenewSettingsCard> {
  RenewAccess? _a;
  bool _busy = false;
  final _zain = TextEditingController();
  final _master = TextEditingController();
  final _note = TextEditingController();
  // «زيادة الآجل»: المبلغ لكلّ شهر كما يُكتب (0 = بلا زيادة) — يُحفظ وحده بزرّه
  final _fee = TextEditingController();
  int _feeValue = 0;
  String _base = '';
  // «باركود الدفع»: حال كلّ طريقة الآن وكما حُفظت
  Map<String, PayQrDraft> _qr = const {};
  Map<String, PayQrDraft> _qrBase = const {};

  @override
  void initState() {
    super.initState();
    _load();
    for (final c in [_zain, _master, _note]) {
      c.addListener(_onEdit);
    }
  }

  @override
  void dispose() {
    _zain.dispose();
    _master.dispose();
    _note.dispose();
    _fee.dispose();
    super.dispose();
  }

  void _onEdit() => setState(() {});

  String get _current => '${_zain.text.trim()}|${_master.text.trim()}|${_note.text.trim()}';
  Map<String, Object?> get _qrChanges => _a?.qrAvailable == true ? payQrPatch(_qr, _qrBase) : const {};
  bool get _dirty => _current != _base || _qrChanges.isNotEmpty;

  /// «زيادة الآجل» بالحقل كما حُفظت.
  void _fillFee(RenewAccess a) {
    _feeValue = a.creditFee ?? 0;
    _fee.text = AmountShorthand.format(_feeValue);
  }

  void _fill(RenewAccess a) {
    _fillFee(a);
    _zain.text = a.zaincash ?? '';
    _master.text = a.master ?? '';
    _note.text = a.note ?? '';
    _base = _current;
    _qrBase = {
      'zaincash': PayQrDraft(url: a.zaincashQr, qrOnly: a.zaincashQr != null && a.zaincashQrOnly),
      'master': PayQrDraft(url: a.masterQr, qrOnly: a.masterQr != null && a.masterQrOnly),
    };
    _qr = Map.of(_qrBase);
  }

  Future<void> _load() async {
    final a = await RenewRequestsApi.access();
    if (!mounted || a == null) return;
    setState(() {
      _a = a;
      _fill(a);
    });
  }

  Future<void> _save({bool? enabled, bool? debtEnabled, bool? creditEnabled, bool creditFollow = false, bool? creditBlock, bool setCreditMax = false,
      int? creditMax, bool setCreditDueMax = false, int? creditDueMax, bool setCreditFee = false, int? creditFee}) async {
    setState(() => _busy = true);
    final creditOpt = creditBlock != null || setCreditMax || setCreditDueMax;
    final r = enabled != null
        ? await RenewRequestsApi.saveSettings(enabled: enabled)
        : debtEnabled != null
            ? await RenewRequestsApi.saveSettings(debtEnabled: debtEnabled)
            : creditFollow
                // «خلّيه يتبع الرئيسي» (١٠ ديسمبر): الوحدة ترجع لقيم الوكيل صاحب الرمز
                ? await RenewRequestsApi.saveSettings(creditFollow: true)
            : creditEnabled != null
                ? await RenewRequestsApi.saveSettings(creditEnabled: creditEnabled)
                : creditOpt
                    ? await RenewRequestsApi.saveSettings(
                        creditBlockDebtors: creditBlock,
                        setCreditMax: setCreditMax,
                        creditMaxMonths: creditMax,
                        setCreditDueMax: setCreditDueMax,
                        creditDueMax: creditDueMax)
                    : setCreditFee
                        ? await RenewRequestsApi.saveSettings(setCreditFee: true, creditFee: creditFee)
                        : await RenewRequestsApi.saveSettings(
                zaincash: _zain.text.trim(), master: _master.text.trim(), note: _note.text.trim(), qr: _qrChanges);
    if (!mounted) return;
    setState(() {
      _busy = false;
      final s = r.settings;
      if (s != null) {
        _a = RenewAccess(
          available: s.available,
          canUse: _a?.canUse ?? s.canUse,
          canEdit: _a?.canEdit ?? s.canEdit,
          enabled: s.enabled,
          zaincash: s.zaincash,
          master: s.master,
          note: s.note,
          // الحفظ لا يردّ debt_available (للقراءة وحدها) — يبقى كما قُرئ
          debtAvailable: _a?.debtAvailable ?? false,
          debtEnabled: s.debtEnabled,
          // «بالآجل»: الحفظ يردّ credit_available حين يملكه — وإلّا يبقى كما قُرئ
          creditAvailable: s.creditAvailable || (_a?.creditAvailable ?? false),
          creditEnabled: s.creditEnabled,
          creditBlockDebtors: s.creditBlockDebtors,
          creditMaxMonths: s.creditMaxMonths,
          creditDueMax: s.creditDueMax,
          creditDueAvailable: s.creditDueAvailable || (_a?.creditDueAvailable ?? false),
          // «زيادة الآجل»: الحفظ يردّ credit_fee_available حين يملكه — وإلّا يبقى كما قُرئ
          creditFeeAvailable: s.creditFeeAvailable || (_a?.creditFeeAvailable ?? false),
          creditFee: s.creditFee,
          creditOwn: s.creditOwn,
          creditParent: s.creditParent,
          creditFollows: s.creditFollows,
          subPages: s.subPages,
          qrAvailable: s.qrAvailable,
          zaincashQr: s.zaincashQr,
          masterQr: s.masterQr,
          zaincashQrOnly: s.zaincashQrOnly,
          masterQrOnly: s.masterQrOnly,
        );
        if (setCreditFee) {
          _fillFee(_a!);
        } else if (enabled == null && debtEnabled == null && creditEnabled == null && !creditOpt) {
          _fill(_a!);
        }
      }
    });
    final ok = r.ok;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text(ok
          ? (debtEnabled != null
              ? (debtEnabled ? tl('يستطيع مشتركوك المدينون إرسال طلب تسديد من تطبيقهم') : tl('أُوقف طلب التسديد من التطبيق'))
              : creditEnabled != null
                  ? (creditEnabled ? tl('يستطيع مشتركوك طلب التفعيل بالآجل من تطبيقهم') : tl('أُوقف طلب التفعيل بالآجل'))
              : creditBlock != null
                  ? (creditBlock ? tl('الآجل الآن لمن لا دين عليه فقط') : tl('الآجل لكلّ مشتركيك'))
              : setCreditMax
                  ? (creditMax == null ? tl('بلا حدٍّ لمدّة الآجل') : tl('أقصى مدّة بالآجل: {0}', [renewMonthsLabel(creditMax)]))
              : setCreditDueMax
                  ? (creditDueMax == null
                      ? tl('بلا موعد — لا يُسأل المشترك عن موعد التسديد')
                      : tl('أقصى مدّة للتسديد: {0}', [renewDueLabel(creditDueMax)]))
              : setCreditFee
                  ? (creditFee == null
                      ? tl('بلا زيادة — الآجل بسعر النقد')
                      : tl('زيادة الآجل: {0} لكلّ شهر', ['$kCurrencyCode ${formatIQD(creditFee)}']))
              : enabled == null
                  ? tl('تم الحفظ')
                  : enabled
                      ? tl('يستطيع مشتركوك طلب التجديد من تطبيقهم')
                      : tl('أُوقف طلب التجديد من التطبيق'))
          : (r.message ?? tl('تعذّر الحفظ'))),
      backgroundColor: ok ? AppColors.brand : AppColors.errorFill,
    ));
    if (ok) await RenewRequestsState.ensureFresh(force: true);
  }

  Widget _qrField(String m, String label, String hint, bool edit) => PayQrField(
        key: ValueKey('pay-qr-$m'),
        method: m,
        label: label,
        hint: hint,
        value: _qr[m] ?? PayQrDraft.empty,
        enabled: edit,
        picker: widget.qrPicker,
        onChanged: (v) => setState(() => _qr = {..._qr, m: v}),
      );

  /// «زيادة الآجل» — المبلغ لكلّ شهر (فارغ = بلا زيادة) وحفظه وحده، و«بلا زيادة» لإزالتها؛ للقراءة بقفلٍ لمن لا يملك «تعديل إعدادات
  /// النظام» (السطر تحت البطاقة يقول السبب). حدّ الخادم مليون لكلّ شهر.
  Widget _creditFeeRow(RenewAccess a, {required bool canEdit, required bool edit}) {
    final saved = a.creditFee;
    final valid = _feeValue <= 1000000;
    final dirty = valid && _feeValue != (saved ?? 0);
    return Padding(
      key: const ValueKey('renew-credit-fee-setting'),
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.md, Sp.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: saved != null ? AppColors.warningSoftBg : AppColors.surfaceSunken,
              borderRadius: BorderRadius.circular(R.icon),
            ),
            child: Icon(LucideIcons.coins300, size: 20, color: saved != null ? AppColors.warningOnSoft : AppColors.textMid),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tl('زيادة الآجل'), style: AppType.bodyBold(color: AppColors.textHi)),
              const SizedBox(height: 2),
              Text(
                saved != null
                    ? tl('تُضاف {0} لكلّ شهر على كلّ تفعيلٍ يبقى فيه دين (آجل أو جزئي)', ['$kCurrencyCode ${formatIQD(saved)}'])
                    : tl('بلا زيادة — التفعيل بالآجل بنفس سعر النقد'),
                key: const ValueKey('renew-credit-fee-desc'),
                style: AppType.micro(color: AppColors.textMid),
              ),
            ]),
          ),
        ]),
        const SizedBox(height: Sp.sm),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          decoration: BoxDecoration(
            color: AppColors.surfaceInput,
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(color: AppColors.textMid.withValues(alpha: edit ? 0.2 : 0.12)),
          ),
          child: AmountTextField(
            key: const ValueKey('renew-credit-fee'),
            controller: _fee,
            enabled: edit,
            compact: true,
            allowExact: true,
            hint: tl('مثلاً 5,000'),
            currency: tl('{0} / شهر', [kCurrencyCode]),
            onValue: (v) => setState(() => _feeValue = v),
          ),
        ),
        if (!valid) ...[
          const SizedBox(height: Sp.xs),
          Text(tl('أقصى زيادة مليون لكلّ شهر'), style: AppType.micro(color: AppColors.error)),
        ],
        if (canEdit) ...[
          const SizedBox(height: Sp.sm),
          Wrap(spacing: Sp.sm, runSpacing: Sp.xs, children: [
            FilledButton.icon(
              key: const ValueKey('renew-credit-fee-save'),
              onPressed: edit && dirty ? () => _save(setCreditFee: true, creditFee: _feeValue > 0 ? _feeValue : null) : null,
              icon: const Icon(LucideIcons.check300, size: 18),
              label: Text(tl('حفظ الزيادة')),
            ),
            if (saved != null)
              TextButton(
                key: const ValueKey('renew-credit-fee-clear'),
                onPressed: edit ? () => _save(setCreditFee: true, creditFee: null) : null,
                child: Text(tl('بلا زيادة')),
              ),
          ]),
        ],
        const SizedBox(height: Sp.sm),
        Text(
          tl('يرى المشترك السعرين في تطبيقه قبل أن يطلب، ويمكنك إزالتها لمشتركٍ بعينه من نافذة التفعيل، وتظهر في التقرير الماليّ «أرباح الآجل».'),
          style: AppType.micro(color: AppColors.textMid),
        ),
      ]),
    );
  }

  /// حقلٌ بطراز «بوابة المشترك» (portal_settings_screen._field): عنوانٌ صغير فوق حقلٍ ممتلئٍ بإطار.
  Widget _field(Key key, String label, TextEditingController c, String hint,
      {required bool enabled, TextInputType? keyboard, bool ltr = false, int? maxLength, int maxLines = 1}) {
    OutlineInputBorder border(Color color) =>
        OutlineInputBorder(borderRadius: BorderRadius.circular(R.sm), borderSide: BorderSide(color: color));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 11)),
      const SizedBox(height: 4),
      TextField(
        key: key,
        controller: c,
        enabled: enabled,
        keyboardType: keyboard,
        textDirection: ltr ? TextDirection.ltr : null,
        maxLength: maxLength,
        minLines: maxLines > 1 ? 2 : 1,
        maxLines: maxLines,
        style: AppType.subtitle(color: AppColors.textHi),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: AppType.subtitle(color: AppColors.textMid.withValues(alpha: 0.5)),
          filled: true,
          fillColor: AppColors.surfaceInput,
          border: border(AppColors.textMid.withValues(alpha: 0.2)),
          enabledBorder: border(AppColors.textMid.withValues(alpha: 0.2)),
          disabledBorder: border(AppColors.textMid.withValues(alpha: 0.12)),
          focusedBorder: border(AppColors.brand),
          contentPadding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.md),
          counterText: '',
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final a = _a;
    if (a == null || !a.available) return const SizedBox.shrink();
    // «كل الشركات»: شركةٌ غير المفتوحة للعرض ⇒ الإعداد يُقرأ (مفتاحه وأرقامه) ولا يُحفظ — سطر «للعرض» بدل «حفظ»
    final viewOnly = MergedSection.viewOnlyOf(context);
    final canEdit = a.canEdit && !viewOnly;
    if (!a.canEdit && !a.canUse) return const SizedBox.shrink();
    final edit = canEdit && !_busy;
    return Padding(
      padding: const EdgeInsets.only(top: Sp.xl),
      child: Container(
        key: const ValueKey('renew-settings-card'),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.card),
          border: Border.all(color: AppColors.border),
        )),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.md, Sp.md),
            child: Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: a.enabled ? AppColors.successSoftBg : AppColors.surfaceSunken,
                  borderRadius: BorderRadius.circular(R.icon),
                ),
                child: Icon(LucideIcons.refreshCcw300, size: 20, color: a.enabled ? AppColors.success : AppColors.textMid),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tl('طلب التجديد من التطبيق'), style: AppType.bodyBold(color: AppColors.textHi)),
                  const SizedBox(height: 2),
                  Text(
                    a.enabled ? tl('مشتركوك يطلبون التجديد ويرفقون صورة التحويل — تصلك بإشعار') : tl('موقوف — لا يظهر زرّ «طلب التجديد» لمشتركيك'),
                    style: AppType.micro(color: AppColors.textMid),
                  ),
                ]),
              ),
              Switch(
                key: const ValueKey('renew-enabled-switch'),
                value: a.enabled,
                onChanged: edit ? (v) => _save(enabled: v) : null,
              ),
            ]),
          ),
          // «تسديد ديونك» (١٨ نوفمبر): خيارٌ تحت «طلب التجديد» يعمل معه (أرقام التحويل نفسها) — لمن فُتح له مفتاحه وحده
          if (a.debtAvailable) ...[
            Divider(height: 1, color: AppColors.divider),
            Padding(
              key: const ValueKey('renew-debt-setting'),
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.md, Sp.md),
              child: Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: a.enabled && a.debtEnabled ? AppColors.warningSoftBg : AppColors.surfaceSunken,
                    borderRadius: BorderRadius.circular(R.icon),
                  ),
                  child: Icon(LucideIcons.wallet300, size: 20, color: a.enabled && a.debtEnabled ? AppColors.warningOnSoft : AppColors.textMid),
                ),
                const SizedBox(width: Sp.md),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tl('«تسديد ديونك» من التطبيق'), style: AppType.bodyBold(color: AppColors.textHi)),
                    const SizedBox(height: 2),
                    Text(
                      !a.enabled
                          ? tl('يعمل مع «طلب التجديد من التطبيق» — فعّله أوّلاً')
                          : a.debtEnabled
                              ? tl('مشتركوك المديونون يرسلون مبلغ التسديد وصورة الحوالة — تصلك بإشعار')
                              : tl('موقوف — لا يظهر زرّ «تسديد ديونك» لمشتركيك'),
                      style: AppType.micro(color: AppColors.textMid),
                    ),
                  ]),
                ),
                Switch(
                  key: const ValueKey('renew-debt-switch'),
                  value: a.enabled && a.debtEnabled,
                  onChanged: edit && a.enabled ? (v) => _save(debtEnabled: v) : null,
                ),
              ]),
            ),
          ],
          // «بالآجل» (٨ ديسمبر): خيارٌ ثالث — موقوفٌ حتى يفعّله الوكيل — لمن فُتح له مفتاحه وحده
          if (a.creditAvailable) ...[
            Divider(height: 1, color: AppColors.divider),
            Padding(
              key: const ValueKey('renew-credit-setting'),
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.md, Sp.md),
              child: Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: a.enabled && a.creditEnabled ? AppColors.warningSoftBg : AppColors.surfaceSunken,
                    borderRadius: BorderRadius.circular(R.icon),
                  ),
                  child: Icon(LucideIcons.handCoins300, size: 20, color: a.enabled && a.creditEnabled ? AppColors.warningOnSoft : AppColors.textMid),
                ),
                const SizedBox(width: Sp.md),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tl('التفعيل بالآجل من التطبيق'), style: AppType.bodyBold(color: AppColors.textHi)),
                    const SizedBox(height: 2),
                    Text(
                      !a.enabled
                          ? tl('يعمل مع «طلب التجديد من التطبيق» — فعّله أوّلاً')
                          : a.creditEnabled
                              ? tl('مشتركوك يطلبون التفعيل بلا تحويل — تقبله وتفعّله بالآجل، والمبلغ دينٌ عليهم')
                              : tl('موقوف — لا يظهر خيار «بالآجل» لمشتركيك'),
                      style: AppType.micro(color: AppColors.textMid),
                    ),
                    // «يتبع الرئيسي» (١٠ ديسمبر — المالك: «اي ابدي بيها، والزيادة تتبع الفرعي»): يتبع وكيله ما لم يقرّر، أو رابط
                    // الرجوع لاتّباعه، وسطر مدراء الوكيل الفرعيّين المخالفين
                    if (a.creditFollows && a.creditParent != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        tl('يتبع الوكيل {0} ({1} عنده) — إن غيّرته هنا يصبح القرار قرارك',
                            [iso(a.creditParent!.label), a.creditEnabled ? tl('مفعّل') : tl('موقوف')]),
                        key: const ValueKey('renew-credit-follows'),
                        style: AppType.micro(color: AppColors.brand),
                      ),
                    ],
                    if (!a.creditFollows && a.creditOwn && a.creditParent != null && canEdit)
                      TextButton(
                        key: const ValueKey('renew-credit-follow'),
                        onPressed: edit ? () => _save(creditFollow: true) : null,
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          alignment: AlignmentDirectional.centerStart,
                        ),
                        child: Text(tl('اجعله يتبع الوكيل {0}', [iso(a.creditParent!.label)]),
                            style: AppType.micro(color: AppColors.brand).copyWith(fontWeight: FontWeight.w600)),
                      ),
                    if (a.subPages.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(renewSubPagesLine(a), key: const ValueKey('renew-credit-subs'), style: AppType.micro(color: AppColors.textMid)),
                    ],
                  ]),
                ),
                Switch(
                  key: const ValueKey('renew-credit-switch'),
                  value: a.enabled && a.creditEnabled,
                  onChanged: edit && a.enabled ? (v) => _save(creditEnabled: v) : null,
                ),
              ]),
            ),
            // خيارا الوكيل (٨ ديسمبر — «خلي اختياري من البوابه يحدده الوكيل»): تحت الآجل المفعّل وحده
            if (a.enabled && a.creditEnabled)
              Container(
                key: const ValueKey('renew-credit-options'),
                color: AppColors.surfaceSunken,
                padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.md, Sp.md),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(tl('لمن لا دين عليه فقط'), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(
                          a.creditBlockDebtors
                              ? tl('لا يستطيع المشترك المدين الطلب بالآجل حتى يسدّد دينه')
                              : tl('يستطيع كلّ مشتركيك الطلب بالآجل، حتى المدين'),
                          style: AppType.micro(color: AppColors.textMid),
                        ),
                      ]),
                    ),
                    Switch(
                      key: const ValueKey('renew-credit-nodebt-switch'),
                      value: a.creditBlockDebtors,
                      onChanged: edit ? (v) => _save(creditBlock: v) : null,
                    ),
                  ]),
                  const SizedBox(height: Sp.sm),
                  Text(tl('أقصى مدّة بالآجل'), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: Sp.xs),
                  Wrap(spacing: Sp.xs, runSpacing: Sp.xs, children: [
                    for (final m in const <int?>[1, 2, 3, 6, null])
                      ChoiceChip(
                        key: ValueKey('renew-credit-max-${m ?? 'none'}'),
                        label: Text(m == null ? tl('بلا حدّ') : renewMonthsLabel(m)),
                        selected: a.creditMaxMonths == m,
                        onSelected: edit && a.creditMaxMonths != m ? (_) => _save(setCreditMax: true, creditMax: m) : null,
                      ),
                  ]),
                  // «أقصى مدّة للتسديد» (١٤ ديسمبر — المالك: «تمام ابدي بالاقتراح، بلا موعد افتراضي»): المشترك يختار متى يسدّد طلبه
                  // بالآجل حتى هذه المدّة، وإن لم يسدّد بالموعد يتوقّف اشتراكه — «بلا موعد» (الافتراضيّ) = لا يُسأل كما كان؛ خادمٌ أقدم ⇒ لا قسم
                  if (a.creditDueAvailable) ...[
                    const SizedBox(height: Sp.md),
                    Text(tl('أقصى مدّة للتسديد'), key: const ValueKey('renew-credit-due-title'),
                        style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      a.creditDueMax == null
                          ? tl('بلا موعد — لا يُسأل المشترك، وتحدّد الموعد أنت عند التفعيل إن شئت')
                          : tl('يختار المشترك متى يسدّد خلال {0} من التفعيل، وإن لم يسدّد بالموعد يتوقّف اشتراكه ويرجع وحده حين يسدّد',
                              [renewDueLabel(a.creditDueMax!)]),
                      key: const ValueKey('renew-credit-due-desc'),
                      style: AppType.micro(color: AppColors.textMid),
                    ),
                    const SizedBox(height: Sp.xs),
                    Wrap(spacing: Sp.xs, runSpacing: Sp.xs, children: [
                      for (final d in const <int?>[null, ...kRenewDueMaxChoices])
                        ChoiceChip(
                          key: ValueKey('renew-credit-due-${d ?? 'none'}'),
                          label: Text(d == null ? tl('بلا موعد') : renewDueLabel(d)),
                          selected: a.creditDueMax == d,
                          onSelected: edit && a.creditDueMax != d ? (_) => _save(setCreditDueMax: true, creditDueMax: d) : null,
                        ),
                    ]),
                  ],
                ]),
              ),
          ],
          // «زيادة الآجل» (٩ ديسمبر — المالك: «اضيف سعر زيادة على السعر الاصلي لان هو يفعل آجل»): مبلغٌ لكلّ شهر على كلّ تفعيلٍ يبقى
          // فيه دين (آجل أو جزئي) — مستقلٌّ عن «طلب التجديد من التطبيق» (يسري على تفعيلاتك كلّها)؛ لمن فُتح له مفتاحه وحده
          // ١٠ ديسمبر (المالك: «ما تظهر إلّا يفعّل تفعيل الآجل»): مع «التفعيل بالآجل» مفعّلاً، أو زيادةٌ محفوظة (تبقى ليزيلها)
          if (renewFeeRowShown(a)) ...[
            Divider(height: 1, color: AppColors.divider),
            _creditFeeRow(a, canEdit: canEdit, edit: edit),
          ],
          Divider(height: 1, color: AppColors.divider),
          Padding(
            padding: const EdgeInsets.all(Sp.lg),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(tl('يراها المشترك حين يطلب التجديد ليعرف أين يحوّل:'), style: AppType.micro(color: AppColors.textMid)),
              const SizedBox(height: Sp.md),
              _field(const ValueKey('renew-zaincash'), tl('رقم زين كاش'), _zain, '07XXXXXXXXX',
                  enabled: edit, keyboard: TextInputType.phone, ltr: true, maxLength: 20),
              if (a.qrAvailable) ...[
                const SizedBox(height: Sp.sm),
                _qrField('zaincash', tl('باركود زين كاش'), tl('اختياريّ — لقطة شاشة لباركود الاستلام من تطبيق زين كاش (الصيرفة تطلبه بدل الرقم)'), edit),
              ],
              const SizedBox(height: Sp.md),
              _field(const ValueKey('renew-master'), tl('رقم الماستر / كي كارد'), _master, '1234 5678 9012 3456',
                  enabled: edit, keyboard: TextInputType.number, ltr: true, maxLength: 30),
              if (a.qrAvailable) ...[
                const SizedBox(height: Sp.sm),
                _qrField('master', tl('باركود الماستر'), tl('اختياريّ — لقطة شاشة لباركود بطاقتك من تطبيقها'), edit),
                const SizedBox(height: Sp.sm),
                Text(tl('الباركود يظهر لمشتركيك عند التجديد والتسديد، ولمدرائك الفرعيّين بـ«طلب رصيد من مديرك».'),
                    key: const ValueKey('pay-qr-where'), style: AppType.micro(color: AppColors.textMid)),
              ],
              const SizedBox(height: Sp.md),
              _field(const ValueKey('renew-note'), tl('ملاحظة للمشترك (اختياريّ)'), _note, tl('مثلاً: حوّل باسم علي واكتب يوزرك'),
                  enabled: edit, maxLength: 300, maxLines: 3),
              const SizedBox(height: Sp.md),
              if (canEdit)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FilledButton.icon(
                    key: const ValueKey('renew-settings-save'),
                    onPressed: edit && _dirty ? () => _save() : null,
                    icon: const Icon(LucideIcons.check300, size: 18),
                    label: Text(tl('حفظ')),
                  ),
                )
              else
                Row(children: [
                  Icon(LucideIcons.lock300, size: 14, color: AppColors.textLow),
                  const SizedBox(width: Sp.xs),
                  Expanded(
                    child: Text(
                        viewOnly
                            ? 'merged.view_only_tap'.trm(args: [MergedSection.of(context)?.company?.name ?? '—'])
                            : tl('ليس لديك صلاحيّة لتغيير هذا الإعداد — «تعديل إعدادات النظام»'),
                        style: AppType.micro(color: AppColors.textLow)),
                  ),
                ]),
            ]),
          ),
          if (a.canUse) ...[
            Divider(height: 1, color: AppColors.divider),
            InkWell(
              key: const ValueKey('renew-open-list'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RenewRequestsScreen.mergedPage())),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
                child: Row(children: [
                  Expanded(child: Text(tl('افتح «طلبات التفعيل»'), style: AppType.bodyBold(color: AppColors.brand))),
                  Icon(tlChevronFwd, size: 18, color: AppColors.brand),
                ]),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

/// «زيادة الآجل» بالبطاقة (١٠ ديسمبر — المالك: «ما تظهر إلّا يفعّل تفعيل الآجل»): مفتاحها مفتوح، و«التفعيل بالآجل» مفعّل — أو زيادةٌ
/// محفوظة (تسري على التفعيل بالدين اليدويّ أيضاً، فتبقى ظاهرة ليزيلها).
bool renewFeeRowShown(RenewAccess a) => a.creditFeeAvailable && ((a.enabled && a.creditEnabled) || (a.creditFee ?? 0) > 0);

/// «يسري على مشتركي مدرائك الفرعيّين أيضاً (يتبعك منهم N) — عدا: X (موقوف عنده)، …» — المخالفون = من قرّر غير قرارك.
String renewSubPagesLine(RenewAccess a) {
  final followers = a.subPages.where((p) => p.follows).length;
  final except = [for (final p in a.subPages) if (!p.follows && p.on != a.creditEnabled) p];
  final head = followers > 0
      ? tl('يسري على مشتركي مدرائك الفرعيّين أيضاً (يتبعك منهم {0})', [followers])
      : tl('يسري على مشتركي مدرائك الفرعيّين أيضاً');
  if (except.isEmpty) return head;
  final names = [for (final p in except) tl('{0} ({1} عنده)', [iso(p.label), p.on ? tl('مفعّل') : tl('موقوف')])].join(tl('، '));
  return tl('{0} — عدا: {1}', [head, names]);
}
