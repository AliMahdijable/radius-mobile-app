import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/free_users_api.dart';
import '../../../api/subscribers_api.dart';
import '../../../api/op_notes_api.dart';
import '../../../widgets/op_note_widgets.dart';
import '../../../core/util/format.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/permission_locked.dart';
import '../../../models/subscriber.dart';
import '../../../services/merged_mode.dart';
import '../../../services/manual_wa_prefs.dart';
import '../../../services/manual_wa_sender.dart';
import '../../../services/op_wa_notice.dart';
import '../../../services/provider_service.dart';
import '../../../services/receipt_service.dart';
import '../../../services/subscriber_events.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../widgets/package_picker_field.dart';
import '_print_receipt_checkbox.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/print_feedback.dart';
import '../../../widgets/merged_write_lock.dart';
import '../../../services/employee_visibility.dart';
import '../../auto_extend/auto_extend_section.dart';
import '../../../api/auto_extend_api.dart';
import '../../../models/merged_company.dart' show MergedProvider;
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Extend-subscription sheet — direct port of v1's _extendSubscription.
///   1. Fetch /api/v2/subscribers/:idx/extension-options. Spinner while
///      the round-trip is in flight.
///   2. Show current profile + manager balance + reward-points balance.
///   3. Dropdown of packages the subscriber can extend into; selecting
///      one fills in price + required points.
///   4. Method picker: balance (charges manager wallet) or points
///      (deducts reward points).
///   5. Submit → /api/v2/subscribers/:idx/extend with {profile_id,
///      method}.
Future<bool?> showExtendSheet(BuildContext context, Subscriber sub) {
  if (mergedWriteBlocked(context, sub)) return Future.value(false);
  // «الفري بكل النظام» (١٦ ديسمبر — المالك: «وقفل التمديد»): يوزرٌ بقسم «اليوزرات الفري» لا يُمدَّد من الشركة (رصيدك أو نقاطك على يوزرٍ
  // تعطيه الشركة فري، وتاريخه بالقسم) — كلّ مدخل تمديدٍ (بلاطة الصفحة، أزرار الحاسبة وقائمتها، الأمر الصوتيّ) يقول ذلك ولا يفتح شيئاً؛
  // والخادم يرفضه أيضاً (FREE_NO_EXTEND).
  if (FreeUsersState.itemFor(sub) != null) {
    showNoPermission(context, action: true, message: FreeUsersState.noExtendText);
    return Future.value(false);
  }
  return showAppSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ExtendSheet(sub: sub),
  );
}

class _ExtendSheet extends StatefulWidget {
  const _ExtendSheet({required this.sub});
  final Subscriber sub;

  @override
  State<_ExtendSheet> createState() => _ExtendSheetState();
}

enum _Method { balance, points }

class _ExtendSheetState extends State<_ExtendSheet> {
  Map<String, dynamic>? _data;
  bool _loading = true;
  bool _submitting = false;
  String? _loadError;

  /// قال الخادم «تمدّد» — والشيت يُغلق بعد الوصل والواتساب: لا تمديد ثانٍ بأيّ طريق حتى يُغلق (مراجعة 179).
  bool _done = false;

  /// وصل التمديد يُطبع الآن ⇒ «تمّ — جارٍ الطباعة…».
  bool _printingReceipt = false;

  Map<String, dynamic>? _selectedPkg;
  _Method _method = _Method.balance;

  /// الوكيل اختار الطريقة بيده — لا يُغيّرها [_autoMethod] بعد ذلك.
  bool _methodTouched = false;

  /// ١٥ ديسمبر — المالك: «الافتراضي التمديد على نقاط التشجيعية… بحيث تخلي النقاط بالبداية»: النقاط أوّل خيار ومختارةٌ افتراضاً حين
  /// تصلح (الباقة المختارة بنقاط ورصيد نقاطك يكفيها)، وإلّا الرصيد — لا افتراضٌ يقف بالزرّ معطّلاً. اختيار الوكيل بيده يبقى.
  void _autoMethod() {
    if (_methodTouched || _isEarthlink) return;
    final pts = _selectedPoints;
    _method = pts > 0 && _pointsBalance >= pts ? _Method.points : _Method.balance;
  }
  bool _printReceiptChecked = false;
  // RECENT_DUPLICATE (409) من خادم البرو: يُؤكَّد ويُعاد مع confirmRepeat=true.
  bool _confirmRepeat = false;

  // «ملاحظة العمليّة» (١٩ ديسمبر — المالك: «تمام ابدي»): ملاحظةٌ اختياريّة على هذه العمليّة نفسها — الخانة حين يقول خادم شركة الصفّ
  // إنّها مفتوحة (خادمٌ أقدم ⇒ لا خانة ولا حقل بالطلب). «كل الشركات»: بمفتاح شركة الصفّ.
  final _opNoteCtl = TextEditingController();
  bool _opOn = false;
  Future<void> _loadOpNotes() async {
    final on = await OpNotesApi.status(key: widget.sub.companyKey);
    if (mounted && on != _opOn) setState(() => _opOn = on);
  }

  @override
  void initState() {
    super.initState();
    _load();
    _loadAutoPrint();
    unawaited(_loadOpNotes());
  }

  @override
  void dispose() {
    _opNoteCtl.dispose();
    super.dispose();
  }

  /// «الطباعة التلقائيّة» في مصمّم وصل الموقع ⇒ الخانة معلَّمة من البداية (الموقع يطبع بلا سؤال).
  Future<void> _loadAutoPrint() async {
    final on = await ReceiptService.autoPrintFor(widget.sub.companyKey);
    if (on && mounted && !_printTouched) setState(() => _printReceiptChecked = true);
  }

  /// المستخدم غيّر الخانة بنفسه قبل وصول الإعداد — قراره يبقى.
  bool _printTouched = false;

  Future<void> _load() async {
    final idx = widget.sub.idx;
    if (idx == null) {
      setState(() {
        _loading = false;
        _loadError = 'sheets.extend_no_idx'.tr();
      });
      return;
    }
    setState(() {
      _loading = true;
      _loadError = null;
    });
    final res = await MergedOps.run(widget.sub, () => SubscribersApi.fetchExtensionOptionsDetailed(idx));
    final data = res.data;
    if (!mounted) return;
    setState(() {
      _loading = false;
      _data = data;
      if (data == null) {
        // ساس الشركة لم يُجب (٢٩ نوفمبر): نصّ الخادم («ساس الشركة لا يستجيب الآن — أعد المحاولة بعد قليل») لا «تعذّر» العامّة.
        _loadError = res.message ?? 'sheets.extend_load_failed'.tr();
      } else {
        final list = (data['packages'] as List?) ?? const [];
        if (list.isNotEmpty) {
          _selectedPkg = (list.first as Map).cast<String, dynamic>();
        }
        _autoMethod();
        // ايرث لنك: التمديد بالنقاط فقط (لا رصيد) — افرض الطريقة مسبقاً.
        if (data['provider']?.toString() == 'earthlink') {
          _method = _Method.points;
          // الفعّال لا تتغيّر باقته (الخادم يرفض) — الاختيار يُثبَّت على الحاليّة.
          if (_elPackageLocked) {
            final cur = data['current_profile_id']?.toString();
            for (final p in list) {
              if (p is Map && p['id']?.toString() == cur) {
                _selectedPkg = p.cast<String, dynamic>();
                break;
              }
            }
          }
        }
      }
    });
  }

  /// الصفّ هو الباقة المختارة؟ برقمها لا بهويّة الكائن: صفوف القائمة تُبنى من جديد بكلّ build (`cast` غلافٌ جديدٌ كلّ مرّة) فالمقارنة
  /// بالهويّة لم تصدق أبداً ⇒ زرّ الاختيار لا يظهر مختاراً وإن اختير (المالك ١٤ ديسمبر: «كانما ميكدر يختار او النظام ميطلع مختاره»).
  /// بلا رقمٍ للطرفين ⇒ المحتوى نفسه.
  bool _isSelectedPkg(Map<String, dynamic> p) {
    final sel = _selectedPkg;
    if (sel == null) return false;
    if (identical(sel, p)) return true;
    final a = sel['id']?.toString() ?? '';
    final b = p['id']?.toString() ?? '';
    if (a.isNotEmpty && b.isNotEmpty) return a == b;
    if (sel.length != p.length) return false;
    for (final e in sel.entries) {
      if (!p.containsKey(e.key) || p[e.key] != e.value) return false;
    }
    return true;
  }

  num _read(Map<String, dynamic>? m, String key) {
    final v = m?[key];
    if (v == null) return 0;
    if (v is num) return v;
    return num.tryParse(v.toString().replaceAll(',', '')) ?? 0;
  }

  num get _managerBalance => _read(_data, 'manager_balance');
  num get _pointsBalance => _read(_data, 'reward_points_balance');
  String get _currentProfileName =>
      _data?['current_profile_name']?.toString() ?? '';

  /// ايرث لنك: التمديد بالنقاط حصراً (user/extend ٢٤ ساعة لنفس الباقة) — لا رصيد
  /// مدير ولا اختيار طريقة دفع. يُكتشَف من provider في ردّ extension-options.
  bool get _isEarthlink => _data?['provider']?.toString() == 'earthlink';

  /// باقة «التمديد التلقائي»: المختارة إن كانت بنقاط، وإلّا أوّل باقةٍ بنقاط — بلاها لا قسم (التلقائيّ بالنقاط وحدها، لا رصيد).
  ({String id, int points})? get _autoExtendPkg {
    final pkgs = ((_data?['packages'] as List?) ?? const []).whereType<Map>().toList();
    int pts(Map p) => p['reward_points_required'] is num
        ? (p['reward_points_required'] as num).round()
        : int.tryParse('${p['reward_points_required'] ?? ''}') ?? 0;
    final sel = _selectedPkg;
    final pick = (sel != null && pts(sel) > 0) ? sel : pkgs.where((p) => pts(p) > 0).firstOrNull;
    if (pick == null || pick['id'] == null) return null;
    return (id: '${pick['id']}', points: pts(pick));
  }

  /// تمديدٌ **بالمدّة** عند الشركة المُضافة (نبض، ٣٠ أكتوبر — `mode: 'days'`): يومٌ أو يومان أو ثلاثة بلا كلفة ولا طريقة دفع —
  /// «الباقات» هنا المدد (id = عدد الأيّام، السعر صفر). كالموقع (ExtendModal mode:'days'). والتمديد بباقاتٍ مدفوعة
  /// (AccessGate) بشكل SAS4 تماماً فيسلك المسار المعتاد.
  bool get _daysMode => _data?['mode']?.toString() == 'days';

  /// «خدمة دايني» — فايبر الجزيرة على طريق موقع الشحن (الخادم: `pay_rail.on` في extension-options): يومٌ أو يومان يمنحهما الموقع
  /// للمشترك المنتهي بلا مبلغ — فلا رصيد ولا نقاط ولا طريقة دفع ولا سعر (المالك ١٤ نوفمبر: «التمديد نفس الويب يظهر ويختار اليوم
  /// وماعتقد يحتاج عرض طريقة الدفع لان ماكو طرق دفع»). كانت «باقتاه» بسعر صفر فيبقى الزرّ «السعر غير متوفر» معطّلاً. وحين لا يعرضها
  /// الموقع (مشتركٌ فعّال، رقمٌ غير مؤكَّد، الموقع لا يُقرأ) يقول الخادم السبب في `note`.
  bool get _loanMode {
    final r = _data?['pay_rail'];
    return r is Map && r['on'] == true;
  }

  /// سبب خلوّ القائمة كما قاله الخادم (`note`) — «دايني» للمنتهي وحده، أو تعذّر موقع الشحن…
  String? get _serverNote {
    final n = _data?['note']?.toString().trim() ?? '';
    return n.isEmpty ? null : n;
  }

  /// تمديدٌ بلا كلفة ولا طريقة دفع: المدّة عند الشركة المُضافة، أو «دايني» من موقع الشحن.
  bool get _freeMode => _daysMode || _loanMode;

  /// اسم الشركة كما يقوله الخادم (`provider_label`).
  String get _providerName {
    final l = _data?['provider_label']?.toString().trim() ?? '';
    return l.isNotEmpty ? l : ProviderService.label;
  }

  num get _selectedPrice => _read(_selectedPkg, 'price');

  /// «المتبقي من رصيدك» بعد التمديد (٦ ديسمبر — كالموقع 8c8a328e): بالرصيد = رصيد المدير − سعر الباقة المختارة (سعر القائمة — قد
  /// يفوق سعرك الفعليّ عند الساس ⇒ «تقريباً»)؛ بالنقاط (وايرث لنك: نقطةٌ لكلّ ٢٤ ساعة) = النقاط − المطلوبة. يكشف رصيد الصفحة (وبالرصيد
  /// السعر) ⇒ لمن يراهما وحده («ما يراه الموظّف»). المدّة بلا كلفة و«دايني» ⇒ بلا سطر. عرضٌ فقط: لا منع بالرصيد (الساس يحكم).
  ({String label, String value, bool negative})? get _walletAfter {
    if (_data == null || _selectedPkg == null || _freeMode || !Sees.balance) return null;
    if (_isEarthlink || _method == _Method.points) {
      if (_selectedPoints <= 0) return null;
      final left = (_pointsBalance - _selectedPoints).round();
      return (label: tl('النقاط المتبقية'), value: tl('{0} نقطة', [formatIQDSigned(left)]), negative: left < 0);
    }
    if (!Sees.prices || _selectedPrice <= 0) return null;
    final left = (_managerBalance - _selectedPrice).round();
    return (label: tl('المتبقي من رصيدك تقريباً'), value: '$kCurrencyCode ${formatIQDSigned(left)}', negative: left < 0);
  }
  num get _selectedPoints => _read(_selectedPkg, 'reward_points_required');
  String? get _selectedDuration => _selectedPkg?['duration']?.toString();

  bool get _canSubmit {
    if (_done) return false;
    if (_loading || _submitting || _data == null || _selectedPkg == null) {
      return false;
    }
    if (_freeMode) return true; // بلا كلفة: لا رصيد يُفحص
    if (_method == _Method.points) {
      return _pointsBalance >= _selectedPoints && _selectedPoints > 0;
    }
    // الرصيد لا يمنع: القرار للساس ([_balanceShort]) — كالموقع وكورقة التفعيل.
    return _selectedPrice > 0;
  }

  /// الرصيد أقلّ من المبلغ، أو بالسالب: **لا يُمنع التمديد** — الساس هو من يقرّر. المالك ١٦ نوفمبر (لقطة وكيل: «رصيد المدير
  /// 110,378,803» والزرّ «الرصيد غير كافٍ»): رصيده في الساس **سالب** (يعمل بالآجل/أدمن رئيسيّ) وكان يُعرض بلا ناقص، والمنع هنا
  /// يحرمه تمديداً يقبله الساس. الموقع لا يمنع منذ زمن («لا منع بالرصيد — الساس يحكم»: سعر القائمة قد يفوق سعر المدير
  /// الفعليّ)، وورقة التفعيل كذلك. يبقى تنبيهٌ ظاهر، ورفض الساس يصل برسالته.
  bool get _balanceShort =>
      !_freeMode && !_isEarthlink && _method == _Method.balance && _selectedPkg != null && _selectedPrice > 0 && _managerBalance < _selectedPrice;

  String? get _disabledReason {
    if (_selectedPkg == null || _freeMode) return null;
    if (_method == _Method.points) {
      if (_selectedPoints <= 0) return 'sheets.no_points_support'.tr();
      if (_pointsBalance < _selectedPoints) {
        return 'sheets.insufficient_points'.tr();
      }
    } else {
      if (_selectedPrice <= 0) return 'sheets.no_price'.tr();
    }
    return null;
  }

  Future<void> _submit() async {
    // تمدّد للتوّ ⇒ لا تمديد ثانٍ (الزرّ «تمّ» معطّل؛ وهذا لما يصل غيره — Enter على الحاسبة).
    if (_done) return;
    final idx = widget.sub.idx;
    final pkg = _selectedPkg;
    if (idx == null || pkg == null) return;
    final profileId = pkg['id']?.toString() ?? '';
    if (profileId.isEmpty) return;
    setState(() => _submitting = true);
    // لحظة الضغط — منها يُسأل الخادم لاحقاً «هل أُرسلت رسالة التمديد؟» (OpWaNotice).
    final pressedAt = DateTime.now();
    // 2026-08-26 (manual WA phase 2): وضع يدوي → backend يعيد wa_preview
    // بلا إرسال، ونفتح modal بعد النجاح.
    final manualMode = ManualWaPrefs.enabled.value;
    final result = await MergedOps.run(widget.sub, () => SubscribersApi.extend(
          opNote: OpNotesApi.bodyNote(_opNoteCtl.text, on: _opOn),
      idx: idx,
      profileId: profileId,
      method: _method == _Method.points ? 'points' : 'balance',
      skipAutoWa: manualMode,
      confirmRepeat: _confirmRepeat,
    ));
    if (!mounted) return;
    setState(() {
      _submitting = false;
      _done = result.ok;
    });
    // حارس التكرار (كالتجديد): 409 RECENT_DUPLICATE من خادم البرو — أكّد
    // الإعادة ثمّ أعِد الإرسال بـconfirmRepeat بدل انتظار المهلة (٩٠ث). خادم
    // SAS4 لا يرسل هذا الرمز، فمسار التمديد العاديّ لا يُمَسّ.
    if (!result.ok && result.code == 'RECENT_DUPLICATE' && !_confirmRepeat) {
      final again = await showConfirmSheet(
        context,
        title: tl('تمديد مكرّر'),
        message: result.message ??
            tl('مدّدت هذا المشترك قبل لحظات — أكّد الإعادة إن أردت تمديداً آخر'),
        confirmLabel: tl('أكّد التمديد'),
      );
      if (again == true) {
        _confirmRepeat = true;
        return _submit(); // إعادة مع confirmRepeat=true
      }
      return;
    }
    _confirmRepeat = false;
    if (!result.ok) {
      showSheetSnack(context, result.message ?? 'common.error'.tr(),
          isError: true);
      return;
    }
    SubscriberEvents.notifyChange();
    // النجاح ومعه نتيجة رسالة التمديد (أُرسلت / لم تُرسل بسببها) — يبقى بعد إغلاق الورقة.
    unawaited(OpWaNotice.show(
      context,
      sub: widget.sub,
      op: OpWaKind.extend,
      okText: 'sheets.extend_ok'.tr(),
      pressedAt: pressedAt,
      wa: result.wa,
      manual: manualMode,
    ));
    // 2026-07-13: طباعة تلقائية بعد النجاح لو الـcheckbox مُفعَّل.
    if (_printReceiptChecked) {
      setState(() => _printingReceipt = true);
      final printed = await ReceiptService.printExtension(
        sub: widget.sub,
        price: _method == _Method.points ? 0 : _selectedPrice,
        packageName: pkg['name']?.toString(),
      );
      // ورقة سبب طابعة الوصولات تُفتح فوق هذه الورقة: تُنتظر قبل pop، وإلّا أغلقها pop بدل هذه (مراجعة 179).
      if (mounted) await showPrintResult(context, printed);
      if (mounted) setState(() => _printingReceipt = false);
    }
    if (!mounted) return;
    // 2026-08-26: preview WA بعد نجاح التمديد.
    if (manualMode) {
      if (result.waPreview != null) {
        await handleWaPreviewAfterOp(
          context: context,
          preview: result.waPreview!,
          opTitle: tl('تأكيد التمديد'),
          sub: widget.sub,
        );
        if (!mounted) return;
      } else {
        final reason = result.wa?.reason;
        if (reason == 'no_phone') {
          showSheetSnack(context, tl('لم يُبنَ preview: لا رقم هاتف للمشترك'),
              isError: true);
        }
        // تمديد يستعمل literalMessage — بلا قالب فما نحصل no_template.
      }
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.calendarPlus300,
        title: 'sheets.extend_subscriber'.tr(),
        // «كل الشركات»: شركته مع اسمه — المال يُكتب لشركةٍ يراها قبل التأكيد
        subtitle: MergedOps.sheetSubtitle(widget.sub),
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _done
            ? (_printingReceipt ? 'sheets.done_printing'.tr() : 'common.done'.tr())
            : (_submitting ? tl('جارٍ التمديد...') : (_disabledReason ?? tl('تمديد الآن'))),
        icon: LucideIcons.calendarPlus300,
        enabled: _canSubmit,
        busy: _submitting,
        onPressed: _submit,
        above: PrintReceiptCheckbox(
          value: _printReceiptChecked,
          onChanged: (v) => setState(() {
            _printTouched = true;
            _printReceiptChecked = v;
          }),
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _buildBody(),
      ),
    );
  }

  /// جسم شيت التمديد بلغة المخطّط (2026-08-29): صفوف الحالة → قائمة
  /// الباقات كصفوف اختيار في حاوية واحدة → بطاقة الباقة المختارة
  /// الداكنة → طريقة الدفع كبلاطتين.
  List<Widget> _buildBody() {
    if (_loading) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Sp.mega),
          child: Center(
            child: CircularProgressIndicator(
                color: AppColors.brandAccent, strokeWidth: 2.5),
          ),
        ),
      ];
    }
    if (_loadError != null) {
      return [
        _stateBlock(LucideIcons.triangleAlert300, _loadError!,
            color: AppColors.error, onRetry: _load)
      ];
    }
    final pkgs = (_data?['packages'] as List?) ?? const [];
    if (pkgs.isEmpty) {
      return [
        // «دايني»: السبب من الخادم (للمنتهي وحده، رقمٌ غير مؤكَّد، الموقع لا يُقرأ) — لا «لا باقات» يوحي بخللٍ في الساس
        _stateBlock(LucideIcons.inbox300, (_loanMode ? _serverNote : null) ?? tl('لا توجد باقات متاحة للتمديد')),
      ];
    }
    const cur = kCurrencyCode;
    final list =
        pkgs.cast<Map>().map((e) => e.cast<String, dynamic>()).toList();
    return [
      SheetRowsGroup(
        rows: [
          SheetRowData(
            label: tl('الباقة الحالية'),
            value: _currentProfileName.isEmpty ? '—' : _currentProfileName,
          ),
          if (!_isEarthlink && !_freeMode)
            SheetRowData(
              label: 'dashboard.manager_balance'.tr(),
              // بإشارته: السالب كان يُعرض رصيداً موجوداً ([formatIQD] يُسقط الناقص)
              value: '$cur ${formatIQDSigned(_managerBalance.round())}',
              valueColor: _managerBalance < 0 ? AppColors.error : null,
            ),
          if (_pointsBalance > 0 && !_freeMode)
            SheetRowData(
              label: 'sheets.points'.tr(),
              value: formatIQD(_pointsBalance.round()),
              valueColor: AppColors.warningFill,
            ),
        ],
      ),
      const SizedBox(height: 14),
      // ايرث لنك: حقلٌ يفتح قائمة الباقات بدل الصفوف (بلاغ ٢٠٢٦-١٠-١٣) —
      // الترتيب والاختيار الافتراضيّ (الأولى) كما هما. SAS4 بلا تغيير.
      if (_isEarthlink)
        SheetSection(
          label: tl('الباقة'),
          child: _elPackageField(list),
        )
      else
        SheetSection(
          label: _loanMode
              ? tl('خدمة دايني (موقع الشحن)')
              : _daysMode
                  ? 'sheets.extend_days_label'.tr()
                  : tl('اختر باقة التمديد'),
          child: Container(
            decoration: Look.decor(BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: AppColors.border),
            )),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(
              children: [
                for (var i = 0; i < list.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: AppColors.divider),
                  _PackageRow(
                    key: ValueKey('extend-pkg-${list[i]['id'] ?? i}'),
                    pkg: list[i],
                    selected: _isSelectedPkg(list[i]),
                    // المدّة بلا كلفة و«دايني»: «0 د.ع» بجانبها تضلّل — الاسم يقول ما هي.
                    showPrice: !_freeMode,
                    onTap: () => setState(() {
                      _selectedPkg = list[i];
                      _autoMethod();
                    }),
                  ),
                ],
              ],
            ),
          ),
        ),
      if (_selectedPkg != null) ...[
        const SizedBox(height: 14),
        SheetPlanCard(
          planLabel: tl('الباقة المختارة'),
          planName: (_selectedPkg!['name'] ?? '—').toString(),
          durationLabel:
              (_selectedDuration ?? '').isEmpty ? null : _selectedDuration,
          amountLabel: 'sheets.amount_due'.tr(),
          amount: _freeMode
              ? 'sheets.extend_free'.tr()
              : _method == _Method.points
                  ? tl('{0} نقطة', [formatIQD(_selectedPoints.round())])
                  // «ما يراه الموظّف» (٣٠ نوفمبر): السعر مخفيّ ⇒ «مخفي» — النقاط ليست سعراً فتبقى
                  : Sees.price('$cur ${formatIQD(_selectedPrice.round())}'),
        ),
        if (_daysMode || _loanMode) ...[
          const SizedBox(height: Sp.sm),
          Text(
            _loanMode
                ? tl('من موقع الشحن للمشترك المنتهي: كلّ مرّةٍ يومٌ يبدأ من الآن — بلا مبلغ')
                : 'sheets.extend_days_note'.tr(namedArgs: {'name': _providerName}),
            style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.4),
          ),
        ],
        // ايرث لنك: لا اختيار طريقة — التمديد بالنقاط حصراً (user/extend ٢٤ ساعة). والمدّة بلا كلفة و«دايني»: لا طريقة.
        if (!_isEarthlink && !_freeMode) ...[
          const SizedBox(height: 14),
          SheetSection(
            label: 'sheets.payment_method'.tr(),
            gap: Sp.sm,
            // النقاط أوّلاً (١٥ ديسمبر — المالك: «تخلي النقاط بالبداية»)، ثمّ الرصيد.
            child: SheetChoiceTiles(
              compact: true,
              labels: [
                _selectedPoints > 0
                    ? tl('النقاط ({0})', [formatIQD(_selectedPoints.round())])
                    : tl('النقاط'),
                tl('الرصيد'),
              ],
              icons: const [LucideIcons.star300, LucideIcons.wallet300],
              selectedIndex: _method == _Method.points ? 0 : 1,
              enabled: !_submitting,
              onSelect: (i) {
                // الدفع بالنقاط متاح فقط حين تتطلّب الباقة نقاطاً.
                if (i == 0 && _selectedPoints <= 0) return;
                setState(() {
                  _methodTouched = true;
                  _method = i == 0 ? _Method.points : _Method.balance;
                });
              },
            ),
          ),
          if (_balanceShort) ...[
            const SizedBox(height: Sp.sm),
            Text(
              _managerBalance < 0
                  ? tl('رصيدك في الساس بالسالب — يُرسَل التمديد والقرار للساس، وقد يرفضه')
                  : tl('رصيدك أقلّ من المبلغ المطلوب — يُرسَل التمديد والقرار للساس، وقد يرفضه'),
              key: const ValueKey('extend-balance-short'),
              style: AppType.muted(color: AppColors.warning).copyWith(fontSize: 12.5, height: 1.4),
            ),
          ],
        ],
        // «المتبقي من رصيدك» — رصيدك أنت (أو نقاطك) بعد التمديد ([_walletAfter])؛ محايدٌ، والسالب بالأحمر
        // «ملاحظة العمليّة» (١٩ ديسمبر): تُحفظ على هذا التمديد نفسه
        if (_opOn) ...[
          const SizedBox(height: 14),
          OpNoteField(controller: _opNoteCtl, enabled: !_submitting),
        ],
        if (_walletAfter case final w?) ...[
          const SizedBox(height: 14),
          SheetResultBanner(
            key: const ValueKey('wallet-after'),
            icon: LucideIcons.wallet300,
            label: w.label,
            value: w.value,
            tone: w.negative ? AppTone.danger : AppTone.neutral,
          ),
        ],
      ],
      // «التمديد التلقائي» (١٤ ديسمبر — المالك على الصور: «تمام ابدي باقتراحك»): حين تمدّد شركته بالنقاط (باقةٌ بنقاط). القسم يقرأ حاله
      // ويختفي حين الميزة غير مفتوحة لصفحتك.
      // آخر النافذة (١٤ ديسمبر مساءً — المالك: «التمديد التلقائي الكارت مال باقه لازم يكون بلاعلى»): بطاقة الباقة والدفع فوقه.
      // «كل الشركات» (١٧ ديسمبر): صفّ شركة ساس أو ايرث لنك ⇒ قراءته وحفظه وإيقافه لشركته نفسها ([MergedOps] بمرجع نافذته)، وكتابتها
      // الموجَّهة غير مُعلَنة ⇒ لا قسم. الوضع العاديّ كما كان حرفاً.
      if (_autoExtendPkg case final ax? when _axRowOk && widget.sub.idx != null && !_freeMode) ...[
        const SizedBox(height: 14),
        AutoExtendSection(
          idx: widget.sub.idx!,
          points: ax.points,
          profileId: ax.id,
          load: widget.sub.companyKey == null ? null : (i) => MergedOps.run(widget.sub, () => AutoExtendApi.list(idx: i)),
          save: widget.sub.companyKey == null
              ? null
              : (i, {required hour, times, until, profileId}) => MergedOps.write(
                  widget.sub, () => AutoExtendApi.save(i, hour: hour, times: times, until: until, profileId: profileId)),
          stop: widget.sub.companyKey == null ? null : (i) => MergedOps.write(widget.sub, () => AutoExtendApi.stop(i)),
        ),
      ],
    ];
  }

  /// «التمديد التلقائي» لصفّ «كل الشركات»: شركته ساس أو ايرث لنك (الخادم auto-extend-* لهما وحدهما)؛ الوضع العاديّ ⇒ true.
  bool get _axRowOk {
    final k = widget.sub.companyKey;
    if (k == null) return true;
    final p = MergedMode.companyOf(k)?.provider;
    return p == MergedProvider.sas4 || p == MergedProvider.earthlink;
  }

  /// حقل باقة ايرث لنك. الاختيار بالمعرّف (ما يُرسَل للخادم) لا بهويّة
  /// الخريطة: `cast` تبني غلافاً جديداً في كلّ بناء فلا تطابق المحفوظة.
  /// التمديد هنا بالنقاط وحدها، فالسعر الصفريّ لا يُعرض («0 د.ع» تضلّل).
  /// ايرث لنك: تتغيّر الباقة للمنتهي أو لمن بقي له يومٌ فأقلّ، و«More» لا (حكم الخادم بصفّ المشترك، وإلّا ٢٤ ساعة).
  bool get _elPackageLocked {
    final rowFlag = widget.sub.canChangePackage;
    if (rowFlag != null) return !rowFlag;
    final exp = widget.sub.parsedExpiration;
    return exp != null && exp.difference(DateTime.now()) > const Duration(hours: 24);
  }

  Widget _elPackageField(List<Map<String, dynamic>> list) {
    final locked = _elPackageLocked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _elPackagePicker(list, locked),
        if (locked) ...[
          const SizedBox(height: Sp.xs),
          Text(
            widget.sub.packageChangeNote ?? tl('تتغيّر الباقة للمنتهي أو لمن بقي له يومٌ فأقلّ — هذا المشترك ما زال فعّالاً'),
            style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.4),
          ),
        ],
      ],
    );
  }

  Widget _elPackagePicker(List<Map<String, dynamic>> list, bool locked) {
    return PackagePickerField(
      options: [
        for (final p in list)
          PackageOption(
            id: p['id']?.toString() ?? '',
            name: (p['name'] ?? '').toString(),
            price: _read(p, 'price') > 0 ? _read(p, 'price') : null,
            points: _read(p, 'reward_points_required'),
          ),
      ],
      selectedId: _selectedPkg?['id']?.toString(),
      currentId: _data?['current_profile_id']?.toString(),
      enabled: !_submitting && !locked,
      onSelected: (id) {
        for (final p in list) {
          if ((p['id']?.toString() ?? '') == id) {
            setState(() => _selectedPkg = p);
            return;
          }
        }
      },
    );
  }

  Widget _stateBlock(IconData icon, String text,
      {Color? color, VoidCallback? onRetry}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.huge),
      child: Column(
        children: [
          Icon(icon, color: color ?? AppColors.textHint, size: 32),
          const SizedBox(height: Sp.md),
          Text(text,
              style: AppType.rowValue(color: color ?? AppColors.textMid),
              textAlign: TextAlign.center),
          if (onRetry != null) ...[
            const SizedBox(height: Sp.sm),
            TextButton(onPressed: onRetry, child: Text('common.retry'.tr())),
          ],
        ],
      ),
    );
  }
}

/// صفّ باقة داخل حاوية الاختيار — دائرة اختيار + الاسم + حبّة النقاط
/// + السعر. الأزرق `#3B82F6` القديم استُبدل بالبراند.
class _PackageRow extends StatelessWidget {
  const _PackageRow({
    super.key,
    required this.pkg,
    required this.selected,
    required this.onTap,
    this.showPrice = true,
  });
  final Map<String, dynamic> pkg;
  final bool selected;
  final VoidCallback onTap;

  /// السعر بجانب الاسم — يُخفى لمدّة تمديدٍ بلا كلفة.
  final bool showPrice;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final name = pkg['name']?.toString() ?? '';
    final price = pkg['price'] is num
        ? (pkg['price'] as num).toInt()
        : int.tryParse(pkg['price']?.toString() ?? '') ?? 0;
    final points = pkg['reward_points_required'] is num
        ? (pkg['reward_points_required'] as num).toInt()
        : int.tryParse(pkg['reward_points_required']?.toString() ?? '') ?? 0;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: [
            Icon(
              selected ? LucideIcons.circleCheck300 : LucideIcons.circle300,
              color: selected ? AppColors.brand : AppColors.textHint,
              size: 18,
            ),
            const SizedBox(width: 10),
            Expanded(
              // سطران (V4): اسم الباقة بالخطوط العريضة وشاشة ٣٢٠ بخطٍّ ×١٫٢ كان يُبتر («تمديد أسب…»)؛ وما يتّسع سطراً كما كان.
              child: Text(
                name,
                style: AppType.input(
                  color: selected ? AppColors.textHi : AppColors.textBody,
                ).copyWith(
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (points > 0) ...[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: Sp.xs),
                decoration: BoxDecoration(
                  color: AppColors.warningSoftBg,
                  borderRadius: BorderRadius.circular(R.sm),
                ),
                child: Text(
                  tl('{0} نقطة', [formatIQD(points)]),
                  style: AppType.pillLabel(color: AppColors.warningOnSoft)
                      .copyWith(letterSpacing: 0),
                ),
              ),
              const SizedBox(width: Sp.x6),
            ],
            if (showPrice && Sees.prices) // «ما يراه الموظّف»: لا سعر بجانب الاسم حين يُخفى
              Text(
                '$kCurrencyCode ${formatIQD(price)}',
                textDirection: ui.TextDirection.ltr,
                style: AppType.bodyStrong(color: AppColors.brandAccent)
                    .copyWith(fontWeight: FontWeight.w700),
              ),
          ],
        ),
      ),
    );
  }
}

// ───────── shared sheet chrome (copy of activate_sheet's) ─────────
