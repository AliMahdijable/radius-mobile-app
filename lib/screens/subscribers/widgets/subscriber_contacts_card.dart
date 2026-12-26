import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';

import '../../../api/subscriber_contacts_api.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/contact_picker.dart';
import '../../../core/util/phone.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../models/subscriber.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../services/merged_mode.dart';
import '../../../services/permissions_service.dart';
import '../../../services/wa_targets.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// حال «أرقام تواصل إضافيّة» لمشتركٍ واحد (المالك ١٤ نوفمبر): تُجلب مرّة، وتُضاف/تُعدَّل بورقتها. تملكه شاشة المشترك (كالملاحظة)
/// وتعرضها بطاقة الهويّة تحت الهاتف (المالك ١٤ نوفمبر: «يظهرهن هنا وي كارت»)، ويقرؤه «المزيد» للإضافة والتعديل. «كل الشركات» (مشتركٌ من شركةٍ أخرى) لا يُجلب — يُعدَّل من صفحة الشركة.
/// من يضيف ويعدّل «الأرقام الإضافيّة» (٣٠ نوفمبر — المالك عن حساب مديرٍ فرعيٍّ بالساس رأى الزرّ مقفولاً: «ليش ممفتوحته الميزه مال
/// اضافة رقم اريدها للكل مفتوح لكل الشركات»). هي على خادمنا لا الساس، فصاحب الحساب يعدّلها دائماً — ولو قيّدته صلاحيّات الساس
/// (`subscribers.edit` = تعديل المشترك بالساس، وكانت تقفلها). والخادم كذلك أصلاً (requireSelfActor: للمالك كامل). والموظّف
/// بـ`subscribers.edit` في شركة الصفّ.
bool canEditSubscriberContacts(String? companyKey) =>
    !PermissionsService.isEmployee || MergedMode.can(companyKey, 'subscribers.edit');

class SubscriberContactsController extends ChangeNotifier {
  SubscriberContactsController(this.sub);
  final Subscriber sub;
  SubscriberContacts? contact;

  /// الميزة مفتوحة للحساب (المفتاح بالخادم) — قبل الجلب أو مطفأة ⇒ لا كرت ولا زرّ.
  bool enabled = false;
  bool loaded = false;
  bool failed = false;
  bool _loading = false;
  bool _disposed = false;

  /// جُلبت بنجاح — قبلها لا حفظ (حفظٌ على أرقامٍ لم تُقرأ قد يمحوها).
  bool get ready => loaded && !failed;

  /// دليل الأسماء بالورقة — دالّة «إضافة مشترك» وتعديله نفسها ([ContactPicker.pickPhone])؛ تُبدَّل بالاختبار وحده.
  @visibleForTesting
  static Future<({String? phone, String? error})> Function() pickPhone = ContactPicker.pickPhone;

  /// «كل الشركات» (الدفعة ب، ٢١ نوفمبر — الخادم 342c96b): أرقام مشترك الصفّ من شركته (قراءةٌ موجَّهة، ومفتاح الميزة لشركته) —
  /// بلا مفتاح كما كان حرفاً.
  Future<void> load() async {
    if (_loading || sub.username.isEmpty) return;
    _loading = true;
    final r = await MergedOps.run(sub, () => SubscriberContactsApi.get(sub.username));
    _loading = false;
    if (_disposed) return;
    // يُعاد بعد كلّ عمليّة (٢٦ ديسمبر): تحديثٌ تعذّر بعد جلبٍ ناجح يُبقي ما عُرف — لا تختفي الأرقام والموقع من البطاقة
    if (!r.ok && ready) return;
    loaded = true;
    failed = !r.ok;
    enabled = r.ok && r.enabled;
    contact = r.contact;
    // «على أيّ رقمٍ يُرسل»: أزرار الكارت تختار بين رقمه والثاني بلا جلبٍ ثانٍ
    if (r.ok) WaTargets.remember(sub, enabled ? contact?.waPhone2 : null, primary: enabled && (contact?.sendToSecond ?? false));
    notifyListeners();
  }

  /// ورقة الأرقام — ما حُفظ يظهر في الكرت مباشرةً.
  Future<void> edit(BuildContext context) async {
    if (!ready || !enabled) return;
    final saved = await showAppSheet<({SubscriberContacts? contact})>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ContactsSheet(sub: sub, initial: contact),
    );
    if (saved == null) return;
    // المحفوظ يصل الإرسال فوراً (ولو أُغلقت الشاشة)
    WaTargets.remember(sub, saved.contact?.waPhone2, primary: saved.contact?.sendToSecond ?? false);
    if (_disposed) return;
    contact = saved.contact;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _ContactsSheet extends StatefulWidget {
  const _ContactsSheet({required this.sub, this.initial});
  final Subscriber sub;
  final SubscriberContacts? initial;

  @override
  State<_ContactsSheet> createState() => _ContactsSheetState();
}

class _ContactsSheetState extends State<_ContactsSheet> {
  late final TextEditingController _wa = TextEditingController(text: widget.initial?.waPhone2 ?? '');
  late final TextEditingController _tg = TextEditingController(text: widget.initial?.tgContact ?? '');

  /// «رقم الإرسال» (١٠ ديسمبر — المالك: «يصير الثانوي هو الاساسي للارسال، يتجاهل الاول النظام»): مع الرقم الثاني وحده.
  late bool _toSecond = widget.initial?.sendToSecond ?? false;
  bool _busy = false;
  String? _errField;
  String? _errText;

  @override
  void dispose() {
    _wa.dispose();
    _tg.dispose();
    super.dispose();
  }

  bool get _hasWa => _wa.text.trim().isNotEmpty;

  /// ما يُحفظ لـ«رقم الإرسال»: بلا ثانٍ ⇒ الأوّل دائماً.
  bool get _sendSecond => _toSecond && _hasWa;

  bool get _changed =>
      _wa.text.trim() != (widget.initial?.waPhone2 ?? '') ||
      _tg.text.trim() != (widget.initial?.tgContact ?? '') ||
      _sendSecond != (widget.initial?.sendToSecond ?? false);

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _errField = null;
      _errText = null;
    });
    // «كل الشركات»: الحفظ لشركة المشترك بمرجع نافذته (يوزره — الخادم يطابقه حرفاً)؛ بلا مفتاح كما كان
    final r = await MergedOps.write(widget.sub,
        () => SubscriberContactsApi.save(widget.sub.username, wa: _wa.text, tg: _tg.text, phone: widget.sub.phone, sendToSecond: _sendSecond));
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      if (r.field == 'wa_phone2' || r.field == 'tg_contact' || r.field == 'send_to') {
        setState(() {
          _errField = r.field;
          _errText = r.message;
        });
      } else {
        showSheetSnack(context, r.message ?? tl('تعذّر الحفظ'), isError: true);
      }
      return;
    }
    // بقاء «الموقع المكتوب» وحده لا يعني بقاء رقم
    showSheetSnack(context, (r.contact?.isEmpty ?? true) ? tl('حُذفت الأرقام') : tl('حُفظت الأرقام'));
    Navigator.of(context).pop((contact: r.contact));
  }

  /// رقمٌ من دليل الهاتف (المالك ٣٠ نوفمبر بلقطة الورقة: «اريدها تظهر مثل التعديل يعني يجلب رقم من الهاتف دليل الهاتف ويصححه اشبه
  /// بعمليه اضافة مشترك الدالة موجوده هناك»): دالّة «إضافة مشترك» نفسها، والرقم بصيغته المحلّيّة كما يُكتب (+964 780 123 4567 ⇒ 07801234567)
  /// — والأجنبيّ كما وصل بـ+ (الخادم يقبله بها وحدها). خطأ الحقل السابق يزول باختيارٍ جديد.
  Future<void> _pick(TextEditingController c, String field) async {
    final r = await SubscriberContactsController.pickPhone();
    if (!mounted) return;
    final p = r.phone;
    if (p != null) {
      final v = localPhone(p);
      setState(() {
        c.value = TextEditingValue(text: v, selection: TextSelection.collapsed(offset: v.length));
        if (_errField == field) {
          _errField = null;
          _errText = null;
        }
      });
    } else if (r.error != null) {
      showSheetSnack(context, r.error!, isError: true);
    }
  }

  InputDecoration _deco(String hint, {required bool error, required IconData icon, Widget? suffix}) => InputDecoration(
        hintText: hint,
        // عربيّةٌ تقرأ «@name أو 07…» لا «أو 07 @name» (اللاتينيّ معزولٌ بالنصّ)
        hintTextDirection: TextDirection.rtl,
        hintStyle: AppType.input(color: AppColors.textHint),
        // كحقل الهاتف بورقة التعديل: أيقونته بأوّله وزرّ دليل الأسماء بآخره — بمقاسٍ مضغوط يُبقي للقيمة عرضها
        prefixIcon: Icon(icon, size: 16, color: AppColors.textMid),
        prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40),
        suffixIcon: suffix,
        suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40),
        filled: true,
        fillColor: AppColors.surfaceInput,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.border)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.md),
          borderSide: BorderSide(color: error ? AppColors.error : AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.md),
          borderSide: BorderSide(color: error ? AppColors.error : AppColors.brand, width: 1.5),
        ),
      );

  Widget _field(String label, TextEditingController c, String hint, String field,
          {required IconData icon, TextInputType? type}) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: AppType.label(color: AppColors.textHi)),
          const SizedBox(height: 6),
          TextField(
            key: ValueKey('sub-contacts-$field'),
            controller: c,
            keyboardType: type,
            // لاتينيٌّ كما يُكتب (@name لا name@)، وبجانب أيقونته كرقم ورقة التعديل
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.right,
            // المعرّف الطويل (حتى ٣٢ حرفاً) ينزل لسطرٍ ثانٍ ولا يُقصّ أوّله على ٣٢٠ × ١٫٢ — وقيمةٌ واحدة بلا أسطرٍ جديدة
            minLines: 1,
            maxLines: 2,
            textInputAction: TextInputAction.done,
            inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'[\r\n]'))],
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(() {}),
            style: AppType.input(color: AppColors.textHi),
            decoration: _deco(
              hint,
              error: _errField == field,
              icon: icon,
              // لا دليل أسماء على ويندوز ⇒ لا زرّ (كورقة إضافة المشترك)
              suffix: !ContactPicker.supported
                  ? null
                  : IconButton(
                      key: ValueKey('sub-contacts-$field-pick'),
                      icon: const Icon(LucideIcons.contact300, size: 18),
                      color: AppColors.brand,
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                      padding: EdgeInsets.zero,
                      tooltip: tl('اختر من دليل الأسماء'),
                      onPressed: _busy ? null : () => _pick(c, field),
                    ),
            ),
          ),
          if (_errField == field && _errText != null) ...[
            const SizedBox(height: 4),
            Text(_errText!, style: AppType.micro(color: AppColors.error)),
          ],
        ],
      );

  /// «أرسل للرقم الثاني بدل الأوّل» — مفتاحٌ تحت الرقم الثاني، مقفلٌ بلاه وسببه تحته.
  Widget _sendToSecondRow() {
    final on = _sendSecond;
    return Material(
      key: const ValueKey('sub-contacts-send-to'),
      color: on ? AppColors.brandSoftBg : AppColors.surfaceInput,
      borderRadius: BorderRadius.circular(R.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.md),
        onTap: _busy || !_hasWa ? null : () => setState(() => _toSecond = !_toSecond),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: on ? AppColors.brand : AppColors.border, width: on ? 1.2 : 0.6),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(tl('أرسل للرقم الثاني بدل الأوّل'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.bodyBold(color: _hasWa ? AppColors.textHi : AppColors.textLow)),
                    const SizedBox(height: 2),
                    Text(
                      _hasWa
                          ? tl('كلّ الرسائل التلقائيّة تذهب للرقم الثاني، ورقمه بالشركة يُتجاهَل — حين رقمه بالشركة خطأ ولا يُعدَّل.')
                          : tl('اكتب الرقم الثاني أوّلاً.'),
                      key: const ValueKey('sub-contacts-send-to-help'),
                      style: AppType.muted(),
                    ),
                    if (_errField == 'send_to' && _errText != null) ...[
                      const SizedBox(height: 4),
                      Text(_errText!, style: AppType.micro(color: AppColors.error)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: Sp.sm),
              Switch.adaptive(
                key: const ValueKey('sub-contacts-send-to-switch'),
                value: on,
                onChanged: _busy || !_hasWa ? null : (v) => setState(() => _toSecond = v),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    final name = widget.sub.fullName.trim().isNotEmpty ? widget.sub.fullName : widget.sub.username;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.userPlus300,
        title: tl('أرقام تواصل إضافيّة'),
        subtitle: name,
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tl('على خادمنا لا الساس. حين لا يصل رقم المشترك: هذا الرقم، ثمّ تلغرامه (بحسابك لمن ربط «حسابي» في تلغرام).'),
              style: AppType.muted()),
          const SizedBox(height: Sp.md),
          _field(tl('رقم واتساب ثانٍ'), _wa, '07801234567', 'wa_phone2', icon: LucideIcons.phone300, type: TextInputType.phone),
          const SizedBox(height: Sp.sm),
          _sendToSecondRow(),
          const SizedBox(height: Sp.md),
          _field(tl('تلغرام — المعرّف أو الرقم'), _tg, tl('{0} أو 07…', [iso('@name')]), 'tg_contact', icon: ChannelIcons.telegram, type: TextInputType.text),
        ],
      ),
      footer: SheetFooterBar(
        label: tl('حفظ'),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: _changed,
        onPressed: _save,
      ),
    );
  }
}
