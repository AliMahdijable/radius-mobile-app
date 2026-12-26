import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../api/subscriber_contacts_api.dart';
import '../../../api/subscribers_api.dart';
import '../../../core/util/geo_coords.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../models/subscriber.dart';
import '../../../services/merged_mode.dart';
import '../../../services/permissions_service.dart';
import '../../../services/subscriber_address_index.dart';
import '../../../services/subscriber_events.dart';
import '../widgets/subscriber_contacts_card.dart' show canEditSubscriberContacts;
import '../../../core/widgets/design_sheet.dart';
import '../../../theme/colors.dart';
import 'location_picker_screen.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../services/employee_visibility.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// 2026-08-26: chooser الصغير — نقرة على أيقونة الموقع تفتح قائمة
/// خيارات فتح (Google Maps / Waze / نسخ). يتعامل مع فتح روابط
/// الملاحة الخارجية بلا حاجة SDK.
///
/// روابط الملاحة:
/// - Google Maps: https://www.google.com/maps?q=LAT,LNG
/// - Waze:        https://waze.com/ul?ll=LAT,LNG&navigate=yes
Future<void> showLocationChooserSheet(
  BuildContext context, {
  required Subscriber sub,
}) {
  if (!sub.hasLocation) return Future.value();
  return showAppSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => _ChooserSheet(sub: sub),
  );
}

/// Smart entry — يقرّر ما يعرض حسب حالة الموقع + الصلاحيّة:
///  - موقع مُعيَّن: chooser (Google Maps + Waze + نسخ + تعديل لو صلاحيّة).
///  - لا موقع + صلاحيّة تعديل: edit sheet مباشرة.
///  - لا موقع + لا صلاحيّة: لا شيء.
Future<void> showLocationSheet(
  BuildContext context, {
  required Subscriber sub,
}) async {
  if (sub.hasLocation) {
    await showAppSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (_) => _ChooserSheet(sub: sub, allowEdit: canEditLocation()),
    );
    return;
  }
  if (!canEditLocation()) return;
  await showLocationEditSheet(context, sub: sub);
}

/// شاشة تعديل موقع GPS — لصق رابط Google Maps، إدخال إحداثيّات
/// يدوياً، أو حذف. يستدعي PATCH /api/v2/subscribers/:idx/location.
/// Returns true لو تمّ حفظ/حذف بنجاح.
Future<bool?> showLocationEditSheet(
  BuildContext context, {
  required Subscriber sub,
}) {
  return showAppSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => _EditSheet(sub: sub),
  );
}

class _ChooserSheet extends StatelessWidget {
  const _ChooserSheet({required this.sub, this.allowEdit = false});
  final Subscriber sub;
  final bool allowEdit;

  Future<void> _open(String url, BuildContext ctx) async {
    final uri = Uri.parse(url);
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && ctx.mounted) {
      showSheetSnack(ctx, tl('تعذّر فتح الرابط'), isError: true);
    }
    if (ctx.mounted) Navigator.of(ctx).pop();
  }

  Future<void> _copy(BuildContext ctx) async {
    final coord =
        '${sub.latitude!.toStringAsFixed(6)},${sub.longitude!.toStringAsFixed(6)}';
    await Clipboard.setData(ClipboardData(text: coord));
    if (!ctx.mounted) return;
    showSheetSnack(ctx, tl('نُسخت الإحداثيّات'));
    Navigator.of(ctx).pop();
  }

  @override
  Widget build(BuildContext context) {
    final lat = sub.latitude!;
    final lng = sub.longitude!;
    final coord = '${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.mapPin300,
        title: tl('موقع المشترك'),
        subtitle: coord,
        subtitleLtr: true,
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // «الموقع المكتوب» (٢٦ ديسمبر) فوق خيارات الخريطة حين يُكتب
          if (SubscriberAddressIndex.addressOf(sub) != null) ...[
            Container(
              key: const ValueKey('location-chooser-text'),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(color: AppColors.surfaceInput, borderRadius: BorderRadius.circular(R.md)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(LucideIcons.mapPin300, size: 18, color: AppColors.textMid),
                  const SizedBox(width: 12),
                  Expanded(child: Text(SubscriberAddressIndex.addressOf(sub)!, style: AppType.body(color: AppColors.textHi))),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
          _actionRow(
            icon: LucideIcons.map300,
            label: tl('فتح في Google Maps'),
            color: const Color(0xFF4285F4),
            onTap: () =>
                _open('https://www.google.com/maps?q=$lat,$lng', context),
          ),
          const SizedBox(height: 8),
          _actionRow(
            icon: LucideIcons.navigation300,
            label: tl('فتح في Waze'),
            color: const Color(0xFF33CCFF),
            onTap: () =>
                _open('https://waze.com/ul?ll=$lat,$lng&navigate=yes', context),
          ),
          const SizedBox(height: 8),
          _actionRow(
            icon: LucideIcons.copy300,
            label: tl('نسخ الإحداثيّات'),
            color: AppColors.textMid,
            onTap: () => _copy(context),
          ),
          if (allowEdit) ...[
            const SizedBox(height: 8),
            _actionRow(
              icon: LucideIcons.pencil300,
              label: tl('تعديل الموقع'),
              color: AppColors.warning,
              onTap: () async {
                Navigator.of(context).pop();
                await showLocationEditSheet(context, sub: sub);
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _actionRow({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Material(
      color: AppColors.surfaceInput,
      borderRadius: BorderRadius.circular(R.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 12),
              Expanded(
                child: Text(label,
                    style: TextStyle(
                      fontFamily: AppType.family,
                      fontSize: 13.5, height: 1.35,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textHi,
                    )),
              ),
              Icon(tlChevronFwd, size: 16, color: AppColors.textLow),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditSheet extends StatefulWidget {
  const _EditSheet({required this.sub});
  final Subscriber sub;

  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> {
  final _inputCtrl = TextEditingController();
  double? _lat;
  double? _lng;
  bool _saving = false;
  String? _parseError;

  // «الموقع المكتوب» (٢٦ ديسمبر — المالك: «باضافة الموقع نريد كتابه الموقع كتابه ويظهر بورقة المشترك بكارد المشترك»): على خادمنا
  // لا الساس — حفظه وحده لا يكتب في الساس (فلا يفصل المشترك). الحقل لا يظهر قبل أن يقول الخادم إنّه يعرفه ([_addrSupported]):
  // خادمٌ أقدم يمسح الرقمين الإضافيّين بحفظٍ بلاهما.
  final _addrCtrl = TextEditingController();
  String _addrInitial = '';
  bool _addrSupported = false;
  bool get _addrCanEdit => canEditSubscriberContacts(widget.sub.companyKey);
  bool get _addrChanged => _addrSupported && _addrCanEdit && _addrCtrl.text.trim() != _addrInitial.trim();

  /// إحداثيّاتٌ جديدة أو غير المحفوظة — وحدها تُكتب (في الساس لشركاته: كتابته تفصل المشترك لحظة)، لا حفظ الموقع المكتوب.
  bool get _gpsChanged {
    if (_lat == null || _lng == null) return false;
    if (!widget.sub.hasLocation) return true;
    String f(double v) => v.toStringAsFixed(6);
    return f(_lat!) != f(widget.sub.latitude!) || f(_lng!) != f(widget.sub.longitude!);
  }

  @override
  void initState() {
    super.initState();
    // pre-fill بالإحداثيّات الحاليّة (لو موجودة)
    if (widget.sub.hasLocation) {
      _lat = widget.sub.latitude;
      _lng = widget.sub.longitude;
      _inputCtrl.text =
          '${_lat!.toStringAsFixed(6)},${_lng!.toStringAsFixed(6)}';
    }
    _loadAddress();
  }

  Future<void> _loadAddress() async {
    final r = await MergedOps.run(widget.sub, () => SubscriberContactsApi.getFull(widget.sub.username));
    if (!mounted) return;
    setState(() {
      _addrSupported = r.ok && r.enabled && r.address;
      _addrInitial = r.contact?.addressText ?? '';
      if (_addrSupported) _addrCtrl.text = _addrInitial;
    });
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    _addrCtrl.dispose();
    super.dispose();
  }

  /// يستخرج lat,lng من:
  /// - "33.31,44.36" (خام)
  /// - "https://www.google.com/maps?q=33.31,44.36"
  /// - "https://maps.google.com/maps/@33.31,44.36,15z"
  /// - "https://maps.google.com/?q=loc:33.31,44.36"
  /// - "https://waze.com/ul?ll=33.31,44.36"
  /// يرفض روابط goo.gl القصيرة (تحتاج HTTP resolve).
  // استخراج الإحداثيّات صار في [parseLatLng] — مصدرٌ واحد يتقاسمه صندوق الألياف.
  (double?, double?, String?) _parseInput(String raw) => parseLatLng(raw);

  void _onInputChanged(String v) {
    final (lat, lng, err) = _parseInput(v);
    setState(() {
      _lat = lat;
      _lng = lng;
      _parseError = err;
    });
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) return;
    _inputCtrl.text = text;
    _onInputChanged(text);
  }

  /// يفتح شاشة الخريطة — لو المدير عند بيت المشترك يقدر يضغط
  /// "موقعي الحالي" داخل الشاشة، ويحرّك بيده لضبط بدقّة.
  Future<void> _pickOnMap() async {
    final initial =
        (_lat != null && _lng != null) ? LatLng(_lat!, _lng!) : null;
    final picked = await showLocationPickerScreen(context, initial: initial);
    if (picked == null || !mounted) return;
    final txt = '${picked.latitude.toStringAsFixed(6)},'
        '${picked.longitude.toStringAsFixed(6)}';
    _inputCtrl.text = txt;
    _onInputChanged(txt);
  }

  Future<void> _save() async {
    final idx = widget.sub.idx;
    final doGps = idx != null && _gpsChanged;
    final doAddr = _addrChanged;
    if (!doGps && !doAddr) return;
    setState(() => _saving = true);
    // الموقع المكتوب أوّلاً — على خادمنا وحده؛ ثمّ الإحداثيّات
    if (doAddr) {
      final a = await MergedOps.write(widget.sub, () => SubscriberContactsApi.saveAddress(widget.sub.username, _addrCtrl.text));
      if (!mounted) return;
      if (!a.ok) {
        setState(() => _saving = false);
        showSheetSnack(context, a.message ?? tl('تعذّر حفظ الموقع المكتوب'), isError: true);
        return;
      }
      _addrInitial = a.contact?.addressText ?? '';
      SubscriberAddressIndex.remember(widget.sub, _addrInitial);
    }
    if (!doGps) {
      setState(() => _saving = false);
      SubscriberEvents.notifyChange();
      showSheetSnack(context, _addrInitial.isEmpty ? tl('حُذف الموقع المكتوب') : tl('حُفظ الموقع المكتوب'));
      Navigator.of(context).pop(true);
      return;
    }
    final r = await MergedOps.write(widget.sub, () => SubscribersApi.setLocation(idx, lat: _lat, lng: _lng));
    if (!mounted) return;
    setState(() => _saving = false);
    if (r.ok) {
      SubscriberEvents.notifyChange();
      showSheetSnack(context, tl('تم حفظ الموقع'));
      Navigator.of(context).pop(true);
    } else {
      if (doAddr) SubscriberEvents.notifyChange(); // المكتوب حُفظ وإن تعذّرت الإحداثيّات
      // 409 مع existingText = تصادم مع نصّ يدوي
      if (r.code == 'address_has_manual_text' &&
          (r.existingText ?? '').isNotEmpty) {
        _showConflictDialog(r.existingText!);
      } else {
        showSheetSnack(context, r.message ?? tl('فشل الحفظ'), isError: true);
      }
    }
  }

  Future<void> _clear() async {
    final idx = widget.sub.idx;
    if (idx == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(tl('حذف الموقع'),
            style: TextStyle(fontFamily: AppType.family, fontWeight: FontWeight.w700)),
        content: Text(tl('سيُحذف موقع GPS المخزَّن. متأكّد؟'),
            style: TextStyle(fontFamily: AppType.family, height: 1.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tl('إلغاء'), style: TextStyle(fontFamily: AppType.family)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.errorFill),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tl('حذف'),
                style: TextStyle(
                    fontFamily: AppType.family, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _saving = true);
    final r = await MergedOps.write(widget.sub, () => SubscribersApi.setLocation(idx, clear: true));
    if (!mounted) return;
    setState(() => _saving = false);
    if (r.ok) {
      SubscriberEvents.notifyChange();
      showSheetSnack(context, tl('حُذف الموقع'));
      Navigator.of(context).pop(true);
    } else {
      showSheetSnack(context, r.message ?? tl('فشل الحذف'), isError: true);
    }
  }

  void _showConflictDialog(String existing) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(tl('الحقل مستخدَم'),
            style: TextStyle(fontFamily: AppType.family, fontWeight: FontWeight.w700)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tl('حقل العنوان في SAS4 يحتوي نصّاً يدوياً:'),
              style: TextStyle(
                  fontFamily: AppType.family, height: 1.6, color: AppColors.textMid),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.surfaceInput,
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: SelectableText(
                existing,
                style: AppType.body(color: AppColors.textHi),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              tl('احذفه من SAS4 (لوحة الإدارة → المشترك → العنوان) أوّلاً، ثم أعد المحاولة.'),
              style: TextStyle(
                  fontFamily: AppType.family, height: 1.6, color: AppColors.textMid),
            ),
          ],
        ),
        actions: [
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.brand),
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tl('فهمت'),
                style: TextStyle(
                    fontFamily: AppType.family, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasParsed = _lat != null && _lng != null;
    final canSave = !_saving && (_gpsChanged || _addrChanged);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.mapPin300,
        title: widget.sub.hasLocation ? tl('تعديل الموقع') : tl('إضافة موقع'),
        subtitle: Sees.nameOf(widget.sub.fullName, widget.sub.username),
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _saving ? tl('جارٍ الحفظ...') : tl('حفظ'),
        icon: LucideIcons.save300,
        enabled: canSave,
        busy: _saving,
        onPressed: _save,
        leading: widget.sub.hasLocation
            ? SheetFooterIconButton(
                icon: LucideIcons.trash2300,
                color: AppColors.error,
                onTap: _saving ? null : _clear,
              )
            : null,
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_addrSupported) ...[
            Text(tl('اكتب الموقع'), style: AppType.bodyBold(color: AppColors.textMid)),
            const SizedBox(height: 6),
            TextField(
              key: const ValueKey('location-address-text'),
              controller: _addrCtrl,
              enabled: _addrCanEdit && !_saving,
              maxLength: 80,
              maxLines: 2,
              minLines: 1,
              onChanged: (_) => setState(() {}),
              style: AppType.body(color: AppColors.textHi),
              decoration: InputDecoration(
                hintText: tl('مثلاً: حي الجامعة قرب جامع النور'),
                counterText: '', // كبقيّة حقول التطبيق — الحدّ يمنع الزيادة بنفسه
                hintStyle: TextStyle(fontFamily: AppType.family, fontSize: 11.5, height: 1.35, color: AppColors.textLow),
                filled: true,
                fillColor: AppColors.surfaceInput,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(R.sm),
                  borderSide: BorderSide(color: AppColors.border, width: 0.5),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(R.sm),
                  borderSide: BorderSide(color: AppColors.border, width: 0.5),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(R.sm),
                  borderSide: BorderSide(color: AppColors.success, width: 1),
                ),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              ),
            ),
            if (!_addrCanEdit) ...[
              const SizedBox(height: 4),
              Text(tl('كتابة الموقع تحتاج صلاحيّة «تعديل المشترك» من مديرك'),
                  key: const ValueKey('location-address-locked'), style: AppType.muted(color: AppColors.textMid)),
            ],
            const SizedBox(height: 14),
          ],
          if (widget.sub.hasManualAddressText) ...[
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.dangerSoftBg,
                borderRadius: BorderRadius.circular(R.sm),
                border: Border.all(
                  color: AppColors.dangerSoftBorder,
                  width: 0.5,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(LucideIcons.triangleAlert300,
                      size: 14, color: AppColors.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tl('حقل العنوان في SAS4 يحتوي نصّاً يدوياً — احذفه من لوحة SAS4 أوّلاً.'),
                      style: TextStyle(
                        fontFamily: AppType.family,
                        fontSize: 11.5,
                        color: AppColors.textHi,
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          // زر الخريطة — الطريقة الأسهل: المدير عند البيت يضغط
          // "موقعي الحالي" داخل الشاشة، ويقدر يحرّك الدبّوس لضبط.
          if (!widget.sub.hasManualAddressText) ...[
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.icon(
                onPressed: _saving ? null : _pickOnMap,
                icon: const Icon(LucideIcons.map300, size: 16),
                label: Text(
                  tl('اختر من الخريطة (موقعك الحالي)'),
                  style: TextStyle(
                    fontFamily: AppType.family,
                    fontSize: 13, height: 1.35,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.success,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(R.md)),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: Divider(color: AppColors.border, height: 1)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(tl('أو'),
                      style: AppType.muted(color: AppColors.textMid)),
                ),
                Expanded(child: Divider(color: AppColors.border, height: 1)),
              ],
            ),
            const SizedBox(height: 12),
          ],
          Text(tl('الصق رابط Google Maps أو "lat,lng"'),
              style: AppType.bodyBold(color: AppColors.textMid)),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _inputCtrl,
                  onChanged: _onInputChanged,
                  textDirection: TextDirection.ltr,
                  style: AppType.body(color: AppColors.textHi),
                  decoration: InputDecoration(
                    hintText: tl('https://maps.google.com/… أو 33.315,44.366'),
                    hintStyle: TextStyle(
                      fontFamily: AppType.family,
                      fontSize: 11.5, height: 1.35,
                      color: AppColors.textLow,
                    ),
                    filled: true,
                    fillColor: AppColors.surfaceInput,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(R.sm),
                      borderSide:
                          BorderSide(color: AppColors.border, width: 0.5),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(R.sm),
                      borderSide:
                          BorderSide(color: AppColors.border, width: 0.5),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(R.sm),
                      borderSide:
                          BorderSide(color: AppColors.success, width: 1),
                    ),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                icon: Icon(LucideIcons.clipboardPaste300,
                    size: 18, color: AppColors.brand),
                onPressed: _pasteFromClipboard,
                tooltip: tl('لصق'),
              ),
            ],
          ),
          if (_parseError != null) ...[
            const SizedBox(height: 6),
            Text(
              _parseError!,
              style: TextStyle(
                fontFamily: AppType.family,
                fontSize: 11,
                color: AppColors.error,
                height: 1.5,
              ),
            ),
          ],
          if (hasParsed && _parseError == null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.successSoftBg,
                borderRadius: BorderRadius.circular(R.sm),
                border: Border.all(
                  color: AppColors.successSoftBorder,
                  width: 0.5,
                ),
              ),
              child: Row(
                children: [
                  Icon(LucideIcons.circleCheck300,
                      size: 14, color: AppColors.success),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tl('تمّ استخراج: {0}, {1}', [_lat!.toStringAsFixed(6), _lng!.toStringAsFixed(6)]),
                      style: AppType.bodyBold(),
                      textDirection: TextDirection.ltr,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Utility: check لو المدير/الموظّف يقدر يعدّل الموقع.
///
/// لكلّ المزوّدين: SAS4 يحفظه في حقل `address` لديه، وايرث لنك في جدولٍ محلّيّ
/// على خادمنا (لا يُكتب شيءٌ عند ايرث لنك) — والمسار نفسه
/// `PATCH /api/v2/subscribers/:idx/location`. (كان مقفلاً لايرث لنك حتى
/// ١٨ أكتوبر: لم يكن له مخزن.)
bool canEditLocation() => Perms.has('subscribers.edit_location');
