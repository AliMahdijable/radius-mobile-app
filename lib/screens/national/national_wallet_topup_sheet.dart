import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/national_sheet_api.dart';
import '../../api/national_wallet_api.dart';
import '../../core/util/amount_input.dart';
import '../../core/util/format.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../services/merged_mode.dart';
import '../../services/permissions_service.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'national_task_sheet.dart' show NationalPortalLockBox;
import 'national_widgets.dart';
import '../../core/widgets/fit_line.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «تعبئة محفظة المشترك» — المشروع الوطنيّ (٢ نوفمبر — نسخة الموقع `WataniWalletTopup.tsx`): «من محفظتي» (المبلغ + نقداً/دين/جزئيّ،
/// والباقي ديناً على المشترك بدفترنا) أو «بكارت» الشركة. الرصيدان أعلاها، والمستلم المطابق، وكلّ طريقةٍ مقفلةٌ بسببها حين لا تتاح.
/// كتابةٌ واحدة بلا إعادة؛ «تمّ» و«لم يتأكّد» يُغلقان النافذة ويُرجعان النتيجة لمن فتحها (إشعارٌ وتحديث)، والرفض يبقى فيها بنصّه.

/// يفتح النافذة؛ يرجع النتيجة إن تمّ أو لم يتأكّد (فتُعاد قراءة المحفظة والدين)، وnull إن أُغلقت بلا شيء.
///
/// [companyKey] شركة صفّ المشترك في «كل الشركات» (١٥ نوفمبر): النافذة تلتقطها لحظة فتحها — قراءتها وتحويلها وكارتها لشركته هو،
/// واسمها في رأسها. null ⇒ الشركة المفتوحة (صراحةً في الوضع) — وخارج الوضع كما كان حرفاً.
Future<WalletTopupResult?> showNationalWalletTopupSheet(BuildContext context, {required String sid, required String? companyKey}) {
  return showAppSheet<WalletTopupResult>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: false,
    builder: (_) => NationalWalletTopupSheet(sid: sid, companyKey: companyKey),
  );
}

const _payTypes = ['cash', 'non-cash', 'partial-cash'];
final _arDigits = tl('٠١٢٣٤٥٦٧٨٩');
final _faDigits = tl('۰۱۲۳۴۵۶۷۸۹');

/// أرقامٌ عربيّة/فارسيّة ⇒ لاتينيّة، والباقي يُحذف.
String walletDigits(String v) {
  final b = StringBuffer();
  for (final ch in v.split('')) {
    final i = _arDigits.indexOf(ch);
    final j = _faDigits.indexOf(ch);
    b.write(i >= 0 ? '$i' : j >= 0 ? '$j' : ch);
  }
  return b.toString().replaceAll(RegExp(r'\D'), '');
}

class NationalWalletTopupSheet extends StatefulWidget {
  const NationalWalletTopupSheet({super.key, required this.sid, required this.companyKey});
  final String sid;

  /// شركة صفّ المشترك (مفتاحها في «كل الشركات»)، أو null للمفتوحة.
  final String? companyKey;

  @override
  State<NationalWalletTopupSheet> createState() => _NationalWalletTopupSheetState();
}

class _NationalWalletTopupSheetState extends State<NationalWalletTopupSheet> {
  WalletTopupInfo? _info;
  String? _err;
  NationalLock? _lock;
  Timer? _poll;
  int _polls = 0;

  int _method = 0; // 0 «من محفظتي» · 1 «بكارت»
  final _amount = TextEditingController();
  int _amt = 0;
  int _pay = 0; // 0 نقداً · 1 دين · 2 جزئيّ
  final _partial = TextEditingController();
  int _part = 0;
  final _pin = TextEditingController();
  bool _busy = false;
  String? _repeat; // الخادم يطلب تأكيد تحويلٍ ثانٍ
  String? _error; // آخر رفضٍ بنصّه

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _amount.dispose();
    _partial.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _poll?.cancel();
    final r = await NationalWalletApi.info(widget.sid, companyKey: widget.companyKey);
    if (!mounted) return;
    if (r.ok && r.data == null) {
      if (_polls++ < 12) _poll = Timer(const Duration(milliseconds: 2500), _load);
      return;
    }
    setState(() {
      _lock = r.lock;
      _err = r.locked ? null : r.error;
      if (r.ok) _info = r.data;
    });
  }

  int get _cash => _pay == 0 ? _amt : (_pay == 2 ? _part : 0);
  int get _debt => math.max(0, _amt - _cash);

  String? _amtErr(WalletTopupInfo i) {
    if (_amt <= 0) return null;
    if (_amt < i.min) return tl('أقلّ مبلغ {0}', [formatIQD(i.min)]);
    if (_amt > i.max) return tl('أكثر مبلغ {0}', [formatIQD(i.max)]);
    if (_amt % i.step != 0) return tl('المبلغ من مضاعفات {0}', [i.step]);
    return null;
  }

  String? _partErr(WalletTopupInfo i) {
    if (_pay != 2 || _part <= 0) return null;
    if (_amt > 0 && _part >= _amt) return tl('المدفوع أقلّ من المبلغ كلّه — وإلّا فاختر «نقداً»');
    if (_part % i.step != 0) return tl('المدفوع من مضاعفات {0}', [i.step]);
    return null;
  }

  String get _pinDigits => walletDigits(_pin.text);

  bool _canSend(WalletTopupInfo i) {
    if (_busy) return false;
    if (_method == 1) return i.cardOk && _pinDigits.length >= 8 && _pinDigits.length <= 24;
    if (!i.transferOk || _amt <= 0 || _amtErr(i) != null) return false;
    return _pay != 2 || (_part > 0 && _partErr(i) == null);
  }

  Future<void> _submit({bool confirm = false}) async {
    final i = _info;
    if (i == null || (!confirm && !_canSend(i))) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final card = _method == 1;
    // «كل الشركات»: مرجع نافذة المشترك في شركته قبل الكتابة (الخادم يرفضها بدونه — لم يُرسل شيء)؛ بلا مفتاح لا شيء.
    await MergedOps.ensureSubjectAt(widget.companyKey, widget.sid);
    final r = card
        ? await NationalWalletApi.card(widget.sid, _pinDigits, companyKey: widget.companyKey)
        : await NationalWalletApi.transfer(widget.sid,
            amount: _amt, payType: _payTypes[_pay], partial: _part, confirmRepeat: confirm, companyKey: widget.companyKey);
    if (!mounted) return;
    if (card) _pin.clear();
    switch (r.state) {
      case WalletTopupState.applied:
      case WalletTopupState.unknown:
        Navigator.of(context).pop(r);
      case WalletTopupState.repeat:
        setState(() {
          _busy = false;
          _repeat = r.message ?? tl('حُوّل لهذا المشترك قبل دقائق — أكّد إن كان تحويلاً آخر');
        });
      case WalletTopupState.rejected:
        setState(() {
          _busy = false;
          _error = r.message;
        });
    }
  }

  void _close() {
    if (_busy) return;
    Navigator.of(context).pop();
  }

  /* ───────── العرض ───────── */

  Widget _tile(String label, int? v) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
          decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FitLine(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid))),
            const SizedBox(height: Sp.xxs),
            Text(v == null ? '—' : formatIQD(v),
                maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: AppType.amount(color: AppColors.textHi).copyWith(fontSize: 15)),
          ]),
        ),
      );

  Widget _note(String text, {Color? color}) => Text(text, style: AppType.micro(color: color ?? AppColors.textMid).copyWith(height: 1.45));

  Widget _transfer(WalletTopupInfo i) {
    if (!i.transferOk) return NationalPortalLockBox(title: tl('التحويل غير متاح'), text: i.transferReason ?? tl('غير متاحٍ الآن'));
    final amtErr = _amtErr(i);
    final partErr = _partErr(i);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (i.targetName != null || i.targetPhone != null) ...[
        Row(children: [
          Icon(LucideIcons.userCheck300, size: 16, color: AppColors.textMid),
          const SizedBox(width: Sp.x6),
          Expanded(
            child: Text(
              tl('إلى محفظة: {0}{1}', [i.targetName ?? tl('المشترك'), i.targetPhone != null ? ' · ${i.targetPhone}' : '']),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppType.muted(color: AppColors.textMid),
            ),
          ),
        ]),
        const SizedBox(height: Sp.md),
      ],
      SheetSection(
        label: tl('المبلغ'),
        gap: 9,
        footnote: amtErr,
        child: SheetBox(
          focused: _amt > 0,
          radius: 18,
          borderColor: amtErr != null ? AppColors.error : null,
          padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: 14),
          child: AmountTextField(
            controller: _amount,
            enabled: !_busy,
            onValue: (v) => setState(() {
              _amt = v;
              _repeat = null;
            }),
          ),
        ),
      ),
      const SizedBox(height: Sp.md),
      SheetSection(
        label: tl('طريقة دفع المشترك'),
        gap: Sp.sm,
        child: SheetChoiceTiles(
          compact: true,
          labels: [tl('نقداً'), tl('دين'), tl('جزئيّ')],
          icons: const [LucideIcons.banknote300, LucideIcons.creditCard300, LucideIcons.chartPie300],
          selectedIndex: _pay,
          enabled: !_busy,
          onSelect: (v) => setState(() => _pay = v),
        ),
      ),
      if (_pay == 2) ...[
        const SizedBox(height: Sp.md),
        SheetSection(
          label: tl('المدفوع نقداً'),
          gap: 9,
          footnote: partErr,
          child: SheetBox(
            focused: _part > 0,
            radius: 18,
            borderColor: partErr != null ? AppColors.error : null,
            padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: 14),
            child: AmountTextField(controller: _partial, enabled: !_busy, onValue: (v) => setState(() => _part = v)),
          ),
        ),
      ],
      if (_amt > 0 && amtErr == null) ...[
        const SizedBox(height: Sp.md),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
          decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
          child: Text(
            tl('يُخصم من محفظتك {0} ويصل لمحفظة المشترك{1}', [formatIQD(_amt), _debt > 0 && (_pay != 2 || partErr == null) ? tl(' — ويُسجَّل عليه دين {0}', [formatIQD(_debt)]) : '']),
            style: AppType.body(color: AppColors.textBody).copyWith(height: 1.45),
          ),
        ),
      ],
      if (i.recentAmount != null && _repeat == null) ...[
        const SizedBox(height: Sp.sm),
        _note(
          i.recentUnknown
              ? tl('تحويلٌ سابق ({0}) قبل {1} د لم يتأكّد — تحقّق من محفظة المشترك أوّلاً', [formatIQD(i.recentAmount!), i.recentMinutes ?? 1])
              : tl('حُوّل لهذا المشترك {0} قبل {1} د', [formatIQD(i.recentAmount!), i.recentMinutes ?? 1]),
          color: AppColors.warning,
        ),
      ],
    ]);
  }

  Widget _card(WalletTopupInfo i) {
    if (!i.cardOk) return NationalPortalLockBox(title: tl('التعبئة بالكارت غير متاحة'), text: i.cardReason ?? tl('غير متاحةٍ الآن'));
    return SheetSection(
      label: tl('رقم الكارت'),
      gap: 9,
      footnote: tl('يُرسل للبوّابة مرّةً واحدة ولا يُحفظ عندنا'),
      child: SheetBox(
        padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: 13),
        child: Semantics(
          label: tl('رقم الكارت'),
          child: TextField(
            controller: _pin,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.left,
            maxLength: 32,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩۰-۹ ]'))],
            onChanged: (_) => setState(() {}),
            style: AppType.input(),
            decoration: InputDecoration(
              isDense: true,
              counterText: '',
              border: InputBorder.none,
              contentPadding: EdgeInsets.zero,
              hintText: '0000 0000 0000',
              hintTextDirection: TextDirection.ltr,
              hintStyle: AppType.input(color: AppColors.textPlaceholder),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    final i = _info;
    late final Widget body;
    if (_lock != null) {
      body = NationalPortalLockBox(title: _lock!.title, text: _lock!.message);
    } else if (_err != null && i == null) {
      body = NationalStateBox.error(text: _err!, onRetry: () {
        setState(() => _err = null);
        _polls = 0;
        _load();
      });
    } else if (i == null) {
      body = NationalStateBox.pending(text: tl('جارٍ قراءة المحفظتين من البوّابة…'));
    } else {
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // موظّفٌ بلا «التقرير الماليّ» لا يرى رصيد محفظة الحساب (الخادم يحجبه أيضاً — walletHidden)
        Row(children: [
          if (!Perms.isEmployee || Perms.has('reports.financial')) ...[_tile(tl('رصيد محفظتك'), i.partnerBalance), const SizedBox(width: Sp.sm)],
          _tile(tl('رصيد محفظة المشترك'), i.customerBalance),
        ]),
        const SizedBox(height: Sp.md),
        SheetSegmented(
          labels: [tl('من محفظتي'), tl('بكارت')],
          icons: const [LucideIcons.arrowLeftRight300, LucideIcons.creditCard300],
          selectedIndex: _method,
          onSelect: (v) {
            if (_busy) return;
            setState(() {
              _method = v;
              _error = null;
              _repeat = null;
            });
          },
        ),
        const SizedBox(height: Sp.lg),
        if (_method == 0) _transfer(i) else _card(i),
        if (_repeat != null) ...[
          const SizedBox(height: Sp.md),
          _note(_repeat!, color: AppColors.warning),
        ],
        if (_error != null) ...[
          const SizedBox(height: Sp.md),
          _note(_error!, color: AppColors.error),
        ],
      ]);
    }
    final ready = i != null && (_method == 0 ? i.transferOk : i.cardOk);
    // «كل الشركات»: المال يُحوَّل من محفظة شركةٍ يجب أن يراها المدير كاملةً قبل التأكيد — اسمها هو السطر (الوصف الطويل كان
    // يدفعه خارج السطر فيُقصّ كلّه على الهاتف)، ويلتفّ ولا يُقصّ. خارج الوضع: الوصف كما كان، ويلتفّ على الشاشة الضيّقة.
    final co = MergedMode.rowCompanyName(widget.companyKey);
    return PopScope(
      canPop: !_busy,
      child: DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.wallet300,
          title: tl('تعبئة محفظة المشترك'),
          subtitle: co != null ? tl('في «{0}»', [co]) : tl('من محفظتك في بوّابة الوطني أو بكارت الشركة'),
          subtitleMaxLines: 3,
          onClose: _close,
        ),
        body: body,
        footer: !ready
            ? null
            : SheetFooterBar(
                label: _method == 1
                    ? tl('عبّئ بالكارت')
                    : (_repeat != null ? tl('نعم، تحويلٌ آخر') : (_amt > 0 && _amtErr(i) == null ? tl('حوّل {0}', [formatIQD(_amt)]) : tl('حوّل'))),
                icon: _method == 1 ? LucideIcons.creditCard300 : LucideIcons.arrowLeftRight300,
                busy: _busy,
                enabled: _repeat != null ? !_busy : _canSend(i),
                onPressed: () => _submit(confirm: _repeat != null),
              ),
      ),
    );
  }
}

/// نتيجةٌ تمّت أو لم تتأكّد ⇒ إشعارٌ لمن فتح النافذة (والدين غير المسجَّل يُقال وحده).
void nationalWalletSnack(BuildContext context, WalletTopupResult r) {
  if (r.state == WalletTopupState.unknown) {
    showSheetSnack(context, r.message ?? tl('لم يتأكّد — افتح محفظة المشترك بعد دقيقة وتحقّق قبل أيّ إعادة'),
        isError: true, duration: const Duration(seconds: 12), autoExplain: false);
    return;
  }
  final m = r.credited != null || (r.amount == null && r.debtAdded == null)
      ? tl('عُبّئت محفظة المشترك{0}', [r.credited != null ? ' — ${formatIQD(r.credited!)}' : ''])
      : tl('حُوّل {0} إلى محفظة المشترك{1}', [formatIQD(r.amount ?? 0), (r.debtAdded ?? 0) > 0 ? tl(' — {0} ديناً عليه', [formatIQD(r.debtAdded!)]) : tl(' — نقداً')]);
  showSheetSnack(context, r.debtWarning == null ? m : '$m\n${r.debtWarning}', isError: r.debtWarning != null,
      duration: Duration(seconds: r.debtWarning == null ? 4 : 12), autoExplain: false);
}
